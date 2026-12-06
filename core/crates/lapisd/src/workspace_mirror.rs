use crate::context_meter::{measure_transcript_context, window_for_model};
use lapis_core::{
    AttentionRequestDto, OfferInfo, RenderFrameDto, StyledRunDto, normalize_effort,
    normalize_model_display,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpStream, ToSocketAddrs, UdpSocket};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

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
    pub needed_at_ms: u64,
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
    needed_at_ms: u64,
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
        let needed_at_ms = live.map(|st| st.needed_at_ms).unwrap_or(0);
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
                needed_at_ms,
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
    let unseen = entry
        .get("unseen")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let needed_at_ms = u64_field(entry, &["neededAtMs", "needed_at_ms"]).unwrap_or(0);
    let parked_at_ms = u64_field(entry, &["parkedAtMs", "parked_at_ms"]).unwrap_or(0);
    let has_requests = u64_field(entry, &["requests"]).unwrap_or(0) > 0
        || entry
            .get("attentionRequests")
            .and_then(Value::as_array)
            .is_some_and(|a| !a.is_empty());
    let needs_me = explicit_needs_me
        || has_requests
        || (unseen
            && (needed_at_ms == 0 || needed_at_ms > parked_at_ms)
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
        unseen,
        judge_reason,
        offer,
        attention_requests,
        turn_started_at_ms: u64_field(entry, &["turnAtMs", "turn_at_ms"]).unwrap_or(0),
        needed_at_ms,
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
    let sock_path = workspace_control_sock_path();
    forward_to_control_sock_at(&sock_path, op, id, text)
}

fn workspace_control_sock_path() -> PathBuf {
    home_dir()
        .join(".lapis")
        .join("runtime")
        .join("workspace-control.sock")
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
    send_control_json_at(sock_path, &payload)
}

/// Resolves a category display name or Qt Lapis category id to the matching Qt Lapis category `id`.
pub fn resolve_mirror_category_id(name_or_id: &str) -> Option<String> {
    let target = name_or_id.trim();
    if target.is_empty() {
        return None;
    }
    let ws_path = home_dir()
        .join(".lapis")
        .join("runtime")
        .join("workspace.json");
    let raw = fs::read_to_string(ws_path).ok()?;
    let root: Value = serde_json::from_str(&raw).ok()?;
    let cats = root.get("categories").and_then(Value::as_array)?;
    for cat in cats {
        let id = str_field(cat, &["id"]).unwrap_or_default();
        let name = str_field(cat, &["name"]).unwrap_or_default();
        if (!id.is_empty() && id == target)
            || (!name.is_empty() && name.eq_ignore_ascii_case(target))
        {
            return Some(if id.is_empty() { name } else { id });
        }
    }
    None
}

/// Sends any raw `version: 1` JSON object (e.g. `renameAgent`, `placeAgent`,
/// `restartAgent`, `createCategory`, `renameCategory`, `removeCategory`,
/// `placeCategory`, `closeAgent`) over `~/.lapis/runtime/workspace-control.sock`.
pub fn forward_mirrored_control(payload: Value) -> Result<Value, String> {
    let sock_path = workspace_control_sock_path();
    forward_raw_control_at(&sock_path, payload)
}

pub fn forward_raw_control_at(sock_path: &Path, mut payload: Value) -> Result<Value, String> {
    let Some(obj) = payload.as_object_mut() else {
        return Err("control payload must be a JSON object".into());
    };
    obj.entry("version").or_insert_with(|| json!(1));
    send_control_json_at(sock_path, &payload)
}

fn send_control_json_at(sock_path: &Path, payload: &Value) -> Result<Value, String> {
    let mut stream = UnixStream::connect(sock_path)
        .map_err(|e| format!("connect {}: {e}", sock_path.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));

    let encoded = serde_json::to_string(payload).map_err(|e| format!("encode request: {e}"))?;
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

#[allow(dead_code)]
const DEFAULT_REMOTE_PORT: u16 = 7349;
const REMOTE_CONNECT_TIMEOUT: Duration = Duration::from_millis(400);
const REMOTE_IO_TIMEOUT: Duration = Duration::from_millis(1500);
#[allow(dead_code)]
const REMOTE_CACHE_TTL: Duration = Duration::from_secs(30);

#[allow(dead_code)]
static REMOTE_ADDR_CACHE: OnceLock<Mutex<Option<(String, Instant)>>> = OnceLock::new();

#[allow(dead_code)]
fn remote_addr_cache() -> &'static Mutex<Option<(String, Instant)>> {
    REMOTE_ADDR_CACHE.get_or_init(|| Mutex::new(None))
}

