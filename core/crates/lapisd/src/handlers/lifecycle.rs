use crate::context_meter::{measure_transcript_context, window_for_model};
use crate::launch::{build_harness_launch, build_remote_ssh_args};
use crate::mirror::{forward_mirrored_control, has_local_session_socket, terminate_session};
use crate::palette::category_color_for;
use crate::pty::PtySession;
use crate::session::{SavedSession, SessionRecord};
use crate::state::DaemonState;
use crate::transcript_locator;
use lapis_core::{DaemonRequest, DaemonResponse, normalize_model_display, parse_transcript_file};
use serde_json::{Value, json};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::{Component, Path, PathBuf};
use std::sync::{Arc, Mutex};
use uuid::Uuid;

fn looks_like_uuid(s: &str) -> bool {
    let b = s.as_bytes();
    if b.len() != 36 {
        return false;
    }
    for (i, ch) in b.iter().enumerate() {
        let is_dash = matches!(i, 8 | 13 | 18 | 23);
        if is_dash {
            if *ch != b'-' {
                return false;
            }
        } else if !ch.is_ascii_hexdigit() {
            return false;
        }
    }
    true
}

pub(crate) fn infer_resume_id(harness: &str, conversation_path: &str) -> Option<String> {
    let trimmed = conversation_path.trim();
    if trimmed.is_empty() {
        return None;
    }
    let path = Path::new(trimmed);
    match harness {
        "agy" => {
            let mut after_brain = false;
            for comp in path.components() {
                if let Component::Normal(os) = comp
                    && let Some(s) = os.to_str()
                {
                    if after_brain && !s.is_empty() {
                        return Some(s.to_string());
                    }
                    if s == "brain" {
                        after_brain = true;
                    }
                }
            }
            path.parent()
                .and_then(Path::parent)
                .and_then(Path::parent)
                .and_then(Path::file_name)
                .and_then(|n| n.to_str())
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        }
        "codex" => {
            if let Ok(file) = fs::File::open(path) {
                for line in BufReader::new(file).lines().take(8).flatten() {
                    let Ok(val) = serde_json::from_str::<Value>(&line) else {
                        continue;
                    };
                    if val.get("type").and_then(Value::as_str) == Some("session_meta") {
                        let payload = val.get("payload").unwrap_or(&val);
                        if let Some(sid) = payload
                            .get("id")
                            .or_else(|| payload.get("session_id"))
                            .and_then(Value::as_str)
                            .map(str::trim)
                            .filter(|s| !s.is_empty())
                        {
                            return Some(sid.to_string());
                        }
                    }
                }
            }
            let stem = path.file_stem().and_then(|s| s.to_str())?;
            if stem.len() >= 36 {
                let tail = &stem[stem.len() - 36..];
                if looks_like_uuid(tail) {
                    return Some(tail.to_string());
                }
            }
            None
        }
        "claude" => {
            if let Ok(file) = fs::File::open(path) {
                for line in BufReader::new(file).lines().take(8).flatten() {
                    let Ok(val) = serde_json::from_str::<Value>(&line) else {
                        continue;
                    };
                    if let Some(sid) = val
                        .get("sessionId")
                        .or_else(|| val.get("session_id"))
                        .and_then(Value::as_str)
                        .map(str::trim)
                        .filter(|s| !s.is_empty())
                    {
                        return Some(sid.to_string());
                    }
                }
            }
            path.file_stem()
                .and_then(|s| s.to_str())
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
        }
        "opencode" | "grok" | "kimi" | "omp" => path
            .file_stem()
            .and_then(|s| s.to_str())
            .filter(|s| !s.is_empty())
            .map(ToString::to_string),
        _ => None,
    }
}

