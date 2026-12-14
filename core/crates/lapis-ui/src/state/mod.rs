mod editing;
mod keys;
pub mod picker;
mod pointer;
mod responses;
mod uploads;
use crate::{
    daemon::{Desktop, Event, Job, Selection, Snapshot},
    picker::Picker,
};
use lapis_core::{
    DaemonRequest as Q, DaemonResponse as R, HarnessCatalogDto as Group, OfferInfo, SessionInfo,
};
use rune::{TextEdit, Tx, Waker};
use std::{
    collections::{HashMap, HashSet},
    time::{Duration, Instant},
};

#[derive(Clone, Debug)]
pub struct OptimisticPrompt {
    pub id: String,
    pub text: String,
    pub baseline_total: usize,
    pub baseline_prompts: usize,
    pub sent_at: Instant,
    pub confirmed: bool,
}

pub fn fallback() -> Vec<Group> {
    serde_json::from_str(include_str!("../../assets/catalog.json")).expect("bundled catalog")
}
pub fn canonical(id: &str) -> &str {
    match id {
        "antigravity" => "agy",
        "claude-code" | "claude code" => "claude",
        "open-code" => "opencode",
        _ => id,
    }
}

#[derive(Default)]
pub struct State {
    pub data: Snapshot,
    pub groups: Vec<Group>,
    pub machines: Vec<String>,
    pub deferred: Option<(Vec<Group>, Vec<String>)>,
    pub panel: Option<Picker>,
    pub editor: TextEdit,
    pub open: HashSet<String>,
    pub terminal: bool,
    pub focused: std::sync::Arc<std::sync::atomic::AtomicBool>,
    pub voice: Option<f32>,
    pub level: Option<rune::Live<f32>>,
    pub files: crate::ui::media::Files,
    pub images: Option<rune::ImageCache>,
    pub player: Option<(String, rune::Player)>,
    pub wake: Option<Waker>,
    pub config: lapis_core::LapisConfigDto,
    pub dialog: crate::modals::Dialog,
    pub term: crate::terminal::Terminal,
    pub hover: bool,
    pub commands: Vec<lapis_core::SlashCommandDto>,
    pub slash_index: usize,
    pub recalled: Option<(usize, String)>,
    pub slash_source: String,
    pub slash_hidden: bool,
    pub filled: Option<String>,
    pub config_loaded: bool,
    awake: responses::Awake,
    pub notice: String,
    pub sample_elapsed: Option<u64>,
    uploads: Option<uploads::Worker>,
    pub desktop: Option<Desktop>,
    pub seen: HashSet<String>,
    pub dismissed_offers: HashSet<String>,
    pub optimistic_prompts: HashMap<String, Vec<OptimisticPrompt>>,
    pub optimistic_working: HashMap<String, (Instant, usize)>,
    next_optimistic_id: u64,
    pub collapsed: HashSet<String>,
    drafts: HashMap<String, TextEdit>,
    pending: HashSet<String>,
    offline: String,
    fetching: bool,
    next_read: f64,
    initial_focus: bool,
    limit: usize,
}
impl State {
    pub fn new() -> Self {
        Self {
            groups: fallback(),
            machines: vec!["This Mac".into()],
            limit: 128,
            ..Self::default()
        }
    }

