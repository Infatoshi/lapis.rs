use super::*;
use lapis_core::{SlashCommandDto, TranscriptKind};
use rune::{Key, KeyEvent};
impl State {
    pub(super) fn request_commands(&mut self) {
        if self.dialog.kind == crate::modals::Modal::Search
            && self.dialog.last != self.dialog.query.text
        {
            self.dialog.rows.clear();
            self.dialog.last = self.dialog.query.text.clone();
            if !self.dialog.last.is_empty() {
                self.action(Q::SearchSessions {
                    query: self.dialog.last.clone(),
                });
            }
        }
        if self.editor.text.starts_with('/')
            && let Some(a) = self.current()
        {
            let tag = format!("{}:{}", a.harness, a.cwd);
            if tag != self.slash_source {
                let q = Q::ListSlashCommands {
                    harness: a.harness.clone(),
                    cwd: a.cwd.clone(),
                };
                self.slash_source = tag;
                self.action(q);
            }
        }
    }
    pub fn suggestions(&self) -> Vec<&SlashCommandDto> {
        if self.slash_hidden || self.terminal {
            return vec![];
        }
        let Some(q) = self.editor.text.strip_prefix('/') else {
            return vec![];
        };
        self.commands
            .iter()
            .filter(|x| x.name.trim_start_matches('/').starts_with(q))
            .take(6)
            .collect()
    }
    pub fn use_slash(&mut self, i: usize, tx: &mut Tx) {
        if let Some(item) = self.suggestions().get(i) {
            let text = format!("/{} ", item.name.trim_start_matches('/'));
            self.editor.replace_text(text);
            self.slash_index = 0;
            tx.focus("composer", false)
        }
    }
    pub fn complete(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        let n = self.suggestions().len();
        if n == 0 {
            return false;
        }
        match e.key {
            Key::Up => self.slash_index = (self.slash_index + n - 1) % n,
            Key::Down => self.slash_index = (self.slash_index + 1) % n,
            Key::Enter
                if self.suggestions().iter().any(|c| {
                    c.name.trim_start_matches('/') == self.editor.text.trim_start_matches('/')
                }) =>
            {
                return false;
            }
            Key::Tab | Key::Enter if !e.mods.shift => self.use_slash(self.slash_index % n, tx),
            Key::Escape => self.slash_hidden = true,
            _ => return false,
        }
        true
    }
    pub fn recall(&mut self, up: bool) -> bool {
        let items = self
            .data
            .history
            .items
            .iter()
            .rev()
            .filter(|i| i.kind == TranscriptKind::Prompt)
            .collect::<Vec<_>>();
        if items.is_empty() {
            return false;
        }
        let (index, draft) = match self.recalled.take() {
            Some((0, draft)) if !up => {
                self.editor.replace_text(draft);
                return true;
            }
            Some((i, draft)) => {
                if self.editor.text != items[i.min(items.len() - 1)].text {
                    return false;
                }
                (
                    if up {
                        (i + 1).min(items.len() - 1)
                    } else {
                        i - 1
                    },
                    draft,
                )
            }
            None if up => (0, self.editor.text.clone()),
            _ => return false,
        };
        self.editor.replace_text(&items[index].text);
        self.recalled = Some((index, draft));
        true
    }
}
