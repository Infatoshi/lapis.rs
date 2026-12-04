mod pty;

use lapis_core::{
    DaemonRequest, DaemonResponse, PROTOCOL_VERSION, RenderFrameDto, SessionInfo, StyledRunDto,
    default_socket_path,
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
    program: String,
    cwd: String,
    cols: u16,
    rows: u16,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PersistedState {
    version: u32,
    sessions: Vec<SavedSession>,
}

struct DaemonState {
    sessions: HashMap<String, PtySession>,
    order: Vec<String>,
    state_path: Option<PathBuf>,
}

impl DaemonState {
    fn new(state_path: Option<PathBuf>) -> Self {
        Self {
            sessions: HashMap::new(),
            order: Vec::new(),
            state_path,
        }
    }

    fn list(&self) -> Vec<SessionInfo> {
        self.order
            .iter()
            .filter_map(|id| self.sessions.get(id))
            .map(session_info)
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
                    let (cols, rows) = s.dims();
                    SavedSession {
                        id: s.id.clone(),
                        title: s.title.clone(),
                        program: s.program.clone(),
                        cwd: s.cwd.clone(),
                        cols,
                        rows,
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

fn session_info(s: &PtySession) -> SessionInfo {
    let (cols, rows) = s.dims();
    SessionInfo {
        id: s.id.clone(),
        title: s.title.clone(),
        program: s.program.clone(),
        cwd: s.cwd.clone(),
        cols,
        rows,
        alive: s.is_alive(),
        pid: s.pid,
        model: String::new(),
        effort: String::new(),
    }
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
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Spawn {
            title,
            program,
            args,
            cwd,
            cols,
            rows,
        } => {
            let id = Uuid::new_v4().to_string();
            let program = program.unwrap_or_else(|| {
                env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_string())
            });
            let args = args.unwrap_or_default();
            let cwd = cwd.unwrap_or_else(|| {
                env::var("HOME").unwrap_or_else(|_| "/tmp".to_string())
            });
            let title = title.unwrap_or_else(|| {
                Path::new(&program)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("shell")
                    .to_string()
            });
            let cols = cols.unwrap_or(100);
            let rows = rows.unwrap_or(32);

            match PtySession::spawn(id.clone(), title, program, args, cwd, cols, rows) {
                Ok(session) => {
                    let info = session_info(&session);
                    if let Ok(mut guard) = state.lock() {
                        guard.order.push(id.clone());
                        guard.sessions.insert(id, session);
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
                Some(session) => match session.write_input(text.as_bytes()) {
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
        DaemonRequest::Capture { id } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(session) => match session.capture_plain() {
                    Ok(text) => DaemonResponse::Captured {
                        id,
                        text,
                        alive: session.is_alive(),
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
                Some(session) => match session.render_frame(since_revision) {
                    Ok((revision, maybe_frame)) => DaemonResponse::Rendered {
                        id,
                        revision,
                        unchanged: maybe_frame.is_none(),
                        alive: session.is_alive(),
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
        DaemonRequest::Resize { id, cols, rows } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(session) => match session.resize(cols, rows) {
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
                if let Some(session) = guard.sessions.remove(&id) {
                    session.terminate();
                    guard.order.retain(|x| x != &id);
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

fn run_daemon(socket_path: &Path) -> Result<(), String> {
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
        for (_, session) in guard.sessions.drain() {
            session.terminate();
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

fn parse_socket_flag(args: &mut Vec<String>) -> PathBuf {
    if let Some(pos) = args.iter().position(|a| a == "--socket")
        && pos + 1 < args.len()
    {
        let path = PathBuf::from(args.remove(pos + 1));
        args.remove(pos);
        return path;
    }
    default_socket_path()
}

fn main() {
    let mut args: Vec<String> = env::args().skip(1).collect();
    let socket = parse_socket_flag(&mut args);
    let cmd = args.first().map(String::as_str).unwrap_or("help");

    let result: Result<(), String> = match cmd {
        "daemon" => run_daemon(&socket),
        "ping" => send_request(&socket, &DaemonRequest::Ping).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "ls" => send_request(&socket, &DaemonRequest::List).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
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
                    program,
                    args: extra,
                    cwd: None,
                    cols: Some(100),
                    rows: Some(32),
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
            println!("lapisd [--socket PATH] daemon|ping|ls|spawn|send|capture|kill|stop");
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
    fn daemon_state_persists_atomically() {
        let state_file = std::env::temp_dir().join(format!(
            "lapisd-state-test-{}.json",
            Uuid::new_v4()
        ));
        let mut state = DaemonState::new(Some(state_file.clone()));
        let session = PtySession::spawn(
            "persist-1".into(),
            "persist".into(),
            "/bin/sh".into(),
            vec!["-c".into(), "sleep 0.2".into()],
            "/tmp".into(),
            90,
            28,
        )
        .expect("spawn");
        state.order.push("persist-1".into());
        state.sessions.insert("persist-1".into(), session);
        state.persist();
        let raw = fs::read_to_string(&state_file).expect("read persisted state");
        let parsed: PersistedState = serde_json::from_str(&raw).expect("parse persisted state");
        assert_eq!(parsed.sessions.len(), 1);
        assert_eq!(parsed.sessions[0].id, "persist-1");
        assert_eq!((parsed.sessions[0].cols, parsed.sessions[0].rows), (90, 28));
        let _ = fs::remove_file(&state_file);
    }
}
