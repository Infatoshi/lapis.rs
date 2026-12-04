use lapis_core::{DaemonRequest, DaemonResponse};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::Arc;
use std::thread;

pub type Dispatcher = Arc<dyn Fn(DaemonRequest) -> DaemonResponse + Send + Sync>;

/// Lightweight embedded HTTP+JSON gateway for `LapisIOS` and remote clients
/// (replaces standalone Python `lapis_remote.py`).
pub fn spawn_gateway(
    listen_addr: String,
    token: Option<String>,
    dispatch: Dispatcher,
) -> Result<std::net::SocketAddr, String> {
    let listener =
        TcpListener::bind(&listen_addr).map_err(|e| format!("gateway bind {listen_addr}: {e}"))?;
    let bound = listener
        .local_addr()
        .map_err(|e| format!("gateway local_addr: {e}"))?;

    thread::spawn(move || {
        for incoming in listener.incoming().flatten() {
            let dispatch = Arc::clone(&dispatch);
            let token = token.clone();
            thread::spawn(move || handle_http(incoming, token.as_deref(), dispatch));
        }
    });

    Ok(bound)
}

fn handle_http(mut stream: TcpStream, token: Option<&str>, dispatch: Dispatcher) {
    let mut reader = BufReader::new(match stream.try_clone() {
        Ok(s) => s,
        Err(_) => return,
    });
    let mut req_line = String::new();
    if reader.read_line(&mut req_line).unwrap_or(0) == 0 {
        return;
    }
    let parts: Vec<&str> = req_line.split_whitespace().collect();
    if parts.len() < 2 {
        write_json(&mut stream, 400, r#"{"error":"bad request"}"#);
        return;
    }
    let method = parts[0];
    let path = parts[1];

    let mut content_len: usize = 0;
    let mut auth_header = String::new();
    loop {
        let mut h = String::new();
        if reader.read_line(&mut h).unwrap_or(0) == 0 {
            break;
        }
        let trimmed = h.trim();
        if trimmed.is_empty() {
            break;
        }
        if let Some((k, v)) = trimmed.split_once(':') {
            let kl = k.trim().to_ascii_lowercase();
            if kl == "content-length" {
                content_len = v.trim().parse().unwrap_or(0);
            } else if kl == "authorization" {
                auth_header = v.trim().to_string();
            }
        }
    }

    if let Some(expected) = token
        && !expected.is_empty()
    {
        let expected_hdr = format!("Bearer {expected}");
        if auth_header != expected_hdr {
            write_json(&mut stream, 401, r#"{"error":"unauthorized"}"#);
            return;
        }
    }

    let mut body = vec![0u8; content_len.min(1024 * 1024)];
    if !body.is_empty() {
        let _ = reader.read_exact(&mut body);
    }

    let resp = match (method, path) {
        ("GET", "/api/health") => dispatch(DaemonRequest::Ping),
        ("GET", "/api/sessions") => dispatch(DaemonRequest::List),
        ("GET", p) if p.starts_with("/api/transcript/") => {
            let id = p.trim_start_matches("/api/transcript/").to_string();
            dispatch(DaemonRequest::Transcript {
                id,
                max_items: Some(200),
            })
        }
        ("POST", p) if p.starts_with("/api/send/") => {
            let id = p.trim_start_matches("/api/send/").to_string();
            let text = serde_json::from_slice::<serde_json::Value>(&body)
                .ok()
                .and_then(|v| v.get("text").and_then(|t| t.as_str()).map(String::from))
                .unwrap_or_default();
            dispatch(DaemonRequest::SendPrompt { id, text })
        }
        ("POST", p) if p.starts_with("/api/focus/") => {
            let id = p.trim_start_matches("/api/focus/").to_string();
            dispatch(DaemonRequest::FocusAgent { id })
        }
        _ => {
            write_json(&mut stream, 404, r#"{"error":"not found"}"#);
            return;
        }
    };

    let encoded = serde_json::to_string(&resp).unwrap_or_else(|_| r#"{"error":"encode"}"#.into());
    write_json(&mut stream, 200, &encoded);
}

fn write_json(stream: &mut TcpStream, code: u16, body: &str) {
    let reason = match code {
        200 => "OK",
        400 => "Bad Request",
        401 => "Unauthorized",
        404 => "Not Found",
        _ => "Error",
    };
    let header = format!(
        "HTTP/1.1 {code} {reason}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    let _ = stream.write_all(body.as_bytes());
    let _ = stream.flush();
}
