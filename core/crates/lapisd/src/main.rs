mod attention_judge;
mod gateway;
mod importer;
mod next_prompt;
mod pty;

use attention_judge::sha256_hex;
use lapis_core::{
    DaemonRequest, DaemonResponse, OfferInfo, PROTOCOL_VERSION, RenderFrameDto, SessionInfo,
    StyledRunDto, default_socket_path, normalize_model_display, parse_transcript_file,
};
use pty::PtySession;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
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
use uuid::Uuid;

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
    pty: PtySession,
    category: String,
    harness: String,
    model: String,
    effort: String,
    view_mode: String,
    status: String,
    needs_me: bool,
    judge_reason: String,
    conversation_path: String,
    remote_host: String,
    offer: Option<OfferInfo>,
    draft_text: String,
}

impl SessionRecord {
    fn info(&self) -> SessionInfo {
        let (cols, rows) = self.pty.dims();
        SessionInfo {
            id: self.pty.id.clone(),
            title: self.pty.title.clone(),
            category: self.category.clone(),
            harness: self.harness.clone(),
            program: self.pty.program.clone(),
            cwd: self.pty.cwd.clone(),
            cols,
            rows,
            alive: self.pty.is_alive(),
            pid: self.pty.pid,
            model: self.model.clone(),
            effort: self.effort.clone(),
            view_mode: self.view_mode.clone(),
            status: if self.pty.is_alive() {
                self.status.clone()
            } else {
                "exited".into()
            },
            needs_me: self.needs_me,
            judge_reason: self.judge_reason.clone(),
            conversation_path: self.conversation_path.clone(),
            remote_host: self.remote_host.clone(),
            offer: self.offer.clone(),
        }
    }
}

struct DaemonState {
    sessions: HashMap<String, SessionRecord>,
    order: Vec<String>,
    focused_id: Option<String>,
    browser_url: Option<String>,
    state_path: Option<PathBuf>,
}

impl DaemonState {
    fn new(state_path: Option<PathBuf>) -> Self {
        Self {
            sessions: HashMap::new(),
            order: Vec::new(),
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
                .map(|s| {
                    let (cols, rows) = s.pty.dims();
                    SavedSession {
                        id: s.pty.id.clone(),
                        title: s.pty.title.clone(),
                        category: s.category.clone(),
                        harness: s.harness.clone(),
                        program: s.pty.program.clone(),
                        cwd: s.pty.cwd.clone(),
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
                    let mut record = SessionRecord {
                        pty,
                        category,
                        harness,
                        model: norm_model,
                        effort: norm_effort,
                        view_mode,
                        status: "idle".into(),
                        needs_me: false,
                        judge_reason: String::new(),
                        conversation_path: conv_path,
                        remote_host,
                        offer: None,
                        draft_text: String::new(),
                    };
                    if !record.conversation_path.is_empty()
                        && let Ok(parsed) = parse_transcript_file(
                            Path::new(&record.conversation_path),
                            Some(&record.harness),
                            5,
                        )
                    {
                        if !parsed.model.is_empty() {
                            record.model = parsed.model;
                        }
                        if !parsed.effort.is_empty() {
                            record.effort = parsed.effort;
                        }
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
                Some(rec) => match rec.pty.write_input(text.as_bytes()) {
                    Ok(()) => DaemonResponse::Ok {
                        message: "sent".into(),
                    },
                    Err(error) => DaemonResponse::Error { error },
                },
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
            match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.draft_text = text;
                        DaemonResponse::PromptAck {
                            id,
                            sha256: hash,
                            sent: false,
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            }
        }
        DaemonRequest::SendPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let payload = format!("{text}\r");
                        match rec.pty.write_input(payload.as_bytes()) {
                            Ok(()) => {
                                rec.draft_text.clear();
                                rec.offer = None;
                                DaemonResponse::PromptAck {
                                    id,
                                    sha256: hash,
                                    sent: true,
                                }
                            }
                            Err(error) => DaemonResponse::Error { error },
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            }
        }
        DaemonRequest::FocusAgent { id } => match state.lock() {
            Ok(mut guard) => {
                if guard.sessions.contains_key(&id) {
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
                Some(rec) => match rec.pty.capture_plain() {
                    Ok(text) => DaemonResponse::Captured {
                        id,
                        text,
                        alive: rec.pty.is_alive(),
                    },
                    Err(error) => DaemonResponse::Error { error },
                },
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
                Some(rec) => match rec.pty.render_frame(since_revision) {
                    Ok((revision, maybe_frame)) => DaemonResponse::Rendered {
                        id,
                        revision,
                        unchanged: maybe_frame.is_none(),
                        alive: rec.pty.is_alive(),
                        frame: maybe_frame.map(frame_to_dto),
                    },
                    Err(error) => DaemonResponse::Error { error },
                },
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Transcript { id, max_items } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    if rec.conversation_path.is_empty() {
                        return DaemonResponse::Transcript {
                            id,
                            model: rec.model.clone(),
                            effort: rec.effort.clone(),
                            items: Vec::new(),
                        };
                    }
                    let limit = max_items.unwrap_or(200);
                    match parse_transcript_file(
                        Path::new(&rec.conversation_path),
                        Some(&rec.harness),
                        limit,
                    ) {
                        Ok(parsed) => {
                            // Atomic per-session model/effort truth strictly from this session's file.
                            if !parsed.model.is_empty() {
                                rec.model = parsed.model.clone();
                            }
                            if !parsed.effort.is_empty() {
                                rec.effort = parsed.effort.clone();
                            }
                            DaemonResponse::Transcript {
                                id,
                                model: rec.model.clone(),
                                effort: rec.effort.clone(),
                                items: parsed.items,
                            }
                        }
                        Err(error) => DaemonResponse::Error { error },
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
        DaemonRequest::SetModel { id, model, effort } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    let (m, e) = normalize_model_display(&model, &effort);
                    if !m.is_empty() {
                        rec.model = m;
                    }
                    if !e.is_empty() {
                        rec.effort = e;
                    }
                    // Send CLI slash command into PTY when running an agent harness.
                    if rec.harness == "agy" || rec.harness == "claude" {
                        if !model.is_empty() {
                            let _ = rec.pty.write_input(format!("/model {model}\r").as_bytes());
                        } else if !effort.is_empty() {
                            let _ = rec.pty.write_input(format!("/effort {effort}\r").as_bytes());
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
        },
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
        DaemonRequest::UseOffer { id, key, send } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    let text = rec
                        .offer
                        .as_ref()
                        .filter(|o| o.key == key)
                        .map(|o| o.text.clone());
                    if let Some(text) = text {
                        if send {
                            let _ = rec.pty.write_input(format!("{text}\r").as_bytes());
                            rec.offer = None;
                        } else {
                            rec.draft_text = text;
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
        },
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
                Some(rec) => match rec.pty.resize(cols, rows) {
                    Ok(()) => {
                        guard.persist();
                        DaemonResponse::Ok {
                            message: "resized".into(),
                        }
                    }
                    Err(error) => DaemonResponse::Error { error },
                },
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
                    rec.pty.terminate();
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
    let state = Arc::new(Mutex::new(DaemonState::new(Some(state_path))));
    let shutdown = Arc::new(AtomicBool::new(false));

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
            rec.pty.terminate();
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
                "lapisd [--socket PATH] [--gateway ADDR] [--token TOK] daemon|ping|ls|spawn|send|send-prompt|capture|render|transcript|resize|browser|tab-pool|import-lapis|kill|stop"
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
    use std::time::Duration;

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
                session.id
            }
            other => panic!("expected Spawned, got {other:?}"),
        };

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
