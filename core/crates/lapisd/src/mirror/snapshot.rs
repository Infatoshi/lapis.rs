use super::home_dir;
use crate::context_meter::{measure_transcript_context, window_for_model};
use crate::palette::{category_color_by_order, category_color_for, named_category_color};
use lapis_core::{AttentionRequestDto, OfferInfo, normalize_effort, normalize_model_display};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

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

pub fn load_live_lapis_mirror() -> Vec<MirroredSession> {
    let home = home_dir();
    let runtime = home.join(".lapis").join("runtime");
    let mut sessions = load_mirror_from_paths(
        &runtime.join("workspace.json"),
        &runtime.join("agent_state.json"),
        &home,
    );
    if !super::cpp_lapis_daemon_alive() {
        sessions.retain(|s| {
            !s.remote_host.is_empty() || super::session_wire::has_local_session_socket(&s.id)
        });
        for s in &mut sessions {
            if !s.conversation_path.is_empty()
                && let Some((status, mtime_ms, model_opt, effort_opt)) =
                    infer_live_transcript_status(Path::new(&s.conversation_path), &s.harness)
            {
                s.status = status;
                if s.status == "working" {
                    s.turn_started_at_ms = s.turn_started_at_ms.max(mtime_ms);
                } else {
                    s.needed_at_ms = s.needed_at_ms.max(mtime_ms);
                }
                if let Some(m) = model_opt {
                    s.model = m;
                }
                if let Some(e) = effort_opt {
                    s.effort = e;
                }
            } else {
                s.status = "idle".to_string();
            }
            // Stale agent_state.json alerts/offers should not freeze forever when C++ daemon is off.
            s.attention_requests.clear();
            s.judge_reason.clear();
            s.needs_me = false;
            s.unseen = false;
        }
    }
    sessions
}

/// Tail-seeks the last 16 KiB of a JSONL transcript to derive live `working`/`idle` status,
/// file mtime (ms), and latest model/effort without needing C++ `lapis --serve` / `agent_state.json`.
fn infer_live_transcript_status(
    path: &Path,
    harness: &str,
) -> Option<(String, u64, Option<String>, Option<String>)> {
    let meta = fs::metadata(path).ok()?;
    let file_len = meta.len();
    let mtime_ms = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let now_ms = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0);
    let age_ms = now_ms.saturating_sub(mtime_ms);

    let mut file = File::open(path).ok()?;
    let start = file_len.saturating_sub(16 * 1024);
    file.seek(SeekFrom::Start(start)).ok()?;
    let mut buf = Vec::with_capacity((file_len - start) as usize);
    file.read_to_end(&mut buf).ok()?;
    let mut tail = String::from_utf8_lossy(&buf).into_owned();
    if start > 0
        && let Some(nl) = tail.find('\n')
    {
        tail.drain(..=nl);
    }

    let mut latest_model: Option<String> = None;
    let mut latest_effort: Option<String> = None;
    let mut inferred_status: Option<&'static str> = None;

    for line in tail.lines().rev() {
        let trimmed = line.trim();
        if !trimmed.starts_with('{') {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };

        if latest_model.is_none() {
            let raw_model = val
                .get("model")
                .and_then(Value::as_str)
                .or_else(|| val.pointer("/payload/model").and_then(Value::as_str))
                .or_else(|| val.pointer("/message/model").and_then(Value::as_str));
            let raw_effort = val
                .get("effort")
                .and_then(Value::as_str)
                .or_else(|| val.pointer("/payload/effort").and_then(Value::as_str))
                .unwrap_or("");
            if let Some(rm) = raw_model.filter(|s| !s.trim().is_empty()) {
                let (m, e) = normalize_model_display(rm, raw_effort);
                if !m.is_empty() {
                    latest_model = Some(m);
                }
                if !e.is_empty() {
                    latest_effort = Some(e);
                }
            }
        }

        if inferred_status.is_none() {
            match harness {
                "agy" => {
                    let typ = val.get("type").and_then(Value::as_str).unwrap_or("");
                    let st = val.get("status").and_then(Value::as_str).unwrap_or("");
                    if typ == "PLANNER_RESPONSE" {
                        let has_tools = val
                            .get("tool_calls")
                            .and_then(Value::as_array)
                            .is_some_and(|a| !a.is_empty());
                        let has_response = val
                            .get("response")
                            .or_else(|| val.get("content"))
                            .and_then(Value::as_str)
                            .is_some_and(|s| !s.trim().is_empty());
                        if !has_tools && st == "DONE" && has_response {
                            inferred_status = Some("idle");
                        } else if age_ms < 10 * 60 * 1000 {
                            inferred_status = Some("working");
                        } else {
                            inferred_status = Some("idle");
                        }
                    } else if matches!(typ, "USER_INPUT" | "GENERIC" | "TOOL_CALL")
                        || st == "RUNNING"
                    {
                        inferred_status = if age_ms < 10 * 60 * 1000 {
                            Some("working")
                        } else {
                            Some("idle")
                        };
                    }
                }
                "codex" => {
                    let typ = val.get("type").and_then(Value::as_str).unwrap_or("");
                    let ptype = val
                        .pointer("/payload/type")
                        .and_then(Value::as_str)
                        .unwrap_or("");
                    if typ == "event_msg" && matches!(ptype, "task_complete" | "turn_aborted") {
                        inferred_status = Some("idle");
                    } else if matches!(ptype, "task_started" | "user_message" | "function_call") {
                        inferred_status = if age_ms < 10 * 60 * 1000 {
                            Some("working")
                        } else {
                            Some("idle")
                        };
                    }
                }
                "claude" => {
                    let typ = val.get("type").and_then(Value::as_str).unwrap_or("");
                    if typ == "assistant" {
                        let has_tool = val
                            .pointer("/message/content")
                            .and_then(Value::as_array)
                            .is_some_and(|arr| {
                                arr.iter().any(|c| {
                                    c.get("type").and_then(Value::as_str) == Some("tool_use")
                                })
                            });
                        inferred_status = if has_tool && age_ms < 10 * 60 * 1000 {
                            Some("working")
                        } else {
                            Some("idle")
                        };
                    } else if typ == "user" {
                        inferred_status = if age_ms < 10 * 60 * 1000 {
                            Some("working")
                        } else {
                            Some("idle")
                        };
                    }
                }
                _ => {
                    inferred_status = if age_ms < 15_000 {
                        Some("working")
                    } else {
                        Some("idle")
                    };
                }
            }
        }

        if inferred_status.is_some() && latest_model.is_some() {
            break;
        }
    }

    let status = inferred_status
        .unwrap_or(if age_ms < 15_000 { "working" } else { "idle" })
        .to_string();
    Some((status, mtime_ms, latest_model, latest_effort))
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

