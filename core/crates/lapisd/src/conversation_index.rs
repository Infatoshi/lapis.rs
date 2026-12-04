use lapis_core::{ConversationSummaryDto, normalize_model_display};
use serde_json::Value;
use std::collections::HashMap;
use std::env;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

const HEAD_BYTES: usize = 16 * 1024;
const TAIL_BYTES: usize = 8 * 1024;
const MAX_CANDIDATE_INSPECT: usize = 160;
const MIN_FILE_BYTES: u64 = 20;
const HALF_LIFE_DAYS: f64 = 14.0;
const MAX_HOT_FOLDERS: usize = 12;
const MAX_TITLE_CHARS: usize = 80;

#[derive(Debug, Clone)]
pub struct ConversationRoots {
    pub claude_projects_dir: PathBuf,
    pub codex_sessions_dir: PathBuf,
    pub agy_brain_dir: PathBuf,
}

impl ConversationRoots {
    pub fn default_local() -> Self {
        let home = env::var_os("HOME")
            .filter(|v| !v.is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/tmp"));
        Self {
            claude_projects_dir: home.join(".claude").join("projects"),
            codex_sessions_dir: home.join(".codex").join("sessions"),
            agy_brain_dir: home
                .join(".gemini")
                .join("antigravity-cli")
                .join("brain"),
        }
    }
}

#[derive(Debug, Clone)]
struct CandidateFile {
    harness: &'static str,
    path: PathBuf,
    updated_at_ms: u64,
    size: u64,
}

/// Lists recent local Claude, Codex, and Antigravity conversations sorted newest first,
/// returning `(filtered_items, hot_folders)`.
pub fn list_conversations(query: Option<&str>, limit: usize) -> (Vec<ConversationSummaryDto>, Vec<String>) {
    let roots = ConversationRoots::default_local();
    let now_ms = current_epoch_ms();
    list_conversations_in_roots(&roots, query, limit, now_ms)
}

pub fn list_conversations_in_roots(
    roots: &ConversationRoots,
    query: Option<&str>,
    limit: usize,
    now_ms: u64,
) -> (Vec<ConversationSummaryDto>, Vec<String>) {
    let (mut candidates, claude_cands, codex_cands, agy_cands) = thread::scope(|scope| {
        let h_claude = scope.spawn(|| {
            let mut v = Vec::new();
            collect_claude_candidates(&roots.claude_projects_dir, &mut v);
            v
        });
        let h_codex = scope.spawn(|| {
            let mut v = Vec::new();
            collect_codex_candidates(&roots.codex_sessions_dir, 0, &mut v);
            v
        });
        let h_agy = scope.spawn(|| {
            let mut v = Vec::new();
            collect_agy_candidates(&roots.agy_brain_dir, &mut v);
            v
        });
        (
            Vec::new(),
            h_claude.join().unwrap_or_default(),
            h_codex.join().unwrap_or_default(),
            h_agy.join().unwrap_or_default(),
        )
    });
    candidates.reserve(claude_cands.len() + codex_cands.len() + agy_cands.len());
    candidates.extend(claude_cands);
    candidates.extend(codex_cands);
    candidates.extend(agy_cands);

    candidates.sort_by(|a, b| {
        b.updated_at_ms
            .cmp(&a.updated_at_ms)
            .then_with(|| a.path.cmp(&b.path))
    });
    candidates.truncate(MAX_CANDIDATE_INSPECT);

    let inspected: Vec<ConversationSummaryDto> = if candidates.len() <= 16 {
        candidates.iter().filter_map(inspect_candidate).collect()
    } else {
        let workers = thread::available_parallelism()
            .map(|n| n.get().min(4))
            .unwrap_or(2)
            .min(candidates.len());
        let chunk_size = candidates.len().div_ceil(workers);
        thread::scope(|scope| {
            let handles: Vec<_> = candidates
                .chunks(chunk_size)
                .map(|chunk| {
                    scope.spawn(move || {
                        chunk
                            .iter()
                            .filter_map(inspect_candidate)
                            .collect::<Vec<_>>()
                    })
                })
                .collect();
            let mut out = Vec::with_capacity(candidates.len());
            for h in handles {
                if let Ok(part) = h.join() {
                    out.extend(part);
                }
            }
            out
        })
    };

    let hot_folders = compute_hot_folders(&inspected, now_ms);

    let terms: Vec<String> = query
        .unwrap_or("")
        .split_whitespace()
        .map(|t| t.to_ascii_lowercase())
        .filter(|t| !t.is_empty())
        .collect();

    let mut filtered: Vec<ConversationSummaryDto> = if terms.is_empty() {
        inspected
    } else {
        inspected
            .into_iter()
            .filter(|item| matches_query(item, &terms))
            .collect()
    };

    let effective_limit = if limit == 0 { 50 } else { limit };
    filtered.truncate(effective_limit);

    (filtered, hot_folders)
}

fn current_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn modified_ms(meta: &fs::Metadata) -> u64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn collect_claude_candidates(dir: &Path, out: &mut Vec<CandidateFile>) {
    let Ok(projects) = fs::read_dir(dir) else {
        return;
    };
    for proj_entry in projects.flatten() {
        let proj_path = proj_entry.path();
        if !proj_path.is_dir() {
            continue;
        }
        let Ok(files) = fs::read_dir(&proj_path) else {
            continue;
        };
        for file_entry in files.flatten() {
            let path = file_entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
                continue;
            }
            if !file_entry
                .file_type()
                .map(|t| t.is_file())
                .unwrap_or(true)
            {
                continue;
            }
            let Ok(meta) = file_entry.metadata() else {
                continue;
            };
            if meta.is_file() && meta.len() >= MIN_FILE_BYTES {
                out.push(CandidateFile {
                    harness: "claude",
                    path,
                    updated_at_ms: modified_ms(&meta),
                    size: meta.len(),
                });
            }
        }
    }
}

