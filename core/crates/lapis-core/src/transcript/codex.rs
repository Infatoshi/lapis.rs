use super::diff::extract_diff_from_tool;
use super::media::emit_discovered_reply_media;
use super::model::update_model_from_raw;
use super::tasks::{
    complete_task_by_stop_tool, finish_tool_call, is_background_command_tool,
    register_running_task_if_applicable, task_matches_id,
};
use super::text::{
    detect_peer_message, parse_args_value, strip_tag_block, summarize_tool_call, truncate_chars,
};
use super::time::{extract_explicit_duration_ms, extract_record_timestamp};
use super::{ParseState, ParsedTranscript, TranscriptKind, emit_prompt_item, new_item, push_item};
use serde_json::Value;

fn clean_codex_user_text(text: &str) -> String {
    let t = text.trim_start();
    if t.starts_with("# AGENTS.md instructions") {
        return String::new();
    }
    let mut out = text.to_string();
    for tag in [
        "environment_context",
        "permissions instructions",
        "collaboration_mode",
        "turn_aborted",
        "user_instructions",
        "instructions",
        "subagent_notification",
        "skill",
    ] {
        out = strip_tag_block(&out, tag);
    }
    let cleaned = out.trim();
    if cleaned.starts_with("<permissions instructions>")
        || cleaned.starts_with("<environment_context>")
        || cleaned.starts_with("<collaboration_mode>")
        || cleaned.starts_with("<turn_aborted>")
    {
        return String::new();
    }
    cleaned.to_string()
}

/// Parses standalone Codex internal commentary directives such as
/// `::browser-complete{title="Encountered ChatGPT sidebar access restriction"}`
/// so they fold cleanly into work steps instead of rendering raw directive syntax.
fn parse_codex_directive(text: &str) -> Option<(String, String)> {
    let trimmed = text.trim();
    let rest = trimmed.strip_prefix("::")?;
    if trimmed.contains('\n') {
        return None;
    }
    let brace = rest.find('{')?;
    if !rest.ends_with('}') {
        return None;
    }
    let name = rest[..brace].trim();
    if name.is_empty()
        || !name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | ':'))
    {
        return None;
    }
    let body = &rest[brace + 1..rest.len() - 1];
    let extract_attr = |key: &str| -> Option<String> {
        let needle = format!("{key}=\"");
        let start = body.find(&needle)? + needle.len();
        let tail = &body[start..];
        let mut out = String::new();
        let mut escaped = false;
        for ch in tail.chars() {
            if escaped {
                out.push(ch);
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                return Some(out);
            } else {
                out.push(ch);
            }
        }
        None
    };
    let headline = extract_attr("title")
        .or_else(|| extract_attr("label"))
        .or_else(|| extract_attr("message"))
        .unwrap_or_default();
    let label = if name.starts_with("browser") {
        "Browser".to_string()
    } else {
        name.replace(['-', '_'], " ")
    };
    Some((label, headline))
}

/// Strips Codex's inter-agent `Message Type:` / `Task name:` / `Sender:` /
/// `Payload:` envelope and returns `(message_type, body)`.
fn parse_agent_message_envelope(raw: &str) -> (String, String) {
    let mut msg_type = String::new();
    let mut rest = raw.trim();
    if let Some(after_payload) = rest.find("Payload:") {
        let header = &rest[..after_payload];
        for line in header.lines() {
            if let Some(val) = line.trim().strip_prefix("Message Type:") {
                msg_type = val.trim().to_string();
            }
        }
        rest = rest[after_payload + "Payload:".len()..].trim();
    }
    (msg_type, rest.to_string())
}

fn short_agent_label(author: &str, recipient: &str) -> String {
    let pick = if !author.is_empty() && author != "/root" {
        author
    } else if !recipient.is_empty() && recipient != "/root" {
        recipient
    } else {
        "subagent"
    };
    let clean = pick
        .trim()
        .strip_prefix("/root/")
        .unwrap_or(pick.trim())
        .trim_start_matches('/');
    if clean.is_empty() {
        "subagent".to_string()
    } else {
        clean.to_string()
    }
}

