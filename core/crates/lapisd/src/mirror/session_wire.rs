//! Direct Rust client for `lapis_session_service`'s binary local Unix-socket wire protocol (v6).
//!
//! Talks straight to `~/.lapis/runtime/<id>.sock` using the 73-byte `<id>.sock.session`
//! descriptor written by `lapis_session_service`, eliminating any dependency on C++ `lapis --serve`
//! or `workspace-control.sock` for sending prompts, interrupts, raw input, or termination.

use super::home_dir;
use lapis_core::{RenderFrameDto, StyledRunDto};
use std::fs;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

const WIRE_VERSION: u32 = 6;
const DESCRIPTOR_MAGIC: &[u8; 9] = b"LAPIS-S1\n";
const DESCRIPTOR_SIZE: usize = 73;
const MAX_FRAME_BYTES: usize = 8 * 1024 * 1024;
const MAX_INPUT_BYTES: usize = 64 * 1024;
const MAX_CELLS: usize = 32768;
const IO_TIMEOUT: Duration = Duration::from_secs(2);

// Wire frame kinds (`lapis::session::wire::Kind` in services/session/src/transport/local_protocol.hpp)
const KIND_HELLO: u8 = 1;
const KIND_SNAPSHOT: u8 = 2;
const KIND_TEXT: u8 = 3;
const KIND_PASTE: u8 = 4;
const KIND_RESIZE: u8 = 6;
const KIND_STATUS: u8 = 7;
const KIND_ATTACH: u8 = 8;
const KIND_READY: u8 = 9;
const KIND_HISTORY_REQUEST: u8 = 10;
const KIND_HISTORY_PAGE: u8 = 11;
const KIND_TERMINATE: u8 = 15;
const KIND_WHEEL: u8 = 16;
const KIND_PASTE_REQUEST: u8 = 17;
const KIND_PASTE_RESULT: u8 = 18;

// Snapshot binary offsets (`lapis_wire.py` / `local_protocol.cpp`)
const SNAPSHOT_HEADER: usize = 72;
const ALTERNATE_OFFSET: usize = 21;
const ACCEPTS_WHEEL: u8 = 2;
const HISTORY_FIELDS_OFFSET: usize = 37;
const PALETTE_OFFSET: usize = 61;
const POOL_OFFSET: usize = 1085;
const CELL_SIZE: usize = 27;
const WIDE_TAIL: u8 = 2;
const WRAP_SPACER: u8 = 3;
const HISTORY_AT: u8 = 2;

// Attach modes & capability flags
const ATTACH_DISCOVER: u8 = 0;
const ATTACH_JOIN: u8 = 3;
const CAP_PASTE_TRANSACTIONS: u8 = 0x20;

pub fn session_sock_path(id: &str) -> PathBuf {
    home_dir()
        .join(".lapis")
        .join("runtime")
        .join(format!("{id}.sock"))
}

fn descriptor_path_for(sock_path: &Path) -> PathBuf {
    let mut os = sock_path.as_os_str().to_os_string();
    os.push(".session");
    PathBuf::from(os)
}

pub fn has_local_session_socket(id: &str) -> bool {
    let sock = session_sock_path(id);
    sock.exists() && descriptor_path_for(&sock).exists()
}

fn read_fingerprint(sock_path: &Path) -> Result<[u8; 32], String> {
    let desc_path = descriptor_path_for(sock_path);
    let bytes = fs::read(&desc_path)
        .map_err(|e| format!("read session descriptor {}: {e}", desc_path.display()))?;
    if bytes.len() != DESCRIPTOR_SIZE || &bytes[..9] != DESCRIPTOR_MAGIC {
        return Err(format!(
            "invalid session descriptor {} (len={})",
            desc_path.display(),
            bytes.len()
        ));
    }
    let mut fp = [0u8; 32];
    fp.copy_from_slice(&bytes[41..73]);
    Ok(fp)
}

fn write_frame(stream: &mut UnixStream, kind: u8, payload: &[u8]) -> Result<(), String> {
    let frame_size = payload
        .len()
        .checked_add(1)
        .filter(|&n| n <= MAX_FRAME_BYTES)
        .ok_or_else(|| "wire frame too large".to_string())? as u32;
    let mut buf = Vec::with_capacity(5 + payload.len());
    buf.extend_from_slice(&frame_size.to_be_bytes());
    buf.push(kind);
    buf.extend_from_slice(payload);
    stream
        .write_all(&buf)
        .map_err(|e| format!("write wire frame kind={kind}: {e}"))?;
    stream
        .flush()
        .map_err(|e| format!("flush wire frame kind={kind}: {e}"))
}

fn read_frame(stream: &mut UnixStream) -> Result<(u8, Vec<u8>), String> {
    let mut hdr = [0u8; 4];
    stream
        .read_exact(&mut hdr)
        .map_err(|e| format!("read wire frame header: {e}"))?;
    let size = u32::from_be_bytes(hdr) as usize;
    if size == 0 || size > MAX_FRAME_BYTES {
        return Err(format!("invalid wire frame size {size}"));
    }
    let mut body = vec![0u8; size];
    stream
        .read_exact(&mut body)
        .map_err(|e| format!("read wire frame body ({size} bytes): {e}"))?;
    let kind = body[0];
    let payload = body.split_off(1);
    Ok((kind, payload))
}

