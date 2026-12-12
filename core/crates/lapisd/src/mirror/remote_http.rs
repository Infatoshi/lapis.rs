use super::control::forward_to_control_sock_at;
use super::screen::parse_remote_screen_frame_json;
use super::workspace_control_sock_path;
use lapis_core::RenderFrameDto;
use serde_json::{Value, json};
use std::env;
use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs, UdpSocket};
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

const DEFAULT_REMOTE_PORT: u16 = 7349;
const REMOTE_CONNECT_TIMEOUT: Duration = Duration::from_millis(400);
const REMOTE_IO_TIMEOUT: Duration = Duration::from_millis(1500);
const REMOTE_CACHE_TTL: Duration = Duration::from_secs(30);

static REMOTE_ADDR_CACHE: OnceLock<Mutex<Option<(String, Instant)>>> = OnceLock::new();

fn remote_addr_cache() -> &'static Mutex<Option<(String, Instant)>> {
    REMOTE_ADDR_CACHE.get_or_init(|| Mutex::new(None))
}

#[allow(dead_code)]
fn invalidate_remote_addr_cache() {
    if let Ok(mut guard) = remote_addr_cache().lock() {
        *guard = None;
    }
}

fn format_host_port(host: &str, port: u16) -> String {
    let trimmed = host.trim();
    if trimmed.starts_with('[') {
        if trimmed.contains("]:") {
            trimmed.to_string()
        } else {
            format!("{trimmed}:{port}")
        }
    } else if trimmed.matches(':').count() == 1 {
        trimmed.to_string()
    } else if trimmed.contains(':') {
        format!("[{trimmed}]:{port}")
    } else {
        format!("{trimmed}:{port}")
    }
}

#[allow(dead_code)]
fn udp_local_ip_for(probe_target: &str) -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect(probe_target).ok()?;
    let ip = sock.local_addr().ok()?.ip();
    if ip.is_loopback() || ip.is_unspecified() {
        None
    } else {
        Some(ip.to_string())
    }
}

/// Discovers the live `lapis_remote.py` `host:port` endpoint.
///
/// Respects `LAPIS_REMOTE_HOST` when set; otherwise probes local non-loopback
/// overlay/LAN routes via UDP socket routing and verifies `/api/health` with a
/// matching `Host` header (avoiding `lapis_remote`'s 421 `Host` rejection).
#[allow(dead_code)]
pub fn find_remote_addr() -> Option<String> {
    if let Ok(explicit) = env::var("LAPIS_REMOTE_HOST") {
        let trimmed = explicit.trim();
        if !trimmed.is_empty() {
            return Some(format_host_port(trimmed, DEFAULT_REMOTE_PORT));
        }
    }

    if let Ok(guard) = remote_addr_cache().lock()
        && let Some((cached, cached_at)) = guard.as_ref()
        && cached_at.elapsed() < REMOTE_CACHE_TTL
    {
        return Some(cached.clone());
    }

    let mut candidates: Vec<String> = Vec::new();
    for probe in ["10.243.0.1:7349", "100.64.0.1:7349", "8.8.8.8:80"] {
        if let Some(ip) = udp_local_ip_for(probe) {
            let hp = format_host_port(&ip, DEFAULT_REMOTE_PORT);
            if !candidates.contains(&hp) {
                candidates.push(hp);
            }
        }
    }
    let loopback = format_host_port("127.0.0.1", DEFAULT_REMOTE_PORT);
    if !candidates.contains(&loopback) {
        candidates.push(loopback);
    }

    for candidate in candidates {
        if let Ok((status, _)) = http_request(&candidate, &candidate, "GET", "/api/health", None)
            && (200..300).contains(&status)
        {
            if let Ok(mut guard) = remote_addr_cache().lock() {
                *guard = Some((candidate.clone(), Instant::now()));
            }
            return Some(candidate);
        }
    }
    None
}


