use crate::chime;
use crate::config;
use crate::mirror::MirroredSession;
use crate::palette::{category_color_by_order, resolve_color_hex};
use crate::pty;
use crate::session::{ClosedAgentSpec, PersistedState, SavedSession, SessionRecord, now_ms};
use crate::transcript_locator;
use crate::turn_watcher;
use lapis_core::{CategoryMetaDto, LapisConfigDto, PROTOCOL_VERSION, SessionInfo};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;

pub(crate) struct DaemonState {
    pub(crate) sessions: HashMap<String, SessionRecord>,
    pub(crate) order: Vec<String>,
    pub(crate) categories: Vec<CategoryMetaDto>,
    pub(crate) closed_stack: Vec<ClosedAgentSpec>,
    pub(crate) dismissed_mirrors: HashSet<String>,
    pub(crate) acknowledged_at_ms: HashMap<String, u64>,
    pub(crate) started_at_ms: u64,
    pub(crate) focused_id: Option<String>,
    pub(crate) browser_url: Option<String>,
    pub(crate) state_path: Option<PathBuf>,
    pub(crate) config: LapisConfigDto,
}

impl DaemonState {
    #[cfg(test)]
    pub(crate) fn new(state_path: Option<PathBuf>) -> Self {
        Self::load_for_daemon(state_path).0
    }

    pub(crate) fn load_for_daemon(
        state_path: Option<PathBuf>,
    ) -> (Self, Vec<SavedSession>, Option<String>) {
        let cfg = config::load_config();
        let persisted = state_path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .and_then(|raw| serde_json::from_str::<PersistedState>(&raw).ok());
        let (saved_sessions, acknowledged_at_ms, dismissed_mirrors, saved_focused_id) = persisted
            .map(|p| {
                (
                    p.sessions,
                    p.acknowledged_at_ms,
                    p.dismissed_mirrors,
                    p.focused_id,
                )
            })
            .unwrap_or_default();
        let state = Self {
            sessions: HashMap::new(),
            order: Vec::new(),
            categories: Vec::new(),
            closed_stack: Vec::new(),
            dismissed_mirrors,
            acknowledged_at_ms,
            started_at_ms: now_ms(),
            focused_id: None,
            browser_url: None,
            state_path,
            config: cfg,
        };
        (state, saved_sessions, saved_focused_id)
    }

    pub(crate) fn acknowledge_session(&mut self, id: &str) {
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
    pub(crate) fn refresh_local_status(&mut self, now: u64) -> bool {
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

    pub(crate) fn acknowledge_all(&mut self) {
        let ids: Vec<String> = self.sessions.keys().cloned().collect();
        for id in ids {
            self.acknowledge_session(&id);
        }
    }

    pub(crate) fn ensure_category(&mut self, name: &str, explicit_color: Option<&str>) -> String {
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

    pub(crate) fn list(&self) -> Vec<SessionInfo> {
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
        out.sort_by_key(|s| {
            cat_rank
                .get(s.category.as_str())
                .copied()
                .unwrap_or(usize::MAX)
        });
        out
    }

    pub(crate) fn apply_mirror_snapshot(
        &mut self,
        mirrored: Vec<MirroredSession>,
        notify_chime: bool,
    ) {
        let cpp_alive = cfg!(test) || crate::mirror::cpp_lapis_daemon_alive();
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
                        cpp_alive,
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
            chime::play_chime_kind("finished");
        }
    }

    pub(crate) fn persist(&self) {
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
            dismissed_mirrors: self.dismissed_mirrors.clone(),
            focused_id: self.focused_id.clone(),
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

pub(crate) fn mirror_enabled() -> bool {
    !cfg!(test) && env::var("LAPIS_NEXT_DISABLE_MIRROR").ok().as_deref() != Some("1")
}
