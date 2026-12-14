use super::{AGY_BOILERPLATE_THOUGHT, MAX_LIVE_THOUGHT_CHARS};
use serde_json::Value;

pub(super) fn strip_agy_boilerplate(raw: &str) -> String {
    let mut cleaned = raw.trim().to_string();
    loop {
        let trimmed = cleaned.trim_start();
        if let Some(rest) = trimmed.strip_prefix(AGY_BOILERPLATE_THOUGHT) {
            cleaned = rest.trim().to_string();
        } else {
            break;
        }
    }
    cleaned
        .replace(AGY_BOILERPLATE_THOUGHT, "")
        .trim()
        .to_string()
}

pub(super) fn format_live_thought(raw: &str) -> String {
    let stripped = strip_agy_boilerplate(raw);
    if stripped.is_empty() {
        return String::new();
    }
    let collapsed = stripped
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    truncate_chars(&collapsed, MAX_LIVE_THOUGHT_CHARS)
}

pub(super) fn truncate_chars(s: &str, max_chars: usize) -> String {
    if max_chars == 0 {
        return String::new();
    }
    let count = s.chars().count();
    if count <= max_chars {
        return s.to_string();
    }
    if max_chars == 1 {
        return s.chars().take(1).collect();
    }
    let mut out: String = s.chars().take(max_chars - 1).collect();
    out.push('…');
    out
}

pub(super) fn strip_tag_block(input: &str, tag: &str) -> String {
    let mut out = input.to_string();
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    while let Some(s) = out.find(&open) {
        if let Some(rel_e) = out[s + open.len()..].find(&close) {
            let end = s + open.len() + rel_e + close.len();
            out.replace_range(s..end, "");
        } else {
            break;
        }
    }
    out
}

fn strip_tag_block_or_tail(input: &str, tag: &str) -> String {
    let mut out = strip_tag_block(input, tag);
    let open = format!("<{tag}>");
    if let Some(s) = out.find(&open) {
        out.truncate(s);
    }
    out
}

pub(super) fn extract_tag_inner<'a>(input: &'a str, tag: &str) -> Option<&'a str> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let s = input.find(&open)?;
    let body_start = s + open.len();
    let e = input[body_start..].find(&close)?;
    Some(input[body_start..body_start + e].trim())
}

pub(super) fn detect_peer_message(text: &str) -> (bool, String, String) {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return (false, String::new(), String::new());
    }

    let is_system_msg = trimmed.starts_with("<SYSTEM_MESSAGE>");
    let is_message_tag = trimmed.starts_with("[Message]");
    let is_peers_tag = trimmed.starts_with("[lapis-peers]");
    let is_task_notif = trimmed.starts_with("<task-notification>");

    if !is_system_msg && !is_message_tag && !is_peers_tag && !is_task_notif {
        return (false, String::new(), trimmed.to_string());
    }

    let body = if is_system_msg {
        extract_tag_inner(trimmed, "SYSTEM_MESSAGE")
            .unwrap_or(trimmed)
            .to_string()
    } else {
        trimmed.to_string()
    };

    // For <SYSTEM_MESSAGE>, only classify as peer if it wraps a peer/subagent notification
    // or has explicit sender/peer/message markers, OR starts with <SYSTEM_MESSAGE>.
    let peer_from = extract_peer_sender(&body);
    let display_text = if body.is_empty() {
        trimmed.to_string()
    } else {
        body
    };
    (true, peer_from, display_text)
}

fn extract_peer_sender(body: &str) -> String {
    for tag in ["from", "sender", "peer", "agent-id", "agent_id", "task-id"] {
        if let Some(inner) = extract_tag_inner(body, tag)
            && !inner.is_empty()
        {
            return clean_sender_token(inner);
        }
    }

    for key in ["sender=", "from=", "peer=", "agent=", "agent_id="] {
        if let Some(pos) = body.find(key) {
            let after = &body[pos + key.len()..];
            let tok = clean_sender_token(after);
            if !tok.is_empty() {
                return tok;
            }
        }
    }

    for prefix in ["[lapis-peers]", "[Message]"] {
        if let Some(rest) = body.strip_prefix(prefix) {
            let rest = rest.trim_start();
            if let Some(after_from) = rest.strip_prefix("from ") {
                let tok = clean_sender_token(after_from);
                if !tok.is_empty() {
                    return tok;
                }
            }
            if let Some(colon) = rest.find(':') {
                let candidate = rest[..colon].trim();
                if !candidate.is_empty()
                    && candidate.len() <= 48
                    && !candidate.contains('=')
                    && !candidate.contains('\n')
                {
                    return candidate.to_string();
                }
            }
        }
    }

    if body.contains("<task-notification>") {
        return "subagent".into();
    }
    String::new()
}

pub(super) fn clean_sender_token(raw: &str) -> String {
    let trimmed = raw.trim_start().trim_start_matches(['"', '\'', '[']);
    let end = trimmed
        .find(|c: char| c.is_whitespace() || matches!(c, ']' | ',' | ';' | ':' | '"' | '\'' | '<'))
        .unwrap_or(trimmed.len());
    trimmed[..end].trim().to_string()
}