#[allow(dead_code)]
fn invalidate_remote_addr_cache() {
    if let Ok(mut guard) = remote_addr_cache().lock() {
        *guard = None;
    }
}

fn format_host_port(host: &str, port: u16) -> String {
    let trimmed = host.trim();
    if trimmed.starts_with('[') {
        if trimmed.contains("]:") {
            trimmed.to_string()
        } else {
            format!("{trimmed}:{port}")
        }
    } else if trimmed.matches(':').count() == 1 {
        trimmed.to_string()
    } else if trimmed.contains(':') {
        format!("[{trimmed}]:{port}")
    } else {
        format!("{trimmed}:{port}")
    }
}

#[allow(dead_code)]
fn udp_local_ip_for(probe_target: &str) -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect(probe_target).ok()?;
    let ip = sock.local_addr().ok()?.ip();
    if ip.is_loopback() || ip.is_unspecified() {
        None
    } else {
        Some(ip.to_string())
    }
}

/// Discovers the live `lapis_remote.py` `host:port` endpoint.
///
/// Respects `LAPIS_REMOTE_HOST` when set; otherwise probes local non-loopback
/// overlay/LAN routes via UDP socket routing and verifies `/api/health` with a
/// matching `Host` header (avoiding `lapis_remote`'s 421 `Host` rejection).
#[allow(dead_code)]
pub fn find_remote_addr() -> Option<String> {
    if let Ok(explicit) = env::var("LAPIS_REMOTE_HOST") {
        let trimmed = explicit.trim();
        if !trimmed.is_empty() {
            return Some(format_host_port(trimmed, DEFAULT_REMOTE_PORT));
        }
    }

    if let Ok(guard) = remote_addr_cache().lock()
        && let Some((cached, cached_at)) = guard.as_ref()
        && cached_at.elapsed() < REMOTE_CACHE_TTL
    {
        return Some(cached.clone());
    }

    let mut candidates: Vec<String> = Vec::new();
    for probe in ["10.243.0.1:7349", "100.64.0.1:7349", "8.8.8.8:80"] {
        if let Some(ip) = udp_local_ip_for(probe) {
            let hp = format_host_port(&ip, DEFAULT_REMOTE_PORT);
            if !candidates.contains(&hp) {
                candidates.push(hp);
            }
        }
    }
    let loopback = format_host_port("127.0.0.1", DEFAULT_REMOTE_PORT);
    if !candidates.contains(&loopback) {
        candidates.push(loopback);
    }

    for candidate in candidates {
        if let Ok((status, _)) = http_request(&candidate, &candidate, "GET", "/api/health", None)
            && (200..300).contains(&status)
        {
            if let Ok(mut guard) = remote_addr_cache().lock() {
                *guard = Some((candidate.clone(), Instant::now()));
            }
            return Some(candidate);
        }
    }
    None
}

/// Parses `"#rrggbb"` (or `"rrggbb"`) into `0x00rrggbb`, returning `default` on invalid input.
pub fn parse_hex_rgb(hex: &str, default: u32) -> u32 {
    let trimmed = hex.trim();
    let raw = trimmed.strip_prefix('#').unwrap_or(trimmed);
    if raw.len() != 6 || !raw.bytes().all(|b| b.is_ascii_hexdigit()) {
        return default;
    }
    u32::from_str_radix(raw, 16)
        .map(|v| v & 0x00ff_ffff)
        .unwrap_or(default)
}

fn map_remote_style_flags(raw_flags: u8) -> u8 {
    // lapis_remote.py: BOLD=1, ITALIC=2, FAINT=4, UNDERLINE=8, STRIKE=16, CURSOR=32
    // lapis-vt / StyledRunDto: bit0=bold, bit1=italic, bit2=underline, bit3=inverse, bit4=faint
    let mut flags = 0u8;
    if (raw_flags & 1) != 0 {
        flags |= 1 << 0;
    }
    if (raw_flags & 2) != 0 {
        flags |= 1 << 1;
    }
    if (raw_flags & 8) != 0 {
        flags |= 1 << 2;
    }
    if (raw_flags & 4) != 0 {
        flags |= 1 << 4;
    }
    flags
}

