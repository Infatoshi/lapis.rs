//! Keyboard state shared by the new session wizard and anchored model menu.
use crate::state::{State, canonical};
use lapis_core::{DaemonRequest as Q, HarnessCatalogDto as Group, HarnessModelEntryDto as Model};
use rune::{Key, KeyEvent, TextEdit, Tx};

#[derive(Default, PartialEq, Clone, Copy, Debug)]
pub enum Field {
    #[default]
    Model,
    Mode,
    Folder,
    Category,
    Title,
}
#[derive(Default)]
pub struct Picker {
    pub launcher: bool,
    pub harnesses: bool,
    pub harness: usize,
    pub model: usize,
    pub depth: usize,
    pub machine: usize,
    pub mode: usize,
    pub category: usize,
    pub custom_category: Option<TextEdit>,
    pub folder: TextEdit,
    pub folder_result: Option<std::sync::mpsc::Receiver<crate::daemon::Event>>,
    pub title: TextEdit,
    pub field: Field,
    pub folders: Vec<String>,
    previous: (usize, usize, usize),
}
fn step(i: usize, len: usize, d: isize) -> usize {
    (i as isize + d).rem_euclid(len.max(1) as isize) as usize
}
pub fn home() -> String {
    std::env::var("HOME").unwrap_or_default()
}
pub fn shorten(path: &str) -> String {
    if let Some(suffix) = path
        .strip_prefix(&home())
        .filter(|s| s.is_empty() || s.starts_with('/'))
    {
        format!("~{suffix}")
    } else {
        path.into()
    }
}
impl Picker {
    pub fn new(s: &State, launcher: bool) -> Self {
        let cur = s.current();
        let harness = cur
            .and_then(|c| s.groups.iter().position(|g| g.id == canonical(&c.harness)))
            .unwrap_or_default();
        let g = &s.groups[harness];
        let category = cur
            .and_then(|c| {
                s.data
                    .categories
                    .iter()
                    .position(|cat| cat.name == c.category)
            })
            .unwrap_or_default();
        let folder = shorten(cur.map_or(
            if s.config.default_folder.is_empty() {
                "~"
            } else {
                &s.config.default_folder
            },
            |c| &c.cwd,
        ));
        let mut folders = Vec::new();
        for path in s
            .data
            .sessions
            .iter()
            .map(|s| shorten(&s.cwd))
            .chain(["~".into()])
        {
            if !path.is_empty() && !folders.contains(&path) {
                folders.push(path)
            }
        }
        let mut p = Self {
            launcher,
            harness,
            harnesses: launcher || g.models.is_empty(),
            category,
            folder: TextEdit::new(folder),
            folders,
            previous: (harness, 0, 0),
            ..Self::default()
        };
        p.defaults(g);
        if let Some(index) = g
            .modes
            .iter()
            .position(|mode| mode == &s.config.default_mode)
        {
            p.mode = index;
        }
        if let Some(c) = cur
            && let Some(i) = g.models.iter().position(|m| {
                m.label.eq_ignore_ascii_case(&c.model) || m.id.eq_ignore_ascii_case(&c.model)
            })
        {
            p.model = i;
            p.choose_depth(g, &c.effort);
        }
        p
    }
    pub fn defaults(&mut self, g: &Group) {
        self.model = 0;
        self.field = Field::Model;
        self.mode = g.modes.iter().position(|m| m == "full").unwrap_or_default();
        self.choose_depth(g, "");
    }
    pub fn choose_depth(&mut self, g: &Group, effort: &str) {
        self.depth = self
            .entry(g)
            .and_then(|m| {
                m.efforts
                    .iter()
                    .position(|e| e == effort)
                    .or_else(|| m.efforts.iter().position(|e| e == &m.default_effort))
            })
            .unwrap_or(0);
    }
    pub fn entry<'a>(&self, g: &'a Group) -> Option<&'a Model> {
        g.models.get(self.model)
    }
    pub fn effort<'a>(&self, g: &'a Group) -> &'a str {
        self.entry(g)
            .and_then(|m| m.efforts.get(self.depth))
            .map_or("", String::as_str)
    }
    pub fn request(&self, s: &State) -> Q {
        let g = &s.groups[self.harness];
        let model = self.entry(g).map(|m| m.id.clone());
        let effort = self.effort(g);
        let harness = g.id.clone();
        let id = s.data.selected.clone();
        if !self.launcher {
            if s.current()
                .is_some_and(|c| canonical(&c.harness) == harness)
            {
                return Q::SetModel {
                    id,
                    model: model.unwrap_or_default(),
                    effort: effort.into(),
                };
            }
            return Q::SwitchHarness {
                id,
                harness,
                model,
                effort: (!effort.is_empty()).then(|| effort.into()),
                carry_context: false,
            };
        }
        let mut path = self.folder.text.trim().to_string();
        if self.machine == 0 && (path == "~" || path.starts_with("~/")) {
            path.replace_range(..1, &home())
        }
        let title = self.title.text.trim();
        Q::Spawn {
            title: (!title.is_empty()).then(|| title.into()),
            category: self
                .custom_category
                .as_ref()
                .map(|edit| edit.text.trim())
                .filter(|text| !text.is_empty())
                .map(str::to_owned)
                .or_else(|| s.data.categories.get(self.category).map(|c| c.name.clone())),
            harness: Some(harness),
            program: None,
            args: None,
            cwd: (!path.is_empty()).then_some(path),
            cols: Some(100),
            rows: Some(32),
            model,
            effort: (!effort.is_empty()).then(|| effort.into()),
            conversation_path: None,
            remote_host: (self.machine != 0).then(|| s.machines[self.machine].clone()),
            mode: g.modes.get(self.mode).cloned(),
        }
    }
    fn cycle(&mut self, delta: isize, tx: &mut Tx, shell: bool) {
        use Field::*;
        let fields = if shell {
            &[Folder, Category, Title][..]
        } else {
            &[Model, Mode, Folder, Category, Title][..]
        };
        let index = fields.iter().position(|f| *f == self.field).unwrap_or(0);
        self.field = fields[step(index, fields.len(), delta)];
        match self.field {
            Category if self.custom_category.is_some() => tx.focus_when_shown("category", false),
            Folder => tx.focus_when_shown("folder", false),
            Title => tx.focus_when_shown("title", false),
            _ => tx.blur(),
        }
    }
    pub(super) fn back(&mut self, s: &State, tx: &mut Tx) {
        tx.blur();
        if self.harnesses {
            (self.harness, self.model, self.depth) = self.previous;
            if s.groups[self.harness].models.is_empty() {
                self.harnesses = true;
                return;
            }
            self.harnesses = false;
        } else {
            self.previous = (self.harness, self.model, self.depth);
            self.harnesses = true;
            self.field = Field::Model;
        }
    }
    fn route(&mut self, s: &State, e: &KeyEvent, tx: &mut Tx) -> Outcome {
        use Outcome::*;
        let g = &s.groups[self.harness];
        let n = g.models.len();
        let d = if matches!(e.key, Key::Left | Key::Up) || e.mods.shift {
            -1
        } else {
            1
        };
        let editing_category = self.field == Field::Category && self.custom_category.is_some();
        let editing = matches!(self.field, Field::Folder | Field::Title) || editing_category;
        if self.launcher && e.mods.cmd && e.key == Key::Enter {
            return Commit;
        }
        match e.key {
            Key::Escape if editing_category => {
                self.custom_category = None;
                tx.blur();
                Stay
            }
            Key::Escape => Close,
            Key::Backspace if editing_category => Edit,
            Key::Tab if self.launcher && !self.harnesses => {
                self.cycle(d, tx, n == 0);
                Stay
            }
            Key::Tab if !self.launcher => {
                self.back(s, tx);
                Stay
            }
            Key::Backspace
                if editing
                    && ((self.field == Field::Title && !self.title.text.is_empty())
                        || (self.field == Field::Folder && !self.folder.text.is_empty())) =>
            {
                Edit
            }
            Key::Backspace if self.harnesses && self.launcher => Close,
            Key::Backspace => {
                self.back(s, tx);
                Stay
            }
            Key::Up | Key::Down if self.harnesses => {
                self.harness = step(self.harness, s.groups.len(), d);
                self.defaults(&s.groups[self.harness]);
                Stay
            }
            Key::Left | Key::Right if self.harnesses && self.launcher => {
                self.machine = step(self.machine, s.machines.len(), d);
                self.folder.replace_text(if self.machine == 0 {
                    s.current().map_or("~".into(), |c| shorten(&c.cwd))
                } else {
                    "~".into()
                });
                Stay
            }
            Key::Left if self.harnesses => {
                self.back(s, tx);
                Stay
            }
            Key::Enter | Key::Right if self.harnesses => {
                self.harnesses = false;
                if n == 0 {
                    if !self.launcher {
                        return Commit;
                    }
                    self.field = Field::Folder;
                    tx.focus_when_shown("folder", false)
                }
                Stay
            }
            Key::Up | Key::Down if self.field == Field::Model => {
                let effort = self.effort(g).to_owned();
                self.model = step(self.model, n + usize::from(!self.launcher), d);
                self.choose_depth(g, &effort);
                Stay
            }
            Key::Up | Key::Down if self.field == Field::Folder => {
                let i = self
                    .folders
                    .iter()
                    .position(|f| *f == self.folder.text)
                    .unwrap_or_default();
                if let Some(f) = self.folders.get(step(i, self.folders.len(), d)) {
                    self.folder.replace_text(f)
                }
                Stay
            }
            Key::Up | Key::Down => {
                self.cycle(d, tx, n == 0);
                Stay
            }
            Key::Left | Key::Right if editing => Edit,
            Key::Left | Key::Right => {
                match self.field {
                    Field::Model if self.model == n => self.back(s, tx),
                    Field::Model => {
                        self.depth = self
                            .depth
                            .saturating_add_signed(d)
                            .min(g.models[self.model].efforts.len().saturating_sub(1))
                    }
                    Field::Mode => self.mode = step(self.mode, g.modes.len(), d),
                    Field::Category => {
                        self.category = step(self.category, s.data.categories.len(), d)
                    }
                    _ => (),
                }
                Stay
            }
            Key::Enter if self.model == n && !self.launcher => {
                self.back(s, tx);
                Stay
            }
            Key::Enter => Commit,
            _ if editing => Edit,
            _ => Stay,
        }
    }
}
enum Outcome {
    Stay,
    Edit,
    Commit,
    Close,
}