fn decode_status_error(payload: &[u8]) -> String {
    if payload.is_empty() {
        return "session status error".into();
    }
    let code = payload[0];
    let msg = String::from_utf8_lossy(&payload[1..]).trim().to_string();
    if msg.is_empty() {
        format!("session status code {code}")
    } else {
        format!("session status {code}: {msg}")
    }
}

struct AttachedSession {
    stream: UnixStream,
    attachment: [u8; 40],
    paste_transactions: bool,
    initial_snapshot: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct WireFrameMeta {
    pub revision: u64,
    pub frame: RenderFrameDto,
    pub accepts_wheel: bool,
    pub archived_total: u64,
    pub clamped_scroll_up: u64,
}

fn attach_session_at(
    sock_path: &Path,
    mode: u8,
    want_paste_transactions: bool,
) -> Result<AttachedSession, String> {
    let fingerprint = read_fingerprint(sock_path)?;
    let mut stream = UnixStream::connect(sock_path)
        .map_err(|e| format!("connect {}: {e}", sock_path.display()))?;
    let _ = stream.set_read_timeout(Some(IO_TIMEOUT));
    let _ = stream.set_write_timeout(Some(IO_TIMEOUT));

    // Attach payload (69 bytes): version[4] + fingerprint[32] + flags[1] + session[16] + epoch[16]
    let mut attach = Vec::with_capacity(69);
    attach.extend_from_slice(&WIRE_VERSION.to_be_bytes());
    attach.extend_from_slice(&fingerprint);
    let flags = mode
        | if want_paste_transactions {
            CAP_PASTE_TRANSACTIONS
        } else {
            0
        };
    attach.push(flags);
    attach.extend_from_slice(&[0u8; 32]);
    write_frame(&mut stream, KIND_ATTACH, &attach)?;

    let mut attachment: Option<[u8; 40]> = None;
    let mut paste_transactions = false;
    let mut first_seq: Option<u64> = None;
    let mut initial_snapshot: Vec<u8> = Vec::new();

    for _ in 0..16 {
        let (kind, payload) = read_frame(&mut stream)?;
        match kind {
            KIND_HELLO => {
                if payload.len() != 52 && payload.len() != 56 {
                    return Err(format!("invalid Hello payload len {}", payload.len()));
                }
                let ver = u32::from_be_bytes([payload[0], payload[1], payload[2], payload[3]]);
                if ver != WIRE_VERSION {
                    return Err(format!("unsupported wire version {ver}"));
                }
                let mut att = [0u8; 40];
                att.copy_from_slice(&payload[4..44]);
                attachment = Some(att);
                paste_transactions = payload.len() == 56
                    && u32::from_be_bytes([payload[52], payload[53], payload[54], payload[55]])
                        == 1;
            }
            KIND_SNAPSHOT => {
                if payload.len() < 48 {
                    return Err("truncated Snapshot header".into());
                }
                let seq = u64::from_be_bytes([
                    payload[40],
                    payload[41],
                    payload[42],
                    payload[43],
                    payload[44],
                    payload[45],
                    payload[46],
                    payload[47],
                ]);
                first_seq = Some(seq);
                if payload.len() > SNAPSHOT_HEADER {
                    initial_snapshot = payload[SNAPSHOT_HEADER..].to_vec();
                }
                if attachment.is_some() {
                    break;
                }
            }
            KIND_STATUS => {
                return Err(decode_status_error(&payload));
            }
            _ => {}
        }
    }

    let att = attachment.ok_or_else(|| "session closed before Hello".to_string())?;
    let seq = first_seq.ok_or_else(|| "session closed before initial Snapshot".to_string())?;

    // Send Ready(attachment[40] + seq[8]) so session_service admits input frames.
    let mut ready = Vec::with_capacity(48);
    ready.extend_from_slice(&att);
    ready.extend_from_slice(&seq.to_be_bytes());
    write_frame(&mut stream, KIND_READY, &ready)?;

    Ok(AttachedSession {
        stream,
        attachment: att,
        paste_transactions,
        initial_snapshot,
    })
}

pub fn submit_prompt_at(sock_path: &Path, text: &str) -> Result<(), String> {
    let mut sess = attach_session_at(sock_path, ATTACH_JOIN, true)?;
    if sess.paste_transactions {
        let req_id: u64 = 1;
        let mut payload = Vec::with_capacity(49 + text.len());
        payload.extend_from_slice(&sess.attachment);
        payload.extend_from_slice(&req_id.to_be_bytes());
        payload.push(1); // submit = true
        payload.extend_from_slice(text.as_bytes());
        write_frame(&mut sess.stream, KIND_PASTE_REQUEST, &payload)?;

        for _ in 0..32 {
            let (kind, resp) = read_frame(&mut sess.stream)?;
            match kind {
                KIND_PASTE_RESULT => {
                    if resp.len() < 49 {
                        return Err("truncated PasteResult".into());
                    }
                    let got_id = u64::from_be_bytes([
                        resp[40], resp[41], resp[42], resp[43], resp[44], resp[45], resp[46],
                        resp[47],
                    ]);
                    if got_id != req_id {
                        continue;
                    }
                    let queued = resp[48] != 0;
                    if queued {
                        return Ok(());
                    }
                    let msg = String::from_utf8_lossy(&resp[49..]).trim().to_string();
                    return Err(if msg.is_empty() {
                        "paste_request rejected by session".into()
                    } else {
                        msg
                    });
                }
                KIND_STATUS => {
                    return Err(decode_status_error(&resp));
                }
                _ => {}
            }
        }
        return Err("timed out waiting for PasteResult".into());
    }

    // Legacy fallback for services without paste_transactions capability.
    for chunk in text.as_bytes().chunks(MAX_INPUT_BYTES) {
        let mut paste = Vec::with_capacity(40 + chunk.len());
        paste.extend_from_slice(&sess.attachment);
        paste.extend_from_slice(chunk);
        write_frame(&mut sess.stream, KIND_PASTE, &paste)?;
    }
    let mut enter = Vec::with_capacity(41);
    enter.extend_from_slice(&sess.attachment);
    enter.push(b'\r');
    write_frame(&mut sess.stream, KIND_TEXT, &enter)
}

pub fn stop_session_at(sock_path: &Path, ctrl_c: bool) -> Result<(), String> {
    let byte = if ctrl_c { b'\x03' } else { b'\x1b' };
    send_raw_at(sock_path, &[byte])
}

pub fn send_raw_at(sock_path: &Path, bytes: &[u8]) -> Result<(), String> {
    if bytes.is_empty() {
        return Ok(());
    }
    let mut sess = attach_session_at(sock_path, ATTACH_JOIN, false)?;
    for chunk in bytes.chunks(MAX_INPUT_BYTES) {
        let mut payload = Vec::with_capacity(40 + chunk.len());
        payload.extend_from_slice(&sess.attachment);
        payload.extend_from_slice(chunk);
        write_frame(&mut sess.stream, KIND_TEXT, &payload)?;
    }
    Ok(())
}

pub fn terminate_session_at(sock_path: &Path) -> Result<(), String> {
    // Only a primary client attachment (AttachMode::discover) may send Kind::terminate.
    let mut sess = attach_session_at(sock_path, ATTACH_DISCOVER, false)?;
    write_frame(&mut sess.stream, KIND_TERMINATE, &sess.attachment)
}

pub fn submit_session_prompt(id: &str, text: &str) -> Result<(), String> {
    submit_prompt_at(&session_sock_path(id), text)
}

pub fn stop_session(id: &str, ctrl_c: bool) -> Result<(), String> {
    stop_session_at(&session_sock_path(id), ctrl_c)
}

pub fn send_raw_session_input(id: &str, bytes: &[u8]) -> Result<(), String> {
    send_raw_at(&session_sock_path(id), bytes)
}

pub fn terminate_session(id: &str) -> Result<(), String> {
    terminate_session_at(&session_sock_path(id))
}

pub fn resize_session_at(sock_path: &Path, cols: u16, rows: u16) -> Result<(), String> {
    let cols = cols.clamp(10, 500);
    let rows = rows.clamp(3, 300);
    let rows = if (cols as usize) * (rows as usize) > MAX_CELLS {
        (MAX_CELLS / cols as usize).clamp(3, 300) as u16
    } else {
        rows
    };
    let mut sess = attach_session_at(sock_path, ATTACH_JOIN, false)?;
    let mut payload = Vec::with_capacity(44);
    payload.extend_from_slice(&sess.attachment);
    payload.extend_from_slice(&cols.to_be_bytes());
    payload.extend_from_slice(&rows.to_be_bytes());
    write_frame(&mut sess.stream, KIND_RESIZE, &payload)
}

pub fn resize_session(id: &str, cols: u16, rows: u16) -> Result<(), String> {
    resize_session_at(&session_sock_path(id), cols, rows)
}

pub fn wheel_session_at(sock_path: &Path, steps: i16, col: u16, row: u16) -> Result<bool, String> {
    if steps == 0 {
        return Ok(false);
    }
    let mut sess = attach_session_at(sock_path, ATTACH_JOIN, false)?;
    let accepts_wheel = sess
        .initial_snapshot
        .get(ALTERNATE_OFFSET)
        .is_some_and(|&alt| (alt & ACCEPTS_WHEEL) != 0);
    if !accepts_wheel {
        return Ok(false);
    }
    let clamped = steps.clamp(-64, 64);
    let mut payload = Vec::with_capacity(46);
    payload.extend_from_slice(&sess.attachment);
    payload.extend_from_slice(&clamped.to_be_bytes());
    payload.extend_from_slice(&col.to_be_bytes());
    payload.extend_from_slice(&row.to_be_bytes());
    write_frame(&mut sess.stream, KIND_WHEEL, &payload)?;
    Ok(true)
}

pub fn wheel_session(id: &str, steps: i16, col: u16, row: u16) -> Result<bool, String> {
    wheel_session_at(&session_sock_path(id), steps, col, row)
}

struct DecodedSnapshot {
    revision: u64,
    cols: u16,
    rows: u16,
    cursor_col: u16,
    cursor_row: u16,
    cursor_visible: bool,
    accepts_wheel: bool,
    app_cursor_keys: bool,
    default_fg: u32,
    default_bg: u32,
    hist_total: u64,
    hist_offset: u64,
    hist_rows: u64,
    lines: Vec<Vec<StyledRunDto>>,
}

fn read_u16_be(buf: &[u8], off: usize) -> u16 {
    u16::from_be_bytes([buf[off], buf[off + 1]])
}

fn read_u32_be(buf: &[u8], off: usize) -> u32 {
    u32::from_be_bytes([buf[off], buf[off + 1], buf[off + 2], buf[off + 3]])
}

fn read_u64_be(buf: &[u8], off: usize) -> u64 {
    u64::from_be_bytes([
        buf[off],
        buf[off + 1],
        buf[off + 2],
        buf[off + 3],
        buf[off + 4],
        buf[off + 5],
        buf[off + 6],
        buf[off + 7],
    ])
}

fn resolve_wire_color(kind: u8, val: u32, palette: &[u32; 256], default_rgb: u32) -> u32 {
    match kind {
        1 => palette
            .get(val as usize)
            .map(|&v| v & 0x00ff_ffff)
            .unwrap_or(default_rgb),
        2 => val & 0x00ff_ffff,
        _ => default_rgb,
    }
}

fn decode_snapshot_body(body: &[u8], show_cursor: bool) -> Result<DecodedSnapshot, String> {
    if body.len() < POOL_OFFSET + 4 {
        return Err("truncated snapshot body".into());
    }
    let revision = read_u64_be(body, 0);
    let cols = read_u16_be(body, 8);
    let rows = read_u16_be(body, 10);
    let cursor_col = read_u16_be(body, 12);
    let cursor_row = read_u16_be(body, 14);
    let in_viewport = body[16] != 0;
    let visible = body[17] != 0;
    let alternate = body[ALTERNATE_OFFSET];
    let app_cursor_keys = body[23] != 0;
    let default_fg = read_u32_be(body, 24) & 0x00ff_ffff;
    let default_bg = read_u32_be(body, 28) & 0x00ff_ffff;
    let hist_total = read_u64_be(body, HISTORY_FIELDS_OFFSET);
    let hist_offset = read_u64_be(body, HISTORY_FIELDS_OFFSET + 8);
    let hist_rows = read_u64_be(body, HISTORY_FIELDS_OFFSET + 16);

    let mut palette = [0u32; 256];
    for (i, slot) in palette.iter_mut().enumerate() {
        *slot = read_u32_be(body, PALETTE_OFFSET + i * 4);
    }

    let pool_count = read_u32_be(body, POOL_OFFSET) as usize;
    let mut off = POOL_OFFSET + 4;
    let pool_bytes = pool_count
        .checked_mul(4)
        .ok_or_else(|| "grapheme pool overflow".to_string())?;
    if body.len() < off + pool_bytes + 4 {
        return Err("truncated grapheme pool".into());
    }
    let mut points = Vec::with_capacity(pool_count);
    for i in 0..pool_count {
        let cp = read_u32_be(body, off + i * 4);
        points.push(char::from_u32(cp).unwrap_or(' '));
    }
    off += pool_bytes;

    let cell_count = read_u32_be(body, off) as usize;
    off += 4;
    let expected_cells = (cols as usize) * (rows as usize);
    if cell_count != expected_cells || body.len() < off + cell_count * CELL_SIZE {
        return Err("invalid snapshot cell geometry".into());
    }

    let mut lines = Vec::with_capacity(rows as usize);
    let cols_usize = cols as usize;
    for r in 0..(rows as usize) {
        let mut runs: Vec<StyledRunDto> = Vec::new();
        for c in 0..cols_usize {
            let base = off + (r * cols_usize + c) * CELL_SIZE;
            let start = read_u32_be(body, base) as usize;
            let length = read_u32_be(body, base + 4) as usize;
            let kind = body[base + 8];
            if kind == WIDE_TAIL {
                continue;
            }
            let fg_kind = body[base + 9];
            let fg_val = read_u32_be(body, base + 10);
            let bg_kind = body[base + 14];
            let bg_val = read_u32_be(body, base + 15);
            let underline = body[base + 24] != 0;
            let raw_flags = read_u16_be(body, base + 25);

            let mut fg = resolve_wire_color(fg_kind, fg_val, &palette, default_fg);
            let mut bg = resolve_wire_color(bg_kind, bg_val, &palette, default_bg);
            if (raw_flags & 16) != 0 {
                std::mem::swap(&mut fg, &mut bg);
            }
            let mut flags = 0u8;
            if (raw_flags & 1) != 0 {
                flags |= 1 << 0; // bold
            }
            if (raw_flags & 2) != 0 {
                flags |= 1 << 1; // italic
            }
            if underline {
                flags |= 1 << 2; // underline
            }
            if (raw_flags & 4) != 0 {
                flags |= 1 << 4; // faint
            }

            let mut cell_text = String::new();
            if (raw_flags & 32) != 0 || length == 0 || kind == WRAP_SPACER {
                cell_text.push(' ');
            } else if let Some(slice) = points.get(start..start + length) {
                for &ch in slice {
                    cell_text.push(ch);
                }
            } else {
                cell_text.push(' ');
            }

            if let Some(last) = runs.last_mut()
                && last.fg == fg
                && last.bg == bg
                && last.flags == flags
                && last.text.is_ascii()
                && cell_text.is_ascii()
            {
                last.text.push_str(&cell_text);
            } else {
                runs.push(StyledRunDto {
                    text: cell_text,
                    fg,
                    bg,
                    flags,
                });
            }
        }
        lines.push(runs);
    }

    Ok(DecodedSnapshot {
        revision,
        cols,
        rows,
        cursor_col,
        cursor_row,
        cursor_visible: show_cursor && in_viewport && visible,
        accepts_wheel: (alternate & ACCEPTS_WHEEL) != 0,
        app_cursor_keys,
        default_fg,
        default_bg,
        hist_total,
        hist_offset,
        hist_rows,
        lines,
    })
}

fn request_history_page(
    sess: &mut AttachedSession,
    req_id: u64,
    reference: u64,
    direction: u8,
) -> Result<Option<DecodedSnapshot>, String> {
    let mut payload = Vec::with_capacity(57);
    payload.extend_from_slice(&sess.attachment);
    payload.extend_from_slice(&req_id.to_be_bytes());
    payload.extend_from_slice(&reference.to_be_bytes());
    payload.push(direction);
    write_frame(&mut sess.stream, KIND_HISTORY_REQUEST, &payload)?;

    for _ in 0..16 {
        let (kind, data) = read_frame(&mut sess.stream)?;
        match kind {
            KIND_HISTORY_PAGE => {
                if data.len() < 60 || data[..40] != sess.attachment {
                    return Err("invalid history page header".into());
                }
                let got_id = read_u64_be(&data, 40);
                if got_id != req_id {
                    continue;
                }
                let msg_len = read_u32_be(&data, 56) as usize;
                let snap_start = 60usize
                    .checked_add(msg_len)
                    .filter(|&s| s <= data.len())
                    .ok_or_else(|| "truncated history page".to_string())?;
                let snap_bytes = &data[snap_start..];
                if snap_bytes.is_empty() {
                    return Ok(None);
                }
                return Ok(Some(decode_snapshot_body(snap_bytes, false)?));
            }
            KIND_STATUS => return Err(decode_status_error(&data)),
            _ => {}
        }
    }
    Err("timed out waiting for history page".into())
}

pub fn fetch_wire_render_frame_at(
    sock_path: &Path,
    scroll_up_lines: u64,
) -> Result<WireFrameMeta, String> {
    let mut sess = attach_session_at(sock_path, ATTACH_JOIN, false)?;
    let live = decode_snapshot_body(&sess.initial_snapshot, true)?;
    let rows_u64 = live.rows as u64;

    if scroll_up_lines == 0 || live.accepts_wheel {
        let total = live.hist_total.max(rows_u64);
        let offset = total.saturating_sub(rows_u64);
        return Ok(WireFrameMeta {
            revision: live.revision,
            frame: RenderFrameDto {
                cols: live.cols,
                rows: live.rows,
                cursor_col: live.cursor_col,
                cursor_row: live.cursor_row,
                cursor_visible: live.cursor_visible,
                cursor_shape: 0,
                bracketed_paste: false,
                app_cursor_keys: live.app_cursor_keys,
                scroll_total: total,
                scroll_offset: offset,
                scroll_len: rows_u64,
                default_fg: live.default_fg,
                default_bg: live.default_bg,
                lines: live.lines,
            },
            accepts_wheel: live.accepts_wheel,
            archived_total: live.hist_total.saturating_sub(rows_u64),
            clamped_scroll_up: 0,
        });
    }

    // Fetch newest archived page to learn total archived scrollback rows.
    let Some(newest_page) = request_history_page(&mut sess, 1, 0, 0)? else {
        let total = live.hist_total.max(rows_u64);
        let offset = total.saturating_sub(rows_u64);
        return Ok(WireFrameMeta {
            revision: live.revision,
            frame: RenderFrameDto {
                cols: live.cols,
                rows: live.rows,
                cursor_col: live.cursor_col,
                cursor_row: live.cursor_row,
                cursor_visible: live.cursor_visible,
                cursor_shape: 0,
                bracketed_paste: false,
                app_cursor_keys: live.app_cursor_keys,
                scroll_total: total,
                scroll_offset: offset,
                scroll_len: rows_u64,
                default_fg: live.default_fg,
                default_bg: live.default_bg,
                lines: live.lines,
            },
            accepts_wheel: live.accepts_wheel,
            archived_total: 0,
            clamped_scroll_up: 0,
        });
    };

    let archived_total = newest_page.hist_total;
    let clamped_up = scroll_up_lines.min(archived_total);
    let full_total = archived_total.saturating_add(rows_u64);
    if clamped_up == 0 {
        return Ok(WireFrameMeta {
            revision: live.revision,
            frame: RenderFrameDto {
                cols: live.cols,
                rows: live.rows,
                cursor_col: live.cursor_col,
                cursor_row: live.cursor_row,
                cursor_visible: live.cursor_visible,
                cursor_shape: 0,
                bracketed_paste: false,
                app_cursor_keys: live.app_cursor_keys,
                scroll_total: full_total,
                scroll_offset: archived_total,
                scroll_len: rows_u64,
                default_fg: live.default_fg,
                default_bg: live.default_bg,
                lines: live.lines,
            },
            accepts_wheel: live.accepts_wheel,
            archived_total,
            clamped_scroll_up: 0,
        });
    }

    let view_start = archived_total.saturating_sub(clamped_up);
    let view_end = view_start.saturating_add(rows_u64);
    let need_archived_end = view_end.min(archived_total);

    let mut pages = vec![newest_page];
    let mut next_req_id = 2u64;
    let mut cursor = view_start;
    for _ in 0..4 {
        if cursor >= need_archived_end {
            break;
        }
        if let Some(existing) = pages
            .iter()
            .find(|p| cursor >= p.hist_offset && cursor < p.hist_offset + p.hist_rows)
        {
            cursor = existing.hist_offset + existing.hist_rows;
            continue;
        }
        if let Ok(Some(page)) = request_history_page(&mut sess, next_req_id, cursor, HISTORY_AT) {
            next_req_id += 1;
            let end = page.hist_offset + page.hist_rows;
            pages.push(page);
            if end <= cursor {
                break;
            }
            cursor = end;
        } else {
            break;
        }
    }

    let mut combined_lines: Vec<Vec<StyledRunDto>> = Vec::with_capacity(live.rows as usize);
    for row_idx in view_start..view_end {
        if row_idx < archived_total {
            if let Some(page) = pages
                .iter()
                .find(|p| row_idx >= p.hist_offset && row_idx < p.hist_offset + p.hist_rows)
            {
                let local = (row_idx - page.hist_offset) as usize;
                combined_lines.push(page.lines.get(local).cloned().unwrap_or_default());
            } else {
                combined_lines.push(Vec::new());
            }
        } else {
            let live_idx = (row_idx - archived_total) as usize;
            combined_lines.push(live.lines.get(live_idx).cloned().unwrap_or_default());
        }
    }

    // Mix live revision with scroll position so `since_revision` detects scroll steps.
    let revision = live
        .revision
        .wrapping_mul(6364136223846793005)
        .wrapping_add(clamped_up ^ (archived_total << 20));

    Ok(WireFrameMeta {
        revision,
        frame: RenderFrameDto {
            cols: live.cols,
            rows: live.rows,
            cursor_col: live.cursor_col,
            cursor_row: live.cursor_row,
            cursor_visible: false,
            cursor_shape: 0,
            bracketed_paste: false,
            app_cursor_keys: live.app_cursor_keys,
            scroll_total: full_total,
            scroll_offset: view_start,
            scroll_len: rows_u64,
            default_fg: live.default_fg,
            default_bg: live.default_bg,
            lines: combined_lines,
        },
        accepts_wheel: live.accepts_wheel,
        archived_total,
        clamped_scroll_up: clamped_up,
    })
}

pub fn fetch_wire_render_frame(id: &str, scroll_up_lines: u64) -> Result<WireFrameMeta, String> {
    fetch_wire_render_frame_at(&session_sock_path(id), scroll_up_lines)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;
    use std::thread;
    use uuid::Uuid;

    fn write_mock_descriptor(sock_path: &Path, fp: &[u8; 32]) {
        let mut desc = Vec::with_capacity(DESCRIPTOR_SIZE);
        desc.extend_from_slice(DESCRIPTOR_MAGIC);
        desc.extend_from_slice(&[0x11u8; 16]); // session_id
        desc.extend_from_slice(&[0x22u8; 16]); // epoch
        desc.extend_from_slice(fp);
        fs::write(descriptor_path_for(sock_path), desc).unwrap();
    }

    #[test]
    fn wire_client_submits_stops_and_terminates_directly() {
        let short = &Uuid::new_v4().simple().to_string()[..8];
        let dir = PathBuf::from(format!("/tmp/lapis-wire-{short}"));
        fs::create_dir_all(&dir).unwrap();
        let sock_path = dir.join("sess-1.sock");
        let fp = [0xABu8; 32];
        write_mock_descriptor(&sock_path, &fp);

        let listener = UnixListener::bind(&sock_path).unwrap();
        let server = thread::spawn(move || {
            let mut seen_kinds = Vec::new();
            let mut submitted_text = String::new();
            for _ in 0..3 {
                let (mut conn, _) = listener.accept().unwrap();
                let (kind, attach_payload) = read_frame(&mut conn).unwrap();
                assert_eq!(kind, KIND_ATTACH);
                assert_eq!(attach_payload.len(), 69);
                assert_eq!(&attach_payload[4..36], &fp);
                let flags = attach_payload[36];
                let want_paste = (flags & CAP_PASTE_TRANSACTIONS) != 0;

                // Send Hello
                let mut att = [0u8; 40];
                att[..16].copy_from_slice(&[0x11u8; 16]);
                att[16..32].copy_from_slice(&[0x22u8; 16]);
                att[32..40].copy_from_slice(&1u64.to_be_bytes());
                let mut hello = Vec::new();
                hello.extend_from_slice(&WIRE_VERSION.to_be_bytes());
                hello.extend_from_slice(&att);
                hello.extend_from_slice(&4242u64.to_be_bytes());
                if want_paste {
                    hello.extend_from_slice(&1u32.to_be_bytes());
                }
                write_frame(&mut conn, KIND_HELLO, &hello).unwrap();

                // Send initial Snapshot (seq = 7)
                let mut snap = Vec::with_capacity(80);
                snap.extend_from_slice(&att);
                snap.extend_from_slice(&7u64.to_be_bytes());
                snap.extend_from_slice(&[0u8; 32]);
                write_frame(&mut conn, KIND_SNAPSHOT, &snap).unwrap();

                // Expect Ready(seq = 7)
                let (rkind, rpayload) = read_frame(&mut conn).unwrap();
                assert_eq!(rkind, KIND_READY);
                assert_eq!(&rpayload[..40], &att);
                assert_eq!(u64::from_be_bytes(rpayload[40..48].try_into().unwrap()), 7);

                // Expect action frame
                let (akind, apayload) = read_frame(&mut conn).unwrap();
                seen_kinds.push(akind);
                if akind == KIND_PASTE_REQUEST {
                    assert_eq!(apayload[48], 1); // submit = true
                    submitted_text = String::from_utf8(apayload[49..].to_vec()).unwrap();
                    let mut pres = Vec::new();
                    pres.extend_from_slice(&att);
                    pres.extend_from_slice(&apayload[40..48]);
                    pres.push(1); // queued = true
                    write_frame(&mut conn, KIND_PASTE_RESULT, &pres).unwrap();
                } else if akind == KIND_TEXT {
                    assert_eq!(&apayload[40..], b"\x1b");
                } else if akind == KIND_TERMINATE {
                    assert_eq!(flags & 0x1f, ATTACH_DISCOVER);
                    assert_eq!(apayload.len(), 40);
                }
            }
            (seen_kinds, submitted_text)
        });

        submit_prompt_at(&sock_path, "ship direct wire").unwrap();
        stop_session_at(&sock_path, false).unwrap();
        terminate_session_at(&sock_path).unwrap();

        let (kinds, text) = server.join().unwrap();
        assert_eq!(kinds, vec![KIND_PASTE_REQUEST, KIND_TEXT, KIND_TERMINATE]);
        assert_eq!(text, "ship direct wire");

        let _ = fs::remove_dir_all(&dir);
    }

    fn build_mock_snapshot_body(
        revision: u64,
        cols: u16,
        rows: u16,
        hist_total: u64,
        hist_offset: u64,
        hist_rows: u64,
        line_texts: &[&str],
    ) -> Vec<u8> {
        let mut body = vec![0u8; POOL_OFFSET];
        body[0..8].copy_from_slice(&revision.to_be_bytes());
        body[8..10].copy_from_slice(&cols.to_be_bytes());
        body[10..12].copy_from_slice(&rows.to_be_bytes());
        body[12..14].copy_from_slice(&0u16.to_be_bytes());
        body[14..16].copy_from_slice(&0u16.to_be_bytes());
        body[16] = 1; // in_viewport
        body[17] = 1; // visible
        body[24..28].copy_from_slice(&0x00d9_dee8u32.to_be_bytes());
        body[28..32].copy_from_slice(&0x000d_131du32.to_be_bytes());
        body[HISTORY_FIELDS_OFFSET..HISTORY_FIELDS_OFFSET + 8]
            .copy_from_slice(&hist_total.to_be_bytes());
        body[HISTORY_FIELDS_OFFSET + 8..HISTORY_FIELDS_OFFSET + 16]
            .copy_from_slice(&hist_offset.to_be_bytes());
        body[HISTORY_FIELDS_OFFSET + 16..HISTORY_FIELDS_OFFSET + 24]
            .copy_from_slice(&hist_rows.to_be_bytes());

        let mut pool: Vec<u32> = Vec::new();
        let mut cells: Vec<u8> = Vec::with_capacity((cols as usize) * (rows as usize) * CELL_SIZE);
        for r in 0..(rows as usize) {
            let row_chars: Vec<char> = line_texts
                .get(r)
                .map(|s| s.chars().collect())
                .unwrap_or_default();
            for c in 0..(cols as usize) {
                let mut cell = [0u8; CELL_SIZE];
                if let Some(&ch) = row_chars.get(c) {
                    let start = pool.len() as u32;
                    pool.push(ch as u32);
                    cell[0..4].copy_from_slice(&start.to_be_bytes());
                    cell[4..8].copy_from_slice(&1u32.to_be_bytes());
                }
                cells.extend_from_slice(&cell);
            }
        }
        body.extend_from_slice(&(pool.len() as u32).to_be_bytes());
        for cp in pool {
            body.extend_from_slice(&cp.to_be_bytes());
        }
        let total_cells = (cols as u32) * (rows as u32);
        body.extend_from_slice(&total_cells.to_be_bytes());
        body.extend_from_slice(&cells);
        body
    }

    #[test]
    fn wire_client_decodes_snapshots_splices_history_and_resizes() {
        let short = &Uuid::new_v4().simple().to_string()[..8];
        let dir = PathBuf::from(format!("/tmp/lapis-wire-snap-{short}"));
        fs::create_dir_all(&dir).unwrap();
        let sock_path = dir.join("sess-2.sock");
        let fp = [0xCDu8; 32];
        write_mock_descriptor(&sock_path, &fp);

        let live_body = build_mock_snapshot_body(42, 6, 2, 4, 2, 2, &["live0", "live1"]);
        let hist_body = build_mock_snapshot_body(41, 6, 2, 2, 0, 2, &["hist0", "hist1"]);

        let listener = UnixListener::bind(&sock_path).unwrap();
        let server = thread::spawn(move || {
            let mut resized_to = None;
            for conn_idx in 0..3 {
                let (mut conn, _) = listener.accept().unwrap();
                let (kind, _) = read_frame(&mut conn).unwrap();
                assert_eq!(kind, KIND_ATTACH);

                let mut att = [0u8; 40];
                att[..16].copy_from_slice(&[0x33u8; 16]);
                att[16..32].copy_from_slice(&[0x44u8; 16]);
                att[32..40].copy_from_slice(&1u64.to_be_bytes());

                let mut hello = Vec::new();
                hello.extend_from_slice(&WIRE_VERSION.to_be_bytes());
                hello.extend_from_slice(&att);
                hello.extend_from_slice(&1234u64.to_be_bytes());
                write_frame(&mut conn, KIND_HELLO, &hello).unwrap();

                let mut snap = Vec::with_capacity(SNAPSHOT_HEADER + live_body.len());
                snap.extend_from_slice(&att);
                snap.extend_from_slice(&9u64.to_be_bytes());
                snap.extend_from_slice(&[0u8; SNAPSHOT_HEADER - 48]);
                snap.extend_from_slice(&live_body);
                write_frame(&mut conn, KIND_SNAPSHOT, &snap).unwrap();

                let (rkind, _) = read_frame(&mut conn).unwrap();
                assert_eq!(rkind, KIND_READY);

                if conn_idx == 1 {
                    let (hkind, hpayload) = read_frame(&mut conn).unwrap();
                    assert_eq!(hkind, KIND_HISTORY_REQUEST);
                    let req_id = read_u64_be(&hpayload, 40);
                    let mut reply = Vec::with_capacity(60 + hist_body.len());
                    reply.extend_from_slice(&att);
                    reply.extend_from_slice(&req_id.to_be_bytes());
                    reply.extend_from_slice(&1u64.to_be_bytes());
                    reply.extend_from_slice(&0u32.to_be_bytes());
                    reply.extend_from_slice(&hist_body);
                    write_frame(&mut conn, KIND_HISTORY_PAGE, &reply).unwrap();
                } else if conn_idx == 2 {
                    let (akind, apayload) = read_frame(&mut conn).unwrap();
                    assert_eq!(akind, KIND_RESIZE);
                    resized_to = Some((read_u16_be(&apayload, 40), read_u16_be(&apayload, 42)));
                }
            }
            resized_to
        });

        // 1. Live bottom frame
        let bottom = fetch_wire_render_frame_at(&sock_path, 0).unwrap();
        assert_eq!(bottom.revision, 42);
        assert_eq!(bottom.frame.lines[0][0].text.trim(), "live0");
        assert_eq!(bottom.frame.lines[1][0].text.trim(), "live1");

        // 2. Scrolled up 1 line splices hist1 + live0
        let up = fetch_wire_render_frame_at(&sock_path, 1).unwrap();
        assert_eq!(up.clamped_scroll_up, 1);
        assert_eq!(up.frame.scroll_total, 4);
        assert_eq!(up.frame.scroll_offset, 1);
        assert_eq!(up.frame.lines[0][0].text.trim(), "hist1");
        assert_eq!(up.frame.lines[1][0].text.trim(), "live0");

        // 3. Resize forwards KIND_RESIZE
        resize_session_at(&sock_path, 120, 40).unwrap();
        assert_eq!(server.join().unwrap(), Some((120, 40)));

        let _ = fs::remove_dir_all(&dir);
    }
}
