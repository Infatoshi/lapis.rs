use crate::chime;
use crate::config;
use crate::context_meter::measure_transcript_context;
use crate::conversation_index;
use crate::mirror::load_live_lapis_mirror;
use crate::session::now_ms;
use crate::state::{DaemonState, mirror_enabled};
use crate::tools_and_models;
use crate::usage_meter;
use lapis_core::{
    DaemonRequest, DaemonResponse, PROTOCOL_VERSION, SearchHitDto, SessionInfo,
    detect_terminal_error, parse_transcript_file,
};
use std::path::Path;
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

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
            let (conv_path, harness, model, effort, plain_screen, queue_mode, mirrored, spawned_at_ms) = match state.lock() {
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
                return DaemonResponse::Transcript {
                    id,
                    model,
                    effort,
                    items: Vec::new(),
                    running_tasks: Vec::new(),
                    terminal_error,
                    live_thought: String::new(),
                    work_started_at_ms: 0,
                    active_step_count: 0,
                    queue_mode,
                };
            }

            let limit = max_items.unwrap_or(240);
            match parse_transcript_file(Path::new(&conv_path), Some(&harness), limit) {
                Ok(parsed) => {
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
                    }
                    let usage =
                        measure_transcript_context(Path::new(&conv_path), &harness, &eff_model);
                    if let Ok(mut guard) = state.lock()
                        && let Some(rec) = guard.sessions.get_mut(&id)
                    {
                        if usage.tokens > 0 {
                            rec.context_tokens = usage.tokens;
                        }
                        if usage.window > 0 {
                            rec.context_window = usage.window;
                        }
                        rec.queue_mode = eff_queue_mode.clone();
                    }
                    DaemonResponse::Transcript {
                        id,
                        model: eff_model,
                        effort: eff_effort,
                        items: parsed.items,
                        running_tasks: parsed.running_tasks,
                        terminal_error,
                        live_thought: parsed.live_thought,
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
                    && let Ok(parsed) =
                        parse_transcript_file(Path::new(&info.conversation_path), Some(&info.harness), 40)
                    && let Some(item) = parsed
                        .items
                        .iter()
                        .rev()
                        .find(|i| terms.iter().all(|t| i.text.to_ascii_lowercase().contains(t)))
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
        DaemonRequest::GetConfig => match state.lock() {
            Ok(guard) => DaemonResponse::Config {
                config: guard.config.clone(),
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::UpdateConfig { config: next_cfg } => match config::save_config(&next_cfg) {
            Ok(saved) => {
                if let Ok(mut guard) = state.lock() {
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
            Err(error) => DaemonResponse::Error { error },
        },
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