fn handle_codex_agent_message(
    payload: &Value,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    id: &str,
    ts: &Option<String>,
    ts_ms: u64,
) {
    let author = payload.get("author").and_then(Value::as_str).unwrap_or("");
    let recipient = payload
        .get("recipient")
        .and_then(Value::as_str)
        .unwrap_or("");
    let label = short_agent_label(author, recipient);
    let mut raw_parts = Vec::new();
    if let Some(arr) = payload.get("content").and_then(Value::as_array) {
        for chunk in arr {
            if let Some(text) = chunk.get("text").and_then(Value::as_str)
                && !text.trim().is_empty()
            {
                raw_parts.push(text.trim());
            }
        }
    }
    let joined = raw_parts.join("\n");
    let (msg_type, body) = parse_agent_message_envelope(&joined);
    let summary = if !body.is_empty() {
        truncate_chars(&body, 240)
    } else {
        match msg_type.as_str() {
            "NEW_TASK" => "assigned task".to_string(),
            "FINAL_ANSWER" => "finished".to_string(),
            _ => "sent message".to_string(),
        }
    };
    let mut item = new_item(
        format!("{id}:agent_msg"),
        TranscriptKind::Tool,
        format!("Subagent {label}"),
        summary,
        ts.clone(),
    );
    item.tool_name = "Subagent".into();
    item.status = if body.starts_with("Agent errored:") {
        "error".into()
    } else {
        "done".into()
    };
    push_item(out, state, item, ts_ms);
}

fn handle_codex_collab_event(
    payload: &Value,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    id: &str,
    ts: &Option<String>,
    ts_ms: u64,
) {
    let tool = payload
        .get("tool")
        .and_then(Value::as_str)
        .unwrap_or("spawn_agent");
    let status = payload
        .get("status")
        .and_then(Value::as_str)
        .unwrap_or("in_progress");
    let call_id = payload
        .get("call_id")
        .or_else(|| payload.get("id"))
        .and_then(Value::as_str)
        .unwrap_or(id);

    let mut targets: Vec<String> = Vec::new();
    if let Some(arr) = payload.get("receiver_thread_ids").and_then(Value::as_array) {
        for v in arr {
            if let Some(s) = v.as_str()
                && !s.is_empty()
            {
                targets.push(s.to_string());
            }
        }
    }
    if let Some(s) = payload.get("receiver_thread_id").and_then(Value::as_str)
        && !s.is_empty()
    {
        targets.push(s.to_string());
    }

    let is_terminal = matches!(
        status.to_ascii_lowercase().as_str(),
        "completed" | "failed" | "errored" | "closed" | "shutdown"
    );

    if tool == "spawn_agent" {
        if !is_terminal {
            let mut item = new_item(
                format!("{id}:collab"),
                TranscriptKind::Tool,
                "CollabAgentToolCall".into(),
                payload
                    .get("prompt")
                    .and_then(Value::as_str)
                    .map(|p| truncate_chars(p.trim(), 120))
                    .unwrap_or_else(|| "spawn_agent".into()),
                ts.clone(),
            );
            item.tool_name = "CollabAgentToolCall".into();
            item.status = "running".into();
            let item_idx = push_item(out, state, item, ts_ms);
            state
                .pending_tools
                .insert(call_id.to_string(), (item_idx, ts_ms, true));
            register_running_task_if_applicable(
                state,
                call_id,
                "CollabAgentToolCall",
                Some(payload),
                "spawn_agent",
                ts_ms,
            );
            if let Some(last) = state.pending_tasks.last_mut() {
                for tid in &targets {
                    if !last.aliases.contains(tid) {
                        last.aliases.push(tid.clone());
                    }
                }
            }
        } else {
            let is_err = matches!(status.to_ascii_lowercase().as_str(), "failed" | "errored");
            finish_tool_call(out, state, call_id, ts_ms, 0, is_err, "");
            if let Some(last) = state
                .pending_tasks
                .iter_mut()
                .find(|t| task_matches_id(t, call_id))
            {
                for tid in &targets {
                    if !last.aliases.contains(tid) {
                        last.aliases.push(tid.clone());
                    }
                }
            }
        }
    } else if (tool == "wait" || tool == "close_agent") && is_terminal {
        for tid in &targets {
            state.pending_tasks.retain(|t| !task_matches_id(t, tid));
        }
        if let Some(states_obj) = payload.get("agents_states").and_then(Value::as_object) {
            for (agent_id, st_val) in states_obj {
                let st = st_val
                    .get("status")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_ascii_lowercase();
                if matches!(
                    st.as_str(),
                    "completed" | "failed" | "errored" | "shutdown" | "closed"
                ) {
                    state
                        .pending_tasks
                        .retain(|t| !task_matches_id(t, agent_id));
                }
            }
        }
    }
}