pub(super) fn u64_field(val: &Value, keys: &[&str]) -> Option<u64> {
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

pub(super) fn str_field(val: &Value, keys: &[&str]) -> Option<String> {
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
            let arg_conv =
                extract_flag_value(args, &["--conversation", "--resume", "-r"]).unwrap_or_default();
            let id = first_non_empty(&[conv_id.as_str(), managed_id, arg_conv.as_str()]);
            crate::transcript_locator::resolve_agy_transcript(home_dir, id)
                .map(|p| p.to_string_lossy().into_owned())
                .unwrap_or_default()
        }
        "claude" => {
            let arg_sess =
                extract_flag_value(args, &["--resume", "-r", "--session-id"]).unwrap_or_default();
            let session_id = first_non_empty(&[
                resume_id.as_str(),
                managed_id,
                conv_id.as_str(),
                arg_sess.as_str(),
            ]);
            if session_id.is_empty() {
                return String::new();
            }
            crate::transcript_locator::resolve_claude_transcript(home_dir, cwd, session_id)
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
            crate::transcript_locator::resolve_codex_transcript(home_dir, thread_id)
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loads_and_merges_workspace_agent_state_and_transcripts() {
        let root = std::env::temp_dir().join(format!("lapis_mirror_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let home = root.join("home");
        let runtime = root.join("runtime");
        fs::create_dir_all(&runtime).unwrap();

        // Create agy transcript
        let agy_dir = home.join(".gemini/antigravity-cli/brain/conv-agy-1/.system_generated/logs");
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
    fn infers_needs_me_from_timestamps_builds_offer_excerpt_and_preserves_category_order() {
        let root =
            std::env::temp_dir().join(format!("lapis_mirror_fidelity_test_{}", std::process::id()));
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
        assert!(
            apps1
                .judge_reason
                .starts_with("First line has details. Second line")
        );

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
    fn agy_planner_response_with_content_infers_idle() {
        let root = std::env::temp_dir().join(format!(
            "lapis_agy_status_{}",
            std::time::SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&root).unwrap();
        let path = root.join("transcript.jsonl");

        // Final reply uses "content" (not "response") with status DONE and no tool_calls.
        fs::write(
            &path,
            concat!(
                r#"{"type":"USER_INPUT","status":"DONE","content":"fix it"}"#,
                "\n",
                r#"{"type":"PLANNER_RESPONSE","status":"DONE","model":"gemini-4-neon-high","content":"Done."}"#,
                "\n"
            ),
        )
        .unwrap();
        let (status, _, model, effort) =
            infer_live_transcript_status(&path, "agy").expect("status");
        assert_eq!(status, "idle");
        assert_eq!(model.as_deref(), Some("Neon"));
        assert_eq!(effort.as_deref(), Some("high"));

        // Tool-calling PLANNER_RESPONSE stays working.
        fs::write(
            &path,
            concat!(
                r#"{"type":"PLANNER_RESPONSE","status":"DONE","model":"gemini-4-neon-high","tool_calls":[{"name":"run_command"}]}"#,
                "\n"
            ),
        )
        .unwrap();
        let (status, _, _, _) = infer_live_transcript_status(&path, "agy").expect("status");
        assert_eq!(status, "working");

        let _ = fs::remove_dir_all(&root);
    }
}
