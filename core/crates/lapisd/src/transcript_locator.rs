use lapis_core::parse_transcript_file;
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::UNIX_EPOCH;

pub fn encode_claude_project_dir(cwd: &str) -> String {
    cwd.chars()
        .map(|c| match c {
            '/' | '.' | '_' | ' ' => '-',
            other => other,
        })
        .collect()
}

pub fn expected_claude_transcript_path(home_dir: &Path, cwd: &str, session_id: &str) -> PathBuf {
    home_dir
        .join(".claude")
        .join("projects")
        .join(encode_claude_project_dir(cwd))
        .join(format!("{session_id}.jsonl"))
}

pub fn resolve_claude_transcript(home_dir: &Path, cwd: &str, session_id: &str) -> Option<PathBuf> {
    let projects_dir = home_dir.join(".claude").join("projects");
    if !projects_dir.is_dir() {
        return None;
    }
    let filename = format!("{session_id}.jsonl");
    if !cwd.is_empty() {
        let direct = projects_dir
            .join(encode_claude_project_dir(cwd))
            .join(&filename);
        if direct.exists() {
            return Some(direct);
        }
    }
    let Ok(entries) = fs::read_dir(&projects_dir) else {
        return None;
    };
    for entry in entries.flatten() {
        let candidate = entry.path().join(&filename);
        if candidate.exists() {
            return Some(candidate);
        }
    }
    None
}

pub fn resolve_agy_transcript(home_dir: &Path, conv_id: &str) -> Option<PathBuf> {
    if conv_id.trim().is_empty() {
        return None;
    }
    let base = home_dir
        .join(".gemini")
        .join("antigravity-cli")
        .join("brain")
        .join(conv_id)
        .join(".system_generated")
        .join("logs");
    for name in ["transcript.jsonl", "transcript_full.jsonl"] {
        let candidate = base.join(name);
        if candidate.exists() {
            return Some(candidate);
        }
    }
    None
}

pub fn resolve_codex_transcript(home_dir: &Path, thread_id: &str) -> Option<PathBuf> {
    let sessions_dir = home_dir.join(".codex").join("sessions");
    if !sessions_dir.is_dir() {
        return None;
    }
    let suffix = format!("{thread_id}.jsonl");
    find_matching_file_desc(&sessions_dir, &suffix, 4)
}

fn find_matching_file_desc(dir: &Path, suffix: &str, max_depth: usize) -> Option<PathBuf> {
    let Ok(entries) = fs::read_dir(dir) else {
        return None;
    };
    let mut dirs = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_file() {
            if let Some(name) = path.file_name().and_then(|n| n.to_str())
                && name.ends_with(suffix)
            {
                return Some(path);
            }
        } else if max_depth > 0 && path.is_dir() {
            dirs.push(path);
        }
    }
    dirs.sort_by(|a, b| b.cmp(a));
    for sub in dirs {
        if let Some(found) = find_matching_file_desc(&sub, suffix, max_depth - 1) {
            return Some(found);
        }
    }
    None
}

fn file_mtime_ms(path: &Path) -> u64 {
    fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

fn codex_session_cwd(path: &Path) -> Option<String> {
    let file = fs::File::open(path).ok()?;
    let reader = BufReader::new(file);
    for line in reader.lines().take(6).flatten() {
        let Ok(val) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if val.get("type").and_then(Value::as_str) == Some("session_meta")
            && let Some(cwd) = val
                .get("payload")
                .and_then(|p| p.get("cwd"))
                .and_then(Value::as_str)
        {
            return Some(cwd.to_string());
        }
    }
    None
}

/// Discovers a newly written Codex rollout under `~/.codex/sessions` created at or after
/// `since_ms` whose `session_meta.payload.cwd` matches `cwd` and is not already claimed.
pub fn discover_codex_transcript_since(
    home_dir: &Path,
    cwd: &str,
    since_ms: u64,
    claimed: &HashSet<String>,
) -> Option<PathBuf> {
    let sessions_dir = home_dir.join(".codex").join("sessions");
    if !sessions_dir.is_dir() {
        return None;
    }
    let threshold = since_ms.saturating_sub(2_000);
    let mut best: Option<(u64, PathBuf)> = None;
    collect_recent_codex_rollouts(&sessions_dir, 4, threshold, cwd, claimed, &mut best);
    best.map(|(_, path)| path)
}

fn canonical_cwd_eq(a: &str, b: &str) -> bool {
    if a == b {
        return true;
    }
    match (fs::canonicalize(a), fs::canonicalize(b)) {
        (Ok(ca), Ok(cb)) => ca == cb,
        _ => false,
    }
}

fn collect_recent_codex_rollouts(
    dir: &Path,
    max_depth: usize,
    threshold_ms: u64,
    cwd: &str,
    claimed: &HashSet<String>,
    best: &mut Option<(u64, PathBuf)>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut dirs = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_file() {
            if path.extension().and_then(|s| s.to_str()) != Some("jsonl") {
                continue;
            }
            let path_str = path.to_string_lossy();
            if claimed.contains(path_str.as_ref()) {
                continue;
            }
            let mtime = file_mtime_ms(&path);
            if mtime < threshold_ms {
                continue;
            }
            if !cwd.is_empty()
                && !codex_session_cwd(&path)
                    .as_deref()
                    .is_some_and(|found| canonical_cwd_eq(found, cwd))
            {
                continue;
            }
            if best.as_ref().is_none_or(|(prev, _)| mtime > *prev) {
                *best = Some((mtime, path));
            }
        } else if max_depth > 0 && path.is_dir() {
            dirs.push(path);
        }
    }
    dirs.sort_by(|a, b| b.cmp(a));
    // Only descend into the newest folders (YYYY/MM/DD) to keep discovery cheap.
    for sub in dirs.into_iter().take(2) {
        collect_recent_codex_rollouts(&sub, max_depth - 1, threshold_ms, cwd, claimed, best);
        if best.is_some() {
            break;
        }
    }
}

