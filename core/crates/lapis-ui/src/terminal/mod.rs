mod input;
use crate::{State, ui::*};
use lapis_core::{DaemonRequest as Q, RenderFrameDto as Frame, StyledRunDto};
use rune::{Span, TextEdit, rich, text_input};

#[derive(Default)]
pub struct Terminal {
    pub sent: std::collections::HashMap<String, (u16, u16)>,
    pub pane_size: std::collections::HashMap<String, (f32, f32)>,
    pub peer: Option<String>,
    pub down: bool,
    pub zoom: bool,
    pub find: bool,
    pub query: TextEdit,
    pub hit: usize,
    pub wheel: f32,
    pub launch_main: bool,
    pub side: Option<String>,
}

fn line_text(line: &[StyledRunDto]) -> String {
    line.iter().map(|r| r.text.as_str()).collect()
}
// VT emits ASCII runs and individual fallback cells. A clustered ZWJ cell
// takes the width of its base, even if its extension contains more pictographs.
fn columns(text: &str) -> usize {
    use unicode_width::UnicodeWidthChar;
    if text.is_ascii() {
        text.len()
    } else {
        text.chars()
            .next()
            .and_then(UnicodeWidthChar::width)
            .unwrap_or(1)
            .max(1)
    }
}
// Older peers can combine many non-ASCII cells into one style run.
fn segments(text: &str) -> impl Iterator<Item = &str> {
    use unicode_segmentation::UnicodeSegmentation;
    let ascii = text.is_ascii();
    ascii
        .then_some(text)
        .into_iter()
        .chain((!ascii).then(|| text.graphemes(true)).into_iter().flatten())
}

struct Grid {
    size: f32,
    height: f32,
    cw: f32,
    default_bg: u32,
}

impl Grid {
    fn paint(&self, line: &[StyledRunDto], needle: &str, hit: &mut usize, selected: usize) -> El {
        let mut matches = Vec::new();
        if !needle.is_empty() {
            for (i, m) in line_text(line).match_indices(needle) {
                matches.push((i, i + m.len(), *hit == selected));
                *hit += 1;
            }
        }
        let mut row = row().h(self.height).w_full();
        let mut offset = 0;
        let mut col = 0;
        for (i, run) in line.iter().enumerate() {
            let mut pieces = segments(&run.text).peekable();
            while let Some(piece) = pieces.next() {
                let len = piece.len();
                let width = columns(piece);
                let x = col as f32 * self.cw;
                col += width;
                // Inverse is already resolved by the VT. Concealed glyphs must
                // remain invisible under search highlights and custom stage colors.
                let mut span = Span::new(0, len).color(c(run.fg).alpha(if run.flags & 16 != 0 {
                    0.62
                } else {
                    1.
                }));
                if run.flags & 1 != 0 {
                    span = span.weight(700.)
                }
                if run.flags & 2 != 0 {
                    span = span.italic()
                }
                if run.flags & 4 != 0 {
                    span = span.underline(c(run.fg))
                }
                let mut spans = vec![span];
                for &(start, end, current) in &matches {
                    if start < offset + len && end > offset {
                        spans.push(
                            Span::new(start.saturating_sub(offset), (end - offset).min(len))
                                .bg(c(if current { 0xcd6536 } else { 0x764021 }), 0.)
                                .color(c(0xffffff)),
                        );
                    }
                }
                offset += len;
                let content = if run.fg == run.bg {
                    spans.clear();
                    " ".repeat(width)
                } else {
                    piece.to_owned()
                };
                let mut cell = rich(content, spans)
                    .font(font(self.size, 400.).mono().lh(self.height))
                    .absolute(x, 0.)
                    .size(width as f32 * self.cw, self.height)
                    .copy_breaks(0, u8::from(i + 1 == line.len() && pieces.peek().is_none()))
                    .selectable(true);
                if run.bg != self.default_bg {
                    cell = cell.fill(c(run.bg));
                }
                row = row.child(cell);
            }
        }
        row
    }
}

fn measure_cell(size: f32) -> (f32, f32) {
    let height = (size * 1.4).ceil();
    let cw = rune::text::measure("0000000000000000", &[], font(size, 400.).mono(), None).0 / 16.;
    (cw, height)
}

