use super::fields::settings;
use crate::{
    State,
    picker::{Field, Picker},
    ui::*,
};
use lapis_core::HarnessCatalogDto as Group;
use rune::{Align, Side, tok::motion};

fn short(e: &str) -> &str {
    match e {
        "low" => "Low",
        "medium" | "med" => "Med",
        "high" => "High",
        "xhigh" => "XHigh",
        "max" => "Max",
        _ => e,
    }
}
pub(super) fn selected(row: El, active: bool, h: f32) -> El {
    let row = row.h(h).w_full().center_y().radius(7.);
    if active {
        row.fill(c(ACTIVE))
            .child(rail().key("selection").absolute(3., (h - 18.) / 2.))
    } else {
        row
    }
}
pub(super) fn choice(name: &str, active: bool) -> El {
    if active {
        strong(name, 14., TEXT)
    } else {
        label(name, 14., SOFT)
    }
}
fn header(s: &State, p: &Picker) -> El {
    let g = &s.groups[p.harness];
    let mut bar = row()
        .h(if p.launcher { 52. } else { 43. })
        .corners([13., 13., 0., 0.])
        .w_full()
        .center_y()
        .px(17.)
        .gap(9.)
        .fill(c(STAGE));
    if p.harnesses {
        bar = bar.child(strong(
            if p.launcher {
                "New Chat"
            } else {
                "Switch Harness"
            },
            16.5,
            TEXT,
        ));
    } else {
        if p.launcher {
            bar = bar.child(icon(&LEFT, 16.).color(c(SOFT)).on_press(State::picker_back))
        }
        bar = bar
            .child(mark(&g.id, 18., TEXT))
            .child(strong(&g.label, 16.5, TEXT));
        if p.launcher {
            bar = bar.child(label(&s.machines[p.machine], 14., SOFT).truncate())
        }
    }
    bar.child(gap())
        .child(icon(&CLOSE, 17.).color(c(SOFT)).on_press(State::dismiss))
}
fn machines(s: &State, p: &Picker) -> El {
    let mut strip = row().w_full().h(42.).center_y().gap(18.);
    let start = p.machine.saturating_sub(3);
    for (i, m) in s.machines.iter().enumerate().skip(start).take(4) {
        let active = i == p.machine;
        let id = if i == 0 { &LAPTOP } else { &SERVER };
        strip = strip.child(
            row()
                .center_y()
                .gap(8.)
                .shrink()
                .h_full()
                .child(icon(id, 19.).color(c(if active { TEXT } else { SOFT })))
                .child(choice(m, active).truncate())
                .on_press(move |s: &mut State| s.machine(i))
                .border_sides([0., 0., if active { 1.5 } else { 0. }, 0.], c(ACCENT)),
        );
    }
    col().w_full().px(20.).child(strip).child(line())
}
fn harnesses(s: &State, p: &Picker) -> El {
    let mut list = col().w_full().py(8.).px(8.);
    for (i, g) in s.groups.iter().enumerate() {
        let active = p.harness == i;
        let entry = g.models.get(if active { p.model } else { 0 });
        let mut item = selected(row(), active, 36.)
            .px(13.)
            .gap(10.)
            .child(mark(&g.id, 18., if active { ACCENT } else { SOFT }))
            .child(if active {
                strong(&g.label, 15., TEXT)
            } else {
                label(&g.label, 15., TEXT)
            })
            .child(gap());
        if let Some(m) = entry {
            item = item.child(
                label(
                    &m.label,
                    13.5,
                    if active {
                        aura(&m.default_effort)
                    } else {
                        SOFT
                    },
                )
                .truncate(),
            )
        }
        list = list.child(
            item.on_press(move |s: &mut State, tx: &mut Tx| s.choose_harness(i, tx))
                .child(
                    icon(&RIGHT, 13.)
                        .color(c(SOFT))
                        .opacity(if active { 1. } else { 0. }),
                ),
        );
    }
    list
}
fn models(g: &Group, p: &Picker) -> El {
    let mut list = col().w_full().pt(8.).px(8.);
    let n = g.models.len().min(6);
    let start = (p.model + 1).saturating_sub(n).min(g.models.len() - n);
    for (i, m) in g.models.iter().enumerate().skip(start).take(n) {
        let on = i == p.model;
        let e = if on { p.effort(g) } else { &m.default_effort };
        let ink = if on { aura(e) } else { SOFT };
        let item = selected(row(), on && p.field == Field::Model, 34.)
            .px(13.)
            .gap(9.)
            .child(
                icon(&CHECK, 15.)
                    .color(c(ink))
                    .opacity(if on { 1. } else { 0. }),
            )
            .child(if on {
                strong(&m.label, 15., ink).truncate()
            } else {
                label(&m.label, 15., ink).truncate()
            })
            .child(gap())
            .child(strong(short(e), 13., ink));
        list = list.child(item.on_press(move |s: &mut State, tx: &mut Tx| s.choose_model(i, tx)));
    }
    list
}

