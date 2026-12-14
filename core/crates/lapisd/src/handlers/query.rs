use crate::chime;
use crate::config;
use crate::context_meter::{ContextUsage, measure_transcript_context};
use crate::conversation_index;
use crate::mirror::{fetch_wire_render_frame, has_local_session_socket, load_live_lapis_mirror};
use crate::session::now_ms;
use crate::state::{DaemonState, mirror_enabled};
use crate::tools_and_models;
use crate::usage_meter;
use lapis_core::{
    DaemonRequest, DaemonResponse, PROTOCOL_VERSION, ParsedTranscript, SearchHitDto, SessionInfo,
    TranscriptKind, detect_terminal_error, extract_live_stream_reply, parse_transcript_file,
};
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::UNIX_EPOCH;

#[derive(Clone)]
struct CachedTranscriptEntry {
    mtime_ns: u128,
    byte_len: u64,
    parsed: Arc<ParsedTranscript>,
    usage: ContextUsage,
}

static TRANSCRIPT_CACHE: OnceLock<Mutex<HashMap<(String, String), CachedTranscriptEntry>>> =
    OnceLock::new();

fn transcript_cache() -> &'static Mutex<HashMap<(String, String), CachedTranscriptEntry>> {
    TRANSCRIPT_CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn file_mtime_and_len(path: &Path) -> Option<(u128, u64)> {
    let meta = fs::metadata(path).ok()?;
    let mtime_ns = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    Some((mtime_ns, meta.len()))
}

fn load_transcript_cached(
    conv_path: &str,
    harness: &str,
    fallback_model: &str,
) -> Result<(Arc<ParsedTranscript>, ContextUsage), String> {
    let path = Path::new(conv_path);
    let stamp = file_mtime_and_len(path);
    let key = (conv_path.to_string(), harness.to_string());

    if let Some((mtime_ns, byte_len)) = stamp
        && let Ok(guard) = transcript_cache().lock()
        && let Some(hit) = guard.get(&key)
        && hit.mtime_ns == mtime_ns
        && hit.byte_len == byte_len
    {
        return Ok((Arc::clone(&hit.parsed), hit.usage));
    }

    let parsed = Arc::new(parse_transcript_file(path, Some(harness), 0)?);
    let eff_model = if !parsed.model.is_empty() {
        parsed.model.as_str()
    } else {
        fallback_model
    };
    let usage = measure_transcript_context(path, harness, eff_model);

    if let Some((mtime_ns, byte_len)) = stamp
        && let Ok(mut guard) = transcript_cache().lock()
    {
        if guard.len() >= 64 {
            guard.clear();
        }
        guard.insert(
            key,
            CachedTranscriptEntry {
                mtime_ns,
                byte_len,
                parsed: Arc::clone(&parsed),
                usage,
            },
        );
    }

    Ok((parsed, usage))
}