fn collect_codex_candidates(dir: &Path, depth: usize, out: &mut Vec<CandidateFile>) {
    if depth > 4 {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if meta.is_dir() {
            collect_codex_candidates(&path, depth + 1, out);
        } else if meta.is_file() && meta.len() >= MIN_FILE_BYTES {
            let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
            if name.starts_with("rollout-") && name.ends_with(".jsonl") {
                out.push(CandidateFile {
                    harness: "codex",
                    path,
                    updated_at_ms: modified_ms(&meta),
                    size: meta.len(),
                });
            }
        }
    }
}

fn collect_agy_candidates(brain_dir: &Path, out: &mut Vec<CandidateFile>) {
    let Ok(brains) = fs::read_dir(brain_dir) else {
        return;
    };
    for entry in brains.flatten() {
        let brain_path = entry.path();
        if !brain_path.is_dir() {
            continue;
        }
        let transcript = brain_path
            .join(".system_generated")
            .join("logs")
            .join("transcript.jsonl");
        let Ok(meta) = fs::metadata(&transcript) else {
            continue;
        };
        if meta.is_file() && meta.len() >= MIN_FILE_BYTES {
            out.push(CandidateFile {
                harness: "agy",
                path: transcript,
                updated_at_ms: modified_ms(&meta),
                size: meta.len(),
            });
        }
    }
}

fn read_head_and_tail(path: &Path, size: u64) -> Option<(String, String)> {
    let mut file = File::open(path).ok()?;
    if size <= (HEAD_BYTES + TAIL_BYTES) as u64 {
        let mut buf = Vec::with_capacity(size as usize);
        file.read_to_end(&mut buf).ok()?;
        let text = String::from_utf8_lossy(&buf).into_owned();
        return Some((text, String::new()));
    }

    let mut head_buf = vec![0u8; HEAD_BYTES];
    let n_head = file.read(&mut head_buf).ok()?;
    head_buf.truncate(n_head);
    let head = String::from_utf8_lossy(&head_buf).into_owned();

    let tail_start = size.saturating_sub(TAIL_BYTES as u64);
    file.seek(SeekFrom::Start(tail_start)).ok()?;
    let mut tail_buf = Vec::with_capacity(TAIL_BYTES);
    file.read_to_end(&mut tail_buf).ok()?;
    let mut tail = String::from_utf8_lossy(&tail_buf).into_owned();
    if let Some(first_nl) = tail.find('\n') {
        tail.drain(..=first_nl);
    } else {
        tail.clear();
    }

    Some((head, tail))
}