/// Parses a `GET /api/agents/{id}/screen` JSON payload from `lapis_remote.py`
/// into `(revision, RenderFrameDto)`.
pub fn parse_remote_screen_frame_json(raw: &str) -> Option<(u64, RenderFrameDto)> {
    let val: Value = serde_json::from_str(raw).ok()?;
    if !val.is_object() {
        return None;
    }

    let revision = u64_field(&val, &["revision"]).unwrap_or(0);
    let cols = u64_field(&val, &["columns", "cols"]).and_then(|v| u16::try_from(v).ok())?;
    let rows = u64_field(&val, &["rows"]).and_then(|v| u16::try_from(v).ok())?;

    let cursor = val.get("cursor");
    let cursor_col = cursor
        .and_then(|c| u64_field(c, &["x", "col"]))
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(0);
    let cursor_row = cursor
        .and_then(|c| u64_field(c, &["y", "row"]))
        .and_then(|v| u16::try_from(v).ok())
        .unwrap_or(0);
    let cursor_visible = cursor
        .and_then(|c| c.get("visible"))
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let app_cursor_keys = val
        .get("applicationCursor")
        .and_then(Value::as_bool)
        .unwrap_or(false);

    let default_fg = val
        .get("foreground")
        .and_then(Value::as_str)
        .map(|s| parse_hex_rgb(s, 0x00d9_dee8))
        .unwrap_or(0x00d9_dee8);
    let default_bg = val
        .get("background")
        .and_then(Value::as_str)
        .map(|s| parse_hex_rgb(s, 0x000d_131d))
        .unwrap_or(0x000d_131d);

    let raw_lines = val.get("lines").and_then(Value::as_array)?;
    let mut lines = Vec::with_capacity(raw_lines.len());
    for line_val in raw_lines {
        let Some(spans) = line_val.as_array() else {
            lines.push(Vec::new());
            continue;
        };
        let mut runs = Vec::with_capacity(spans.len());
        for span_val in spans {
            let Some(parts) = span_val.as_array() else {
                continue;
            };
            let text = parts
                .first()
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let fg = parts
                .get(1)
                .and_then(Value::as_str)
                .map(|s| parse_hex_rgb(s, default_fg))
                .unwrap_or(default_fg);
            let bg = parts
                .get(2)
                .and_then(Value::as_str)
                .map(|s| parse_hex_rgb(s, default_bg))
                .unwrap_or(default_bg);
            let raw_flags = parts
                .get(3)
                .and_then(Value::as_u64)
                .and_then(|f| u8::try_from(f).ok())
                .unwrap_or(0);
            runs.push(StyledRunDto {
                text,
                fg,
                bg,
                flags: map_remote_style_flags(raw_flags),
            });
        }
        lines.push(runs);
    }

    let scroll_rows = rows as u64;
    Some((
        revision,
        RenderFrameDto {
            cols,
            rows,
            cursor_col,
            cursor_row,
            cursor_visible,
            cursor_shape: 0,
            bracketed_paste: false,
            app_cursor_keys,
            scroll_total: scroll_rows,
            scroll_offset: 0,
            scroll_len: scroll_rows,
            default_fg,
            default_bg,
            lines,
        },
    ))
}

fn encode_path_segment(seg: &str) -> String {
    let mut out = String::with_capacity(seg.len());
    for b in seg.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn find_header_end(buf: &[u8]) -> Option<(usize, usize)> {
    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
        return Some((pos, 4));
    }
    buf.windows(2)
        .position(|w| w == b"\n\n")
        .map(|pos| (pos, 2))
}

fn decode_chunked_body(raw: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut idx = 0usize;
    while idx < raw.len() {
        let rest = &raw[idx..];
        let line_end = rest.windows(2).position(|w| w == b"\r\n")?;
        let size_line = std::str::from_utf8(&rest[..line_end]).ok()?;
        let size_hex = size_line.split(';').next()?.trim();
        let size = usize::from_str_radix(size_hex, 16).ok()?;
        idx += line_end + 2;
        if size == 0 {
            return Some(out);
        }
        if idx + size > raw.len() {
            return None;
        }
        out.extend_from_slice(&raw[idx..idx + size]);
        idx += size;
        if raw.get(idx..idx + 2) == Some(b"\r\n") {
            idx += 2;
        }
    }
    Some(out)
}

