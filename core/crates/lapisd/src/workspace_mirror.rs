use crate::context_meter::{measure_transcript_context, window_for_model};
use lapis_core::{AttentionRequestDto, OfferInfo, normalize_effort, normalize_model_display};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Exact auto-cycle palette from Lapis `category_colors.hpp` ({1, 4, 6, 3, 7, 5, 2, 0}).
const CATEGORY_PALETTE: [&str; 8] = [
    "#6fa6ff", // blue
    "#71cf8a", // green
    "#b69cff", // purple
    "#e6c36a", // yellow
    "#56d0e0", // cyan
    "#f29ac6", // pink
    "#f2777e", // red
    "#9ba5b2", // grey
];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct MirroredSession {
    pub id: String,
    pub title: String,
    pub category: String,
    pub category_color: String,
    pub harness: String,
    pub program: String,
    pub cwd: String,
    pub model: String,
    pub effort: String,
    pub view_mode: String,
    pub status: String,
    pub needs_me: bool,
    pub unseen: bool,
    pub judge_reason: String,
    pub conversation_path: String,
    pub remote_host: String,
    pub context_tokens: u64,
    pub context_window: u64,
    pub offer: Option<OfferInfo>,
    #[serde(default)]
    pub attention_requests: Vec<AttentionRequestDto>,
    #[serde(default)]
    pub turn_started_at_ms: u64,
    #[serde(default)]
    pub queue_mode: String,
}

pub fn named_category_color(raw: &str) -> Option<&'static str> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "blue" => Some("#6fa6ff"),
        "green" => Some("#71cf8a"),
        "purple" => Some("#b69cff"),
        "yellow" => Some("#e6c36a"),
        "cyan" => Some("#56d0e0"),
        "pink" => Some("#f29ac6"),
        "red" => Some("#f2777e"),
        "grey" | "gray" => Some("#9ba5b2"),
        _ => None,
    }
}

pub fn category_color_by_order(order: usize) -> &'static str {
    CATEGORY_PALETTE[order % CATEGORY_PALETTE.len()]
}

/// Deterministic command-deck color for a category name.
pub fn category_color_for(category: &str) -> &'static str {
    let normalized = category.trim().to_ascii_lowercase();
    if normalized.is_empty() {
        return CATEGORY_PALETTE[0];
    }
    // FNV-1a 64-bit hash so palette assignment never varies across runs/platforms.
    let mut hash: u64 = 0xcbf29ce484222325;
    for b in normalized.as_bytes() {
        hash ^= u64::from(*b);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    CATEGORY_PALETTE[(hash as usize) % CATEGORY_PALETTE.len()]
}

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

/// Reads `~/.lapis/runtime/workspace.json` and `~/.lapis/runtime/agent_state.json`
/// (strictly read-only) and merges live metadata, transcript paths, and context usage.
pub fn load_live_lapis_mirror() -> Vec<MirroredSession> {
    let home = home_dir();
    let runtime = home.join(".lapis").join("runtime");
    load_mirror_from_paths(
        &runtime.join("workspace.json"),
        &runtime.join("agent_state.json"),
        &home,
    )
}

#[derive(Debug, Clone)]
struct CategoryMeta {
    order: usize,
    name: String,
    color: String,
}

#[derive(Debug, Default)]
struct LiveAgentState {
    model: String,
    effort: String,
    status: String,
    needs_me: bool,
    unseen: bool,
    judge_reason: String,
    offer: Option<OfferInfo>,
    attention_requests: Vec<AttentionRequestDto>,
    turn_started_at_ms: u64,
}

