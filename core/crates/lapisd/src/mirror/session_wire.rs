//! Direct Rust client for `lapis_session_service`'s binary local Unix-socket wire protocol (v6).
//!
//! Talks straight to `~/.lapis/runtime/<id>.sock` using the 73-byte `<id>.sock.session`
//! descriptor written by `lapis_session_service`, eliminating any dependency on C++ `lapis --serve`
//! or `workspace-control.sock` for sending prompts, interrupts, raw input, or termination.

use super::home_dir;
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
const IO_TIMEOUT: Duration = Duration::from_secs(2);

// Wire frame kinds (`lapis::session::wire::Kind` in services/session/src/transport/local_protocol.hpp)
const KIND_HELLO: u8 = 1;
const KIND_SNAPSHOT: u8 = 2;
const KIND_TEXT: u8 = 3;
const KIND_PASTE: u8 = 4;
const KIND_STATUS: u8 = 7;
const KIND_ATTACH: u8 = 8;
const KIND_READY: u8 = 9;
const KIND_TERMINATE: u8 = 15;
const KIND_PASTE_REQUEST: u8 = 17;
const KIND_PASTE_RESULT: u8 = 18;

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

#[allow(dead_code)]
pub fn send_raw_session_input(id: &str, bytes: &[u8]) -> Result<(), String> {
    send_raw_at(&session_sock_path(id), bytes)
}

pub fn terminate_session(id: &str) -> Result<(), String> {
    terminate_session_at(&session_sock_path(id))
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
}
