use super::{Modal::*, *};
use crate::ui::*;
use rune::{ScrollSpec, text_input};

pub fn overlay(s: &State, height: f32) -> El {
    let d = &s.dialog;
    let mut card = col()
        .key("dialog")
        .w(560.)
        .max_h(height - 60.)
        .radius(16.)
        .fill(c(PANEL))
        .shadow(8., 38., Color::BLACK.alpha(0.5))
        .border(1., c(LINE))
        .modal_tx(true, State::close)
        .child(
            row()
                .w_full()
                .h(60.)
                .px(22.)
                .center_y()
                .child(strong(d.kind.title(), 19., TEXT))
                .child(gap())
                .child(keycap("Esc").on_press(State::close)),
        )
        .child(line());
    if d.kind.input() {
        let hint = match d.kind {
            RenameSession => "Session title",
            Category | Rename => "Category name",
            Palette => "Type a command or agent name",
            Resume => "Filter conversations",
            _ => "Search titles, folders and transcripts",
        };
        card = card
            .child(
                col().w_full().px(22.).py(15.).child(
                    text_input(&d.query, font(17., 400.))
                        .key("query")
                        .single_line()
                        .w_full()
                        .color(c(TEXT))
                        .placeholder(hint, c(DIM))
                        .caret(c(ACCENT), c(ACTIVE))
                        .on_edit(|s: &mut State| {
                            s.dialog.cursor = 0;
                            &mut s.dialog.query
                        }),
                ),
            )
            .child(line());
    }
    if d.kind == Settings {
        card = card.child(scrollbar(
            col()
                .w_full()
                .max_h(height - 122.)
                .scroll(ScrollSpec::default())
                .child(settings::view(s)),
        ))
    } else if matches!(d.kind, Category | Rename | Delete | RenameSession) {
        if d.kind == Delete {
            card = card.child(
                label(
                    format!("Remove “{}” from the workspace?", d.category),
                    16.,
                    TEXT,
                )
                .px(22.)
                .py(16.)
                .wrap(),
            )
        }
        let mut footer = row().w_full().h(62.).px(22.).center_y();
        if d.kind == Rename {
            footer = footer.child(label("Delete category…", 14., ACCENT).on_press(
                |s: &mut State, tx: &mut Tx| {
                    s.dialog.kind = Delete;
                    tx.blur()
                },
            ))
        }
        card = card.child(
            footer.child(gap()).child(
                strong(
                    if d.kind == Delete {
                        "Delete   ↵"
                    } else {
                        "Save   ↵"
                    },
                    15.,
                    TEXT,
                )
                .px(14.)
                .py(8.)
                .radius(7.)
                .fill(c(ACTIVE))
                .on_press(|s: &mut State, tx: &mut Tx| s.choose(0, tx)),
            ),
        );
    } else {
        let rows = s.rows();
        let mut list = col()
            .w_full()
            .max_h((height - 225.).min(448.))
            .px(9.)
            .py(8.)
            .scroll(ScrollSpec::default());
        if rows.is_empty() {
            list = list.child(
                label(
                    if !s.notice.is_empty() {
                        &s.notice
                    } else if d.kind == Attention {
                        "No agents need attention"
                    } else {
                        "No results yet"
                    },
                    15.,
                    DIM,
                )
                .px(14.)
                .py(15.),
            );
        }
        for (i, (title, detail, _)) in rows.into_iter().enumerate() {
            let mut item = row()
                .key(format!("result-{i}"))
                .w_full()
                .h(40.)
                .radius(7.)
                .px(13.)
                .center_y()
                .gap(14.)
                .child(strong(title, 15., TEXT).max_w(270.).truncate())
                .child(gap())
                .child(label(detail, 13., SOFT).shrink().truncate_middle());
            if i == d.cursor {
                item = item.fill(c(ACTIVE)).child(rail().absolute(3., 11.))
            }
            list = list.child(
                item.hover_fill(c(ACTIVE))
                    .on_press(move |s: &mut State, tx: &mut Tx| s.choose(i, tx)),
            );
        }
        card = card.child(scrollbar(list));
    }
    col()
        .absolute(0., 0.)
        .w_full()
        .h(height)
        .center()
        .fill(Color::BLACK.alpha(0.5))
        .child(card)
}
