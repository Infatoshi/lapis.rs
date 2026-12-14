use crate::handlers::lifecycle::spawn_native_session;
use crate::mirror::{
    fetch_mirrored_render_frame, fetch_wire_render_frame, forward_mirrored_stop,
    forward_mirrored_submit, has_local_session_socket, resize_session, send_raw_session_input,
    wheel_session,
};
use crate::session::SessionRecord;
use crate::state::DaemonState;
use lapis_core::{DaemonRequest, DaemonResponse, RenderFrameDto, StyledRunDto};
use std::sync::{Arc, Mutex};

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
    let bg = 0x262624u32;
    let lines = vec![
        vec![],
        vec![StyledRunDto {
            text: format!("  ● LIVE MIRRORED SESSION · {}", rec.title),
            fg: 0x7FA86A,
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
            fg: 0xE8E6DC,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: format!("  Directory: {}", rec.cwd),
            fg: 0xA6A39A,
            bg,
            flags: 0,
        }],
        vec![],
        vec![StyledRunDto {
            text: "  This session's PTY is owned by your live Lapis instance (zero process duplication).".into(),
            fg: 0xA6A39A,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  Click Thread (bottom-right) to inspect the live transcript and forward prompts safely,".into(),
            fg: 0xD97757,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  or press ⌘T / ⌘⇧N to launch a native Alacritty PTY session inside lapis.".into(),
            fg: 0xD97757,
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
        default_fg: 0xE8E6DC,
        default_bg: bg,
        lines,
    }
}

pub(super) fn handle(req: DaemonRequest, state: &Arc<Mutex<DaemonState>>) -> DaemonResponse {
    match req {
        DaemonRequest::Send { id, text } => {
            enum MirrorSendAction {
                RawDirect(String),
                Stop { ctrl_c: bool },
                Submit(String),
                Buffered,
            }
            let action = match state.lock() {
                Ok(mut guard) => {
                    let scroll = guard.config.scroll_to_bottom_on_typing;
                    match guard.sessions.get_mut(&id) {
                        Some(rec) => {
                            if let Some(pty) = &rec.pty {
                                return match pty.write_input_with_scroll(text.as_bytes(), scroll) {
                                    Ok(()) => DaemonResponse::Ok {
                                        message: "sent".into(),
                                    },
                                    Err(error) => DaemonResponse::Error { error },
                                };
                            }
                            if !rec.mirrored {
                                return DaemonResponse::Error {
                                    error: "session has no PTY".into(),
                                };
                            }
                            if has_local_session_socket(&id) {
                                rec.mirror_tty_buf.clear();
                                if scroll {
                                    rec.mirror_scroll_offset = 0;
                                }
                                MirrorSendAction::RawDirect(text)
                            } else if text == "\x03" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Stop { ctrl_c: true }
                            } else if text == "\x1b" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Stop { ctrl_c: false }
                            } else if text == "\x7f" || text == "\x08" {
                                rec.mirror_tty_buf.pop();
                                MirrorSendAction::Buffered
                            } else if text == "\x15" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Buffered
                            } else if text.ends_with('\r') || text.ends_with('\n') {
                                let prefix = std::mem::take(&mut rec.mirror_tty_buf);
                                let full =
                                    format!("{prefix}{}", text.trim_end_matches(['\r', '\n']));
                                MirrorSendAction::Submit(full)
                            } else {
                                if !text.starts_with('\x1b') {
                                    rec.mirror_tty_buf.push_str(&text);
                                }
                                MirrorSendAction::Buffered
                            }
                        }
                        None => {
                            return DaemonResponse::Error {
                                error: format!("unknown session {id}"),
                            };
                        }
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            match action {
                MirrorSendAction::RawDirect(raw) => {
                    match send_raw_session_input(&id, raw.as_bytes()) {
                        Ok(()) => {
                            if (raw.contains('\r') || raw.contains('\n'))
                                && let Ok(mut guard) = state.lock()
                            {
                                guard.acknowledge_session(&id);
                                guard.persist();
                            }
                            DaemonResponse::Ok {
                                message: "sent to mirrored session".into(),
                            }
                        }
                        Err(error) => DaemonResponse::Error { error },
                    }
                }
                MirrorSendAction::Stop { ctrl_c } => match forward_mirrored_stop(&id, ctrl_c) {
                    Ok(()) => DaemonResponse::Ok {
                        message: "stopped mirrored session".into(),
                    },
                    Err(error) => DaemonResponse::Error { error },
                },
                MirrorSendAction::Submit(line) => {
                    if line.is_empty() {
                        return DaemonResponse::Ok {
                            message: "empty line ignored".into(),
                        };
                    }
                    match forward_mirrored_submit(&id, &line) {
                        Ok(()) => {
                            if let Ok(mut guard) = state.lock() {
                                guard.acknowledge_session(&id);
                                guard.persist();
                            }
                            DaemonResponse::Ok {
                                message: "submitted to mirrored session".into(),
                            }
                        }
                        Err(error) => DaemonResponse::Error { error },
                    }
                }
                MirrorSendAction::Buffered => DaemonResponse::Ok {
                    message: "buffered terminal input".into(),
                },
            }
        }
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
        DaemonRequest::Render { id, since_revision } => {
            enum RenderTarget {
                Native {
                    revision: u64,
                    frame: Option<RenderFrameDto>,
                    alive: bool,
                },
                Mirrored {
                    alive: bool,
                    scroll_up_lines: u64,
                    fallback: RenderFrameDto,
                },
            }
            let target = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => {
                        if let Some(pty) = &rec.pty {
                            match pty.render_frame(since_revision) {
                                Ok((revision, maybe_frame)) => RenderTarget::Native {
                                    revision,
                                    frame: maybe_frame.map(frame_to_dto),
                                    alive: pty.is_alive(),
                                },
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            RenderTarget::Mirrored {
                                alive: rec.status != "exited",
                                scroll_up_lines: rec.mirror_scroll_offset,
                                fallback: synthetic_mirrored_frame(rec),
                            }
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
            match target {
                RenderTarget::Native {
                    revision,
                    frame,
                    alive,
                } => DaemonResponse::Rendered {
                    id,
                    revision,
                    unchanged: frame.is_none(),
                    alive,
                    frame,
                },
                RenderTarget::Mirrored {
                    alive,
                    scroll_up_lines,
                    fallback,
                } => {
                    if has_local_session_socket(&id)
                        && let Ok(meta) = fetch_wire_render_frame(&id, scroll_up_lines)
                    {
                        if let Ok(mut guard) = state.lock()
                            && let Some(rec) = guard.sessions.get_mut(&id)
                        {
                            rec.mirror_accepts_wheel = meta.accepts_wheel;
                            if meta.archived_total > 0 {
                                rec.mirror_max_scroll = meta.archived_total;
                            }
                            if rec.mirror_scroll_offset == scroll_up_lines {
                                rec.mirror_scroll_offset = meta.clamped_scroll_up;
                            }
                        }
                        let unchanged = since_revision == Some(meta.revision);
                        DaemonResponse::Rendered {
                            id,
                            revision: meta.revision,
                            unchanged,
                            alive,
                            frame: if unchanged { None } else { Some(meta.frame) },
                        }
                    } else if let Some((revision, frame)) = fetch_mirrored_render_frame(&id) {
                        let unchanged = since_revision == Some(revision);
                        DaemonResponse::Rendered {
                            id,
                            revision,
                            unchanged,
                            alive,
                            frame: if unchanged { None } else { Some(frame) },
                        }
                    } else if since_revision == Some(1) {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: true,
                            alive,
                            frame: None,
                        }
                    } else {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: false,
                            alive,
                            frame: Some(fallback),
                        }
                    }
                }
            }
        }
        DaemonRequest::Scroll { id, delta } => {
            let wheel_steps = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if let Some(pty) = &rec.pty {
                            return match pty.scroll_viewport(delta) {
                                Ok(()) => DaemonResponse::Ok {
                                    message: "scrolled".into(),
                                },
                                Err(error) => DaemonResponse::Error { error },
                            };
                        }
                        if rec.mirrored && has_local_session_socket(&id) {
                            if rec.mirror_accepts_wheel {
                                (-delta).clamp(-64, 64) as i16
                            } else {
                                if delta < 0 {
                                    let max = if rec.mirror_max_scroll > 0 {
                                        rec.mirror_max_scroll
                                    } else {
                                        100_000
                                    };
                                    rec.mirror_scroll_offset = rec
                                        .mirror_scroll_offset
                                        .saturating_add(delta.unsigned_abs() as u64)
                                        .min(max);
                                } else if delta > 0 {
                                    rec.mirror_scroll_offset =
                                        rec.mirror_scroll_offset.saturating_sub(delta as u64);
                                }
                                return DaemonResponse::Ok {
                                    message: "scrolled mirrored session".into(),
                                };
                            }
                        } else {
                            return DaemonResponse::Ok {
                                message: "mirrored session has no local scrollback".into(),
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
            match wheel_session(&id, wheel_steps, 0, 0) {
                Ok(_) => DaemonResponse::Ok {
                    message: "scrolled mirrored wheel".into(),
                },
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
        DaemonRequest::Resize { id, cols, rows } => {
            match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => {
                        if let Some(pty) = &rec.pty {
                            return match pty.resize(cols, rows) {
                                Ok(()) => {
                                    guard.persist();
                                    DaemonResponse::Ok {
                                        message: "resized".into(),
                                    }
                                }
                                Err(error) => DaemonResponse::Error { error },
                            };
                        }
                        if !(rec.mirrored && has_local_session_socket(&id)) {
                            return DaemonResponse::Ok {
                                message: "mirrored session resize ignored".into(),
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
            }
            match resize_session(&id, cols, rows) {
                Ok(()) => DaemonResponse::Ok {
                    message: "resized mirrored session".into(),
                },
                Err(error) => DaemonResponse::Error { error },
            }
        }
        DaemonRequest::OpenSideTerminal { remote_host, cwd } => spawn_native_session(
            state,
            Some(
                remote_host
                    .as_deref()
                    .filter(|h| !h.is_empty())
                    .map(|h| format!("ssh:{h}"))
                    .unwrap_or_else(|| "side-shell".into()),
            ),
            Some("side-terminal".into()),
            Some("shell".into()),
            None,
            None,
            cwd,
            Some(90),
            Some(36),
            None,
            None,
            None,
            remote_host,
            None,
            None,
        ),
        _ => unreachable!(),
    }
}
