use super::snapshot::str_field;
use super::{home_dir, workspace_control_sock_path};
use serde_json::{Value, json};
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::time::Duration;

pub fn forward_to_lapis_control_sock(
    op: &str,
    id: &str,
    text: Option<&str>,
) -> Result<Value, String> {
    let sock_path = workspace_control_sock_path();
    forward_to_control_sock_at(&sock_path, op, id, text)
}

pub fn forward_to_control_sock_at(
    sock_path: &Path,
    op: &str,
    id: &str,
    text: Option<&str>,
) -> Result<Value, String> {
    let payload = match op {
        "focusAgent" => json!({
            "version": 1,
            "request": "focusAgent",
            "id": id,
        }),
        "draftPrompt" | "sendPrompt" => json!({
            "version": 1,
            "request": op,
            "id": id,
            "text": text.unwrap_or(""),
        }),
        other => return Err(format!("unsupported control request: {other}")),
    };
    send_control_json_at(sock_path, &payload)
}

/// Resolves a category display name or Qt Lapis category id to the matching Qt Lapis category `id`.
pub fn resolve_mirror_category_id(name_or_id: &str) -> Option<String> {
    let target = name_or_id.trim();
    if target.is_empty() {
        return None;
    }
    let ws_path = home_dir()
        .join(".lapis")
        .join("runtime")
        .join("workspace.json");
    let raw = fs::read_to_string(ws_path).ok()?;
    let root: Value = serde_json::from_str(&raw).ok()?;
    let cats = root.get("categories").and_then(Value::as_array)?;
    for cat in cats {
        let id = str_field(cat, &["id"]).unwrap_or_default();
        let name = str_field(cat, &["name"]).unwrap_or_default();
        if (!id.is_empty() && id == target)
            || (!name.is_empty() && name.eq_ignore_ascii_case(target))
        {
            return Some(if id.is_empty() { name } else { id });
        }
    }
    None
}

/// Sends any raw `version: 1` JSON object (e.g. `renameAgent`, `placeAgent`,
/// `restartAgent`, `createCategory`, `renameCategory`, `removeCategory`,
/// `placeCategory`, `closeAgent`) over `~/.lapis/runtime/workspace-control.sock`.
pub fn forward_mirrored_control(payload: Value) -> Result<Value, String> {
    let sock_path = workspace_control_sock_path();
    forward_raw_control_at(&sock_path, payload)
}

pub fn forward_raw_control_at(sock_path: &Path, mut payload: Value) -> Result<Value, String> {
    let Some(obj) = payload.as_object_mut() else {
        return Err("control payload must be a JSON object".into());
    };
    obj.entry("version").or_insert_with(|| json!(1));
    send_control_json_at(sock_path, &payload)
}

fn send_control_json_at(sock_path: &Path, payload: &Value) -> Result<Value, String> {
    let mut stream = UnixStream::connect(sock_path)
        .map_err(|e| format!("connect {}: {e}", sock_path.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));

    let encoded = serde_json::to_string(payload).map_err(|e| format!("encode request: {e}"))?;
    writeln!(stream, "{encoded}").map_err(|e| format!("write request: {e}"))?;
    stream.flush().map_err(|e| format!("flush request: {e}"))?;

    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    let n = reader
        .read_line(&mut line)
        .map_err(|e| format!("read response: {e}"))?;
    if n == 0 {
        return Err("empty response from workspace-control.sock".into());
    }

    let resp: Value =
        serde_json::from_str(line.trim()).map_err(|e| format!("parse control response: {e}"))?;
    if resp.get("ok").and_then(Value::as_bool) == Some(false) {
        let err_msg = resp
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("control request failed");
        return Err(err_msg.to_string());
    }
    Ok(resp)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;
    use std::thread;

    #[test]
    fn forwards_v1_control_requests_over_unix_socket() {
        let sock_path = std::env::temp_dir().join(format!(
            "lapis_ctrl_test_{}.sock",
            std::process::id()
        ));
        let _ = fs::remove_file(&sock_path);
        let listener = UnixListener::bind(&sock_path).unwrap();

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut writer = &stream;
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let req: Value = serde_json::from_str(line.trim()).unwrap();
                assert_eq!(req["version"], 1);
                if req["request"] == "sendPrompt" && req["id"] == "agent-1" {
                    assert_eq!(req["text"], "run tests");
                    writeln!(writer, r#"{{"ok":true,"id":"agent-1"}}"#).unwrap();
                } else {
                    writeln!(writer, r#"{{"ok":false,"error":"No such agent"}}"#).unwrap();
                }
            }
        });

        let ok = forward_to_control_sock_at(&sock_path, "sendPrompt", "agent-1", Some("run tests"))
            .expect("sendPrompt ok");
        assert_eq!(ok["ok"], true);

        let err = forward_to_control_sock_at(&sock_path, "focusAgent", "missing", None)
            .expect_err("missing agent error");
        assert_eq!(err, "No such agent");

        let _ = server.join();
        let _ = fs::remove_file(&sock_path);
    }


    #[test]
    fn forwards_raw_control_payloads_over_unix_socket() {
        let sock_path = std::env::temp_dir().join(format!(
            "lapis_raw_ctrl_test_{}.sock",
            std::process::id()
        ));
        let _ = fs::remove_file(&sock_path);
        let listener = UnixListener::bind(&sock_path).unwrap();

        let server = thread::spawn(move || {
            for stream in listener.incoming().take(2).flatten() {
                let mut reader = BufReader::new(&stream);
                let mut writer = &stream;
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                let req: Value = serde_json::from_str(line.trim()).unwrap();
                assert_eq!(req["version"], 1);
                if req["request"] == "renameAgent" {
                    assert_eq!(req["id"], "a-1");
                    assert_eq!(req["title"], "new-name");
                    writeln!(writer, r#"{{"ok":true}}"#).unwrap();
                } else {
                    writeln!(writer, r#"{{"ok":false,"error":"cannot create"}}"#).unwrap();
                }
            }
        });

        let ok = forward_raw_control_at(
            &sock_path,
            json!({ "request": "renameAgent", "id": "a-1", "title": "new-name" }),
        )
        .expect("renameAgent ok");
        assert_eq!(ok["ok"], true);

        let err = forward_raw_control_at(
            &sock_path,
            json!({ "version": 1, "request": "createCategory", "name": "" }),
        )
        .expect_err("createCategory error");
        assert_eq!(err, "cannot create");

        let _ = server.join();
        let _ = fs::remove_file(&sock_path);
    }

}
