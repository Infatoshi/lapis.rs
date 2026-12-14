use super::*;
use crate::ui::*;
const THEMES: [(&str, &str, u32); 4] = [
    ("claude", "Warm matte", STAGE),
    ("graphite", "Graphite", 0x202329),
    ("midnight", "Midnight", 0x141a28),
    ("forest", "Forest", 0x17221f),
];
pub fn stage(s: &State) -> u32 {
    THEMES[theme(s)].2
}
fn theme(s: &State) -> usize {
    THEMES
        .iter()
        .position(|x| x.0 == s.config.visual_theme)
        .unwrap_or(0)
}
impl State {
    pub fn save(&mut self, fields: &[&str]) {
        if self.config_loaded {
            let config = serde_json::to_value(&self.config).expect("serializable settings");
            let changes = fields
                .iter()
                .map(|key| (key.to_string(), config[*key].clone()))
                .collect();
            self.action(Q::PatchConfig { changes });
        }
    }
    pub fn scale(&mut self, delta: i16) {
        let value = if self.terminal {
            &mut self.config.terminal_font_size
        } else {
            &mut self.config.reading_size
        };
        *value = if delta == 0 {
            if self.terminal { 14 } else { 15 }
        } else {
            value.saturating_add_signed(delta).clamp(10, 32)
        };
        self.save(if self.terminal {
            &["terminalFontSize"]
        } else {
            &["readingSize"]
        });
        if self.terminal {
            self.sync_terminal_sizes();
        }
    }
    pub fn setting_key(&mut self, e: &KeyEvent, tx: &mut Tx) -> bool {
        match e.key {
            Key::Up => self.dialog.settings = (self.dialog.settings + 5) % 6,
            Key::Down | Key::Tab => self.dialog.settings = (self.dialog.settings + 1) % 6,
            Key::Left => self.adjust(self.dialog.settings, -1),
            Key::Right => self.adjust(self.dialog.settings, 1),
            Key::Enter => self.close(tx),
            _ => (),
        }
        true
    }
    fn adjust(&mut self, i: usize, delta: i16) {
        let t = theme(self);
        self.dialog.settings = i;
        let cfg = &mut self.config;
        match i {
            0 => {
                let name = THEMES[(t as i16 + delta).rem_euclid(4) as usize].0;
                cfg.visual_theme = name.into();
                cfg.dark_visual_theme = name.into();
            }
            1 => cfg.reading_size = cfg.reading_size.saturating_add_signed(delta).clamp(10, 32),
            2 => {
                cfg.terminal_font_size = cfg
                    .terminal_font_size
                    .saturating_add_signed(delta)
                    .clamp(9, 32);
            }
            3 => {
                cfg.reading_width = cfg
                    .reading_width
                    .saturating_add_signed(delta * 2)
                    .clamp(48, 100)
            }
            4 => cfg.finish_sound = !cfg.finish_sound,
            _ => cfg.keep_awake = !cfg.keep_awake,
        }
        self.save(match i {
            0 => &["visualTheme", "darkVisualTheme"],
            1 => &["readingSize"],
            2 => &["terminalFontSize"],
            3 => &["readingWidth"],
            4 => &["finishSound"],
            _ => &["keepAwake"],
        });
        if i == 2 {
            self.sync_terminal_sizes();
        }
    }
}
pub fn view(s: &State) -> El {
    let cfg = &s.config;
    let on = |x| {
        if x {
            "On".to_string()
        } else {
            "Off".to_string()
        }
    };
    let mut content = col().w_full().px(12.).py(12.).gap(3.);
    for (i, (name, value)) in [
        ("Theme", THEMES[theme(s)].1.to_string()),
        (
            "Reading size",
            format!(
                "{} pt",
                crate::ui::thread::reading_size(cfg.reading_size) as u16
            ),
        ),
        (
            "Terminal font size",
            format!("{} pt", cfg.terminal_font_size),
        ),
        ("Reading width", format!("{} pt", cfg.reading_width * 10)),
        ("Finish sound", on(cfg.finish_sound)),
        ("Keep awake", on(cfg.keep_awake)),
    ]
    .into_iter()
    .enumerate()
    {
        let mut line = row()
            .w_full()
            .h(42.)
            .center_y()
            .px(13.)
            .gap(10.)
            .radius(8.)
            .child(label(name, 16., TEXT))
            .child(gap())
            .child(
                icon(&LEFT, 15.)
                    .key(format!("decrease-{i}"))
                    .color(c(SOFT))
                    .on_press(move |s: &mut State| s.adjust(i, -1)),
            )
            .child(
                row()
                    .w(106.)
                    .center()
                    .child(strong(
                        value,
                        15.,
                        if i == s.dialog.settings { ACCENT } else { SOFT },
                    ))
                    .on_press(move |s: &mut State| s.adjust(i, 1)),
            )
            .child(
                icon(&RIGHT, 15.)
                    .color(c(SOFT))
                    .on_press(move |s: &mut State| s.adjust(i, 1)),
            );
        if i == s.dialog.settings {
            line = line.fill(c(ACTIVE)).child(rail().absolute(3., 12.))
        }
        content = content.child(line);
    }
    content = content
        .child(line())
        .child(strong("Shortcuts", 15., TEXT).px(13.).pt(12.).pb(6.));
    let shortcut = |key: &str| {
        let title = if key == "⌘⇧P" {
            "Command Palette"
        } else {
            ACTIONS
                .iter()
                .find(|(_, k)| *k == key)
                .map_or("", |(title, _)| *title)
        };
        row()
            .w(0.)
            .grow(1.)
            .center_y()
            .child(label(title, 14., SOFT).key(format!("label-{key}")))
            .child(gap())
            .child(keycap(key).key(format!("key-{key}")))
    };
    for (left, right) in [
        ("⌘T", "⌘K"),
        ("⌘N", "⌘O"),
        ("⌘J", "⌘⇧P"),
        ("⌘E", "⌘F"),
        ("⌘`", "⌘D"),
        ("⌘⌥J", "⌘W"),
        ("⌘B", "⌘,"),
    ] {
        content = content.child(
            row()
                .w_full()
                .px(13.)
                .h(27.)
                .center_y()
                .gap(32.)
                .child(shortcut(left))
                .child(shortcut(right)),
        );
    }
    content
}