fn fit_metrics(base: f32, cols: u16, rows: u16, bounds: (f32, f32), fit: bool) -> (f32, f32, f32) {
    let (cw, height) = measure_cell(base);
    if !fit || bounds.0 <= 1. || bounds.1 <= 1. {
        return (base, height, cw);
    }
    let need_w = cols.max(1) as f32 * cw;
    let need_h = rows.max(1) as f32 * height;
    if need_w <= bounds.0 && need_h <= bounds.1 {
        return (base, height, cw);
    }
    let mut size = (base * (bounds.0 / need_w).min(bounds.1 / need_h)).clamp(8., base);
    for _ in 0..16 {
        let (cw, height) = measure_cell(size);
        if (cols.max(1) as f32 * cw <= bounds.0 + 0.5
            && rows.max(1) as f32 * height <= bounds.1 + 0.5)
            || size <= 8.
        {
            return (size, height, cw);
        }
        size = (size - 0.5).max(8.);
    }
    let (cw, height) = measure_cell(size);
    (size, height, cw)
}

pub fn view(
    s: &State,
    id: &str,
    frame: Option<&Frame>,
    peer: bool,
    fallback_bounds: (f32, f32),
) -> El {
    let Some(f) = frame else {
        return col()
            .key(format!("loading-{id}"))
            .grow(1.)
            .center()
            .child(label(
                if peer || s.data.history.error.is_empty() {
                    "Waiting for a terminal frame…"
                } else {
                    &s.data.history.error
                },
                15.,
                DIM,
            ));
    };
    let session = s.data.sessions.iter().find(|x| x.id == id);
    let base = s.config.terminal_font_size.clamp(9, 32) as f32;
    let (base_cw, base_height) = measure_cell(base);
    let bounds = s.term.pane_size.get(id).copied().unwrap_or(fallback_bounds);
    let mirrored = session.is_some_and(|x| x.mirrored);
    let (size, height, cw) = fit_metrics(base, f.cols, f.rows, bounds, mirrored);
    let layout = Grid {
        size,
        height,
        cw,
        default_bg: f.default_bg,
    };
    let find = s.term.find && !peer;
    let query = if find { &s.term.query.text[..] } else { "" };
    let hits = if query.is_empty() {
        0
    } else {
        f.lines
            .iter()
            .map(|l| line_text(l).matches(query).count())
            .sum()
    };
    let selected = s.term.hit % hits.max(1);
    let mut hit = 0;
    let target = id.to_owned();
    let wheel = target.clone();
    let bottom = target.clone();
    let select = target.clone();
    let focus = id.to_owned();
    let mut grid = col()
        .on_press(move |s: &mut State, tx: &mut Tx| {
            if peer {
                s.focus_peer(focus.clone(), tx)
            } else {
                s.term.find = false;
                tx.blur();
            }
        })
        .selection_group(true)
        .selection_enabled(true)
        .freeze_while_selected(true)
        .key(format!("grid-{id}"))
        .w_full()
        .grow(1.)
        .min_h(0.)
        .clip_rounded(0.)
        .on_layout(move |s: &mut State, [_, _, w, h]| {
            if w > 1. && h > 1. {
                let rounded = (w.floor(), h.floor());
                if s.term.pane_size.get(&target).copied() != Some(rounded) {
                    s.term.pane_size.insert(target.clone(), rounded);
                }
                let cols = ((w / base_cw).floor() as u16).max(10);
                let rows = ((h / base_height).floor() as u16).max(3);
                s.resize_pane(&target, cols, rows);
            }
        })
        .on_wheel(move |s: &mut State, ev, tx| {
            s.term.wheel -= ev.dy / height;
            let delta = s.term.wheel.trunc() as i32;
            if delta != 0 {
                s.term.wheel -= delta as f32;
                s.action(Q::Scroll {
                    id: wheel.clone(),
                    delta,
                });
                tx.wake_after(std::time::Duration::from_millis(1));
            }
            true
        });
    for line in &f.lines {
        grid = grid.child(layout.paint(line, query, &mut hit, selected));
    }
    if f.cursor_visible {
        let (width, h) = match f.cursor_shape {
            0 => (2., height),
            2 => (cw, 2.),
            _ => (cw, height),
        };
        grid = grid.child(
            el().key(format!("cursor-{id}"))
                .absolute(
                    f.cursor_col as f32 * cw,
                    (f.cursor_row as f32 + 1.) * height - h,
                )
                .size(width, h)
                .fill(c(f.default_fg).alpha(if width == cw && h == height {
                    0.56
                } else {
                    0.95
                })),
        );
    }
    let mut bar = row()
        .w_full()
        .h(42.)
        .pl(if !s.config.sidebar_visible && !peer {
            76.
        } else {
            0.
        })
        .center_y()
        .gap(10.)
        .child(icon(&SHELL, 17.).color(c(ACCENT)))
        .child(strong(session.map_or("Terminal", |x| x.title.as_str()), 14., TEXT).truncate())
        .child(label(format!("{} × {}", f.cols, f.rows), 13., DIM))
        .child(gap().h_full().window_drag());
    if find {
        bar = bar
            .child(
                text_input(&s.term.query, font(14., 400.).lh(18.))
                    .single_line()
                    .key("find")
                    .w(175.)
                    .h(28.)
                    .py(5.)
                    .px(10.)
                    .radius(6.)
                    .fill(c(PANEL))
                    .border(0.8, c(LINE))
                    .color(c(TEXT))
                    .placeholder("Find in terminal", c(SOFT))
                    .on_edit(|s: &mut State| {
                        s.term.hit = 0;
                        &mut s.term.query
                    }),
            )
            .child(label(
                format!("{} of {hits}", if hits == 0 { 0 } else { selected + 1 }),
                13.,
                SOFT,
            ))
            .child(
                icon(&CLOSE, 16.)
                    .color(c(SOFT))
                    .on_press(|s: &mut State, tx: &mut Tx| {
                        s.term.find = false;
                        tx.blur()
                    }),
            );
    } else if peer {
        bar = bar
            .child(
                label("Focus", 13., SOFT)
                    .on_press(move |s: &mut State, tx: &mut Tx| s.focus_peer(select.clone(), tx)),
            )
            .child(
                icon(&CLOSE, 16.)
                    .color(c(SOFT))
                    .on_press(|s: &mut State| s.term.peer = None),
            );
    } else {
        bar = bar.child(keycap("⌘F").on_press(State::find_terminal));
    }
    let offset = f
        .scroll_total
        .saturating_sub(f.scroll_offset + f.scroll_len);
    let scroll_badge = if offset == 0 {
        label("At bottom", 12., DIM)
    } else {
        label(format!("{offset} lines above bottom"), 12., ACCENT).on_press(
            move |s: &mut State, tx: &mut Tx| {
                s.action(Q::Scroll {
                    id: bottom.clone(),
                    delta: offset.min(i32::MAX as u64) as i32,
                });
                tx.wake_after(std::time::Duration::from_millis(1));
            },
        )
    };
    let status = row()
        .w_full()
        .h(31.)
        .center_y()
        .gap(10.)
        .child(scroll_badge)
        .child(gap())
        .child(label(format!("{} lines", f.scroll_total), 12., DIM));
    col()
        .key(format!("terminal-{id}"))
        .grow(1.)
        .min_w(0.)
        .min_h(0.)
        .w_full()
        .fill(c(if f.default_bg == STAGE {
            crate::modals::settings::stage(s)
        } else {
            f.default_bg
        }))
        .px(14.)
        .child(bar)
        .child(grid)
        .child(status)
}

