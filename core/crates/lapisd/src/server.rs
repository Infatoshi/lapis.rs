use crate::chime;
use crate::gateway;
use crate::handlers::handle_request;
use crate::mirror::load_live_lapis_mirror;
use crate::session::now_ms;
use crate::state::{DaemonState, mirror_enabled};
use lapis_core::{DaemonRequest, DaemonResponse};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

pub(crate) fn run_daemon(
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
            return Err(format!(
                "lapisd already running at {}",
                socket_path.display()
            ));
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
    let (mut initial_state, saved_sessions, saved_focused_id) =
        DaemonState::load_for_daemon(Some(state_path));
    if mirror_enabled() {
        let initial_mirror = load_live_lapis_mirror();
        initial_state.apply_mirror_snapshot(initial_mirror, false);
    }
    let state = Arc::new(Mutex::new(initial_state));
    crate::handlers::restore_saved_sessions(&state, saved_sessions, saved_focused_id);
    let shutdown = Arc::new(AtomicBool::new(false));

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

    {
        // Working/idle for locally launched sessions, from PTY output.
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        thread::spawn(move || {
            while !sd.load(Ordering::SeqCst) {
                thread::sleep(Duration::from_millis(500));
                if let Ok(mut guard) = st.lock()
                    && guard.refresh_local_status(now_ms())
                    && guard.config.finish_sound
                {
                    chime::play_chime_kind("finished");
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
