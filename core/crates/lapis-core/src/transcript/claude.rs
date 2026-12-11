use super::diff::extract_diff_from_tool;
use super::media::emit_discovered_reply_media;
use super::model::{normalize_effort, update_model_from_raw};
use super::tasks::{
    complete_task_by_stop_tool, finish_tool_call, is_background_command_tool,
    register_running_task_if_applicable,
};
use super::text::{detect_peer_message, parse_args_value, summarize_tool_call};
use super::time::{extract_explicit_duration_ms, extract_record_timestamp};
use super::{
    ParseState, ParsedTranscript, TranscriptKind, emit_prompt_item, new_item, push_item,
};
use serde_json::Value;


pub(super) fn flatten_text_or_blocks(val: Option<&Value>) -> String {
    let Some(v) = val else { return String::new() };
    if let Some(s) = v.as_str() {
        return s.to_string();
    }
    if let Some(arr) = v.as_array() {
        let mut parts = Vec::new();
        for block in arr {
            if let Some(t) = block.get("text").and_then(Value::as_str)
                && !t.trim().is_empty()
            {
                parts.push(t.trim().to_string());
            }
        }
        return parts.join("\n");
    }
    String::new()
}

pub(super) fn parse_claude_or_omp_record(
    val: &Value,
    idx: usize,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
) {
    let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
    let id = val
        .get("uuid")
        .or_else(|| val.get("id"))
        .and_then(Value::as_str)
        .map(String::from)
        .unwrap_or_else(|| format!("line:{idx}"));

    if rec_type == "model_change" {
        if let Some(raw_model) = val.get("model").and_then(Value::as_str) {
            update_model_from_raw(out, raw_model, "");
        }
        return;
    }
    if rec_type == "thinking_level_change" {
        if let Some(level) = val.get("thinkingLevel").and_then(Value::as_str) {
            let e = normalize_effort(level);
            if !e.is_empty() {
                out.effort = e;
            }
        }
        return;
    }
    if val.get("isMeta").and_then(Value::as_bool) == Some(true) {
        return;
    }

    let Some(msg) = val.get("message") else {
        return;
    };
    let (ts, ts_ms) = extract_record_timestamp(val.get("timestamp"), msg.get("timestamp"));

    if let Some(raw_model) = msg.get("model").and_then(Value::as_str) {
        update_model_from_raw(out, raw_model, "");
    }

    let role = msg
        .get("role")
        .and_then(Value::as_str)
        .unwrap_or(rec_type);
    let content = msg.get("content");

    if role == "toolResult" {
        let call_id = msg
            .get("toolCallId")
            .or_else(|| msg.get("tool_use_id"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let is_error = msg.get("isError").and_then(Value::as_bool).unwrap_or(false);
        let result_text = flatten_text_or_blocks(content);
        let explicit_dur = extract_explicit_duration_ms(msg);
        finish_tool_call(
            out,
            state,
            call_id,
            ts_ms,
            explicit_dur,
            is_error,
            &result_text,
        );
        return;
    }

    if role == "user" || rec_type == "user" {
        if let Some(text) = content.and_then(Value::as_str) {
            let (is_peer, peer_from, cleaned) = detect_peer_message(text);
            let explicit_steered = val.get("steered").and_then(Value::as_bool).unwrap_or(false)
                || msg.get("attribution").and_then(Value::as_str) == Some("steer");
            emit_prompt_item(
                out,
                state,
                id,
                cleaned,
                is_peer,
                peer_from,
                explicit_steered,
                ts,
                ts_ms,
            );
        } else if let Some(arr) = content.and_then(Value::as_array) {
            let mut prompt_parts: Vec<String> = Vec::new();
            for block in arr {
                let btype = block.get("type").and_then(Value::as_str).unwrap_or("");
                if btype == "tool_result" {
                    let call_id = block
                        .get("tool_use_id")
                        .or_else(|| block.get("id"))
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    let is_error = block.get("is_error").and_then(Value::as_bool).unwrap_or(false);
                    let result_text = flatten_text_or_blocks(block.get("content"));
                    let explicit_dur = extract_explicit_duration_ms(block)
                        .max(extract_explicit_duration_ms(val));
                    finish_tool_call(
                        out,
                        state,
                        call_id,
                        ts_ms,
                        explicit_dur,
                        is_error,
                        &result_text,
                    );
                } else if (btype == "text" || btype == "input_text")
                    && let Some(t) = block.get("text").and_then(Value::as_str)
                    && !t.trim().is_empty()
                {
                    prompt_parts.push(t.trim().to_string());
                }
            }
            if !prompt_parts.is_empty() {
                let joined = prompt_parts.join("\n");
                let (is_peer, peer_from, cleaned) = detect_peer_message(&joined);
                let explicit_steered = val.get("steered").and_then(Value::as_bool).unwrap_or(false)
                    || msg.get("attribution").and_then(Value::as_str) == Some("steer");
                emit_prompt_item(
                    out,
                    state,
                    id,
                    cleaned,
                    is_peer,
                    peer_from,
                    explicit_steered,
                    ts,
                    ts_ms,
                );
            }
        }
        return;
    }

    if (role == "assistant" || rec_type == "assistant")
        && let Some(arr) = content.and_then(Value::as_array)
    {
            let mut has_tool_in_msg = false;
            let mut msg_reply_text: Option<(String, String)> = None;
            let msg_dur = extract_explicit_duration_ms(msg);

            for (b_idx, block) in arr.iter().enumerate() {
                let btype = block.get("type").and_then(Value::as_str).unwrap_or("");
                if btype == "thinking"
                    && let Some(t) = block.get("thinking").and_then(Value::as_str)
                    && !t.trim().is_empty()
                {
                    let mut item = new_item(
                        format!("{id}:t{b_idx}"),
                        TranscriptKind::Thinking,
                        "Thought".into(),
                        t.trim().chars().take(4000).collect(),
                        ts.clone(),
                    );
                    item.duration_ms = msg_dur;
                    push_item(out, state, item, ts_ms);
                } else if btype == "tool_use" || btype == "toolCall" {
                    has_tool_in_msg = true;
                    let name = block
                        .get("name")
                        .and_then(Value::as_str)
                        .unwrap_or("tool")
                        .trim();
                    let call_id = block
                        .get("id")
                        .and_then(Value::as_str)
                        .map(String::from)
                        .unwrap_or_else(|| format!("{id}:u{b_idx}"));
                    let raw_input = block
                        .get("input")
                        .or_else(|| block.get("arguments"))
                        .or_else(|| block.get("args"));
                    let parsed_args = parse_args_value(raw_input);
                    let summary = summarize_tool_call(name, parsed_args.as_ref(), raw_input);
                    let diff = extract_diff_from_tool(name, parsed_args.as_ref(), raw_input);

                    let mut item = new_item(
                        format!("{id}:u{b_idx}"),
                        TranscriptKind::Tool,
                        name.to_string(),
                        summary.clone(),
                        ts.clone(),
                    );
                    item.tool_name = name.to_string();
                    item.added_lines = diff.added_lines;
                    item.removed_lines = diff.removed_lines;
                    item.diff_preview = diff.diff_preview;

                    let item_idx = push_item(out, state, item, ts_ms);
                    let is_bg = is_background_command_tool(name, parsed_args.as_ref()).is_some();
                    state
                        .pending_tools
                        .insert(call_id.clone(), (item_idx, ts_ms, is_bg));

                    complete_task_by_stop_tool(state, name, parsed_args.as_ref());
                    register_running_task_if_applicable(
                        state,
                        &call_id,
                        name,
                        parsed_args.as_ref(),
                        &summary,
                        ts_ms,
                    );
                } else if btype == "text"
                    && let Some(t) = block.get("text").and_then(Value::as_str)
                    && !t.trim().is_empty()
                {
                    let reply_id = format!("{id}:r{b_idx}");
                    let reply_text = t.trim().to_string();
                    let item = new_item(
                        reply_id.clone(),
                        TranscriptKind::Reply,
                        "Assistant".into(),
                        reply_text.clone(),
                        ts.clone(),
                    );
                    push_item(out, state, item, ts_ms);
                    msg_reply_text = Some((reply_id, reply_text));
                } else if (btype == "image" || btype == "media")
                    && let Some(path) = block
                        .get("path")
                        .or_else(|| block.get("source").and_then(|s| s.get("path")))
                        .and_then(Value::as_str)
                {
                    let local = path.strip_prefix("file://").unwrap_or(path).to_string();
                    state.seen_media_paths.insert(local.clone());
                    let mut item = new_item(
                        format!("{id}:m{b_idx}"),
                        TranscriptKind::Media,
                        "Attachment".into(),
                        local.clone(),
                        ts.clone(),
                    );
                    item.media_path = Some(local);
                    push_item(out, state, item, ts_ms);
                }
            }

            if let Some((reply_id, reply_text)) = msg_reply_text {
                emit_discovered_reply_media(out, state, &reply_id, &reply_text, &ts, ts_ms);
                if !has_tool_in_msg && msg.get("stopReason").and_then(Value::as_str) == Some("stop") {
                    state.pending_tasks.retain(|t| t.background);
                }
            }
    }
}
