use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};

const AGY_BOILERPLATE_THOUGHT: &str = "I'm thinking through how to approach this.";
const MAX_LIVE_THOUGHT_CHARS: usize = 240;
const MAX_DIFF_PREVIEW_LINES: usize = 40;
const MAX_DISCOVERED_MEDIA: usize = 8;
const MAX_TERMINAL_ERROR_LINES: usize = 3;
const MAX_TERMINAL_ERROR_CHARS: usize = 400;

const MEDIA_EXTENSIONS: &[&str] = &[
    ".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".mp4", ".mov", ".webm", ".mp3", ".wav",
    ".m4a", ".pdf",
];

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
pub struct RunningTaskDto {
    pub id: String,
    pub kind: String,
    pub title: String,
    pub subtitle: String,
    pub model: String,
    pub started_at_ms: u64,
    pub step_count: u32,
    pub status: String,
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
    #[serde(default)]
    pub duration_ms: u64,
    #[serde(default)]
    pub added_lines: u32,
    #[serde(default)]
    pub removed_lines: u32,
    #[serde(default)]
    pub is_peer: bool,
    #[serde(default)]
    pub peer_from: String,
    #[serde(default)]
    pub steered: bool,
    #[serde(default)]
    pub tool_name: String,
    #[serde(default)]
    pub diff_preview: String,
    #[serde(default)]
    pub status: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ParsedTranscript {
    pub harness: String,
    pub raw_model: String,
    pub model: String,
    pub effort: String,
    pub items: Vec<TranscriptItem>,
    #[serde(default)]
    pub running_tasks: Vec<RunningTaskDto>,
    #[serde(default)]
    pub live_thought: String,
    #[serde(default)]
    pub work_started_at_ms: u64,
    #[serde(default)]
    pub active_step_count: u32,
    #[serde(default)]
    pub queue_mode: String,
}

#[derive(Default)]
struct ParseState {
    item_timestamps_ms: Vec<u64>,
    pending_tools: HashMap<String, (usize, u64, bool)>,
    pending_tasks: Vec<RunningTaskState>,
    turn_in_progress: bool,
    turn_started_at_ms: u64,
    discovered_media_count: usize,
    seen_media_paths: HashSet<String>,
    agy_queue_mode: Option<String>,
}

#[derive(Clone)]
struct RunningTaskState {
    dto: RunningTaskDto,
    aliases: Vec<String>,
    background: bool,
}

#[derive(Default)]
struct DiffMetrics {
    added_lines: u32,
    removed_lines: u32,
    diff_preview: String,
}

fn new_item(
    id: String,
    kind: TranscriptKind,
    title: String,
    text: String,
    timestamp: Option<String>,
) -> TranscriptItem {
    TranscriptItem {
        id,
        kind,
        title,
        text,
        media_path: None,
        timestamp,
        duration_ms: 0,
        added_lines: 0,
        removed_lines: 0,
        is_peer: false,
        peer_from: String::new(),
        steered: false,
        tool_name: String::new(),
        diff_preview: String::new(),
        status: "done".into(),
    }
}

fn push_item(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    item: TranscriptItem,
    ts_ms: u64,
) -> usize {
    let idx = out.items.len();
    out.items.push(item);
    state.item_timestamps_ms.push(ts_ms);
    idx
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

    if tokens.len() > 1 && is_version_token(tokens[0]) && !is_version_token(tokens[1]) {
        tokens.remove(0);
    }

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

fn update_model_from_raw(out: &mut ParsedTranscript, raw_model: &str, explicit_effort: &str) {
    let trimmed = raw_model.trim();
    if trimmed.is_empty() || trimmed.starts_with("MODEL_PLACEHOLDER") {
        let e = normalize_effort(explicit_effort);
        if !e.is_empty() {
            out.effort = e;
        }
        return;
    }
    out.raw_model = trimmed.to_string();
    let (m, e) = normalize_model_display(trimmed, explicit_effort);
    if !m.is_empty() {
        out.model = m;
    }
    if !e.is_empty() {
        out.effort = e;
    }
}

fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = y - if m <= 2 { 1 } else { 0 };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

fn parse_timestamp_str_ms(raw: &str) -> Option<u64> {
    let s = raw.trim();
    if s.is_empty() {
        return None;
    }
    if let Ok(num) = s.parse::<u64>() {
        return Some(normalize_epoch_number(num));
    }
    if let Ok(num) = s.parse::<f64>()
        && num.is_finite()
        && num > 0.0
    {
        return Some(if num > 1e11 {
            num as u64
        } else if num > 1e9 {
            (num * 1000.0) as u64
        } else {
            num as u64
        });
    }

    // ISO-8601: YYYY-MM-DD[T ]HH:MM:SS(.frac)?(Z|[+-]HH:?MM)?
    let bytes = s.as_bytes();
    if bytes.len() < 19 {
        return None;
    }
    let sep = bytes[10];
    if bytes[4] != b'-'
        || bytes[7] != b'-'
        || (sep != b'T' && sep != b't' && sep != b' ')
        || bytes[13] != b':'
        || bytes[16] != b':'
    {
        return None;
    }

    let year: i64 = s[0..4].parse().ok()?;
    let month: i64 = s[5..7].parse().ok()?;
    let day: i64 = s[8..10].parse().ok()?;
    let hour: i64 = s[11..13].parse().ok()?;
    let min: i64 = s[14..16].parse().ok()?;
    let sec: i64 = s[17..19].parse().ok()?;
    if !(1..=12).contains(&month)
        || !(1..=31).contains(&day)
        || !(0..=23).contains(&hour)
        || !(0..=59).contains(&min)
        || !(0..=60).contains(&sec)
    {
        return None;
    }

    let mut rest = &s[19..];
    let mut millis: u64 = 0;
    if let Some(after_dot) = rest.strip_prefix('.') {
        let digits_len = after_dot
            .bytes()
            .take_while(|b| b.is_ascii_digit())
            .count();
        let frac_str = &after_dot[..digits_len];
        if !frac_str.is_empty() {
            let mut m = [b'0'; 3];
            for (idx, b) in frac_str.bytes().take(3).enumerate() {
                m[idx] = b;
            }
            millis = std::str::from_utf8(&m).ok()?.parse().ok()?;
        }
        rest = &after_dot[digits_len..];
    }

    let mut offset_secs: i64 = 0;
    if let Some(sign_byte) = rest.as_bytes().first()
        && (*sign_byte == b'+' || *sign_byte == b'-')
    {
        let sign = if *sign_byte == b'-' { -1 } else { 1 };
        let tz = &rest[1..];
        let digits: String = tz.chars().filter(|c| c.is_ascii_digit()).collect();
        if digits.len() >= 2 {
            let tz_h: i64 = digits[0..2].parse().ok()?;
            let tz_m: i64 = if digits.len() >= 4 {
                digits[2..4].parse().ok()?
            } else {
                0
            };
            offset_secs = sign * (tz_h * 3600 + tz_m * 60);
        }
    }

    let days = days_from_civil(year, month, day);
    let total_secs = days * 86_400 + hour * 3600 + min * 60 + sec - offset_secs;
    if total_secs < 0 {
        return None;
    }
    Some((total_secs as u64) * 1000 + millis)
}

fn normalize_epoch_number(n: u64) -> u64 {
    if n >= 10_000_000_000 {
        n
    } else if n >= 1_000_000_000 {
        n * 1000
    } else {
        n
    }
}

fn parse_timestamp_value(val: &Value) -> (Option<String>, u64) {
    if let Some(s) = val.as_str() {
        let ms = parse_timestamp_str_ms(s).unwrap_or(0);
        return (Some(s.to_string()), ms);
    }
    if let Some(n) = val.as_u64() {
        let ms = normalize_epoch_number(n);
        return (Some(ms.to_string()), ms);
    }
    if let Some(n) = val.as_i64()
        && n > 0
    {
        let ms = normalize_epoch_number(n as u64);
        return (Some(ms.to_string()), ms);
    }
    (None, 0)
}

fn extract_record_timestamp(primary: Option<&Value>, fallback: Option<&Value>) -> (Option<String>, u64) {
    for candidate in [primary, fallback].into_iter().flatten() {
        let (s, ms) = parse_timestamp_value(candidate);
        if s.is_some() || ms > 0 {
            return (s, ms);
        }
    }
    (None, 0)
}

fn extract_explicit_duration_ms(val: &Value) -> u64 {
    for key in [
        "duration_ms",
        "durationMs",
        "elapsed_ms",
        "elapsedMs",
        "execution_time_ms",
        "duration",
    ] {
        if let Some(n) = val.get(key).and_then(Value::as_u64) {
            return n;
        }
        if let Some(f) = val.get(key).and_then(Value::as_f64)
            && f.is_finite()
            && f > 0.0
        {
            return f.round() as u64;
        }
    }
    0
}

fn strip_agy_boilerplate(raw: &str) -> String {
    let mut cleaned = raw.trim().to_string();
    loop {
        let trimmed = cleaned.trim_start();
        if let Some(rest) = trimmed.strip_prefix(AGY_BOILERPLATE_THOUGHT) {
            cleaned = rest.trim().to_string();
        } else {
            break;
        }
    }
    cleaned.replace(AGY_BOILERPLATE_THOUGHT, "").trim().to_string()
}

fn format_live_thought(raw: &str) -> String {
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

fn truncate_chars(s: &str, max_chars: usize) -> String {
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

fn strip_tag_block(input: &str, tag: &str) -> String {
    let mut out = input.to_string();
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    while let (Some(s), Some(e)) = (out.find(&open), out.find(&close)) {
        if e + close.len() <= out.len() && s < e {
            out.replace_range(s..e + close.len(), "");
        } else {
            break;
        }
    }
    out
}

fn extract_tag_inner<'a>(input: &'a str, tag: &str) -> Option<&'a str> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let s = input.find(&open)?;
    let body_start = s + open.len();
    let e = input[body_start..].find(&close)?;
    Some(input[body_start..body_start + e].trim())
}

fn detect_peer_message(text: &str) -> (bool, String, String) {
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

fn clean_sender_token(raw: &str) -> String {
    let trimmed = raw.trim_start().trim_start_matches(['"', '\'', '[']);
    let end = trimmed
        .find(|c: char| c.is_whitespace() || matches!(c, ']' | ',' | ';' | ':' | '"' | '\'' | '<'))
        .unwrap_or(trimmed.len());
    trimmed[..end].trim().to_string()
}

/// Extracts `<USER_REQUEST>...</USER_REQUEST>` if present, otherwise strips
/// Antigravity metadata tags (`<ADDITIONAL_METADATA>`, `<USER_SETTINGS_CHANGE>`).
/// Preserves peer messages wrapped in `<SYSTEM_MESSAGE>`.
fn extract_agy_user_input(content: &str) -> (String, bool, String) {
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
    for tag in ["ADDITIONAL_METADATA", "USER_SETTINGS_CHANGE", "SYSTEM_MESSAGE"] {
        out = strip_tag_block(&out, tag);
    }
    let cleaned = out.trim().to_string();
    let (is_peer, peer_from, body) = detect_peer_message(&cleaned);
    if is_peer {
        (body, true, peer_from)
    } else {
        (cleaned, false, String::new())
    }
}

fn parse_args_value(raw: Option<&Value>) -> Option<Value> {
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

fn summarize_tool_call(name: &str, args: Option<&Value>, raw_input: Option<&Value>) -> String {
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

fn looks_like_unified_diff(text: &str) -> bool {
    text.contains("diff --git ")
        || text.starts_with("@@ ")
        || text.contains("\n@@ ")
        || text.contains("*** Begin Patch")
        || text.contains("*** Update File:")
        || (text.contains("--- ") && text.contains("\n+++ "))
}

fn parse_unified_diff_text(text: &str) -> DiffMetrics {
    let mut metrics = DiffMetrics::default();
    let mut preview_lines: Vec<String> = Vec::new();
    let mut in_diff = false;

    for line in text.lines() {
        let is_header = line.starts_with("diff --git ")
            || line.starts_with("@@ ")
            || line.starts_with("--- ")
            || line.starts_with("+++ ")
            || line.starts_with("*** Begin Patch")
            || line.starts_with("*** Update File:")
            || line.starts_with("*** Add File:")
            || line.starts_with("*** Delete File:");
        if is_header {
            in_diff = true;
        }
        if !in_diff {
            continue;
        }
        if line.starts_with("*** End Patch") {
            if preview_lines.len() < MAX_DIFF_PREVIEW_LINES {
                preview_lines.push(line.to_string());
            }
            break;
        }

        let is_meta = is_header
            || line.starts_with("index ")
            || line.starts_with("new file mode")
            || line.starts_with("deleted file mode")
            || line.starts_with("*** End of File")
            || line.starts_with("\\ No newline");

        if !is_meta {
            if line.starts_with('+') {
                metrics.added_lines += 1;
            } else if line.starts_with('-') {
                metrics.removed_lines += 1;
            }
        }

        if preview_lines.len() < MAX_DIFF_PREVIEW_LINES {
            preview_lines.push(truncate_chars(line, 200));
        }
    }

    metrics.diff_preview = preview_lines.join("\n");
    metrics
}

fn diff_old_new_pair(old: &str, new: &str) -> DiffMetrics {
    let old_lines: Vec<&str> = if old.is_empty() {
        Vec::new()
    } else {
        old.lines().collect()
    };
    let new_lines: Vec<&str> = if new.is_empty() {
        Vec::new()
    } else {
        new.lines().collect()
    };

    if old_lines.is_empty() && new_lines.is_empty() {
        return DiffMetrics::default();
    }

    if old_lines.len() * new_lines.len() > 250_000 {
        let mut preview = Vec::new();
        for l in old_lines.iter().take(MAX_DIFF_PREVIEW_LINES / 2) {
            preview.push(format!("-{}", truncate_chars(l, 198)));
        }
        for l in new_lines
            .iter()
            .take(MAX_DIFF_PREVIEW_LINES.saturating_sub(preview.len()))
        {
            preview.push(format!("+{}", truncate_chars(l, 198)));
        }
        return DiffMetrics {
            added_lines: new_lines.len() as u32,
            removed_lines: old_lines.len() as u32,
            diff_preview: preview.join("\n"),
        };
    }

    // Standard LCS DP table over lines for accurate added/removed counts and unified preview.
    let m = old_lines.len();
    let n = new_lines.len();
    let stride = n + 1;
    let mut dp = vec![0u32; (m + 1) * stride];
    for i in (0..m).rev() {
        for j in (0..n).rev() {
            dp[i * stride + j] = if old_lines[i] == new_lines[j] {
                dp[(i + 1) * stride + (j + 1)] + 1
            } else {
                dp[(i + 1) * stride + j].max(dp[i * stride + (j + 1)])
            };
        }
    }

    let mut i = 0;
    let mut j = 0;
    let mut metrics = DiffMetrics::default();
    let mut preview: Vec<String> = Vec::new();

    while i < m && j < n {
        if old_lines[i] == new_lines[j] {
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!(" {}", truncate_chars(old_lines[i], 198)));
            }
            i += 1;
            j += 1;
        } else if dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)] {
            metrics.removed_lines += 1;
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!("-{}", truncate_chars(old_lines[i], 198)));
            }
            i += 1;
        } else {
            metrics.added_lines += 1;
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!("+{}", truncate_chars(new_lines[j], 198)));
            }
            j += 1;
        }
    }
    while i < m {
        metrics.removed_lines += 1;
        if preview.len() < MAX_DIFF_PREVIEW_LINES {
            preview.push(format!("-{}", truncate_chars(old_lines[i], 198)));
        }
        i += 1;
    }
    while j < n {
        metrics.added_lines += 1;
        if preview.len() < MAX_DIFF_PREVIEW_LINES {
            preview.push(format!("+{}", truncate_chars(new_lines[j], 198)));
        }
        j += 1;
    }

    metrics.diff_preview = preview.join("\n");
    metrics
}

