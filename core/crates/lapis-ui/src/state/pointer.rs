use super::{
    State, Tx,
    picker::{Field, shorten},
};
impl State {
    pub fn machine(&mut self, i: usize) {
        let path = if i == 0 {
            self.current().map_or("~".into(), |c| shorten(&c.cwd))
        } else {
            "~".into()
        };
        if let Some(p) = self.panel.as_mut() {
            p.machine = i;
            p.folder.replace_text(path);
        }
    }
    pub fn choose_model(&mut self, i: usize, tx: &mut Tx) {
        if let Some(p) = self.panel.as_mut() {
            let g = &self.groups[p.harness];
            let effort = p.effort(g).to_owned();
            let apply = p.model == i && !p.launcher;
            p.model = i;
            p.choose_depth(g, &effort);
            p.field = Field::Model;
            tx.blur();
            if apply {
                self.commit_picker(tx)
            }
        }
    }
    pub fn choose_harness(&mut self, i: usize, tx: &mut Tx) {
        if let Some(p) = self.panel.as_mut() {
            if p.harness != i {
                p.harness = i;
                p.defaults(&self.groups[i]);
            }
            p.harnesses = false;
            if self.groups[i].models.is_empty() {
                if p.launcher {
                    self.pick_field(Field::Folder, 0, tx)
                } else {
                    self.commit_picker(tx)
                }
            }
        }
    }
    pub fn pick_field(&mut self, field: Field, i: usize, tx: &mut Tx) {
        if let Some(p) = self.panel.as_mut() {
            p.field = field;
            tx.blur();
            match field {
                Field::Mode => p.mode = i,
                Field::Category => p.category = i,
                Field::Folder => tx.focus_when_shown("folder", false),
                Field::Title => tx.focus_when_shown("title", false),
                _ => (),
            }
        }
    }
    pub fn edit_category(&mut self, tx: &mut Tx) {
        if let Some(p) = self.panel.as_mut() {
            p.field = Field::Category;
            let category = p.custom_category.get_or_insert_with(|| {
                rune::TextEdit::new(
                    self.data
                        .categories
                        .get(p.category)
                        .map(|c| c.name.clone())
                        .unwrap_or_default(),
                )
            });
            category.anchor = 0;
            category.focus = category.text.len();
            tx.focus_when_shown("category", false);
        }
    }
    pub fn browse(&mut self) {
        if cfg!(test) || self.desktop.is_none() {
            return;
        }
        if let Some(p) = self.panel.as_mut()
            && p.launcher
            && p.machine == 0
            && let Some(wake) = self.wake.clone()
        {
            let (send, result) = std::sync::mpsc::channel();
            // Closing the picker drops its receiver. A late result can never
            // overwrite a new launcher's folder.
            p.folder_result = Some(result);
            // rfd initializes the AppKit sheet on the main thread. The
            // worker owns its future and waits for the asynchronous callback.
            let sheet = rfd::AsyncFileDialog::new().pick_folder();
            std::thread::spawn(move || {
                if let Some(file) = pollster::block_on(sheet) {
                    let _ = send.send(super::Event::PickedFolder(file.path().to_owned()));
                    wake();
                }
            });
        }
    }
    pub fn choose_effort(&mut self, i: usize) {
        if let Some(p) = self.panel.as_mut() {
            p.depth = i;
        }
    }
    pub fn picker_back(&mut self, tx: &mut Tx) {
        if let Some(mut p) = self.panel.take() {
            p.back(self, tx);
            self.panel = Some(p);
        }
    }
    pub fn commit_picker(&mut self, tx: &mut Tx) {
        if let Some(p) = self.panel.take() {
            self.action(p.request(self));
            self.dismiss(tx)
        }
    }
}