/// Discovers a newly created `agy` transcript under `~/.gemini/antigravity-cli/brain`
/// modified at or after `since_ms` and not already claimed by another session.
pub fn discover_agy_transcript_since(
    home_dir: &Path,
    since_ms: u64,
    claimed: &HashSet<String>,
) -> Option<PathBuf> {
    let brain_dir = home_dir
        .join(".gemini")
        .join("antigravity-cli")
        .join("brain");
    if !brain_dir.is_dir() {
        return None;
    }
    let threshold = since_ms.saturating_sub(2_000);
    let Ok(entries) = fs::read_dir(&brain_dir) else {
        return None;
    };
    let mut best: Option<(u64, PathBuf)> = None;
    for entry in entries.flatten() {
        let logs = entry.path().join(".system_generated").join("logs");
        let candidate = logs.join("transcript.jsonl");
        if !candidate.is_file() {
            continue;
        }
        let path_str = candidate.to_string_lossy();
        if claimed.contains(path_str.as_ref()) {
            continue;
        }
        let mtime = file_mtime_ms(&candidate);
        if mtime < threshold {
            continue;
        }
        if best.as_ref().is_none_or(|(prev, _)| mtime > *prev) {
            best = Some((mtime, candidate));
        }
    }
    best.map(|(_, path)| path)
}

#[derive(Clone)]
struct CachedPreview {
    mtime_ms: u64,
    size: u64,
    text: String,
}

fn preview_cache() -> &'static Mutex<HashMap<String, CachedPreview>> {
    static CACHE: OnceLock<Mutex<HashMap<String, CachedPreview>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Returns a short, mtime-cached plain-text preview from the tail of a session's transcript
/// so `List` polls can populate `SessionInfo.preview` without re-parsing unchanged files.
pub fn cached_transcript_preview(conversation_path: &str, harness: &str) -> String {
    if conversation_path.is_empty() {
        return String::new();
    }
    let path = Path::new(conversation_path);
    let Ok(meta) = fs::metadata(path) else {
        return String::new();
    };
    let size = meta.len();
    let mtime_ms = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);

    if let Ok(guard) = preview_cache().lock()
        && let Some(hit) = guard.get(conversation_path)
        && hit.mtime_ms == mtime_ms
        && hit.size == size
    {
        return hit.text.clone();
    }

    let preview = match parse_transcript_file(path, Some(harness), 16) {
        Ok(parsed) => {
            let mut lines = Vec::new();
            for item in parsed.items.iter().rev() {
                let raw = if !item.text.trim().is_empty() {
                    item.text.as_str()
                } else if !item.title.trim().is_empty() {
                    item.title.as_str()
                } else {
                    continue;
                };
                let compact = raw.split_whitespace().collect::<Vec<_>>().join(" ");
                if compact.is_empty() {
                    continue;
                }
                let clipped: String = compact.chars().take(120).collect();
                lines.push(clipped);
                if lines.len() >= 3 {
                    break;
                }
            }
            lines.reverse();
            lines.join("\n")
        }
        Err(_) => String::new(),
    };

    if let Ok(mut guard) = preview_cache().lock() {
        if guard.len() > 256 {
            guard.clear();
        }
        guard.insert(
            conversation_path.to_string(),
            CachedPreview {
                mtime_ms,
                size,
                text: preview.clone(),
            },
        );
    }
    preview
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn predicts_claude_transcript_path_from_cwd_and_uuid() {
        let p = expected_claude_transcript_path(
            Path::new("/Users/test"),
            "/Users/test/dev/lapis.rs",
            "11111111-2222-3333-4444-555555555555",
        );
        assert_eq!(
            p,
            PathBuf::from(
                "/Users/test/.claude/projects/-Users-test-dev-lapis-rs/11111111-2222-3333-4444-555555555555.jsonl"
            )
        );
    }

    #[test]
    fn discovers_codex_rollout_matching_cwd_and_skips_claimed() {
        let tmp = std::env::temp_dir().join(format!(
            "lapis-codex-discover-{}",
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let day_dir = tmp.join(".codex/sessions/2026/12/10");
        fs::create_dir_all(&day_dir).unwrap();
        let file = day_dir.join("rollout-2026-12-10-abc.jsonl");
        fs::write(
            &file,
            "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"/tmp/demo\"}}\n",
        )
        .unwrap();

        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_millis() as u64;
        let mut claimed = HashSet::new();
        let found = discover_codex_transcript_since(&tmp, "/tmp/demo", now, &claimed);
        assert_eq!(found.as_deref(), Some(file.as_path()));

        claimed.insert(file.to_string_lossy().into_owned());
        assert_eq!(
            discover_codex_transcript_since(&tmp, "/tmp/demo", now, &claimed),
            None
        );
        let _ = fs::remove_dir_all(&tmp);
    }
}
