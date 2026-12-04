use serde::{Deserialize, Serialize};
use std::env;
use std::path::PathBuf;

pub const PROTOCOL_VERSION: u32 = 1;

/// Isolated runtime root (`~/.lapis-next` by default, override via `LAPIS_NEXT_HOME`)
/// so `lapis-swift` never collides with live `~/.lapis` sessions during bring-up.
pub fn runtime_dir() -> PathBuf {
    if let Some(custom) = env::var_os("LAPIS_NEXT_HOME") {
        return PathBuf::from(custom).join("runtime");
    }
    let home = env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    home.join(".lapis-next").join("runtime")
}

pub fn default_socket_path() -> PathBuf {
    runtime_dir().join("lapisd.sock")
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SessionInfo {
    pub id: String,
    pub title: String,
    pub program: String,
    pub cwd: String,
    pub cols: u16,
    pub rows: u16,
    pub alive: bool,
    pub pid: u32,
    pub model: String,
    pub effort: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct StyledRunDto {
    pub text: String,
    pub fg: u32,
    pub bg: u32,
    pub flags: u8,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct RenderFrameDto {
    pub cols: u16,
    pub rows: u16,
    pub cursor_col: u16,
    pub cursor_row: u16,
    pub cursor_visible: bool,
    pub default_fg: u32,
    pub default_bg: u32,
    pub lines: Vec<Vec<StyledRunDto>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
pub enum DaemonRequest {
    Ping,
    List,
    Spawn {
        title: Option<String>,
        program: Option<String>,
        args: Option<Vec<String>>,
        cwd: Option<String>,
        cols: Option<u16>,
        rows: Option<u16>,
    },
    Send {
        id: String,
        text: String,
    },
    Capture {
        id: String,
    },
    Render {
        id: String,
        #[serde(default)]
        since_revision: Option<u64>,
    },
    Resize {
        id: String,
        cols: u16,
        rows: u16,
    },
    Kill {
        id: String,
    },
    Shutdown,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum DaemonResponse {
    Pong {
        version: u32,
        pid: u32,
        sessions: usize,
    },
    Sessions {
        sessions: Vec<SessionInfo>,
    },
    Spawned {
        session: SessionInfo,
    },
    Captured {
        id: String,
        text: String,
        alive: bool,
    },
    Rendered {
        id: String,
        revision: u64,
        unchanged: bool,
        alive: bool,
        frame: Option<RenderFrameDto>,
    },
    Ok {
        message: String,
    },
    Error {
        error: String,
    },
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_protocol_json() {
        let req = DaemonRequest::Spawn {
            title: Some("shell".into()),
            program: Some("/bin/zsh".into()),
            args: Some(vec!["-l".into()]),
            cwd: Some("/tmp".into()),
            cols: Some(100),
            rows: Some(30),
        };
        let encoded = serde_json::to_string(&req).expect("encode");
        let decoded: DaemonRequest = serde_json::from_str(&encoded).expect("decode");
        match decoded {
            DaemonRequest::Spawn { title, cols, rows, .. } => {
                assert_eq!(title.as_deref(), Some("shell"));
                assert_eq!((cols, rows), (Some(100), Some(30)));
            }
            other => panic!("unexpected variant: {other:?}"),
        }
    }
}
