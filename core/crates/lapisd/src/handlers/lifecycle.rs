use crate::context_meter::measure_transcript_context;
use crate::launch::{build_harness_launch, build_remote_ssh_args};
use crate::mirror::{forward_mirrored_control, has_local_session_socket, terminate_session};
use crate::palette::category_color_for;
use crate::pty::PtySession;
use crate::session::SessionRecord;
use crate::state::DaemonState;
use crate::transcript_locator;
use lapis_core::{DaemonRequest, DaemonResponse, normalize_model_display, parse_transcript_file};
use serde_json::json;
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use uuid::Uuid;

#[allow(clippy::too_many_arguments)]
pub(crate) fn spawn_native_session(
    state: &Arc<Mutex<DaemonState>>,
    title: Option<String>,
    category: Option<String>,
    harness: Option<String>,
    program: Option<String>,
    args: Option<Vec<String>>,
    cwd: Option<String>,
    cols: Option<u16>,
    rows: Option<u16>,
    model: Option<String>,
    effort: Option<String>,
    conversation_path: Option<String>,
    remote_host: Option<String>,
    mode: Option<String>,
    resume_id: Option<String>,
) -> DaemonResponse {
    let id = Uuid::new_v4().to_string();
    let harness = harness.unwrap_or_else(|| "shell".into());
    let category = category.unwrap_or_else(|| "general".into());
    let remote_host = remote_host.unwrap_or_default();
    let cwd = cwd.unwrap_or_else(|| env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()));
    // No explicit mode: use the configured default approval mode.
    let mode = mode.filter(|m| !m.is_empty()).or_else(|| {
        state
            .lock()
            .ok()
            .map(|g| g.config.default_mode.clone())
            .filter(|m| !m.is_empty())
    });
    let fresh_claude_session_id = if harness == "claude"
        && resume_id.as_deref().unwrap_or("").is_empty()
        && conversation_path.as_deref().unwrap_or("").is_empty()
        && remote_host.is_empty()
    {
        Some(Uuid::new_v4().to_string())
    } else {
        None
    };
    let (raw_program, raw_args) = build_harness_launch(
        &harness,
        program,
        args,
        model.as_deref(),
        effort.as_deref(),
        mode.as_deref(),
        resume_id.as_deref(),
        fresh_claude_session_id.as_deref(),
    );
    let title = title.unwrap_or_else(|| {
        Path::new(&raw_program)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("shell")
            .to_string()
    });
    let cols = cols.unwrap_or(100);
    let rows = rows.unwrap_or(32);

    let (spawn_prog, spawn_args, spawn_cwd) = if !remote_host.is_empty() {
        (
            "/usr/bin/ssh".to_string(),
            build_remote_ssh_args(&remote_host, &cwd, &raw_program, &raw_args),
            env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()),
        )
    } else {
        (raw_program.clone(), raw_args.clone(), cwd.clone())
    };

    let (norm_model, norm_effort) = normalize_model_display(
        model.as_deref().unwrap_or(""),
        effort.as_deref().unwrap_or(""),
    );
    let conv_path = if let Some(explicit) = conversation_path.filter(|s| !s.is_empty()) {
        explicit
    } else if let Some(ref sid) = fresh_claude_session_id {
        let home_dir = env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/tmp"));
        transcript_locator::expected_claude_transcript_path(&home_dir, &cwd, sid)
            .to_string_lossy()
            .into_owned()
    } else {
        String::new()
    };
    let visual_all = state.lock().map(|g| g.config.visual_all).unwrap_or(true);
    let view_mode = if !conv_path.is_empty() || (visual_all && harness != "shell") {
        "thread".to_string()
    } else {
        "terminal".to_string()
    };

    match PtySession::spawn(
        id.clone(),
        title,
        spawn_prog,
        spawn_args,
        spawn_cwd,
        cols,
        rows,
    ) {
        Ok(pty) => {
            let cat_color = state
                .lock()
                .map(|mut g| g.ensure_category(&category, None))
                .unwrap_or_else(|_| category_color_for(&category).to_string());
            let mut record = SessionRecord::from_pty(
                pty,
                raw_args,
                category,
                cat_color,
                harness,
                norm_model,
                norm_effort,
                view_mode,
                conv_path,
                remote_host,
            );
            if !record.conversation_path.is_empty() {
                if let Ok(parsed) = parse_transcript_file(
                    Path::new(&record.conversation_path),
                    Some(&record.harness),
                    5,
                ) {
                    if !parsed.model.is_empty() {
                        record.model = parsed.model;
                    }
                    if !parsed.effort.is_empty() {
                        record.effort = parsed.effort;
                    }
                }
                let usage = measure_transcript_context(
                    Path::new(&record.conversation_path),
                    &record.harness,
                    &record.model,
                );
                record.context_tokens = usage.tokens;
                record.context_window = usage.window;
            }
            let info = record.info();
            if let Ok(mut guard) = state.lock() {
                guard.order.push(id.clone());
                if guard.focused_id.is_none() {
                    guard.focused_id = Some(id.clone());
                }
                guard.sessions.insert(id, record);
                guard.persist();
                DaemonResponse::Spawned { session: info }
            } else {
                DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                }
            }
        }
        Err(error) => DaemonResponse::Error { error },
    }
}