fn merge_diff_metrics(into: &mut DiffMetrics, part: DiffMetrics) {
    into.added_lines += part.added_lines;
    into.removed_lines += part.removed_lines;
    if !part.diff_preview.is_empty() {
        let mut lines: Vec<String> = if into.diff_preview.is_empty() {
            Vec::new()
        } else {
            into.diff_preview.lines().map(String::from).collect()
        };
        for l in part.diff_preview.lines() {
            if lines.len() >= MAX_DIFF_PREVIEW_LINES {
                break;
            }
            lines.push(l.to_string());
        }
        into.diff_preview = lines.join("\n");
    }
}

fn extract_edit_pair(obj: &serde_json::Map<String, Value>) -> Option<(&str, &str)> {
    for (old_k, new_k) in [
        ("Target", "Replacement"),
        ("TargetContent", "ReplacementContent"),
        ("old_string", "new_string"),
        ("oldString", "newString"),
        ("old_text", "new_text"),
        ("oldText", "newText"),
    ] {
        let old = obj.get(old_k).and_then(Value::as_str);
        let new = obj.get(new_k).and_then(Value::as_str);
        if old.is_some() || new.is_some() {
            return Some((old.unwrap_or(""), new.unwrap_or("")));
        }
    }
    None
}

fn is_write_tool_name(name: &str) -> bool {
    matches!(
        name.to_ascii_lowercase().as_str(),
        "write_file" | "write" | "write_to_file" | "create_file"
    )
}