impl State {
    pub fn dismiss(&mut self, tx: &mut Tx) {
        self.panel = None;
        if let Some((groups, hosts)) = self.deferred.take() {
            self.catalog(groups, hosts)
        }
        if self.terminal {
            tx.blur()
        } else {
            tx.focus_when_shown("composer", false);
        }
    }
    pub fn toggle(&mut self, launcher: bool, tx: &mut Tx) {
        if self.panel.as_ref().is_some_and(|p| p.launcher == launcher) {
            self.dismiss(tx)
        } else if launcher || self.current().is_some() {
            self.panel = Some(Picker::new(self, launcher));
            tx.blur();
        }
    }
    pub fn keys(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        if e.key == Key::Enter
            && tx.key_repeat()
            && (!self.terminal
                || self.term.find
                || e.mods.cmd
                || self.panel.is_some()
                || self.dialog.kind != crate::modals::Modal::Closed)
        {
            return true;
        }
        if self.dialog.kind != crate::modals::Modal::Closed {
            return self.dialog_key(e, tx);
        }
        if e.mods.cmd && !e.mods.shift && !e.mods.alt && (e.is_command('t') || e.is_command('j')) {
            if !tx.key_repeat() {
                self.toggle(e.is_command('t'), tx)
            }
            return true;
        }
        if let Some(mut p) = self.panel.take() {
            let outcome = p.route(self, e, tx);
            match outcome {
                Outcome::Close => self.dismiss(tx),
                Outcome::Commit => {
                    self.action(p.request(self));
                    self.dismiss(tx);
                }
                Outcome::Stay | Outcome::Edit => {
                    self.panel = Some(p);
                    return matches!(outcome, Outcome::Stay);
                }
            }
            return true;
        }
        self.workspace_key(e, tx)
    }
}
