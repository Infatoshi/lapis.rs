use lapis_core::{DaemonRequest, DaemonResponse, LapisConfigDto};
use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::thread;

pub type Dispatcher = Arc<dyn Fn(DaemonRequest) -> DaemonResponse + Send + Sync>;

const INDEX_HTML: &str = include_str!("../web/index.html");
const APP_CSS: &str = include_str!("../web/app.css");
const APP_JS: &str = include_str!("../web/app.js");

const MAX_REQUEST_BODY_BYTES: usize = 4 * 1024 * 1024;
const MAX_MEDIA_FILE_BYTES: u64 = 32 * 1024 * 1024;

/// Lightweight embedded HTTP+JSON gateway + embedded Web Desktop UI for `lapisd`.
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
    let raw_target = parts[1];
    let (path, query_str) = raw_target.split_once('?').unwrap_or((raw_target, ""));
    let query = parse_query(query_str);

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

    if method == "OPTIONS" {
        write_bytes(&mut stream, 204, "text/plain; charset=utf-8", b"");
        return;
    }

    // Serve static embedded web UI without token gate.
    if method == "GET" {
        match path {
            "/" | "/index.html" => {
                write_bytes(
                    &mut stream,
                    200,
                    "text/html; charset=utf-8",
                    INDEX_HTML.as_bytes(),
                );
                return;
            }
            "/app.css" => {
                write_bytes(
                    &mut stream,
                    200,
                    "text/css; charset=utf-8",
                    APP_CSS.as_bytes(),
                );
                return;
            }
            "/app.js" => {
                write_bytes(
                    &mut stream,
                    200,
                    "application/javascript; charset=utf-8",
                    APP_JS.as_bytes(),
                );
                return;
            }
            _ => {}
        }
    }

    if let Some(expected) = token
        && !expected.is_empty()
    {
        let expected_hdr = format!("Bearer {expected}");
        let query_ok = query.get("token").is_some_and(|t| t == expected);
        if auth_header != expected_hdr && !query_ok {
            write_json(&mut stream, 401, r#"{"error":"unauthorized"}"#);
            return;
        }
    }

    if content_len > MAX_REQUEST_BODY_BYTES {
        write_json(&mut stream, 413, r#"{"error":"payload too large"}"#);
        return;
    }

    let mut body = vec![0u8; content_len];
    if !body.is_empty() && reader.read_exact(&mut body).is_err() {
        write_json(&mut stream, 400, r#"{"error":"incomplete body"}"#);
        return;
    }

    if method == "GET" && path == "/api/media" {
        handle_media(&mut stream, query.get("path").map(String::as_str));
        return;
    }

    if method == "GET" && path == "/api/file" {
        handle_file_preview(&mut stream, query.get("path").map(String::as_str));
        return;
    }

    if method == "POST" && path == "/api/upload" {
        handle_upload(&mut stream, query.get("name").map(String::as_str), &body);
        return;
    }

    let resp = match (method, path) {
        ("GET", "/api/health") => dispatch(DaemonRequest::Ping),
        ("GET", "/api/sessions") => dispatch(DaemonRequest::List),
        ("GET", p) if p.starts_with("/api/transcript/") => {
            let id = percent_decode(p.trim_start_matches("/api/transcript/"), false);
            let max_items = query
                .get("max_items")
                .and_then(|s| s.parse::<usize>().ok())
                .or(Some(240));
            dispatch(DaemonRequest::Transcript { id, max_items })
        }
        ("GET", p) if p.starts_with("/api/render/") => {
            let id = percent_decode(p.trim_start_matches("/api/render/"), false);
            let since_revision = query
                .get("since")
                .or_else(|| query.get("since_revision"))
                .and_then(|s| s.parse::<u64>().ok());
            dispatch(DaemonRequest::Render { id, since_revision })
        }
        ("GET", "/api/conversations") => {
            let q = query
                .get("q")
                .or_else(|| query.get("query"))
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let limit = query
                .get("limit")
                .and_then(|s| s.parse::<usize>().ok())
                .or(Some(80));
            dispatch(DaemonRequest::ListConversations { query: q, limit })
        }
        ("GET", "/api/tools") => {
            let force = query
                .get("force")
                .is_some_and(|v| v == "1" || v.eq_ignore_ascii_case("true"));
            dispatch(DaemonRequest::ProbeTools { force })
        }
        ("GET", "/api/harnesses") => dispatch(DaemonRequest::ListHarnessModels),
        ("GET", "/api/slash") => {
            let harness = query.get("harness").cloned().unwrap_or_default();
            let cwd = query.get("cwd").cloned().unwrap_or_default();
            dispatch(DaemonRequest::ListSlashCommands { harness, cwd })
        }
        ("GET", "/api/usage") => dispatch(DaemonRequest::GetUsage),
        ("GET", "/api/search") => {
            let q = query
                .get("q")
                .or_else(|| query.get("query"))
                .cloned()
                .unwrap_or_default();
            dispatch(DaemonRequest::SearchSessions { query: q })
        }
        ("GET", "/api/config") => dispatch(DaemonRequest::GetConfig),
        ("POST", "/api/config") => match serde_json::from_slice::<LapisConfigDto>(&body) {
            Ok(config) => dispatch(DaemonRequest::UpdateConfig { config }),
            Err(err) => {
                let msg = serde_json::json!({ "error": format!("invalid config JSON: {err}") });
                write_json(&mut stream, 400, &msg.to_string());
                return;
            }
        },
        ("POST", "/api/rpc") => match serde_json::from_slice::<DaemonRequest>(&body) {
            Ok(req) => dispatch(req),
            Err(err) => {
                let msg = serde_json::json!({ "error": format!("invalid RPC JSON: {err}") });
                write_json(&mut stream, 400, &msg.to_string());
                return;
            }
        },
        ("POST", p) if p.starts_with("/api/send/") => {
            let id = percent_decode(p.trim_start_matches("/api/send/"), false);
            let text = serde_json::from_slice::<serde_json::Value>(&body)
                .ok()
                .and_then(|v| v.get("text").and_then(|t| t.as_str()).map(String::from))
                .unwrap_or_default();
            dispatch(DaemonRequest::SendPrompt { id, text })
        }
        ("POST", p) if p.starts_with("/api/focus/") => {
            let id = percent_decode(p.trim_start_matches("/api/focus/"), false);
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

fn handle_media(stream: &mut TcpStream, raw_path: Option<&str>) {
    let Some(raw) = raw_path.map(str::trim).filter(|s| !s.is_empty()) else {
        write_json(stream, 400, r#"{"error":"missing path parameter"}"#);
        return;
    };
    if raw.contains('\0') {
        write_json(stream, 400, r#"{"error":"invalid path"}"#);
        return;
    }

    let expanded = expand_tilde(raw);
    let Some(content_type) = media_content_type(&expanded) else {
        write_json(stream, 403, r#"{"error":"unsupported media extension"}"#);
        return;
    };

    let Ok(meta) = fs::metadata(&expanded) else {
        write_json(stream, 404, r#"{"error":"file not found"}"#);
        return;
    };
    if !meta.is_file() {
        write_json(stream, 400, r#"{"error":"not a regular file"}"#);
        return;
    }
    if meta.len() > MAX_MEDIA_FILE_BYTES {
        write_json(stream, 413, r#"{"error":"media file exceeds 32 MiB limit"}"#);
        return;
    }

    match fs::read(&expanded) {
        Ok(bytes) => write_bytes(stream, 200, content_type, &bytes),
        Err(err) => {
            let msg = serde_json::json!({ "error": format!("read failed: {err}") });
            write_json(stream, 500, &msg.to_string());
        }
    }
}

fn handle_upload(stream: &mut TcpStream, raw_name: Option<&str>, body: &[u8]) {
    if body.is_empty() {
        write_json(stream, 400, r#"{"error":"empty upload body"}"#);
        return;
    }
    let clean_base: String = raw_name
        .unwrap_or("attachment.bin")
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or("attachment.bin")
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_') {
                c
            } else {
                '_'
            }
        })
        .collect();
    let final_name = if clean_base.is_empty() || clean_base.starts_with('.') {
        format!("upload-{}.bin", uuid::Uuid::new_v4())
    } else {
        format!("{}-{}", uuid::Uuid::new_v4(), clean_base)
    };
    let dir = lapis_core::runtime_dir().join("uploads");
    if let Err(err) = fs::create_dir_all(&dir) {
        let msg = serde_json::json!({ "error": format!("create upload dir failed: {err}") });
        write_json(stream, 500, &msg.to_string());
        return;
    }
    let out_path = dir.join(final_name);
    if let Err(err) = fs::write(&out_path, body) {
        let msg = serde_json::json!({ "error": format!("write upload failed: {err}") });
        write_json(stream, 500, &msg.to_string());
        return;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&out_path, fs::Permissions::from_mode(0o600));
    }
    let resp = serde_json::json!({ "path": out_path.to_string_lossy() });
    write_json(stream, 200, &resp.to_string());
}

fn handle_file_preview(stream: &mut TcpStream, raw_path: Option<&str>) {
    let Some(raw) = raw_path.map(str::trim).filter(|s| !s.is_empty()) else {
        write_json(stream, 400, r#"{"error":"missing path parameter"}"#);
        return;
    };
    if raw.contains('\0') {
        write_json(stream, 400, r#"{"error":"invalid path"}"#);
        return;
    }
    let clean = raw
        .strip_prefix("file://")
        .unwrap_or(raw)
        .split('#')
        .next()
        .unwrap_or(raw);
    let expanded = expand_tilde(clean);
    let Ok(meta) = fs::metadata(&expanded) else {
        write_json(stream, 404, r#"{"error":"file not found"}"#);
        return;
    };
    if !meta.is_file() {
        write_json(stream, 400, r#"{"error":"not a regular file"}"#);
        return;
    }

    let ext = expanded
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    let is_media = matches!(
        ext.as_str(),
        "png" | "jpg" | "jpeg" | "webp" | "gif" | "svg" | "mp3" | "wav" | "m4a" | "aac" | "ogg" | "mp4" | "mov" | "webm" | "pdf"
    );
    let name = expanded
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("file")
        .to_string();

    if is_media {
        let resp = serde_json::json!({
            "path": expanded.to_string_lossy(),
            "name": name,
            "ext": ext,
            "size": meta.len(),
            "isMedia": true,
            "isBinary": ext == "pdf",
            "lineCount": 0,
            "content": "",
        });
        write_json(stream, 200, &resp.to_string());
        return;
    }

    let max_preview: usize = 512 * 1024;
    let Ok(f) = fs::File::open(&expanded) else {
        write_json(stream, 500, r#"{"error":"failed to open file"}"#);
        return;
    };
    let mut buf = Vec::with_capacity((meta.len() as usize).min(max_preview));
    if Read::take(f, max_preview as u64).read_to_end(&mut buf).is_err() {
        write_json(stream, 500, r#"{"error":"failed to read file"}"#);
        return;
    }
    let is_binary = buf.iter().take(4096).any(|&b| b == 0);
    let content = if is_binary {
        String::new()
    } else {
        String::from_utf8_lossy(&buf).into_owned()
    };
    let line_count = if content.is_empty() {
        0
    } else {
        content.lines().count()
    };
    let resp = serde_json::json!({
        "path": expanded.to_string_lossy(),
        "name": name,
        "ext": ext,
        "size": meta.len(),
        "truncated": meta.len() > max_preview as u64,
        "isMedia": false,
        "isBinary": is_binary,
        "lineCount": line_count,
        "content": content,
    });
    write_json(stream, 200, &resp.to_string());
}

fn expand_tilde(raw: &str) -> PathBuf {
    if raw == "~"
        && let Some(home) = env::var_os("HOME")
    {
        return PathBuf::from(home);
    }
    if let Some(rest) = raw.strip_prefix("~/")
        && let Some(home) = env::var_os("HOME")
    {
        return PathBuf::from(home).join(rest);
    }
    PathBuf::from(raw)
}

fn media_content_type(path: &Path) -> Option<&'static str> {
    let ext = path.extension()?.to_str()?.to_ascii_lowercase();
    match ext.as_str() {
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "webp" => Some("image/webp"),
        "gif" => Some("image/gif"),
        "svg" => Some("image/svg+xml"),
        "mp3" => Some("audio/mpeg"),
        "wav" => Some("audio/wav"),
        "m4a" => Some("audio/mp4"),
        "aac" => Some("audio/aac"),
        "ogg" => Some("audio/ogg"),
        "mp4" => Some("video/mp4"),
        "mov" => Some("video/quicktime"),
        "webm" => Some("video/webm"),
        "pdf" => Some("application/pdf"),
        "txt" | "log" | "diff" | "patch" | "rs" | "py" | "swift" | "js" | "jsx" | "ts"
        | "tsx" | "json" | "toml" | "yaml" | "yml" | "css" | "html" | "sh" | "zsh" | "bash"
        | "c" | "h" | "cpp" | "hpp" | "sql" | "xml" | "lock" | "ini" | "cfg" => {
            Some("text/plain; charset=utf-8")
        }
        "md" => Some("text/markdown; charset=utf-8"),
        _ => None,
    }
}

fn parse_query(query: &str) -> HashMap<String, String> {
    let mut map = HashMap::new();
    if query.is_empty() {
        return map;
    }
    for pair in query.split('&') {
        if pair.is_empty() {
            continue;
        }
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        let dk = percent_decode(k, true);
        let plus_as_space = dk != "path";
        let dv = percent_decode(v, plus_as_space);
        map.insert(dk, dv);
    }
    map
}

fn percent_decode(input: &str, plus_as_space: bool) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let (Some(hi), Some(lo)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2]))
        {
            out.push((hi << 4) | lo);
            i += 3;
            continue;
        }
        if plus_as_space && bytes[i] == b'+' {
            out.push(b' ');
        } else {
            out.push(bytes[i]);
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

fn status_reason(code: u16) -> &'static str {
    match code {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        413 => "Payload Too Large",
        500 => "Internal Server Error",
        _ => "Error",
    }
}

fn write_json(stream: &mut TcpStream, code: u16, body: &str) {
    write_bytes(stream, code, "application/json; charset=utf-8", body.as_bytes());
}

fn write_bytes(stream: &mut TcpStream, code: u16, content_type: &str, body: &[u8]) {
    let reason = status_reason(code);
    let header = format!(
        "HTTP/1.1 {code} {reason}\r\nContent-Type: {content_type}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(header.as_bytes());
    if !body.is_empty() {
        let _ = stream.write_all(body);
    }
    let _ = stream.flush();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    fn http_raw(addr: std::net::SocketAddr, req: &str) -> String {
        let mut s = TcpStream::connect(addr).expect("connect");
        s.write_all(req.as_bytes()).expect("write");
        let mut buf = Vec::new();
        s.read_to_end(&mut buf).expect("read");
        String::from_utf8_lossy(&buf).into_owned()
    }

    #[test]
    fn serves_embedded_ui_without_auth_and_protects_api() {
        let last_req: Arc<Mutex<Option<DaemonRequest>>> = Arc::new(Mutex::new(None));
        let cap = Arc::clone(&last_req);
        let dispatch: Dispatcher = Arc::new(move |req| {
            *cap.lock().unwrap() = Some(req.clone());
            match req {
                DaemonRequest::Ping => DaemonResponse::Pong {
                    version: 1,
                    pid: 42,
                    sessions: 1,
                },
                DaemonRequest::Render { id, since_revision } => DaemonResponse::Rendered {
                    id,
                    revision: since_revision.unwrap_or(0) + 1,
                    unchanged: false,
                    alive: true,
                    frame: None,
                },
                DaemonRequest::ListConversations { query, limit } => {
                    assert_eq!(query.as_deref(), Some("hello world"));
                    assert_eq!(limit, Some(80));
                    DaemonResponse::Conversations {
                        items: vec![],
                        hot_folders: vec![],
                    }
                }
                _ => DaemonResponse::Ok {
                    message: "ok".into(),
                },
            }
        });

        let addr = spawn_gateway("127.0.0.1:0".into(), Some("tok123".into()), dispatch)
            .expect("spawn gateway");

        // Static UI routes bypass token gate
        let html = http_raw(addr, "GET / HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(html.starts_with("HTTP/1.1 200 OK"));
        assert!(html.contains("text/html; charset=utf-8"));
        assert!(html.contains("<title>Lapis</title>"));

        let css = http_raw(addr, "GET /app.css HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(css.starts_with("HTTP/1.1 200 OK"));
        assert!(css.contains("text/css; charset=utf-8"));

        let js = http_raw(addr, "GET /app.js HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(js.starts_with("HTTP/1.1 200 OK"));
        assert!(js.contains("application/javascript; charset=utf-8"));

        // API route rejects unauthenticated requests
        let unauth = http_raw(addr, "GET /api/health HTTP/1.1\r\nHost: localhost\r\n\r\n");
        assert!(unauth.starts_with("HTTP/1.1 401 Unauthorized"));

        // Query token auth works
        let q_auth = http_raw(
            addr,
            "GET /api/render/abc?since=7&token=tok123 HTTP/1.1\r\nHost: localhost\r\n\r\n",
        );
        assert!(q_auth.starts_with("HTTP/1.1 200 OK"));
        assert!(q_auth.contains(r#""revision":8"#));

        // Conversations query decoding works
        let convs = http_raw(
            addr,
            "GET /api/conversations?q=hello%20world HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer tok123\r\n\r\n",
        );
        assert!(convs.starts_with("HTTP/1.1 200 OK"));

        // RPC POST works
        let body = r#"{"op":"ping"}"#;
        let rpc_req = format!(
            "POST /api/rpc HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer tok123\r\nContent-Length: {}\r\n\r\n{}",
            body.len(),
            body
        );
        let rpc_resp = http_raw(addr, &rpc_req);
        assert!(rpc_resp.starts_with("HTTP/1.1 200 OK"));
        assert!(rpc_resp.contains(r#""pid":42"#));
    }

    #[test]
    fn serves_allowed_media_and_rejects_disallowed_extensions() {
        let dir = env::temp_dir().join(format!("lapis-gw-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let png_path = dir.join("sample.png");
        fs::write(&png_path, b"\x89PNG\r\n\x1a\n").unwrap();
        let bad_path = dir.join("secret.exe");
        fs::write(&bad_path, b"nope").unwrap();

        let dispatch: Dispatcher = Arc::new(|_| DaemonResponse::Ok {
            message: "ok".into(),
        });
        let addr = spawn_gateway("127.0.0.1:0".into(), None, dispatch).expect("spawn");

        let ok = http_raw(
            addr,
            &format!(
                "GET /api/media?path={} HTTP/1.1\r\nHost: localhost\r\n\r\n",
                png_path.display()
            ),
        );
        assert!(ok.starts_with("HTTP/1.1 200 OK"));
        assert!(ok.contains("Content-Type: image/png"));

        let bad = http_raw(
            addr,
            &format!(
                "GET /api/media?path={} HTTP/1.1\r\nHost: localhost\r\n\r\n",
                bad_path.display()
            ),
        );
        assert!(bad.starts_with("HTTP/1.1 403 Forbidden"));

        let payload = b"png-bytes";
        let up_req = format!(
            "POST /api/upload?name=../../evil%20shot.png HTTP/1.1\r\nHost: localhost\r\nContent-Length: {}\r\n\r\n{}",
            payload.len(),
            String::from_utf8_lossy(payload)
        );
        let up_resp = http_raw(addr, &up_req);
        assert!(up_resp.starts_with("HTTP/1.1 200 OK"), "got: {up_resp}");
        let json_body = up_resp.split("\r\n\r\n").nth(1).unwrap_or("");
        let parsed: serde_json::Value = serde_json::from_str(json_body).expect("upload json");
        let saved_path = parsed["path"].as_str().expect("uploaded path");
        assert!(saved_path.ends_with("-evil_shot.png"), "got: {saved_path}");
        assert_eq!(fs::read(saved_path).unwrap(), payload);
        let _ = fs::remove_file(saved_path);

        let rs_path = dir.join("demo.rs");
        fs::write(&rs_path, "fn main() {\n    println!(\"hi\");\n}\n").unwrap();
        let file_resp = http_raw(
            addr,
            &format!(
                "GET /api/file?path=file://{}%23L2 HTTP/1.1\r\nHost: localhost\r\n\r\n",
                rs_path.display()
            ),
        );
        assert!(file_resp.starts_with("HTTP/1.1 200 OK"), "got: {file_resp}");
        let file_json: serde_json::Value =
            serde_json::from_str(file_resp.split("\r\n\r\n").nth(1).unwrap_or(""))
                .expect("file json");
        assert_eq!(file_json["ext"], "rs");
        assert_eq!(file_json["lineCount"], 3);
        assert!(
            file_json["content"]
                .as_str()
                .unwrap_or("")
                .contains("println!")
        );

        let _ = fs::remove_dir_all(&dir);
    }
}
