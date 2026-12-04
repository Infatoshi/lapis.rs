pub mod transcript;

use serde::{Deserialize, Serialize};
use std::env;
use std::path::PathBuf;
pub use transcript::{
    ParsedTranscript, TranscriptItem, TranscriptKind, normalize_effort, normalize_model_display,
    parse_transcript_file,
};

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
pub struct OfferInfo {
    pub key: String,
    pub text: String,
    pub author: String,
    pub seen: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SessionInfo {
    pub id: String,
    pub title: String,
    pub category: String,
    pub category_color: String,
    pub harness: String,
    pub program: String,
    pub cwd: String,
    pub cols: u16,
    pub rows: u16,
    pub alive: bool,
    pub pid: u32,
    pub model: String,
    pub effort: String,
    pub view_mode: String,
    pub status: String,
    pub needs_me: bool,
    pub unseen: bool,
    pub judge_reason: String,
    pub conversation_path: String,
    pub remote_host: String,
    pub context_tokens: u64,
    pub context_window: u64,
    pub mirrored: bool,
    pub offer: Option<OfferInfo>,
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
    pub cursor_shape: u8,
    pub bracketed_paste: bool,
    pub app_cursor_keys: bool,
    pub scroll_total: u64,
    pub scroll_offset: u64,
    pub scroll_len: u64,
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
        category: Option<String>,
        harness: Option<String>,
        program: Option<String>,
        args: Option<Vec<String>>,
        cwd: Option<String>,
        cols: Option<u16>,
        rows: Option<u16>,
        model: Option<String>,
        effort: Option<String>,
        conversation_path: Option<String>,
        remote_host: Option<String>,
    },
    Send {
        id: String,
        text: String,
    },
    DraftPrompt {
        id: String,
        text: String,
    },
    SendPrompt {
        id: String,
        text: String,
    },
    FocusAgent {
        id: String,
    },
    Capture {
        id: String,
    },
    Render {
        id: String,
        #[serde(default)]
        since_revision: Option<u64>,
    },
    Transcript {
        id: String,
        #[serde(default)]
        max_items: Option<usize>,
    },
    SetViewMode {
        id: String,
        mode: String,
    },
    SetModel {
        id: String,
        model: String,
        effort: String,
    },
    MarkOfferSeen {
        id: String,
        key: String,
    },
    UseOffer {
        id: String,
        key: String,
        send: bool,
    },
    BrowserOpen {
        url: String,
    },
    Resize {
        id: String,
        cols: u16,
        rows: u16,
    },
    Scroll {
        id: String,
        delta: i32,
    },
    SyncMirror,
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
        focused_id: Option<String>,
        browser_url: Option<String>,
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
    Transcript {
        id: String,
        model: String,
        effort: String,
        items: Vec<TranscriptItem>,
    },
    PromptAck {
        id: String,
        sha256: String,
        sent: bool,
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
            category: Some("apps".into()),
            harness: Some("agy".into()),
            program: Some("/bin/zsh".into()),
            args: Some(vec!["-l".into()]),
            cwd: Some("/tmp".into()),
            cols: Some(100),
            rows: Some(30),
            model: Some("gemini-4-neon-high".into()),
            effort: Some("high".into()),
            conversation_path: None,
            remote_host: None,
        };
        let encoded = serde_json::to_string(&req).expect("encode");
        let decoded: DaemonRequest = serde_json::from_str(&encoded).expect("decode");
        match decoded {
            DaemonRequest::Spawn {
                title,
                harness,
                cols,
                rows,
                ..
            } => {
                assert_eq!(title.as_deref(), Some("shell"));
                assert_eq!(harness.as_deref(), Some("agy"));
                assert_eq!((cols, rows), (Some(100), Some(30)));
            }
            other => panic!("unexpected variant: {other:?}"),
        }
    }
}
