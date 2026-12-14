//! Explicit Rune snapshot scenes. Fixtures never connect to either daemon.
use crate::{
    State,
    daemon::{self, History},
    picker::Picker,
};
use lapis_core::{CategoryMetaDto, OfferInfo, SessionInfo, TranscriptItem};
use serde_json::json;

pub fn live(s: &mut State) {
    *s = State::new();
    s.data = daemon::snapshot().expect("Cannot read live lapisd");
    eprintln!(
        "Read {} sessions, {} categories, {} of {} transcript items",
        s.data.sessions.len(),
        s.data.categories.len(),
        s.data.history.items.len(),
        s.data.history.total
    );
}
fn item(
    id: &str,
    kind: &str,
    title: &str,
    text: &str,
    tool: &str,
    duration: u64,
) -> TranscriptItem {
    serde_json::from_value(json!({"id":id,"kind":kind,"title":title,"text":text,"toolName":tool,"durationMs":duration})).unwrap()
}
pub fn showcase(s: &mut State) {
    *s = State::new();
    s.machines
        .extend(["anvil", "tetra", "devbox"].map(String::from));
    let groups = [
        (
            "apps",
            vec![
                ("lapis.rs", "codex"),
                ("phonon", "agy"),
                ("lapis-studio", "claude"),
            ],
        ),
        ("infinity", vec![("brrr", "agy"), ("main", "codex")]),
        ("minecraft", vec![("cs", "agy"), ("mkw/nsmbw", "claude")]),
        ("quick Qs", vec![("SI", "agy"), ("taxes", "agy")]),
        ("research", vec![("reader", "codex")]),
    ];
    for (category, tabs) in groups {
        s.data.categories.push(CategoryMetaDto {
            name: category.into(),
            color: ["#deb08d", "#a0becb", "#a3bf99", "#c6add2", "#d0b975"][s.data.categories.len()]
                .into(),
        });
        for (name, harness) in tabs {
            let model = &s.groups.iter().find(|g| g.id == harness).unwrap().models[0];
            let session:SessionInfo=serde_json::from_value(json!({
                "id":name,"title":name,"category":category,"categoryColor":"","harness":harness,
                "program":harness,"cwd":format!("~/dev/{name}"),"cols":100,"rows":32,"alive":true,"pid":0,
                "model":model.label,"effort":"high","viewMode":"thread",
                "status":if matches!(name,"lapis.rs"|"phonon"){"working"}else{"idle"},
                "needsMe":false,"unseen":matches!(name,"lapis-studio"|"brrr"|"cs"|"SI"),
                "judgeReason":"","conversationPath":"","remoteHost":"","contextTokens":82000,"contextWindow":400000,"mirrored":false
            })).unwrap();
            s.data.sessions.push(session);
        }
    }
    s.data.selected = "lapis.rs".into();
    s.data.sessions[0].offer=Some(OfferInfo{key:"demo".into(),text:"Check both shortcuts with a multi-line draft, then make sure Esc restores the cursor to the same spot.".into(),author:"GPT-6.3 Astra · high".into(),seen:false});
    s.data.history = History {
        items: vec![
            item(
                "ask",
                "prompt",
                "",
                "Can I change the model and thinking level in Lapis without losing my draft?",
                "",
                0,
            ),
            item(
                "cmd",
                "tool",
                "Ran a command",
                "cargo test composer",
                "run_command",
                14000,
            ),
            item(
                "edit",
                "tool",
                "Edited a file",
                "src/composer.rs",
                "edit",
                8000,
            ),
            item("reply", "reply", "", REPLY, "", 0),
            item(
                "check",
                "tool",
                "Checking focus",
                "Testing keyboard navigation with an unsent prompt.",
                "run_command",
                0,
            ),
        ],
        total: 5,
        thought: "Checking that the cursor returns to the composer after you close the picker."
            .into(),
        steps: 4,
        ..History::default()
    };
    s.sample_elapsed = Some(18000);
    s.voice = Some(0.72);
    s.level = Some(rune::Live::new(0.72));
}
const REPLY: &str = "Yes. Press **⌘J** to open the model picker. Your draft stays in the composer while you choose a model and adjust its thinking level.\n\n```rust\nif event.is_command('j') {\n    state.toggle(false, tx);\n}\n```\n\n| Shortcut | Action | Draft |\n|:---|:---|:---|\n| ↑  ↓ | Choose a model | Preserved |\n| ←  → | Adjust thinking | Preserved |\n| Return | Apply the change | Ready to send |";
pub fn picker(s: &mut State) {
    showcase(s);
    s.data.sessions[0].status = "idle".into();
    s.data.sessions[0].offer = None;
    s.data.history.items.truncate(4);
    s.data.history.total = 4;
    s.data.history.items[3].text="Yes. Press **⌘J** to open the model picker. Your draft stays in the composer while you choose a model and adjust its thinking level.\n\n- Use ↑ and ↓ to move through models.\n- Use ← and → to adjust thinking.\n- Press Return to apply or Esc to cancel.".into();
    s.editor
        .replace_text("Check the keyboard shortcuts with an unsent draft.");
    s.voice = None;
    s.panel = Some(Picker::new(s, false))
}
pub fn launcher(s: &mut State) {
    showcase(s);
    s.data.history.items[3].text="Yes. Press **⌘J** to open the model picker. Your draft stays in the composer while you choose a model and adjust its thinking level.".into();
    s.panel = Some(Picker::new(s, true))
}
pub fn details(s: &mut State) {
    launcher(s);
    let p = s.panel.as_mut().unwrap();
    p.harnesses = false;
    s.voice = None;
    s.data.sessions[0].offer = None;
    p.folders = [
        "~/dev/phonon",
        "~/dev/lapis-studio",
        "~/dev/belt",
        "~/Documents",
        "~",
    ]
    .map(String::from)
    .into();
}
pub fn empty(s: &mut State) {
    showcase(s);
    s.data.history = History::default();
    s.data.sessions[0].offer = None;
    s.data.sessions[0].status = "idle".into();
    s.voice = None;
}

pub fn expanded(s: &mut State) {
    showcase(s);
    s.open.insert("work-cmd".into());
    s.data.history.items[2].added_lines = 18;
    s.data.history.items[2].removed_lines = 6;
}
pub fn settings(s: &mut State) {
    picker(s);
    s.panel = None;
    s.dialog.kind = crate::modals::Modal::Settings;
}
use lapis_core::{RenderFrameDto, StyledRunDto};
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

pub fn terminal(s: &mut State) {
    empty(s);
    s.terminal = true;
    s.term.find = true;
    s.term.query.replace_text("render");
    let mut vt = lapis_vt::VtTerminal::new(132, 36).unwrap();
    for i in 0..64 {
        vt.write_bytes(format!("   Compiling crate {i}\r\n").as_bytes());
    }
    let source = include_str!("../assets/terminal.txt")
        .replace('§', "\x1b")
        .replace('\n', "\r\n");

    vt.write_bytes(source.as_bytes());
    vt.write_bytes(b"\x1b[5 q\x1b[1;38;2;169;202;135m  lapis.rs \x1b[0;38;5;110mgit:(rune-alacritty-ui) \x1b[0m$ ");
    s.data.history.terminal = Some(frame_to_dto(vt.render_frame().unwrap()).into());
}