fn extract_diff_from_tool(
    tool_name: &str,
    args: Option<&Value>,
    raw_input: Option<&Value>,
) -> DiffMetrics {
    if let Some(raw_str) = raw_input.and_then(Value::as_str)
        && looks_like_unified_diff(raw_str)
    {
        return parse_unified_diff_text(raw_str);
    }

    let Some(obj) = args.and_then(Value::as_object) else {
        return DiffMetrics::default();
    };

    for key in ["diff", "patch", "unified_diff", "input"] {
        if let Some(s) = obj.get(key).and_then(Value::as_str)
            && looks_like_unified_diff(s)
        {
            return parse_unified_diff_text(s);
        }
    }

    if let Some((old, new)) = extract_edit_pair(obj) {
        return diff_old_new_pair(old, new);
    }

    let mut combined = DiffMetrics::default();
    for arr_key in ["edits", "ReplacementChunks", "chunks"] {
        if let Some(arr) = obj.get(arr_key).and_then(Value::as_array) {
            for entry in arr {
                if let Some(eobj) = entry.as_object()
                    && let Some((old, new)) = extract_edit_pair(eobj)
                {
                    merge_diff_metrics(&mut combined, diff_old_new_pair(old, new));
                }
            }
        }
    }
    if combined.added_lines > 0 || combined.removed_lines > 0 || !combined.diff_preview.is_empty() {
        return combined;
    }

    if is_write_tool_name(tool_name) {
        for key in ["CodeContent", "content", "Content", "text"] {
            if let Some(content) = obj.get(key).and_then(Value::as_str)
                && !content.is_empty()
            {
                return diff_old_new_pair("", content);
            }
        }
    }

    DiffMetrics::default()
}

fn is_subagent_tool(name: &str) -> bool {
    matches!(
        name,
        "invoke_subagent" | "Agent" | "Task" | "spawn_agent" | "CollabAgentToolCall" | "task"
    )
}

fn is_background_command_tool(name: &str, args: Option<&Value>) -> Option<&'static str> {
    let obj = args.and_then(Value::as_object);
    if name == "Monitor" {
        return Some("monitor");
    }
    if name == "run_command" {
        if let Some(obj) = obj {
            let is_daemon = obj.get("IsDaemon").and_then(Value::as_bool).unwrap_or(false);
            let bg = obj.get("background").and_then(Value::as_bool).unwrap_or(false)
                || obj
                    .get("run_in_background")
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
            let wait_ms = obj
                .get("WaitMsBeforeAsync")
                .and_then(Value::as_u64)
                .unwrap_or(u64::MAX);
            if is_daemon || bg || wait_ms <= 1000 {
                return Some("background");
            }
        }
    }
    if matches!(name, "Bash" | "bash" | "exec_command" | "exec")
        && let Some(obj) = obj
    {
        let bg = obj
            .get("run_in_background")
            .and_then(Value::as_bool)
            .unwrap_or(false)
            || obj.get("background").and_then(Value::as_bool).unwrap_or(false)
            || obj.get("is_background").and_then(Value::as_bool).unwrap_or(false);
        if bg {
            return Some("background");
        }
    }
    None
}