fn http_request(
    addr: &str,
    host_hdr: &str,
    method: &str,
    path: &str,
    json_body: Option<&str>,
) -> Result<(u16, String), String> {
    let sock_addr = addr
        .to_socket_addrs()
        .map_err(|e| format!("resolve {addr}: {e}"))?
        .next()
        .ok_or_else(|| format!("no socket address for {addr}"))?;

    let mut stream = TcpStream::connect_timeout(&sock_addr, REMOTE_CONNECT_TIMEOUT)
        .map_err(|e| format!("connect {addr}: {e}"))?;
    let _ = stream.set_read_timeout(Some(REMOTE_IO_TIMEOUT));
    let _ = stream.set_write_timeout(Some(REMOTE_IO_TIMEOUT));

    let req = if let Some(body) = json_body {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_hdr}\r\nX-Lapis-Client: lapis-next\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        )
    } else {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_hdr}\r\nX-Lapis-Client: lapis-next\r\nConnection: close\r\n\r\n"
        )
    };

    stream
        .write_all(req.as_bytes())
        .map_err(|e| format!("write {method} {path}: {e}"))?;
    stream
        .flush()
        .map_err(|e| format!("flush {method} {path}: {e}"))?;

    let mut buf = Vec::with_capacity(4096);
    let mut chunk = [0u8; 4096];
    let mut header_meta: Option<(usize, usize, Option<usize>)> = None;

    loop {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if header_meta.is_none()
                    && let Some((hdr_end, sep_len)) = find_header_end(&buf)
                {
                    let hdr_str = String::from_utf8_lossy(&buf[..hdr_end]);
                    let content_len = hdr_str.lines().skip(1).find_map(|line| {
                        let (k, v) = line.split_once(':')?;
                        if k.trim().eq_ignore_ascii_case("content-length") {
                            v.trim().parse::<usize>().ok()
                        } else {
                            None
                        }
                    });
                    header_meta = Some((hdr_end, sep_len, content_len));
                }
                if let Some((hdr_end, sep_len, Some(cl))) = header_meta
                    && buf.len() >= hdr_end + sep_len + cl
                {
                    break;
                }
            }
            Err(e) if buf.is_empty() => {
                return Err(format!("read {method} {path}: {e}"));
            }
            Err(_) => break,
        }
    }

    let (hdr_end, sep_len) =
        find_header_end(&buf).ok_or_else(|| "incomplete HTTP response headers".to_string())?;
    let hdr_str = String::from_utf8_lossy(&buf[..hdr_end]);
    let status_line = hdr_str
        .lines()
        .next()
        .ok_or_else(|| "missing HTTP status line".to_string())?;
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|code| code.parse::<u16>().ok())
        .ok_or_else(|| format!("invalid HTTP status line: {status_line}"))?;

    let is_chunked = hdr_str.lines().skip(1).any(|line| {
        line.split_once(':').is_some_and(|(k, v)| {
            k.trim().eq_ignore_ascii_case("transfer-encoding")
                && v.to_ascii_lowercase().contains("chunked")
        })
    });
    let raw_body = &buf[hdr_end + sep_len..];
    let body_bytes = if is_chunked {
        decode_chunked_body(raw_body).unwrap_or_else(|| raw_body.to_vec())
    } else {
        raw_body.to_vec()
    };
    let body = String::from_utf8_lossy(&body_bytes).into_owned();
    Ok((status, body))
}

fn http_post_json(
    addr: &str,
    host_hdr: &str,
    path: &str,
    payload: &Value,
) -> Result<(), String> {
    let encoded = serde_json::to_string(payload).map_err(|e| format!("encode body: {e}"))?;
    let (status, body) = http_request(addr, host_hdr, "POST", path, Some(&encoded))?;
    if (200..300).contains(&status) {
        return Ok(());
    }
    let detail = serde_json::from_str::<Value>(&body)
        .ok()
        .and_then(|v| v.get("error").and_then(Value::as_str).map(str::to_string))
        .unwrap_or_else(|| body.trim().to_string());
    if detail.is_empty() {
        Err(format!("HTTP {status} from {path}"))
    } else {
        Err(format!("HTTP {status}: {detail}"))
    }
}

