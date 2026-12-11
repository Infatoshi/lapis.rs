mod attention_judge;
mod config;
mod context_meter;
mod conversation_index;
mod gateway;
mod importer;
mod next_prompt;
mod pty;
mod tools_and_models;
mod transcript_locator;
mod turn_watcher;
mod usage_meter;
mod workspace_mirror;

use attention_judge::sha256_hex;
use context_meter::{measure_transcript_context, window_for_model};
use lapis_core::{
    AttentionRequestDto, CategoryMetaDto, DaemonRequest, DaemonResponse, LapisConfigDto,
    OfferInfo, PROTOCOL_VERSION, RenderFrameDto, SearchHitDto, SessionInfo, StyledRunDto,
    default_socket_path, detect_terminal_error, normalize_model_display, parse_transcript_file,
};
use pty::PtySession;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use uuid::Uuid;
use workspace_mirror::{
    MirroredSession, category_color_by_order, category_color_for, fetch_mirrored_render_frame,
    forward_mirrored_control, forward_mirrored_stop, forward_mirrored_submit,
    forward_to_lapis_control_sock, load_live_lapis_mirror, named_category_color,
    resolve_mirror_category_id,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SavedSession {
    id: String,
    title: String,
    category: String,
    harness: String,
    program: String,
    cwd: String,
    cols: u16,
    rows: u16,
    model: String,
    effort: String,
    view_mode: String,
    conversation_path: String,
    remote_host: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PersistedState {
    version: u32,
    sessions: Vec<SavedSession>,
    #[serde(default)]
    acknowledged_at_ms: HashMap<String, u64>,
}

#[derive(Debug, Clone)]
struct ClosedAgentSpec {
    title: String,
    category: String,
    harness: String,
    program: String,
    args: Vec<String>,
    cwd: String,
    model: String,
    effort: String,
    conversation_path: String,
    remote_host: String,
}

struct SessionRecord {
    id: String,
    title: String,
    program: String,
    args: Vec<String>,
    cwd: String,
    pty: Option<PtySession>,
    mirrored: bool,
    category: String,
    category_color: String,
    harness: String,
    model: String,
    effort: String,
    view_mode: String,
    status: String,
    needs_me: bool,
    unseen: bool,
    judge_reason: String,
    conversation_path: String,
    remote_host: String,
    context_tokens: u64,
    context_window: u64,
    offer: Option<OfferInfo>,
    attention_requests: Vec<AttentionRequestDto>,
    turn_started_at_ms: u64,
    spawned_at_ms: u64,
    mirror_signal_ms: u64,
    queue_mode: String,
    draft_text: String,
    mirror_tty_buf: String,
    model_override: Option<(String, String, u64)>,
    suppressed_offer_key: Option<String>,
}

impl SessionRecord {
    #[allow(clippy::too_many_arguments)]
    fn from_pty(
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
            model_override: None,
            suppressed_offer_key: None,
        }
    }

    fn from_mirrored(m: MirroredSession, suppressed: bool) -> Self {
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
            model_override: None,
            suppressed_offer_key: None,
        }
    }

    fn consume_offer(&mut self, expected_key: Option<&str>) {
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

    fn override_active(&mut self, incoming_model: &str, incoming_effort: &str) -> bool {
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

    fn update_from_mirrored(
        &mut self,
        m: MirroredSession,
        custom_cat_color: Option<&str>,
        ack_ms: u64,
        is_focused: bool,
    ) -> (bool, Option<u64>) {
        let prev_needs_me = self.needs_me;
        let was_working = self.status.eq_ignore_ascii_case("working");
        let now_working = m.status.eq_ignore_ascii_case("working");
        self.title = m.title;
        self.category = m.category;
        self.category_color = custom_cat_color
            .map(str::to_string)
            .unwrap_or(m.category_color);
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
        self.status = m.status;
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
            Some(offer) if self.suppressed_offer_key.as_deref() == Some(offer.key.as_str()) => {
                None
            }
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

    fn info(&self) -> SessionInfo {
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

    fn to_closed_spec(&self) -> ClosedAgentSpec {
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

fn default_queue_mode(harness: &str) -> String {
    match harness {
        "codex" => "steer".into(),
        _ => "queue".into(),
    }
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

struct DaemonState {
    sessions: HashMap<String, SessionRecord>,
    order: Vec<String>,
    categories: Vec<CategoryMetaDto>,
    closed_stack: Vec<ClosedAgentSpec>,
    dismissed_mirrors: HashSet<String>,
    acknowledged_at_ms: HashMap<String, u64>,
    started_at_ms: u64,
    focused_id: Option<String>,
    browser_url: Option<String>,
    state_path: Option<PathBuf>,
    config: LapisConfigDto,
}

impl DaemonState {
    fn new(state_path: Option<PathBuf>) -> Self {
        let cfg = config::load_config();
        let acknowledged_at_ms = state_path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .and_then(|raw| serde_json::from_str::<PersistedState>(&raw).ok())
            .map(|p| p.acknowledged_at_ms)
            .unwrap_or_default();
        Self {
            sessions: HashMap::new(),
            order: Vec::new(),
            categories: Vec::new(),
            closed_stack: Vec::new(),
            dismissed_mirrors: HashSet::new(),
            acknowledged_at_ms,
            started_at_ms: now_ms(),
            focused_id: None,
            browser_url: None,
            state_path,
            config: cfg,
        }
    }

    fn acknowledge_session(&mut self, id: &str) {
        if let Some(rec) = self.sessions.get_mut(id) {
            let sig = rec.mirror_signal_ms.max(rec.turn_started_at_ms);
            let ack = now_ms().max(sig);
            rec.unseen = false;
            if rec.attention_requests.is_empty() {
                rec.needs_me = false;
                rec.judge_reason.clear();
            }
            self.acknowledged_at_ms.insert(id.to_string(), ack);
        }
    }

    /// Derive working/idle for sessions this daemon launched from their PTY
    /// output, like the C++ app does for terminal agents. Without this, a
    /// prompt sets "working" and nothing ever clears it. Returns true when a
    /// turn finished on this pass.
    fn refresh_local_status(&mut self, now: u64) -> bool {
        let mut finished_any = false;
        let focused = self.focused_id.clone();
        let home_dir = env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/tmp"));
        let mut claimed: HashSet<String> = self
            .sessions
            .values()
            .filter(|r| !r.conversation_path.is_empty())
            .map(|r| r.conversation_path.clone())
            .collect();
        for (id, rec) in self.sessions.iter_mut() {
            if rec.mirrored {
                continue;
            }
            if rec.conversation_path.is_empty() && rec.remote_host.is_empty() {
                let discovered = match rec.harness.as_str() {
                    "codex" => transcript_locator::discover_codex_transcript_since(
                        &home_dir,
                        &rec.cwd,
                        rec.spawned_at_ms,
                        &claimed,
                    ),
                    "agy" => transcript_locator::discover_agy_transcript_since(
                        &home_dir,
                        rec.spawned_at_ms,
                        &claimed,
                    ),
                    _ => None,
                };
                if let Some(path) = discovered {
                    let s = path.to_string_lossy().into_owned();
                    claimed.insert(s.clone());
                    rec.conversation_path = s;
                }
            }
            let Some(pty) = &rec.pty else { continue };
            if !pty.is_alive() {
                continue;
            }
            let (burst, last_output_ms) = pty.output_activity(now);
            let was_working = rec.status.eq_ignore_ascii_case("working");
            // A just-sent prompt counts as working until output has been quiet
            // for QUIET_MS after it.
            let since_signal = now.saturating_sub(last_output_ms.max(rec.turn_started_at_ms));
            let now_working = burst || (was_working && since_signal < pty::QUIET_MS);
            if now_working && !was_working {
                rec.status = "working".into();
                rec.turn_started_at_ms = now;
            } else if was_working && !now_working {
                rec.status = "idle".into();
                finished_any = true;
                if focused.as_deref() != Some(id.as_str()) {
                    rec.unseen = true;
                }
            }
        }
        finished_any
    }

    fn acknowledge_all(&mut self) {
        let ids: Vec<String> = self.sessions.keys().cloned().collect();
        for id in ids {
            self.acknowledge_session(&id);
        }
    }

    fn ensure_category(&mut self, name: &str, explicit_color: Option<&str>) -> String {
        let clean = name.trim();
        let target = if clean.is_empty() { "general" } else { clean };
        if let Some(existing) = self.categories.iter_mut().find(|c| c.name == target) {
            if let Some(col) = explicit_color {
                let resolved = resolve_color_hex(col).unwrap_or_else(|| existing.color.clone());
                existing.color = resolved.clone();
                return resolved;
            }
            return existing.color.clone();
        }
        let color = explicit_color
            .and_then(resolve_color_hex)
            .or_else(|| self.config.category_colors.get(target).cloned())
            .unwrap_or_else(|| category_color_by_order(self.categories.len()).to_string());
        self.categories.push(CategoryMetaDto {
            name: target.to_string(),
            color: color.clone(),
        });
        color
    }

    fn list(&self) -> Vec<SessionInfo> {
        let mut out: Vec<SessionInfo> = self
            .order
            .iter()
            .filter_map(|id| self.sessions.get(id))
            .map(SessionRecord::info)
            .collect();
        // Keep sessions grouped by self.categories order when reordered
        let cat_rank: HashMap<&str, usize> = self
            .categories
            .iter()
            .enumerate()
            .map(|(i, c)| (c.name.as_str(), i))
            .collect();
        out.sort_by_key(|s| cat_rank.get(s.category.as_str()).copied().unwrap_or(usize::MAX));
        out
    }

    fn apply_mirror_snapshot(&mut self, mirrored: Vec<MirroredSession>, notify_chime: bool) {
        let mut live_ids = HashSet::with_capacity(mirrored.len());
        let mut flipped_needs_me = false;
        let mut flipped_finished = false;
        let guess_next_prompt = self.config.guess_next_prompt;

        for mut m in mirrored {
            if self.dismissed_mirrors.contains(&m.id) {
                continue;
            }
            if !guess_next_prompt {
                m.offer = None;
            }
            let cat_color = self.ensure_category(&m.category, Some(&m.category_color));
            let custom_override = self.config.category_colors.get(&m.category).cloned();
            if let Some(ref c) = custom_override {
                m.category_color = c.clone();
            } else {
                m.category_color = cat_color;
            }
            live_ids.insert(m.id.clone());
            let signal_ms = m.needed_at_ms.max(m.turn_started_at_ms);
            // Pre-boot historical turns sitting idle in Qt Lapis for >15 minutes do not flood the sidebar on startup.
            if !self.acknowledged_at_ms.contains_key(&m.id)
                && signal_ms > 0
                && self.started_at_ms > signal_ms.saturating_add(15 * 60 * 1000)
                && !m.status.eq_ignore_ascii_case("working")
                && m.attention_requests.is_empty()
            {
                self.acknowledged_at_ms.insert(m.id.clone(), signal_ms);
            }
            let ack_ms = self.acknowledged_at_ms.get(&m.id).copied().unwrap_or(0);
            let is_focused = self.focused_id.as_deref() == Some(m.id.as_str());
            if let Some(existing) = self.sessions.get_mut(&m.id) {
                if existing.mirrored {
                    let was_working = existing.status.eq_ignore_ascii_case("working");
                    let now_working = m.status.eq_ignore_ascii_case("working");
                    if was_working && !now_working {
                        flipped_finished = true;
                    }
                    let (flipped, focus_ack) = existing.update_from_mirrored(
                        m.clone(),
                        custom_override.as_deref(),
                        ack_ms,
                        is_focused,
                    );
                    if flipped {
                        flipped_needs_me = true;
                    }
                    if let Some(next_ack) = focus_ack {
                        self.acknowledged_at_ms.insert(m.id, next_ack);
                    }
                }
            } else {
                let id = m.id.clone();
                let suppressed = is_focused
                    || (m.attention_requests.is_empty() && ack_ms > 0 && ack_ms >= signal_ms);
                self.sessions
                    .insert(id.clone(), SessionRecord::from_mirrored(m, suppressed));
                self.order.push(id);
            }
        }

        let stale: Vec<String> = self
            .sessions
            .iter()
            .filter(|(id, rec)| rec.mirrored && !live_ids.contains(*id))
            .map(|(id, _)| id.clone())
            .collect();
        for id in stale {
            self.sessions.remove(&id);
            self.order.retain(|x| x != &id);
        }

        if self.focused_id.is_none() {
            let picked = self
                .order
                .iter()
                .find(|id| {
                    self.sessions
                        .get(*id)
                        .is_some_and(|s| !s.conversation_path.is_empty())
                })
                .or_else(|| self.order.first())
                .cloned();
            if let Some(ref fid) = picked {
                self.acknowledge_session(fid);
            }
            self.focused_id = picked;
        }

        if notify_chime && flipped_needs_me && self.config.alert_sound {
            turn_watcher::notify_if_needs_me_flipped(false, true);
        } else if notify_chime && flipped_finished && self.config.finish_sound {
            usage_meter::play_chime_kind("finished");
        }
    }

    fn persist(&self) {
        let Some(path) = &self.state_path else {
            return;
        };
        let saved = PersistedState {
            version: PROTOCOL_VERSION,
            sessions: self
                .order
                .iter()
                .filter_map(|id| self.sessions.get(id))
                .filter(|s| !s.mirrored)
                .map(|s| {
                    let (cols, rows) = s.pty.as_ref().map(|p| p.dims()).unwrap_or((100, 32));
                    SavedSession {
                        id: s.id.clone(),
                        title: s.title.clone(),
                        category: s.category.clone(),
                        harness: s.harness.clone(),
                        program: s.program.clone(),
                        cwd: s.cwd.clone(),
                        cols,
                        rows,
                        model: s.model.clone(),
                        effort: s.effort.clone(),
                        view_mode: s.view_mode.clone(),
                        conversation_path: s.conversation_path.clone(),
                        remote_host: s.remote_host.clone(),
                    }
                })
                .collect(),
            acknowledged_at_ms: self.acknowledged_at_ms.clone(),
        };
        let Ok(bytes) = serde_json::to_vec_pretty(&saved) else {
            return;
        };
        let tmp = path.with_extension("json.tmp");
        if fs::write(&tmp, &bytes).is_ok() {
            let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
            let _ = fs::rename(&tmp, path);
        }
    }
}

fn resolve_color_hex(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.starts_with('#') && trimmed.len() >= 4 {
        return Some(trimmed.to_string());
    }
    named_category_color(trimmed).map(str::to_string)
}

fn resolve_agy_model_id(raw_model: &str, display_model: &str, effort: &str) -> Option<String> {
    let raw = raw_model.trim();
    if raw.is_empty() && display_model.is_empty() {
        return None;
    }
    let eff = match effort.trim().to_ascii_lowercase().as_str() {
        "low" => "low",
        "medium" => "medium",
        "high" => "high",
        "xhigh" => "xhigh",
        _ => "",
    };
    let disp_lower = display_model.trim().to_ascii_lowercase();
    let family = if disp_lower.contains("neon") || raw.to_ascii_lowercase().contains("neon") {
        Some(("gemini-4-neon", if eff.is_empty() { "high" } else { eff }))
    } else if disp_lower.contains("hydrogen") || raw.to_ascii_lowercase().contains("hydrogen") {
        Some((
            "gemini-4-hydrogen",
            if eff.is_empty() { "medium" } else { eff },
        ))
    } else if disp_lower.contains("carbon") || raw.to_ascii_lowercase().contains("carbon") {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("gemini-4-carbon", clamped_eff))
    } else if disp_lower.contains("opus 5.5") || raw.to_ascii_lowercase().contains("claude-opus-5-5")
    {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("claude-opus-5-5", clamped_eff))
    } else if disp_lower.contains("sonnet 5.5")
        || raw.to_ascii_lowercase().contains("claude-sonnet-5-5")
    {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("claude-sonnet-5-5", clamped_eff))
    } else {
        None
    };

    if let Some((prefix, suffix)) = family {
        return Some(format!("{prefix}-{suffix}"));
    }
    if !raw.is_empty() {
        Some(raw.to_string())
    } else {
        None
    }
}

fn frame_to_dto(frame: lapis_vt::RenderFrame) -> RenderFrameDto {
    RenderFrameDto {
        cols: frame.cols,
        rows: frame.rows,
        cursor_col: frame.cursor_col,
        cursor_row: frame.cursor_row,
        cursor_visible: frame.cursor_visible,
        cursor_shape: frame.cursor_shape,
        bracketed_paste: frame.bracketed_paste,
        app_cursor_keys: frame.app_cursor_keys,
        scroll_total: frame.scroll_total,
        scroll_offset: frame.scroll_offset,
        scroll_len: frame.scroll_len,
        default_fg: frame.default_fg,
        default_bg: frame.default_bg,
        lines: frame
            .lines
            .into_iter()
            .map(|row| {
                row.into_iter()
                    .map(|r| StyledRunDto {
                        text: r.text,
                        fg: r.fg,
                        bg: r.bg,
                        flags: r.flags,
                    })
                    .collect()
            })
            .collect(),
    }
}

fn synthetic_mirrored_frame(rec: &SessionRecord) -> RenderFrameDto {
    let bg = 0x262624u32;
    let lines = vec![
        vec![],
        vec![StyledRunDto {
            text: format!("  ● LIVE MIRRORED SESSION · {}", rec.title),
            fg: 0x7FA86A,
            bg,
            flags: 1,
        }],
        vec![],
        vec![StyledRunDto {
            text: format!(
                "  Harness: {}   Model: {} {}   Status: {}",
                rec.harness,
                if rec.model.is_empty() { "default" } else { &rec.model },
                rec.effort,
                rec.status
            ),
            fg: 0xE8E6DC,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: format!("  Directory: {}", rec.cwd),
            fg: 0xA6A39A,
            bg,
            flags: 0,
        }],
        vec![],
        vec![StyledRunDto {
            text: "  This session's PTY is owned by your live Lapis instance (zero process duplication).".into(),
            fg: 0xA6A39A,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  Click Thread (bottom-right) to inspect the live transcript and forward prompts safely,".into(),
            fg: 0xD97757,
            bg,
            flags: 0,
        }],
        vec![StyledRunDto {
            text: "  or press ⌘T / ⌘⇧N to launch a native libghostty-vt PTY session inside lapis.".into(),
            fg: 0xD97757,
            bg,
            flags: 0,
        }],
    ];
    RenderFrameDto {
        cols: 100,
        rows: 32,
        cursor_col: 2,
        cursor_row: 10,
        cursor_visible: false,
        cursor_shape: 0,
        bracketed_paste: false,
        app_cursor_keys: false,
        scroll_total: 32,
        scroll_offset: 0,
        scroll_len: 32,
        default_fg: 0xE8E6DC,
        default_bg: bg,
        lines,
    }
}

fn build_harness_launch(
    harness: &str,
    program_override: Option<String>,
    args_override: Option<Vec<String>>,
    model: Option<&str>,
    effort: Option<&str>,
    mode: Option<&str>,
    resume_id: Option<&str>,
    session_id: Option<&str>,
) -> (String, Vec<String>) {
    // Default to full access (bypass permissions), like the C++ app; the web
    // settings page historically wrote "full-access" for the same mode.
    let mode = Some(match mode.filter(|m| !m.is_empty()).unwrap_or("full") {
        "full-access" => "full",
        m => m,
    });
    if let Some(prog) = program_override {
        if let Some(args) = args_override {
            return (prog, args);
        }
        if harness == "shell" {
            return (prog, Vec::new());
        }
    }

    let resolve_bin = |name: &str| -> String {
        if let Some(home) = env::var_os("HOME") {
            let local = PathBuf::from(home).join(".local/bin").join(name);
            if local.exists() {
                return local.to_string_lossy().into_owned();
            }
        }
        name.to_string()
    };

    let mut args = args_override.unwrap_or_default();
    let prog = match harness {
        "agy" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["--model".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                args.extend(["--effort".into(), e.to_string()]);
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--conversation".into(), r.to_string()]);
            }
            // Same flags as the C++ app's mode table.
            match mode.unwrap_or("full") {
                "full" => args.push("--dangerously-skip-permissions".into()),
                "auto" => args.extend(["--mode".into(), "auto".into()]),
                "plan" => args.extend(["--mode".into(), "plan".into()]),
                _ => args.extend(["--mode".into(), "accept-edits".into()]),
            }
            resolve_bin("agy")
        }
        "claude" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["--model".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                let eff = if e == "xhigh" { "high" } else { e };
                args.extend(["--effort".into(), eff.to_string()]);
            }
            match mode.unwrap_or("full") {
                "auto" => args.extend(["--permission-mode".into(), "auto".into()]),
                "plan" => args.extend(["--permission-mode".into(), "plan".into()]),
                "full" => args.extend(["--permission-mode".into(), "bypassPermissions".into()]),
                _ => args.extend(["--permission-mode".into(), "acceptEdits".into()]),
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--resume".into(), r.to_string()]);
            } else if let Some(sid) = session_id.filter(|s| !s.is_empty()) {
                args.extend(["--session-id".into(), sid.to_string()]);
            }
            resolve_bin("claude")
        }
        "codex" => {
            args.extend([
                "--no-alt-screen".into(),
                "-c".into(),
                "check_for_update_on_startup=false".into(),
            ]);
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["resume".into(), r.to_string()]);
            }
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["-m".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                args.extend(["-c".into(), format!("model_reasoning_effort={e}")]);
            }
            match mode.unwrap_or("full") {
                "full" => args.push("--dangerously-bypass-approvals-and-sandbox".into()),
                "auto" => args.extend(["-a".into(), "never".into(), "-s".into(), "workspace-write".into()]),
                _ => args.extend(["-a".into(), "on-request".into(), "-s".into(), "workspace-write".into()]),
            }
            resolve_bin("codex")
        }
        "omp" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.push(format!("--model={m}"));
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--resume".into(), r.to_string()]);
            }
            resolve_bin("omp")
        }
        "opencode" | "grok" | "kimi" => {
            if harness == "grok" {
                args.push("--fullscreen".into());
            }
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["-m".into(), m.to_string()]);
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                let flag = if harness == "grok" { "-r" } else { "--session" };
                args.extend([flag.into(), r.to_string()]);
            }
            resolve_bin(harness)
        }
        _ => env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_string()),
    };
    (prog, args)
}