/// Testable core loader operating on explicit `workspace.json`, `agent_state.json`,
/// and `home_dir` paths.
pub fn load_mirror_from_paths(
    workspace_path: &Path,
    agent_state_path: &Path,
    home_dir: &Path,
) -> Vec<MirroredSession> {
    let Ok(ws_raw) = fs::read_to_string(workspace_path) else {
        return Vec::new();
    };
    let Ok(ws_root) = serde_json::from_str::<Value>(&ws_raw) else {
        return Vec::new();
    };

    let categories = parse_categories(&ws_root);
    let live_states = parse_agent_states(agent_state_path);

    let Some(agents) = ws_root.get("agents").and_then(Value::as_array) else {
        return Vec::new();
    };

    let mut keyed: Vec<(usize, MirroredSession)> = Vec::with_capacity(agents.len());
    for a in agents {
        let id = str_field(a, &["id"]).unwrap_or_default();
        if id.is_empty() {
            continue;
        }
        let title = str_field(a, &["title"]).unwrap_or_else(|| "agent".to_string());
        let cat_id = str_field(a, &["category"]).unwrap_or_default();
        let (cat_order, category, category_color) = if let Some(meta) = categories.get(&cat_id) {
            let color = if !meta.color.is_empty() {
                meta.color.clone()
            } else {
                category_color_by_order(meta.order).to_string()
            };
            (meta.order, meta.name.clone(), color)
        } else {
            let fallback = if !cat_id.is_empty() {
                cat_id
            } else {
                "general".to_string()
            };
            let color = category_color_for(&fallback).to_string();
            (usize::MAX, fallback, color)
        };

        let harness = str_field(a, &["harness"]).unwrap_or_else(|| "shell".to_string());
        let program = str_field(a, &["program"]).unwrap_or_else(|| "/bin/zsh".to_string());
        let args = extract_string_array(a, "arguments");
        let cwd = str_field(a, &["directory", "cwd"]).unwrap_or_else(|| ".".to_string());
        let raw_view_mode = str_field(a, &["view", "viewMode"])
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| "thread".to_string());
        let remote_host = str_field(a, &["remoteHost", "remote_host"]).unwrap_or_default();

        let (launch_raw_model, launch_raw_effort) = extract_model_effort_from_args(&args);
        let (launch_model, launch_effort) =
            normalize_model_display(&launch_raw_model, &launch_raw_effort);

        let live = live_states.get(&id);
        let (model, effort, raw_model_hint) = if let Some(st) = live {
            let (live_norm_model, live_norm_effort) = if st.model.is_empty() {
                (String::new(), normalize_effort(&st.effort))
            } else {
                normalize_model_display(&st.model, &st.effort)
            };
            let merged_model = if !live_norm_model.is_empty() {
                live_norm_model
            } else {
                launch_model.clone()
            };
            let merged_effort = if !live_norm_effort.is_empty() {
                live_norm_effort
            } else if !st.effort.is_empty() {
                normalize_effort(&st.effort)
            } else {
                launch_effort
            };
            let raw_hint = if !st.model.is_empty() && merged_model != launch_model {
                st.model.clone()
            } else if !launch_raw_model.is_empty() {
                launch_raw_model
            } else {
                st.model.clone()
            };
            (merged_model, merged_effort, raw_hint)
        } else {
            (launch_model, launch_effort, launch_raw_model)
        };

        let status = live
            .map(|st| st.status.as_str())
            .filter(|s| !s.is_empty())
            .unwrap_or("idle")
            .to_string();
        let needs_me = live.is_some_and(|st| st.needs_me);
        let unseen = live.is_some_and(|st| st.unseen);
        let judge_reason = live.map(|st| st.judge_reason.clone()).unwrap_or_default();
        let offer = live.and_then(|st| st.offer.clone());

        let conversation_path = resolve_transcript_path(a, &harness, &cwd, &args, home_dir);
        let view_mode = if !conversation_path.is_empty() {
            "thread".to_string()
        } else {
            raw_view_mode
        };
        let usage = if !conversation_path.is_empty() {
            measure_transcript_context(Path::new(&conversation_path), &harness, &raw_model_hint)
        } else {
            let window = window_for_model(&raw_model_hint, &model);
            crate::context_meter::ContextUsage { tokens: 0, window }
        };
        let context_window = if !raw_model_hint.is_empty() || !model.is_empty() {
            window_for_model(&raw_model_hint, &model)
        } else {
            usage.window
        };

        let attention_requests = live
            .map(|st| st.attention_requests.clone())
            .unwrap_or_default();
        let turn_started_at_ms = live.map(|st| st.turn_started_at_ms).unwrap_or(0);
        let queue_mode = match harness.as_str() {
            "codex" => "steer".to_string(),
            "agy" => "queue".to_string(),
            _ => "queue".to_string(),
        };

        keyed.push((
            cat_order,
            MirroredSession {
                id,
                title,
                category,
                category_color,
                harness,
                program,
                cwd,
                model,
                effort,
                view_mode,
                status,
                needs_me,
                unseen,
                judge_reason,
                conversation_path,
                remote_host,
                context_tokens: usage.tokens,
                context_window,
                offer,
                attention_requests,
                turn_started_at_ms,
                queue_mode,
            },
        ));
    }

    // Preserve workspace.json["categories"] order while keeping intra-category agent order.
    keyed.sort_by_key(|(order, _)| *order);
    keyed.into_iter().map(|(_, session)| session).collect()
}