/// Fetches a live terminal render frame from `lapis_remote.py` (`GET /api/agents/{id}/screen`).
pub fn fetch_mirrored_render_frame(id: &str) -> Option<(u64, RenderFrameDto)> {
    let addr = find_remote_addr()?;
    let result = fetch_render_frame_from_addr(&addr, &addr, id);
    if result.is_none() {
        invalidate_remote_addr_cache();
    }
    result
}

pub fn fetch_render_frame_from_addr(
    addr: &str,
    host_hdr: &str,
    id: &str,
) -> Option<(u64, RenderFrameDto)> {
    let path = format!("/api/agents/{}/screen", encode_path_segment(id));
    let (status, body) = http_request(addr, host_hdr, "GET", &path, None).ok()?;
    if status != 200 {
        return None;
    }
    parse_remote_screen_frame_json(&body)
}

/// Sends an interrupt (`Ctrl-C`) or `Escape` stop signal to a mirrored session via `lapis_remote.py`.
pub fn forward_mirrored_stop(id: &str, ctrl_c: bool) -> Result<(), String> {
    let addr = find_remote_addr()
        .ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
    let res = forward_mirrored_stop_at(&addr, id, ctrl_c);
    if res.is_err() {
        invalidate_remote_addr_cache();
    }
    res
}

fn forward_mirrored_stop_at(addr: &str, id: &str, ctrl_c: bool) -> Result<(), String> {
    let path = format!("/api/agents/{}/stop", encode_path_segment(id));
    let key = if ctrl_c { "interrupt" } else { "escape" };
    http_post_json(addr, addr, &path, &json!({ "key": key }))
}

/// Submits prompt text to a mirrored session via `lapis_remote.py` `/submit`,
/// falling back to `workspace-control.sock` `sendPrompt`.
pub fn forward_mirrored_submit(id: &str, text: &str) -> Result<(), String> {
    let addr = find_remote_addr();
    let sock_path = workspace_control_sock_path();
    let res = forward_mirrored_submit_at(addr.as_deref(), &sock_path, id, text);
    if res.is_err() {
        invalidate_remote_addr_cache();
    }
    res
}

fn forward_mirrored_submit_at(
    addr: Option<&str>,
    sock_path: &Path,
    id: &str,
    text: &str,
) -> Result<(), String> {
    let mut remote_err = None;
    if let Some(remote_addr) = addr {
        let path = format!("/api/agents/{}/submit", encode_path_segment(id));
        match http_post_json(remote_addr, remote_addr, &path, &json!({ "text": text })) {
            Ok(()) => return Ok(()),
            Err(e) => remote_err = Some(e),
        }
    }
    match forward_to_control_sock_at(sock_path, "sendPrompt", id, Some(text)) {
        Ok(_) => Ok(()),
        Err(sock_err) => match remote_err {
            Some(re) => Err(format!("{re}; control fallback failed: {sock_err}")),
            None => Err(sock_err),
        },
    }
}

/// Forwards raw terminal input (submit on `\r`/`\n`, stop on `\x03`/`\x1b`, or draft text)
/// to a mirrored session.
#[allow(dead_code)]
pub fn forward_mirrored_input(id: &str, text: &str) -> Result<(), String> {
    let addr = find_remote_addr();
    let sock_path = workspace_control_sock_path();
    forward_mirrored_input_at(addr.as_deref(), &sock_path, id, text)
}

