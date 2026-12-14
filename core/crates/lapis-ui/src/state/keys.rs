use super::*;
use rune::{Key, KeyEvent};
impl State {
    pub fn navigate(&mut self, delta: isize, attention: bool, category: bool, tx: &mut Tx) {
        let list = &self.data.sessions;
        let n = list.len();
        let Some(current) = self.current() else {
            return;
        };
        if category {
            let groups = &self.data.categories;
            let start = groups
                .iter()
                .position(|g| g.name == current.category)
                .unwrap_or(0);
            for i in 1..=groups.len() {
                let index = (start as isize + delta * i as isize).rem_euclid(groups.len() as isize)
                    as usize;
                if let Some(s) = list.iter().find(|s| s.category == groups[index].name) {
                    self.select(s.id.clone(), tx);
                    return;
                }
            }
        } else {
            let start = list.iter().position(|s| s.id == current.id).unwrap_or(0);
            for i in 1..=n {
                let index = (start as isize + delta * i as isize).rem_euclid(n as isize) as usize;
                let s = &list[index];
                let eligible = if attention {
                    s.needs_me || s.unseen || !s.attention_requests.is_empty()
                } else {
                    s.category == current.category
                };
                if eligible {
                    self.select(s.id.clone(), tx);
                    return;
                }
            }
        }
    }
    pub fn workspace_key(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        if let Key::Command(ch) = e.key {
            if self.terminal && e.mods.ctrl && !e.mods.cmd {
                return self.terminal_key(e, tx);
            }
            if e.mods.cmd && e.mods.ctrl && ch == 'f' {
                tx.toggle_full_screen();
                return true;
            }
            if e.mods.ctrl {
                return false;
            }
            let command = match ch {
                'p' if e.mods.shift => "Command Palette",
                't' if e.mods.shift => "Reopen Closed",
                'n' if e.mods.shift => "New Terminal",
                'r' if e.mods.shift => "Sync Workspace Mirror",
                'j' if e.mods.alt => "Next Attention",
                'e' => "Toggle Thread / Terminal",
                'w' => "Close Session",
                'b' => "Toggle Sidebar",
                'k' => "Search Agents",
                'n' => "New Category",
                'o' => "Resume Conversation",
                ',' => "Settings",
                'd' if e.mods.shift => "Split Down",
                'd' => "Split Right",
                'f' => "Find in Terminal",
                '~' => "Side Terminal Machine",
                '`' if e.mods.shift => "Side Terminal Machine",
                '`' => "Side Terminal",
                '=' | '+' => "Increase Text Size",
                '-' => "Decrease Text Size",
                '0' => "Reset Text Size",
                '[' | ']' | '{' | '}' => {
                    self.navigate(
                        if matches!(ch, '[' | '{') { -1 } else { 1 },
                        false,
                        !e.mods.shift && !matches!(ch, '{' | '}'),
                        tx,
                    );
                    return true;
                }
                '1'..='9' => {
                    if let Some(cat) = self.data.categories.get(ch as usize - '1' as usize)
                        && let Some(x) = self.data.sessions.iter().find(|s| s.category == cat.name)
                    {
                        self.select(x.id.clone(), tx)
                    }
                    return true;
                }
                'v' if !self.terminal => {
                    tx.focus("composer", false);
                    return self.paste_image();
                }
                _ => return self.terminal && self.terminal_key(e, tx),
            };
            if !tx.key_repeat() || matches!(ch, '=' | '+' | '-') {
                self.command(command, tx)
            }
            return true;
        }
        if e.mods.cmd && e.key == Key::Enter {
            if e.mods.shift {
                self.term.zoom = !self.term.zoom
            } else if !self.terminal {
                self.send(true, tx)
            }
            return true;
        }
        if self.terminal {
            return self.terminal_key(e, tx);
        }
        if self.complete(e, tx) {
            return true;
        }
        match e.key {
            Key::Tab if !e.mods.shift && self.offer().is_some() => self.accept_offer(tx),
            Key::Tab if self.filled.as_ref() == Some(&self.editor.text) => self.submit(tx),
            Key::Tab if self.editor.text.is_empty() => self.navigate(1, true, false, tx),
            Key::Escape if !self.notice.is_empty() => self.notice.clear(),
            Key::Escape if self.editor.text.is_empty() && self.is_working() => self.stop(),
            Key::Escape => self.toggle_terminal(tx),
            Key::Up | Key::Down
                if !e.mods.shift
                    && !e.mods.alt
                    && (self.recalled.is_some() || !self.editor.text.contains('\n')) =>
            {
                return self.recall(e.key == Key::Up);
            }
            Key::Enter
                if !e.mods.shift
                    && !e.mods.alt
                    && !e.mods.ctrl
                    && tx.focused() != Some("composer")
                    && !self.editor.text.trim().is_empty() =>
            {
                tx.focus("composer", false);
                self.submit(tx);
            }
            Key::Backspace
                if !e.mods.cmd
                    && !e.mods.ctrl
                    && tx.focused() != Some("composer")
                    && !self.editor.text.is_empty() =>
            {
                tx.focus("composer", false);
                let mut next = self.editor.text.clone();
                next.pop();
                self.editor.replace_text(next);
            }
            Key::Text(ref t) if !e.mods.cmd && !e.mods.ctrl && tx.focused() != Some("composer") => {
                tx.focus("composer", false);
                self.slash_hidden = false;
                self.slash_index = 0;
                self.editor.paste(t);
            }
            _ => return false,
        }
        true
    }
    pub fn accept_offer(&mut self, tx: &mut Tx) {
        if let Some(o) = self.offer().cloned() {
            self.filled = Some(o.text.clone());
            self.editor.replace_text(o.text);
            if self.desktop.is_some() {
                self.action(Q::UseOffer {
                    id: self.data.selected.clone(),
                    key: o.key,
                    send: false,
                });
            }
            tx.focus("composer", false);
        }
    }
    pub fn stop(&mut self) {
        self.action(Q::Interrupt {
            id: self.data.selected.clone(),
        });
    }
}