fn parse_categories(ws_root: &Value) -> HashMap<String, CategoryMeta> {
    let mut map = HashMap::new();
    if let Some(cats) = ws_root.get("categories").and_then(Value::as_array) {
        for (order, c) in cats.iter().enumerate() {
            if let (Some(id), Some(name)) = (
                c.get("id").and_then(Value::as_str),
                c.get("name").and_then(Value::as_str),
            ) {
                let raw_color = c.get("color").and_then(Value::as_str).unwrap_or("");
                let color = if raw_color.starts_with('#') {
                    raw_color.to_string()
                } else if let Some(mapped) = named_category_color(raw_color) {
                    mapped.to_string()
                } else {
                    category_color_by_order(order).to_string()
                };
                map.insert(
                    id.to_string(),
                    CategoryMeta {
                        order,
                        name: name.to_string(),
                        color,
                    },
                );
            }
        }
    }
    map
}

fn parse_agent_states(path: &Path) -> HashMap<String, LiveAgentState> {
    let mut map = HashMap::new();
    let Ok(raw) = fs::read_to_string(path) else {
        return map;
    };
    let Ok(root) = serde_json::from_str::<Value>(&raw) else {
        return map;
    };

    if let Some(arr) = root.get("agents").and_then(Value::as_array) {
        for entry in arr {
            if let Some(id) = str_field(entry, &["id"]) {
                map.insert(id, parse_single_agent_state(entry));
            }
        }
    } else if let Some(obj) = root.get("agents").and_then(Value::as_object) {
        for (id, entry) in obj {
            map.insert(id.clone(), parse_single_agent_state(entry));
        }
    }
    map
}