fn register_running_task_if_applicable(
    state: &mut ParseState,
    call_id: &str,
    tool_name: &str,
    args: Option<&Value>,
    summary: &str,
    started_at_ms: u64,
) {
    let obj = args.and_then(Value::as_object);
    if is_subagent_tool(tool_name) {
        let title = obj
            .and_then(|o| {
                ["name", "Name", "nickname", "description", "Description", "subagent_type", "agent_type", "role", "toolSummary"]
                    .iter()
                    .find_map(|k| o.get(*k).and_then(Value::as_str).filter(|s| !s.trim().is_empty()))
            })
            .map(|s| truncate_chars(s.trim(), 80))
            .unwrap_or_else(|| "Subagent".to_string());

        let subtitle = obj
            .and_then(|o| {
                ["prompt", "Prompt", "message", "task", "instructions", "description", "Description"]
                    .iter()
                    .find_map(|k| o.get(*k).and_then(Value::as_str).filter(|s| !s.trim().is_empty()))
            })
            .map(|s| truncate_chars(s.trim().lines().next().unwrap_or(s.trim()), 120))
            .unwrap_or_else(|| summary.to_string());

        let raw_model = obj
            .and_then(|o| o.get("model").or_else(|| o.get("Model")).and_then(Value::as_str))
            .unwrap_or("");
        let (model, _) = normalize_model_display(raw_model, "");
        let bg = obj
            .and_then(|o| {
                o.get("run_in_background")
                    .or_else(|| o.get("background"))
                    .or_else(|| o.get("async"))
                    .and_then(Value::as_bool)
            })
            .unwrap_or(false);

        state.pending_tasks.push(RunningTaskState {
            dto: RunningTaskDto {
                id: call_id.to_string(),
                kind: "subagent".into(),
                title,
                subtitle,
                model,
                started_at_ms,
                step_count: 1,
                status: "running".into(),
            },
            aliases: vec![call_id.to_string()],
            background: bg,
        });
        return;
    }

    if let Some(kind) = is_background_command_tool(tool_name, args) {
        let cmd = obj
            .and_then(|o| {
                ["CommandLine", "command", "cmd", "description", "toolSummary"]
                    .iter()
                    .find_map(|k| o.get(*k).and_then(Value::as_str).filter(|s| !s.trim().is_empty()))
            })
            .unwrap_or(summary);
        let bg = obj
            .and_then(|o| {
                o.get("IsDaemon")
                    .or_else(|| o.get("run_in_background"))
                    .or_else(|| o.get("background"))
                    .and_then(Value::as_bool)
            })
            .unwrap_or(kind == "monitor");
        state.pending_tasks.push(RunningTaskState {
            dto: RunningTaskDto {
                id: call_id.to_string(),
                kind: kind.to_string(),
                title: truncate_chars(cmd.trim().lines().next().unwrap_or(cmd.trim()), 64),
                subtitle: truncate_chars(cmd.trim(), 140),
                model: String::new(),
                started_at_ms,
                step_count: 1,
                status: "running".into(),
            },
            aliases: vec![call_id.to_string()],
            background: bg,
        });
    }
}

fn task_matches_id(task: &RunningTaskState, target: &str) -> bool {
    !target.is_empty() && (task.dto.id == target || task.aliases.iter().any(|a| a == target))
}

fn extract_spawned_agent_id(text: &str) -> Option<String> {
    if let Ok(val) = serde_json::from_str::<Value>(text.trim()) {
        for key in ["agent_id", "agentId", "task_id", "taskId", "backgroundTaskId", "shellId", "command_id"] {
            if let Some(id) = val.get(key).and_then(Value::as_str)
                && !id.trim().is_empty()
            {
                return Some(id.trim().to_string());
            }
        }
    }
    for prefix in ["agentId:", "agent_id:", "task_id:", "taskId:", "backgroundTaskId:", "Command ID:"] {
        if let Some(pos) = text.find(prefix) {
            let tok = clean_sender_token(&text[pos + prefix.len()..]);
            if !tok.is_empty() {
                return Some(tok);
            }
        }
    }
    None
}

fn is_async_launch_ack(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    lower.contains("launched successfully")
        || lower.contains("running in background")
        || lower.contains("command running in the background")
        || lower.contains("async agent launched")
        || (extract_spawned_agent_id(text).is_some()
            && !lower.contains("completed")
            && !lower.contains("finished")
            && !lower.contains("exited"))
}

fn complete_or_update_task_on_tool_result(
    state: &mut ParseState,
    call_id: &str,
    result_text: &str,
) {
    if call_id.is_empty() {
        return;
    }
    let spawned_alias = extract_spawned_agent_id(result_text);
    let async_ack = is_async_launch_ack(result_text);

    if let Some(idx) = state
        .pending_tasks
        .iter()
        .position(|t| task_matches_id(t, call_id))
    {
        let keep_running = async_ack || (state.pending_tasks[idx].background && spawned_alias.is_some());
        if keep_running {
            if let Some(alias) = spawned_alias
                && !state.pending_tasks[idx].aliases.contains(&alias)
            {
                state.pending_tasks[idx].aliases.push(alias);
            }
            return;
        }
        state.pending_tasks.remove(idx);
    }
}

fn complete_task_from_notification(state: &mut ParseState, text: &str) {
    if !text.contains("<task-notification>") && !text.contains("<subagent_notification>") {
        return;
    }
    let lower = text.to_ascii_lowercase();
    let is_terminal_status = ["completed", "failed", "killed", "error", "done", "stopped", "finished"]
        .iter()
        .any(|kw| {
            extract_tag_inner(text, "status")
                .map(|s| s.to_ascii_lowercase().contains(kw))
                .unwrap_or_else(|| lower.contains(kw))
        });
    if !is_terminal_status {
        return;
    }
    for tag in ["task-id", "agent-id", "tool-use-id", "id"] {
        if let Some(tid) = extract_tag_inner(text, tag) {
            state.pending_tasks.retain(|t| !task_matches_id(t, tid));
        }
    }
}

fn complete_task_by_stop_tool(state: &mut ParseState, name: &str, args: Option<&Value>) {
    if !matches!(name, "TaskStop" | "KillShell" | "close_agent") {
        return;
    }
    let Some(obj) = args.and_then(Value::as_object) else {
        return;
    };
    for key in ["task_id", "shell_id", "id", "agent_id", "target"] {
        if let Some(tid) = obj.get(key).and_then(Value::as_str) {
            state.pending_tasks.retain(|t| !task_matches_id(t, tid));
        }
    }
}

fn finish_tool_call(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    call_id: &str,
    end_ts_ms: u64,
    explicit_duration_ms: u64,
    is_error: bool,
    result_text: &str,
) {
    if let Some((item_idx, start_ts_ms, _)) = state.pending_tools.remove(call_id)
        && let Some(item) = out.items.get_mut(item_idx)
    {
        if explicit_duration_ms > 0 {
            item.duration_ms = explicit_duration_ms;
        } else if start_ts_ms > 0 && end_ts_ms >= start_ts_ms {
            item.duration_ms = end_ts_ms - start_ts_ms;
        }
        item.status = if is_error {
            "error".into()
        } else {
            "done".into()
        };
        if item.added_lines == 0
            && item.removed_lines == 0
            && looks_like_unified_diff(result_text)
        {
            let diff = parse_unified_diff_text(result_text);
            item.added_lines = diff.added_lines;
            item.removed_lines = diff.removed_lines;
            item.diff_preview = diff.diff_preview;
        }
    }
    complete_or_update_task_on_tool_result(state, call_id, result_text);
}

fn has_media_extension(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    MEDIA_EXTENSIONS.iter().any(|ext| lower.ends_with(ext))
}