pub(super) fn parse_codex_record(
    val: &Value,
    idx: usize,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
) {
    let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
    let id = val
        .get("id")
        .and_then(Value::as_str)
        .map(String::from)
        .unwrap_or_else(|| format!("line:{idx}"));
    let payload = val.get("payload").unwrap_or(val);
    let (ts, ts_ms) = extract_record_timestamp(val.get("timestamp"), payload.get("started_at"));

    if rec_type == "turn_context" {
        let raw_model = payload.get("model").and_then(Value::as_str).unwrap_or("");
        let raw_effort = payload
            .get("effort")
            .or_else(|| payload.get("reasoning_effort"))
            .and_then(Value::as_str)
            .unwrap_or("");
        update_model_from_raw(out, raw_model, raw_effort);
        return;
    }

    if rec_type == "CollabAgentToolCall" {
        handle_codex_collab_event(payload, out, state, &id, &ts, ts_ms);
        return;
    }

    if rec_type == "event_msg" {
        let ev_type = payload.get("type").and_then(Value::as_str).unwrap_or("");
        if ev_type == "task_started" {
            state.turn_in_progress = true;
            state.turn_started_at_ms = ts_ms;
        } else if ev_type == "task_complete" || ev_type == "turn_aborted" {
            state.turn_in_progress = false;
            state.pending_tasks.retain(|t| t.background);
        } else if ev_type == "CollabAgentToolCall" {
            handle_codex_collab_event(payload, out, state, &id, &ts, ts_ms);
        } else if ev_type == "collab_waiting_end"
            && let Some(arr) = payload.get("receiver_thread_ids").and_then(Value::as_array)
        {
            for v in arr {
                if let Some(tid) = v.as_str() {
                    state.pending_tasks.retain(|t| !task_matches_id(t, tid));
                }
            }
        }
        return;
    }

    if rec_type == "response_item" {
        let item_type = payload.get("type").and_then(Value::as_str).unwrap_or("");

        if item_type == "CollabAgentToolCall" {
            handle_codex_collab_event(payload, out, state, &id, &ts, ts_ms);
            return;
        }

        if item_type == "reasoning" {
            let mut summary_parts = Vec::new();
            if let Some(arr) = payload.get("summary").and_then(Value::as_array) {
                for s in arr {
                    if let Some(txt) = s.get("text").and_then(Value::as_str)
                        && !txt.trim().is_empty()
                    {
                        summary_parts.push(txt.trim().to_string());
                    }
                }
            }
            if summary_parts.is_empty()
                && let Some(arr) = payload.get("content").and_then(Value::as_array)
            {
                for s in arr {
                    if let Some(txt) = s.get("text").and_then(Value::as_str)
                        && !txt.trim().is_empty()
                    {
                        summary_parts.push(txt.trim().to_string());
                    }
                }
            }
            if !summary_parts.is_empty() {
                let item = new_item(
                    format!("{id}:reason"),
                    TranscriptKind::Thinking,
                    "Thought".into(),
                    summary_parts.join("\n").chars().take(4000).collect(),
                    ts,
                );
                push_item(out, state, item, ts_ms);
            }
            return;
        }

        if item_type == "function_call" || item_type == "custom_tool_call" {
            let name = payload
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or("tool")
                .trim();
            let call_id = payload
                .get("call_id")
                .or_else(|| payload.get("id"))
                .and_then(Value::as_str)
                .map(String::from)
                .unwrap_or_else(|| format!("{id}:call"));
            let raw_args = payload
                .get("arguments")
                .or_else(|| payload.get("input"))
                .or_else(|| payload.get("args"));
            let parsed_args = parse_args_value(raw_args);
            let summary = summarize_tool_call(name, parsed_args.as_ref(), raw_args);
            let diff = extract_diff_from_tool(name, parsed_args.as_ref(), raw_args);

            let mut item = new_item(
                format!("{id}:tool"),
                TranscriptKind::Tool,
                name.to_string(),
                summary.clone(),
                ts,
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
            return;
        }

        if item_type == "function_call_output" || item_type == "custom_tool_call_output" {
            let call_id = payload
                .get("call_id")
                .or_else(|| payload.get("id"))
                .and_then(Value::as_str)
                .unwrap_or("");
            let output = payload.get("output").and_then(Value::as_str).unwrap_or("");
            let is_error = payload
                .get("status")
                .and_then(Value::as_str)
                .map(|s| s.eq_ignore_ascii_case("error") || s.eq_ignore_ascii_case("failed"))
                .unwrap_or(false);
            let explicit_dur = extract_explicit_duration_ms(payload);
            finish_tool_call(out, state, call_id, ts_ms, explicit_dur, is_error, output);

            // If this was `wait` or `close_agent` output returning closed agent IDs, prune matching tasks.
            if let Ok(val) = serde_json::from_str::<Value>(output.trim())
                && let Some(status_map) = val.get("status").and_then(Value::as_object)
            {
                for (aid, st) in status_map {
                    let st_str = st.as_str().unwrap_or("").to_ascii_lowercase();
                    if st_str.contains("completed")
                        || st_str.contains("shutdown")
                        || st_str.contains("errored")
                        || st_str.contains("failed")
                    {
                        state.pending_tasks.retain(|t| !task_matches_id(t, aid));
                    }
                }
            }
            return;
        }

        if item_type == "agent_message" {
            handle_codex_agent_message(payload, out, state, &id, &ts, ts_ms);
            return;
        }

        let role = payload.get("role").and_then(Value::as_str).unwrap_or("");
        if role != "user" && role != "assistant" {
            return;
        }
        if let Some(arr) = payload.get("content").and_then(Value::as_array) {
            for (c_idx, chunk) in arr.iter().enumerate() {
                if let Some(text) = chunk.get("text").and_then(Value::as_str)
                    && !text.trim().is_empty()
                {
                    if role == "user" {
                        let stripped = clean_codex_user_text(text);
                        if stripped.is_empty() {
                            continue;
                        }
                        let (is_peer, peer_from, cleaned) = detect_peer_message(&stripped);
                        emit_prompt_item(
                            out,
                            state,
                            format!("{id}:{c_idx}"),
                            cleaned,
                            is_peer,
                            peer_from,
                            false,
                            ts.clone(),
                            ts_ms,
                        );
                    } else {
                        let reply_id = format!("{id}:{c_idx}");
                        let mut prose_lines: Vec<&str> = Vec::new();
                        let mut dir_idx = 0usize;
                        for line in text.lines() {
                            if let Some((tool_label, headline)) = parse_codex_directive(line) {
                                let mut item = new_item(
                                    format!("{reply_id}:directive:{dir_idx}"),
                                    TranscriptKind::Tool,
                                    tool_label.clone(),
                                    headline,
                                    ts.clone(),
                                );
                                dir_idx += 1;
                                item.tool_name = tool_label;
                                item.status = "done".into();
                                push_item(out, state, item, ts_ms);
                            } else {
                                prose_lines.push(line);
                            }
                        }
                        let reply_text = prose_lines.join("\n").trim().to_string();
                        if reply_text.is_empty() {
                            continue;
                        }
                        let item = new_item(
                            reply_id.clone(),
                            TranscriptKind::Reply,
                            "Assistant".into(),
                            reply_text.clone(),
                            ts.clone(),
                        );
                        push_item(out, state, item, ts_ms);
                        emit_discovered_reply_media(out, state, &reply_id, &reply_text, &ts, ts_ms);
                    }
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn folds_codex_browser_complete_directive_into_tool_step() {
        let mut out = ParsedTranscript::default();
        let mut state = ParseState::default();
        let record = json!({
            "type": "response_item",
            "timestamp": "2026-12-14T19:43:46.114Z",
            "payload": {
                "type": "message",
                "role": "assistant",
                "phase": "commentary",
                "content": [{
                    "type": "output_text",
                    "text": "::browser-complete{title=\"Encountered ChatGPT sidebar access restriction\"}"
                }]
            }
        });
        parse_codex_record(&record, 50, &mut out, &mut state);
        assert_eq!(out.items.len(), 1);
        assert_eq!(out.items[0].kind, TranscriptKind::Tool);
        assert_eq!(out.items[0].title, "Browser");
        assert_eq!(
            out.items[0].text,
            "Encountered ChatGPT sidebar access restriction"
        );
    }

    #[test]
    fn folds_codex_subagent_agent_message_into_tool_step_not_reply() {
        let mut out = ParsedTranscript::default();
        let mut state = ParseState::default();
        let msg = json!({
            "type": "response_item",
            "timestamp": "2026-12-15T05:41:47.529Z",
            "payload": {
                "type": "agent_message",
                "id": "amsg_1",
                "author": "/root/review_duo",
                "recipient": "/root",
                "content": [
                    {
                        "type": "input_text",
                        "text": "Message Type: MESSAGE\nTask name: /root\nSender: /root/review_duo\nPayload:\n"
                    },
                    {
                        "type": "encrypted_content",
                        "encrypted_content": "gAAAAAB"
                    }
                ]
            }
        });
        let final_ans = json!({
            "type": "response_item",
            "timestamp": "2026-12-15T05:41:53.242Z",
            "payload": {
                "type": "agent_message",
                "id": "amsg_2",
                "author": "/root/review_duo",
                "recipient": "/root",
                "content": [{
                    "type": "input_text",
                    "text": "Message Type: FINAL_ANSWER\nTask name: /root\nSender: /root/review_duo\nPayload:\nBoth launch scripts passed the read-only security review."
                }]
            }
        });
        let unknown_roleless = json!({
            "type": "response_item",
            "timestamp": "2026-12-15T05:41:54.000Z",
            "payload": {
                "type": "future_internal_event",
                "content": [{"type": "input_text", "text": "internal metadata"}]
            }
        });

        parse_codex_record(&msg, 1, &mut out, &mut state);
        parse_codex_record(&final_ans, 2, &mut out, &mut state);
        parse_codex_record(&unknown_roleless, 3, &mut out, &mut state);

        assert_eq!(out.items.len(), 2);
        assert!(out.items.iter().all(|i| i.kind == TranscriptKind::Tool));
        assert_eq!(out.items[0].title, "Subagent review_duo");
        assert_eq!(out.items[0].text, "sent message");
        assert_eq!(out.items[1].title, "Subagent review_duo");
        assert_eq!(
            out.items[1].text,
            "Both launch scripts passed the read-only security review."
        );
    }
}
