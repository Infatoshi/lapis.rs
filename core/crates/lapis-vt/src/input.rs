use alacritty_terminal::{
    event::VoidListener,
    index::Column,
    term::{Term, cell::Flags},
    vte::{Params, Parser, Perform, ansi::Processor},
};
use unicode_segmentation::UnicodeSegmentation;

// Alacritty stores combining marks on the base cell but counts the second
// pictograph of a ZWJ sequence separately. Observe DEC mode 2027 in a
// parallel VT parser so OSC payloads never turn into printable extensions.
#[derive(Default)]
struct Observer {
    cluster: bool,
    printed: Option<char>,
}
impl Perform for Observer {
    fn print(&mut self, c: char) {
        self.printed = Some(c);
    }
    fn csi_dispatch(&mut self, params: &Params, intermediates: &[u8], ignore: bool, c: char) {
        if !ignore
            && intermediates == b"?"
            && matches!(c, 'h' | 'l')
            && params.iter().any(|p| p == [2027])
        {
            self.cluster = c == 'h';
        }
    }
    fn esc_dispatch(&mut self, intermediates: &[u8], ignore: bool, c: u8) {
        if !ignore && intermediates.is_empty() && c == b'c' {
            self.cluster = false;
        }
    }
}
#[derive(Default)]
pub struct Input {
    parser: Parser,
    observer: Observer,
    vt: Processor,
    pending: Vec<u8>,
}
impl Input {
    pub fn flush_expired(&mut self, term: &mut Term<VoidListener>) -> bool {
        if self
            .vt
            .sync_timeout()
            .sync_timeout()
            .is_some_and(|deadline| deadline <= std::time::Instant::now())
        {
            self.vt.stop_sync(term);
            return true;
        }
        false
    }

    pub fn feed(&mut self, term: &mut Term<VoidListener>, mut bytes: &[u8]) {
        while let Some(&b) = bytes.first() {
            if b.is_ascii() && self.pending.is_empty() {
                let n = bytes
                    .iter()
                    .position(|b| !b.is_ascii())
                    .unwrap_or(bytes.len());
                self.parser.advance(&mut self.observer, &bytes[..n]);
                self.vt.advance(term, &bytes[..n]);
                bytes = &bytes[n..];
                continue;
            }
            self.pending.push(b);
            bytes = &bytes[1..];
            if std::str::from_utf8(&self.pending).is_err_and(|e| e.error_len().is_none()) {
                continue;
            }
            self.observer.printed = None;
            self.parser.advance(&mut self.observer, &self.pending);
            if !(self.observer.cluster
                && self.vt.sync_timeout().sync_timeout().is_none()
                && self.observer.printed.is_some_and(|c| extend(term, c)))
            {
                self.vt.advance(term, &self.pending);
            }
            self.pending.clear();
        }
    }
}
fn extend(term: &mut Term<VoidListener>, c: char) -> bool {
    let grid = term.grid_mut();
    let point = grid.cursor.point;
    let mut x = point.column.0;
    if !grid.cursor.input_needs_wrap {
        if x == 0 {
            return false;
        }
        x -= 1;
    }
    let row = &mut grid[point.line];
    if row[Column(x)].flags.contains(Flags::WIDE_CHAR_SPACER) {
        x = x.saturating_sub(1);
    }
    let base = &mut row[Column(x)];
    if !base.flags.contains(Flags::WIDE_CHAR) {
        return false;
    }
    let mut candidate = String::from(base.c);
    candidate.extend(base.zerowidth().unwrap_or_default());
    candidate.push(c);
    if candidate.graphemes(true).nth(1).is_none() {
        base.push_zerowidth(c);
        return true;
    }
    false
}