    pub fn current(&self) -> Option<&SessionInfo> {
        self.data
            .sessions
            .iter()
            .find(|s| s.id == self.data.selected)
    }
    pub fn is_working(&self) -> bool {
        let Some(a) = self.current() else {
            return false;
        };
        let h = &self.data.history;
        if !h.live_reply.is_empty() {
            return true;
        }
        if let Some((at, reply_count)) = self.optimistic_working.get(&a.id) {
            let current_replies = h
                .items
                .iter()
                .filter(|i| i.kind == lapis_core::TranscriptKind::Reply)
                .count();
            if at.elapsed() < Duration::from_secs(10) && current_replies <= *reply_count {
                return true;
            }
        }
        if a.status != "working" {
            return false;
        }
        if !self.sending()
            && self.optimistic_prompts.get(&a.id).is_none_or(Vec::is_empty)
            && h.steps == 0
            && h.thought.is_empty()
            && matches!(
                h.items.last().map(|i| i.kind),
                Some(lapis_core::TranscriptKind::Reply | lapis_core::TranscriptKind::Media)
            )
        {
            return false;
        }
        true
    }
    pub fn catalog(&mut self, groups: Vec<Group>, hosts: Vec<String>) {
        let mut resolved = fallback();
        for mut g in groups {
            g.id = canonical(&g.id).to_string();
            g.models.retain(|m| !m.id.is_empty());
            if let Some(base) = resolved.iter_mut().find(|b| b.id == g.id) {
                if g.models.is_empty() {
                    continue;
                }
                for m in &mut g.models {
                    let known = base.models.iter().find(|b| b.id == m.id);
                    if m.efforts.is_empty() {
                        m.efforts = known
                            .or(base.models.first())
                            .map(|b| b.efforts.clone())
                            .unwrap_or_default();
                    }
                    if m.label.is_empty() || m.label == m.id {
                        m.label = known
                            .map(|b| b.label.clone())
                            .unwrap_or_else(|| m.id.clone())
                    }
                    if !m.efforts.contains(&m.default_effort) {
                        m.default_effort = m.efforts.first().cloned().unwrap_or_default();
                    }
                }
                if g.label.is_empty() {
                    g.label = base.label.clone()
                }
                *base = g;
            } else if !g.models.is_empty() {
                resolved.push(g)
            }
        }
        self.groups = resolved;
        self.machines.truncate(1);
        self.machines.extend(hosts);
    }
    pub fn model_name(&self) -> String {
        let Some(s) = self.current() else {
            return "Model".into();
        };
        let group = self.groups.iter().find(|g| g.id == canonical(&s.harness));
        if s.model.is_empty() {
            return group
                .map(|g| g.label.clone())
                .unwrap_or_else(|| s.harness.clone());
        }
        group
            .and_then(|g| {
                g.models
                    .iter()
                    .find(|m| m.id.eq_ignore_ascii_case(&s.model))
            })
            .map(|m| m.label.clone())
            .unwrap_or_else(|| s.model.clone())
    }
    pub fn offer(&self) -> Option<&OfferInfo> {
        if !self.editor.text.is_empty() || self.terminal {
            return None;
        }
        self.current()?
            .offer
            .as_ref()
            .filter(|o| !o.seen && !o.text.is_empty() && !self.dismissed_offers.contains(&o.key))
    }
    pub fn dismiss_offer_and_focus(&mut self, tx: &mut Tx) {
        if let Some(o) = self.offer().cloned() {
            self.dismissed_offers.insert(o.key.clone());
            if self.desktop.is_some() {
                self.action(Q::MarkOfferSeen {
                    id: self.data.selected.clone(),
                    key: o.key,
                });
            }
        }
        tx.focus("composer", false);
    }
    fn selection(&self) -> Selection {
        Selection {
            prefer_working: false,
            id: self.data.selected.clone(),
            terminal: self.terminal,
            streaming: !self.terminal && self.is_working(),
            limit: self.limit,
            peer: self.term.peer.clone().filter(|_| !self.term.zoom),
        }
    }
    fn reconcile_optimistic(
        &mut self,
        id: &str,
        items: &[lapis_core::TranscriptItem],
        total_items: usize,
    ) {
        let effective_total = total_items.max(items.len());
        if let Some(list) = self.optimistic_prompts.get_mut(id) {
            let prompt_texts: Vec<&str> = items
                .iter()
                .filter(|i| i.kind == lapis_core::TranscriptKind::Prompt)
                .map(|i| i.text.trim())
                .collect();
            let total_prompts = prompt_texts.len();
            // Track matched item indices so duplicate user messages sent back-to-back
            // only reconcile one optimistic bubble per real transcript item.
            let mut matched_indices: HashSet<usize> = HashSet::new();
            list.retain(|opt| {
                if opt.sent_at.elapsed() >= Duration::from_secs(30) {
                    return false;
                }
                let needle = opt.text.trim();
                // Primary check: inspect the newly appended tail of the transcript
                // using monotonic `total_items`, immune to 128-item window eviction.
                let new_count = effective_total.saturating_sub(opt.baseline_total);
                if new_count > 0 {
                    let tail_start = items.len().saturating_sub(new_count);
                    if let Some(rel) =
                        items[tail_start..]
                            .iter()
                            .enumerate()
                            .find_map(|(i, item)| {
                                let abs = tail_start + i;
                                (item.kind == lapis_core::TranscriptKind::Prompt
                                    && item.text.trim() == needle
                                    && !matched_indices.contains(&abs))
                                .then_some(abs)
                            })
                    {
                        matched_indices.insert(rel);
                        return false;
                    }
                }
                // Fallback when a transcript rewrites in place without growing `total_items`.
                let start = opt.baseline_prompts.min(total_prompts);
                !prompt_texts[start..].contains(&needle)
            });
            if list.is_empty() {
                self.optimistic_prompts.remove(id);
            }
        }
        if let Some((at, reply_count)) = self.optimistic_working.get(id).copied() {
            let current_replies = items
                .iter()
                .filter(|i| i.kind == lapis_core::TranscriptKind::Reply)
                .count();
            let daemon_working = self
                .data
                .sessions
                .iter()
                .any(|s| s.id == id && s.status == "working");
            if current_replies > reply_count
                || daemon_working
                || at.elapsed() >= Duration::from_secs(10)
            {
                self.optimistic_working.remove(id);
            }
        }
    }
    fn swap_editor(&mut self, id: &str) {
        let next = self.drafts.remove(id).unwrap_or_default();
        self.drafts.insert(
            self.data.selected.clone(),
            std::mem::replace(&mut self.editor, next),
        );
        self.open.clear();
        self.player = None;
        self.limit = 128;
        self.filled = None;
        self.recalled = None;
        self.commands.clear();
        self.slash_source.clear();
        self.term.find = false;
    }
    pub fn select(&mut self, id: String, tx: &mut Tx) {
        if let Some(session) = self.data.sessions.iter().find(|a| a.id == id) {
            self.collapsed.remove(&session.category);
        }
        if self.term.peer.as_ref() == Some(&id) {
            self.term.peer = Some(self.data.selected.clone());
            self.data.peer = self.data.history.terminal.take();
            self.term.zoom = false;
        }
        self.action(Q::FocusAgent { id: id.clone() });
        if self.data.selected != id {
            self.swap_editor(&id);
            self.seen.insert(id.clone());
            self.data.selected = id;
            self.data.history = Default::default();
            self.terminal = self
                .current()
                .is_some_and(|s| s.harness == "shell" || s.view_mode == "terminal");
            self.next_read = 0.;
            self.notice.clear();
        }
        if self.terminal {
            tx.blur()
        } else {
            tx.focus_when_shown("composer", false);
        }
        tx.scroll_into_view(format!("session-{}", self.data.selected));
        tx.wake_after(Duration::from_millis(1));
    }
    pub fn toggle_terminal(&mut self, tx: &mut Tx) {
        self.terminal = !self.terminal;
        self.term.find = false;
        if let Some(session) = self
            .data
            .sessions
            .iter_mut()
            .find(|x| x.id == self.data.selected)
        {
            session.view_mode = if self.terminal { "terminal" } else { "thread" }.into()
        }
        self.action(Q::SetViewMode {
            id: self.data.selected.clone(),
            mode: if self.terminal { "terminal" } else { "thread" }.into(),
        });
        if self.terminal {
            tx.blur();
        } else {
            tx.focus_when_shown("composer", false);
        }
        self.next_read = 0.;
        tx.wake_after(Duration::from_millis(1));
    }
    pub fn older(&mut self) {
        self.limit = self.limit.saturating_add(128);
        self.next_read = 0.;
    }
    pub fn status(&self) -> &str {
        if self.attaching() && self.notice.is_empty() {
            return "Attaching…";
        }
        if self.notice.is_empty() {
            &self.offline
        } else {
            &self.notice
        }
    }
    pub fn sending(&self) -> bool {
        self.pending.contains(&self.data.selected)
    }
    pub fn submit(&mut self, tx: &mut Tx) {
        let id = self.data.selected.clone();
        if id.is_empty() || self.editor.text.trim().is_empty() || self.sending() {
            return;
        }
        self.send(false, tx)
    }
    pub fn send(&mut self, now: bool, tx: &mut Tx) {
        let id = self.data.selected.clone();
        let text = self.editor.text.clone();
        if self.sending() || id.is_empty() || text.trim().is_empty() {
            return;
        }
        if self.action(if now {
            Q::SendNow {
                id: id.clone(),
                text: text.clone(),
            }
        } else {
            Q::SendPrompt {
                id: id.clone(),
                text: text.clone(),
            }
        }) {
            let baseline_total = self.data.history.total.max(self.data.history.items.len());
            let baseline_prompts = self
                .data
                .history
                .items
                .iter()
                .filter(|i| i.kind == lapis_core::TranscriptKind::Prompt)
                .count();
            let reply_count = self
                .data
                .history
                .items
                .iter()
                .filter(|i| i.kind == lapis_core::TranscriptKind::Reply)
                .count();
            self.next_optimistic_id = self.next_optimistic_id.wrapping_add(1);
            self.optimistic_prompts
                .entry(id.clone())
                .or_default()
                .push(OptimisticPrompt {
                    id: format!("opt-{}", self.next_optimistic_id),
                    text: text.trim().to_string(),
                    baseline_total,
                    baseline_prompts,
                    sent_at: Instant::now(),
                    confirmed: false,
                });
            self.optimistic_working
                .insert(id.clone(), (Instant::now(), reply_count));
            self.editor.replace_text("");
            self.filled = None;
            self.recalled = None;
            self.slash_hidden = false;
            self.pending.insert(id);
            self.next_read = 0.;
            tx.scroll_to_bottom("thread");
            tx.wake_after(Duration::from_millis(1));
        }
    }
    pub fn action(&mut self, q: Q) -> bool {
        if self
            .desktop
            .as_ref()
            .is_some_and(|d| d.jobs.send(Job::Action(Box::new(q))).is_ok())
        {
            self.notice.clear();
            true
        } else {
            self.notice = "Read-only preview".into();
            false
        }
    }
    pub fn setup(&mut self, wake: Waker) {
        let level = rune::Live::new(0.);
        self.level = Some(level.clone());
        self.wake = Some(wake.clone());
        self.images = Some(rune::ImageCache::new(wake.clone()));
        self.desktop = Desktop::start(wake.clone(), level, self.focused.clone());
        if self.desktop.is_some() {
            self.uploads = Some(uploads::Worker::start(
                lapis_core::runtime_dir().join("uploads"),
                wake,
            ));
        }
    }