fn resolve_existing_media_path(raw: &str) -> Option<PathBuf> {
    let mut cleaned = raw.trim();
    cleaned = cleaned.trim_matches(|c| matches!(c, '<' | '>' | '"' | '\'' | '`'));
    if let Some(stripped) = cleaned.strip_prefix("file://") {
        cleaned = stripped;
    }
    if let Some(space_idx) = cleaned.find(" \"") {
        cleaned = &cleaned[..space_idx];
    }
    let cleaned = cleaned.trim_end_matches(|c| matches!(c, '.' | ',' | ';' | ':' | ')' | ']'));
    if cleaned.is_empty() || !has_media_extension(cleaned) {
        return None;
    }
    let path = if let Some(rest) = cleaned.strip_prefix("~/") {
        let home = env::var_os("HOME")?;
        PathBuf::from(home).join(rest)
    } else if cleaned.starts_with('/') {
        PathBuf::from(cleaned)
    } else {
        return None;
    };
    if path.is_file() {
        Some(path)
    } else {
        None
    }
}

fn extract_media_candidates_from_reply(text: &str) -> Vec<(String, String)> {
    let mut found: Vec<(String, String)> = Vec::new();
    let bytes = text.as_bytes();
    let mut i = 0;

    // 1. Markdown ![alt](target) and [label](target)
    while i < bytes.len() {
        if bytes[i] == b'[' {
            let is_image = i > 0 && bytes[i - 1] == b'!';
            if let Some(close_bracket) = text[i + 1..].find(']') {
                let label_start = i + 1;
                let label_end = label_start + close_bracket;
                let after_bracket = label_end + 1;
                if after_bracket < bytes.len() && bytes[after_bracket] == b'(' {
                    if let Some(close_paren) = text[after_bracket + 1..].find(')') {
                        let target_start = after_bracket + 1;
                        let target_end = target_start + close_paren;
                        let label = text[label_start..label_end].trim();
                        let target = text[target_start..target_end].trim();
                        if is_image || target.starts_with("file://") || has_media_extension(target) {
                            found.push((target.to_string(), label.to_string()));
                        }
                        i = target_end + 1;
                        continue;
                    }
                }
            }
        }
        i += 1;
    }

    // 2. Bare /... or ~/... tokens
    for raw_tok in text.split_whitespace() {
        let trimmed = raw_tok.trim_matches(|c: char| {
            matches!(c, '(' | '[' | '<' | '"' | '\'' | '`' | ')' | ']' | '>' | ',' | ';' | '.')
        });
        let candidate = if let Some(pos) = trimmed.find("~/") {
            &trimmed[pos..]
        } else if let Some(pos) = trimmed.find('/') {
            if pos == 0 || trimmed.as_bytes()[pos - 1] == b':' || trimmed[..pos].ends_with("file:/") {
                if let Some(stripped) = trimmed.strip_prefix("file://") {
                    stripped
                } else {
                    &trimmed[pos..]
                }
            } else {
                continue;
            }
        } else {
            continue;
        };
        if has_media_extension(candidate) {
            found.push((candidate.to_string(), String::new()));
        }
    }

    found
}

fn emit_discovered_reply_media(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    reply_id: &str,
    reply_text: &str,
    ts: &Option<String>,
    ts_ms: u64,
) {
    if state.discovered_media_count >= MAX_DISCOVERED_MEDIA {
        return;
    }
    let candidates = extract_media_candidates_from_reply(reply_text);
    let mut local_idx = 0usize;
    for (raw_target, caption) in candidates {
        if state.discovered_media_count >= MAX_DISCOVERED_MEDIA {
            break;
        }
        let Some(resolved) = resolve_existing_media_path(&raw_target) else {
            continue;
        };
        let path_str = resolved.to_string_lossy().to_string();
        if !state.seen_media_paths.insert(path_str.clone()) {
            continue;
        }
        let filename = resolved
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("Attachment")
            .to_string();
        let display_caption = if caption.is_empty() {
            filename.clone()
        } else {
            caption
        };
        let mut item = new_item(
            format!("{reply_id}:media:{local_idx}"),
            TranscriptKind::Media,
            filename,
            display_caption,
            ts.clone(),
        );
        item.media_path = Some(path_str);
        push_item(out, state, item, ts_ms);
        state.discovered_media_count += 1;
        local_idx += 1;
    }
}

fn emit_prompt_item(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    id: String,
    text: String,
    is_peer: bool,
    peer_from: String,
    explicit_steered: bool,
    ts: Option<String>,
    ts_ms: u64,
) {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return;
    }
    complete_task_from_notification(state, trimmed);
    let steered = explicit_steered || is_currently_mid_turn(out, state);
    let title = if is_peer {
        if peer_from.is_empty() {
            "Peer".into()
        } else {
            format!("Peer · {peer_from}")
        }
    } else {
        "You".into()
    };
    let mut item = new_item(id, TranscriptKind::Prompt, title, trimmed.to_string(), ts);
    item.is_peer = is_peer;
    item.peer_from = peer_from;
    item.steered = steered;
    push_item(out, state, item, ts_ms);
}

fn is_currently_mid_turn(out: &ParsedTranscript, state: &ParseState) -> bool {
    if state.turn_in_progress {
        return true;
    }
    let last_prompt = out
        .items
        .iter()
        .rposition(|i| i.kind == TranscriptKind::Prompt);
    let last_reply = out
        .items
        .iter()
        .rposition(|i| i.kind == TranscriptKind::Reply);
    match (last_prompt, last_reply) {
        (Some(p), Some(r)) if r > p => {
            out.items[r + 1..]
                .iter()
                .any(|i| matches!(i.kind, TranscriptKind::Thinking | TranscriptKind::Tool))
        }
        (Some(p), _) => out.items[p + 1..]
            .iter()
            .any(|i| matches!(i.kind, TranscriptKind::Thinking | TranscriptKind::Tool)),
        _ => false,
    }
}

pub fn detect_harness_from_path(path: &Path) -> &'static str {
    let s = path.to_string_lossy();
    if s.contains("antigravity-cli")
        || s.ends_with("transcript.jsonl")
        || s.ends_with("transcript_full.jsonl")
    {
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
    let mut state = ParseState::default();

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
            "agy" => parse_agy_record(&val, line_idx, &mut result, &mut state),
            "codex" => parse_codex_record(&val, line_idx, &mut result, &mut state),
            _ => parse_claude_or_omp_record(&val, line_idx, &mut result, &mut state),
        }
    }

    finalize_transcript(&mut result, &mut state);

    if max_items > 0 && result.items.len() > max_items {
        let keep_from = result.items.len() - max_items;
        result.items = result.items.split_off(keep_from);
    }

    Ok(result)
}