fn parse_single_agent_state(entry: &Value) -> LiveAgentState {
    let offer = entry.get("offer").and_then(|o| {
        let obj = o.as_object()?;
        let key = obj.get("key").and_then(Value::as_str)?.to_string();
        let text = obj.get("text").and_then(Value::as_str)?.to_string();
        if key.is_empty() || text.is_empty() {
            return None;
        }
        let author = obj
            .get("author")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let seen = obj.get("seen").and_then(Value::as_bool).unwrap_or(false);
        Some(OfferInfo {
            key,
            text,
            author,
            seen,
        })
    });

    let status = str_field(entry, &["status"]).unwrap_or_default();
    let explicit_needs_me = entry
        .get("needsMe")
        .or_else(|| entry.get("needs_me"))
        .or_else(|| entry.get("needsAttention"))
        .or_else(|| entry.get("needs_attention"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let needed_at_ms = u64_field(entry, &["neededAtMs", "needed_at_ms"]).unwrap_or(0);
    let parked_at_ms = u64_field(entry, &["parkedAtMs", "parked_at_ms"]).unwrap_or(0);
    let needs_me = explicit_needs_me
        || (needed_at_ms > 0
            && needed_at_ms > parked_at_ms
            && !status.eq_ignore_ascii_case("working"));

    let explicit_reason = str_field(
        entry,
        &[
            "judgeReason",
            "judge_reason",
            "attentionReason",
            "attention_reason",
        ],
    )
    .map(|s| s.trim().to_string())
    .unwrap_or_default();

    let offer_said = entry
        .get("offer")
        .and_then(|o| o.get("said"))
        .and_then(Value::as_str)
        .unwrap_or("");

    let judge_reason = if !explicit_reason.is_empty() {
        explicit_reason
    } else if needs_me {
        format_single_line_excerpt(offer_said, 140)
    } else {
        String::new()
    };

    let mut attention_requests = Vec::new();
    if let Some(req_str) = str_field(entry, &["request"])
        && !req_str.trim().is_empty()
    {
        attention_requests.push(AttentionRequestDto {
            id: format!("req-{}", u64_field(entry, &["turnAtMs"]).unwrap_or(0)),
            summary: req_str,
            command: String::new(),
            cwd: String::new(),
            reason: judge_reason.clone(),
            options: Vec::new(),
        });
    }
    if let Some(arr) = entry.get("attentionRequests").and_then(Value::as_array) {
        for (i, item) in arr.iter().enumerate() {
            let summary = str_field(item, &["summary", "title", "message"]).unwrap_or_default();
            if summary.is_empty() {
                continue;
            }
            attention_requests.push(AttentionRequestDto {
                id: str_field(item, &["id"]).unwrap_or_else(|| format!("att-{i}")),
                summary,
                command: str_field(item, &["command"]).unwrap_or_default(),
                cwd: str_field(item, &["cwd", "directory"]).unwrap_or_default(),
                reason: str_field(item, &["reason"]).unwrap_or_default(),
                options: item
                    .get("options")
                    .and_then(Value::as_array)
                    .map(|opts| {
                        opts.iter()
                            .filter_map(Value::as_str)
                            .map(str::to_string)
                            .collect()
                    })
                    .unwrap_or_default(),
            });
        }
    }

    LiveAgentState {
        model: str_field(entry, &["model"]).unwrap_or_default(),
        effort: str_field(entry, &["effort"]).unwrap_or_default(),
        status,
        needs_me,
        unseen: entry
            .get("unseen")
            .and_then(Value::as_bool)
            .unwrap_or(false),
        judge_reason,
        offer,
        attention_requests,
        turn_started_at_ms: u64_field(entry, &["turnAtMs", "turn_at_ms"]).unwrap_or(0),
    }
}

fn format_single_line_excerpt(raw: &str, max_chars: usize) -> String {
    let collapsed = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    if collapsed.is_empty() || max_chars == 0 {
        return String::new();
    }
    if collapsed.chars().count() <= max_chars {
        return collapsed;
    }
    if max_chars == 1 {
        return "…".to_string();
    }
    let prefix: String = collapsed.chars().take(max_chars - 1).collect();
    format!("{}…", prefix.trim_end())
}

fn u64_field(val: &Value, keys: &[&str]) -> Option<u64> {
    for k in keys {
        if let Some(v) = val.get(*k) {
            if let Some(u) = v.as_u64() {
                return Some(u);
            }
            if let Some(i) = v.as_i64()
                && i >= 0
            {
                return Some(i as u64);
            }
            if let Some(f) = v.as_f64()
                && f.is_finite()
                && f >= 0.0
            {
                return Some(f as u64);
            }
        }
    }
    None
}

fn str_field(val: &Value, keys: &[&str]) -> Option<String> {
    for k in keys {
        if let Some(s) = val.get(*k).and_then(Value::as_str) {
            return Some(s.to_string());
        }
    }
    None
}

fn extract_string_array(val: &Value, key: &str) -> Vec<String> {
    val.get(key)
        .and_then(Value::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(Value::as_str)
                .map(String::from)
                .collect()
        })
        .unwrap_or_default()
}

fn extract_model_effort_from_args(args: &[String]) -> (String, String) {
    let mut model = String::new();
    let mut effort = String::new();
    let mut i = 0;
    while i < args.len() {
        let arg = args[i].as_str();
        if (arg == "--model" || arg == "-m") && i + 1 < args.len() {
            if model.is_empty() {
                model = args[i + 1].clone();
            }
            i += 2;
        } else if let Some(rest) = arg.strip_prefix("--model=") {
            if model.is_empty() {
                model = rest.to_string();
            }
            i += 1;
        } else if arg == "--effort" && i + 1 < args.len() {
            if effort.is_empty() {
                effort = args[i + 1].clone();
            }
            i += 2;
        } else if let Some(rest) = arg.strip_prefix("--effort=") {
            if effort.is_empty() {
                effort = rest.to_string();
            }
            i += 1;
        } else {
            i += 1;
        }
    }
    (model, effort)
}

fn extract_flag_value(args: &[String], flags: &[&str]) -> Option<String> {
    for (idx, arg) in args.iter().enumerate() {
        for flag in flags {
            if arg == flag && idx + 1 < args.len() {
                let next = &args[idx + 1];
                if !next.starts_with('-') {
                    return Some(next.clone());
                }
            } else if let Some(rest) = arg.strip_prefix(&format!("{flag}="))
                && !rest.is_empty()
            {
                return Some(rest.to_string());
            }
        }
    }
    None
}

fn resolve_transcript_path(
    agent: &Value,
    harness: &str,
    cwd: &str,
    args: &[String],
    home_dir: &Path,
) -> String {
    if let Some(explicit) = str_field(agent, &["conversationPath", "conversation_path"])
        && !explicit.is_empty()
        && Path::new(&explicit).exists()
    {
        return explicit;
    }

    let managed_id = agent
        .get("managedResume")
        .and_then(|m| m.get("identity"))
        .and_then(Value::as_str)
        .unwrap_or("");
    let conv_id = str_field(agent, &["conversation"]).unwrap_or_default();
    let resume_id = str_field(agent, &["resumeThread", "resume_thread"]).unwrap_or_default();

    match harness {
        "agy" => {
            let arg_conv = extract_flag_value(args, &["--conversation", "--resume", "-r"])
                .unwrap_or_default();
            let id = first_non_empty(&[conv_id.as_str(), managed_id, arg_conv.as_str()]);
            if id.is_empty() {
                return String::new();
            }
            let base = home_dir
                .join(".gemini")
                .join("antigravity-cli")
                .join("brain")
                .join(id)
                .join(".system_generated")
                .join("logs");
            for name in ["transcript.jsonl", "transcript_full.jsonl"] {
                let candidate = base.join(name);
                if candidate.exists() {
                    return candidate.to_string_lossy().into_owned();
                }
            }
            String::new()
        }
        "claude" => {
            let arg_sess = extract_flag_value(args, &["--resume", "-r", "--session-id"])
                .unwrap_or_default();
            let session_id = first_non_empty(&[
                resume_id.as_str(),
                managed_id,
                conv_id.as_str(),
                arg_sess.as_str(),
            ]);
            if session_id.is_empty() {
                return String::new();
            }
            resolve_claude_transcript(home_dir, cwd, session_id)
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default()
        }
        "codex" => {
            let arg_thread = extract_codex_resume_arg(args).unwrap_or_default();
            let thread_id = first_non_empty(&[
                resume_id.as_str(),
                managed_id,
                conv_id.as_str(),
                arg_thread.as_str(),
            ]);
            if thread_id.is_empty() {
                return String::new();
            }
            resolve_codex_transcript(home_dir, thread_id)
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default()
        }
        _ => String::new(),
    }
}

fn first_non_empty<'a>(candidates: &[&'a str]) -> &'a str {
    candidates
        .iter()
        .copied()
        .find(|s| !s.trim().is_empty())
        .unwrap_or("")
}