pub(super) fn handle(req: DaemonRequest, state: &Arc<Mutex<DaemonState>>) -> DaemonResponse {
    match req {
        DaemonRequest::Spawn {
            title,
            category,
            harness,
            program,
            args,
            cwd,
            cols,
            rows,
            model,
            effort,
            conversation_path,
            remote_host,
            mode,
        } => spawn_native_session(
            state,
            title,
            category,
            harness,
            program,
            args,
            cwd,
            cols,
            rows,
            model,
            effort,
            conversation_path,
            remote_host,
            mode,
            None,
        ),
        DaemonRequest::RestartSession { id } => {
            let (is_mirrored, spec) = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => (rec.mirrored, Some(rec.to_closed_spec())),
                    None => (false, None),
                },
                Err(_) => (false, None),
            };
            if is_mirrored {
                match forward_mirrored_control(json!({
                    "request": "restartAgent",
                    "id": id,
                })) {
                    Ok(_) => {
                        return DaemonResponse::Ok {
                            message: "restarted mirrored session".into(),
                        };
                    }
                    Err(error) => return DaemonResponse::Error { error },
                }
            }
            let Some(spec) = spec else {
                return DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                };
            };
            spawn_native_session(
                state,
                Some(spec.title),
                Some(spec.category),
                Some(spec.harness),
                Some(spec.program),
                Some(spec.args),
                Some(spec.cwd),
                Some(100),
                Some(32),
                if spec.model.is_empty() {
                    None
                } else {
                    Some(spec.model)
                },
                if spec.effort.is_empty() {
                    None
                } else {
                    Some(spec.effort)
                },
                if spec.conversation_path.is_empty() {
                    None
                } else {
                    Some(spec.conversation_path)
                },
                if spec.remote_host.is_empty() {
                    None
                } else {
                    Some(spec.remote_host)
                },
                None,
                None,
            )
        }
        DaemonRequest::ReopenClosed => {
            let spec = state.lock().ok().and_then(|mut g| g.closed_stack.pop());
            let Some(spec) = spec else {
                return DaemonResponse::Error {
                    error: "no recently closed agent to reopen".into(),
                };
            };
            spawn_native_session(
                state,
                Some(spec.title),
                Some(spec.category),
                Some(spec.harness),
                Some(spec.program),
                Some(spec.args),
                Some(spec.cwd),
                Some(100),
                Some(32),
                if spec.model.is_empty() {
                    None
                } else {
                    Some(spec.model)
                },
                if spec.effort.is_empty() {
                    None
                } else {
                    Some(spec.effort)
                },
                if spec.conversation_path.is_empty() {
                    None
                } else {
                    Some(spec.conversation_path)
                },
                if spec.remote_host.is_empty() {
                    None
                } else {
                    Some(spec.remote_host)
                },
                None,
                None,
            )
        }
        DaemonRequest::SwitchHarness {
            id,
            harness,
            model,
            effort,
            carry_context,
        } => {
            let meta = match state.lock() {
                Ok(guard) => guard.sessions.get(&id).map(|r| {
                    (
                        r.title.clone(),
                        r.category.clone(),
                        r.cwd.clone(),
                        r.remote_host.clone(),
                        r.conversation_path.clone(),
                        r.harness.clone(),
                    )
                }),
                Err(_) => None,
            };
            let Some((title, category, cwd, remote_host, conv_path, old_harness)) = meta else {
                return DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                };
            };
            // Optionally write a compact handoff summary file under ~/.lapis-next/runtime/handoffs/
            let mut handoff_note: Option<PathBuf> = None;
            if carry_context
                && !conv_path.is_empty()
                && let Ok(parsed) =
                    parse_transcript_file(Path::new(&conv_path), Some(&old_harness), 16)
            {
                let handoff_dir = lapis_core::runtime_dir().join("handoffs");
                let _ = fs::create_dir_all(&handoff_dir);
                let out_path = handoff_dir.join(format!("handoff-{}.md", Uuid::new_v4()));
                let summary: String = parsed
                    .items
                    .iter()
                    .map(|i| format!("### {:?}: {}\n{}\n", i.kind, i.title, i.text))
                    .collect::<Vec<_>>()
                    .join("\n");
                if fs::write(&out_path, summary).is_ok() {
                    handoff_note = Some(out_path);
                }
            }
            let spawned = spawn_native_session(
                state,
                Some(title),
                Some(category),
                Some(harness),
                None,
                None,
                Some(cwd),
                Some(100),
                Some(32),
                model,
                effort,
                None,
                if remote_host.is_empty() {
                    None
                } else {
                    Some(remote_host)
                },
                None,
                None,
            );
            if let (DaemonResponse::Spawned { session }, Some(note)) = (&spawned, handoff_note) {
                let target = state.lock().ok().and_then(|guard| {
                    guard.sessions.get(&session.id).and_then(|rec| {
                        rec.pty
                            .as_ref()
                            .map(|p| (p.writer_handle(), rec.harness.clone()))
                    })
                });
                if let Some((writer, target_harness)) = target {
                    let _ = writer.submit_prompt(
                        &format!("Continue from handoff context in @{}", note.display()),
                        &target_harness,
                        b"\r",
                    );
                }
            }
            spawned
        }
        DaemonRequest::ResumeConversation {
            harness,
            conversation_id,
            conversation_path,
            cwd,
            title,
            category,
        } => spawn_native_session(
            state,
            Some(title),
            category.or_else(|| Some("general".into())),
            Some(harness),
            None,
            None,
            Some(cwd),
            Some(100),
            Some(32),
            None,
            None,
            Some(conversation_path),
            None,
            None,
            Some(conversation_id),
        ),
        DaemonRequest::Kill { id } => {
            let was_mirrored = match state.lock() {
                Ok(mut guard) => {
                    if let Some(rec) = guard.sessions.remove(&id) {
                        let mirrored = rec.mirrored;
                        let closed_spec = rec.to_closed_spec();
                        if let Some(pty) = rec.pty {
                            pty.terminate();
                        } else if mirrored {
                            guard.dismissed_mirrors.insert(id.clone());
                        }
                        guard.closed_stack.push(closed_spec);
                        if guard.closed_stack.len() > 10 {
                            guard.closed_stack.remove(0);
                        }
                        guard.order.retain(|x| x != &id);
                        if guard.focused_id.as_deref() == Some(id.as_str()) {
                            guard.focused_id = guard.order.first().cloned();
                        }
                        guard.persist();
                        mirrored
                    } else {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if was_mirrored {
                let req_kind = if id.starts_with("terminal-") {
                    "closeTerminal"
                } else {
                    "closeAgent"
                };
                if forward_mirrored_control(json!({
                    "request": req_kind,
                    "id": id,
                }))
                .is_err()
                    && has_local_session_socket(&id)
                {
                    let _ = terminate_session(&id);
                }
            }
            DaemonResponse::Ok {
                message: "killed".into(),
            }
        }
        _ => unreachable!(),
    }
}