pub(super) fn handle(
    req: DaemonRequest,
    state: &Arc<Mutex<DaemonState>>,
    shutdown: &Arc<AtomicBool>,
) -> DaemonResponse {
    match req {
        DaemonRequest::Ping => {
            let count = state.lock().map(|s| s.sessions.len()).unwrap_or(0);
            DaemonResponse::Pong {
                version: PROTOCOL_VERSION,
                pid: process::id(),
                sessions: count,
            }
        }
        DaemonRequest::List => match state.lock() {
            Ok(guard) => DaemonResponse::Sessions {
                sessions: guard.list(),
                categories: guard.categories.clone(),
                focused_id: guard.focused_id.clone(),
                browser_url: guard.browser_url.clone(),
                closed_count: guard.closed_stack.len(),
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::SyncMirror => {
            let snapshot = if mirror_enabled() {
                load_live_lapis_mirror()
            } else {
                Vec::new()
            };
            let count = snapshot.len();
            match state.lock() {
                Ok(mut guard) => {
                    guard.dismissed_mirrors.clear();
                    guard.apply_mirror_snapshot(snapshot, false);
                    DaemonResponse::Ok {
                        message: format!("synced {count} mirrored sessions"),
                    }
                }
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            }
        }
        DaemonRequest::Transcript { id, max_items } => {
            let (
                conv_path,
                harness,
                model,
                effort,
                mut plain_screen,
                queue_mode,
                mirrored,
                spawned_at_ms,
                status,
                turn_started_at_ms,
            ) = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => (
                        rec.conversation_path.clone(),
                        rec.harness.clone(),
                        rec.model.clone(),
                        rec.effort.clone(),
                        rec.pty
                            .as_ref()
                            .and_then(|p| p.capture_plain().ok())
                            .unwrap_or_default(),
                        rec.queue_mode.clone(),
                        rec.mirrored,
                        rec.spawned_at_ms,
                        rec.status.clone(),
                        rec.turn_started_at_ms,
                    ),
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };

            let active_turn = status.eq_ignore_ascii_case("working")
                || (turn_started_at_ms > 0 && now_ms().saturating_sub(turn_started_at_ms) < 12_000);
            if plain_screen.is_empty()
                && mirrored
                && active_turn
                && has_local_session_socket(&id)
                && let Ok(meta) = fetch_wire_render_frame(&id, 0)
            {
                let mut text = String::new();
                for line in &meta.frame.lines {
                    for run in line {
                        text.push_str(&run.text);
                    }
                    while text.ends_with(' ') {
                        text.pop();
                    }
                    text.push('\n');
                }
                plain_screen = text;
            }

            let mut terminal_error = if !plain_screen.is_empty() {
                detect_terminal_error(&plain_screen)
            } else {
                String::new()
            };

            if conv_path.is_empty() {
                if terminal_error.is_empty()
                    && !mirrored
                    && spawned_at_ms > 0
                    && now_ms().saturating_sub(spawned_at_ms) >= 15_000
                    && harness != "shell"
                {
                    terminal_error = "No transcript file detected yet; the agent may be waiting on a login or workspace trust prompt.".into();
                }
                let live_reply = if active_turn && !plain_screen.is_empty() {
                    extract_live_stream_reply(&plain_screen, &harness, "", "")
                } else {
                    String::new()
                };
                return DaemonResponse::Transcript {
                    id,
                    model,
                    effort,
                    items: Vec::new(),
                    total_items: 0,
                    running_tasks: Vec::new(),
                    terminal_error,
                    live_thought: String::new(),
                    live_reply,
                    work_started_at_ms: 0,
                    active_step_count: 0,
                    queue_mode,
                };
            }

            let limit = max_items.unwrap_or(240);
            match load_transcript_cached(&conv_path, &harness, &model) {
                Ok((parsed, usage)) => {
                    let (mut eff_model, mut eff_effort) = (
                        if !parsed.model.is_empty() {
                            parsed.model.clone()
                        } else {
                            model
                        },
                        if !parsed.effort.is_empty() {
                            parsed.effort.clone()
                        } else {
                            effort
                        },
                    );
                    let eff_queue_mode = if !parsed.queue_mode.is_empty() {
                        parsed.queue_mode.clone()
                    } else {
                        queue_mode
                    };
                    if let Ok(mut guard) = state.lock()
                        && let Some(rec) = guard.sessions.get_mut(&id)
                    {
                        if rec.override_active(&parsed.model, &parsed.effort) {
                            eff_model = rec.model.clone();
                            eff_effort = rec.effort.clone();
                        } else {
                            if !parsed.model.is_empty() {
                                rec.model = parsed.model.clone();
                            }
                            if !parsed.effort.is_empty() {
                                rec.effort = parsed.effort.clone();
                            }
                        }
                        if usage.tokens > 0 {
                            rec.context_tokens = usage.tokens;
                        }
                        if usage.window > 0 {
                            rec.context_window = usage.window;
                        }
                        rec.queue_mode = eff_queue_mode.clone();
                    }
                    let total_items = parsed.items.len();
                    let items = if limit > 0 && total_items > limit {
                        parsed.items[total_items - limit..].to_vec()
                    } else {
                        parsed.items.clone()
                    };
                    let want_stream = active_turn
                        || parsed.active_step_count > 0
                        || !parsed.live_thought.is_empty();
                    let live_reply = if want_stream && !plain_screen.is_empty() {
                        let last_prompt = parsed
                            .items
                            .iter()
                            .rev()
                            .find(|i| i.kind == TranscriptKind::Prompt)
                            .map_or("", |i| i.text.as_str());
                        let last_reply = parsed
                            .items
                            .iter()
                            .rev()
                            .find(|i| i.kind == TranscriptKind::Reply)
                            .map_or("", |i| i.text.as_str());
                        extract_live_stream_reply(&plain_screen, &harness, last_prompt, last_reply)
                    } else {
                        String::new()
                    };
                    DaemonResponse::Transcript {
                        id,
                        model: eff_model,
                        effort: eff_effort,
                        items,
                        total_items,
                        running_tasks: parsed.running_tasks.clone(),
                        terminal_error,
                        live_thought: parsed.live_thought.clone(),
                        live_reply,
                        work_started_at_ms: parsed.work_started_at_ms,
                        active_step_count: parsed.active_step_count,
                        queue_mode: eff_queue_mode,
                    }
                }
                Err(error) => DaemonResponse::Error { error },
            }
        }
        DaemonRequest::ListConversations { query, limit } => {
            let (items, hot_folders) =
                conversation_index::list_conversations(query.as_deref(), limit.unwrap_or(80));
            DaemonResponse::Conversations { items, hot_folders }
        }
        DaemonRequest::ProbeTools { force } => DaemonResponse::ToolStatuses {
            tools: tools_and_models::probe_tools(force),
        },
        DaemonRequest::ListHarnessModels => {
            let (harnesses, ssh_hosts) = tools_and_models::list_harness_catalog();
            DaemonResponse::HarnessModels {
                harnesses,
                ssh_hosts,
            }
        }
        DaemonRequest::ListSlashCommands { harness, cwd } => DaemonResponse::SlashCommands {
            commands: tools_and_models::list_slash_commands(&harness, &cwd),
        },
        DaemonRequest::GetUsage => DaemonResponse::Usage {
            summary: usage_meter::compute_usage_summary(),
        },
        DaemonRequest::SearchSessions { query } => {
            let q = query.trim().to_ascii_lowercase();
            let terms: Vec<&str> = q.split_whitespace().collect();
            let snapshot: Vec<(SessionInfo, String)> = match state.lock() {
                Ok(guard) => guard
                    .list()
                    .into_iter()
                    .map(|info| {
                        let screen = guard
                            .sessions
                            .get(&info.id)
                            .and_then(|r| r.pty.as_ref())
                            .and_then(|p| p.capture_plain().ok())
                            .unwrap_or_default();
                        (info, screen)
                    })
                    .collect(),
                Err(_) => Vec::new(),
            };
            let mut hits = Vec::new();
            for (info, screen) in snapshot {
                let meta_hay = format!(
                    "{} {} {} {} {} {}",
                    info.title, info.category, info.harness, info.model, info.cwd, info.remote_host
                )
                .to_ascii_lowercase();
                if terms.is_empty() || terms.iter().all(|t| meta_hay.contains(t)) {
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet: if !info.judge_reason.is_empty() {
                            info.judge_reason
                        } else {
                            info.model
                        },
                        match_source: "meta".into(),
                    });
                    continue;
                }
                if let Some(line) = screen
                    .lines()
                    .rev()
                    .find(|l| terms.iter().all(|t| l.to_ascii_lowercase().contains(t)))
                {
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet: line.trim().chars().take(160).collect(),
                        match_source: "terminal".into(),
                    });
                    continue;
                }
                if !info.conversation_path.is_empty()
                    && let Ok(parsed) = parse_transcript_file(
                        Path::new(&info.conversation_path),
                        Some(&info.harness),
                        40,
                    )
                    && let Some(item) = parsed.items.iter().rev().find(|i| {
                        terms
                            .iter()
                            .all(|t| i.text.to_ascii_lowercase().contains(t))
                    })
                {
                    let snippet = item
                        .text
                        .lines()
                        .find(|l| terms.iter().any(|t| l.to_ascii_lowercase().contains(t)))
                        .unwrap_or(&item.text)
                        .trim()
                        .chars()
                        .take(160)
                        .collect();
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet,
                        match_source: "transcript".into(),
                    });
                }
            }
            DaemonResponse::SearchResults { hits }
        }
        DaemonRequest::GetConfig
        | DaemonRequest::UpdateConfig { .. }
        | DaemonRequest::PatchConfig { .. } => {
            // Serialize read/merge/rename with category changes and other clients.
            let Ok(mut guard) = state.lock() else {
                return DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                };
            };
            let result = match req {
                DaemonRequest::GetConfig => Ok(config::load_config()),
                DaemonRequest::UpdateConfig { config } => config::save_config(&config),
                DaemonRequest::PatchConfig { changes } => config::patch_config(&changes),
                _ => unreachable!(),
            };
            let saved = match result {
                Ok(saved) => saved,
                Err(error) => return DaemonResponse::Error { error },
            };
            if guard.config != saved {
                guard.config = saved.clone();
                if !saved.guess_next_prompt {
                    for rec in guard.sessions.values_mut() {
                        rec.offer = None;
                    }
                }
                for (cat_name, hex) in &saved.category_colors {
                    if let Some(meta) = guard.categories.iter_mut().find(|c| &c.name == cat_name) {
                        meta.color = hex.clone();
                    }
                    for rec in guard.sessions.values_mut() {
                        if &rec.category == cat_name {
                            rec.category_color = hex.clone();
                        }
                    }
                }
            }
            DaemonResponse::Config { config: saved }
        }
        DaemonRequest::PlayChime { kind } => {
            chime::play_chime_kind(&kind);
            DaemonResponse::Ok {
                message: format!("played {kind} chime"),
            }
        }
        DaemonRequest::Shutdown => {
            shutdown.store(true, Ordering::SeqCst);
            DaemonResponse::Ok {
                message: "shutting down".into(),
            }
        }
        _ => unreachable!(),
    }
}