pub(crate) fn restore_saved_sessions(
    state: &Arc<Mutex<DaemonState>>,
    saved: Vec<SavedSession>,
    saved_focused_id: Option<String>,
) {
    if saved.is_empty() && saved_focused_id.is_none() {
        return;
    }
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    for s in saved {
        let already_loaded = state
            .lock()
            .map(|g| g.sessions.contains_key(&s.id))
            .unwrap_or(false);
        if already_loaded {
            continue;
        }
        let resume_id = infer_resume_id(&s.harness, &s.conversation_path);
        let cwd = if s.remote_host.is_empty() && !Path::new(&s.cwd).is_dir() {
            home.clone()
        } else {
            s.cwd.clone()
        };
        let program = (s.harness == "shell" && !s.program.is_empty()).then_some(s.program.clone());
        let resp = spawn_native_session_inner(
            state,
            Some(s.id.clone()),
            Some(s.title.clone()),
            Some(s.category.clone()),
            Some(s.harness.clone()),
            program,
            None,
            Some(cwd),
            Some(s.cols.max(20)),
            Some(s.rows.max(8)),
            None,
            None,
            (!s.conversation_path.is_empty()).then_some(s.conversation_path.clone()),
            (!s.remote_host.is_empty()).then_some(s.remote_host.clone()),
            None,
            resume_id,
            (!s.view_mode.is_empty()).then_some(s.view_mode.clone()),
            (!s.model.is_empty()).then_some(s.model.clone()),
            (!s.effort.is_empty()).then_some(s.effort.clone()),
            false,
        );
        if let DaemonResponse::Error { error } = resp {
            eprintln!(
                "lapisd: failed to restore saved session {} ({}): {}",
                s.id, s.title, error
            );
        }
    }
    if let Ok(mut guard) = state.lock() {
        if let Some(fid) = saved_focused_id
            && guard.sessions.contains_key(&fid)
        {
            guard.acknowledge_session(&fid);
            guard.focused_id = Some(fid);
        }
        guard.persist();
    }
}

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
    spawn_native_session_inner(
        state,
        None,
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
        resume_id,
        None,
        None,
        None,
        true,
    )
}