fn encode_path_segment(seg: &str) -> String {
    let mut out = String::with_capacity(seg.len());
    for b in seg.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn find_header_end(buf: &[u8]) -> Option<(usize, usize)> {
    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
        return Some((pos, 4));
    }
    buf.windows(2)
        .position(|w| w == b"\n\n")
        .map(|pos| (pos, 2))
}

fn decode_chunked_body(raw: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    let mut idx = 0usize;
    while idx < raw.len() {
        let rest = &raw[idx..];
        let line_end = rest.windows(2).position(|w| w == b"\r\n")?;
        let size_line = std::str::from_utf8(&rest[..line_end]).ok()?;
        let size_hex = size_line.split(';').next()?.trim();
        let size = usize::from_str_radix(size_hex, 16).ok()?;
        idx += line_end + 2;
        if size == 0 {
            return Some(out);
        }
        if idx + size > raw.len() {
            return None;
        }
        out.extend_from_slice(&raw[idx..idx + size]);
        idx += size;
        if raw.get(idx..idx + 2) == Some(b"\r\n") {
            idx += 2;
        }
    }
    Some(out)
}

fn http_request(
    addr: &str,
    host_hdr: &str,
    method: &str,
    path: &str,
    json_body: Option<&str>,
) -> Result<(u16, String), String> {
    let sock_addr = addr
        .to_socket_addrs()
        .map_err(|e| format!("resolve {addr}: {e}"))?
        .next()
        .ok_or_else(|| format!("no socket address for {addr}"))?;

    let mut stream = TcpStream::connect_timeout(&sock_addr, REMOTE_CONNECT_TIMEOUT)
        .map_err(|e| format!("connect {addr}: {e}"))?;
    let _ = stream.set_read_timeout(Some(REMOTE_IO_TIMEOUT));
    let _ = stream.set_write_timeout(Some(REMOTE_IO_TIMEOUT));

    let req = if let Some(body) = json_body {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_hdr}\r\nX-Lapis-Client: lapis-next\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            body.len()
        )
    } else {
        format!(
            "{method} {path} HTTP/1.1\r\nHost: {host_hdr}\r\nX-Lapis-Client: lapis-next\r\nConnection: close\r\n\r\n"
        )
    };

    stream
        .write_all(req.as_bytes())
        .map_err(|e| format!("write {method} {path}: {e}"))?;
    stream
        .flush()
        .map_err(|e| format!("flush {method} {path}: {e}"))?;

    let mut buf = Vec::with_capacity(4096);
    let mut chunk = [0u8; 4096];
    let mut header_meta: Option<(usize, usize, Option<usize>)> = None;

    loop {
        match stream.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                buf.extend_from_slice(&chunk[..n]);
                if header_meta.is_none()
                    && let Some((hdr_end, sep_len)) = find_header_end(&buf)
                {
                    let hdr_str = String::from_utf8_lossy(&buf[..hdr_end]);
                    let content_len = hdr_str.lines().skip(1).find_map(|line| {
                        let (k, v) = line.split_once(':')?;
                        if k.trim().eq_ignore_ascii_case("content-length") {
                            v.trim().parse::<usize>().ok()
                        } else {
                            None
                        }
                    });
                    header_meta = Some((hdr_end, sep_len, content_len));
                }
                if let Some((hdr_end, sep_len, Some(cl))) = header_meta
                    && buf.len() >= hdr_end + sep_len + cl
                {
                    break;
                }
            }
            Err(e) if buf.is_empty() => {
                return Err(format!("read {method} {path}: {e}"));
            }
            Err(_) => break,
        }
    }

    let (hdr_end, sep_len) =
        find_header_end(&buf).ok_or_else(|| "incomplete HTTP response headers".to_string())?;
    let hdr_str = String::from_utf8_lossy(&buf[..hdr_end]);
    let status_line = hdr_str
        .lines()
        .next()
        .ok_or_else(|| "missing HTTP status line".to_string())?;
    let status = status_line
        .split_whitespace()
        .nth(1)
        .and_then(|code| code.parse::<u16>().ok())
        .ok_or_else(|| format!("invalid HTTP status line: {status_line}"))?;

    let is_chunked = hdr_str.lines().skip(1).any(|line| {
        line.split_once(':').is_some_and(|(k, v)| {
            k.trim().eq_ignore_ascii_case("transfer-encoding")
                && v.to_ascii_lowercase().contains("chunked")
        })
    });
    let raw_body = &buf[hdr_end + sep_len..];
    let body_bytes = if is_chunked {
        decode_chunked_body(raw_body).unwrap_or_else(|| raw_body.to_vec())
    } else {
        raw_body.to_vec()
    };
    let body = String::from_utf8_lossy(&body_bytes).into_owned();
    Ok((status, body))
}