fn build_remote_ssh_args(host: &str, cwd: &str, program: &str, args: &[String]) -> Vec<String> {
    let mut remote_cmd = String::new();
    if !cwd.is_empty() {
        remote_cmd.push_str(&format!("cd {} && ", shell_quote(cwd)));
    }
    remote_cmd.push_str(&shell_quote(program));
    for a in args {
        remote_cmd.push(' ');
        remote_cmd.push_str(&shell_quote(a));
    }
    vec![
        "-o".into(),
        "ControlPath=none".into(),
        "-o".into(),
        "ServerAliveInterval=15".into(),
        "-o".into(),
        "ServerAliveCountMax=4".into(),
        "-o".into(),
        "ConnectTimeout=15".into(),
        "-t".into(),
        host.to_string(),
        format!("zsh -lic {}", shell_quote(&remote_cmd)),
    ]
}

fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}

fn mirror_enabled() -> bool {
    !cfg!(test) && env::var("LAPIS_NEXT_DISABLE_MIRROR").ok().as_deref() != Some("1")
}

#[allow(clippy::too_many_arguments)]
fn spawn_native_session(
    state: &Arc<Mutex<DaemonState>>,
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
    mode: Option<String>,
    resume_id: Option<String>,
) -> DaemonResponse {
    let id = Uuid::new_v4().to_string();
    let harness = harness.unwrap_or_else(|| "shell".into());
    let category = category.unwrap_or_else(|| "general".into());
    let remote_host = remote_host.unwrap_or_default();
    let cwd = cwd.unwrap_or_else(|| env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()));
    // No explicit mode: use the configured default approval mode.
    let mode = mode.filter(|m| !m.is_empty()).or_else(|| {
        state
            .lock()
            .ok()
            .map(|g| g.config.default_mode.clone())
            .filter(|m| !m.is_empty())
    });
    let fresh_claude_session_id = if harness == "claude"
        && resume_id.as_deref().unwrap_or("").is_empty()
        && conversation_path.as_deref().unwrap_or("").is_empty()
        && remote_host.is_empty()
    {
        Some(Uuid::new_v4().to_string())
    } else {
        None
    };
    let (raw_program, raw_args) = build_harness_launch(
        &harness,
        program,
        args,
        model.as_deref(),
        effort.as_deref(),
        mode.as_deref(),
        resume_id.as_deref(),
        fresh_claude_session_id.as_deref(),
    );
    let title = title.unwrap_or_else(|| {
        Path::new(&raw_program)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("shell")
            .to_string()
    });
    let cols = cols.unwrap_or(100);
    let rows = rows.unwrap_or(32);

    let (spawn_prog, spawn_args, spawn_cwd) = if !remote_host.is_empty() {
        (
            "/usr/bin/ssh".to_string(),
            build_remote_ssh_args(&remote_host, &cwd, &raw_program, &raw_args),
            env::var("HOME").unwrap_or_else(|_| "/tmp".to_string()),
        )
    } else {
        (raw_program.clone(), raw_args.clone(), cwd.clone())
    };

    let (norm_model, norm_effort) =
        normalize_model_display(model.as_deref().unwrap_or(""), effort.as_deref().unwrap_or(""));
    let conv_path = if let Some(explicit) = conversation_path.filter(|s| !s.is_empty()) {
        explicit
    } else if let Some(ref sid) = fresh_claude_session_id {
        let home_dir = env::var_os("HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from("/tmp"));
        transcript_locator::expected_claude_transcript_path(&home_dir, &cwd, sid)
            .to_string_lossy()
            .into_owned()
    } else {
        String::new()
    };
    let visual_all = state
        .lock()
        .map(|g| g.config.visual_all)
        .unwrap_or(true);
    let view_mode = if !conv_path.is_empty() || (visual_all && harness != "shell") {
        "thread".to_string()
    } else {
        "terminal".to_string()
    };

    match PtySession::spawn(
        id.clone(),
        title,
        spawn_prog,
        spawn_args,
        spawn_cwd,
        cols,
        rows,
    ) {
        Ok(pty) => {
            let cat_color = state
                .lock()
                .map(|mut g| g.ensure_category(&category, None))
                .unwrap_or_else(|_| category_color_for(&category).to_string());
            let mut record = SessionRecord::from_pty(
                pty,
                raw_args,
                category,
                cat_color,
                harness,
                norm_model,
                norm_effort,
                view_mode,
                conv_path,
                remote_host,
            );
            if !record.conversation_path.is_empty() {
                if let Ok(parsed) = parse_transcript_file(
                    Path::new(&record.conversation_path),
                    Some(&record.harness),
                    5,
                ) {
                    if !parsed.model.is_empty() {
                        record.model = parsed.model;
                    }
                    if !parsed.effort.is_empty() {
                        record.effort = parsed.effort;
                    }
                }
                let usage = measure_transcript_context(
                    Path::new(&record.conversation_path),
                    &record.harness,
                    &record.model,
                );
                record.context_tokens = usage.tokens;
                record.context_window = usage.window;
            }
            let info = record.info();
            if let Ok(mut guard) = state.lock() {
                guard.order.push(id.clone());
                if guard.focused_id.is_none() {
                    guard.focused_id = Some(id.clone());
                }
                guard.sessions.insert(id, record);
                guard.persist();
                DaemonResponse::Spawned { session: info }
            } else {
                DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                }
            }
        }
        Err(error) => DaemonResponse::Error { error },
    }
}