#[allow(clippy::too_many_arguments)]
fn spawn_native_session_inner(
    state: &Arc<Mutex<DaemonState>>,
    explicit_id: Option<String>,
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
    explicit_view_mode: Option<String>,
    fallback_model: Option<String>,
    fallback_effort: Option<String>,
    persist: bool,
) -> DaemonResponse {
    let id = explicit_id
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| Uuid::new_v4().to_string());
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
    let view_mode = explicit_view_mode
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            if !conv_path.is_empty() || (visual_all && harness != "shell") {
                "thread".to_string()
            } else {
                "terminal".to_string()
            }
        });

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
                if record.model.is_empty()
                    && let Some(ref fm) = fallback_model
                {
                    record.model = fm.clone();
                }
                if record.effort.is_empty()
                    && let Some(ref fe) = fallback_effort
                {
                    record.effort = fe.clone();
                }
                let usage = measure_transcript_context(
                    Path::new(&record.conversation_path),
                    &record.harness,
                    &record.model,
                );
                record.context_tokens = usage.tokens;
                record.context_window = usage.window;
            } else {
                if record.model.is_empty()
                    && let Some(fm) = fallback_model
                {
                    record.context_window = window_for_model(&fm, &fm);
                    record.model = fm;
                }
                if record.effort.is_empty()
                    && let Some(fe) = fallback_effort
                {
                    record.effort = fe;
                }
            }
            let info = record.info();
            if let Ok(mut guard) = state.lock() {
                guard.order.push(id.clone());
                if guard.focused_id.is_none() {
                    guard.focused_id = Some(id.clone());
                }
                guard.sessions.insert(id, record);
                if persist {
                    guard.persist();
                }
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::PersistedState;
    use std::collections::{HashMap, HashSet};

    #[test]
    fn infer_resume_id_extracts_ids_across_harnesses() {
        assert_eq!(
            infer_resume_id(
                "agy",
                "/Users/test/.gemini/antigravity-cli/brain/6573ad6f-8ae7-400a-bfbb-9058777b2ff9/.system_generated/logs/transcript.jsonl"
            ),
            Some("6573ad6f-8ae7-400a-bfbb-9058777b2ff9".into())
        );
        assert_eq!(
            infer_resume_id(
                "codex",
                "/nonexistent/rollout-2026-12-14T13-43-11-01a27614-99c4-7d53-938a-07b478903bcc.jsonl"
            ),
            Some("01a27614-99c4-7d53-938a-07b478903bcc".into())
        );
        assert_eq!(
            infer_resume_id(
                "claude",
                "/nonexistent/projects/foo/12345678-1234-1234-1234-123456789abc.jsonl"
            ),
            Some("12345678-1234-1234-1234-123456789abc".into())
        );
        assert_eq!(infer_resume_id("codex", ""), None);
        assert_eq!(infer_resume_id("shell", "/tmp/foo.jsonl"), None);

        let dir = env::temp_dir().join(format!("lapisd-resume-id-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let codex_file = dir.join("rollout-custom.jsonl");
        fs::write(
            &codex_file,
            r#"{"type":"session_meta","payload":{"id":"meta-thread-42"}}"#,
        )
        .unwrap();
        assert_eq!(
            infer_resume_id("codex", codex_file.to_str().unwrap()),
            Some("meta-thread-42".into())
        );
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn restore_saved_sessions_preserves_ids_metadata_focus_and_persists_cleanly() {
        let dir = env::temp_dir().join(format!("lapisd-restore-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let state_path = dir.join("daemon.state.json");
        let saved = PersistedState {
            version: lapis_core::PROTOCOL_VERSION,
            sessions: vec![
                SavedSession {
                    id: "sess-alpha".into(),
                    title: "alpha".into(),
                    category: "quick Qs".into(),
                    harness: "shell".into(),
                    program: "/bin/sh".into(),
                    cwd: dir.to_string_lossy().into_owned(),
                    cols: 120,
                    rows: 40,
                    model: "GPT-6.3 Astra".into(),
                    effort: "high".into(),
                    view_mode: "terminal".into(),
                    conversation_path: String::new(),
                    remote_host: String::new(),
                },
                SavedSession {
                    id: "sess-beta".into(),
                    title: "beta".into(),
                    category: "minecraft".into(),
                    harness: "shell".into(),
                    program: "/bin/sh".into(),
                    cwd: "/nonexistent/deleted-worktree".into(),
                    cols: 100,
                    rows: 32,
                    model: String::new(),
                    effort: String::new(),
                    view_mode: "thread".into(),
                    conversation_path: String::new(),
                    remote_host: String::new(),
                },
            ],
            acknowledged_at_ms: HashMap::new(),
            dismissed_mirrors: HashSet::new(),
            focused_id: Some("sess-beta".into()),
        };
        fs::write(&state_path, serde_json::to_vec_pretty(&saved).unwrap()).unwrap();

        let (initial, sessions, focused) = DaemonState::load_for_daemon(Some(state_path.clone()));
        assert_eq!(sessions.len(), 2);
        assert_eq!(focused.as_deref(), Some("sess-beta"));
        let state = Arc::new(Mutex::new(initial));
        restore_saved_sessions(&state, sessions, focused);

        {
            let mut guard = state.lock().unwrap();
            assert_eq!(guard.sessions.len(), 2);
            assert_eq!(guard.focused_id.as_deref(), Some("sess-beta"));
            let alpha = guard.sessions.get("sess-alpha").expect("alpha restored");
            assert_eq!(alpha.title, "alpha");
            assert_eq!(alpha.category, "quick Qs");
            assert_eq!(alpha.view_mode, "terminal");
            assert_eq!(alpha.model, "GPT-6.3 Astra");
            assert_eq!(alpha.effort, "high");
            let beta = guard.sessions.get("sess-beta").expect("beta restored");
            assert_eq!(beta.title, "beta");
            assert_eq!(beta.category, "minecraft");
            assert_eq!(beta.view_mode, "thread");
            for (_, rec) in guard.sessions.drain() {
                if let Some(pty) = rec.pty {
                    pty.terminate();
                }
            }
        }

        let reloaded: PersistedState =
            serde_json::from_str(&fs::read_to_string(&state_path).unwrap()).unwrap();
        assert_eq!(reloaded.sessions.len(), 2);
        assert_eq!(reloaded.focused_id.as_deref(), Some("sess-beta"));
        let _ = fs::remove_dir_all(&dir);
    }
}