fn inspect_candidate(cand: &CandidateFile) -> Option<ConversationSummaryDto> {
    let (head, tail) = read_head_and_tail(&cand.path, cand.size)?;

    let mut id = default_id_for_candidate(cand);
    let mut cwd = String::new();
    let mut title = String::new();
    let mut raw_model = String::new();

    for line in head.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || !trimmed.starts_with('{') {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        extract_record_fields(
            cand.harness,
            &val,
            &mut id,
            &mut cwd,
            &mut title,
            &mut raw_model,
        );
    }

    // Prefer newest model from tail, and fill any missing title/cwd/id if head missed them.
    let mut tail_model = String::new();
    for line in tail.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || !trimmed.starts_with('{') {
            continue;
        }
        if !trimmed.contains("\"model\"") && !title.is_empty() && !cwd.is_empty() {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };
        extract_record_fields(
            cand.harness,
            &val,
            &mut id,
            &mut cwd,
            &mut title,
            &mut tail_model,
        );
    }

    let chosen_model = if !tail_model.is_empty() {
        tail_model
    } else {
        raw_model
    };
    let (model, _effort) = normalize_model_display(&chosen_model, "");

    if cand.harness == "claude" && cwd.is_empty() {
        cwd = decode_claude_project_cwd(&cand.path);
    }
    cwd = normalize_cwd(&cwd);

    let final_title = if !title.is_empty() {
        truncate_title(&title)
    } else if !cwd.is_empty() {
        Path::new(&cwd)
            .file_name()
            .and_then(|n| n.to_str())
            .map(truncate_title)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| truncate_title(&id))
    } else {
        truncate_title(&id)
    };

    Some(ConversationSummaryDto {
        id,
        harness: cand.harness.to_string(),
        title: final_title,
        cwd,
        path: cand.path.to_string_lossy().into_owned(),
        updated_at_ms: cand.updated_at_ms,
        model,
    })
}

fn default_id_for_candidate(cand: &CandidateFile) -> String {
    if cand.harness == "agy"
        && let Some(brain_id) = cand
            .path
            .parent()
            .and_then(Path::parent)
            .and_then(Path::parent)
            .and_then(Path::file_name)
            .and_then(|n| n.to_str())
        && !brain_id.is_empty()
    {
        return brain_id.to_string();
    }
    cand.path
        .file_stem()
        .and_then(|n| n.to_str())
        .unwrap_or("session")
        .to_string()
}