fn extract_codex_resume_arg(args: &[String]) -> Option<String> {
    for (idx, arg) in args.iter().enumerate() {
        if arg == "resume" && idx + 1 < args.len() {
            let next = &args[idx + 1];
            if !next.starts_with('-') {
                return Some(next.clone());
            }
        }
    }
    extract_flag_value(args, &["--resume", "-r"])
}

fn encode_claude_project_dir(cwd: &str) -> String {
    cwd.chars()
        .map(|c| match c {
            '/' | '.' | '_' | ' ' => '-',
            other => other,
        })
        .collect()
}

fn resolve_claude_transcript(home_dir: &Path, cwd: &str, session_id: &str) -> Option<PathBuf> {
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

fn resolve_codex_transcript(home_dir: &Path, thread_id: &str) -> Option<PathBuf> {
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
    // Search newest year/month/day folders first.
    dirs.sort_by(|a, b| b.cmp(a));
    for sub in dirs {
        if let Some(found) = find_matching_file_desc(&sub, suffix, max_depth - 1) {
            return Some(found);
        }
    }
    None
}

/// Sends a v1 JSON request (`focusAgent`, `draftPrompt`, `sendPrompt`) over
/// `~/.lapis/runtime/workspace-control.sock` so mirrored sessions in `LapisNext`
/// can control live `lapis` sessions without duplicating processes.
pub fn forward_to_lapis_control_sock(
    op: &str,
    id: &str,
    text: Option<&str>,
) -> Result<Value, String> {
    let sock_path = home_dir()
        .join(".lapis")
        .join("runtime")
        .join("workspace-control.sock");
    forward_to_control_sock_at(&sock_path, op, id, text)
}

pub fn forward_to_control_sock_at(
    sock_path: &Path,
    op: &str,
    id: &str,
    text: Option<&str>,
) -> Result<Value, String> {
    let payload = match op {
        "focusAgent" => json!({
            "version": 1,
            "request": "focusAgent",
            "id": id,
        }),
        "draftPrompt" | "sendPrompt" => json!({
            "version": 1,
            "request": op,
            "id": id,
            "text": text.unwrap_or(""),
        }),
        other => return Err(format!("unsupported control request: {other}")),
    };

    let mut stream = UnixStream::connect(sock_path)
        .map_err(|e| format!("connect {}: {e}", sock_path.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));

    let encoded = serde_json::to_string(&payload).map_err(|e| format!("encode request: {e}"))?;
    writeln!(stream, "{encoded}").map_err(|e| format!("write request: {e}"))?;
    stream.flush().map_err(|e| format!("flush request: {e}"))?;

    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    let n = reader
        .read_line(&mut line)
        .map_err(|e| format!("read response: {e}"))?;
    if n == 0 {
        return Err("empty response from workspace-control.sock".into());
    }

    let resp: Value =
        serde_json::from_str(line.trim()).map_err(|e| format!("parse control response: {e}"))?;
    if resp.get("ok").and_then(Value::as_bool) == Some(false) {
        let err_msg = resp
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("control request failed");
        return Err(err_msg.to_string());
    }
    Ok(resp)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;
    use std::thread;

    #[test]
    fn deterministic_category_colors_from_palette() {
        let c1 = category_color_for("apps");
        let c2 = category_color_for("Apps ");
        assert_eq!(c1, c2);
        assert!(CATEGORY_PALETTE.contains(&c1));
        assert!(CATEGORY_PALETTE.contains(&category_color_for("infinity")));
    }

    #[test]
    fn loads_and_merges_workspace_agent_state_and_transcripts() {
        let root = std::env::temp_dir().join(format!("lapis_mirror_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        let runtime = root.join("runtime");
        fs::create_dir_all(&runtime).unwrap();

        // Create agy transcript
        let agy_dir = home
            .join(".gemini/antigravity-cli/brain/conv-agy-1/.system_generated/logs");
        fs::create_dir_all(&agy_dir).unwrap();
        fs::write(
            agy_dir.join("transcript.jsonl"),
            r#"{"step_index":1,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-high","input_tokens":100,"cache_read_tokens":900,"output_tokens":50}"#,
        )
        .unwrap();

        // Create claude transcript
        let claude_dir = home.join(".claude/projects/-tmp-proj");
        fs::create_dir_all(&claude_dir).unwrap();
        fs::write(
            claude_dir.join("sess-cl-1.jsonl"),
            r#"{"type":"assistant","message":{"model":"claude-fable-5-2","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":500,"output_tokens":30}}}"#,
        )
        .unwrap();

        // Create codex transcript
        let codex_dir = home.join(".codex/sessions/2026/12/04");
        fs::create_dir_all(&codex_dir).unwrap();
        fs::write(
            codex_dir.join("rollout-2026-12-04-thread-cx-1.jsonl"),
            r#"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":4000,"output_tokens":250,"total_tokens":4250}}}}"#,
        )
        .unwrap();

        let ws_path = runtime.join("workspace.json");
        fs::write(
            &ws_path,
            r#"{
              "categories": [{"id": "cat-1", "name": "apps"}],
              "agents": [
                {
                  "id": "a-agy",
                  "title": "lapis",
                  "category": "cat-1",
                  "harness": "agy",
                  "program": "/usr/local/bin/agy",
                  "arguments": ["--model", "gemini-4-hydrogen-high"],
                  "directory": "/tmp/proj",
                  "conversation": "conv-agy-1",
                  "view": "thread"
                },
                {
                  "id": "a-claude",
                  "title": "fable-worker",
                  "category": "cat-1",
                  "harness": "claude",
                  "program": "claude",
                  "arguments": ["--model", "claude-fable-5-2"],
                  "directory": "/tmp/proj",
                  "resumeThread": "sess-cl-1",
                  "view": "thread"
                },
                {
                  "id": "a-codex",
                  "title": "astra-worker",
                  "category": "cat-1",
                  "harness": "codex",
                  "program": "codex",
                  "arguments": ["resume", "thread-cx-1", "--model", "gpt-6.2-astra"],
                  "directory": "/tmp/proj",
                  "view": "thread"
                }
              ]
            }"#,
        )
        .unwrap();

        let state_path = runtime.join("agent_state.json");
        fs::write(
            &state_path,
            r#"{
              "agents": [
                {
                  "id": "a-agy",
                  "model": "Neon",
                  "effort": "xhigh",
                  "status": "working",
                  "needsMe": true,
                  "judgeReason": "approval gate",
                  "unseen": true,
                  "offer": {
                    "key": "k1",
                    "text": "ship it",
                    "author": "Gemini 4 Neon · xhigh",
                    "seen": false
                  }
                }
              ]
            }"#,
        )
        .unwrap();

        let sessions = load_mirror_from_paths(&ws_path, &state_path, &home);
        assert_eq!(sessions.len(), 3);

        let agy = &sessions[0];
        assert_eq!(agy.model, "Neon");
        assert_eq!(agy.effort, "xhigh");
        assert_eq!(agy.status, "working");
        assert!(agy.needs_me);
        assert!(agy.unseen);
        assert_eq!(agy.judge_reason, "approval gate");
        assert_eq!(agy.category, "apps");
        assert_eq!(agy.category_color, category_color_by_order(0));
        assert_eq!(agy.context_tokens, 1050);
        assert_eq!(agy.context_window, 1_048_576);
        assert_eq!(agy.offer.as_ref().unwrap().text, "ship it");

        let claude = &sessions[1];
        assert_eq!(claude.context_tokens, 560);
        assert_eq!(claude.context_window, 1_000_000);

        let codex = &sessions[2];
        assert_eq!(codex.context_tokens, 4250);
        assert_eq!(codex.context_window, 400_000);

        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn forwards_v1_control_requests_over_unix_socket() {
        let sock_path = std::env::temp_dir().join(format!(
            "lapis_ctrl_test_{}.sock",
            std::process::id()
        ));
        let _ = fs::remove_file(&sock_path);
        let listener = UnixListener::bind(&sock_path).unwrap();

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut writer = &stream;
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let req: Value = serde_json::from_str(line.trim()).unwrap();
                assert_eq!(req["version"], 1);
                if req["request"] == "sendPrompt" && req["id"] == "agent-1" {
                    assert_eq!(req["text"], "run tests");
                    writeln!(writer, r#"{{"ok":true,"id":"agent-1"}}"#).unwrap();
                } else {
                    writeln!(writer, r#"{{"ok":false,"error":"No such agent"}}"#).unwrap();
                }
            }
        });

        let ok = forward_to_control_sock_at(&sock_path, "sendPrompt", "agent-1", Some("run tests"))
            .expect("sendPrompt ok");
        assert_eq!(ok["ok"], true);

        let err = forward_to_control_sock_at(&sock_path, "focusAgent", "missing", None)
            .expect_err("missing agent error");
        assert_eq!(err, "No such agent");

        let _ = server.join();
        let _ = fs::remove_file(&sock_path);
    }

    #[test]
    fn infers_needs_me_from_timestamps_builds_offer_excerpt_and_preserves_category_order() {
        let root = std::env::temp_dir().join(format!(
            "lapis_mirror_fidelity_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        let runtime = root.join("runtime");
        fs::create_dir_all(&home).unwrap();
        fs::create_dir_all(&runtime).unwrap();

        let ws_path = runtime.join("workspace.json");
        fs::write(
            &ws_path,
            r#"{
              "categories": [
                {"id": "c-quick", "name": "quick Qs"},
                {"id": "c-inf", "name": "infinity"},
                {"id": "c-apps", "name": "apps"},
                {"id": "c-mc", "name": "minecraft"},
                {"id": "c-learn", "name": "learning"}
              ],
              "agents": [
                {"id": "a-apps-1", "title": "phonon", "category": "c-apps", "harness": "agy"},
                {"id": "a-apps-2", "title": "lapis", "category": "c-apps", "harness": "agy"},
                {"id": "a-mc-1", "title": "netherite", "category": "c-mc", "harness": "agy"},
                {"id": "a-inf-1", "title": "main", "category": "c-inf", "harness": "agy"},
                {"id": "a-learn-1", "title": "anthropic", "category": "c-learn", "harness": "agy"},
                {"id": "a-quick-1", "title": "gregtech", "category": "c-quick", "harness": "agy"},
                {"id": "a-quick-2", "title": "infatoshi", "category": "c-quick", "harness": "agy"}
              ]
            }"#,
        )
        .unwrap();

        let long_said = "First line has details.\n\nSecond line explains that all 5 PhononBench v1 baselines finished stratified-120 official AMEND scoring and need review before pushing further changes.";
        assert!(long_said.chars().count() > 140);

        let state_path = runtime.join("agent_state.json");
        fs::write(
            &state_path,
            serde_json::json!({
                "agents": [
                    {
                        "id": "a-apps-1",
                        "status": "idle",
                        "unseen": true,
                        "neededAtMs": 1796374519965_u64,
                        "parkedAtMs": 1796374144721_u64,
                        "offer": {
                            "key": "k-apps-1",
                            "text": "ok update",
                            "author": "Fable 5.2 · high",
                            "seen": false,
                            "said": long_said
                        }
                    },
                    {
                        "id": "a-apps-2",
                        "status": "working",
                        "unseen": false,
                        "neededAtMs": 1796374147960_u64,
                        "parkedAtMs": 1796371948500_u64,
                        "offer": {
                            "key": "k-apps-2",
                            "text": "ok update",
                            "author": "Opus 5.5 · high",
                            "seen": false,
                            "said": "Should stay suppressed while working."
                        }
                    },
                    {
                        "id": "a-mc-1",
                        "status": "idle",
                        "unseen": false,
                        "neededAtMs": 1796333730228_u64,
                        "parkedAtMs": 1796370291527_u64
                    },
                    {
                        "id": "a-inf-1",
                        "status": "idle",
                        "unseen": true,
                        "neededAtMs": 1796373342911_u64,
                        "parkedAtMs": 1796373342911_u64,
                        "offer": {
                            "key": "k-inf-1",
                            "text": "ship",
                            "author": "Hydrogen · medium",
                            "seen": true,
                            "said": "Parked at equal timestamp."
                        }
                    },
                    {
                        "id": "a-learn-1",
                        "status": "idle",
                        "unseen": true,
                        "neededAtMs": 1796360091418_u64
                    },
                    {
                        "id": "a-quick-1",
                        "status": "idle",
                        "needsAttention": true,
                        "attentionReason": "needs choice on config"
                    }
                ]
            })
            .to_string(),
        )
        .unwrap();

        let sessions = load_mirror_from_paths(&ws_path, &state_path, &home);
        let ordered_ids: Vec<&str> = sessions.iter().map(|s| s.id.as_str()).collect();
        assert_eq!(
            ordered_ids,
            vec![
                "a-quick-1",
                "a-quick-2",
                "a-inf-1",
                "a-apps-1",
                "a-apps-2",
                "a-mc-1",
                "a-learn-1",
            ]
        );
        let ordered_cats: Vec<&str> = sessions.iter().map(|s| s.category.as_str()).collect();
        assert_eq!(
            ordered_cats,
            vec![
                "quick Qs",
                "quick Qs",
                "infinity",
                "apps",
                "apps",
                "minecraft",
                "learning",
            ]
        );

        let by_id: HashMap<&str, &MirroredSession> =
            sessions.iter().map(|s| (s.id.as_str(), s)).collect();

        // neededAtMs > parkedAtMs & idle -> needs_me = true, judge_reason <= 140 single-line excerpt
        let apps1 = by_id["a-apps-1"];
        assert!(apps1.needs_me);
        assert!(apps1.unseen);
        assert!(!apps1.judge_reason.is_empty());
        assert!(!apps1.judge_reason.contains('\n'));
        assert!(apps1.judge_reason.chars().count() <= 140);
        assert!(apps1.judge_reason.starts_with("First line has details. Second line"));

        // status == "working" suppresses needs_me even when neededAtMs > parkedAtMs
        let apps2 = by_id["a-apps-2"];
        assert!(!apps2.needs_me);
        assert_eq!(apps2.judge_reason, "");

        // parkedAtMs > neededAtMs -> needs_me = false
        assert!(!by_id["a-mc-1"].needs_me);

        // parkedAtMs == neededAtMs -> needs_me = false
        assert!(!by_id["a-inf-1"].needs_me);
        assert_eq!(by_id["a-inf-1"].judge_reason, "");

        // neededAtMs > 0 with absent parkedAtMs -> needs_me = true
        assert!(by_id["a-learn-1"].needs_me);

        // explicit needsAttention + attentionReason
        let quick1 = by_id["a-quick-1"];
        assert!(quick1.needs_me);
        assert_eq!(quick1.judge_reason, "needs choice on config");

        let _ = fs::remove_dir_all(&root);
    }
}