fn http_post_json(
    addr: &str,
    host_hdr: &str,
    path: &str,
    payload: &Value,
) -> Result<(), String> {
    let encoded = serde_json::to_string(payload).map_err(|e| format!("encode body: {e}"))?;
    let (status, body) = http_request(addr, host_hdr, "POST", path, Some(&encoded))?;
    if (200..300).contains(&status) {
        return Ok(());
    }
    let detail = serde_json::from_str::<Value>(&body)
        .ok()
        .and_then(|v| v.get("error").and_then(Value::as_str).map(str::to_string))
        .unwrap_or_else(|| body.trim().to_string());
    if detail.is_empty() {
        Err(format!("HTTP {status} from {path}"))
    } else {
        Err(format!("HTTP {status}: {detail}"))
    }
}

/// Fetches a live terminal render frame from `lapis_remote.py` (`GET /api/agents/{id}/screen`).
pub fn fetch_mirrored_render_frame(id: &str) -> Option<(u64, RenderFrameDto)> {
    let addr = find_remote_addr()?;
    let result = fetch_render_frame_from_addr(&addr, &addr, id);
    if result.is_none() {
        invalidate_remote_addr_cache();
    }
    result
}

pub fn fetch_render_frame_from_addr(
    addr: &str,
    host_hdr: &str,
    id: &str,
) -> Option<(u64, RenderFrameDto)> {
    let path = format!("/api/agents/{}/screen", encode_path_segment(id));
    let (status, body) = http_request(addr, host_hdr, "GET", &path, None).ok()?;
    if status != 200 {
        return None;
    }
    parse_remote_screen_frame_json(&body)
}

/// Sends an interrupt (`Ctrl-C`) or `Escape` stop signal to a mirrored session directly over
/// its `lapis_session_service` socket first, falling back to `lapis_remote.py`.
pub fn forward_mirrored_stop(id: &str, ctrl_c: bool) -> Result<(), String> {
    if super::session_wire::has_local_session_socket(id) {
        return super::session_wire::stop_session(id, ctrl_c);
    }
    let addr = find_remote_addr()
        .ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
    let res = forward_mirrored_stop_at(&addr, id, ctrl_c);
    if res.is_err() {
        invalidate_remote_addr_cache();
    }
    res
}

fn forward_mirrored_stop_at(addr: &str, id: &str, ctrl_c: bool) -> Result<(), String> {
    let path = format!("/api/agents/{}/stop", encode_path_segment(id));
    let key = if ctrl_c { "interrupt" } else { "escape" };
    http_post_json(addr, addr, &path, &json!({ "key": key }))
}

/// Submits prompt text to a mirrored session directly via `lapis_session_service`'s local
/// Unix socket (`<id>.sock`, zero dependency on C++ `lapis --serve`), falling back to
/// `workspace-control.sock` and `lapis_remote.py` only when no local session socket exists.
pub fn forward_mirrored_submit(id: &str, text: &str) -> Result<(), String> {
    if super::session_wire::has_local_session_socket(id) {
        return super::session_wire::submit_session_prompt(id, text);
    }
    let sock_path = workspace_control_sock_path();
    if sock_path.exists()
        && forward_to_control_sock_at(&sock_path, "sendPrompt", id, Some(text)).is_ok()
    {
        return Ok(());
    }
    let addr = find_remote_addr();
    let res = forward_mirrored_submit_at(addr.as_deref(), &sock_path, id, text);
    if res.is_err() {
        invalidate_remote_addr_cache();
    }
    res
}

