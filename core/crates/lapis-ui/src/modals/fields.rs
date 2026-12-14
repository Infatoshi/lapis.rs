use super::panels::{choice, selected};
use crate::{
    State,
    picker::{Field, Picker},
    ui::*,
};
use lapis_core::HarnessCatalogDto as Group;
use rune::text_input;
fn option(name: &str, active: bool) -> El {
    let item = choice(name, active).px(7.).py(4.).radius(6.);
    if active {
        item.key(format!("selected-{name}"))
            .fill(c(0x51392e))
            .color(c(0xffb590))
    } else {
        item.hover_fill(c(ACTIVE))
    }
}
fn setting(p: &Picker, field: Field, title: &str, height: f32) -> El {
    let focused = p.field == field;
    selected(row(), focused, height)
        .px(14.)
        .child(strong(title, 14., if focused { TEXT } else { SOFT }).w(92.))
}
pub fn settings(s: &State, p: &Picker, g: &Group) -> El {
    let mut fields = col().w_full().px(8.).pt(6.).pb(12.);
    if !g.modes.is_empty() {
        let mut modes = row().gap(5.).center_y();
        for (i, m) in g.modes.iter().enumerate() {
            modes = modes.child(
                option(
                    match m.as_str() {
                        "full" => "Full access",
                        "auto" => "Auto",
                        "edits" => "Accept edits",
                        _ => m,
                    },
                    p.mode == i,
                )
                .on_press(move |s: &mut State, tx: &mut Tx| s.pick_field(Field::Mode, i, tx)),
            );
        }
        fields = fields.child(setting(p, Field::Mode, "Mode", 40.).child(modes));
    }
    let directory = if p.field == Field::Folder {
        text_input(&p.folder, font(14., 400.).mono())
            .key("folder")
            .label("Folder")
            .single_line()
            .grow(1.)
            .min_w(0.)
            .color(c(TEXT))
            .caret(c(ACCENT), c(0x784628))
            .placeholder("Home folder", c(SOFT))
            .on_edit_opt(|s: &mut State| Some(&mut s.panel.as_mut()?.folder))
    } else {
        label(&p.folder.text, 14., TEXT)
            .key("folder-display")
            .font(font(14., 400.).mono())
            .grow(1.)
            .truncate_middle()
    };
    let mut recent = row().key("recent").gap(6.).w(364.).center_y();
    for f in p.folders.iter().filter(|f| **f != p.folder.text).take(5) {
        let path = f.clone();
        recent = recent.child(
            label(f.rsplit('/').next().unwrap_or(f), 13., SOFT)
                .px(7.)
                .py(2.)
                .radius(5.)
                .fill(c(0x33312e))
                .key(format!("path-{path}"))
                .truncate()
                .on_press(move |s: &mut State| {
                    if let Some(p) = s.panel.as_mut() {
                        p.folder.replace_text(&path)
                    }
                }),
        )
    }
    fields = fields
        .child(
            setting(p, Field::Folder, "Folder", 40.)
                .child(
                    directory
                        .on_press(|s: &mut State, tx: &mut Tx| s.pick_field(Field::Folder, 0, tx)),
                )
                .child(
                    icon(&FOLDER, 17.)
                        .key("browse-folder")
                        .color(c(SOFT))
                        .on_press(State::browse),
                ),
        )
        .child(row().pl(106.).h(26.).w_full().child(recent));
    let mut categories = row()
        .key("category-choices")
        .grow(1.)
        .min_w(0.)
        .gap(3.)
        .center_y();
    let start = p
        .category
        .saturating_sub(3)
        .min(s.data.categories.len().saturating_sub(5));
    for (i, cat) in s.data.categories.iter().enumerate().skip(start).take(5) {
        categories = categories.child(
            option(&cat.name, p.category == i)
                .truncate()
                .on_press(move |s: &mut State, tx: &mut Tx| s.pick_field(Field::Category, i, tx)),
        )
    }
    if let Some(edit) = &p.custom_category {
        categories = text_input(edit, font(14., 400.))
            .key("category")
            .label("Category")
            .single_line()
            .grow(1.)
            .min_w(0.)
            .color(c(TEXT))
            .caret(c(ACCENT), c(0x784628))
            .placeholder("Category name", c(SOFT))
            .on_edit_opt(|s: &mut State| s.panel.as_mut()?.custom_category.as_mut());
    }
    let title = if p.field == Field::Title {
        text_input(&p.title, font(14., 400.))
            .key("title")
            .label("Title")
            .single_line()
            .grow(1.)
            .min_w(0.)
            .color(c(TEXT))
            .caret(c(ACCENT), c(0x784628))
            .placeholder("Optional", c(SOFT))
            .on_edit_opt(|s: &mut State| Some(&mut s.panel.as_mut()?.title))
    } else if p.title.text.is_empty() {
        label("Optional", 14., SOFT)
    } else {
        label(&p.title.text, 14., TEXT).truncate()
    };
    fields
        .child(
            setting(p, Field::Category, "Category", 40.)
                .child(categories)
                .child(
                    icon(&PENCIL, 16.)
                        .key("edit-category")
                        .label("Edit category")
                        .color(c(SOFT))
                        .on_press(State::edit_category),
                ),
        )
        .child(
            setting(p, Field::Title, "Title", 40.)
                .child(
                    row()
                        .h(28.)
                        .grow(1.)
                        .min_w(0.)
                        .center_y()
                        .px(7.)
                        .radius(6.)
                        .fill(c(0x201f1e))
                        .border(0.7, c(LINE))
                        .child(title),
                )
                .on_press(|s: &mut State, tx: &mut Tx| s.pick_field(Field::Title, 0, tx)),
        )
}
