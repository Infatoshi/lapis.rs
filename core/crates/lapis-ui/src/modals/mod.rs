mod fields;
pub mod panels;
pub mod settings;
mod view;
use crate::State;
use lapis_core::{ConversationSummaryDto, DaemonRequest as Q};
use rune::{Key, KeyEvent, TextEdit, Tx};
pub use view::overlay;

#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub enum Modal {
    #[default]
    Closed,
    Search,
    Palette,
    Resume,
    Settings,
    Category,
    Rename,
    Delete,
    Tools,
    Usage,
    Attention,
    Machine,
    Session,
    RenameSession,
    MoveSession,
}
use Modal::*;
impl Modal {
    pub fn title(self) -> &'static str {
        match self {
            Closed => "",
            Search => "Search Agents",
            Palette => "Command Palette",
            Resume => "Resume Conversation",
            Settings => "Settings",
            Category => "New Category",
            Rename => "Rename Category",
            Delete => "Delete Category",
            Tools => "Tools Health",
            Usage => "Usage & Limits",
            Attention => "Attention Queue",
            Machine => "Side Terminal",
            Session => "Session Actions",
            RenameSession => "Rename Session",
            MoveSession => "Move Session",
        }
    }
    fn input(self) -> bool {
        matches!(
            self,
            Search | Palette | Resume | Category | Rename | RenameSession
        )
    }
}
#[derive(Default)]
pub struct Dialog {
    pub kind: Modal,
    pub query: TextEdit,
    pub cursor: usize,
    pub rows: Vec<(String, String, String)>,
    pub category: String,
    pub conversations: Vec<ConversationSummaryDto>,
    pub last: String,
    pub settings: usize,
}
const ACTIONS: &[(&str, &str)] = &[
    ("New Chat", "⌘T"),
    ("New Category", "⌘N"),
    ("New Terminal", "⌘⇧N"),
    ("Search Agents", "⌘K"),
    ("Resume Conversation", "⌘O"),
    ("Model & Thinking", "⌘J"),
    ("Settings", "⌘,"),
    ("Tools Health", ""),
    ("Usage & Limits", ""),
    ("Attention Queue", ""),
    ("Next Attention", "⌘⌥J"),
    ("Mark All Seen", ""),
    ("Rename Category", ""),
    ("Delete Category", ""),
    ("Toggle Thread / Terminal", "⌘E"),
    ("Find in Terminal", "⌘F"),
    ("Split Right", "⌘D"),
    ("Split Down", "⌘⇧D"),
    ("Zoom Active Tile", "⌘⇧↵"),
    ("Side Terminal", "⌘`"),
    ("Side Terminal Machine", "⌘~"),
    ("Toggle Sidebar", "⌘B"),
    ("Sync Workspace Mirror", "⌘⇧R"),
    ("Reopen Closed", "⌘⇧T"),
    ("Increase Text Size", "⌘="),
    ("Decrease Text Size", "⌘-"),
    ("Reset Text Size", "⌘0"),
    ("Toggle Bottom Previews", ""),
    ("Rename Session", ""),
    ("Move Session", ""),
    ("Restart Session", ""),
    ("Copy Session ID", ""),
    ("Copy Folder Path", ""),
    ("Close Session", "⌘W"),
];
impl State {
    pub fn show(&mut self, kind: Modal, tx: &mut Tx) {
        if self.dialog.kind == kind {
            self.close(tx);
            return;
        }
        self.dialog = Dialog {
            kind,
            category: self
                .current()
                .map(|a| a.category.clone())
                .unwrap_or_default(),
            ..Default::default()
        };
        match kind {
            Resume => {
                self.action(Q::ListConversations {
                    query: None,
                    limit: Some(200),
                });
            }
            Tools => {
                self.action(Q::ProbeTools { force: true });
            }
            Usage => {
                self.action(Q::GetUsage);
            }
            RenameSession => {
                if let Some(a) = self.current() {
                    let title = a.title.clone();
                    self.dialog.query.replace_text(title);
                }
            }
            Rename => self.dialog.query.replace_text(self.dialog.category.clone()),
            _ => (),
        }
        if kind.input() {
            tx.focus_when_shown("query", false)
        } else {
            tx.blur()
        }
    }
    pub fn close(&mut self, tx: &mut Tx) {
        self.dialog = Default::default();
        if self.terminal {
            tx.blur()
        } else {
            tx.focus_when_shown("composer", false)
        }
    }
    pub fn category_prompt(&mut self, category: String, tx: &mut Tx) {
        self.show(Rename, tx);
        self.dialog.category = category.clone();
        self.dialog.query.replace_text(category);
    }
    pub fn rows(&self) -> Vec<(String, String, String)> {
        let d = &self.dialog;
        let mut rows = Vec::new();
        if d.kind == Palette {
            rows.extend(
                ACTIONS.iter().map(|(name, key)| {
                    (name.to_string(), key.to_string(), format!("action:{name}"))
                }),
            );
        }
        match d.kind {
            Search | Palette | Attention => {
                for session in &self.data.sessions {
                    if d.kind == Attention
                        && !(session.needs_me
                            || session.unseen
                            || !session.attention_requests.is_empty())
                    {
                        continue;
                    }
                    let detail = if d.kind == Attention {
                        session
                            .attention_requests
                            .first()
                            .map_or_else(|| session.judge_reason.clone(), |a| a.summary.clone())
                    } else {
                        format!(
                            "{}  ·  {}  ·  {}",
                            session.category, session.harness, session.cwd
                        )
                    };
                    rows.push((session.title.clone(), detail, session.id.clone()));
                }
                if d.kind == Search
                    && !d.query.text.is_empty()
                    && !d.rows.is_empty()
                    && d.last == d.query.text
                {
                    return d.rows.clone();
                }
            }
            Session => rows.extend(
                [
                    "Rename Session",
                    "Move Session",
                    "Restart Session",
                    "Copy Session ID",
                    "Copy Folder Path",
                    "Toggle Thread / Terminal",
                    "Close Session",
                ]
                .map(|name| (name.into(), String::new(), format!("action:{name}"))),
            ),
            MoveSession => rows.extend(
                self.data
                    .categories
                    .iter()
                    .map(|cat| (cat.name.clone(), String::new(), cat.name.clone())),
            ),
            Machine => rows.extend(
                self.machines
                    .iter()
                    .map(|m| (m.clone(), "Shell".into(), m.clone())),
            ),
            Resume => rows.extend(
                d.conversations
                    .iter()
                    .map(|c| (c.title.clone(), c.cwd.clone(), c.path.clone())),
            ),
            _ => return d.rows.clone(),
        }
        let q = d.query.text.to_lowercase();
        rows.retain(|(a, b, _)| q.is_empty() || format!("{a} {b}").to_lowercase().contains(&q));
        rows
    }
    pub fn dialog_key(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        let d = &self.dialog;
        if e.key == Key::Escape {
            self.close(tx);
            return true;
        }
        if d.kind == Settings {
            return self.setting_key(e, tx);
        }
        match e.key {
            Key::Up | Key::Down => {
                let n = self.rows().len().max(1);
                self.dialog.cursor =
                    (self.dialog.cursor + if e.key == Key::Up { n - 1 } else { 1 }) % n;
                tx.scroll_into_view(format!("result-{}", self.dialog.cursor));
            }
            Key::Enter => self.choose(d.cursor, tx),
            _ => return !d.kind.input(),
        }
        true
    }
    pub fn choose(&mut self, i: usize, tx: &mut Tx) {
        let d = &self.dialog;
        let name = d.query.text.trim().to_owned();
        let category = d.category.clone();
        let row = self.rows().get(i).cloned();
        let q = match d.kind {
            RenameSession if !name.is_empty() => Q::RenameSession {
                id: self.data.selected.clone(),
                title: name,
            },
            MoveSession => {
                let Some((_, _, category)) = row else { return };
                Q::MoveSession {
                    id: self.data.selected.clone(),
                    category,
                    index: None,
                }
            }
            Category if !name.is_empty() => Q::CreateCategory { name, color: None },
            Rename if !name.is_empty() => Q::RenameCategory {
                old_name: category,
                new_name: name,
            },
            Delete => Q::RemoveCategory { name: category },
            Machine => {
                let Some((_, _, machine)) = row else { return };
                Q::OpenSideTerminal {
                    remote_host: (machine != "This Mac").then_some(machine),
                    cwd: None,
                }
            }
            Resume => {
                let Some((_, _, path)) = row else { return };
                let Some(c) = d.conversations.iter().find(|c| c.path == path) else {
                    return;
                };
                Q::ResumeConversation {
                    harness: c.harness.clone(),
                    conversation_id: c.id.clone(),
                    conversation_path: path,
                    cwd: c.cwd.clone(),
                    title: c.title.clone(),
                    category: Some(category),
                }
            }
            Search | Attention | Palette | Session => {
                let Some((_, _, id)) = row else { return };
                self.close(tx);
                if let Some(name) = id.strip_prefix("action:") {
                    self.command(name, tx)
                } else {
                    self.select(id, tx)
                }
                return;
            }
            _ => return,
        };
        self.close(tx);
        self.action(q);
    }
    pub fn command(&mut self, name: &str, tx: &mut Tx) {
        match name {
            "New Chat" => self.toggle(true, tx),
            "Model & Thinking" => self.toggle(false, tx),
            "Toggle Thread / Terminal" => {
                self.toggle_terminal();
                if self.terminal {
                    tx.blur()
                } else {
                    tx.focus_when_shown("composer", false)
                }
            }
            "Split Right" => self.split(false),
            "Split Down" => self.split(true),
            "Zoom Active Tile" => self.term.zoom = !self.term.zoom,
            "Side Terminal" => self.side_terminal(),
            "Side Terminal Machine" => self.show(Machine, tx),
            "Find in Terminal" => self.find_terminal(tx),
            "New Terminal" => {
                self.action(Q::OpenSideTerminal {
                    remote_host: None,
                    cwd: self.current().map(|x| x.cwd.clone()),
                });
                self.term.launch_main = true;
            }
            "Next Attention" => self.navigate(1, true, false, tx),
            "Mark All Seen" => {
                self.action(Q::MarkAllSeen);
            }
            "Copy Session ID" => tx.copy(self.data.selected.clone()),
            "Copy Folder Path" => {
                if let Some(x) = self.current() {
                    tx.copy(x.cwd.clone())
                }
            }
            "Restart Session" => {
                self.action(Q::RestartSession {
                    id: self.data.selected.clone(),
                });
            }
            "Toggle Bottom Previews" => {
                self.config.previews_visible = !self.config.previews_visible;
                self.save(&["previewsVisible"]);
            }
            "Close Session" => {
                if self.current().is_some() {
                    self.action(Q::Kill {
                        id: self.data.selected.clone(),
                    });
                }
            }
            "Reopen Closed" => {
                self.action(Q::ReopenClosed);
            }
            "Sync Workspace Mirror" => {
                self.action(Q::SyncMirror);
            }
            "Toggle Sidebar" => {
                self.config.sidebar_visible = !self.config.sidebar_visible;
                self.save(&["sidebarVisible"]);
            }
            "Increase Text Size" => self.scale(1),
            "Decrease Text Size" => self.scale(-1),
            "Reset Text Size" => self.scale(0),
            _ => {
                if let Some(kind) = [
                    Search,
                    Palette,
                    Settings,
                    Resume,
                    Tools,
                    Usage,
                    Attention,
                    Category,
                    Rename,
                    Delete,
                    RenameSession,
                    MoveSession,
                ]
                .into_iter()
                .find(|k| k.title() == name)
                {
                    self.show(kind, tx)
                }
            }
        }
    }
}