fn forward_mirrored_submit_at(
    addr: Option<&str>,
    sock_path: &Path,
    id: &str,
    text: &str,
) -> Result<(), String> {
    let mut remote_err = None;
    if let Some(remote_addr) = addr {
        let path = format!("/api/agents/{}/submit", encode_path_segment(id));
        match http_post_json(remote_addr, remote_addr, &path, &json!({ "text": text })) {
            Ok(()) => return Ok(()),
            Err(e) => remote_err = Some(e),
        }
    }
    match forward_to_control_sock_at(sock_path, "sendPrompt", id, Some(text)) {
        Ok(_) => Ok(()),
        Err(sock_err) => match remote_err {
            Some(re) => Err(format!("{re}; control fallback failed: {sock_err}")),
            None => Err(sock_err),
        },
    }
}

/// Forwards raw terminal input (submit on `\r`/`\n`, stop on `\x03`/`\x1b`, or draft text)
/// to a mirrored session.
#[allow(dead_code)]
pub fn forward_mirrored_input(id: &str, text: &str) -> Result<(), String> {
    let addr = find_remote_addr();
    let sock_path = workspace_control_sock_path();
    forward_mirrored_input_at(addr.as_deref(), &sock_path, id, text)
}

fn forward_mirrored_input_at(
    addr: Option<&str>,
    sock_path: &Path,
    id: &str,
    text: &str,
) -> Result<(), String> {
    if text == "\x03" {
        let remote_addr = addr.ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
        return forward_mirrored_stop_at(remote_addr, id, true);
    }
    if text == "\x1b" {
        let remote_addr = addr.ok_or_else(|| "lapis_remote endpoint unavailable".to_string())?;
        return forward_mirrored_stop_at(remote_addr, id, false);
    }
    if text.ends_with('\r') || text.ends_with('\n') {
        let trimmed = text.trim_end_matches(['\r', '\n']);
        return forward_mirrored_submit_at(addr, sock_path, id, trimmed);
    }
    if text.is_empty() {
        return Ok(());
    }
    forward_to_control_sock_at(sock_path, "draftPrompt", id, Some(text)).map(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::io::{BufRead, BufReader};
    use std::os::unix::net::UnixListener;
    use std::thread;

    #[test]
    fn fetches_screen_and_posts_stop_over_http11() {
        use std::net::TcpListener;

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap().to_string();
        let host_hdr = addr.clone();

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut request_line = String::new();
                reader.read_line(&mut request_line).unwrap();
                let mut host_ok = false;
                let mut client_ok = false;
                let mut content_len = 0usize;
                loop {
                    let mut hdr = String::new();
                    reader.read_line(&mut hdr).unwrap();
                    if hdr == "\r\n" || hdr.is_empty() {
                        break;
                    }
                    let lower = hdr.to_ascii_lowercase();
                    if lower.starts_with("host:") {
                        host_ok = true;
                    }
                    if lower.starts_with("x-lapis-client:") && lower.contains("lapis-next") {
                        client_ok = true;
                    }
                    if let Some(rest) = lower.strip_prefix("content-length:") {
                        content_len = rest.trim().parse().unwrap_or(0);
                    }
                }
                assert!(host_ok && client_ok);

                let mut writer = &stream;
                if request_line.starts_with("GET /api/agents/ag-1/screen ") {
                    let body = serde_json::json!({
                        "revision": 7,
                        "columns": 40,
                        "rows": 10,
                        "cursor": {"x": 3, "y": 1, "visible": false},
                        "applicationCursor": false,
                        "foreground": "#d9dee8",
                        "background": "#0d131d",
                        "lines": [[["ok", "#6fa6ff", null, 0, 0, 2]]]
                    })
                    .to_string();
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                } else if request_line.starts_with("POST /api/agents/ag-1/stop ") {
                    let mut body_buf = vec![0u8; content_len];
                    reader.read_exact(&mut body_buf).unwrap();
                    let parsed: Value = serde_json::from_slice(&body_buf).unwrap();
                    assert_eq!(parsed["key"], "interrupt");
                    let body = r#"{"ok":true}"#;
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                }
            }
        });

        let (rev, frame) =
            fetch_render_frame_from_addr(&addr, &host_hdr, "ag-1").expect("screen fetched");
        assert_eq!(rev, 7);
        assert_eq!(frame.cols, 40);
        assert_eq!(frame.lines[0][0].text, "ok");
        assert_eq!(frame.lines[0][0].fg, 0x006f_a6ff);

        http_post_json(
            &addr,
            &host_hdr,
            "/api/agents/ag-1/stop",
            &json!({ "key": "interrupt" }),
        )
        .expect("stop post ok");

        let _ = server.join();
    }

    #[test]
    fn submits_via_http_with_control_sock_fallback_and_routes_raw_input() {
        use std::net::TcpListener;

        assert_eq!(format_host_port("10.0.0.2", 7349), "10.0.0.2:7349");
        assert_eq!(format_host_port("10.0.0.2:8000", 7349), "10.0.0.2:8000");
        assert_eq!(format_host_port("fd00::1", 7349), "[fd00::1]:7349");

        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap().to_string();

        let http_server = thread::spawn(move || {
            for stream in listener.incoming().take(3).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut request_line = String::new();
                reader.read_line(&mut request_line).unwrap();
                let mut content_len = 0usize;
                loop {
                    let mut hdr = String::new();
                    reader.read_line(&mut hdr).unwrap();
                    if hdr == "\r\n" || hdr.is_empty() {
                        break;
                    }
                    if let Some(rest) = hdr.to_ascii_lowercase().strip_prefix("content-length:") {
                        content_len = rest.trim().parse().unwrap_or(0);
                    }
                }
                let mut body_buf = vec![0u8; content_len];
                reader.read_exact(&mut body_buf).unwrap();
                let parsed: Value = serde_json::from_slice(&body_buf).unwrap();
                let mut writer = &stream;
                if request_line.starts_with("POST /api/agents/ag-1/submit ") {
                    if parsed["text"] == "force-fallback" {
                        let body = r#"{"error":"busy"}"#;
                        write!(
                            writer,
                            "HTTP/1.1 409 Conflict\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                            body.len(),
                            body
                        )
                        .unwrap();
                    } else {
                        assert_eq!(parsed["text"], "hello");
                        let body = r#"{"ok":true}"#;
                        write!(
                            writer,
                            "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                            body.len(),
                            body
                        )
                        .unwrap();
                    }
                } else if request_line.starts_with("POST /api/agents/ag-1/stop ") {
                    assert_eq!(parsed["key"], "escape");
                    let body = r#"{"ok":true}"#;
                    write!(
                        writer,
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                        body.len(),
                        body
                    )
                    .unwrap();
                }
            }
        });

        let sock_path = std::env::temp_dir().join(format!(
            "lapis_input_fallback_test_{}.sock",
            std::process::id()
        ));
        let _ = fs::remove_file(&sock_path);
        let unix_listener = UnixListener::bind(&sock_path).unwrap();
        let unix_server = thread::spawn(move || {
            for stream in unix_listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut writer = &stream;
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let req: Value = serde_json::from_str(line.trim()).unwrap();
                assert!(req["request"] == "sendPrompt" || req["request"] == "draftPrompt");
                writeln!(writer, r#"{{"ok":true}}"#).unwrap();
            }
        });

        // 1. Submit via HTTP with stripped \r\n
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "hello\r\n").unwrap();
        // 2. Escape key routes to /stop
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "\x1b").unwrap();
        // 3. HTTP 409 falls back to workspace-control.sock sendPrompt
        forward_mirrored_submit_at(Some(&addr), &sock_path, "ag-1", "force-fallback").unwrap();
        // 4. Non-newline text routes to draftPrompt
        forward_mirrored_input_at(Some(&addr), &sock_path, "ag-1", "partial").unwrap();

        let _ = http_server.join();
        let _ = unix_server.join();
        let _ = fs::remove_file(&sock_path);
    }
}
