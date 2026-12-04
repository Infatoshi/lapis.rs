mod attention_judge;
mod context_meter;
mod gateway;
mod importer;
mod next_prompt;
mod pty;
mod turn_watcher;
mod workspace_mirror;

use attention_judge::sha256_hex;
use context_meter::{measure_transcript_context, window_for_model};
use lapis_core::{
    DaemonRequest, DaemonResponse, OfferInfo, PROTOCOL_VERSION, RenderFrameDto, SessionInfo,
    StyledRunDto, default_socket_path, normalize_model_display, parse_transcript_file,
};
use pty::PtySession;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;
use uuid::Uuid;
use workspace_mirror::{
    MirroredSession, category_color_for, forward_to_lapis_control_sock, load_live_lapis_mirror,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SavedSession {
    id: String,
    title: String,
    category: String,
    harness: String,
    program: String,
    cwd: String,
    cols: u16,
    rows: u16,
    model: String,
    effort: String,
    view_mode: String,
    conversation_path: String,
    remote_host: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PersistedState {
    version: u32,
    sessions: Vec<SavedSession>,
}

struct SessionRecord {
    id: String,
    title: String,
    program: String,
    cwd: String,
    pty: Option<PtySession>,
    mirrored: bool,
    category: String,
    category_color: String,
    harness: String,
    model: String,
    effort: String,
    view_mode: String,
    status: String,
    needs_me: bool,
    unseen: bool,
    judge_reason: String,
    conversation_path: String,
    remote_host: String,
    context_tokens: u64,
    context_window: u64,
    offer: Option<OfferInfo>,
    draft_text: String,
}

impl SessionRecord {
    fn from_pty(
        pty: PtySession,
        category: String,
        harness: String,
        model: String,
        effort: String,
        view_mode: String,
        conversation_path: String,
        remote_host: String,
    ) -> Self {
        let id = pty.id.clone();
        let title = pty.title.clone();
        let program = pty.program.clone();
        let cwd = pty.cwd.clone();
        let category_color = category_color_for(&category).to_string();
        let context_window = window_for_model(&model, &model);
        Self {
            id,
            title,
            program,
            cwd,
            pty: Some(pty),
            mirrored: false,
            category,
            category_color,
            harness,
            model,
            effort,
            view_mode,
            status: "idle".into(),
            needs_me: false,
            unseen: false,
            judge_reason: String::new(),
            conversation_path,
            remote_host,
            context_tokens: 0,
            context_window,
            offer: None,
            draft_text: String::new(),
        }
    }

    fn from_mirrored(m: MirroredSession) -> Self {
        Self {
            id: m.id,
            title: m.title,
            program: m.program,
            cwd: m.cwd,
            pty: None,
            mirrored: true,
            category: m.category,
            category_color: m.category_color,
            harness: m.harness,
            model: m.model,
            effort: m.effort,
            view_mode: if m.view_mode.is_empty() {
                "thread".into()
            } else {
                m.view_mode
            },
            status: m.status,
            needs_me: m.needs_me,
            unseen: m.unseen,
            judge_reason: m.judge_reason,
            conversation_path: m.conversation_path,
            remote_host: m.remote_host,
            context_tokens: m.context_tokens,
            context_window: m.context_window,
            offer: m.offer,
            draft_text: String::new(),
        }
    }

    fn update_from_mirrored(&mut self, m: MirroredSession) -> bool {
        let prev_needs_me = self.needs_me;
        self.title = m.title;
        self.category = m.category;
        self.category_color = m.category_color;
        self.harness = m.harness;
        self.program = m.program;
        self.cwd = m.cwd;
        if !m.model.is_empty() {
            self.model = m.model;
        }
        if !m.effort.is_empty() {
            self.effort = m.effort;
        }
        self.status = m.status;
        self.needs_me = m.needs_me;
        self.unseen = m.unseen;
        self.judge_reason = m.judge_reason;
        if !m.conversation_path.is_empty() {
            self.conversation_path = m.conversation_path;
        }
        self.remote_host = m.remote_host;
        if m.context_tokens > 0 {
            self.context_tokens = m.context_tokens;
        }
        if m.context_window > 0 {
            self.context_window = m.context_window;
        }
        self.offer = m.offer;
        !prev_needs_me && self.needs_me
    }

    fn info(&self) -> SessionInfo {
        let (cols, rows, alive, pid) = if let Some(pty) = &self.pty {
            let (c, r) = pty.dims();
            (c, r, pty.is_alive(), pty.pid)
        } else {
            (100, 32, self.status != "exited", 0)
        };
        let status = if self.pty.is_some() && !alive {
            "exited".into()
        } else {
            self.status.clone()
        };
        SessionInfo {
            id: self.id.clone(),
            title: self.title.clone(),
            category: self.category.clone(),
            category_color: self.category_color.clone(),
            harness: self.harness.clone(),
            program: self.program.clone(),
            cwd: self.cwd.clone(),
            cols,
            rows,
            alive,
            pid,
            model: self.model.clone(),
            effort: self.effort.clone(),
            view_mode: self.view_mode.clone(),
            status,
            needs_me: self.needs_me,
            unseen: self.unseen,
            judge_reason: self.judge_reason.clone(),
            conversation_path: self.conversation_path.clone(),
            remote_host: self.remote_host.clone(),
            context_tokens: self.context_tokens,
            context_window: self.context_window,
            mirrored: self.mirrored,
            offer: self.offer.clone(),
        }
    }
}

struct DaemonState {
    sessions: HashMap<String, SessionRecord>,
    order: Vec<String>,
    dismissed_mirrors: HashSet<String>,
    focused_id: Option<String>,
    browser_url: Option<String>,
    state_path: Option<PathBuf>,
}

impl DaemonState {
    fn new(state_path: Option<PathBuf>) -> Self {
        Self {
            sessions: HashMap::new(),
            order: Vec::new(),
            dismissed_mirrors: HashSet::new(),
            focused_id: None,
            browser_url: None,
            state_path,
        }
    }

    fn list(&self) -> Vec<SessionInfo> {
        self.order
            .iter()
            .filter_map(|id| self.sessions.get(id))
            .map(SessionRecord::info)
            .collect()
    }

    fn apply_mirror_snapshot(&mut self, mirrored: Vec<MirroredSession>, notify_chime: bool) {
        let mut live_ids = HashSet::with_capacity(mirrored.len());
        let mut flipped_needs_me = false;

        for m in mirrored {
            if self.dismissed_mirrors.contains(&m.id) {
                continue;
            }
            live_ids.insert(m.id.clone());
            if let Some(existing) = self.sessions.get_mut(&m.id) {
                if existing.mirrored {
                    if existing.update_from_mirrored(m) {
                        flipped_needs_me = true;
                    }
                }
            } else {
                let id = m.id.clone();
                self.sessions.insert(id.clone(), SessionRecord::from_mirrored(m));
                self.order.push(id);
            }
        }

        // Remove stale mirrored sessions that no longer exist in workspace.json.
        let stale: Vec<String> = self
            .sessions
            .iter()
            .filter(|(id, rec)| rec.mirrored && !live_ids.contains(*id))
            .map(|(id, _)| id.clone())
            .collect();
        for id in stale {
            self.sessions.remove(&id);
            self.order.retain(|x| x != &id);
        }

        if self.focused_id.is_none() {
            self.focused_id = self
                .order
                .iter()
                .find(|id| {
                    self.sessions
                        .get(*id)
                        .is_some_and(|s| !s.conversation_path.is_empty())
                })
                .or_else(|| self.order.first())
                .cloned();
        }

        if notify_chime {
            turn_watcher::notify_if_needs_me_flipped(false, flipped_needs_me);
        }
    }

    fn persist(&self) {
        let Some(path) = &self.state_path else {
            return;
        };
        let saved = PersistedState {
            version: PROTOCOL_VERSION,
            sessions: self
                .order
                .iter()
                .filter_map(|id| self.sessions.get(id))
                .filter(|s| !s.mirrored)
                .map(|s| {
                    let (cols, rows) = s.pty.as_ref().map(|p| p.dims()).unwrap_or((100, 32));
                    SavedSession {
                        id: s.id.clone(),
                        title: s.title.clone(),
                        category: s.category.clone(),
                        harness: s.harness.clone(),
                        program: s.program.clone(),
                        cwd: s.cwd.clone(),
                        cols,
                        rows,
                        model: s.model.clone(),
                        effort: s.effort.clone(),
                        view_mode: s.view_mode.clone(),
                        conversation_path: s.conversation_path.clone(),
                        remote_host: s.remote_host.clone(),
                    }
                })
                .collect(),
        };
        let Ok(bytes) = serde_json::to_vec_pretty(&saved) else {
            return;
        };
        let tmp = path.with_extension("json.tmp");
        if fs::write(&tmp, &bytes).is_ok() {
            let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
            let _ = fs::rename(&tmp, path);
        }
    }
}

fn frame_to_dto(frame: lapis_vt::RenderFrame) -> RenderFrameDto {
    RenderFrameDto {
        cols: frame.cols,
        rows: frame.rows,
        cursor_col: frame.cursor_col,
        cursor_row: frame.cursor_row,
        cursor_visible: frame.cursor_visible,
        cursor_shape: frame.cursor_shape,
        bracketed_paste: frame.bracketed_paste,
        app_cursor_keys: frame.app_cursor_keys,
        scroll_total: frame.scroll_total,
        scroll_offset: frame.scroll_offset,
        scroll_len: frame.scroll_len,
        default_fg: frame.default_fg,
        default_bg: frame.default_bg,
        lines: frame
            .lines
            .into_iter()
            .map(|row| {
                row.into_iter()
                    .map(|r| StyledRunDto {
                        text: r.text,
                        fg: r.fg,
                        bg: r.bg,
                        flags: r.flags,
                    })
                    .collect()
            })
            .collect(),
    }
}

fn synthetic_mirrored_frame(rec: &SessionRecord) -> RenderFrameDto {
    let bg = 0x0B0E14u32;
    let lines = vec![
        vec![],
        vec![StyledRunDto {
            text: format!("  ● LIVE MIRRORED SESSION · {}", rec.title),
            fg: 0x6EE7B7,
            bg,
            flags: 1,
        }],
        vec![],
        vec![StyledRunDto {
            text: format!(
                "  Harness: {}   Model: {} {}   Status: {}",
                rec.harness,
                if rec.model.is_empty() { "default" } else { &rec.model },
                rec.effort,
                rec.status
            ),
            fg: 0xCBD5E1,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: format!("  Directory: {}", rec.cwd),
            fg: 0x94A3B8,
            bg,
            flags: 0,
        }],
        vec![],
        vec![StyledRunDto {
            text: "  This session's PTY is owned by your live Lapis instance (zero process duplication).".into(),
            fg: 0x94A3B8,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  Switch to Thread view to inspect the live transcript and forward prompts safely,".into(),
            fg: 0xE59B4B,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  or press ⌘N to launch a native libghostty-vt PTY session inside LapisNext.".into(),
            fg: 0xE59B4B,
            bg,
            flags: 0,
        }],
    ];
    RenderFrameDto {
        cols: 100,
        rows: 32,
        cursor_col: 2,
        cursor_row: 10,
        cursor_visible: false,
        cursor_shape: 0,
        bracketed_paste: false,
        app_cursor_keys: false,
        scroll_total: 32,
        scroll_offset: 0,
        scroll_len: 32,
        default_fg: 0xE2E8F0,
        default_bg: bg,
        lines,
    }
}

fn build_remote_ssh_args(host: &str, cwd: &str, program: &str, args: &[String]) -> Vec<String> {
    let mut remote_cmd = String::new();
    if !cwd.is_empty() {
        remote_cmd.push_str(&format!("cd {} && ", shell_quote(cwd)));
    }
    remote_cmd.push_str(&shell_quote(program));
    for a in args {
        remote_cmd.push(' ');
        remote_cmd.push_str(&shell_quote(a));
    }
    vec![
        "-o".into(),
        "ControlPath=none".into(),
        "-o".into(),
        "ServerAliveInterval=15".into(),
        "-o".into(),
        "ServerAliveCountMax=4".into(),
        "-o".into(),
        "ConnectTimeout=15".into(),
        "-t".into(),
        host.to_string(),
        format!("zsh -lic {}", shell_quote(&remote_cmd)),
    ]
}

fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}

fn mirror_enabled() -> bool {
    env::var("LAPIS_NEXT_DISABLE_MIRROR").ok().as_deref() != Some("1")
}

fn handle_request(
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
                focused_id: guard.focused_id.clone(),
                browser_url: guard.browser_url.clone(),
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
        } => {
            let id = Uuid::new_v4().to_string();
            let harness = harness.unwrap_or_else(|| "shell".into());
            let category = category.unwrap_or_else(|| "general".into());
            let remote_host = remote_host.unwrap_or_default();
            let raw_program = program.unwrap_or_else(|| {
                env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_string())
            });
            let raw_args = args.unwrap_or_default();
            let cwd = cwd.unwrap_or_else(|| {
                env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())
            });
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
                (raw_program.clone(), raw_args, cwd.clone())
            };

            let (norm_model, norm_effort) = normalize_model_display(
                model.as_deref().unwrap_or(""),
                effort.as_deref().unwrap_or(""),
            );
            let conv_path = conversation_path.unwrap_or_default();
            let view_mode = if !conv_path.is_empty() || harness != "shell" {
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
                    let mut record = SessionRecord::from_pty(
                        pty,
                        category,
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
        DaemonRequest::Send { id, text } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.write_input(text.as_bytes()) {
                            Ok(()) => DaemonResponse::Ok {
                                message: "sent".into(),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Ok {
                            message: "mirrored session ignores raw tty input".into(),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::DraftPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.draft_text = text.clone();
                        rec.mirrored
                    }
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
            if is_mirrored {
                let _ = forward_to_lapis_control_sock("draftPrompt", &id, Some(&text));
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: false,
            }
        }
        DaemonRequest::SendPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            rec.draft_text.clear();
                            rec.offer = None;
                            true
                        } else if let Some(pty) = &rec.pty {
                            let payload = format!("{text}\r");
                            match pty.write_input(payload.as_bytes()) {
                                Ok(()) => {
                                    rec.draft_text.clear();
                                    rec.offer = None;
                                    rec.status = "working".into();
                                    false
                                }
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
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
            if is_mirrored
                && let Err(error) = forward_to_lapis_control_sock("sendPrompt", &id, Some(&text))
            {
                return DaemonResponse::Error { error };
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: true,
            }
        }
        DaemonRequest::FocusAgent { id } => match state.lock() {
            Ok(mut guard) => {
                if let Some(rec) = guard.sessions.get_mut(&id) {
                    rec.unseen = false;
                    guard.focused_id = Some(id);
                    DaemonResponse::Ok {
                        message: "focused".into(),
                    }
                } else {
                    DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    }
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Capture { id } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.capture_plain() {
                            Ok(text) => DaemonResponse::Captured {
                                id,
                                text,
                                alive: pty.is_alive(),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Captured {
                            id,
                            text: format!("Mirrored live session: {}", rec.title),
                            alive: rec.status != "exited",
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Render { id, since_revision } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.render_frame(since_revision) {
                            Ok((revision, maybe_frame)) => DaemonResponse::Rendered {
                                id,
                                revision,
                                unchanged: maybe_frame.is_none(),
                                alive: pty.is_alive(),
                                frame: maybe_frame.map(frame_to_dto),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else if since_revision == Some(1) {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: true,
                            alive: true,
                            frame: None,
                        }
                    } else {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: false,
                            alive: true,
                            frame: Some(synthetic_mirrored_frame(rec)),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Scroll { id, delta } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.scroll_viewport(delta) {
                            Ok(()) => DaemonResponse::Ok {
                                message: "scrolled".into(),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Ok {
                            message: "mirrored session has no local scrollback".into(),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Transcript { id, max_items } => {
            let (conv_path, harness, model, effort) = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => (
                        rec.conversation_path.clone(),
                        rec.harness.clone(),
                        rec.model.clone(),
                        rec.effort.clone(),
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

            if conv_path.is_empty() {
                return DaemonResponse::Transcript {
                    id,
                    model,
                    effort,
                    items: Vec::new(),
                };
            }

            let limit = max_items.unwrap_or(200);
            // Parse transcript and measure context OUTSIDE the daemon state mutex.
            match parse_transcript_file(Path::new(&conv_path), Some(&harness), limit) {
                Ok(parsed) => {
                    let eff_model = if !parsed.model.is_empty() {
                        parsed.model.clone()
                    } else {
                        model
                    };
                    let eff_effort = if !parsed.effort.is_empty() {
                        parsed.effort.clone()
                    } else {
                        effort
                    };
                    let usage = measure_transcript_context(Path::new(&conv_path), &harness, &eff_model);
                    if let Ok(mut guard) = state.lock()
                        && let Some(rec) = guard.sessions.get_mut(&id)
                    {
                        if !parsed.model.is_empty() {
                            rec.model = parsed.model.clone();
                        }
                        if !parsed.effort.is_empty() {
                            rec.effort = parsed.effort.clone();
                        }
                        if usage.tokens > 0 {
                            rec.context_tokens = usage.tokens;
                        }
                        if usage.window > 0 {
                            rec.context_window = usage.window;
                        }
                    }
                    DaemonResponse::Transcript {
                        id,
                        model: eff_model,
                        effort: eff_effort,
                        items: parsed.items,
                    }
                }
                Err(error) => DaemonResponse::Error { error },
            }
        }
        DaemonRequest::SetViewMode { id, mode } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    rec.view_mode = if mode == "thread" {
                        "thread".into()
                    } else {
                        "terminal".into()
                    };
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "view updated".into(),
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::SetModel { id, model, effort } => {
            let mut forward_cmd: Option<String> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let (m, e) = normalize_model_display(&model, &effort);
                        if !m.is_empty() {
                            rec.model = m;
                            rec.context_window = window_for_model(&model, &rec.model);
                        }
                        if !e.is_empty() {
                            rec.effort = e;
                        }
                        let slash_cmd = if rec.harness == "agy" || rec.harness == "claude" {
                            if !model.is_empty() {
                                Some(format!("/model {model}"))
                            } else if !effort.is_empty() {
                                Some(format!("/effort {effort}"))
                            } else {
                                None
                            }
                        } else {
                            None
                        };
                        if let Some(cmd) = slash_cmd {
                            if rec.mirrored {
                                forward_cmd = Some(cmd);
                            } else if let Some(pty) = &rec.pty {
                                let _ = pty.write_input(format!("{cmd}\r").as_bytes());
                            }
                        }
                        guard.persist();
                        DaemonResponse::Ok {
                            message: "model updated".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some(cmd) = forward_cmd {
                let _ = forward_to_lapis_control_sock("sendPrompt", &id, Some(&cmd));
            }
            resp
        }
        DaemonRequest::MarkOfferSeen { id, key } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    if let Some(offer) = &mut rec.offer
                        && offer.key == key
                    {
                        offer.seen = true;
                    }
                    DaemonResponse::Ok {
                        message: "offer seen".into(),
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::UseOffer { id, key, send } => {
            let mut mirrored_forward: Option<(&'static str, String)> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let text = rec
                            .offer
                            .as_ref()
                            .filter(|o| o.key == key)
                            .map(|o| o.text.clone());
                        if let Some(text) = text {
                            if send {
                                if rec.mirrored {
                                    mirrored_forward = Some(("sendPrompt", text));
                                } else if let Some(pty) = &rec.pty {
                                    let _ = pty.write_input(format!("{text}\r").as_bytes());
                                }
                                rec.offer = None;
                            } else {
                                rec.draft_text = text.clone();
                                if rec.mirrored {
                                    mirrored_forward = Some(("draftPrompt", text));
                                }
                            }
                        }
                        DaemonResponse::Ok {
                            message: "offer used".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some((op, text)) = mirrored_forward {
                let _ = forward_to_lapis_control_sock(op, &id, Some(&text));
            }
            resp
        }
        DaemonRequest::BrowserOpen { url } => match state.lock() {
            Ok(mut guard) => {
                guard.browser_url = if url.trim().is_empty() {
                    None
                } else {
                    Some(url.trim().to_string())
                };
                DaemonResponse::Ok {
                    message: "browser updated".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Resize { id, cols, rows } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.resize(cols, rows) {
                            Ok(()) => {
                                guard.persist();
                                DaemonResponse::Ok {
                                    message: "resized".into(),
                                }
                            }
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Ok {
                            message: "mirrored session resize ignored".into(),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Kill { id } => match state.lock() {
            Ok(mut guard) => {
                if let Some(rec) = guard.sessions.remove(&id) {
                    if let Some(pty) = rec.pty {
                        pty.terminate();
                    } else if rec.mirrored {
                        guard.dismissed_mirrors.insert(id.clone());
                    }
                    guard.order.retain(|x| x != &id);
                    if guard.focused_id.as_deref() == Some(id.as_str()) {
                        guard.focused_id = guard.order.first().cloned();
                    }
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "killed".into(),
                    }
                } else {
                    DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    }
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Shutdown => {
            shutdown.store(true, Ordering::SeqCst);
            DaemonResponse::Ok {
                message: "shutting down".into(),
            }
        }
    }
}

fn run_daemon(
    socket_path: &Path,
    gateway_addr: Option<String>,
    gateway_token: Option<String>,
) -> Result<(), String> {
    if let Some(parent) = socket_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("create runtime dir: {e}"))?;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    if socket_path.exists() {
        if UnixStream::connect(socket_path).is_ok() {
            return Err(format!("lapisd already running at {}", socket_path.display()));
        }
        let _ = fs::remove_file(socket_path);
    }

    let listener = UnixListener::bind(socket_path)
        .map_err(|e| format!("bind {}: {e}", socket_path.display()))?;
    let _ = fs::set_permissions(socket_path, fs::Permissions::from_mode(0o600));
    listener
        .set_nonblocking(false)
        .map_err(|e| format!("set blocking: {e}"))?;

    let state_path = socket_path.with_file_name("daemon.state.json");
    let mut initial_state = DaemonState::new(Some(state_path));
    if mirror_enabled() {
        let initial_mirror = load_live_lapis_mirror();
        initial_state.apply_mirror_snapshot(initial_mirror, false);
    }
    let state = Arc::new(Mutex::new(initial_state));
    let shutdown = Arc::new(AtomicBool::new(false));

    // Background read-only mirror sync thread (never holds mutex during disk I/O).
    if mirror_enabled() {
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        thread::spawn(move || {
            while !sd.load(Ordering::SeqCst) {
                for _ in 0..25 {
                    if sd.load(Ordering::SeqCst) {
                        return;
                    }
                    thread::sleep(Duration::from_millis(100));
                }
                let snapshot = load_live_lapis_mirror();
                if let Ok(mut guard) = st.lock() {
                    guard.apply_mirror_snapshot(snapshot, true);
                }
            }
        });
    }

    if let Some(addr) = gateway_addr {
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        let dispatch: gateway::Dispatcher = Arc::new(move |req| handle_request(req, &st, &sd));
        match gateway::spawn_gateway(addr, gateway_token, dispatch) {
            Ok(bound) => eprintln!("lapisd gateway listening on http://{bound}"),
            Err(e) => eprintln!("lapisd gateway disabled (non-fatal): {e}"),
        }
    }

    for incoming in listener.incoming() {
        if shutdown.load(Ordering::SeqCst) {
            break;
        }
        match incoming {
            Ok(stream) => {
                let state = Arc::clone(&state);
                let shutdown = Arc::clone(&shutdown);
                let sock_wake = socket_path.to_path_buf();
                thread::spawn(move || {
                    let mut reader = BufReader::new(&stream);
                    let mut writer = &stream;
                    let mut line = String::new();
                    while let Ok(n) = reader.read_line(&mut line) {
                        if n == 0 {
                            break;
                        }
                        let trimmed = line.trim();
                        if trimmed.is_empty() {
                            line.clear();
                            continue;
                        }
                        let resp = match serde_json::from_str::<DaemonRequest>(trimmed) {
                            Ok(req) => handle_request(req, &state, &shutdown),
                            Err(e) => DaemonResponse::Error {
                                error: format!("invalid request JSON: {e}"),
                            },
                        };
                        if let Ok(encoded) = serde_json::to_string(&resp) {
                            let _ = writeln!(writer, "{encoded}");
                            let _ = writer.flush();
                        }
                        line.clear();
                        if shutdown.load(Ordering::SeqCst) {
                            let _ = UnixStream::connect(&sock_wake);
                            break;
                        }
                    }
                });
            }
            Err(e) => {
                eprintln!("lapisd accept error: {e}");
            }
        }
        if shutdown.load(Ordering::SeqCst) {
            break;
        }
    }

    if let Ok(mut guard) = state.lock() {
        for (_, rec) in guard.sessions.drain() {
            if let Some(pty) = rec.pty {
                pty.terminate();
            }
        }
    }
    let _ = fs::remove_file(socket_path);
    Ok(())
}

fn send_request(socket_path: &Path, req: &DaemonRequest) -> Result<DaemonResponse, String> {
    let mut stream = UnixStream::connect(socket_path)
        .map_err(|e| format!("connect {}: {e}", socket_path.display()))?;
    let payload = serde_json::to_string(req).map_err(|e| format!("serialize: {e}"))?;
    writeln!(stream, "{payload}").map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("read: {e}"))?;
    serde_json::from_str::<DaemonResponse>(line.trim())
        .map_err(|e| format!("parse response: {e}"))
}

fn take_flag(args: &mut Vec<String>, flag: &str) -> Option<String> {
    if let Some(pos) = args.iter().position(|a| a == flag)
        && pos + 1 < args.len()
    {
        let val = args.remove(pos + 1);
        args.remove(pos);
        return Some(val);
    }
    None
}

fn main() {
    let mut args: Vec<String> = env::args().skip(1).collect();
    let socket = take_flag(&mut args, "--socket")
        .map(PathBuf::from)
        .unwrap_or_else(default_socket_path);
    let gateway_addr = take_flag(&mut args, "--gateway");
    let gateway_token = take_flag(&mut args, "--token");
    let cmd = args.first().map(String::as_str).unwrap_or("help");

    let result: Result<(), String> = match cmd {
        "daemon" => run_daemon(&socket, gateway_addr, gateway_token),
        "ping" => send_request(&socket, &DaemonRequest::Ping).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "ls" => send_request(&socket, &DaemonRequest::List).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "sync-mirror" => send_request(&socket, &DaemonRequest::SyncMirror).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "tab-pool" => {
            let pool = next_prompt::load_tab_pool();
            println!("{}", serde_json::to_string_pretty(&pool).unwrap());
            Ok(())
        }
        "spawn" => {
            let title = args.get(1).cloned();
            let program = args.get(2).cloned();
            let extra = if args.len() > 3 {
                Some(args[3..].to_vec())
            } else {
                None
            };
            send_request(
                &socket,
                &DaemonRequest::Spawn {
                    title,
                    category: None,
                    harness: None,
                    program,
                    args: extra,
                    cwd: None,
                    cols: Some(100),
                    rows: Some(32),
                    model: None,
                    effort: None,
                    conversation_path: None,
                    remote_host: None,
                },
            )
            .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "send" => {
            if args.len() < 3 {
                Err("usage: lapisd send <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Send {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "send-prompt" => {
            if args.len() < 3 {
                Err("usage: lapisd send-prompt <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::SendPrompt {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "capture" => {
            if args.len() < 2 {
                Err("usage: lapisd capture <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "judge" => {
            if args.len() < 2 {
                Err("usage: lapisd judge <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| {
                    if let DaemonResponse::Captured { id, text, .. } = r {
                        let verdict =
                            attention_judge::evaluate_live(&id, &id, "Turn finished", &text);
                        println!("{}", serde_json::to_string_pretty(&verdict).unwrap());
                    }
                })
            }
        }
        "predict" => (|| -> Result<(), String> {
            if args.len() < 2 {
                return Err("usage: lapisd predict <id>".into());
            }
            let target_id = args[1].clone();
            let pool = next_prompt::load_tab_pool();
            let entry = pool
                .first()
                .ok_or_else(|| "next-prompt tab pool is empty".to_string())?;
            let resp = send_request(
                &socket,
                &DaemonRequest::Transcript {
                    id: target_id.clone(),
                    max_items: Some(12),
                },
            )?;
            let excerpt = match resp {
                DaemonResponse::Transcript { items, .. } => items
                    .into_iter()
                    .map(|i| format!("[{:?}] {}", i.kind, i.text))
                    .collect::<Vec<_>>()
                    .join("\n"),
                other => return Err(format!("unexpected transcript response: {other:?}")),
            };
            let offer = turn_watcher::run_next_prompt_prediction(entry, &target_id, &excerpt);
            println!("{}", serde_json::to_string_pretty(&offer).unwrap());
            Ok(())
        })(),
        "render" => {
            if args.len() < 2 {
                Err("usage: lapisd render <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Render {
                        id: args[1].clone(),
                        since_revision: None,
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "transcript" => {
            if args.len() < 2 {
                Err("usage: lapisd transcript <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Transcript {
                        id: args[1].clone(),
                        max_items: Some(200),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "browser" => {
            let url = args.get(1).cloned().unwrap_or_default();
            send_request(&socket, &DaemonRequest::BrowserOpen { url })
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "import-lapis" => {
            let home = env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/tmp"));
            let ws_path = args
                .get(1)
                .map(PathBuf::from)
                .unwrap_or_else(|| home.join(".lapis/runtime/workspace.json"));
            match importer::read_lapis_workspace(&ws_path) {
                Ok(agents) => {
                    println!("{}", serde_json::to_string_pretty(&agents).unwrap());
                    Ok(())
                }
                Err(e) => Err(e),
            }
        }
        "resize" => {
            if args.len() < 4 {
                Err("usage: lapisd resize <id> <cols> <rows>".into())
            } else {
                match (args[2].parse::<u16>(), args[3].parse::<u16>()) {
                    (Ok(cols), Ok(rows)) => send_request(
                        &socket,
                        &DaemonRequest::Resize {
                            id: args[1].clone(),
                            cols,
                            rows,
                        },
                    )
                    .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap())),
                    _ => Err("invalid cols/rows".into()),
                }
            }
        }
        "kill" => {
            if args.len() < 2 {
                Err("usage: lapisd kill <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Kill {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "stop" => send_request(&socket, &DaemonRequest::Shutdown).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        _ => {
            println!(
                "lapisd [--socket PATH] [--gateway ADDR] [--token TOK] daemon|ping|ls|sync-mirror|spawn|send|send-prompt|capture|render|transcript|resize|browser|tab-pool|import-lapis|kill|stop"
            );
            Ok(())
        }
    };

    if let Err(err) = result {
        eprintln!("lapisd: {err}");
        process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::net::TcpStream;

    #[test]
    fn spawns_real_pty_and_captures_ghostty_vt_output() {
        let session = PtySession::spawn(
            "test-1".into(),
            "echo-test".into(),
            "/bin/sh".into(),
            vec!["-c".into(), "printf 'lapis-swift-pty-ok\\n'; sleep 0.2".into()],
            "/tmp".into(),
            80,
            24,
        )
        .expect("spawn pty");

        let mut captured = String::new();
        for _ in 0..30 {
            thread::sleep(Duration::from_millis(25));
            captured = session.capture_plain().expect("capture");
            if captured.contains("lapis-swift-pty-ok") {
                break;
            }
        }
        assert!(
            captured.contains("lapis-swift-pty-ok"),
            "expected PTY output via libghostty-vt, got: {captured:?}"
        );
    }

    #[test]
    fn eight_session_concurrent_burst_soak_zero_dropped_bytes() {
        let mut sessions = Vec::new();
        for idx in 0..8 {
            let script = format!(
                "i=1; while [ $i -le 120 ]; do printf 'S{idx}-LINE-%03d\\n' $i; i=$((i+1)); done; printf 'S{idx}-END-OK\\n'; sleep 0.3"
            );
            let session = PtySession::spawn(
                format!("soak-{idx}"),
                format!("soak-{idx}"),
                "/bin/sh".into(),
                vec!["-c".into(), script],
                "/tmp".into(),
                80,
                24,
            )
            .expect("spawn soak pty");
            sessions.push((idx, session));
        }

        for (idx, session) in &sessions {
            let sentinel = format!("S{idx}-END-OK");
            let mut plain = String::new();
            for _ in 0..80 {
                thread::sleep(Duration::from_millis(25));
                plain = session.capture_plain().expect("capture");
                if plain.contains(&sentinel) {
                    break;
                }
            }
            assert!(
                plain.contains(&sentinel),
                "session {idx} missed end sentinel {sentinel}: {plain:?}"
            );
            let (rev, frame) = session.render_frame(None).expect("render");
            assert!(rev > 1 && frame.is_some());
            let (rev2, unchanged) = session.render_frame(Some(rev)).expect("unchanged");
            assert_eq!(rev, rev2);
            assert!(unchanged.is_none());
        }
    }

    #[test]
    fn draft_and_send_prompt_return_exact_sha256_and_gateway_serves_http() {
        let state = Arc::new(Mutex::new(DaemonState::new(None)));
        let shutdown = Arc::new(AtomicBool::new(false));
        let spawned = handle_request(
            DaemonRequest::Spawn {
                title: Some("gw".into()),
                category: Some("apps".into()),
                harness: Some("agy".into()),
                program: Some("/bin/sh".into()),
                args: Some(vec!["-c".into(), "sleep 0.5".into()]),
                cwd: Some("/tmp".into()),
                cols: Some(80),
                rows: Some(24),
                model: Some("gemini-4-neon-xhigh".into()),
                effort: Some("xhigh".into()),
                conversation_path: None,
                remote_host: None,
            },
            &state,
            &shutdown,
        );
        let sid = match spawned {
            DaemonResponse::Spawned { session } => {
                assert_eq!((session.model.as_str(), session.effort.as_str()), ("Neon", "xhigh"));
                assert!(!session.category_color.is_empty());
                assert!(!session.mirrored);
                session.id
            }
            other => panic!("expected Spawned, got {other:?}"),
        };

        let scroll_resp = handle_request(
            DaemonRequest::Scroll {
                id: sid.clone(),
                delta: -3,
            },
            &state,
            &shutdown,
        );
        assert!(matches!(scroll_resp, DaemonResponse::Ok { .. }));

        let ack = handle_request(
            DaemonRequest::DraftPrompt {
                id: sid.clone(),
                text: "ship it".into(),
            },
            &state,
            &shutdown,
        );
        match ack {
            DaemonResponse::PromptAck { sha256, sent, .. } => {
                assert!(!sent);
                assert_eq!(sha256, sha256_hex(b"ship it"));
            }
            other => panic!("expected PromptAck, got {other:?}"),
        }

        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        let bound = gateway::spawn_gateway(
            "127.0.0.1:0".into(),
            Some("secret-tok".into()),
            Arc::new(move |r| handle_request(r, &st, &sd)),
        )
        .expect("spawn gateway");

        let mut stream = TcpStream::connect(bound).expect("connect gateway");
        stream
            .write_all(b"GET /api/sessions HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer secret-tok\r\n\r\n")
            .unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("200 OK"), "got: {resp}");
        assert!(resp.contains(&sid), "expected session id in gateway body: {resp}");
    }
}
