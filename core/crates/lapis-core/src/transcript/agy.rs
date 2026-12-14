use super::diff::extract_diff_from_tool;
use super::media::emit_discovered_reply_media;
use super::model::update_model_from_raw;
use super::tasks::{
    finish_tool_call, is_background_command_tool, is_subagent_tool,
    register_running_task_if_applicable,
};
use super::text::{
    extract_agy_user_input, parse_args_value, strip_agy_boilerplate, summarize_tool_call,
};
use super::time::{extract_explicit_duration_ms, extract_record_timestamp};
use super::{ParseState, ParsedTranscript, TranscriptKind, emit_prompt_item, new_item, push_item};
use serde_json::Value;

fn has_truncated_content(val: &Value, content: &str) -> bool {
    if val
        .get("truncated_fields")
        .and_then(Value::as_array)
        .is_some_and(|arr| arr.iter().any(|v| v.as_str() == Some("content")))
    {
        return true;
    }
    content.contains("<truncated ")
}

pub(super) fn parse_agy_record(
    val: &Value,
    idx: usize,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
) {
    let kind = val.get("type").and_then(Value::as_str).unwrap_or("");
    let (ts, ts_ms) = extract_record_timestamp(
        val.get("created_at")
            .or_else(|| val.get("createdAt"))
            .or_else(|| val.get("timestamp")),
        None,
    );
    let step_id = val
        .get("step_index")
        .and_then(Value::as_i64)
        .map(|s| format!("step:{s}"))
        .unwrap_or_else(|| format!("line:{idx}"));

    if kind == "USER_SETTINGS_CHANGE" {
        if let Some(mode) = val
            .get("queue_mode")
            .or_else(|| val.get("queueMode"))
            .and_then(Value::as_str)
        {
            let m = mode.trim().to_ascii_lowercase();
            if m == "turn-end" || m == "turn_end" || m == "queue" {
                state.agy_queue_mode = Some("turn-end".into());
            } else if m == "immediate" {
                state.agy_queue_mode = Some("immediate".into());
            }
        }
        return;
    }

    if kind == "USER_INPUT" {
        let content = val.get("content").and_then(Value::as_str).unwrap_or("");
        let (text, is_peer, peer_from) = extract_agy_user_input(content);
        let explicit_steered = val.get("steered").and_then(Value::as_bool).unwrap_or(false);
        let prev_len = out.items.len();
        emit_prompt_item(
            out,
            state,
            step_id.clone(),
            text,
            is_peer,
            peer_from,
            explicit_steered,
            ts.clone(),
            ts_ms,
        );
        if out.items.len() > prev_len && has_truncated_content(val, content) {
            state
                .truncated_agy_items
                .push((idx, out.items.len() - 1, true));
        }
        if let Some(media) = val.get("media").and_then(Value::as_array) {
            for (m_idx, m) in media.iter().enumerate() {
                if let Some(uri) = m.get("uri").and_then(Value::as_str) {
                    let local = uri.strip_prefix("file://").unwrap_or(uri).to_string();
                    state.seen_media_paths.insert(local.clone());
                    let mut item = new_item(
                        format!("{step_id}:m{m_idx}"),
                        TranscriptKind::Media,
                        "Attachment".into(),
                        local.clone(),
                        ts.clone(),
                    );
                    item.media_path = Some(local);
                    push_item(out, state, item, ts_ms);
                }
            }
        }
        return;
    }

    if kind == "PLANNER_RESPONSE" {
        if let Some(raw_model) = val.get("model").and_then(Value::as_str) {
            update_model_from_raw(out, raw_model, "");
        }
        if let Some(thinking) = val.get("thinking").and_then(Value::as_str) {
            let cleaned = strip_agy_boilerplate(thinking);
            if !cleaned.is_empty() {
                let item = new_item(
                    format!("{step_id}:think"),
                    TranscriptKind::Thinking,
                    "Thought".into(),
                    cleaned.chars().take(4000).collect(),
                    ts.clone(),
                );
                push_item(out, state, item, ts_ms);
            }
        }

        let reply_opt = val
            .get("content")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty());

        let mut fg_subagent_ids_in_step: Vec<String> = Vec::new();
        if let Some(calls) = val.get("tool_calls").and_then(Value::as_array) {
            for (c_idx, call) in calls.iter().enumerate() {
                let name = call
                    .get("name")
                    .and_then(Value::as_str)
                    .unwrap_or("tool")
                    .trim();
                let call_id = call
                    .get("id")
                    .or_else(|| call.get("call_id"))
                    .and_then(Value::as_str)
                    .map(String::from)
                    .unwrap_or_else(|| format!("{step_id}:tool:{c_idx}"));
                let raw_args = call
                    .get("args")
                    .or_else(|| call.get("arguments"))
                    .or_else(|| call.get("input"));
                let parsed_args = parse_args_value(raw_args);
                let summary = summarize_tool_call(name, parsed_args.as_ref(), raw_args);
                let diff = extract_diff_from_tool(name, parsed_args.as_ref(), raw_args);
                let explicit_dur = extract_explicit_duration_ms(call);

                let mut item = new_item(
                    format!("{step_id}:tool:{c_idx}"),
                    TranscriptKind::Tool,
                    name.to_string(),
                    summary.clone(),
                    ts.clone(),
                );
                item.tool_name = name.to_string();
                item.duration_ms = explicit_dur;
                item.added_lines = diff.added_lines;
                item.removed_lines = diff.removed_lines;
                item.diff_preview = diff.diff_preview;

                let item_idx = push_item(out, state, item, ts_ms);
                let is_bg = is_background_command_tool(name, parsed_args.as_ref()).is_some()
                    || parsed_args
                        .as_ref()
                        .and_then(Value::as_object)
                        .and_then(|o| {
                            o.get("run_in_background")
                                .or_else(|| o.get("background"))
                                .and_then(Value::as_bool)
                        })
                        .unwrap_or(false);
                if reply_opt.is_none() || is_bg {
                    state
                        .pending_tools
                        .insert(call_id.clone(), (item_idx, ts_ms, is_bg));
                }
                register_running_task_if_applicable(
                    state,
                    &call_id,
                    name,
                    parsed_args.as_ref(),
                    &summary,
                    ts_ms,
                );
                if is_subagent_tool(name) && !is_bg {
                    fg_subagent_ids_in_step.push(call_id);
                }
            }
        }

        if let Some(reply) = reply_opt {
            // A PLANNER_RESPONSE containing a final reply closes synchronous subagents from earlier/this step.
            state.pending_tasks.retain(|t| t.background);
            let _ = fg_subagent_ids_in_step;
            let reply_id = format!("{step_id}:reply");
            let item = new_item(
                reply_id.clone(),
                TranscriptKind::Reply,
                "Assistant".into(),
                reply.to_string(),
                ts.clone(),
            );
            let item_idx = push_item(out, state, item, ts_ms);
            if has_truncated_content(val, reply) {
                state.truncated_agy_items.push((idx, item_idx, false));
            }
            emit_discovered_reply_media(out, state, &reply_id, reply, &ts, ts_ms);
        }
        return;
    }

    if matches!(kind, "OBSERVATION" | "TOOL_RESULT" | "SUBAGENT_RESULT") {
        let call_id = val
            .get("call_id")
            .or_else(|| val.get("tool_call_id"))
            .or_else(|| val.get("id"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let result_text = val
            .get("content")
            .or_else(|| val.get("output"))
            .or_else(|| val.get("result"))
            .and_then(Value::as_str)
            .unwrap_or("");
        let is_error = val
            .get("is_error")
            .and_then(Value::as_bool)
            .unwrap_or(false)
            || val
                .get("status")
                .and_then(Value::as_str)
                .map(|s| s.eq_ignore_ascii_case("error") || s.eq_ignore_ascii_case("failed"))
                .unwrap_or(false);
        let explicit_dur = extract_explicit_duration_ms(val);
        finish_tool_call(
            out,
            state,
            call_id,
            ts_ms,
            explicit_dur,
            is_error,
            result_text,
        );
        return;
    }

    if matches!(kind, "ERROR" | "error" | "ERROR_MESSAGE") {
        let msg = val
            .get("content")
            .or_else(|| val.get("message"))
            .or_else(|| val.get("error"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        if !msg.is_empty() {
            let lower = msg.to_ascii_lowercase();
            let is_transient_retry = lower.contains("(attempt ")
                || lower.contains("http 503")
                || lower.contains("unavailable");
            if is_transient_retry {
                let mut item = new_item(
                    format!("{step_id}:retry"),
                    TranscriptKind::Tool,
                    "API Retry".into(),
                    msg.chars().take(180).collect(),
                    ts,
                );
                item.tool_name = "retry".into();
                item.status = "error".into();
                push_item(out, state, item, ts_ms);
            } else {
                let mut item = new_item(
                    format!("{step_id}:err"),
                    TranscriptKind::Error,
                    "Error".into(),
                    msg.to_string(),
                    ts,
                );
                item.status = "error".into();
                push_item(out, state, item, ts_ms);
            }
        }
    }
}