fn forward_mirrored_input_at(
    addr: Option<&str>,
    sock_path: &Path,
    id: &str,
    text: &str,
) -> Result<(), String> {
    if text == "\x03" {
        let remote_addr = addr.ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
        return forward_mirrored_stop_at(remote_addr, id, true);
    }
    if text == "\x1b" {
        let remote_addr = addr.ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
        return forward_mirrored_stop_at(remote_addr, id, false);
    }
    if text.ends_with('\r') || text.ends_with('\n') {
        let trimmed = text.trim_end_matches(['\r', '\n']);
        return forward_mirrored_submit_at(addr, sock_path, id, trimmed);
    }
    if text.is_empty() {
        return Ok(());
    }
    forward_to_control_sock_at(sock_path, "draftPrompt", id, Some(text)).map(|_| ())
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

    #[test]
    fn parses_hex_rgb_and_remote_screen_frame_json() {
        assert_eq!(parse_hex_rgb("#d9dee8", 0), 0x00d9_dee8);
        assert_eq!(parse_hex_rgb("0D131D", 0), 0x000d_131d);
        assert_eq!(parse_hex_rgb("bad", 0x0011_2233), 0x0011_2233);

        let sample = serde_json::json!({
            "revision": 42,
            "columns": 80,
            "rows": 24,
            "cursor": {"x": 12, "y": 5, "visible": true},
            "applicationCursor": true,
            "foreground": "#d9dee8",
            "background": "#0d131d",
            "lines": [
                [
                    ["hello ", "#71cf8a", null, 1, 0, 6],
                    ["world", null, "#1e2a3a", 10, 6, 5]
                ],
                [
                    ["faint", "#9ba5b2", null, 4, 0, 5]
                ]
            ]
        })
        .to_string();

        let (rev, frame) = parse_remote_screen_frame_json(&sample).expect("valid remote frame");
        assert_eq!(rev, 42);
        assert_eq!(frame.cols, 80);
        assert_eq!(frame.rows, 24);
        assert_eq!(frame.cursor_col, 12);
        assert_eq!(frame.cursor_row, 5);
        assert!(frame.cursor_visible);
        assert!(frame.app_cursor_keys);
        assert_eq!(frame.default_fg, 0x00d9_dee8);
        assert_eq!(frame.default_bg, 0x000d_131d);
        assert_eq!(frame.scroll_total, 24);
        assert_eq!(frame.scroll_len, 24);
        assert_eq!(frame.lines.len(), 2);

        assert_eq!(frame.lines[0][0].text, "hello ");
        assert_eq!(frame.lines[0][0].fg, 0x0071_cf8a);
        assert_eq!(frame.lines[0][0].bg, 0x000d_131d);
        assert_eq!(frame.lines[0][0].flags, 1); // bold

        assert_eq!(frame.lines[0][1].text, "world");
        assert_eq!(frame.lines[0][1].fg, 0x00d9_dee8);
        assert_eq!(frame.lines[0][1].bg, 0x001e_2a3a);
        assert_eq!(frame.lines[0][1].flags, (1 << 1) | (1 << 2)); // italic | underline

        assert_eq!(frame.lines[1][0].flags, 1 << 4); // faint
    }

    #[test]
    fn forwards_raw_control_payloads_over_unix_socket() {
        let sock_path = std::env::temp_dir().join(format!(
            "lapis_raw_ctrl_test_{}.sock",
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
                if req["request"] == "renameAgent" {
                    assert_eq!(req["id"], "a-1");
                    assert_eq!(req["title"], "new-name");
                    writeln!(writer, r#"{{"ok":true}}"#).unwrap();
                } else {
                    writeln!(writer, r#"{{"ok":false,"error":"cannot create"}}"#).unwrap();
                }
            }
        });

        let ok = forward_raw_control_at(
            &sock_path,
            json!({ "request": "renameAgent", "id": "a-1", "title": "new-name" }),
        )
        .expect("renameAgent ok");
        assert_eq!(ok["ok"], true);

        let err = forward_raw_control_at(
            &sock_path,
            json!({ "version": 1, "request": "createCategory", "name": "" }),
        )
        .expect_err("createCategory error");
        assert_eq!(err, "cannot create");

        let _ = server.join();
        let _ = fs::remove_file(&sock_path);
    }

    #[test]
    fn fetches_screen_and_posts_stop_over_http11() {
        use std::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap().to_string();
        let host_hdr = addr.clone();

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut request_line = String::new();
                reader.read_line(&mut request_line).unwrap();
                let mut host_ok = false;
                let mut client_ok = false;
                let mut content_len = 0usize;
                loop {
                    let mut hdr = String::new();
                    reader.read_line(&mut hdr).unwrap();
                    if hdr == "\r\n" || hdr.is_empty() {
                        break;
                    }
                    let lower = hdr.to_ascii_lowercase();
                    if lower.starts_with("host:") {
                        host_ok = true;
                    }
                    if lower.starts_with("x-lapis-client:") && lower.contains("lapis-next") {
                        client_ok = true;
                    }
                    if let Some(rest) = lower.strip_prefix("content-length:") {
                        content_len = rest.trim().parse().unwrap_or(0);
                    }
                }
                assert!(host_ok && client_ok);

                let mut writer = &stream;
                if request_line.starts_with("GET /api/agents/ag-1/screen ") {
                    let body = serde_json::json!({
                        "revision": 7,
                        "columns": 40,
                        "rows": 10,
                        "cursor": {"x": 3, "y": 1, "visible": false},
                        "applicationCursor": false,
                        "foreground": "#d9dee8",
                        "background": "#0d131d",
                        "lines": [[["ok", "#6fa6ff", null, 0, 0, 2]]]
                    })
                    .to_string();
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                } else if request_line.starts_with("POST /api/agents/ag-1/stop ") {
                    let mut body_buf = vec![0u8; content_len];
                    reader.read_exact(&mut body_buf).unwrap();
                    let parsed: Value = serde_json::from_slice(&body_buf).unwrap();
                    assert_eq!(parsed["key"], "interrupt");
                    let body = r#"{"ok":true}"#;
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                }
            }
        });

        let (rev, frame) =
            fetch_render_frame_from_addr(&addr, &host_hdr, "ag-1").expect("screen fetched");
        assert_eq!(rev, 7);
        assert_eq!(frame.cols, 40);
        assert_eq!(frame.lines[0][0].text, "ok");
        assert_eq!(frame.lines[0][0].fg, 0x006f_a6ff);

        http_post_json(
            &addr,
            &host_hdr,
            "/api/agents/ag-1/stop",
            &json!({ "key": "interrupt" }),
        )
        .expect("stop post ok");

        let _ = server.join();
    }

    #[test]
    fn submits_via_http_with_control_sock_fallback_and_routes_raw_input() {
        use std::net::TcpListener;

        assert_eq!(format_host_port("10.0.0.2", 7349), "10.0.0.2:7349");
        assert_eq!(format_host_port("10.0.0.2:8000", 7349), "10.0.0.2:8000");
        assert_eq!(format_host_port("fd00::1", 7349), "[fd00::1]:7349");

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap().to_string();

        let http_server = thread::spawn(move || {
            for stream in listener.incoming().take(3).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut request_line = String::new();
                reader.read_line(&mut request_line).unwrap();
                let mut content_len = 0usize;
                loop {
                    let mut hdr = String::new();
                    reader.read_line(&mut hdr).unwrap();
                    if hdr == "\r\n" || hdr.is_empty() {
                        break;
                    }
                    if let Some(rest) = hdr.to_ascii_lowercase().strip_prefix("content-length:") {
                        content_len = rest.trim().parse().unwrap_or(0);
                    }
                }
                let mut body_buf = vec![0u8; content_len];
                reader.read_exact(&mut body_buf).unwrap();
                let parsed: Value = serde_json::from_slice(&body_buf).unwrap();
                let mut writer = &stream;
                if request_line.starts_with("POST /api/agents/ag-1/submit ") {
                    if parsed["text"] == "force-fallback" {
                        let body = r#"{"error":"busy"}"#;
                        write!(
                            writer,
                            "HTTP/1.1 409 Conflict\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                            body.len(),
                            body
                        )
                        .unwrap();
                    } else {
                        assert_eq!(parsed["text"], "hello");
                        let body = r#"{"ok":true}"#;
                        write!(
                            writer,
                            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                            body.len(),
                            body
                        )
                        .unwrap();
                    }
                } else if request_line.starts_with("POST /api/agents/ag-1/stop ") {
                    assert_eq!(parsed["key"], "escape");
                    let body = r#"{"ok":true}"#;
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                }
            }
        });

        let sock_path = std::env::temp_dir().join(format!(
            "lapis_input_fallback_test_{}.sock",
            std::process::id()
        ));
        let _ = fs::remove_file(&sock_path);
        let unix_listener = UnixListener::bind(&sock_path).unwrap();
        let unix_server = thread::spawn(move || {
            for stream in unix_listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut writer = &stream;
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let req: Value = serde_json::from_str(line.trim()).unwrap();
                assert!(req["request"] == "sendPrompt" || req["request"] == "draftPrompt");
                writeln!(writer, r#"{{"ok":true}}"#).unwrap();
            }
        });

        // 1. Submit via HTTP with stripped \r\n
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "hello\r\n").unwrap();
        // 2. Escape key routes to /stop
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "\x1b").unwrap();
        // 3. HTTP 409 falls back to workspace-control.sock sendPrompt
        forward_mirrored_submit_at(Some(&addr), &sock_path, "ag-1", "force-fallback").unwrap();
        // 4. Non-newline text routes to draftPrompt
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "partial").unwrap();

        let _ = http_server.join();
        let _ = unix_server.join();
        let _ = fs::remove_file(&sock_path);
    }
}
