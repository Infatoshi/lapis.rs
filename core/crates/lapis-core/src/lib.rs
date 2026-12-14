pub mod transcript;

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::env;
use std::path::PathBuf;
pub use transcript::{
    ParsedTranscript, RunningTaskDto, TranscriptItem, TranscriptKind, detect_terminal_error,
    extract_live_stream_reply, normalize_effort, normalize_model_display, parse_transcript_file,
};

pub const PROTOCOL_VERSION: u32 = 1;

/// Isolated runtime root (`~/.lapis-next` by default, override via `LAPIS_NEXT_HOME`)
/// so `lapis.rs` never collides with live `~/.lapis` sessions during bring-up.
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
pub struct AttentionRequestDto {
    pub id: String,
    pub summary: String,
    #[serde(default)]
    pub command: String,
    #[serde(default)]
    pub cwd: String,
    #[serde(default)]
    pub reason: String,
    #[serde(default)]
    pub options: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct CategoryMetaDto {
    pub name: String,
    pub color: String,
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
    #[serde(default)]
    pub attention_requests: Vec<AttentionRequestDto>,
    #[serde(default)]
    pub turn_started_at_ms: u64,
    #[serde(default)]
    pub queue_mode: String,
    #[serde(default)]
    pub preview: String,
}

impl SessionInfo {
    pub fn is_working(&self) -> bool {
        self.status == "working"
    }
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

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ConversationSummaryDto {
    pub id: String,
    pub harness: String,
    pub title: String,
    pub cwd: String,
    pub path: String,
    pub updated_at_ms: u64,
    pub model: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ToolStatusDto {
    pub id: String,
    pub label: String,
    pub state: String, // "working" | "missing" | "failed" | "timeout" | "unknown"
    pub command: String,
    pub detail: String,
    pub checked_at_ms: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct HarnessModelEntryDto {
    pub id: String,
    pub label: String,
    pub efforts: Vec<String>,
    pub default_effort: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct HarnessCatalogDto {
    pub id: String,
    pub label: String,
    pub installed: bool,
    pub models: Vec<HarnessModelEntryDto>,
    pub modes: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SlashCommandDto {
    pub name: String,
    pub description: String,
    pub source: String, // "builtin" | "project" | "global"
    pub opens_terminal: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct DailyUsageDto {
    pub date: String,
    pub tokens: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ModelUsageDto {
    pub model: String,
    pub tokens: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ProviderUsageDto {
    pub provider: String,
    pub today_tokens: u64,
    pub month_tokens: u64,
    pub sessions_count: u32,
    pub top_models: Vec<ModelUsageDto>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct UsageSummaryDto {
    pub today_tokens: u64,
    pub month_tokens: u64,
    pub daily: Vec<DailyUsageDto>,
    pub providers: Vec<ProviderUsageDto>,
    pub updated_at_ms: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SearchHitDto {
    pub session_id: String,
    pub title: String,
    pub category: String,
    pub harness: String,
    pub cwd: String,
    pub snippet: String,
    pub match_source: String, // "meta" | "transcript" | "terminal"
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct LapisConfigDto {
    pub window_theme: String,
    pub visual_theme: String,
    pub dark_visual_theme: String,
    pub light_visual_theme: String,
    pub appearance: String, // "system" | "dark" | "light"
    pub density: String,    // "comfortable" | "compact" | "minimal"
    pub sidebar_visible: bool,
    pub sidebar_width: u16,
    pub previews_visible: bool,
    pub reading_font: String,
    pub code_font: String,
    pub reading_size: u16,
    pub reading_width: u16,
    pub visual_all: bool,
    pub terminal_font_family: String,
    pub terminal_font_size: u16,
    pub scroll_to_bottom_on_typing: bool,
    pub editor: String,
    pub alert_sound: bool,
    pub finish_sound: bool,
    pub notify: bool,
    pub keep_awake: bool,
    pub guess_next_prompt: bool,
    pub default_harness: String,
    pub default_mode: String,
    pub default_folder: String,
    pub overdue_hours: u16,
    pub config_path: String,
    #[serde(default)]
    pub category_colors: HashMap<String, String>,
}

impl Default for LapisConfigDto {
    fn default() -> Self {
        Self {
            window_theme: "lapis".into(),
            visual_theme: "claude".into(),
            dark_visual_theme: "claude".into(),
            light_visual_theme: "claude-light".into(),
            appearance: "dark".into(),
            density: "comfortable".into(),
            sidebar_visible: true,
            sidebar_width: 268,
            previews_visible: false,
            reading_font: "system".into(),
            code_font: "system".into(),
            reading_size: 15,
            reading_width: 74,
            visual_all: true,
            terminal_font_family: "SF Mono".into(),
            terminal_font_size: 14,
            scroll_to_bottom_on_typing: true,
            editor: "Visual Studio Code".into(),
            alert_sound: false,
            finish_sound: false,
            notify: false,
            keep_awake: true,
            guess_next_prompt: true,
            default_harness: "agy".into(),
            default_mode: "full".into(),
            default_folder: String::new(),
            overdue_hours: 12,
            config_path: String::new(),
            category_colors: HashMap::new(),
        }
    }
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
        #[serde(default)]
        mode: Option<String>,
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
    SendNow {
        id: String,
        text: String,
    },
    Interrupt {
        id: String,
    },
    FocusAgent {
        id: String,
    },
    MarkAllSeen,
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
    CreateCategory {
        name: String,
        #[serde(default)]
        color: Option<String>,
    },
    RenameCategory {
        old_name: String,
        new_name: String,
    },
    SetCategoryColor {
        name: String,
        color: String,
    },
    RemoveCategory {
        name: String,
    },
    ReorderCategory {
        name: String,
        index: usize,
    },
    RenameSession {
        id: String,
        title: String,
    },
    MoveSession {
        id: String,
        category: String,
        #[serde(default)]
        index: Option<usize>,
    },
    RestartSession {
        id: String,
    },
    ReopenClosed,
    SwitchHarness {
        id: String,
        harness: String,
        #[serde(default)]
        model: Option<String>,
        #[serde(default)]
        effort: Option<String>,
        #[serde(default)]
        carry_context: bool,
    },
    ListConversations {
        #[serde(default)]
        query: Option<String>,
        #[serde(default)]
        limit: Option<usize>,
    },
    ResumeConversation {
        harness: String,
        conversation_id: String,
        conversation_path: String,
        cwd: String,
        title: String,
        #[serde(default)]
        category: Option<String>,
    },
    ProbeTools {
        #[serde(default)]
        force: bool,
    },
    ListHarnessModels,
    ListSlashCommands {
        harness: String,
        cwd: String,
    },
    GetUsage,
    SearchSessions {
        query: String,
    },
    GetConfig,
    PatchConfig {
        changes: serde_json::Map<String, serde_json::Value>,
    },
    UpdateConfig {
        config: LapisConfigDto,
    },
    PlayChime {
        kind: String,
    },
    OpenSideTerminal {
        #[serde(default)]
        remote_host: Option<String>,
        #[serde(default)]
        cwd: Option<String>,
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
        #[serde(default)]
        categories: Vec<CategoryMetaDto>,
        focused_id: Option<String>,
        browser_url: Option<String>,
        #[serde(default)]
        closed_count: usize,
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
        #[serde(default)]
        total_items: usize,
        #[serde(default)]
        running_tasks: Vec<RunningTaskDto>,
        #[serde(default)]
        terminal_error: String,
        #[serde(default)]
        live_thought: String,
        #[serde(default)]
        live_reply: String,
        #[serde(default)]
        work_started_at_ms: u64,
        #[serde(default)]
        active_step_count: u32,
        #[serde(default)]
        queue_mode: String,
    },
    PromptAck {
        id: String,
        sha256: String,
        sent: bool,
    },
    Conversations {
        items: Vec<ConversationSummaryDto>,
        #[serde(default)]
        hot_folders: Vec<String>,
    },
    ToolStatuses {
        tools: Vec<ToolStatusDto>,
    },
    HarnessModels {
        harnesses: Vec<HarnessCatalogDto>,
        ssh_hosts: Vec<String>,
    },
    SlashCommands {
        commands: Vec<SlashCommandDto>,
    },
    Usage {
        summary: UsageSummaryDto,
    },
    SearchResults {
        hits: Vec<SearchHitDto>,
    },
    Config {
        config: LapisConfigDto,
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
            mode: Some("edits".into()),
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