fn extract_record_fields(
    harness: &str,
    val: &Value,
    id: &mut String,
    cwd: &mut String,
    title: &mut String,
    model: &mut String,
) {
    match harness {
        "claude" => {
            if let Some(sid) = val
                .get("sessionId")
                .or_else(|| val.get("session_id"))
                .and_then(Value::as_str)
                && !sid.trim().is_empty()
            {
                *id = sid.trim().to_string();
            }
            if cwd.is_empty()
                && let Some(c) = val.get("cwd").and_then(Value::as_str)
                && !c.trim().is_empty()
            {
                *cwd = c.trim().to_string();
            }
            if let Some(m) = val
                .get("message")
                .and_then(|msg| msg.get("model"))
                .or_else(|| val.get("model"))
                .and_then(Value::as_str)
                && is_real_model(m)
            {
                *model = m.trim().to_string();
            }
            if title.is_empty()
                && val.get("type").and_then(Value::as_str) == Some("user")
                && let Some(content) = val.get("message").and_then(|m| m.get("content"))
                && let Some(prompt) = extract_claude_user_text(content)
            {
                *title = prompt;
            }
        }
        "codex" => {
            let rec_type = val.get("type").and_then(Value::as_str).unwrap_or("");
            let payload = val.get("payload").unwrap_or(val);
            if rec_type == "session_meta" {
                if let Some(sid) = payload
                    .get("id")
                    .or_else(|| payload.get("session_id"))
                    .and_then(Value::as_str)
                    && !sid.trim().is_empty()
                {
                    *id = sid.trim().to_string();
                }
                if cwd.is_empty()
                    && let Some(c) = payload.get("cwd").and_then(Value::as_str)
                    && !c.trim().is_empty()
                {
                    *cwd = c.trim().to_string();
                }
            } else if rec_type == "turn_context" {
                if cwd.is_empty()
                    && let Some(c) = payload.get("cwd").and_then(Value::as_str)
                    && !c.trim().is_empty()
                {
                    *cwd = c.trim().to_string();
                }
                if let Some(m) = payload.get("model").and_then(Value::as_str)
                    && is_real_model(m)
                {
                    *model = m.trim().to_string();
                }
            } else if rec_type == "event_msg" {
                let ev_type = payload.get("type").and_then(Value::as_str).unwrap_or("");
                if ev_type == "thread_settings_applied" {
                    let ts = payload.get("thread_settings").unwrap_or(payload);
                    if cwd.is_empty()
                        && let Some(c) = ts.get("cwd").and_then(Value::as_str)
                        && !c.trim().is_empty()
                    {
                        *cwd = c.trim().to_string();
                    }
                    if let Some(m) = ts.get("model").and_then(Value::as_str)
                        && is_real_model(m)
                    {
                        *model = m.trim().to_string();
                    }
                } else if title.is_empty()
                    && ev_type == "user_message"
                    && let Some(msg) = payload.get("message").and_then(Value::as_str)
                    && let Some(clean) = first_prompt_line(msg)
                {
                    *title = clean;
                }
            } else if title.is_empty()
                && rec_type == "response_item"
                && payload.get("role").and_then(Value::as_str) == Some("user")
                && let Some(arr) = payload.get("content").and_then(Value::as_array)
            {
                for chunk in arr {
                    if let Some(text) = chunk.get("text").and_then(Value::as_str)
                        && let Some(clean) = first_prompt_line(text)
                    {
                        *title = clean;
                        break;
                    }
                }
            }
        }
        _ => {
            // Antigravity transcript.jsonl
            let kind = val.get("type").and_then(Value::as_str).unwrap_or("");
            if cwd.is_empty()
                && let Some(c) = val.get("cwd").and_then(Value::as_str)
                && !c.trim().is_empty()
            {
                *cwd = c.trim().to_string();
            }
            if kind == "SYSTEM_MESSAGE"
                && cwd.is_empty()
                && let Some(content) = val.get("content").and_then(Value::as_str)
                && let Some(found) = extract_agy_cwd_from_system(content)
            {
                *cwd = found;
            }
            if kind == "PLANNER_RESPONSE"
                && let Some(m) = val.get("model").and_then(Value::as_str)
                && is_real_model(m)
            {
                *model = m.trim().to_string();
            }
            if title.is_empty()
                && kind == "USER_INPUT"
                && let Some(content) = val.get("content").and_then(Value::as_str)
            {
                let extracted = extract_agy_user_text(content);
                if let Some(clean) = first_prompt_line(&extracted) {
                    *title = clean;
                }
            }
        }
    }
}

fn is_real_model(raw: &str) -> bool {
    let trimmed = raw.trim();
    !trimmed.is_empty() && !trimmed.starts_with("MODEL_PLACEHOLDER")
}

fn extract_claude_user_text(content: &Value) -> Option<String> {
    if let Some(text) = content.as_str() {
        return first_prompt_line(text);
    }
    if let Some(arr) = content.as_array() {
        for block in arr {
            let btype = block.get("type").and_then(Value::as_str).unwrap_or("text");
            if btype == "text"
                && let Some(text) = block.get("text").and_then(Value::as_str)
                && let Some(clean) = first_prompt_line(text)
            {
                return Some(clean);
            }
        }
    }
    None
}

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