/// Extracts `<USER_REQUEST>...</USER_REQUEST>` if present, otherwise strips
/// Antigravity metadata tags (`<ADDITIONAL_METADATA>`, `<USER_SETTINGS_CHANGE>`).
/// Preserves peer messages wrapped in `<SYSTEM_MESSAGE>`.
pub(super) fn extract_agy_user_input(content: &str) -> (String, bool, String) {
    let trimmed = content.trim();
    if !trimmed.contains("<USER_REQUEST>") {
        let (is_peer, peer_from, body) = detect_peer_message(trimmed);
        if is_peer {
            return (body, true, peer_from);
        }
    }

    if let Some(inner) = extract_tag_inner(content, "USER_REQUEST") {
        let (is_peer, peer_from, body) = detect_peer_message(inner);
        if is_peer {
            return (body, true, peer_from);
        }
        return (inner.to_string(), false, String::new());
    }

    let mut out = content.to_string();
    if let Some(s) = out.find("<USER_REQUEST>") {
        // Truncated before `</USER_REQUEST>`: keep body after the opening tag.
        out = out[s + "<USER_REQUEST>".len()..].to_string();
        if let Some(e) = out.find("</USER_REQUEST>") {
            out.truncate(e);
        }
    }
    for tag in [
        "ADDITIONAL_METADATA",
        "USER_SETTINGS_CHANGE",
        "SYSTEM_MESSAGE",
    ] {
        out = strip_tag_block_or_tail(&out, tag);
    }
    let cleaned = out.trim().to_string();
    let (is_peer, peer_from, body) = detect_peer_message(&cleaned);
    if is_peer {
        (body, true, peer_from)
    } else {
        (cleaned, false, String::new())
    }
}

/// Cleans Claude Code / OMP user transcript entries by stripping injected
/// `<system-reminder>`, `<local-command-caveat>`, and `<local-command-stdout>`
/// blocks, formatting `<command-name>` slash commands cleanly, and summarizing
/// `<task-notification>` / `<teammate-message>` payloads without leaking raw XML.
pub(super) fn clean_claude_user_text(raw: &str) -> Option<(String, bool, String)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }

    // Format Claude slash-command records (`<command-name>/effort</command-name>...`).
    if let Some(cmd) = extract_tag_inner(trimmed, "command-name") {
        let args = extract_tag_inner(trimmed, "command-args").unwrap_or("");
        let formatted = if args.is_empty() {
            cmd.to_string()
        } else {
            format!("{cmd} {args}")
        };
        let cleaned = formatted.trim().to_string();
        return (!cleaned.is_empty()).then_some((cleaned, false, String::new()));
    }

    // Summarize `<task-notification>` XML cleanly as a peer/subagent notice.
    if trimmed.contains("<task-notification>") {
        let sender = extract_tag_inner(trimmed, "task-id")
            .map(clean_sender_token)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "subagent".into());
        let summary = extract_tag_inner(trimmed, "summary")
            .filter(|s| !s.is_empty())
            .map(String::from)
            .or_else(|| {
                extract_tag_inner(trimmed, "status")
                    .filter(|s| !s.is_empty())
                    .map(|st| format!("Task {sender}: {st}"))
            })
            .unwrap_or_else(|| format!("Background task {sender} finished"));
        return Some((summary, true, sender));
    }

    // Unwrap `<teammate-message teammate_id="...">body</teammate-message>`.
    if let Some(start) = trimmed.find("<teammate-message")
        && let Some(gt) = trimmed[start..].find('>')
        && let Some(end) = trimmed[start + gt + 1..].find("</teammate-message>")
    {
        let header = &trimmed[start..start + gt];
        let body = trimmed[start + gt + 1..start + gt + 1 + end].trim();
        let sender = header
            .find("teammate_id=\"")
            .map(|p| {
                let rest = &header[p + "teammate_id=\"".len()..];
                rest.split('"').next().unwrap_or("teammate").to_string()
            })
            .unwrap_or_else(|| "teammate".into());
        if !body.is_empty() {
            return Some((body.to_string(), true, sender));
        }
        return None;
    }

    let mut out = trimmed.to_string();
    for tag in [
        "system-reminder",
        "local-command-caveat",
        "local-command-stdout",
        "local-command-stderr",
    ] {
        out = strip_tag_block(&out, tag);
    }
    let cleaned = out.trim();
    if cleaned.is_empty() {
        return None;
    }
    let (is_peer, peer_from, body) = detect_peer_message(cleaned);
    let final_text = body.trim().to_string();
    (!final_text.is_empty()).then_some((final_text, is_peer, peer_from))
}

pub(super) fn parse_args_value(raw: Option<&Value>) -> Option<Value> {
    let val = raw?;
    if val.is_object() || val.is_array() {
        return Some(val.clone());
    }
    if let Some(s) = val.as_str() {
        let trimmed = s.trim();
        if (trimmed.starts_with('{') || trimmed.starts_with('['))
            && let Ok(parsed) = serde_json::from_str::<Value>(trimmed)
        {
            return Some(parsed);
        }
    }
    None
}

pub(super) fn summarize_tool_call(
    name: &str,
    args: Option<&Value>,
    raw_input: Option<&Value>,
) -> String {
    if let Some(obj) = args.and_then(Value::as_object) {
        if let Some(summary) = obj.get("toolSummary").and_then(Value::as_str)
            && !summary.trim().is_empty()
        {
            return summary.trim().to_string();
        }
        for key in [
            "CommandLine",
            "command",
            "cmd",
            "TargetFile",
            "AbsolutePath",
            "file_path",
            "path",
            "Path",
            "SearchPath",
            "pattern",
            "Query",
            "query",
            "url",
            "Url",
            "description",
            "Description",
            "name",
            "Name",
            "prompt",
            "Prompt",
        ] {
            if let Some(s) = obj.get(key).and_then(Value::as_str)
                && !s.trim().is_empty()
            {
                return truncate_chars(s.trim().lines().next().unwrap_or(s.trim()), 140);
            }
        }
    }
    if let Some(s) = raw_input.and_then(Value::as_str)
        && !s.trim().is_empty()
    {
        return truncate_chars(s.trim().lines().next().unwrap_or(s.trim()), 140);
    }
    name.to_string()
}
