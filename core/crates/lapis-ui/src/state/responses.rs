use super::*;
use crate::modals::Modal;
impl State {
    pub(crate) fn should_stay_awake(&self) -> bool {
        self.config.keep_awake
            && self.offline.is_empty()
            && self.data.sessions.iter().any(SessionInfo::is_working)
    }
    pub(super) fn update_awake(&mut self) {
        if !cfg!(test) && self.desktop.is_some() {
            self.awake.update(self.should_stay_awake());
        }
    }
    pub fn next_frame(&mut self) {
        self.next_read = 0.;
    }
    pub(super) fn response(&mut self, request: &Q, result: &std::io::Result<R>, tx: &mut Tx) {
        let Ok(r) = result else {
            if let Err(e) = result
                && matches!(request, Q::PatchConfig { .. })
                && e.to_string().contains("patchConfig")
            {
                self.action(Q::UpdateConfig {
                    config: self.config.clone(),
                });
                return;
            }
            if let Q::Resize { id, cols, rows } = request
                && self.term.sent.get(id) == Some(&(*cols, *rows))
            {
                self.term.sent.remove(id);
            }
            if matches!(request, Q::OpenSideTerminal { .. }) {
                self.term.launch_main = false
            }
            return;
        };
        match r {
            R::Spawned { session } => {
                let id = session.id.clone();
                self.data.sessions.retain(|a| a.id != id);
                self.data.sessions.push(session.clone());
                self.update_awake();
                let main = std::mem::take(&mut self.term.launch_main);
                if matches!(request, Q::OpenSideTerminal { .. })
                    && !main
                    && self.current().is_some()
                {
                    self.term.side = Some(id.clone());
                    self.term.peer = Some(id);
                    self.term.zoom = false;
                } else {
                    self.select(id, tx)
                }
            }
            R::Config { config } => {
                let font_changed = self.config.terminal_font_size != config.terminal_font_size;
                self.config = config.clone();
                self.config_loaded = true;
                self.update_awake();
                if font_changed {
                    self.sync_terminal_sizes();
                }
            }
            R::SlashCommands { commands } => {
                if let Q::ListSlashCommands { harness, cwd } = request
                    && self
                        .current()
                        .is_some_and(|x| x.harness == *harness && x.cwd == *cwd)
                {
                    self.commands = commands.clone()
                }
            }
            R::Conversations { items, .. } if self.dialog.kind == Modal::Resume => {
                self.dialog.conversations = items.clone()
            }
            R::SearchResults { hits } if self.dialog.kind == Modal::Search => {
                if let Q::SearchSessions { query } = request
                    && query == &self.dialog.query.text
                {
                    self.dialog.rows = hits
                        .iter()
                        .map(|x| (x.title.clone(), x.snippet.clone(), x.session_id.clone()))
                        .collect()
                }
            }
            R::ToolStatuses { tools } if self.dialog.kind == Modal::Tools => {
                self.dialog.rows = tools
                    .iter()
                    .map(|t| {
                        (
                            t.label.clone(),
                            format!("{}  ·  {}", t.state, t.detail),
                            String::new(),
                        )
                    })
                    .collect();
            }
            R::Usage { summary } if self.dialog.kind == Modal::Usage => {
                self.dialog.rows = std::iter::once((
                    "All providers".into(),
                    format!(
                        "{} today  ·  {} this month",
                        summary.today_tokens, summary.month_tokens
                    ),
                    String::new(),
                ))
                .chain(summary.providers.iter().map(|p| {
                    (
                        p.provider.clone(),
                        format!("{} today  ·  {} this month", p.today_tokens, p.month_tokens),
                        String::new(),
                    )
                }))
                .collect();
            }
            _ => (),
        }
    }
}

#[derive(Default)]
pub struct Awake(Option<std::process::Child>);
impl Awake {
    fn update(&mut self, on: bool) {
        if on && self.0.is_none() {
            self.0 = std::process::Command::new("/usr/bin/caffeinate")
                .args(["-i", "-w", &std::process::id().to_string()])
                .spawn()
                .ok();
        } else if !on && let Some(mut child) = self.0.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}
impl Drop for Awake {
    fn drop(&mut self) {
        self.update(false)
    }
}