impl State {
    pub(crate) fn sync_terminal_sizes(&mut self) {
        let base = self.config.terminal_font_size.clamp(9, 32) as f32;
        let (base_cw, base_height) = measure_cell(base);
        let ids: Vec<String> = [
            self.terminal.then(|| self.data.selected.clone()),
            self.term.peer.clone().filter(|_| !self.term.zoom),
        ]
        .into_iter()
        .flatten()
        .filter(|id| !id.is_empty())
        .collect();
        for id in ids {
            if let Some((w, h)) = self.term.pane_size.get(&id).copied()
                && w > 1.
                && h > 1.
            {
                let cols = ((w / base_cw).floor() as u16).max(10);
                let rows = ((h / base_height).floor() as u16).max(3);
                self.resize_pane(&id, cols, rows);
            }
        }
    }
    pub(crate) fn resize_pane(&mut self, id: &str, cols: u16, rows: u16) {
        let Some(session) = self.data.sessions.iter().find(|a| a.id == id) else {
            return;
        };
        if session.mirrored && !session.remote_host.is_empty() {
            return;
        }
        let size = (cols, rows);
        let frame_dims = if id == self.data.selected {
            self.data
                .history
                .terminal
                .as_ref()
                .map(|f| (f.cols, f.rows))
        } else if self.term.peer.as_deref() == Some(id) {
            self.data.peer.as_ref().map(|f| (f.cols, f.rows))
        } else {
            None
        };
        let previous = self
            .term
            .sent
            .get(id)
            .copied()
            .or(frame_dims)
            .unwrap_or((session.cols, session.rows));
        if self.desktop.is_some()
            && previous != size
            && self.action(Q::Resize {
                id: id.into(),
                cols,
                rows,
            })
        {
            self.term.sent.insert(id.into(), size);
        }
    }
    pub fn find_terminal(&mut self, tx: &mut Tx) {
        if !self.terminal {
            self.toggle_terminal(tx);
        }
        self.term.find = !self.term.find;
        if self.term.find {
            tx.focus_when_shown("find", true)
        } else {
            tx.blur()
        }
    }
    pub fn focus_peer(&mut self, id: String, tx: &mut Tx) {
        self.select(id, tx);
        if !self.terminal {
            self.toggle_terminal(tx);
        }
        tx.blur();
    }
    pub fn split(&mut self, down: bool) {
        self.term.zoom = false;
        self.term.down = down;
        if let Some(other) = self
            .data
            .sessions
            .iter()
            .find(|s| s.id != self.data.selected)
        {
            self.term.peer = Some(other.id.clone());
            self.data.peer = None;
            self.next_frame();
        } else {
            self.side_terminal();
            self.term.down = down;
        }
    }
    pub fn side_terminal(&mut self) {
        if self.term.peer.is_some() && self.term.peer == self.term.side {
            self.term.peer = None;
            return;
        }
        self.term.zoom = false;
        self.term.down = false;
        if let Some(id) = &self.term.side
            && self.data.sessions.iter().any(|s| &s.id == id)
            && id != &self.data.selected
        {
            self.term.peer = Some(id.clone());
            self.data.peer = None;
            self.next_frame();
            return;
        }
        self.action(Q::OpenSideTerminal {
            remote_host: self
                .current()
                .map(|s| s.remote_host.clone())
                .filter(|h| !h.is_empty()),
            cwd: self.current().map(|s| s.cwd.clone()),
        });
    }
}
#[test]
fn wide_columns_match_vt_caret_with_and_without_clustering() {
    for (mode, expected) in [("", 7), ("\x1b[?2027h", 5)] {
        let mut vt = lapis_vt::VtTerminal::new(24, 2).unwrap();
        vt.write_bytes(format!("{mode}漢👩‍🚀!").as_bytes());
        let f = vt.render_frame().unwrap();
        let bang: usize = f.lines[0]
            .iter()
            .take_while(|r| !r.text.starts_with('!'))
            .map(|r| columns(&r.text))
            .sum();
        assert_eq!(bang + 1, expected);
        assert_eq!(bang + 1, f.cursor_col as usize);
        assert_eq!(
            f.lines[0].iter().map(|r| columns(&r.text)).sum::<usize>(),
            24
        );
    }
}
#[test]
fn mixed_mirrored_run_keeps_ascii_and_wide_columns() {
    assert_eq!(segments("A漢字👩‍🚀!").map(columns).sum::<usize>(), 8);
    assert_eq!(segments("ASCII").count(), 1);
}
#[test]
fn mirrored_fit_metrics_prevents_clipping_at_large_font_sizes() {
    let (size, height, cw) = fit_metrics(29., 87, 29, (1144., 765.), true);
    assert!(size < 29., "expected mirrored grid to scale down from 29pt");
    assert!(87. * cw <= 1144.5, "width {} exceeded pane", 87. * cw);
    assert!(
        29. * height <= 765.5,
        "height {} exceeded pane",
        29. * height
    );

    let (native_size, _, _) = fit_metrics(15., 87, 29, (1144., 765.), false);
    assert_eq!(native_size, 15.);
}