fn handle_request(
    req: DaemonRequest,
    state: &Arc<Mutex<DaemonState>>,
    shutdown: &Arc<AtomicBool>,
) -> DaemonResponse {
    match req {
        DaemonRequest::Ping => {
            let count = state.lock().map(|s| s.sessions.len()).unwrap_or(0);
            DaemonResponse::Pong {
                version: PROTOCOL_VERSION,
                pid: process::id(),
                sessions: count,
            }
        }
        DaemonRequest::List => match state.lock() {
            Ok(guard) => DaemonResponse::Sessions {
                sessions: guard.list(),
                categories: guard.categories.clone(),
                focused_id: guard.focused_id.clone(),
                browser_url: guard.browser_url.clone(),
                closed_count: guard.closed_stack.len(),
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::SyncMirror => {
            let snapshot = if mirror_enabled() {
                load_live_lapis_mirror()
            } else {
                Vec::new()
            };
            let count = snapshot.len();
            match state.lock() {
                Ok(mut guard) => {
                    guard.dismissed_mirrors.clear();
                    guard.apply_mirror_snapshot(snapshot, false);
                    DaemonResponse::Ok {
                        message: format!("synced {count} mirrored sessions"),
                    }
                }
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            }
        }
        DaemonRequest::Spawn {
            title,
            category,
            harness,
            program,
            args,
            cwd,
            cols,
            rows,
            model,
            effort,
            conversation_path,
            remote_host,
            mode,
        } => spawn_native_session(
            state,
            title,
            category,
            harness,
            program,
            args,
            cwd,
            cols,
            rows,
            model,
            effort,
            conversation_path,
            remote_host,
            mode,
            None,
        ),
        DaemonRequest::Send { id, text } => {
            enum MirrorSendAction {
                Stop { ctrl_c: bool },
                Submit(String),
                Buffered,
            }
            let action = match state.lock() {
                Ok(mut guard) => {
                    let scroll = guard.config.scroll_to_bottom_on_typing;
                    match guard.sessions.get_mut(&id) {
                        Some(rec) => {
                            if let Some(pty) = &rec.pty {
                                return match pty.write_input_with_scroll(text.as_bytes(), scroll) {
                                    Ok(()) => DaemonResponse::Ok {
                                        message: "sent".into(),
                                    },
                                    Err(error) => DaemonResponse::Error { error },
                                };
                            }
                            if !rec.mirrored {
                                return DaemonResponse::Error {
                                    error: "session has no PTY".into(),
                                };
                            }
                            if text == "\x03" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Stop { ctrl_c: true }
                            } else if text == "\x1b" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Stop { ctrl_c: false }
                            } else if text == "\x7f" || text == "\x08" {
                                rec.mirror_tty_buf.pop();
                                MirrorSendAction::Buffered
                            } else if text == "\x15" {
                                rec.mirror_tty_buf.clear();
                                MirrorSendAction::Buffered
                            } else if text.ends_with('\r') || text.ends_with('\n') {
                                let prefix = std::mem::take(&mut rec.mirror_tty_buf);
                                let full = format!("{prefix}{}", text.trim_end_matches(['\r', '\n']));
                                MirrorSendAction::Submit(full)
                            } else {
                                if !text.starts_with('\x1b') {
                                    rec.mirror_tty_buf.push_str(&text);
                                }
                                MirrorSendAction::Buffered
                            }
                        }
                        None => {
                            return DaemonResponse::Error {
                                error: format!("unknown session {id}"),
                            };
                        }
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            match action {
                MirrorSendAction::Stop { ctrl_c } => match forward_mirrored_stop(&id, ctrl_c) {
                    Ok(()) => DaemonResponse::Ok {
                        message: "stopped mirrored session".into(),
                    },
                    Err(error) => DaemonResponse::Error { error },
                },
                MirrorSendAction::Submit(line) => {
                    if line.is_empty() {
                        return DaemonResponse::Ok {
                            message: "empty line ignored".into(),
                        };
                    }
                    match forward_mirrored_submit(&id, &line) {
                        Ok(()) => {
                            if let Ok(mut guard) = state.lock() {
                                guard.acknowledge_session(&id);
                                guard.persist();
                            }
                            DaemonResponse::Ok {
                                message: "submitted to mirrored session".into(),
                            }
                        }
                        Err(error) => DaemonResponse::Error { error },
                    }
                }
                MirrorSendAction::Buffered => DaemonResponse::Ok {
                    message: "buffered terminal input".into(),
                },
            }
        }
        DaemonRequest::DraftPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.draft_text = text.clone();
                        rec.mirrored
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let _ = forward_to_lapis_control_sock("draftPrompt", &id, Some(&text));
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: false,
            }
        }
        DaemonRequest::SendPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            rec.draft_text.clear();
                            rec.consume_offer(None);
                            guard.acknowledge_session(&id);
                            guard.persist();
                            true
                        } else if let Some(pty) = &rec.pty {
                            let payload = format!("{text}\r");
                            match pty.write_input(payload.as_bytes()) {
                                Ok(()) => {
                                    rec.draft_text.clear();
                                    rec.consume_offer(None);
                                    rec.status = "working".into();
                                    rec.turn_started_at_ms = now_ms();
                                    guard.acknowledge_session(&id);
                                    false
                                }
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let _ = forward_mirrored_stop(&id, true);
                if let Err(error) = forward_mirrored_submit(&id, &text) {
                    return DaemonResponse::Error { error };
                }
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: true,
            }
        }
        DaemonRequest::SendNow { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            rec.draft_text.clear();
                            rec.consume_offer(None);
                            guard.acknowledge_session(&id);
                            guard.persist();
                            true
                        } else if let Some(pty) = &rec.pty {
                            // Harness-specific immediate steer / interrupt-and-send matching Moonshot:
                            // Claude: prompt + Ctrl-X Ctrl-S; Codex: Esc then prompt; Agy: text + Alt-M
                            let res = match rec.harness.as_str() {
                                "claude" => pty
                                    .write_input(format!("{text}\r").as_bytes())
                                    .and_then(|()| pty.write_input(b"\x18\x13")),
                                "codex" => pty
                                    .write_input(b"\x1b")
                                    .and_then(|()| pty.write_input(format!("{text}\r").as_bytes())),
                                "agy" => pty.write_input(format!("{text}\x1bm").as_bytes()),
                                _ => pty
                                    .write_input(b"\x1b")
                                    .and_then(|()| pty.write_input(format!("{text}\r").as_bytes())),
                            };
                            match res {
                                Ok(()) => {
                                    rec.draft_text.clear();
                                    rec.consume_offer(None);
                                    rec.status = "working".into();
                                    rec.turn_started_at_ms = now_ms();
                                    guard.acknowledge_session(&id);
                                    false
                                }
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let _ = forward_mirrored_stop(&id, true);
                if let Err(error) = forward_mirrored_submit(&id, &text) {
                    return DaemonResponse::Error { error };
                }
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: true,
            }
        }
        DaemonRequest::Interrupt { id } => {
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            true
                        } else if let Some(pty) = &rec.pty {
                            let bytes: &[u8] = match rec.harness.as_str() {
                                "claude" | "codex" | "agy" | "omp" => b"\x1b",
                                _ => b"\x03",
                            };
                            if let Err(error) = pty.write_input(bytes) {
                                return DaemonResponse::Error { error };
                            }
                            false
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                if let Err(error) = forward_mirrored_stop(&id, true) {
                    return DaemonResponse::Error { error };
                }
            }
            DaemonResponse::Ok {
                message: "interrupted".into(),
            }
        }
        DaemonRequest::FocusAgent { id } => match state.lock() {
            Ok(mut guard) => {
                if guard.sessions.contains_key(&id) {
                    guard.acknowledge_session(&id);
                    guard.focused_id = Some(id);
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "focused".into(),
                    }
                } else {
                    DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    }
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::MarkAllSeen => match state.lock() {
            Ok(mut guard) => {
                guard.acknowledge_all();
                guard.persist();
                DaemonResponse::Ok {
                    message: "all notifications cleared".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Capture { id } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.capture_plain() {
                            Ok(text) => DaemonResponse::Captured {
                                id,
                                text,
                                alive: pty.is_alive(),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Captured {
                            id,
                            text: format!("Mirrored live session: {}", rec.title),
                            alive: rec.status != "exited",
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Render { id, since_revision } => {
            enum RenderTarget {
                Native {
                    revision: u64,
                    frame: Option<RenderFrameDto>,
                    alive: bool,
                },
                Mirrored {
                    alive: bool,
                    fallback: RenderFrameDto,
                },
            }
            let target = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => {
                        if let Some(pty) = &rec.pty {
                            match pty.render_frame(since_revision) {
                                Ok((revision, maybe_frame)) => RenderTarget::Native {
                                    revision,
                                    frame: maybe_frame.map(frame_to_dto),
                                    alive: pty.is_alive(),
                                },
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            RenderTarget::Mirrored {
                                alive: rec.status != "exited",
                                fallback: synthetic_mirrored_frame(rec),
                            }
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            match target {
                RenderTarget::Native {
                    revision,
                    frame,
                    alive,
                } => DaemonResponse::Rendered {
                    id,
                    revision,
                    unchanged: frame.is_none(),
                    alive,
                    frame,
                },
                RenderTarget::Mirrored { alive, fallback } => {
                    if let Some((revision, frame)) = fetch_mirrored_render_frame(&id) {
                        let unchanged = since_revision == Some(revision);
                        DaemonResponse::Rendered {
                            id,
                            revision,
                            unchanged,
                            alive,
                            frame: if unchanged { None } else { Some(frame) },
                        }
                    } else if since_revision == Some(1) {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: true,
                            alive,
                            frame: None,
                        }
                    } else {
                        DaemonResponse::Rendered {
                            id,
                            revision: 1,
                            unchanged: false,
                            alive,
                            frame: Some(fallback),
                        }
                    }
                }
            }
        }
        DaemonRequest::Scroll { id, delta } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.scroll_viewport(delta) {
                            Ok(()) => DaemonResponse::Ok {
                                message: "scrolled".into(),
                            },
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Ok {
                            message: "mirrored session has no local scrollback".into(),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Transcript { id, max_items } => {
            let (conv_path, harness, model, effort, plain_screen, queue_mode, mirrored, spawned_at_ms) = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => (
                        rec.conversation_path.clone(),
                        rec.harness.clone(),
                        rec.model.clone(),
                        rec.effort.clone(),
                        rec.pty
                            .as_ref()
                            .and_then(|p| p.capture_plain().ok())
                            .unwrap_or_default(),
                        rec.queue_mode.clone(),
                        rec.mirrored,
                        rec.spawned_at_ms,
                    ),
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };

            let mut terminal_error = if !plain_screen.is_empty() {
                detect_terminal_error(&plain_screen)
            } else {
                String::new()
            };

            if conv_path.is_empty() {
                if terminal_error.is_empty()
                    && !mirrored
                    && spawned_at_ms > 0
                    && now_ms().saturating_sub(spawned_at_ms) >= 15_000
                    && harness != "shell"
                {
                    terminal_error = "No transcript file detected yet; the agent may be waiting on a login or workspace trust prompt.".into();
                }
                return DaemonResponse::Transcript {
                    id,
                    model,
                    effort,
                    items: Vec::new(),
                    running_tasks: Vec::new(),
                    terminal_error,
                    live_thought: String::new(),
                    work_started_at_ms: 0,
                    active_step_count: 0,
                    queue_mode,
                };
            }

            let limit = max_items.unwrap_or(240);
            match parse_transcript_file(Path::new(&conv_path), Some(&harness), limit) {
                Ok(parsed) => {
                    let (mut eff_model, mut eff_effort) = (
                        if !parsed.model.is_empty() {
                            parsed.model.clone()
                        } else {
                            model
                        },
                        if !parsed.effort.is_empty() {
                            parsed.effort.clone()
                        } else {
                            effort
                        },
                    );
                    let eff_queue_mode = if !parsed.queue_mode.is_empty() {
                        parsed.queue_mode.clone()
                    } else {
                        queue_mode
                    };
                    if let Ok(mut guard) = state.lock()
                        && let Some(rec) = guard.sessions.get_mut(&id)
                    {
                        if rec.override_active(&parsed.model, &parsed.effort) {
                            eff_model = rec.model.clone();
                            eff_effort = rec.effort.clone();
                        } else {
                            if !parsed.model.is_empty() {
                                rec.model = parsed.model.clone();
                            }
                            if !parsed.effort.is_empty() {
                                rec.effort = parsed.effort.clone();
                            }
                        }
                    }
                    let usage =
                        measure_transcript_context(Path::new(&conv_path), &harness, &eff_model);
                    if let Ok(mut guard) = state.lock()
                        && let Some(rec) = guard.sessions.get_mut(&id)
                    {
                        if usage.tokens > 0 {
                            rec.context_tokens = usage.tokens;
                        }
                        if usage.window > 0 {
                            rec.context_window = usage.window;
                        }
                        rec.queue_mode = eff_queue_mode.clone();
                    }
                    DaemonResponse::Transcript {
                        id,
                        model: eff_model,
                        effort: eff_effort,
                        items: parsed.items,
                        running_tasks: parsed.running_tasks,
                        terminal_error,
                        live_thought: parsed.live_thought,
                        work_started_at_ms: parsed.work_started_at_ms,
                        active_step_count: parsed.active_step_count,
                        queue_mode: eff_queue_mode,
                    }
                }
                Err(error) => DaemonResponse::Error { error },
            }
        }
        DaemonRequest::SetViewMode { id, mode } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    rec.view_mode = if mode == "thread" {
                        "thread".into()
                    } else {
                        "terminal".into()
                    };
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "view updated".into(),
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::SetModel { id, model, effort } => {
            let mut forward_cmd: Option<String> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let prev_model = rec.model.clone();
                        let prev_effort = rec.effort.clone();
                        let (m, e) = normalize_model_display(&model, &effort);
                        let mut model_changed = false;
                        let mut effort_changed = false;
                        if !m.is_empty() && m != prev_model {
                            rec.model = m;
                            rec.context_window = window_for_model(&model, &rec.model);
                            model_changed = true;
                        } else if !m.is_empty() {
                            rec.context_window = window_for_model(&model, &rec.model);
                        }
                        if !e.is_empty() && e != prev_effort {
                            rec.effort = e;
                            effort_changed = true;
                        }
                        if model_changed || effort_changed {
                            rec.model_override =
                                Some((rec.model.clone(), rec.effort.clone(), now_ms()));
                        }
                        let slash_cmd = if rec.harness == "agy" {
                            if model_changed {
                                resolve_agy_model_id(&model, &rec.model, &rec.effort)
                                    .map(|id| format!("/model {id}"))
                                    .or_else(|| Some(format!("/model {model}")))
                            } else if effort_changed {
                                Some(format!("/effort {}", rec.effort.to_ascii_lowercase()))
                            } else {
                                None
                            }
                        } else if rec.harness == "claude" {
                            if model_changed && !model.is_empty() {
                                Some(format!("/model {model}"))
                            } else if effort_changed && !rec.effort.is_empty() {
                                Some(format!("/effort {}", rec.effort.to_ascii_lowercase()))
                            } else {
                                None
                            }
                        } else {
                            None
                        };
                        if let Some(cmd) = slash_cmd {
                            if rec.mirrored {
                                forward_cmd = Some(cmd);
                            } else if let Some(pty) = &rec.pty {
                                let _ = pty.write_input(format!("{cmd}\r").as_bytes());
                            }
                        }
                        guard.persist();
                        DaemonResponse::Ok {
                            message: "model updated".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some(cmd) = forward_cmd {
                if let Err(error) = forward_mirrored_submit(&id, &cmd) {
                    return DaemonResponse::Error { error };
                }
            }
            resp
        }
        DaemonRequest::MarkOfferSeen { id, key } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    if let Some(offer) = &mut rec.offer
                        && offer.key == key
                    {
                        offer.seen = true;
                    }
                    DaemonResponse::Ok {
                        message: "offer seen".into(),
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::UseOffer { id, key, send } => {
            let mut mirrored_forward: Option<(&'static str, String)> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let text = rec
                            .offer
                            .as_ref()
                            .filter(|o| o.key == key)
                            .map(|o| o.text.clone());
                        if let Some(text) = text {
                            if send {
                                if rec.mirrored {
                                    mirrored_forward = Some(("sendPrompt", text));
                                } else if let Some(pty) = &rec.pty {
                                    let _ = pty.write_input(format!("{text}\r").as_bytes());
                                }
                                rec.consume_offer(Some(&key));
                                guard.acknowledge_session(&id);
                                guard.persist();
                            } else {
                                rec.draft_text = text.clone();
                                if rec.mirrored {
                                    mirrored_forward = Some(("draftPrompt", text));
                                }
                            }
                        }
                        DaemonResponse::Ok {
                            message: "offer used".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some((op, text)) = mirrored_forward {
                if op == "sendPrompt" {
                    if let Err(error) = forward_mirrored_submit(&id, &text) {
                        return DaemonResponse::Error { error };
                    }
                } else {
                    let _ = forward_to_lapis_control_sock(op, &id, Some(&text));
                }
            }
            resp
        }
        DaemonRequest::BrowserOpen { url } => match state.lock() {
            Ok(mut guard) => {
                guard.browser_url = if url.trim().is_empty() {
                    None
                } else {
                    Some(url.trim().to_string())
                };
                DaemonResponse::Ok {
                    message: "browser updated".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::Resize { id, cols, rows } => match state.lock() {
            Ok(guard) => match guard.sessions.get(&id) {
                Some(rec) => {
                    if let Some(pty) = &rec.pty {
                        match pty.resize(cols, rows) {
                            Ok(()) => {
                                guard.persist();
                                DaemonResponse::Ok {
                                    message: "resized".into(),
                                }
                            }
                            Err(error) => DaemonResponse::Error { error },
                        }
                    } else {
                        DaemonResponse::Ok {
                            message: "mirrored session resize ignored".into(),
                        }
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        // MARK: - Category & Session Workspace Mutations
        DaemonRequest::CreateCategory { name, color } => {
            let trimmed = name.trim().to_string();
            let (resp, existed) = match state.lock() {
                Ok(mut guard) => {
                    let target = if trimmed.is_empty() {
                        "general"
                    } else {
                        trimmed.as_str()
                    };
                    let existed = guard.categories.iter().any(|c| c.name == target);
                    let resolved = guard.ensure_category(&name, color.as_deref());
                    guard.config.category_colors.insert(trimmed.clone(), resolved);
                    let _ = config::save_config(&guard.config);
                    (
                        DaemonResponse::Ok {
                            message: "category created".into(),
                        },
                        existed,
                    )
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if mirror_enabled()
                && !trimmed.is_empty()
                && !existed
                && resolve_mirror_category_id(&trimmed).is_none()
            {
                let _ = forward_mirrored_control(json!({
                    "request": "createCategory",
                    "name": trimmed,
                }));
            }
            resp
        }
        DaemonRequest::RenameCategory { old_name, new_name } => {
            let clean = new_name.trim().to_string();
            if clean.is_empty() {
                return DaemonResponse::Error {
                    error: "category name cannot be empty".into(),
                };
            }
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&old_name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if let Some(cat) = guard.categories.iter_mut().find(|c| c.name == old_name) {
                        cat.name = clean.clone();
                    }
                    if let Some(col) = guard.config.category_colors.remove(&old_name) {
                        guard.config.category_colors.insert(clean.clone(), col);
                        let _ = config::save_config(&guard.config);
                    }
                    for rec in guard.sessions.values_mut() {
                        if rec.category == old_name {
                            rec.category = clean.clone();
                        }
                    }
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "category renamed".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "renameCategory",
                    "id": cid,
                    "name": clean,
                }));
            }
            resp
        }
        DaemonRequest::SetCategoryColor { name, color } => match state.lock() {
            Ok(mut guard) => {
                let hex = resolve_color_hex(&color).unwrap_or_else(|| color.clone());
                let _ = guard.ensure_category(&name, Some(&hex));
                guard.config.category_colors.insert(name.clone(), hex.clone());
                for rec in guard.sessions.values_mut() {
                    if rec.category == name {
                        rec.category_color = hex.clone();
                    }
                }
                let _ = config::save_config(&guard.config);
                DaemonResponse::Ok {
                    message: "category color updated".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::RemoveCategory { name } => {
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if guard.categories.len() <= 1 {
                        return DaemonResponse::Error {
                            error: "cannot remove the last category".into(),
                        };
                    }
                    let has_sessions = guard.sessions.values().any(|s| s.category == name);
                    if has_sessions {
                        return DaemonResponse::Error {
                            error: format!("category '{name}' is not empty"),
                        };
                    }
                    guard.categories.retain(|c| c.name != name);
                    guard.config.category_colors.remove(&name);
                    let _ = config::save_config(&guard.config);
                    DaemonResponse::Ok {
                        message: "category removed".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "removeCategory",
                    "id": cid,
                }));
            }
            resp
        }
        DaemonRequest::ReorderCategory { name, index } => {
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if let Some(pos) = guard.categories.iter().position(|c| c.name == name) {
                        let item = guard.categories.remove(pos);
                        let target = index.min(guard.categories.len());
                        guard.categories.insert(target, item);
                    }
                    DaemonResponse::Ok {
                        message: "category reordered".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "placeCategory",
                    "id": cid,
                    "index": index,
                }));
            }
            resp
        }
        DaemonRequest::RenameSession { id, title } => {
            let clean = title.trim().to_string();
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.title = clean.clone();
                        let mirrored = rec.mirrored;
                        guard.persist();
                        mirrored
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored && let Err(error) = forward_mirrored_control(json!({
                "request": "renameAgent",
                "id": id,
                "title": clean,
            })) {
                return DaemonResponse::Error { error };
            }
            DaemonResponse::Ok {
                message: "session renamed".into(),
            }
        }
        DaemonRequest::MoveSession { id, category, index } => {
            let is_mirrored = match state.lock() {
                Ok(mut guard) => {
                    let color = guard.ensure_category(&category, None);
                    let mirrored = if let Some(rec) = guard.sessions.get_mut(&id) {
                        rec.category = category.clone();
                        rec.category_color = color;
                        rec.mirrored
                    } else {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    };
                    if let Some(target_idx) = index {
                        guard.order.retain(|x| x != &id);
                        let cat_positions: Vec<usize> = guard
                            .order
                            .iter()
                            .enumerate()
                            .filter_map(|(pos, sid)| {
                                guard
                                    .sessions
                                    .get(sid)
                                    .filter(|r| r.category == category)
                                    .map(|_| pos)
                            })
                            .collect();
                        let insert_pos = if let Some(&pos) = cat_positions.get(target_idx) {
                            pos
                        } else if let Some(&last_pos) = cat_positions.last() {
                            last_pos + 1
                        } else {
                            guard.order.len()
                        };
                        let clamped = insert_pos.min(guard.order.len());
                        guard.order.insert(clamped, id.clone());
                    }
                    guard.persist();
                    mirrored
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let target_cat = resolve_mirror_category_id(&category).unwrap_or(category);
                let _ = forward_mirrored_control(json!({
                    "request": "placeAgent",
                    "id": id,
                    "category": target_cat,
                    "index": index.unwrap_or(1usize << 20),
                }));
            }
            DaemonResponse::Ok {
                message: "session moved".into(),
            }
        }
        DaemonRequest::RestartSession { id } => {
            let (is_mirrored, spec) = match state.lock() {
                Ok(guard) => match guard.sessions.get(&id) {
                    Some(rec) => (rec.mirrored, Some(rec.to_closed_spec())),
                    None => (false, None),
                },
                Err(_) => (false, None),
            };
            if is_mirrored {
                match forward_mirrored_control(json!({
                    "request": "restartAgent",
                    "id": id,
                })) {
                    Ok(_) => {
                        return DaemonResponse::Ok {
                            message: "restarted mirrored session".into(),
                        };
                    }
                    Err(error) => return DaemonResponse::Error { error },
                }
            }
            let Some(spec) = spec else {
                return DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                };
            };
            spawn_native_session(
                state,
                Some(spec.title),
                Some(spec.category),
                Some(spec.harness),
                Some(spec.program),
                Some(spec.args),
                Some(spec.cwd),
                Some(100),
                Some(32),
                if spec.model.is_empty() { None } else { Some(spec.model) },
                if spec.effort.is_empty() { None } else { Some(spec.effort) },
                if spec.conversation_path.is_empty() { None } else { Some(spec.conversation_path) },
                if spec.remote_host.is_empty() { None } else { Some(spec.remote_host) },
                None,
                None,
            )
        }
        DaemonRequest::ReopenClosed => {
            let spec = state.lock().ok().and_then(|mut g| g.closed_stack.pop());
            let Some(spec) = spec else {
                return DaemonResponse::Error {
                    error: "no recently closed agent to reopen".into(),
                };
            };
            spawn_native_session(
                state,
                Some(spec.title),
                Some(spec.category),
                Some(spec.harness),
                Some(spec.program),
                Some(spec.args),
                Some(spec.cwd),
                Some(100),
                Some(32),
                if spec.model.is_empty() { None } else { Some(spec.model) },
                if spec.effort.is_empty() { None } else { Some(spec.effort) },
                if spec.conversation_path.is_empty() { None } else { Some(spec.conversation_path) },
                if spec.remote_host.is_empty() { None } else { Some(spec.remote_host) },
                None,
                None,
            )
        }
        DaemonRequest::SwitchHarness {
            id,
            harness,
            model,
            effort,
            carry_context,
        } => {
            let meta = match state.lock() {
                Ok(guard) => guard.sessions.get(&id).map(|r| {
                    (
                        r.title.clone(),
                        r.category.clone(),
                        r.cwd.clone(),
                        r.remote_host.clone(),
                        r.conversation_path.clone(),
                        r.harness.clone(),
                    )
                }),
                Err(_) => None,
            };
            let Some((title, category, cwd, remote_host, conv_path, old_harness)) = meta else {
                return DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                };
            };
            // Optionally write a compact handoff summary file under ~/.lapis-next/runtime/handoffs/
            let mut handoff_note: Option<PathBuf> = None;
            if carry_context
                && !conv_path.is_empty()
                && let Ok(parsed) = parse_transcript_file(Path::new(&conv_path), Some(&old_harness), 16)
            {
                let handoff_dir = lapis_core::runtime_dir().join("handoffs");
                let _ = fs::create_dir_all(&handoff_dir);
                let out_path = handoff_dir.join(format!("handoff-{}.md", Uuid::new_v4()));
                let summary: String = parsed
                    .items
                    .iter()
                    .map(|i| format!("### {:?}: {}\n{}\n", i.kind, i.title, i.text))
                    .collect::<Vec<_>>()
                    .join("\n");
                if fs::write(&out_path, summary).is_ok() {
                    handoff_note = Some(out_path);
                }
            }
            let spawned = spawn_native_session(
                state,
                Some(title),
                Some(category),
                Some(harness),
                None,
                None,
                Some(cwd),
                Some(100),
                Some(32),
                model,
                effort,
                None,
                if remote_host.is_empty() { None } else { Some(remote_host) },
                None,
                None,
            );
            if let (DaemonResponse::Spawned { session }, Some(note)) = (&spawned, handoff_note)
                && let Ok(guard) = state.lock()
                && let Some(rec) = guard.sessions.get(&session.id)
                && let Some(pty) = &rec.pty
            {
                let _ = pty.write_input(
                    format!("Continue from handoff context in @{}\r", note.display()).as_bytes(),
                );
            }
            spawned
        }
        // MARK: - Resume, Tools, Models, Slash Commands, Usage, Search, Config, Chime, Side Terminal
        DaemonRequest::ListConversations { query, limit } => {
            let (items, hot_folders) =
                conversation_index::list_conversations(query.as_deref(), limit.unwrap_or(80));
            DaemonResponse::Conversations { items, hot_folders }
        }
        DaemonRequest::ResumeConversation {
            harness,
            conversation_id,
            conversation_path,
            cwd,
            title,
            category,
        } => spawn_native_session(
            state,
            Some(title),
            category.or_else(|| Some("general".into())),
            Some(harness),
            None,
            None,
            Some(cwd),
            Some(100),
            Some(32),
            None,
            None,
            Some(conversation_path),
            None,
            None,
            Some(conversation_id),
        ),
        DaemonRequest::ProbeTools { force } => DaemonResponse::ToolStatuses {
            tools: tools_and_models::probe_tools(force),
        },
        DaemonRequest::ListHarnessModels => {
            let (harnesses, ssh_hosts) = tools_and_models::list_harness_catalog();
            DaemonResponse::HarnessModels {
                harnesses,
                ssh_hosts,
            }
        }
        DaemonRequest::ListSlashCommands { harness, cwd } => DaemonResponse::SlashCommands {
            commands: tools_and_models::list_slash_commands(&harness, &cwd),
        },
        DaemonRequest::GetUsage => DaemonResponse::Usage {
            summary: usage_meter::compute_usage_summary(),
        },
        DaemonRequest::SearchSessions { query } => {
            let q = query.trim().to_ascii_lowercase();
            let terms: Vec<&str> = q.split_whitespace().collect();
            let snapshot: Vec<(SessionInfo, String)> = match state.lock() {
                Ok(guard) => guard
                    .list()
                    .into_iter()
                    .map(|info| {
                        let screen = guard
                            .sessions
                            .get(&info.id)
                            .and_then(|r| r.pty.as_ref())
                            .and_then(|p| p.capture_plain().ok())
                            .unwrap_or_default();
                        (info, screen)
                    })
                    .collect(),
                Err(_) => Vec::new(),
            };
            let mut hits = Vec::new();
            for (info, screen) in snapshot {
                let meta_hay = format!(
                    "{} {} {} {} {} {}",
                    info.title, info.category, info.harness, info.model, info.cwd, info.remote_host
                )
                .to_ascii_lowercase();
                if terms.is_empty() || terms.iter().all(|t| meta_hay.contains(t)) {
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet: if !info.judge_reason.is_empty() {
                            info.judge_reason
                        } else {
                            info.model
                        },
                        match_source: "meta".into(),
                    });
                    continue;
                }
                if let Some(line) = screen
                    .lines()
                    .rev()
                    .find(|l| terms.iter().all(|t| l.to_ascii_lowercase().contains(t)))
                {
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet: line.trim().chars().take(160).collect(),
                        match_source: "terminal".into(),
                    });
                    continue;
                }
                if !info.conversation_path.is_empty()
                    && let Ok(parsed) =
                        parse_transcript_file(Path::new(&info.conversation_path), Some(&info.harness), 40)
                    && let Some(item) = parsed
                        .items
                        .iter()
                        .rev()
                        .find(|i| terms.iter().all(|t| i.text.to_ascii_lowercase().contains(t)))
                {
                    let snippet = item
                        .text
                        .lines()
                        .find(|l| terms.iter().any(|t| l.to_ascii_lowercase().contains(t)))
                        .unwrap_or(&item.text)
                        .trim()
                        .chars()
                        .take(160)
                        .collect();
                    hits.push(SearchHitDto {
                        session_id: info.id,
                        title: info.title,
                        category: info.category,
                        harness: info.harness,
                        cwd: info.cwd,
                        snippet,
                        match_source: "transcript".into(),
                    });
                }
            }
            DaemonResponse::SearchResults { hits }
        }
        DaemonRequest::GetConfig => match state.lock() {
            Ok(guard) => DaemonResponse::Config {
                config: guard.config.clone(),
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::UpdateConfig { config: next_cfg } => match config::save_config(&next_cfg) {
            Ok(saved) => {
                if let Ok(mut guard) = state.lock() {
                    guard.config = saved.clone();
                    if !saved.guess_next_prompt {
                        for rec in guard.sessions.values_mut() {
                            rec.offer = None;
                        }
                    }
                    for (cat_name, hex) in &saved.category_colors {
                        if let Some(meta) = guard.categories.iter_mut().find(|c| &c.name == cat_name) {
                            meta.color = hex.clone();
                        }
                        for rec in guard.sessions.values_mut() {
                            if &rec.category == cat_name {
                                rec.category_color = hex.clone();
                            }
                        }
                    }
                }
                DaemonResponse::Config { config: saved }
            }
            Err(error) => DaemonResponse::Error { error },
        },
        DaemonRequest::PlayChime { kind } => {
            usage_meter::play_chime_kind(&kind);
            DaemonResponse::Ok {
                message: format!("played {kind} chime"),
            }
        }
        DaemonRequest::OpenSideTerminal { remote_host, cwd } => spawn_native_session(
            state,
            Some(
                remote_host
                    .as_deref()
                    .filter(|h| !h.is_empty())
                    .map(|h| format!("ssh:{h}"))
                    .unwrap_or_else(|| "side-shell".into()),
            ),
            Some("side-terminal".into()),
            Some("shell".into()),
            None,
            None,
            cwd,
            Some(90),
            Some(36),
            None,
            None,
            None,
            remote_host,
            None,
            None,
        ),
        DaemonRequest::Kill { id } => {
            let was_mirrored = match state.lock() {
                Ok(mut guard) => {
                    if let Some(rec) = guard.sessions.remove(&id) {
                        let mirrored = rec.mirrored;
                        let closed_spec = rec.to_closed_spec();
                        if let Some(pty) = rec.pty {
                            pty.terminate();
                        } else if mirrored {
                            guard.dismissed_mirrors.insert(id.clone());
                        }
                        guard.closed_stack.push(closed_spec);
                        if guard.closed_stack.len() > 10 {
                            guard.closed_stack.remove(0);
                        }
                        guard.order.retain(|x| x != &id);
                        if guard.focused_id.as_deref() == Some(id.as_str()) {
                            guard.focused_id = guard.order.first().cloned();
                        }
                        guard.persist();
                        mirrored
                    } else {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if was_mirrored {
                let req_kind = if id.starts_with("terminal-") {
                    "closeTerminal"
                } else {
                    "closeAgent"
                };
                let _ = forward_mirrored_control(json!({
                    "request": req_kind,
                    "id": id,
                }));
            }
            DaemonResponse::Ok {
                message: "killed".into(),
            }
        }
        DaemonRequest::Shutdown => {
            shutdown.store(true, Ordering::SeqCst);
            DaemonResponse::Ok {
                message: "shutting down".into(),
            }
        }
    }
}

fn run_daemon(
    socket_path: &Path,
    gateway_addr: Option<String>,
    gateway_token: Option<String>,
) -> Result<(), String> {
    if let Some(parent) = socket_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("create runtime dir: {e}"))?;
        let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
    }
    if socket_path.exists() {
        if UnixStream::connect(socket_path).is_ok() {
            return Err(format!("lapisd already running at {}", socket_path.display()));
        }
        let _ = fs::remove_file(socket_path);
    }

    let listener = UnixListener::bind(socket_path)
        .map_err(|e| format!("bind {}: {e}", socket_path.display()))?;
    let _ = fs::set_permissions(socket_path, fs::Permissions::from_mode(0o600));
    listener
        .set_nonblocking(false)
        .map_err(|e| format!("set blocking: {e}"))?;

    let state_path = socket_path.with_file_name("daemon.state.json");
    let mut initial_state = DaemonState::new(Some(state_path));
    if mirror_enabled() {
        let initial_mirror = load_live_lapis_mirror();
        initial_state.apply_mirror_snapshot(initial_mirror, false);
    }
    let state = Arc::new(Mutex::new(initial_state));
    let shutdown = Arc::new(AtomicBool::new(false));

    if mirror_enabled() {
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        thread::spawn(move || {
            while !sd.load(Ordering::SeqCst) {
                for _ in 0..25 {
                    if sd.load(Ordering::SeqCst) {
                        return;
                    }
                    thread::sleep(Duration::from_millis(100));
                }
                let snapshot = load_live_lapis_mirror();
                if let Ok(mut guard) = st.lock() {
                    guard.apply_mirror_snapshot(snapshot, true);
                }
            }
        });
    }

    {
        // Working/idle for locally launched sessions, from PTY output.
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        thread::spawn(move || {
            while !sd.load(Ordering::SeqCst) {
                thread::sleep(Duration::from_millis(500));
                if let Ok(mut guard) = st.lock()
                    && guard.refresh_local_status(now_ms())
                    && guard.config.finish_sound
                {
                    usage_meter::play_chime_kind("finished");
                }
            }
        });
    }

    if let Some(addr) = gateway_addr {
        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        let dispatch: gateway::Dispatcher = Arc::new(move |req| handle_request(req, &st, &sd));
        match gateway::spawn_gateway(addr, gateway_token, dispatch) {
            Ok(bound) => eprintln!("lapisd gateway listening on http://{bound}"),
            Err(e) => eprintln!("lapisd gateway disabled (non-fatal): {e}"),
        }
    }

    for incoming in listener.incoming() {
        if shutdown.load(Ordering::SeqCst) {
            break;
        }
        match incoming {
            Ok(stream) => {
                let state = Arc::clone(&state);
                let shutdown = Arc::clone(&shutdown);
                let sock_wake = socket_path.to_path_buf();
                thread::spawn(move || {
                    let mut reader = BufReader::new(&stream);
                    let mut writer = &stream;
                    let mut line = String::new();
                    while let Ok(n) = reader.read_line(&mut line) {
                        if n == 0 {
                            break;
                        }
                        let trimmed = line.trim();
                        if trimmed.is_empty() {
                            line.clear();
                            continue;
                        }
                        let resp = match serde_json::from_str::<DaemonRequest>(trimmed) {
                            Ok(req) => handle_request(req, &state, &shutdown),
                            Err(e) => DaemonResponse::Error {
                                error: format!("invalid request JSON: {e}"),
                            },
                        };
                        if let Ok(encoded) = serde_json::to_string(&resp) {
                            let _ = writeln!(writer, "{encoded}");
                            let _ = writer.flush();
                        }
                        line.clear();
                        if shutdown.load(Ordering::SeqCst) {
                            let _ = UnixStream::connect(&sock_wake);
                            break;
                        }
                    }
                });
            }
            Err(e) => {
                eprintln!("lapisd accept error: {e}");
            }
        }
        if shutdown.load(Ordering::SeqCst) {
            break;
        }
    }

    if let Ok(mut guard) = state.lock() {
        for (_, rec) in guard.sessions.drain() {
            if let Some(pty) = rec.pty {
                pty.terminate();
            }
        }
    }
    let _ = fs::remove_file(socket_path);
    Ok(())
}

fn send_request(socket_path: &Path, req: &DaemonRequest) -> Result<DaemonResponse, String> {
    let mut stream = UnixStream::connect(socket_path)
        .map_err(|e| format!("connect {}: {e}", socket_path.display()))?;
    let payload = serde_json::to_string(req).map_err(|e| format!("serialize: {e}"))?;
    writeln!(stream, "{payload}").map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("read: {e}"))?;
    serde_json::from_str::<DaemonResponse>(line.trim())
        .map_err(|e| format!("parse response: {e}"))
}

fn take_flag(args: &mut Vec<String>, flag: &str) -> Option<String> {
    if let Some(pos) = args.iter().position(|a| a == flag)
        && pos + 1 < args.len()
    {
        let val = args.remove(pos + 1);
        args.remove(pos);
        return Some(val);
    }
    None
}

fn main() {
    let mut args: Vec<String> = env::args().skip(1).collect();
    let socket = take_flag(&mut args, "--socket")
        .map(PathBuf::from)
        .unwrap_or_else(default_socket_path);
    let gateway_addr = take_flag(&mut args, "--gateway");
    let gateway_token = take_flag(&mut args, "--token");
    let cmd = args.first().map(String::as_str).unwrap_or("help");

    let result: Result<(), String> = match cmd {
        "daemon" => run_daemon(&socket, gateway_addr, gateway_token),
        "ping" => send_request(&socket, &DaemonRequest::Ping).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "ls" => send_request(&socket, &DaemonRequest::List).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "sync-mirror" => send_request(&socket, &DaemonRequest::SyncMirror).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "tools" => send_request(&socket, &DaemonRequest::ProbeTools { force: true }).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "usage" => send_request(&socket, &DaemonRequest::GetUsage).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "conversations" => send_request(
            &socket,
            &DaemonRequest::ListConversations {
                query: args.get(1).cloned(),
                limit: Some(40),
            },
        )
        .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap())),
        "tab-pool" => {
            let pool = next_prompt::load_tab_pool();
            println!("{}", serde_json::to_string_pretty(&pool).unwrap());
            Ok(())
        }
        "spawn" => {
            let title = args.get(1).cloned();
            let program = args.get(2).cloned();
            let extra = if args.len() > 3 {
                Some(args[3..].to_vec())
            } else {
                None
            };
            send_request(
                &socket,
                &DaemonRequest::Spawn {
                    title,
                    category: None,
                    harness: None,
                    program,
                    args: extra,
                    cwd: None,
                    cols: Some(100),
                    rows: Some(32),
                    model: None,
                    effort: None,
                    conversation_path: None,
                    remote_host: None,
                    mode: None,
                },
            )
            .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "send" => {
            if args.len() < 3 {
                Err("usage: lapisd send <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Send {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "send-prompt" => {
            if args.len() < 3 {
                Err("usage: lapisd send-prompt <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::SendPrompt {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "capture" => {
            if args.len() < 2 {
                Err("usage: lapisd capture <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "judge" => {
            if args.len() < 2 {
                Err("usage: lapisd judge <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| {
                    if let DaemonResponse::Captured { id, text, .. } = r {
                        let verdict =
                            attention_judge::evaluate_live(&id, &id, "Turn finished", &text);
                        println!("{}", serde_json::to_string_pretty(&verdict).unwrap());
                    }
                })
            }
        }
        "predict" => (|| -> Result<(), String> {
            if args.len() < 2 {
                return Err("usage: lapisd predict <id>".into());
            }
            let target_id = args[1].clone();
            let pool = next_prompt::load_tab_pool();
            let entry = pool
                .first()
                .ok_or_else(|| "next-prompt tab pool is empty".to_string())?;
            let resp = send_request(
                &socket,
                &DaemonRequest::Transcript {
                    id: target_id.clone(),
                    max_items: Some(12),
                },
            )?;
            let excerpt = match resp {
                DaemonResponse::Transcript { items, .. } => items
                    .into_iter()
                    .map(|i| format!("[{:?}] {}", i.kind, i.text))
                    .collect::<Vec<_>>()
                    .join("\n"),
                other => return Err(format!("unexpected transcript response: {other:?}")),
            };
            let offer = turn_watcher::run_next_prompt_prediction(entry, &target_id, &excerpt);
            println!("{}", serde_json::to_string_pretty(&offer).unwrap());
            Ok(())
        })(),
        "render" => {
            if args.len() < 2 {
                Err("usage: lapisd render <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Render {
                        id: args[1].clone(),
                        since_revision: None,
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "transcript" => {
            if args.len() < 2 {
                Err("usage: lapisd transcript <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Transcript {
                        id: args[1].clone(),
                        max_items: Some(200),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "browser" => {
            let url = args.get(1).cloned().unwrap_or_default();
            send_request(&socket, &DaemonRequest::BrowserOpen { url })
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "import-lapis" => {
            let home = env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/tmp"));
            let ws_path = args
                .get(1)
                .map(PathBuf::from)
                .unwrap_or_else(|| home.join(".lapis/runtime/workspace.json"));
            match importer::read_lapis_workspace(&ws_path) {
                Ok(agents) => {
                    println!("{}", serde_json::to_string_pretty(&agents).unwrap());
                    Ok(())
                }
                Err(e) => Err(e),
            }
        }
        "resize" => {
            if args.len() < 4 {
                Err("usage: lapisd resize <id> <cols> <rows>".into())
            } else {
                match (args[2].parse::<u16>(), args[3].parse::<u16>()) {
                    (Ok(cols), Ok(rows)) => send_request(
                        &socket,
                        &DaemonRequest::Resize {
                            id: args[1].clone(),
                            cols,
                            rows,
                        },
                    )
                    .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap())),
                    _ => Err("invalid cols/rows".into()),
                }
            }
        }
        "kill" => {
            if args.len() < 2 {
                Err("usage: lapisd kill <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Kill {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "stop" => send_request(&socket, &DaemonRequest::Shutdown).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        _ => {
            println!(
                "lapisd [--socket PATH] [--gateway ADDR] [--token TOK] daemon|ping|ls|sync-mirror|tools|usage|conversations|spawn|send|send-prompt|capture|render|transcript|predict|judge|resize|browser|tab-pool|import-lapis|kill|stop"
            );
            Ok(())
        }
    };

    if let Err(err) = result {
        eprintln!("lapisd: {err}");
        process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;
    use std::net::TcpStream;

    #[test]
    fn spawns_real_pty_and_captures_ghostty_vt_output() {
        let session = PtySession::spawn(
            "test-1".into(),
            "echo-test".into(),
            "/bin/sh".into(),
            vec!["-c".into(), "printf 'lapis-rs-pty-ok\\n'; sleep 0.2".into()],
            "/tmp".into(),
            80,
            24,
        )
        .expect("spawn pty");

        let mut captured = String::new();
        for _ in 0..30 {
            thread::sleep(Duration::from_millis(25));
            captured = session.capture_plain().expect("capture");
            if captured.contains("lapis-rs-pty-ok") {
                break;
            }
        }
        assert!(
            captured.contains("lapis-rs-pty-ok"),
            "expected PTY output via libghostty-vt, got: {captured:?}"
        );
    }

    #[test]
    fn eight_session_concurrent_burst_soak_zero_dropped_bytes() {
        let mut sessions = Vec::new();
        for idx in 0..8 {
            let script = format!(
                "i=1; while [ $i -le 120 ]; do printf 'S{idx}-LINE-%03d\\n' $i; i=$((i+1)); done; printf 'S{idx}-END-OK\\n'; sleep 0.3"
            );
            let session = PtySession::spawn(
                format!("soak-{idx}"),
                format!("soak-{idx}"),
                "/bin/sh".into(),
                vec!["-c".into(), script],
                "/tmp".into(),
                80,
                24,
            )
            .expect("spawn soak pty");
            sessions.push((idx, session));
        }

        for (idx, session) in &sessions {
            let sentinel = format!("S{idx}-END-OK");
            let mut plain = String::new();
            for _ in 0..80 {
                thread::sleep(Duration::from_millis(25));
                plain = session.capture_plain().expect("capture");
                if plain.contains(&sentinel) {
                    break;
                }
            }
            assert!(
                plain.contains(&sentinel),
                "session {idx} missed end sentinel {sentinel}: {plain:?}"
            );
            let (rev, frame) = session.render_frame(None).expect("render");
            assert!(rev > 1 && frame.is_some());
            let (rev2, unchanged) = session.render_frame(Some(rev)).expect("unchanged");
            assert_eq!(rev, rev2);
            assert!(unchanged.is_none());
        }
    }

    #[test]
    fn category_crud_reopen_closed_and_gateway_work_end_to_end() {
        let state = Arc::new(Mutex::new(DaemonState::new(None)));
        let shutdown = Arc::new(AtomicBool::new(false));
        let spawned = handle_request(
            DaemonRequest::Spawn {
                title: Some("gw".into()),
                category: Some("apps".into()),
                harness: Some("agy".into()),
                program: Some("/bin/sh".into()),
                args: Some(vec!["-c".into(), "sleep 0.5".into()]),
                cwd: Some("/tmp".into()),
                cols: Some(80),
                rows: Some(24),
                model: Some("gemini-4-neon-xhigh".into()),
                effort: Some("xhigh".into()),
                conversation_path: None,
                remote_host: None,
                mode: None,
            },
            &state,
            &shutdown,
        );
        let sid = match spawned {
            DaemonResponse::Spawned { session } => {
                assert_eq!((session.model.as_str(), session.effort.as_str()), ("Neon", "xhigh"));
                assert!(!session.category_color.is_empty());
                assert!(!session.mirrored);
                session.id
            }
            other => panic!("expected Spawned, got {other:?}"),
        };

        assert!(matches!(
            handle_request(
                DaemonRequest::CreateCategory {
                    name: "research".into(),
                    color: Some("#b69cff".into()),
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(
                DaemonRequest::MoveSession {
                    id: sid.clone(),
                    category: "research".into(),
                    index: None,
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(
                DaemonRequest::Scroll {
                    id: sid.clone(),
                    delta: -3,
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));

        let ack = handle_request(
            DaemonRequest::DraftPrompt {
                id: sid.clone(),
                text: "ship it".into(),
            },
            &state,
            &shutdown,
        );
        match ack {
            DaemonResponse::PromptAck { sha256, sent, .. } => {
                assert!(!sent);
                assert_eq!(sha256, sha256_hex(b"ship it"));
            }
            other => panic!("expected PromptAck, got {other:?}"),
        }

        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        let bound = gateway::spawn_gateway(
            "127.0.0.1:0".into(),
            Some("secret-tok".into()),
            Arc::new(move |r| handle_request(r, &st, &sd)),
        )
        .expect("spawn gateway");

        let mut stream = TcpStream::connect(bound).expect("connect gateway");
        stream
            .write_all(b"GET /api/sessions HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer secret-tok\r\n\r\n")
            .unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("200 OK"), "got: {resp}");
        assert!(resp.contains(&sid), "expected session id in gateway body: {resp}");

        // Kill and reopen closed agent
        assert!(matches!(
            handle_request(DaemonRequest::Kill { id: sid }, &state, &shutdown),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(DaemonRequest::ReopenClosed, &state, &shutdown),
            DaemonResponse::Spawned { .. }
        ));
    }

    #[test]
    fn mirrored_ping_acknowledgement_persists_across_snapshots_and_restart() {
        let dir = env::temp_dir().join(format!("lapis-ack-test-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let state_path = dir.join("daemon.state.json");

        let make_mirror = |id: &str, needed_at_ms: u64, status: &str| MirroredSession {
            id: id.into(),
            title: id.into(),
            category: "apps".into(),
            category_color: "#6fa6ff".into(),
            harness: "agy".into(),
            program: "agy".into(),
            cwd: "/tmp".into(),
            model: "Neon".into(),
            effort: "high".into(),
            view_mode: "thread".into(),
            status: status.into(),
            needs_me: true,
            unseen: true,
            judge_reason: "Done".into(),
            conversation_path: String::new(),
            remote_host: String::new(),
            context_tokens: 0,
            context_window: 0,
            offer: None,
            attention_requests: Vec::new(),
            turn_started_at_ms: 0,
            needed_at_ms,
            queue_mode: "queue".into(),
        };

        let now = now_ms();
        let recent = now.saturating_sub(5_000);
        let stale_old = now.saturating_sub(2 * 60 * 60 * 1000);

        let mut ds = DaemonState::new(Some(state_path.clone()));
        ds.apply_mirror_snapshot(
            vec![
                make_mirror("m-recent", recent, "idle"),
                make_mirror("m-stale", stale_old, "idle"),
                make_mirror("m-other", recent, "idle"),
            ],
            false,
        );
        // Focused session m-recent and >15m pre-boot stale m-stale are clean; m-other stays unseen.
        assert!(!ds.sessions["m-recent"].unseen);
        assert!(!ds.sessions["m-stale"].unseen);
        assert!(ds.sessions["m-other"].unseen);

        // Focusing m-other clears it and keeps it cleared across subsequent mirror polls + restarts.
        let state = Arc::new(Mutex::new(ds));
        let shutdown = Arc::new(AtomicBool::new(false));
        assert!(matches!(
            handle_request(
                DaemonRequest::FocusAgent {
                    id: "m-other".into()
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        {
            let mut g = state.lock().unwrap();
            g.apply_mirror_snapshot(
                vec![
                    make_mirror("m-recent", recent, "idle"),
                    make_mirror("m-other", recent, "idle"),
                ],
                false,
            );
            assert!(!g.sessions["m-other"].unseen);
            assert!(!g.sessions["m-other"].needs_me);
        }

        // Simulate restart loading persisted acknowledged_at_ms
        let mut reloaded = DaemonState::new(Some(state_path.clone()));
        reloaded.apply_mirror_snapshot(vec![make_mirror("m-other", recent, "idle")], false);
        assert!(!reloaded.sessions["m-other"].unseen);

        // Genuine newer turn (newer timestamp) surfaces cleanly until cleared via MarkAllSeen
        let newer = now_ms() + 10_000;
        reloaded.focused_id = Some("m-recent".into());
        reloaded.apply_mirror_snapshot(
            vec![
                make_mirror("m-recent", recent, "idle"),
                make_mirror("m-other", newer, "idle"),
            ],
            false,
        );
        assert!(reloaded.sessions["m-other"].unseen);
        let state2 = Arc::new(Mutex::new(reloaded));
        assert!(matches!(
            handle_request(DaemonRequest::MarkAllSeen, &state2, &shutdown),
            DaemonResponse::Ok { .. }
        ));
        assert!(!state2.lock().unwrap().sessions["m-other"].unseen);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn resolve_agy_model_and_override_prevent_mirror_snapback() {
        assert_eq!(
            resolve_agy_model_id("Hydrogen", "Hydrogen", "Medium").as_deref(),
            Some("gemini-4-hydrogen-medium")
        );
        assert_eq!(
            resolve_agy_model_id("gemini-4-neon-high", "Neon", "High").as_deref(),
            Some("gemini-4-neon-high")
        );
        assert_eq!(
            resolve_agy_model_id("Carbon", "Carbon", "xhigh").as_deref(),
            Some("gemini-4-carbon-high")
        );
        assert_eq!(
            resolve_agy_model_id("Opus 5.5", "Opus 5.5", "medium").as_deref(),
            Some("claude-opus-5-5-medium")
        );

        let stale = MirroredSession {
            id: "s-agy".into(),
            title: "Test".into(),
            category: "General".into(),
            category_color: "".into(),
            harness: "agy".into(),
            program: "agy".into(),
            cwd: "/tmp".into(),
            model: "Neon".into(),
            effort: "High".into(),
            view_mode: "visual".into(),
            status: "idle".into(),
            needs_me: false,
            unseen: false,
            judge_reason: "".into(),
            conversation_path: "".into(),
            remote_host: "".into(),
            context_tokens: 0,
            context_window: 1_000_000,
            offer: None,
            attention_requests: vec![],
            turn_started_at_ms: 0,
            needed_at_ms: 0,
            queue_mode: "queue".into(),
        };
        let mut rec = SessionRecord::from_mirrored(stale.clone(), false);
        rec.model = "Hydrogen".into();
        rec.effort = "Medium".into();
        rec.model_override = Some(("Hydrogen".into(), "Medium".into(), now_ms()));

        // Mirror still reports stale Neon/High -> override must hold.
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false);
        assert_eq!(rec.model, "Hydrogen");
        assert_eq!(rec.effort, "Medium");
        assert!(rec.model_override.is_some());

        // Mirror catches up to Hydrogen/Medium -> override clears cleanly.
        let mut caught_up = stale;
        caught_up.model = "Hydrogen".into();
        caught_up.effort = "Medium".into();
        let _ = rec.update_from_mirrored(caught_up, None, 0, false);
        assert_eq!(rec.model, "Hydrogen");
        assert_eq!(rec.effort, "Medium");
        assert!(rec.model_override.is_none());
    }

    #[test]
    fn consume_offer_suppresses_stale_mirror_until_offer_changes() {
        let stale_offer = OfferInfo {
            key: "offer-1".into(),
            text: "run tests".into(),
            author: "assistant".into(),
            seen: false,
        };
        let mut stale = MirroredSession {
            id: "s-offer".into(),
            title: "Offer".into(),
            category: "General".into(),
            category_color: "".into(),
            harness: "codex".into(),
            program: "codex".into(),
            cwd: "/tmp".into(),
            model: "GPT".into(),
            effort: "high".into(),
            view_mode: "thread".into(),
            status: "idle".into(),
            needs_me: true,
            unseen: true,
            judge_reason: "".into(),
            conversation_path: "".into(),
            remote_host: "".into(),
            context_tokens: 0,
            context_window: 200_000,
            offer: Some(stale_offer.clone()),
            attention_requests: vec![],
            turn_started_at_ms: 0,
            needed_at_ms: 0,
            queue_mode: "queue".into(),
        };
        let mut rec = SessionRecord::from_mirrored(stale.clone(), false);
        rec.consume_offer(None);
        assert!(rec.offer.is_none());
        assert_eq!(rec.suppressed_offer_key.as_deref(), Some("offer-1"));

        // Mirror still carries stale offer-1 -> stays suppressed.
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false);
        assert!(rec.offer.is_none());

        // Mirror clears offer, then later emits a new offer-2 -> surfaces normally.
        stale.offer = None;
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false);
        assert!(rec.suppressed_offer_key.is_none());

        stale.offer = Some(OfferInfo {
            key: "offer-2".into(),
            text: "push changes".into(),
            author: "assistant".into(),
            seen: false,
        });
        let _ = rec.update_from_mirrored(stale, None, 0, false);
        assert_eq!(rec.offer.as_ref().map(|o| o.key.as_str()), Some("offer-2"));
    }
}
