use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum TranscriptKind {
    Prompt,
    Thinking,
    Tool,
    Reply,
    Media,
    Error,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TranscriptItem {
    pub id: String,
    pub kind: TranscriptKind,
    pub title: String,
    pub text: String,
    pub media_path: Option<String>,
    pub timestamp: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ParsedTranscript {
    pub harness: String,
    pub raw_model: String,
    pub model: String,
    pub effort: String,
    pub items: Vec<TranscriptItem>,
}

/// Normalizes a raw CLI/API model ID into `(concise_model, effort)`.
/// Examples:
/// - `gemini-4-neon-xhigh` -> `("Neon", "xhigh")`
/// - `claude-opus-5-5` -> `("Opus 5.5", "")`
/// - `gpt-6.2-astra` -> `("Astra", "")`
pub fn normalize_model_display(raw_model: &str, explicit_effort: &str) -> (String, String) {
    let trimmed = raw_model.trim();
    if trimmed.is_empty() || trimmed.starts_with("MODEL_PLACEHOLDER") {
        return (String::new(), normalize_effort(explicit_effort));
    }

    let mut effort = normalize_effort(explicit_effort);
    let mut cleaned = trimmed.to_string();

    // Strip trailing "(Extra High)" / "(Medium)" notes from display names.
    if let Some(open) = cleaned.rfind('(')
        && cleaned.ends_with(')')
    {
        let inside = &cleaned[open + 1..cleaned.len() - 1];
        let parsed = normalize_effort(inside);
        if !parsed.is_empty() && effort.is_empty() {
            effort = parsed;
        }
        cleaned.truncate(open);
        cleaned = cleaned.trim().to_string();
    }

    // Strip bracketed context notes like "[1m]".
    if let Some(b_open) = cleaned.find('[') {
        cleaned.truncate(b_open);
        cleaned = cleaned.trim().to_string();
    }

    let mut tokens: Vec<&str> = cleaned
        .split(|c: char| c == '-' || c == '_' || c == '/' || c.is_whitespace())
        .filter(|t| !t.is_empty())
        .collect();

    if tokens.is_empty() {
        return (String::new(), effort);
    }

    if tokens.len() > 1 {
        let last_effort = normalize_effort(tokens[tokens.len() - 1]);
        if !last_effort.is_empty() {
            if effort.is_empty() {
                effort = last_effort;
            }
            tokens.pop();
        }
    }

    // Drop vendor prefix ("gemini", "claude", "gpt", "openai", "anthropic", "google").
    if tokens.len() > 1 {
        let first = tokens[0].to_ascii_lowercase();
        let is_vendor = matches!(
            first.as_str(),
            "gemini" | "claude" | "gpt" | "openai" | "anthropic" | "google"
        );
        if is_vendor {
            tokens.remove(0);
        }
    }

    // Drop leading major/minor version token before a codename (e.g. "4" in "4 neon", "6.2" in "6.2 astra").
    if tokens.len() > 1 && is_version_token(tokens[0]) && !is_version_token(tokens[1]) {
        tokens.remove(0);
    }

    // Join version pairs like ["opus", "5", "5"] -> "Opus 5.5".
    let mut out_parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < tokens.len() {
        if i + 1 < tokens.len()
            && tokens[i].chars().all(|c| c.is_ascii_digit())
            && tokens[i + 1].chars().all(|c| c.is_ascii_digit())
        {
            out_parts.push(format!("{}.{}", tokens[i], tokens[i + 1]));
            i += 2;
        } else {
            out_parts.push(capitalize_word(tokens[i]));
            i += 1;
        }
    }

    (out_parts.join(" "), effort)
}

pub fn normalize_effort(raw: &str) -> String {
    let compact: String = raw
        .trim()
        .to_ascii_lowercase()
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-' && *c != '_')
        .collect();
    match compact.as_str() {
        "minimal" => "minimal".into(),
        "low" => "low".into(),
        "med" | "medium" => "medium".into(),
        "high" => "high".into(),
        "xhigh" | "extrahigh" => "xhigh".into(),
        "max" => "max".into(),
        _ => String::new(),
    }
}

fn is_version_token(tok: &str) -> bool {
    !tok.is_empty()
        && tok
            .split('.')
            .all(|p| !p.is_empty() && p.chars().all(|c| c.is_ascii_digit()))
}

fn capitalize_word(w: &str) -> String {
    let mut chars = w.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
        None => String::new(),
    }
}

/// Extracts `<USER_REQUEST>...</USER_REQUEST>` if present, otherwise strips
/// Antigravity metadata tags (`<ADDITIONAL_METADATA>`, `<USER_SETTINGS_CHANGE>`).
fn extract_agy_user_text(content: &str) -> String {
    if let Some(start) = content.find("<USER_REQUEST>")
        && let Some(end) = content[start + 14..].find("</USER_REQUEST>")
    {
        return content[start + 14..start + 14 + end].trim().to_string();
    }
    let mut out = content.to_string();
    for tag in ["ADDITIONAL_METADATA", "USER_SETTINGS_CHANGE", "SYSTEM_MESSAGE"] {
        let open = format!("<{tag}>");
        let close = format!("</{tag}>");
        while let (Some(s), Some(e)) = (out.find(&open), out.find(&close)) {
            if e + close.len() <= out.len() && s < e {
                out.replace_range(s..e + close.len(), "");
            } else {
                break;
            }
        }
    }
    out.trim().to_string()
}

pub fn detect_harness_from_path(path: &Path) -> &'static str {
    let s = path.to_string_lossy();
    if s.contains("antigravity-cli") || s.ends_with("transcript.jsonl") || s.ends_with("transcript_full.jsonl") {
        "agy"
    } else if s.contains(".codex") {
        "codex"
    } else if s.contains(".omp") {
        "omp"
    } else {
        "claude"
    }
}