fn extract_agy_cwd_from_system(content: &str) -> Option<String> {
    for line in content.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("Command Working Directory:") {
            let path = rest.trim();
            if path.starts_with('/') {
                return Some(path.to_string());
            }
        }
    }
    if let Some(idx) = content.find("Active Workspaces:") {
        for line in content[idx..].lines().skip(1).take(6) {
            let trimmed = line.trim();
            if let Some(rest) = trimmed.strip_prefix("- ") {
                let path = rest.trim();
                if path.starts_with('/') {
                    return Some(path.to_string());
                }
            } else if !trimmed.is_empty() {
                break;
            }
        }
    }
    None
}

fn first_prompt_line(raw: &str) -> Option<String> {
    for line in raw.lines() {
        let t = line.trim();
        if t.is_empty()
            || t.starts_with('<')
            || t.starts_with("# Collaboration Mode")
            || t.starts_with("The following is a <SYSTEM_MESSAGE>")
        {
            continue;
        }
        return Some(t.split_whitespace().collect::<Vec<_>>().join(" "));
    }
    None
}

fn decode_claude_project_cwd(jsonl_path: &Path) -> String {
    let Some(dir_name) = jsonl_path
        .parent()
        .and_then(Path::file_name)
        .and_then(|n| n.to_str())
    else {
        return String::new();
    };
    if let Some(stripped) = dir_name.strip_prefix('-') {
        let candidate = format!("/{}", stripped.replace('-', "/"));
        return candidate;
    }
    String::new()
}

fn normalize_cwd(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed == "/" {
        return "/".to_string();
    }
    trimmed.trim_end_matches('/').to_string()
}

fn truncate_title(raw: &str) -> String {
    let collapsed = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut count = 0usize;
    let mut end_byte = collapsed.len();
    for (idx, ch) in collapsed.char_indices() {
        if count == MAX_TITLE_CHARS {
            end_byte = idx;
            break;
        }
        count += 1;
        let _ = ch;
    }
    if end_byte < collapsed.len() {
        let prefix = collapsed[..end_byte.saturating_sub(1)].trim_end();
        format!("{prefix}…")
    } else {
        collapsed
    }
}

fn matches_query(item: &ConversationSummaryDto, terms: &[String]) -> bool {
    let title = item.title.to_ascii_lowercase();
    let cwd = item.cwd.to_ascii_lowercase();
    let harness = item.harness.to_ascii_lowercase();
    let model = item.model.to_ascii_lowercase();

    terms.iter().all(|term| {
        title.contains(term)
            || cwd.contains(term)
            || harness.contains(term)
            || model.contains(term)
    })
}