fn finalize_transcript(out: &mut ParsedTranscript, state: &mut ParseState) {
    // 1. Fill fallback step durations from subsequent timestamps where missing.
    let len = out.items.len();
    for i in 0..len {
        if !matches!(out.items[i].kind, TranscriptKind::Tool | TranscriptKind::Thinking)
            || out.items[i].duration_ms > 0
        {
            continue;
        }
        let start_ms = state.item_timestamps_ms.get(i).copied().unwrap_or(0);
        if start_ms == 0 {
            continue;
        }
        for j in (i + 1)..len {
            let next_ms = state.item_timestamps_ms.get(j).copied().unwrap_or(0);
            if next_ms > start_ms {
                out.items[i].duration_ms = next_ms - start_ms;
                break;
            }
        }
    }

    // 2. Determine whether the current turn is still working / has trailing steps without a final reply.
    let last_prompt_idx = out
        .items
        .iter()
        .rposition(|i| i.kind == TranscriptKind::Prompt);
    let last_reply_idx = out
        .items
        .iter()
        .rposition(|i| i.kind == TranscriptKind::Reply);

    let active_after_prompt = last_prompt_idx.map(|p| p + 1).unwrap_or(0);
    let trailing_after_reply = match (last_prompt_idx, last_reply_idx) {
        (Some(p), Some(r)) if r > p => r + 1,
        (None, Some(r)) => r + 1,
        _ => active_after_prompt,
    };

    let trailing_steps: Vec<usize> = (trailing_after_reply..len)
        .filter(|&idx| matches!(out.items[idx].kind, TranscriptKind::Thinking | TranscriptKind::Tool))
        .collect();

    let has_trailing_steps = !trailing_steps.is_empty();
    let has_running_tasks = !state.pending_tasks.is_empty();
    let is_working = has_trailing_steps || has_running_tasks || state.turn_in_progress;

    if is_working {
        // Mark still-pending tool items as "running".
        for (_, (item_idx, _, _)) in &state.pending_tools {
            if let Some(item) = out.items.get_mut(*item_idx)
                && *item_idx >= trailing_after_reply
            {
                item.status = "running".into();
            }
        }

        out.active_step_count = trailing_steps.len() as u32;

        // Compute work_started_at_ms from earliest active step, turn_started_at_ms, or last prompt.
        let mut started_ms = 0u64;
        for &idx in &trailing_steps {
            let ms = state.item_timestamps_ms.get(idx).copied().unwrap_or(0);
            if ms > 0 {
                started_ms = ms;
                break;
            }
        }
        if started_ms == 0 && active_after_prompt < len {
            for idx in active_after_prompt..len {
                let ms = state.item_timestamps_ms.get(idx).copied().unwrap_or(0);
                if ms > 0 {
                    started_ms = ms;
                    break;
                }
            }
        }
        if started_ms == 0 && state.turn_started_at_ms > 0 {
            started_ms = state.turn_started_at_ms;
        }
        if started_ms == 0
            && let Some(p) = last_prompt_idx
        {
            started_ms = state.item_timestamps_ms.get(p).copied().unwrap_or(0);
        }
        if started_ms == 0
            && let Some(t) = state.pending_tasks.first()
        {
            started_ms = t.dto.started_at_ms;
        }
        out.work_started_at_ms = started_ms;

        // Extract live_thought from latest trailing Thinking item.
        if let Some(thought_idx) = (trailing_after_reply..len)
            .rev()
            .find(|&idx| out.items[idx].kind == TranscriptKind::Thinking)
        {
            out.live_thought = format_live_thought(&out.items[thought_idx].text);
        }
    }

    // 3. Emit active RunningTaskDto entries.
    out.running_tasks = state.pending_tasks.iter().map(|t| t.dto.clone()).collect();

    // 4. Populate queue_mode.
    out.queue_mode = match out.harness.as_str() {
        "claude" => "queue".into(),
        "codex" => "steer".into(),
        "agy" => state
            .agy_queue_mode
            .clone()
            .unwrap_or_else(|| "immediate".into()),
        _ => {
            if out.items.iter().any(|i| i.steered) {
                "steer".into()
            } else {
                "queue".into()
            }
        }
    };
}