/// Parses a JSONL transcript file for `agy`, `claude`, `codex`, or `omp`.
/// Always derives `(model, effort)` strictly from this session's own records.
pub fn parse_transcript_file(
    path: &Path,
    harness_hint: Option<&str>,
    max_items: usize,
) -> Result<ParsedTranscript, String> {
    let file = File::open(path).map_err(|e| format!("open {}: {e}", path.display()))?;
    let reader = BufReader::new(file);
    let harness = harness_hint
        .filter(|h| !h.is_empty())
        .unwrap_or_else(|| detect_harness_from_path(path))
        .to_string();

    let mut result = ParsedTranscript {
        harness: harness.clone(),
        ..Default::default()
    };

    for (line_idx, line_res) in reader.lines().enumerate() {
        let Ok(line) = line_res else { continue };
        let trimmed = line.trim();
        if trimmed.is_empty() || !trimmed.starts_with('{') {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        match harness.as_str() {
            "agy" => parse_agy_record(&val, line_idx, &mut result),
            "codex" => parse_codex_record(&val, line_idx, &mut result),
            _ => parse_claude_or_omp_record(&val, line_idx, &mut result),
        }
    }

    if max_items > 0 && result.items.len() > max_items {
        let keep_from = result.items.len() - max_items;
        result.items = result.items.split_off(keep_from);
    }

    Ok(result)
}

fn parse_agy_record(val: &Value, idx: usize, out: &mut ParsedTranscript) {
    let kind = val.get("type").and_then(Value::as_str).unwrap_or("");
    let ts = val.get("created_at").and_then(Value::as_str).map(String::from);
    let step_id = val
        .get("step_index")
        .and_then(Value::as_i64)
        .map(|s| format!("step:{s}"))
        .unwrap_or_else(|| format!("line:{idx}"));

    if kind == "USER_INPUT" {
        let content = val.get("content").and_then(Value::as_str).unwrap_or("");
        let text = extract_agy_user_text(content);
        if !text.is_empty() {
            out.items.push(TranscriptItem {
                id: step_id.clone(),
                kind: TranscriptKind::Prompt,
                title: "You".into(),
                text,
                media_path: None,
                timestamp: ts.clone(),
            });
        }
        if let Some(media) = val.get("media").and_then(Value::as_array) {
            for (m_idx, m) in media.iter().enumerate() {
                if let Some(uri) = m.get("uri").and_then(Value::as_str) {
                    let local = uri.strip_prefix("file://").unwrap_or(uri).to_string();
                    out.items.push(TranscriptItem {
                        id: format!("{step_id}:m{m_idx}"),
                        kind: TranscriptKind::Media,
                        title: "Attachment".into(),
                        text: local.clone(),
                        media_path: Some(local),
                        timestamp: ts.clone(),
                    });
                }
            }
        }
    } else if kind == "PLANNER_RESPONSE" {
        if let Some(raw_model) = val.get("model").and_then(Value::as_str)
            && !raw_model.trim().is_empty()
            && !raw_model.starts_with("MODEL_PLACEHOLDER")
        {
            out.raw_model = raw_model.trim().to_string();
            let (m, e) = normalize_model_display(raw_model, "");
            if !m.is_empty() {
                out.model = m;
            }
            if !e.is_empty() {
                out.effort = e;
            }
        }
        if let Some(thinking) = val.get("thinking").and_then(Value::as_str)
            && !thinking.trim().is_empty()
        {
            out.items.push(TranscriptItem {
                id: format!("{step_id}:think"),
                kind: TranscriptKind::Thinking,
                title: "Thought".into(),
                text: thinking.trim().chars().take(4000).collect(),
                media_path: None,
                timestamp: ts.clone(),
            });
        }
        if let Some(calls) = val.get("tool_calls").and_then(Value::as_array) {
            for (c_idx, call) in calls.iter().enumerate() {
                let name = call.get("name").and_then(Value::as_str).unwrap_or("tool");
                let summary = call
                    .get("args")
                    .and_then(|a| a.get("toolSummary"))
                    .and_then(Value::as_str)
                    .unwrap_or(name);
                out.items.push(TranscriptItem {
                    id: format!("{step_id}:tool:{c_idx}"),
                    kind: TranscriptKind::Tool,
                    title: name.to_string(),
                    text: summary.to_string(),
                    media_path: None,
                    timestamp: ts.clone(),
                });
            }
        }
        if let Some(reply) = val.get("content").and_then(Value::as_str)
            && !reply.trim().is_empty()
        {
            out.items.push(TranscriptItem {
                id: format!("{step_id}:reply"),
                kind: TranscriptKind::Reply,
                title: "Assistant".into(),
                text: reply.trim().to_string(),
                media_path: None,
                timestamp: ts,
            });
        }
    }
}

fn parse_claude_or_omp_record(val: &Value, idx: usize, out: &mut ParsedTranscript) {
    let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
    let id = val
        .get("uuid")
        .and_then(Value::as_str)
        .map(String::from)
        .unwrap_or_else(|| format!("line:{idx}"));
    let ts = val.get("timestamp").and_then(Value::as_str).map(String::from);

    if let Some(msg) = val.get("message") {
        if let Some(raw_model) = msg.get("model").and_then(Value::as_str) {
            out.raw_model = raw_model.trim().to_string();
            let (m, e) = normalize_model_display(raw_model, "");
            if !m.is_empty() {
                out.model = m;
            }
            if !e.is_empty() {
                out.effort = e;
            }
        }
        let content = msg.get("content");
        if rec_type == "user" {
            if let Some(text) = content.and_then(Value::as_str)
                && !text.trim().is_empty()
            {
                out.items.push(TranscriptItem {
                    id,
                    kind: TranscriptKind::Prompt,
                    title: "You".into(),
                    text: text.trim().to_string(),
                    media_path: None,
                    timestamp: ts,
                });
            }
        } else if rec_type == "assistant" {
            if let Some(arr) = content.and_then(Value::as_array) {
                for (b_idx, block) in arr.iter().enumerate() {
                    let btype = block.get("type").and_then(Value::as_str).unwrap_or("");
                    if btype == "thinking"
                        && let Some(t) = block.get("thinking").and_then(Value::as_str)
                        && !t.trim().is_empty()
                    {
                        out.items.push(TranscriptItem {
                            id: format!("{id}:t{b_idx}"),
                            kind: TranscriptKind::Thinking,
                            title: "Thought".into(),
                            text: t.trim().chars().take(4000).collect(),
                            media_path: None,
                            timestamp: ts.clone(),
                        });
                    } else if btype == "tool_use" {
                        let name = block.get("name").and_then(Value::as_str).unwrap_or("tool");
                        out.items.push(TranscriptItem {
                            id: format!("{id}:u{b_idx}"),
                            kind: TranscriptKind::Tool,
                            title: name.to_string(),
                            text: name.to_string(),
                            media_path: None,
                            timestamp: ts.clone(),
                        });
                    } else if btype == "text"
                        && let Some(t) = block.get("text").and_then(Value::as_str)
                        && !t.trim().is_empty()
                    {
                        out.items.push(TranscriptItem {
                            id: format!("{id}:r{b_idx}"),
                            kind: TranscriptKind::Reply,
                            title: "Assistant".into(),
                            text: t.trim().to_string(),
                            media_path: None,
                            timestamp: ts.clone(),
                        });
                    }
                }
            }
        }
    }
}

fn parse_codex_record(val: &Value, idx: usize, out: &mut ParsedTranscript) {
    let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
    let id = val
        .get("id")
        .and_then(Value::as_str)
        .map(String::from)
        .unwrap_or_else(|| format!("line:{idx}"));
    let ts = val.get("timestamp").and_then(Value::as_str).map(String::from);
    let payload = val.get("payload").unwrap_or(val);

    if rec_type == "turn_context" {
        let raw_model = payload.get("model").and_then(Value::as_str).unwrap_or("");
        let raw_effort = payload
            .get("effort")
            .or_else(|| payload.get("reasoning_effort"))
            .and_then(Value::as_str)
            .unwrap_or("");
        if !raw_model.is_empty() {
            out.raw_model = raw_model.to_string();
            let (m, e) = normalize_model_display(raw_model, raw_effort);
            if !m.is_empty() {
                out.model = m;
            }
            if !e.is_empty() {
                out.effort = e;
            }
        }
        return;
    }

    if rec_type == "response_item" {
        let role = payload.get("role").and_then(Value::as_str).unwrap_or("");
        if let Some(arr) = payload.get("content").and_then(Value::as_array) {
            for (c_idx, chunk) in arr.iter().enumerate() {
                if let Some(text) = chunk.get("text").and_then(Value::as_str)
                    && !text.trim().is_empty()
                {
                    let kind = if role == "user" {
                        TranscriptKind::Prompt
                    } else {
                        TranscriptKind::Reply
                    };
                    out.items.push(TranscriptItem {
                        id: format!("{id}:{c_idx}"),
                        kind,
                        title: if role == "user" { "You" } else { "Assistant" }.into(),
                        text: text.trim().to_string(),
                        media_path: None,
                        timestamp: ts.clone(),
                    });
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn normalizes_models_and_efforts_across_harnesses() {
        assert_eq!(
            normalize_model_display("gemini-4-neon-xhigh", ""),
            ("Neon".into(), "xhigh".into())
        );
        assert_eq!(
            normalize_model_display("Gemini 4 Hydrogen (Medium)", ""),
            ("Hydrogen".into(), "medium".into())
        );
        assert_eq!(
            normalize_model_display("claude-opus-5-5", "high"),
            ("Opus 5.5".into(), "high".into())
        );
        assert_eq!(
            normalize_model_display("gpt-6.2-astra", "high"),
            ("Astra".into(), "high".into())
        );
    }

    #[test]
    fn parses_agy_claude_and_codex_transcripts() {
        let dir = std::env::temp_dir();

        let agy_path = dir.join("lapis_core_test_agy.jsonl");
        {
            let mut f = File::create(&agy_path).unwrap();
            writeln!(
                f,
                r#"{{"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>\nFix parser\n</USER_REQUEST>"}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","thinking":"Checking","content":"Fixed."}}"#
            )
            .unwrap();
        }
        let agy = parse_transcript_file(&agy_path, Some("agy"), 50).unwrap();
        assert_eq!((agy.model.as_str(), agy.effort.as_str()), ("Neon", "xhigh"));
        assert_eq!(agy.items.len(), 3);
        assert_eq!(agy.items[0].text, "Fix parser");
        assert_eq!(agy.items[2].text, "Fixed.");
        let _ = std::fs::remove_file(&agy_path);

        let claude_path = dir.join("lapis_core_test_claude.jsonl");
        {
            let mut f = File::create(&claude_path).unwrap();
            writeln!(
                f,
                r#"{{"uuid":"u1","type":"user","message":{{"content":"Run tests"}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"uuid":"a1","type":"assistant","message":{{"model":"claude-opus-5-5","content":[{{"type":"text","text":"All green."}}]}}}}"#
            )
            .unwrap();
        }
        let claude = parse_transcript_file(&claude_path, Some("claude"), 50).unwrap();
        assert_eq!(claude.model, "Opus 5.5");
        assert_eq!(claude.items.len(), 2);
        let _ = std::fs::remove_file(&claude_path);

        let codex_path = dir.join("lapis_core_test_codex.jsonl");
        {
            let mut f = File::create(&codex_path).unwrap();
            writeln!(
                f,
                r#"{{"type":"turn_context","payload":{{"model":"gpt-6.2-astra","effort":"high"}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"id":"c1","type":"response_item","payload":{{"role":"assistant","content":[{{"text":"Done."}}]}}}}"#
            )
            .unwrap();
        }
        let codex = parse_transcript_file(&codex_path, Some("codex"), 50).unwrap();
        assert_eq!((codex.model.as_str(), codex.effort.as_str()), ("Astra", "high"));
        assert_eq!(codex.items.len(), 1);
        let _ = std::fs::remove_file(&codex_path);
    }
}
