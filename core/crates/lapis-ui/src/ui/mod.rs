pub mod composer;
pub(crate) mod media;
pub mod thread;
use crate::{State, panels, state::canonical};
pub use rune::{Color, El, Icon, TextStyle, Tx, col, el, icon, row, text};
use rune::{Cx, ScrollSpec};
use rune_kit_core::{ScrollBar, ScrollBarStyle};

pub const TEXT: u32 = 0xeeeae1;
pub const SOFT: u32 = 0xbab5aa;
pub const DIM: u32 = 0xa29c92;
pub const ACCENT: u32 = 0xec825a;
pub const STAGE: u32 = 0x1f1e1d;
pub const SIDE: u32 = 0x171615;
pub const PANEL: u32 = 0x262523;
pub const ACTIVE: u32 = 0x383735;
pub const LINE: u32 = 0x403d39;
pub fn c(n: u32) -> Color {
    Color::srgb(n)
}
pub fn aura(e: &str) -> u32 {
    match e {
        "low" => 0x8e98aa,
        "med" | "medium" => 0x74b0e0,
        "high" => 0xe5b063,
        "xhigh" => 0xe8865e,
        "max" => 0xcf8aeb,
        _ => SOFT,
    }
}
pub fn font(size: f32, weight: f32) -> TextStyle {
    TextStyle::new(size, weight)
}
pub fn label(x: impl AsRef<str>, size: f32, color: u32) -> El {
    text(x.as_ref().to_owned())
        .font(font(size, 400.))
        .color(c(color))
}
pub fn strong(x: impl AsRef<str>, size: f32, color: u32) -> El {
    label(x, size, color).font(font(size, 540.))
}
pub fn line() -> El {
    el().w_full().h(0.7).fill(c(LINE))
}
pub fn gap() -> El {
    el().grow(1.)
}
pub fn rail() -> El {
    el().w(2.).h(18.).radius(1.).fill(c(ACCENT))
}
pub fn keycap(x: &str) -> El {
    row()
        .center()
        .h(21.)
        .px(6.)
        .radius(4.)
        .border_layout()
        .border(0.8, c(0x56524c))
        .child(label(x, 11.5, SOFT).font(font(11.5, 500.).mono().lh(12.)))
}
pub fn scrollbar(view: El) -> El {
    view.scroll_bar_styled(
        ScrollBarStyle::native(c(0x474440), c(0x757068))
            .inside()
            .width(3.)
            .hover_width(5.)
            .thumb_only(),
    )
}
macro_rules! glyph{
    ($id:ident,$d:literal)=>{pub static $id:Icon=Icon{name:stringify!($id),view:24.,body:concat!(r#"<path stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" fill="none" d=""#,$d,r#""/>"#)};};
}
glyph!(PLUS, "M4 12h16M12 4v16");
glyph!(UP, "M12 19V5M5 12l7-7 7 7");
glyph!(RIGHT, "M8 5l7 7-7 7");
glyph!(LEFT, "M16 5l-7 7 7 7");
glyph!(DOWN, "M5 9l7 7 7-7");
glyph!(CLOSE, "M6 6l12 12M18 6L6 18");
glyph!(CHECK, "M4 13l5 5L20 5");
glyph!(LAPTOP, "M3 18V6q0-1 1-1h16q1 0 1 1v12M1 18h22");
glyph!(
    SERVER,
    "M4 4h16q2 0 2 2v12q0 2-2 2H4q-2 0-2-2V6q0-2 2-2M2 9h20M2 15h20M18 6.5h.2M18 12h.2M18 17.5h.2"
);
glyph!(
    FOLDER,
    "M2 6q0-2 2-2h5l3 3h8q2 0 2 2v9q0 2-2 2H4q-2 0-2-2V6ZM2 9h20"
);
glyph!(
    COPY,
    "M10 8h9q2 0 2 2v9q0 2-2 2h-9q-2 0-2-2v-9q0-2 2-2ZM15 5q0-2-2-2H5q-2 0-2 2v8q0 2 2 2"
);
glyph!(SHELL, "M4 6l7 6-7 6M13 18h7");
glyph!(SWAP, "M3 8h18l-4-4M21 16H3l4 4");
glyph!(PENCIL, "M4 20l4-1L20 7l-3-3L5 16Z");
pub fn mark(id: &str, size: f32, ink: u32) -> El {
    macro_rules! asset {
        ($name:literal) => {{
            static MARK: Icon =
                Icon::svg($name, include_str!(concat!("../../assets/", $name, ".svg")));
            &MARK
        }};
    }
    let glyph = match canonical(id) {
        "agy" => asset!("agy"),
        "codex" => asset!("codex"),
        "claude" => asset!("claude"),
        "omp" => asset!("omp"),
        "opencode" => asset!("opencode"),
        "kimi" => asset!("kimi"),
        "grok" => asset!("grok"),
        _ => &SHELL,
    };
    icon(glyph, size).color(c(ink))
}

fn sidebar(s: &State, side_w: f32) -> El {
    let mut list = col()
        .key("sidebar-scroll")
        .w_full()
        .grow(1.)
        .min_h(0.)
        .px(8.)
        .pb(12.)
        .gap(19.)
        .scroll(ScrollSpec::default())
        .scroll_fade(rune::ScrollFade::feather(18.));
    for cat in &s.data.categories {
        let name = cat.name.clone();
        let edit = name.clone();
        let closed = s.collapsed.contains(&name);
        let tint = u32::from_str_radix(cat.color.trim_start_matches('#'), 16).unwrap_or(SOFT);
        let mut head = row()
            .w_full()
            .h(31.)
            .center_y()
            .px(12.)
            .gap(6.)
            .child(strong(if name.is_empty() { "Other" } else { &name }, 16., tint).truncate())
            .on_secondary_press(move |s: &mut State, _, tx| s.category_prompt(edit.clone(), tx))
            .on_press(move |s: &mut State| {
                if !s.collapsed.remove(&name) {
                    s.collapsed.insert(name.clone());
                }
            });
        if closed {
            head = head.child(icon(&RIGHT, 12.).color(c(tint)))
        }
        let mut group = col().w_full().child(head);
        if !closed {
            for item in s.data.sessions.iter().filter(|x| x.category == cat.name) {
                let active = item.id == s.data.selected;
                let ink = if active { TEXT } else { SOFT };
                let id = item.id.clone();
                let context = id.clone();
                let mut tile = row()
                    .key(format!("session-{id}"))
                    .w_full()
                    .h(44.)
                    .center_y()
                    .radius(8.)
                    .pr(14.)
                    .gap(10.)
                    .role("button")
                    .label(item.title.clone())
                    .on_secondary_press(move |s: &mut State, _, tx| {
                        s.select(context.clone(), tx);
                        s.show(crate::modals::Modal::Session, tx);
                    })
                    .on_press(move |s: &mut State, tx: &mut Tx| s.select(id.clone(), tx));
                if active {
                    tile = tile.fill(c(0x343331)).child(rail().absolute(3.5, 13.))
                } else {
                    tile = tile.hover_fill(c(0x242321))
                }
                tile = tile.pl(11.).child(mark(&item.harness, 18., ink)).child(
                    label(
                        if item.title.is_empty() {
                            &item.harness
                        } else {
                            &item.title
                        },
                        18.,
                        ink,
                    )
                    .font(font(18., if active { 510. } else { 400. }))
                    .grow(1.)
                    .truncate(),
                );
                let dot = el().size(6., 6.).radius(3.);
                if item.status == "working" {
                    tile = tile.child(dot.key(format!("working-{}", item.id)).fill(c(ACCENT)))
                } else if (item.unseen || item.needs_me) && !s.seen.contains(&item.id) {
                    tile = tile.child(
                        el().key(format!("unseen-{}", item.id))
                            .size(7., 7.)
                            .radius(3.5)
                            .border(1.5, c(ACCENT)),
                    )
                }
                group = group.child(tile);
            }
        }
        list = list.child(group);
    }
    let new = row()
        .key("new-chat")
        .h(43.)
        .w_full()
        .center_y()
        .px(12.)
        .gap(10.)
        .radius(8.)
        .hover_fill(c(0x2b2927))
        .child(icon(&PLUS, 18.).color(c(SOFT)))
        .child(strong("New Chat", 16., SOFT).font(font(16., 540.).lh(16.)))
        .child(gap())
        .child(keycap("⌘T"))
        .on_press(|s: &mut State, tx: &mut Tx| s.toggle(true, tx));
    col()
        .w(side_w)
        .h_full()
        .child(el().w_full().h(42.).window_drag())
        .child(scrollbar(list))
        .child(col().w_full().px(9.).pb(13.).pt(6.).child(new))
}

pub fn view(s: &State, cx: &mut Cx<State>) -> El {
    let (w, h) = cx.window_size();
    let side_w = if w < 1080. { 216. } else { 260. };
    let drawer_w = side_w + 1.;
    let sidebar_width = if s.config.sidebar_visible {
        drawer_w
    } else {
        0.
    };
    let peer = s.term.peer.as_ref().filter(|_| !s.term.zoom);
    let available = (w - sidebar_width)
        / if peer.is_some() && !s.term.down {
            2.
        } else {
            1.
        };
    let gutter = if available < 900. { 24. } else { 44. };
    let configured_max = s.config.reading_width.clamp(40, 100) as f32 * 10.;
    // On half-screen / compact windows, let the thread and composer use the full
    // stage width instead of clamping tightly to a narrow reading measure.
    let max_width = if available < 980. {
        (available - gutter).max(configured_max)
    } else {
        configured_max.max(780.)
    };
    let width = (available - gutter).clamp(240., max_width);
    let surface = crate::modals::settings::stage(s);
    let mut stage = col()
        .key("active-stage")
        .grow(1.)
        .min_w(0.)
        .h_full()
        .items_center()
        .fill(c(surface))
        .pb(if s.terminal { 0. } else { 26. });
    let stage_h = (h - if s.config.previews_visible { 48. } else { 0. }).max(200.);
    let pane_h = if peer.is_some() && s.term.down {
        (stage_h - 1.) / 2.
    } else {
        stage_h
    };
    let main_bounds = (
        (available - 28.).max(100.),
        (pane_h - 42. - 31. - 38.).max(100.),
    );
    let peer_bounds = ((available - 28.).max(100.), (pane_h - 42. - 31.).max(100.));
    if s.terminal {
        stage = stage
            .child(crate::terminal::view(
                s,
                &s.data.selected,
                s.data.history.terminal.as_deref(),
                false,
                main_bounds,
            ))
            .child(
                row()
                    .h(38.)
                    .center_y()
                    .gap(14.)
                    .child(
                        row()
                            .key("thread-toggle")
                            .center_y()
                            .gap(6.)
                            .child(strong("Thread", 14., SOFT))
                            .child(keycap("⌘E"))
                            .on_press(|s: &mut State, tx: &mut Tx| {
                                s.command("Toggle Thread / Terminal", tx)
                            }),
                    )
                    .child(el().w(1.).h(16.).fill(c(LINE)))
                    .child(
                        row()
                            .key("model-trigger")
                            .center_y()
                            .gap(6.)
                            .child(label(s.model_name(), 14., SOFT).max_w(180.).truncate())
                            .child(keycap("⌘J"))
                            .on_press(|s: &mut State, tx: &mut Tx| s.toggle(false, tx)),
                    )
                    .key("compose-frame"),
            );
    } else {
        stage = stage
            .on_drop_files(State::drop_files)
            .child(thread::view(s, width));
    }
    if !s.status().is_empty() {
        stage = stage.child(
            row()
                .w(width)
                .pb(8.)
                .center_y()
                .gap(8.)
                .child(label(s.status(), 14., ACCENT).truncate())
                .on_press(|s: &mut State| s.notice.clear()),
        );
    }
    if !s.terminal {
        stage = stage.child(composer::view(s, width));
    }
    if let Some(id) = peer {
        let mut panes = if s.term.down { col() } else { row() };
        let other = crate::terminal::view(s, id, s.data.peer.as_deref(), true, peer_bounds);
        panes = panes
            .key(if s.term.down {
                "split-down"
            } else {
                "split-right"
            })
            .w_full()
            .h_full()
            .gap(1.)
            .fill(c(0x282725));
        let wrap = |tile: El| col().grow(1.).min_h(0.).min_w(0.).child(tile);
        stage = if s.term.down {
            panes
                .child(wrap(stage).key("first").h(0.))
                .child(wrap(other).key("second").h(0.))
        } else {
            panes
                .child(wrap(stage).key("first").w(0.))
                .child(wrap(other).key("second").w(0.))
        };
    }
    if s.config.previews_visible {
        let mut previews = row()
            .h(48.)
            .w_full()
            .px(10.)
            .gap(12.)
            .center_y()
            .scroll(ScrollSpec::default());
        for x in &s.data.sessions {
            let id = x.id.clone();
            previews = previews.child(
                col()
                    .w(152.)
                    .gap(2.)
                    .child(
                        strong(
                            &x.title,
                            13.,
                            if x.id == s.data.selected {
                                ACCENT
                            } else {
                                TEXT
                            },
                        )
                        .truncate(),
                    )
                    .child(label(&x.preview, 12., SOFT).truncate())
                    .on_press(move |s: &mut State, tx: &mut Tx| s.select(id.clone(), tx)),
            );
        }
        stage = col().h_full().child(stage.h(0.)).child(previews);
    }
    let open = s.config.sidebar_visible;
    let drawer = el()
        .key("sidebar-drawer")
        .w(if open { drawer_w } else { 0. })
        .min_w(0.)
        .h_full()
        .clip_rounded(0.)
        .child(
            row()
                .key("sidebar-track")
                .absolute(if open { 0. } else { -drawer_w }, 0.)
                .w(drawer_w)
                .h_full()
                .child(
                    col()
                        .w(side_w)
                        .h_full()
                        .fill(c(SIDE))
                        .child(sidebar(s, side_w)),
                )
                .child(el().w(1.).h_full().fill(c(0x282725))),
        );
    let mut root = row()
        .w_full()
        .h_full()
        .fill(c(surface))
        .key("workspace")
        .child(drawer)
        .child(
            col()
                .key("stage-slot")
                .grow(1.)
                .h_full()
                .min_w(0.)
                .child(stage),
        );
    if let Some(p) = &s.panel {
        root = root.child(panels::view(s, p, h))
    }
    if s.dialog.kind != crate::modals::Modal::Closed {
        root = root.child(crate::modals::overlay(s, h))
    }
    let suggestions = s.suggestions();
    if !suggestions.is_empty() && s.panel.is_none() && s.dialog.kind == crate::modals::Modal::Closed
    {
        let mut list = col()
            .w(width)
            .px(8.)
            .py(8.)
            .fill(c(PANEL))
            .radius(10.)
            .border(1., c(LINE))
            .anchored("compose-frame", rune::Side::Top, rune::Align::Start, 8.);
        for (i, x) in suggestions.iter().enumerate() {
            list = list.child(
                row()
                    .h(37.)
                    .w_full()
                    .center_y()
                    .gap(10.)
                    .px(9.)
                    .radius(6.)
                    .fill(c(if i == s.slash_index % suggestions.len() {
                        ACTIVE
                    } else {
                        PANEL
                    }))
                    .child(strong(
                        format!("/{}", x.name.trim_start_matches('/')),
                        15.,
                        TEXT,
                    ))
                    .child(label(&x.description, 14., SOFT).truncate())
                    .on_press(move |s: &mut State, tx: &mut Tx| s.use_slash(i, tx)),
            );
        }
        root = root.child(list);
    } else if !s.terminal
        && s.panel.is_none()
        && s.dialog.kind == crate::modals::Modal::Closed
        && s.scrolled_up.load(std::sync::atomic::Ordering::Acquire)
    {
        let jump = row()
            .key("scroll-bottom")
            .role("button")
            .label("Scroll to bottom")
            .center()
            .size(36., 36.)
            .radius(18.)
            .fill(c(0x2b2927))
            .hover_fill(c(0x3a3733))
            .border(0.9, c(0x524e48))
            .shadow(0., 4., c(0x000000).alpha(0.38))
            .anchored("compose-frame", rune::Side::Top, rune::Align::Center, 12.)
            .child(icon(&DOWN, 18.).color(c(TEXT)))
            .on_press(State::scroll_thread_to_bottom);
        root = root.child(jump);
    }
    root
}