fn parse_agy_record(val: &Value, idx: usize, out: &mut ParsedTranscript, state: &mut ParseState) {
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
        let explicit_steered = val
            .get("steered")
            .and_then(Value::as_bool)
            .unwrap_or(false);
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
                let raw_args = call.get("args").or_else(|| call.get("arguments")).or_else(|| call.get("input"));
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
                        .and_then(|o| o.get("run_in_background").or_else(|| o.get("background")).and_then(Value::as_bool))
                        .unwrap_or(false);
                if reply_opt.is_none() || is_bg {
                    state.pending_tools.insert(call_id.clone(), (item_idx, ts_ms, is_bg));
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
            push_item(out, state, item, ts_ms);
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
        let is_error = val.get("is_error").and_then(Value::as_bool).unwrap_or(false)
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

    if kind == "ERROR" || kind == "error" {
        let msg = val
            .get("content")
            .or_else(|| val.get("message"))
            .or_else(|| val.get("error"))
            .and_then(Value::as_str)
            .unwrap_or("")
            .trim();
        if !msg.is_empty() {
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

fn flatten_text_or_blocks(val: Option<&Value>) -> String {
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

fn parse_claude_or_omp_record(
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

    if role == "assistant" || rec_type == "assistant" {
        if let Some(arr) = content.and_then(Value::as_array) {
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
}

fn is_codex_boilerplate_user_text(text: &str) -> bool {
    let t = text.trim_start();
    t.starts_with("# AGENTS.md instructions")
        || t.starts_with("<environment_context>")
        || t.starts_with("<permissions instructions>")
        || t.starts_with("<collaboration_mode>")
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
            if let Some(last) = state.pending_tasks.iter_mut().find(|t| task_matches_id(t, call_id))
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
                if matches!(st.as_str(), "completed" | "failed" | "errored" | "shutdown" | "closed") {
                    state.pending_tasks.retain(|t| !task_matches_id(t, agent_id));
                }
            }
        }
    }
}

fn parse_codex_record(val: &Value, idx: usize, out: &mut ParsedTranscript, state: &mut ParseState) {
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
            let output = payload
                .get("output")
                .and_then(Value::as_str)
                .unwrap_or("");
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

        let role = payload.get("role").and_then(Value::as_str).unwrap_or("");
        if role == "developer" {
            return;
        }
        if let Some(arr) = payload.get("content").and_then(Value::as_array) {
            for (c_idx, chunk) in arr.iter().enumerate() {
                if let Some(text) = chunk.get("text").and_then(Value::as_str)
                    && !text.trim().is_empty()
                {
                    if role == "user" {
                        if is_codex_boilerplate_user_text(text) {
                            continue;
                        }
                        let (is_peer, peer_from, cleaned) = detect_peer_message(text);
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
                        let reply_text = text.trim().to_string();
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

fn is_prompt_marker_line(trimmed_start: &str) -> bool {
    trimmed_start.starts_with('❯')
        || trimmed_start.starts_with('›')
        || trimmed_start == ">"
        || trimmed_start.starts_with("> ")
}

fn is_spinner_or_working_line(line: &str) -> bool {
    if line.chars().any(|c| ('\u{2800}'..='\u{28FF}').contains(&c)) {
        return true;
    }
    let lower = line.to_ascii_lowercase();
    lower.contains("esc to interrupt")
        || lower.contains("ctrl+c to interrupt")
        || lower.contains("ctrl+c to cancel")
}

fn contains_unexpected_http_status(lower: &str) -> bool {
    let prefix = "unexpected status ";
    let mut rest = lower;
    while let Some(pos) = rest.find(prefix) {
        let after = &rest[pos + prefix.len()..];
        let bytes = after.as_bytes();
        if bytes.len() >= 3
            && (bytes[0] == b'4' || bytes[0] == b'5')
            && bytes[1].is_ascii_digit()
            && bytes[2].is_ascii_digit()
        {
            return true;
        }
        rest = after;
    }
    false
}

fn is_error_line(line: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return false;
    }
    let lower = trimmed.to_ascii_lowercase();

    if lower.contains("api error")
        || lower.contains("rate limit")
        || lower.contains("stream error")
        || lower.contains("resource_exhausted")
        || contains_unexpected_http_status(&lower)
    {
        return true;
    }

    if trimmed.contains("UNAVAILABLE") {
        return true;
    }

    if trimmed.starts_with("Error:")
        || trimmed.starts_with("ERROR:")
        || trimmed.starts_with("Fatal:")
        || trimmed.starts_with("✖ Error:")
        || trimmed.starts_with("✗ Error:")
        || trimmed.starts_with("● Error:")
        || trimmed.starts_with("⎿  Error:")
        || trimmed.starts_with("⎿ Error:")
    {
        return true;
    }

    if trimmed.contains('⚠') {
        return [
            "error",
            "failed",
            "rate limit",
            "limit",
            "quota",
            "exhausted",
            "unavailable",
            "timeout",
            "timed out",
            "overloaded",
            "denied",
            "unexpected status",
            "429",
            "500",
            "502",
            "503",
            "504",
            "529",
        ]
        .iter()
        .any(|kw| lower.contains(kw));
    }

    false
}

/// Scans lines after the last prompt marker (`❯`, `›`, `> `) for terminal-only
/// API/CLI errors, ignoring if an active spinner/working footer is present.
/// Returns up to 3 lines / 400 chars or an empty string.
pub fn detect_terminal_error(screen_plain: &str) -> String {
    let normalized = screen_plain.replace("\r\n", "\n");
    let lines: Vec<&str> = normalized.lines().map(str::trim_end).collect();
    if lines.is_empty() {
        return String::new();
    }

    let last_prompt_idx = lines
        .iter()
        .rposition(|l| is_prompt_marker_line(l.trim_start()));
    let start_idx = last_prompt_idx.map(|i| i + 1).unwrap_or(0);
    if start_idx >= lines.len() {
        return String::new();
    }

    let tail = &lines[start_idx..];

    // Ignore if a spinner or working footer is active near the bottom of the screen.
    if tail
        .iter()
        .rev()
        .filter(|l| !l.trim().is_empty())
        .take(6)
        .any(|l| is_spinner_or_working_line(l))
    {
        return String::new();
    }

    let Some(err_pos) = tail.iter().position(|l| is_error_line(l)) else {
        return String::new();
    };

    let mut collected: Vec<&str> = Vec::new();
    for line in &tail[err_pos..] {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            if !collected.is_empty() {
                break;
            }
            continue;
        }
        if is_prompt_marker_line(trimmed)
            || trimmed.chars().all(|c| c == '─' || c == '━' || c == '-')
        {
            break;
        }
        collected.push(trimmed);
        if collected.len() >= MAX_TERMINAL_ERROR_LINES {
            break;
        }
    }

    let joined = collected.join("\n");
    truncate_chars(&joined, MAX_TERMINAL_ERROR_CHARS)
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
        assert_eq!(agy.queue_mode, "immediate");
        assert!(agy.live_thought.is_empty());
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
        assert_eq!(claude.queue_mode, "queue");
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
        assert_eq!(codex.queue_mode, "steer");
        let _ = std::fs::remove_file(&codex_path);
    }

    #[test]
    fn counts_unified_diff_and_edit_lines() {
        let dir = std::env::temp_dir();
        let path = dir.join("lapis_core_test_diffs.jsonl");
        {
            let mut f = File::create(&path).unwrap();
            writeln!(
                f,
                r#"{{"uuid":"a1","type":"assistant","timestamp":"2026-12-04T09:00:00.000Z","message":{{"content":[{{"type":"tool_use","id":"t1","name":"Edit","input":{{"file_path":"src/lib.rs","old_string":"let a = 1;\nlet b = 2;\nlet c = 3;","new_string":"let a = 1;\nlet b = 20;\nlet c = 3;\nlet d = 4;"}}}}]}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"uuid":"u1","type":"user","timestamp":"2026-12-04T09:00:01.250Z","message":{{"content":[{{"type":"tool_result","tool_use_id":"t1","content":"ok"}}]}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"id":"x1","type":"response_item","timestamp":"2026-12-04T09:00:02.000Z","payload":{{"type":"custom_tool_call","call_id":"t2","name":"apply_patch","input":"diff --git a/foo.rs b/foo.rs\n@@ -1,3 +1,4 @@\n fn main() {{\n-    old();\n+    new1();\n+    new2();\n }}"}}}}"#
            )
            .unwrap();
        }

        let claude = parse_transcript_file(&path, Some("claude"), 50).unwrap();
        let edit_item = claude.items.iter().find(|i| i.tool_name == "Edit").unwrap();
        assert_eq!(edit_item.added_lines, 2);
        assert_eq!(edit_item.removed_lines, 1);
        assert_eq!(edit_item.duration_ms, 1250);
        assert_eq!(edit_item.status, "done");
        assert!(edit_item.diff_preview.contains("-let b = 2;"));
        assert!(edit_item.diff_preview.contains("+let b = 20;"));

        let codex = parse_transcript_file(&path, Some("codex"), 50).unwrap();
        let patch_item = codex
            .items
            .iter()
            .find(|i| i.tool_name == "apply_patch")
            .unwrap();
        assert_eq!(patch_item.added_lines, 2);
        assert_eq!(patch_item.removed_lines, 1);
        assert!(patch_item.diff_preview.contains("@@ -1,3 +1,4 @@"));
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn detects_peer_messages_across_formats() {
        let dir = std::env::temp_dir();
        let path = dir.join("lapis_core_test_peers.jsonl");
        {
            let mut f = File::create(&path).unwrap();
            writeln!(
                f,
                r#"{{"step_index":0,"type":"USER_INPUT","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-04T09:00:00Z sender=4a4478fa content=Status update\n</SYSTEM_MESSAGE>"}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>\n[lapis-peers] from phonon: Audio done\n</USER_REQUEST>"}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"step_index":2,"type":"USER_INPUT","content":"<USER_REQUEST>\n<task-notification>\n<task-id>sub_99</task-id>\n<status>completed</status>\n<summary>Finished</summary>\n</task-notification>\n</USER_REQUEST>"}}"#
            )
            .unwrap();
        }
        let parsed = parse_transcript_file(&path, Some("agy"), 50).unwrap();
        assert_eq!(parsed.items.len(), 3);
        assert!(parsed.items[0].is_peer);
        assert_eq!(parsed.items[0].peer_from, "4a4478fa");
        assert!(parsed.items[1].is_peer);
        assert_eq!(parsed.items[1].peer_from, "phonon");
        assert!(parsed.items[2].is_peer);
        assert_eq!(parsed.items[2].peer_from, "sub_99");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn strips_agy_boilerplate_and_extracts_live_thought() {
        let dir = std::env::temp_dir();
        let path = dir.join("lapis_core_test_agy_thought.jsonl");
        {
            let mut f = File::create(&path).unwrap();
            writeln!(
                f,
                r#"{{"step_index":0,"type":"USER_INPUT","created_at":"2026-12-04T10:00:00Z","content":"<USER_REQUEST>\nCheck logs\n</USER_REQUEST>"}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"step_index":1,"type":"PLANNER_RESPONSE","created_at":"2026-12-04T10:00:01.000Z","thinking":"I'm thinking through how to approach this."}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"step_index":2,"type":"PLANNER_RESPONSE","created_at":"2026-12-04T10:00:02.500Z","thinking":"I'm thinking through how to approach this.\n\nInspecting daemon socket.\n\n\nChecking logs next.","tool_calls":[{{"id":"tc1","name":"run_command","args":{{"CommandLine":"tail -n 20 daemon.log"}}}}]}}"#
            )
            .unwrap();
        }
        let parsed = parse_transcript_file(&path, Some("agy"), 50).unwrap();
        // Step 1's pure-boilerplate thinking should be stripped completely.
        let thoughts: Vec<&TranscriptItem> = parsed
            .items
            .iter()
            .filter(|i| i.kind == TranscriptKind::Thinking)
            .collect();
        assert_eq!(thoughts.len(), 1);
        assert!(!thoughts[0].text.contains(AGY_BOILERPLATE_THOUGHT));
        assert_eq!(
            parsed.live_thought,
            "Inspecting daemon socket.\nChecking logs next."
        );
        assert_eq!(parsed.work_started_at_ms, 1796378402500);
        assert_eq!(parsed.active_step_count, 2);
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn extracts_running_tasks_for_unfinished_subagents_and_background_cmds() {
        let dir = std::env::temp_dir();
        let path = dir.join("lapis_core_test_tasks.jsonl");
        {
            let mut f = File::create(&path).unwrap();
            // Subagent 1: completed
            writeln!(
                f,
                r#"{{"uuid":"a1","type":"assistant","timestamp":"2026-12-04T10:00:00Z","message":{{"content":[{{"type":"tool_use","id":"sub1","name":"Agent","input":{{"description":"Finished agent","prompt":"Do A","model":"claude-sonnet-5-5"}}}}]}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"uuid":"u1","type":"user","timestamp":"2026-12-04T10:00:05Z","message":{{"content":[{{"type":"tool_result","tool_use_id":"sub1","content":"Done A"}}]}}}}"#
            )
            .unwrap();
            // Subagent 2: unfinished
            writeln!(
                f,
                r#"{{"uuid":"a2","type":"assistant","timestamp":"2026-12-04T10:00:06Z","message":{{"content":[{{"type":"tool_use","id":"sub2","name":"Agent","input":{{"description":"Active worker","prompt":"Inspect transcript.rs","model":"claude-opus-5-5"}}}},{{"type":"tool_use","id":"bg1","name":"Bash","input":{{"command":"cargo test --watch","run_in_background":true}}}}]}}}}"#
            )
            .unwrap();
            writeln!(
                f,
                r#"{{"uuid":"u2","type":"user","timestamp":"2026-12-04T10:00:07Z","message":{{"content":[{{"type":"tool_result","tool_use_id":"bg1","content":"Command running in background with task_id: bg_task_42"}}]}}}}"#
            )
            .unwrap();
        }
        let parsed = parse_transcript_file(&path, Some("claude"), 50).unwrap();
        assert_eq!(parsed.running_tasks.len(), 2);
        assert_eq!(parsed.running_tasks[0].id, "sub2");
        assert_eq!(parsed.running_tasks[0].kind, "subagent");
        assert_eq!(parsed.running_tasks[0].title, "Active worker");
        assert_eq!(parsed.running_tasks[0].model, "Opus 5.5");
        assert_eq!(parsed.running_tasks[0].status, "running");
        assert_eq!(parsed.running_tasks[1].id, "bg1");
        assert_eq!(parsed.running_tasks[1].kind, "background");
        let _ = std::fs::remove_file(&path);
    }

    #[test]
    fn detects_terminal_errors_and_ignores_active_spinners() {
        let old_error_resolved = "❯ old task\nAPI Error: 500 Internal error\n❯ new task\nAll tests passed.\n";
        assert_eq!(detect_terminal_error(old_error_resolved), "");

        let active_err = "❯ run build\nAPI Error: 529 Overloaded\nRetry in 5s\n";
        assert_eq!(
            detect_terminal_error(active_err),
            "API Error: 529 Overloaded\nRetry in 5s"
        );

        let codex_err = "› check status\n⚠ Rate limit reached for gpt-6.2-astra\n";
        assert_eq!(
            detect_terminal_error(codex_err),
            "⚠ Rate limit reached for gpt-6.2-astra"
        );

        let status_503 = "> deploy\nunexpected status 503 Service Unavailable\n";
        assert_eq!(
            detect_terminal_error(status_503),
            "unexpected status 503 Service Unavailable"
        );

        let with_spinner = "❯ run\nAPI Error: 429\n⠋ Retrying (2s · esc to interrupt)\n";
        assert_eq!(detect_terminal_error(with_spinner), "");
    }

    #[test]
    fn discovers_existing_local_media_paths_in_replies() {
        let dir = std::env::temp_dir();
        let img_path = dir.join("lapis_core_test_preview.png");
        let missing_path = dir.join("lapis_core_test_nonexistent.png");
        {
            let mut f = File::create(&img_path).unwrap();
            f.write_all(b"PNG").unwrap();
        }
        let transcript_path = dir.join("lapis_core_test_media.jsonl");
        {
            let mut f = File::create(&transcript_path).unwrap();
            let reply_text = format!(
                "Rendered ![Dark Preview]({}) and checked {}.",
                img_path.display(),
                missing_path.display()
            );
            let record = serde_json::json!({
                "uuid": "a1",
                "type": "assistant",
                "message": {
                    "content": [{ "type": "text", "text": reply_text }]
                }
            });
            writeln!(f, "{record}").unwrap();
        }
        let parsed = parse_transcript_file(&transcript_path, Some("claude"), 50).unwrap();
        let media_items: Vec<&TranscriptItem> = parsed
            .items
            .iter()
            .filter(|i| i.kind == TranscriptKind::Media)
            .collect();
        assert_eq!(media_items.len(), 1);
        assert_eq!(
            media_items[0].media_path.as_deref(),
            Some(img_path.to_string_lossy().as_ref())
        );
        assert_eq!(media_items[0].text, "Dark Preview");
        let _ = std::fs::remove_file(&img_path);
        let _ = std::fs::remove_file(&transcript_path);
    }
}