fn thinking(p: &Picker, g: &Group) -> El {
    let Some(model) = p.entry(g) else { return el() };
    if model.efforts.is_empty() {
        return el();
    }
    let w = if p.launcher { 368. } else { 302. };
    let color = c(aura(p.effort(g)));
    let mut track = el().w(w).h(42.).child(
        el().absolute(0., 9.)
            .size(w, 3.5)
            .radius(2.)
            .fill(c(0x423f3c)),
    );
    let x = |i: usize| {
        14. + (w - 28.) * i as f32 / (model.efforts.len().saturating_sub(1).max(1) as f32)
    };
    let pos = x(p.depth);
    track = track.child(
        el().key("depth-fill")
            .absolute(0., 9.)
            .size(pos, 3.5)
            .radius(2.)
            .fill(color)
            .motion(motion::SNAPPY),
    );
    for (i, e) in model.efforts.iter().enumerate() {
        let on = i == p.depth;
        let caption = row().w(52.).h(18.).center().absolute(x(i) - 26., 22.);
        track = track
            .child(
                el().absolute(x(i) - 2.5, 8.25)
                    .on_press(move |s: &mut State| s.choose_effort(i))
                    .size(5., 5.)
                    .radius(2.5)
                    .fill(if i <= p.depth { color } else { c(0x746f69) }),
            )
            .child(
                caption
                    .on_press(move |s: &mut State| s.choose_effort(i))
                    .child(if on {
                        strong(short(e), 12.5, aura(e))
                    } else {
                        label(short(e), 12., SOFT)
                    }),
            );
    }
    track = track.child(
        el().key("depth-knob")
            .absolute(pos - 6., 4.75)
            .size(12., 12.)
            .radius(6.)
            .fill(color)
            .border(1.4, c(PANEL))
            .shadow(0., 6., color.alpha(0.4))
            .motion(motion::SNAPPY),
    );
    if p.launcher {
        row()
            .h(61.)
            .w_full()
            .px(22.)
            .center_y()
            .child(strong("Thinking", 14., SOFT).w(92.))
            .child(track)
    } else {
        col()
            .w_full()
            .px(21.)
            .pt(12.)
            .pb(14.)
            .gap(5.)
            .child(strong("Thinking", 13., SOFT))
            .child(track)
    }
}
fn footer(p: &Picker) -> El {
    let mut bar = row()
        .key(format!("footer-{:?}", p.field))
        .w_full()
        .h(50.)
        .corners([0., 0., 13., 13.])
        .fill(c(STAGE))
        .px(18.)
        .center_y()
        .gap(15.);
    let hints = if p.harnesses {
        vec![("↑↓", "Harness"), ("←→", "Machine"), ("↩", "Next")]
    } else if p.field == Field::Model {
        vec![
            ("Tab", "Next"),
            ("↑↓", "Model"),
            ("←→", "Thinking"),
            ("⌫", "Back"),
        ]
    } else {
        vec![
            ("Tab", "Next"),
            (
                if p.field == Field::Folder {
                    "↑↓"
                } else {
                    "←→"
                },
                "Pick",
            ),
            ("Esc", "Close"),
        ]
    };
    for (key, title) in hints {
        bar = bar.child(
            row()
                .key(format!("hint-{title}"))
                .center_y()
                .gap(5.)
                .child(strong(key, 13., TEXT))
                .child(label(title, 13., SOFT)),
        )
    }
    bar.child(gap()).child(
        row()
            .h(30.)
            .px(12.)
            .center()
            .radius(7.)
            .fill(c(ACTIVE))
            .on_press(State::commit_picker)
            .child(strong("Start", 14., TEXT))
            .child(el().w(8.))
            .child(strong("⌘", 14., TEXT))
            .child(strong("↩", 14., TEXT)),
    )
}

pub fn view(s: &State, p: &Picker, height: f32) -> El {
    let g = &s.groups[p.harness];
    let mut menu = col()
        .key(if p.harnesses {
            "harness-list"
        } else {
            "model-list"
        })
        .w(if p.launcher { 504. } else { 344. })
        .fill(c(PANEL))
        .radius(14.)
        .shadow(6., 32., Color::BLACK.alpha(0.54))
        .shadow_outside()
        .border_layout()
        .border(0.9, c(0x45413d))
        .modal_tx(true, State::dismiss)
        .child(header(s, p))
        .child(line());
    if p.harnesses {
        if p.launcher {
            menu = menu.child(machines(s, p))
        }
        menu = menu.child(harnesses(s, p))
    } else {
        menu = menu.child(models(g, p)).child(thinking(p, g));
        if p.launcher {
            menu = menu
                .child(col().w_full().px(24.).child(line()))
                .child(settings(s, p, g))
        } else {
            let switch = selected(row(), p.model == g.models.len(), 34.)
                .px(10.)
                .gap(10.)
                .child(icon(&SWAP, 16.).color(c(SOFT)))
                .child(label("Switch Harness", 14., TEXT))
                .child(gap())
                .child(keycap("Tab"))
                .on_press(State::picker_back);
            menu = menu
                .child(line())
                .child(col().w_full().px(8.).py(7.).child(switch))
        }
    }
    if p.launcher {
        menu = menu.child(line()).child(footer(p));
        col()
            .absolute(0., 0.)
            .w_full()
            .h(height)
            .center()
            .fill(Color::BLACK.alpha(0.48))
            .child(menu)
    } else {
        menu.anchored(
            if s.terminal {
                "model-trigger"
            } else {
                "model-anchor"
            },
            Side::Top,
            Align::Start,
            8.,
        )
    }
}