fn compute_hot_folders(items: &[ConversationSummaryDto], now_ms: u64) -> Vec<String> {
    let mut scores: HashMap<String, (f64, u64)> = HashMap::new();
    let ln2 = std::f64::consts::LN_2;

    for item in items {
        if item.cwd.is_empty() {
            continue;
        }
        let age_days = now_ms.saturating_sub(item.updated_at_ms) as f64 / 86_400_000.0;
        let heat = (-age_days * ln2 / HALF_LIFE_DAYS).exp();
        let entry = scores.entry(item.cwd.clone()).or_insert((0.0, 0));
        entry.0 += heat;
        entry.1 = entry.1.max(item.updated_at_ms);
    }

    let mut ranked: Vec<(String, f64, u64)> = scores
        .into_iter()
        .map(|(cwd, (heat, latest))| (cwd, heat, latest))
        .collect();

    ranked.sort_by(|a, b| {
        b.1.partial_cmp(&a.1)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| b.2.cmp(&a.2))
            .then_with(|| a.0.cmp(&b.0))
    });

    ranked
        .into_iter()
        .take(MAX_HOT_FOLDERS)
        .map(|(cwd, _, _)| cwd)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process;

    fn temp_roots(tag: &str) -> (PathBuf, ConversationRoots) {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let root = env::temp_dir().join(format!(
            "lapisd_conv_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        let roots = ConversationRoots {
            claude_projects_dir: root.join("claude_projects"),
            codex_sessions_dir: root.join("codex_sessions"),
            agy_brain_dir: root.join("agy_brain"),
        };
        fs::create_dir_all(&roots.claude_projects_dir).unwrap();
        fs::create_dir_all(&roots.codex_sessions_dir).unwrap();
        fs::create_dir_all(&roots.agy_brain_dir).unwrap();
        (root, roots)
    }

    #[test]
    fn scans_filters_and_ranks_hot_folders() {
        let (root, roots) = temp_roots("scan");

        // Claude session
        let claude_proj = roots.claude_projects_dir.join("-tmp-alpha");
        fs::create_dir_all(&claude_proj).unwrap();
        let claude_file = claude_proj.join("sess-claude-1.jsonl");
        fs::write(
            &claude_file,
            concat!(
                r#"{"type":"user","sessionId":"sess-claude-1","cwd":"/tmp/alpha","message":{"content":"Optimize kernel launch latency"}}"#,
                "\n",
                r#"{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Done"}]}}"#,
                "\n"
            ),
        )
        .unwrap();

        // Codex session
        let codex_day = roots.codex_sessions_dir.join("2026").join("12").join("04");
        fs::create_dir_all(&codex_day).unwrap();
        let codex_file = codex_day.join("rollout-2026-12-04-abc.jsonl");
        fs::write(
            &codex_file,
            concat!(
                r#"{"type":"session_meta","payload":{"id":"codex-abc","cwd":"/tmp/beta"}}"#,
                "\n",
                r#"{"type":"turn_context","payload":{"model":"gpt-6.2-astra"}}"#,
                "\n",
                r#"{"type":"response_item","payload":{"role":"user","content":[{"type":"input_text","text":"Refactor parser state machine"}]}}"#,
                "\n"
            ),
        )
        .unwrap();

        // Agy session
        let agy_logs = roots
            .agy_brain_dir
            .join("agy-brain-99")
            .join(".system_generated")
            .join("logs");
        fs::create_dir_all(&agy_logs).unwrap();
        let agy_file = agy_logs.join("transcript.jsonl");
        fs::write(
            &agy_file,
            concat!(
                r#"{"step_index":0,"type":"SYSTEM_MESSAGE","content":"Command Working Directory: /tmp/alpha\n"}"#,
                "\n",
                r#"{"step_index":1,"type":"USER_INPUT","content":"<USER_REQUEST>\nBuild Swift UI sidebar\n</USER_REQUEST>"}"#,
                "\n",
                r#"{"step_index":2,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-xhigh","content":"Built"}"#,
                "\n"
            ),
        )
        .unwrap();

        // Tiny file that should be skipped
        let tiny_file = claude_proj.join("empty.jsonl");
        fs::write(&tiny_file, "{}\n").unwrap();

        let now_ms = current_epoch_ms() + 1_000;
        let (all, hot) = list_conversations_in_roots(&roots, None, 20, now_ms);
        assert_eq!(all.len(), 3);
        assert!(all.iter().any(|c| c.harness == "claude" && c.model == "Opus 5.5" && c.title.contains("Optimize kernel")));
        assert!(all.iter().any(|c| c.harness == "codex" && c.model == "Astra" && c.id == "codex-abc"));
        assert!(all.iter().any(|c| c.harness == "agy" && c.model == "Neon" && c.cwd == "/tmp/alpha"));

        // `/tmp/alpha` has 2 recent hits vs 1 for `/tmp/beta`
        assert_eq!(hot.first().map(String::as_str), Some("/tmp/alpha"));
        assert!(hot.contains(&"/tmp/beta".to_string()));

        // Multi-term query filter
        let (filtered, _) = list_conversations_in_roots(&roots, Some("swift neon"), 20, now_ms);
        assert_eq!(filtered.len(), 1);
        assert_eq!(filtered[0].harness, "agy");

        // Limit enforcement
        let (limited, _) = list_conversations_in_roots(&roots, None, 2, now_ms);
        assert_eq!(limited.len(), 2);

        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn truncates_long_titles_and_invokes_public_list() {
        let long = "x".repeat(120);
        let truncated = truncate_title(&long);
        assert_eq!(truncated.chars().count(), MAX_TITLE_CHARS);
        assert!(truncated.ends_with('…'));

        let (items, hot) = list_conversations(Some("zzzz_unlikely_query_match_987654"), 5);
        assert!(items.is_empty());
        assert!(hot.len() <= MAX_HOT_FOLDERS);
    }
}