    pub fn window_focus(&mut self, focused: bool, tx: &mut Tx) {
        self.focused
            .store(focused, std::sync::atomic::Ordering::Release);
        if focused {
            if !self.terminal
                && self.panel.is_none()
                && self.dialog.kind == crate::modals::Modal::Closed
            {
                tx.focus_when_shown("composer", false);
            }
        } else {
            self.voice = None;
            if let Some(level) = &self.level {
                level.set(0.);
            }
        }
    }

    fn apply(&mut self, event: Event, tx: &mut Tx) -> bool {
        match event {
            Event::Attached(result) => self.attach(result),
            Event::PastedText(text) => self.finish_upload(Ok(text)),
            Event::PickedFolder(path) => {
                if let Some(p) = self.panel.as_mut()
                    && p.launcher
                    && p.machine == 0
                {
                    p.folder
                        .replace_text(picker::shorten(&path.to_string_lossy()));
                }
            }
            Event::Voice(level) => {
                self.voice =
                    level.filter(|_| self.focused.load(std::sync::atomic::Ordering::Acquire));
            }
            Event::Catalog(groups, hosts) => {
                if self.panel.is_some() {
                    // Keep row indices stable while the picker is open.
                    self.deferred = Some((groups, hosts));
                    return false;
                }
                self.catalog(groups, hosts)
            }
            Event::Refresh(sel, result) => {
                self.fetching = false;
                if sel.id != self.data.selected
                    || sel.terminal != self.terminal
                    || sel.limit != self.limit
                    || sel.peer != self.term.peer.clone().filter(|_| !self.term.zoom)
                {
                    self.next_read = 0.;
                    return false;
                }
                match *result {
                    Ok(data) if data.frames_only => {
                        let changed = self.data.peer != data.peer
                            || (sel.terminal
                                && (self.data.history.terminal != data.history.terminal
                                    || self.data.history.error != data.history.error));
                        self.data.peer = data.peer;
                        if sel.terminal {
                            self.data.history.terminal = data.history.terminal;
                            self.data.history.error = data.history.error;
                        }
                        return changed;
                    }
                    Ok(data) if data.transcript_only => {
                        let selected = self.data.selected.clone();
                        self.reconcile_optimistic(
                            &selected,
                            &data.history.items,
                            data.history.total,
                        );
                        let changed = self.data.history != data.history || self.is_working();
                        self.data.history = data.history;
                        return changed;
                    }
                    Ok(data) => {
                        if self.offline.is_empty() && self.data == data && !self.is_working() {
                            return false;
                        }
                        self.offline.clear();
                        if self.data.selected != data.selected {
                            if self.panel.as_ref().is_some_and(|p| !p.launcher) {
                                self.dismiss(tx)
                            }
                            self.swap_editor(&data.selected);
                            self.terminal = data.sessions.iter().any(|a| {
                                a.id == data.selected
                                    && (a.harness == "shell" || a.view_mode == "terminal")
                            });
                            if self.terminal {
                                self.next_read = 0.;
                            }
                            tx.scroll_into_view(format!("session-{}", data.selected));
                        }
                        for s in &data.sessions {
                            if !s.unseen {
                                self.seen.remove(&s.id);
                            }
                        }
                        if self.term.peer.as_ref().is_some_and(|id| {
                            id == &data.selected || !data.sessions.iter().any(|x| &x.id == id)
                        }) {
                            self.term.peer = None;
                        }
                        self.term.sent.retain(|id, size| {
                            let dims = if id == &data.selected {
                                data.history.terminal.as_ref().map(|f| (f.cols, f.rows))
                            } else if self.term.peer.as_deref() == Some(id.as_str()) {
                                data.peer.as_ref().map(|f| (f.cols, f.rows))
                            } else {
                                None
                            };
                            data.sessions
                                .iter()
                                .any(|s| &s.id == id && dims.unwrap_or((s.cols, s.rows)) != *size)
                        });
                        let selected = data.selected.clone();
                        let items_clone = data.history.items.clone();
                        let total_items = data.history.total;
                        self.data = data;
                        self.reconcile_optimistic(&selected, &items_clone, total_items);
                        self.update_awake();
                    }
                    Err(e) => {
                        self.term.sent.clear();
                        self.offline = format!("Cannot read lapisd · {e}");
                        self.update_awake();
                    }
                }
            }
            Event::Done(request, result) => {
                let (request, result) = (*request, *result);
                self.next_read = 0.;
                self.response(&request, &result, tx);
                if let Q::SendPrompt { id, text } | Q::SendNow { id, text } = &request {
                    self.pending.remove(id);
                    if matches!(&result,Ok(R::PromptAck{id:confirmed,sent:true,..}) if confirmed==id)
                    {
                        if let Some(list) = self.optimistic_prompts.get_mut(id)
                            && let Some(opt) = list
                                .iter_mut()
                                .rev()
                                .find(|o| !o.confirmed && o.text == text.trim())
                        {
                            opt.confirmed = true;
                        }
                    } else {
                        if let Some(list) = self.optimistic_prompts.get_mut(id)
                            && let Some(pos) = list
                                .iter()
                                .rposition(|o| !o.confirmed && o.text == text.trim())
                        {
                            list.remove(pos);
                        }
                        self.optimistic_working.remove(id);
                        let editor = if self.data.selected == *id {
                            Some(&mut self.editor)
                        } else {
                            self.drafts.get_mut(id)
                        };
                        if let Some(editor) = editor
                            && editor.text.is_empty()
                        {
                            editor.replace_text(text);
                        }
                        if result.is_ok() {
                            self.notice = "Delivery unconfirmed. Your draft was kept.".into();
                        }
                    }
                }
                if let Err(e) = result {
                    let legacy_patch = matches!(request, Q::PatchConfig { .. })
                        && e.to_string().contains("patchConfig");
                    if !legacy_patch {
                        self.notice = e.to_string();
                    }
                }
            }
        }
        true
    }
    pub fn poll(&mut self, now: f64, tx: &mut Tx) -> bool {
        if self.desktop.is_none() {
            return false;
        }
        let mut changed = self.player.as_ref().is_some_and(|(_, p)| p.is_playing());
        while let Some(event) = self.desktop.as_ref().and_then(|d| d.events.try_recv().ok()) {
            changed |= self.apply(event, tx);
        }
        while let Some(event) = self.uploads.as_ref().and_then(|w| w.events.try_recv().ok()) {
            changed |= self.apply(event, tx);
        }
        if let Some(event) = self
            .panel
            .as_ref()
            .and_then(|p| p.folder_result.as_ref()?.try_recv().ok())
        {
            changed |= self.apply(event, tx);
        }
        self.request_commands();
        if !self.initial_focus {
            self.initial_focus = true;
            tx.focus_when_shown("composer", false);
        } else if !self.terminal
            && self.panel.is_none()
            && self.dialog.kind == crate::modals::Modal::Closed
            && tx.focused().is_some_and(|key| key != "composer")
        {
            tx.focus_when_shown("composer", false);
        }
        if !self.fetching && now >= self.next_read {
            let interval = if self.terminal || self.term.peer.is_some() && !self.term.zoom {
                0.055
            } else if self.is_working() || self.current().is_some_and(|s| s.status == "working") {
                0.08
            } else {
                2.0
            };
            self.next_read = now + interval;
            self.fetching = self
                .desktop
                .as_ref()
                .unwrap()
                .jobs
                .send(Job::Read(self.selection()))
                .is_ok();
        }
        tx.wake_after(Duration::from_secs_f64(
            (self.next_read - now).clamp(0.04, 2.0),
        ));
        changed
    }
}
