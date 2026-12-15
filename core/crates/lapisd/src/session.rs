use crate::context_meter::window_for_model;
use crate::mirror::MirroredSession;
use crate::pty::PtySession;
use crate::transcript_locator;
use lapis_core::{AttentionRequestDto, OfferInfo, SessionInfo};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SavedSession {
    pub(crate) id: String,
    pub(crate) title: String,
    pub(crate) category: String,
    pub(crate) harness: String,
    pub(crate) program: String,
    pub(crate) cwd: String,
    pub(crate) cols: u16,
    pub(crate) rows: u16,
    pub(crate) model: String,
    pub(crate) effort: String,
    pub(crate) view_mode: String,
    pub(crate) conversation_path: String,
    pub(crate) remote_host: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct PersistedState {
    pub(crate) version: u32,
    pub(crate) sessions: Vec<SavedSession>,
    #[serde(default)]
    pub(crate) acknowledged_at_ms: HashMap<String, u64>,
    #[serde(default)]
    pub(crate) dismissed_mirrors: HashSet<String>,
    #[serde(default)]
    pub(crate) focused_id: Option<String>,
}

#[derive(Debug, Clone)]
pub(crate) struct ClosedAgentSpec {
    pub(crate) title: String,
    pub(crate) category: String,
    pub(crate) harness: String,
    pub(crate) program: String,
    pub(crate) args: Vec<String>,
    pub(crate) cwd: String,
    pub(crate) model: String,
    pub(crate) effort: String,
    pub(crate) conversation_path: String,
    pub(crate) remote_host: String,
}

pub(crate) struct SessionRecord {
    pub(crate) id: String,
    pub(crate) title: String,
    pub(crate) program: String,
    pub(crate) args: Vec<String>,
    pub(crate) cwd: String,
    pub(crate) pty: Option<PtySession>,
    pub(crate) mirrored: bool,
    pub(crate) category: String,
    pub(crate) category_color: String,
    pub(crate) harness: String,
    pub(crate) model: String,
    pub(crate) effort: String,
    pub(crate) view_mode: String,
    pub(crate) status: String,
    pub(crate) needs_me: bool,
    pub(crate) unseen: bool,
    pub(crate) judge_reason: String,
    pub(crate) conversation_path: String,
    pub(crate) remote_host: String,
    pub(crate) context_tokens: u64,
    pub(crate) context_window: u64,
    pub(crate) offer: Option<OfferInfo>,
    pub(crate) attention_requests: Vec<AttentionRequestDto>,
    pub(crate) turn_started_at_ms: u64,
    pub(crate) spawned_at_ms: u64,
    pub(crate) mirror_signal_ms: u64,
    pub(crate) queue_mode: String,
    pub(crate) draft_text: String,
    pub(crate) mirror_tty_buf: String,
    pub(crate) mirror_scroll_offset: u64,
    pub(crate) mirror_max_scroll: u64,
    pub(crate) mirror_accepts_wheel: bool,
    pub(crate) model_override: Option<(String, String, u64)>,
    pub(crate) suppressed_offer_key: Option<String>,
}

impl SessionRecord {
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn from_pty(
        pty: PtySession,
        args: Vec<String>,
        category: String,
        category_color: String,
        harness: String,
        model: String,
        effort: String,
        view_mode: String,
        conversation_path: String,
        remote_host: String,
    ) -> Self {
        let id = pty.id.clone();
        let title = pty.title.clone();
        let program = pty.program.clone();
        let cwd = pty.cwd.clone();
        let context_window = window_for_model(&model, &model);
        let queue_mode = default_queue_mode(&harness);
        Self {
            id,
            title,
            program,
            args,
            cwd,
            pty: Some(pty),
            mirrored: false,
            category,
            category_color,
            harness,
            model,
            effort,
            view_mode,
            status: "idle".into(),
            needs_me: false,
            unseen: false,
            judge_reason: String::new(),
            conversation_path,
            remote_host,
            context_tokens: 0,
            context_window,
            offer: None,
            attention_requests: Vec::new(),
            turn_started_at_ms: 0,
            spawned_at_ms: now_ms(),
            mirror_signal_ms: 0,
            queue_mode,
            draft_text: String::new(),
            mirror_tty_buf: String::new(),
            mirror_scroll_offset: 0,
            mirror_max_scroll: 0,
            mirror_accepts_wheel: false,
            model_override: None,
            suppressed_offer_key: None,
        }
    }

    pub(crate) fn from_mirrored(m: MirroredSession, suppressed: bool) -> Self {
        let queue_mode = if m.queue_mode.is_empty() {
            default_queue_mode(&m.harness)
        } else {
            m.queue_mode
        };
        let signal_ms = m.needed_at_ms.max(m.turn_started_at_ms);
        let needs_me = if suppressed && m.attention_requests.is_empty() {
            false
        } else {
            m.needs_me
        };
        let unseen = if suppressed && m.attention_requests.is_empty() {
            false
        } else {
            m.unseen
        };
        let judge_reason = if suppressed && m.attention_requests.is_empty() {
            String::new()
        } else {
            m.judge_reason
        };
        Self {
            id: m.id,
            title: m.title,
            program: m.program,
            args: Vec::new(),
            cwd: m.cwd,
            pty: None,
            mirrored: true,
            category: m.category,
            category_color: m.category_color,
            harness: m.harness,
            model: m.model,
            effort: m.effort,
            view_mode: if m.view_mode.is_empty() {
                "thread".into()
            } else {
                m.view_mode
            },
            status: m.status,
            needs_me,
            unseen,
            judge_reason,
            conversation_path: m.conversation_path,
            remote_host: m.remote_host,
            context_tokens: m.context_tokens,
            context_window: m.context_window,
            offer: m.offer,
            attention_requests: m.attention_requests,
            turn_started_at_ms: m.turn_started_at_ms,
            spawned_at_ms: 0,
            mirror_signal_ms: signal_ms,
            queue_mode,
            draft_text: String::new(),
            mirror_tty_buf: String::new(),
            mirror_scroll_offset: 0,
            mirror_max_scroll: 0,
            mirror_accepts_wheel: false,
            model_override: None,
            suppressed_offer_key: None,
        }
    }

    pub(crate) fn consume_offer(&mut self, expected_key: Option<&str>) {
        if let Some(key) = expected_key {
            self.suppressed_offer_key = Some(key.to_string());
            if self.offer.as_ref().is_some_and(|o| o.key == key) {
                self.offer = None;
            }
            return;
        }
        if let Some(offer) = self.offer.take() {
            self.suppressed_offer_key = Some(offer.key);
        }
    }

    pub(crate) fn override_active(&mut self, incoming_model: &str, incoming_effort: &str) -> bool {
        let Some((om, oe, ts)) = self.model_override.clone() else {
            return false;
        };
        let model_matches = om.is_empty()
            || (!incoming_model.is_empty() && incoming_model.eq_ignore_ascii_case(&om));
        let effort_matches = oe.is_empty()
            || (!incoming_effort.is_empty() && incoming_effort.eq_ignore_ascii_case(&oe));
        if !incoming_model.is_empty() && model_matches && effort_matches {
            self.model_override = None;
            return false;
        }
        if now_ms().saturating_sub(ts) < 120_000 {
            return true;
        }
        self.model_override = None;
        false
    }

    pub(crate) fn update_from_mirrored(
        &mut self,
        m: MirroredSession,
        custom_cat_color: Option<&str>,
        ack_ms: u64,
        is_focused: bool,
        cpp_daemon_alive: bool,
    ) -> (bool, Option<u64>) {
        let prev_needs_me = self.needs_me;
        let was_working = self.status.eq_ignore_ascii_case("working");
        // When C++ lapis --serve is off, preserve a freshly submitted prompt's "working"
        // state for up to 8s until the transcript flushes the new turn.
        let incoming_status = if !cpp_daemon_alive
            && was_working
            && !m.status.eq_ignore_ascii_case("working")
            && now_ms().saturating_sub(self.turn_started_at_ms) < 8_000
            && m.needed_at_ms < self.turn_started_at_ms
        {
            "working".to_string()
        } else {
            m.status
        };
        let now_working = incoming_status.eq_ignore_ascii_case("working");
        if cpp_daemon_alive {
            self.title = m.title;
            self.category = m.category;
            self.category_color = custom_cat_color
                .map(str::to_string)
                .unwrap_or(m.category_color);
        } else if let Some(c) = custom_cat_color {
            self.category_color = c.to_string();
        }
        self.harness = m.harness;
        self.program = m.program;
        self.cwd = m.cwd;
        if !self.override_active(&m.model, &m.effort) {
            if !m.model.is_empty() {
                self.model = m.model;
            }
            if !m.effort.is_empty() {
                self.effort = m.effort;
            }
        }
        let mut signal_ms = m.needed_at_ms.max(m.turn_started_at_ms);
        if was_working && !now_working {
            signal_ms = signal_ms.max(now_ms());
        }
        self.mirror_signal_ms = self.mirror_signal_ms.max(signal_ms);
        self.status = incoming_status;
        if !m.conversation_path.is_empty() {
            self.conversation_path = m.conversation_path;
        }
        self.remote_host = m.remote_host;
        if m.context_tokens > 0 {
            self.context_tokens = m.context_tokens;
        }
        if m.context_window > 0 {
            self.context_window = m.context_window;
        }
        self.offer = match m.offer {
            Some(offer) if self.suppressed_offer_key.as_deref() == Some(offer.key.as_str()) => None,
            other => {
                self.suppressed_offer_key = None;
                other
            }
        };
        self.attention_requests = m.attention_requests;
        if m.turn_started_at_ms > 0 {
            self.turn_started_at_ms = m.turn_started_at_ms;
        }

        let has_requests = !self.attention_requests.is_empty();
        if is_focused && !has_requests {
            self.needs_me = false;
            self.unseen = false;
            self.judge_reason.clear();
            let next_ack = now_ms().max(self.mirror_signal_ms);
            return (false, Some(next_ack));
        }

        let suppressed = !has_requests && ack_ms > 0 && ack_ms >= self.mirror_signal_ms;
        if suppressed {
            self.needs_me = false;
            self.unseen = false;
            self.judge_reason.clear();
        } else {
            self.needs_me = m.needs_me || (was_working && !now_working && m.unseen);
            self.unseen = m.unseen || (was_working && !now_working);
            self.judge_reason = m.judge_reason;
        }
        (!prev_needs_me && self.needs_me, None)
    }

    pub(crate) fn info(&self) -> SessionInfo {
        let (cols, rows, alive, pid) = if let Some(pty) = &self.pty {
            let (c, r) = pty.dims();
            (c, r, pty.is_alive(), pty.pid)
        } else {
            (100, 32, self.status != "exited", 0)
        };
        let status = if self.pty.is_some() && !alive {
            "exited".into()
        } else {
            self.status.clone()
        };
        SessionInfo {
            id: self.id.clone(),
            title: self.title.clone(),
            category: self.category.clone(),
            category_color: self.category_color.clone(),
            harness: self.harness.clone(),
            program: self.program.clone(),
            cwd: self.cwd.clone(),
            cols,
            rows,
            alive,
            pid,
            model: self.model.clone(),
            effort: self.effort.clone(),
            view_mode: self.view_mode.clone(),
            status,
            needs_me: self.needs_me,
            unseen: self.unseen,
            judge_reason: self.judge_reason.clone(),
            conversation_path: self.conversation_path.clone(),
            remote_host: self.remote_host.clone(),
            context_tokens: self.context_tokens,
            context_window: self.context_window,
            mirrored: self.mirrored,
            offer: self.offer.clone(),
            attention_requests: self.attention_requests.clone(),
            turn_started_at_ms: self.turn_started_at_ms,
            queue_mode: self.queue_mode.clone(),
            preview: transcript_locator::cached_transcript_preview(
                &self.conversation_path,
                &self.harness,
            ),
        }
    }

    pub(crate) fn to_closed_spec(&self) -> ClosedAgentSpec {
        ClosedAgentSpec {
            title: self.title.clone(),
            category: self.category.clone(),
            harness: self.harness.clone(),
            program: self.program.clone(),
            args: self.args.clone(),
            cwd: self.cwd.clone(),
            model: self.model.clone(),
            effort: self.effort.clone(),
            conversation_path: self.conversation_path.clone(),
            remote_host: self.remote_host.clone(),
        }
    }
}

pub(crate) fn default_queue_mode(harness: &str) -> String {
    match harness {
        "codex" => "steer".into(),
        _ => "queue".into(),
    }
}

pub(crate) fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}
