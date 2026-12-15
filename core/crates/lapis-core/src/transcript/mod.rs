mod agy;
mod claude;
mod codex;
mod diff;
mod harness_error;
mod media;
mod model;
mod stream;
mod tasks;
mod text;
mod time;

pub use harness_error::detect_terminal_error;
pub use model::{normalize_effort, normalize_model_display};
pub use stream::extract_live_stream_reply;

use agy::parse_agy_record;
use claude::parse_claude_or_omp_record;
use codex::parse_codex_record;
use tasks::complete_task_from_notification;
use text::format_live_thought;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::path::Path;

pub(super) const AGY_BOILERPLATE_THOUGHT: &str = "I'm thinking through how to approach this.";
pub(super) const MAX_LIVE_THOUGHT_CHARS: usize = 240;
pub(super) const MAX_DIFF_PREVIEW_LINES: usize = 40;
pub(super) const MAX_DISCOVERED_MEDIA: usize = 8;
pub(super) const MAX_TERMINAL_ERROR_LINES: usize = 3;
pub(super) const MAX_TERMINAL_ERROR_CHARS: usize = 400;

pub(super) const MEDIA_EXTENSIONS: &[&str] = &[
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
pub(super) struct ParseState {
    pub(super) item_timestamps_ms: Vec<u64>,
    pub(super) pending_tools: HashMap<String, (usize, u64, bool)>,
    pub(super) pending_tasks: Vec<RunningTaskState>,
    pub(super) turn_in_progress: bool,
    pub(super) turn_started_at_ms: u64,
    pub(super) discovered_media_count: usize,
    pub(super) seen_media_paths: HashSet<String>,
    pub(super) agy_queue_mode: Option<String>,
    /// `(line_idx, item_idx, is_user_input)` records whose `content` was truncated in compact `transcript.jsonl`.
    pub(super) truncated_agy_items: Vec<(usize, usize, bool)>,
}

#[derive(Clone)]
pub(super) struct RunningTaskState {
    pub(super) dto: RunningTaskDto,
    pub(super) aliases: Vec<String>,
    pub(super) background: bool,
}

#[derive(Default)]
pub(super) struct DiffMetrics {
    pub(super) added_lines: u32,
    pub(super) removed_lines: u32,
    pub(super) diff_preview: String,
}

pub(super) fn new_item(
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

pub(super) fn push_item(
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
#[allow(clippy::too_many_arguments)]
pub(super) fn emit_prompt_item(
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
        (Some(p), Some(r)) if r > p => out.items[r + 1..]
            .iter()
            .any(|i| matches!(i.kind, TranscriptKind::Thinking | TranscriptKind::Tool)),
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

    if harness == "agy"
        && !state.truncated_agy_items.is_empty()
        && path.file_name().and_then(|n| n.to_str()) == Some("transcript.jsonl")
    {
        let full_path = path.with_file_name("transcript_full.jsonl");
        if full_path.exists() {
            hydrate_truncated_agy_items(&full_path, &mut result, &mut state);
        }
    }

    finalize_transcript(&mut result, &mut state);

    if max_items > 0 && result.items.len() > max_items {
        let keep_from = result.items.len() - max_items;
        result.items = result.items.split_off(keep_from);
    }

    Ok(result)
}

fn hydrate_truncated_agy_items(
    full_path: &Path,
    out: &mut ParsedTranscript,
    state: &mut ParseState,
) {
    let Ok(file) = File::open(full_path) else {
        return;
    };
    let mut reader = BufReader::new(file);
    let mut targets = std::mem::take(&mut state.truncated_agy_items);
    targets.sort_by_key(|(line_idx, _, _)| *line_idx);

    let mut target_pos = 0usize;
    let mut cur_line = 0usize;
    let mut buf: Vec<u8> = Vec::with_capacity(4096);

    while target_pos < targets.len() {
        buf.clear();
        let Ok(n) = reader.read_until(b'\n', &mut buf) else {
            break;
        };
        if n == 0 {
            break;
        }
        while target_pos < targets.len() && targets[target_pos].0 == cur_line {
            let (_, item_idx, is_user_input) = targets[target_pos];
            target_pos += 1;
            let Ok(line_str) = std::str::from_utf8(&buf) else {
                continue;
            };
            let Ok(val) = serde_json::from_str::<Value>(line_str.trim()) else {
                continue;
            };
            let Some(raw_content) = val.get("content").and_then(Value::as_str) else {
                continue;
            };
            if is_user_input {
                let (full_text, _, _) = text::extract_agy_user_input(raw_content);
                let trimmed = full_text.trim();
                if !trimmed.is_empty()
                    && let Some(item) = out.items.get_mut(item_idx)
                {
                    item.text = trimmed.to_string();
                }
            } else {
                let trimmed = raw_content.trim();
                if !trimmed.is_empty()
                    && let Some(item) = out.items.get_mut(item_idx)
                {
                    item.text = trimmed.to_string();
                }
            }
        }
        cur_line += 1;
    }
}

fn finalize_transcript(out: &mut ParsedTranscript, state: &mut ParseState) {
    // 1. Fill fallback step durations from subsequent timestamps where missing.
    let len = out.items.len();
    for i in 0..len {
        if !matches!(
            out.items[i].kind,
            TranscriptKind::Tool | TranscriptKind::Thinking
        ) || out.items[i].duration_ms > 0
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
        .filter(|&idx| {
            matches!(
                out.items[idx].kind,
                TranscriptKind::Thinking | TranscriptKind::Tool
            )
        })
        .collect();

    let has_trailing_steps = !trailing_steps.is_empty();
    let has_running_tasks = !state.pending_tasks.is_empty();
    let is_working = has_trailing_steps || has_running_tasks || state.turn_in_progress;

    if is_working {
        // Mark still-pending tool items as "running".
        for (item_idx, _, _) in state.pending_tools.values() {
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
            normalize_model_display("gpt-6.3-astra", "high"),
            ("GPT-6.3 Astra".into(), "high".into())
        );
        assert_eq!(
            normalize_model_display("gpt-6.2-astra", "high"),
            ("GPT-6.2 Astra".into(), "high".into())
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
        assert_eq!(
            (codex.model.as_str(), codex.effort.as_str()),
            ("GPT-6.2 Astra", "high")
        );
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
        let old_error_resolved =
            "❯ old task\nAPI Error: 500 Internal error\n❯ new task\nAll tests passed.\n";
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

    #[test]
    fn hydrates_truncated_agy_messages_from_transcript_full() {
        let dir = std::env::temp_dir().join(format!("lapis_core_hydrate_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let compact = dir.join("transcript.jsonl");
        let full = dir.join("transcript_full.jsonl");

        {
            let mut f = File::create(&compact).unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "truncated_fields": ["content"],
                    "content": "<USER_REQUEST>\nHello <truncated 120 bytes> world\n</USER_REQUEST>"
                })
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({
                    "step_index": 1,
                    "type": "PLANNER_RESPONSE",
                    "truncated_fields": ["content"],
                    "content": "Start `broken\n<truncated 588 bytes>\ncsrc/data/courses/`, put new actors with `ACT_NOINLINE` helpers."
                })
            )
            .unwrap();
        }
        {
            let mut f = File::create(&full).unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({
                    "step_index": 0,
                    "type": "USER_INPUT",
                    "content": "<USER_REQUEST>\nHello full untruncated world\n</USER_REQUEST>"
                })
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({
                    "step_index": 1,
                    "type": "PLANNER_RESPONSE",
                    "content": "Start `ok` and keep `csrc/data/courses/`, put new actors with `ACT_NOINLINE` helpers."
                })
            )
            .unwrap();
        }

        let parsed = parse_transcript_file(&compact, Some("agy"), 50).unwrap();
        assert_eq!(parsed.items.len(), 2);
        assert_eq!(parsed.items[0].text, "Hello full untruncated world");
        assert!(!parsed.items[1].text.contains("<truncated "));
        assert!(parsed.items[1].text.contains("`csrc/data/courses/`"));
        assert!(parsed.items[1].text.contains("`ACT_NOINLINE`"));

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn strips_claude_xml_codex_directives_and_truncated_agy_tags() {
        let dir =
            std::env::temp_dir().join(format!("lapis_core_harness_clean_{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);

        // Claude: <system-reminder>, <local-command-caveat>, <command-name>, <task-notification>.
        let claude_path = dir.join("claude.jsonl");
        {
            let mut f = File::create(&claude_path).unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"uuid":"u1","type":"user","message":{"role":"user","content":"<system-reminder>\nInternal instructions\n</system-reminder>"}})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"uuid":"u2","type":"user","message":{"role":"user","content":"<local-command-caveat>ignore me</local-command-caveat>"}})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"uuid":"u3","type":"user","message":{"role":"user","content":"<command-name>/effort</command-name>\n<command-message>effort</command-message>\n<command-args>medium</command-args>"}})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"uuid":"u4","type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>b3427upgn</task-id>\n<status>completed</status>\n<summary>Build finished cleanly</summary>\n</task-notification>"}})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"uuid":"u5","type":"user","message":{"role":"user","content":"<system-reminder>ctx</system-reminder>\nActual question"}})
            )
            .unwrap();
        }
        let claude = parse_transcript_file(&claude_path, Some("claude"), 50).unwrap();
        assert_eq!(claude.items.len(), 3, "got: {:?}", claude.items);
        assert_eq!(claude.items[0].text, "/effort medium");
        assert_eq!(claude.items[1].text, "Build finished cleanly");
        assert!(claude.items[1].is_peer);
        assert_eq!(claude.items[2].text, "Actual question");

        // Agy: unclosed <USER_REQUEST> + <ADDITIONAL_METADATA> + transient ERROR_MESSAGE retry.
        let agy_path = dir.join("agy.jsonl");
        {
            let mut f = File::create(&agy_path).unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>\nTruncated prompt body\n<ADDITIONAL_METADATA>\nlocal time"})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"step_index":1,"type":"ERROR_MESSAGE","error":"API error (attempt 1): HTTP 503 Unavailable"})
            )
            .unwrap();
        }
        let agy = parse_transcript_file(&agy_path, Some("agy"), 50).unwrap();
        assert_eq!(agy.items.len(), 2, "got: {:?}", agy.items);
        assert_eq!(agy.items[0].text, "Truncated prompt body");
        assert_eq!(agy.items[1].kind, TranscriptKind::Tool);
        assert_eq!(agy.items[1].title, "API Retry");

        // Codex: prepended <environment_context> + embedded multi-line ::browser-complete directive.
        let codex_path = dir.join("codex.jsonl");
        {
            let mut f = File::create(&codex_path).unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"id":"m1","type":"response_item","payload":{"role":"user","content":[{"text":"<environment_context><cwd>/tmp</cwd></environment_context>\nCheck sidebar"}]}})
            )
            .unwrap();
            writeln!(
                f,
                "{}",
                serde_json::json!({"id":"m2","type":"response_item","payload":{"role":"assistant","content":[{"text":"::browser-complete{title=\"Checked sidebar\"}\nDone checking."}]}})
            )
            .unwrap();
        }
        let codex = parse_transcript_file(&codex_path, Some("codex"), 50).unwrap();
        assert_eq!(codex.items.len(), 3, "got: {:?}", codex.items);
        assert_eq!(codex.items[0].text, "Check sidebar");
        assert_eq!(codex.items[1].kind, TranscriptKind::Tool);
        assert_eq!(codex.items[1].text, "Checked sidebar");
        assert_eq!(codex.items[2].kind, TranscriptKind::Reply);
        assert_eq!(codex.items[2].text, "Done checking.");

        let _ = std::fs::remove_dir_all(&dir);
    }

    /// Scans the user's actual latest Codex, Agy, and Claude transcripts on disk
    /// and fails if raw internal harness markup leaks into any Prompt or Reply.
    /// Run via `./scripts/human_verify.sh`.
    #[test]
    #[ignore]
    fn live_corpus_has_zero_leaked_harness_markup() {
        use std::path::PathBuf;
        fn collect_recent(
            root: &Path,
            max_depth: usize,
            out: &mut Vec<(std::time::SystemTime, PathBuf)>,
        ) {
            let Ok(entries) = std::fs::read_dir(root) else {
                return;
            };
            for entry in entries.flatten() {
                let p = entry.path();
                if p.is_file() && p.extension().and_then(|s| s.to_str()) == Some("jsonl") {
                    if let Ok(m) = std::fs::metadata(&p)
                        && let Ok(t) = m.modified()
                    {
                        out.push((t, p));
                    }
                } else if p.is_dir() && max_depth > 0 {
                    collect_recent(&p, max_depth - 1, out);
                }
            }
        }
        let home = std::env::var_os("HOME")
            .map(PathBuf::from)
            .expect("HOME set");
        let suites: [(&str, PathBuf, usize); 3] = [
            ("codex", home.join(".codex/sessions"), 4),
            ("agy", home.join(".gemini/antigravity-cli/brain"), 4),
            ("claude", home.join(".claude/projects"), 3),
        ];
        const FORBIDDEN: &[&str] = &[
            "<system-reminder>",
            "<local-command-caveat>",
            "<command-name>",
            "<USER_REQUEST>",
            "<ADDITIONAL_METADATA>",
            "<USER_SETTINGS_CHANGE>",
            "<environment_context>",
            "::browser-complete{",
            "Message Type: MESSAGE\nTask name:",
            "Message Type: FINAL_ANSWER\nTask name:",
            "Message Type: NEW_TASK\nTask name:",
        ];
        let mut checked = 0usize;
        let mut leaks: Vec<String> = Vec::new();
        for (harness, root, depth) in suites {
            let mut files = Vec::new();
            collect_recent(&root, depth, &mut files);
            files.sort_by_key(|a| std::cmp::Reverse(a.0));
            for (_, path) in files.into_iter().take(15) {
                if harness == "agy"
                    && path.file_name().and_then(|s| s.to_str()) != Some("transcript.jsonl")
                {
                    continue;
                }
                if let Ok(parsed) = parse_transcript_file(&path, Some(harness), 120) {
                    checked += 1;
                    for item in &parsed.items {
                        if !matches!(item.kind, TranscriptKind::Prompt | TranscriptKind::Reply) {
                            continue;
                        }
                        for needle in FORBIDDEN {
                            if item.text.starts_with(needle)
                                || (matches!(
                                    *needle,
                                    "<system-reminder>"
                                        | "<local-command-caveat>"
                                        | "::browser-complete{"
                                ) && item.text.contains(needle)
                                    && !item.text.contains("```")
                                    && !item.text.contains('`'))
                            {
                                leaks.push(format!(
                                    "{harness} {:?} item={} kind={:?} leaked={needle} snippet={:?}",
                                    path.file_name().unwrap_or_default(),
                                    item.id,
                                    item.kind,
                                    item.text.chars().take(120).collect::<String>()
                                ));
                            }
                        }
                    }
                }
            }
        }
        eprintln!(
            "[corpus_audit] scanned {checked} real transcripts across codex/agy/claude, leaks={}",
            leaks.len()
        );
        assert!(
            leaks.is_empty(),
            "leaked harness markup found:\n{}",
            leaks.join("\n")
        );
    }
}
