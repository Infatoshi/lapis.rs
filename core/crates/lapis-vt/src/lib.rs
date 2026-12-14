#![forbid(unsafe_code)]
mod input;
mod style;
use alacritty_terminal::{
    event::VoidListener,
    grid::{Dimensions, Scroll},
    index::{Column, Line},
    term::{Config, Term, TermMode, cell::Flags},
    vte::ansi::{Color, CursorShape, NamedColor},
};
use style::{resolve, run};
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StyledRun {
    pub text: String,
    pub fg: u32,
    pub bg: u32,
    pub flags: u8,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RenderFrame {
    pub cols: u16,
    pub rows: u16,
    pub cursor_col: u16,
    pub cursor_row: u16,
    pub cursor_visible: bool,
    pub cursor_shape: u8,
    pub bracketed_paste: bool,
    pub app_cursor_keys: bool,
    pub default_fg: u32,
    pub default_bg: u32,
    pub scroll_total: u64,
    pub scroll_offset: u64,
    pub scroll_len: u64,
    pub lines: Vec<Vec<StyledRun>>,
}

#[derive(Clone, Copy)]
struct Size(u16, u16);
impl Dimensions for Size {
    fn columns(&self) -> usize {
        self.0.max(2) as usize
    }
    fn screen_lines(&self) -> usize {
        self.1 as usize
    }
    fn total_lines(&self) -> usize {
        self.screen_lines()
    }
}

pub struct VtTerminal {
    term: Term<VoidListener>,
    input: input::Input,
    size: Size,
    revision: u64,
}
impl VtTerminal {
    pub fn new(cols: u16, rows: u16) -> Result<Self, String> {
        // Alacritty needs space for a wide glyph and its spacer even on a one-column PTY.
        let size = Size(cols.max(1), rows.max(1));
        Ok(Self {
            term: Term::new(Config::default(), &size, VoidListener),
            size,
            input: Default::default(),
            revision: 1,
        })
    }
    pub fn cols(&self) -> u16 {
        self.size.0
    }
    pub fn rows(&self) -> u16 {
        self.size.1
    }
    pub fn revision(&self) -> u64 {
        self.revision
    }
    pub fn bracketed_paste(&self) -> bool {
        self.term.mode().contains(TermMode::BRACKETED_PASTE)
    }
    fn changed(&mut self) {
        self.revision = self.revision.wrapping_add(1);
    }
    pub fn flush_expired_sync(&mut self) {
        if self.input.flush_expired(&mut self.term) {
            // A client may have cached the revision of the still-buffered write.
            self.changed();
        }
    }
    pub fn write_bytes(&mut self, bytes: &[u8]) {
        self.flush_expired_sync();
        if bytes.is_empty() {
            return;
        }
        self.input.feed(&mut self.term, bytes);
        self.changed();
    }
    pub fn resize(&mut self, cols: u16, rows: u16) -> Result<(), String> {
        self.size = Size(cols.max(1), rows.max(1));
        self.term.resize(self.size);
        self.changed();
        Ok(())
    }
    pub fn scroll_viewport(&mut self, delta: i32) {
        let limit = self.term.history_size() as i32;
        self.term
            .scroll_display(Scroll::Delta(delta.saturating_neg().clamp(-limit, limit)));
        self.changed();
    }
    pub fn scroll_to_bottom(&mut self) {
        self.term.scroll_display(Scroll::Bottom);
        self.changed();
    }
    pub fn encode_wheel(&self, steps: i32, col: u16, row: u16) -> Vec<u8> {
        let n = steps.unsigned_abs().min(64) as usize;
        let mode = self.term.mode();
        if mode.intersects(TermMode::MOUSE_MODE) {
            let button = if steps > 0 { 64 } else { 65 };
            let x = col.min(self.cols() - 1) + 1;
            let y = row.min(self.rows() - 1) + 1;
            if mode.contains(TermMode::SGR_MOUSE) {
                return format!("\x1b[<{button};{x};{y}M").as_bytes().repeat(n);
            }
            return [
                27,
                91,
                77,
                32 + button,
                32 + x.min(223) as u8,
                32 + y.min(223) as u8,
            ]
            .repeat(n);
        }
        if !mode.contains(TermMode::ALT_SCREEN) {
            return vec![];
        }
        [
            27,
            if mode.contains(TermMode::APP_CURSOR) {
                b'O'
            } else {
                b'['
            },
            if steps > 0 { b'A' } else { b'B' },
        ]
        .repeat(n * 3)
    }
    pub fn plain_text(&self) -> Result<String, String> {
        let mut text = String::new();
        for y in -(self.term.history_size() as i32)..self.rows() as i32 {
            let row = &self.term.grid()[Line(y)];
            for x in 0..self.cols() as usize {
                let cell = &row[Column(x)];
                if !cell.flags.contains(Flags::WIDE_CHAR_SPACER) {
                    text.push(style::printable(cell.c));
                    text.extend(cell.zerowidth().unwrap_or_default());
                }
            }
            text.truncate(text.trim_end_matches(' ').len());
            text.push('\n');
        }
        text.truncate(text.trim_end_matches('\n').len());
        Ok(text)
    }
    pub fn render_frame(&self) -> Result<RenderFrame, String> {
        let grid = self.term.grid();
        let offset = grid.display_offset();
        let colors = self.term.colors();
        let lines = (0..self.rows())
            .map(|y| {
                let row = &grid[Line(y as i32 - offset as i32)];
                let mut runs = Vec::new();
                for x in 0..self.cols() as usize {
                    run(&mut runs, &row[Column(x)], colors);
                }
                runs
            })
            .collect();
        let cursor = grid.cursor.point;
        let y = cursor.line.0 as usize + offset;
        let shape = self.term.cursor_style().shape;
        let mode = self.term.mode();
        Ok(RenderFrame {
            cols: self.cols(),
            rows: self.rows(),
            lines,
            cursor_visible: mode.contains(TermMode::SHOW_CURSOR)
                && shape != CursorShape::Hidden
                && y < self.rows() as usize,
            cursor_shape: match shape {
                CursorShape::Beam => 0,
                CursorShape::Underline => 2,
                _ => 1,
            },
            cursor_col: (cursor.column.0 as u16).min(self.cols() - 1),
            cursor_row: y.min(self.rows() as usize - 1) as u16,
            bracketed_paste: mode.contains(TermMode::BRACKETED_PASTE),
            app_cursor_keys: mode.contains(TermMode::APP_CURSOR),
            default_fg: resolve(Color::Named(NamedColor::Foreground), colors),
            default_bg: resolve(Color::Named(NamedColor::Background), colors),
            scroll_total: grid.total_lines() as u64,
            scroll_len: self.rows() as u64,
            scroll_offset: (grid.history_size() - offset) as u64,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Mirrors the C++ session service's wheel_input test.
    #[test]
    fn wheel_reaches_full_screen_programs() {
        let mut vt = VtTerminal::new(12, 4).expect("create vt");
        assert!(
            vt.encode_wheel(1, 0, 0).is_empty(),
            "primary screen took the wheel"
        );
        vt.write_bytes(b"\x1b[?1049h");
        assert_eq!(vt.encode_wheel(1, 0, 0), b"\x1b[A\x1b[A\x1b[A");
        assert_eq!(vt.encode_wheel(-1, 0, 0), b"\x1b[B\x1b[B\x1b[B");
        vt.write_bytes(b"\x1b[?1000h\x1b[?1006h");
        assert_eq!(vt.encode_wheel(2, 4, 2), b"\x1b[<64;5;3M\x1b[<64;5;3M");
        assert_eq!(vt.encode_wheel(-1, 99, 99), b"\x1b[<65;12;4M");
        assert_eq!(vt.encode_wheel(i32::MIN, 4, 2), vt.encode_wheel(-64, 4, 2));
        vt.write_bytes(b"\x1b[?1006l");
        assert_eq!(
            vt.encode_wheel(1, 0, 0),
            [b'\x1b', b'[', b'M', 32 + 64, b'!', b'!']
        );
        vt.write_bytes(b"\x1b[?1000l\x1b[?1049l");
        assert!(
            vt.encode_wheel(1, 0, 0).is_empty(),
            "wheel reached a program that left"
        );
    }

    #[test]
    fn feeds_ansi_and_formats_plain_text() {
        let mut vt = VtTerminal::new(80, 24).expect("create vt");
        vt.write_bytes(b"\x1b[32mhello lapis.rs\x1b[0m\r\nsecond line");
        let text = vt.plain_text().expect("format plain");
        assert!(text.contains("hello lapis.rs"), "got: {text:?}");
        assert!(text.contains("second line"), "got: {text:?}");
    }

    #[test]
    fn extracts_styled_render_frame_with_colors_and_cursor() {
        let mut vt = VtTerminal::new(40, 8).expect("create vt");
        vt.write_bytes(b"\x1b[1;38;2;56;189;248msky\x1b[0m ok");
        let frame = vt.render_frame().expect("render frame");
        assert_eq!((frame.cols, frame.rows), (40, 8));
        assert_eq!(frame.cursor_col, 6);
        assert_eq!(frame.cursor_row, 0);
        let first_run = &frame.lines[0][0];
        assert_eq!(first_run.text, "sky");
        assert_eq!(first_run.fg, 0x38BDF8);
        assert_eq!(first_run.flags & 1, 1); // bold
    }

    #[test]
    fn resizes_cleanly() {
        let mut vt = VtTerminal::new(40, 10).expect("create vt");
        vt.write_bytes(b"resizable");
        vt.resize(100, 30).expect("resize");
        assert_eq!((vt.cols(), vt.rows()), (100, 30));
        assert!(vt.plain_text().expect("plain").contains("resizable"));
    }

    fn row_text(frame: &RenderFrame, row: usize) -> String {
        frame.lines[row]
            .iter()
            .map(|r| r.text.as_str())
            .collect::<String>()
    }

    #[test]
    fn scrollback_delta_and_scroll_to_bottom() {
        let mut vt = VtTerminal::new(40, 4).expect("create vt");
        for i in 1..=12 {
            vt.write_bytes(format!("line {i:02}\r\n").as_bytes());
        }
        let bottom = vt.render_frame().expect("bottom frame");
        assert_eq!(bottom.scroll_len, 4);
        assert!(bottom.scroll_total > 4, "total={}", bottom.scroll_total);
        assert_eq!(
            bottom.scroll_offset + bottom.scroll_len,
            bottom.scroll_total
        );
        assert!(
            row_text(&bottom, 2).contains("line 12"),
            "got: {:?}",
            row_text(&bottom, 2)
        );

        vt.scroll_viewport(-5);
        let scrolled_up = vt.render_frame().expect("scrolled up");
        assert!(scrolled_up.scroll_offset < bottom.scroll_offset);
        assert!(
            row_text(&scrolled_up, 0).contains("line 05"),
            "got: {:?}",
            row_text(&scrolled_up, 0)
        );

        vt.scroll_viewport(2);
        let scrolled_down = vt.render_frame().expect("scrolled down");
        assert_eq!(scrolled_down.scroll_offset, scrolled_up.scroll_offset + 2);
        assert!(
            row_text(&scrolled_down, 0).contains("line 07"),
            "got: {:?}",
            row_text(&scrolled_down, 0)
        );

        vt.scroll_to_bottom();
        let reset = vt.render_frame().expect("reset bottom");
        assert_eq!(reset.scroll_offset, bottom.scroll_offset);
        assert!(
            row_text(&reset, 2).contains("line 12"),
            "got: {:?}",
            row_text(&reset, 2)
        );
    }

    #[test]
    fn cursor_shape_and_modes() {
        let mut vt = VtTerminal::new(40, 6).expect("create vt");

        vt.write_bytes(b"\x1b[5 q"); // DECSCUSR bar
        let f_bar = vt.render_frame().expect("bar");
        assert_eq!(f_bar.cursor_shape, 0);
        assert!(!f_bar.bracketed_paste);
        assert!(!f_bar.app_cursor_keys);

        vt.write_bytes(b"\x1b[1 q"); // DECSCUSR block
        let f_block = vt.render_frame().expect("block");
        assert_eq!(f_block.cursor_shape, 1);

        vt.write_bytes(b"\x1b[3 q"); // DECSCUSR underline
        let f_underline = vt.render_frame().expect("underline");
        assert_eq!(f_underline.cursor_shape, 2);

        vt.write_bytes(b"\x1b[?2004h\x1b[?1h");
        let f_modes = vt.render_frame().expect("modes on");
        assert!(f_modes.bracketed_paste);
        assert!(f_modes.app_cursor_keys);

        vt.write_bytes(b"\x1b[?2004l\x1b[?1l");
        let f_modes_off = vt.render_frame().expect("modes off");
        assert!(!f_modes_off.bracketed_paste);
        assert!(!f_modes_off.app_cursor_keys);
    }

    #[test]
    fn preserves_multi_codepoint_graphemes() {
        let mut vt = VtTerminal::new(40, 4).expect("create vt");
        // Combining mark in default mode must stay in a single cell (cursor_col == 1).
        vt.write_bytes("e\u{0301}".as_bytes());
        let f1 = vt.render_frame().expect("combining frame");
        assert_eq!(f1.cursor_col, 1);
        assert!(
            row_text(&f1, 0).starts_with("e\u{0301}"),
            "got: {:?}",
            row_text(&f1, 0)
        );

        // Enable mode 2027 (grapheme clustering) and write a 3-codepoint ZWJ emoji (width 2).
        vt.write_bytes(" \x1b[?2027h\u{1F469}\u{200D}\u{1F680}".as_bytes());
        let f2 = vt.render_frame().expect("zwj frame");
        assert_eq!(f2.cursor_col, 4);
        assert!(
            row_text(&f2, 0).starts_with("e\u{0301} \u{1F469}\u{200D}\u{1F680}"),
            "got: {:?}",
            row_text(&f2, 0)
        );
    }

    #[test]
    fn inverse_swaps_rgb_once_and_keeps_all_flags() {
        let mut vt = VtTerminal::new(10, 2).unwrap();
        vt.write_bytes(b"\x1b[1;2;3;4;7;31;44mA");
        let r = &vt.render_frame().unwrap().lines[0][0];
        assert_eq!((r.fg, r.bg, r.flags), (0x81a2be, 0xcc6666, 31));
    }
    #[test]
    fn indexed_cube_and_gray() {
        let mut vt = VtTerminal::new(10, 2).unwrap();
        vt.write_bytes(b"\x1b[38;5;208;48;5;244mA");
        let r = &vt.render_frame().unwrap().lines[0][0];
        assert_eq!((r.fg, r.bg), (0xff8700, 0x808080));
    }
    #[test]
    fn wide_spacers_do_not_consume_text() {
        let mut vt = VtTerminal::new(8, 2).unwrap();
        vt.write_bytes("A漢字B".as_bytes());
        let f = vt.render_frame().unwrap();
        assert_eq!(f.cursor_col, 6);
        assert_eq!(row_text(&f, 0), "A漢字B  ");
    }
    #[test]
    fn expired_sync_is_visible_without_more_output() {
        let mut vt = VtTerminal::new(20, 2).unwrap();
        vt.write_bytes(b"\x1b[?2026hhello");
        let before = vt.revision();
        assert!(vt.plain_text().unwrap().is_empty());
        std::thread::sleep(std::time::Duration::from_millis(210));
        vt.flush_expired_sync();
        assert_ne!(vt.revision(), before);
        assert!(row_text(&vt.render_frame().unwrap(), 0).starts_with("hello"));
        assert_eq!(vt.plain_text().unwrap(), "hello");
    }

    #[test]
    fn sync_holds_extensions_and_expires_before_write() {
        let mut vt = VtTerminal::new(20, 2).unwrap();
        vt.write_bytes("\x1b[?2027h👩\x1b[?2026h\u{200d}🚀".as_bytes());
        assert_eq!(vt.plain_text().unwrap(), "👩");
        std::thread::sleep(std::time::Duration::from_millis(210));
        vt.write_bytes(b"!");
        assert_eq!(vt.plain_text().unwrap(), "👩‍🚀!");
    }

    #[test]
    fn tabs_are_cells_and_conceal_follows_inverse() {
        let mut vt = VtTerminal::new(20, 2).unwrap();
        vt.write_bytes(b"a\tb");
        let f = vt.render_frame().unwrap();
        assert_eq!(f.cursor_col, 9);
        assert_eq!(row_text(&f, 0).trim_end(), "a       b");
        assert_eq!(vt.plain_text().unwrap(), "a       b");
        assert_eq!((f.default_fg, f.default_bg), (0xeeeae1, 0x1f1e1d));
        vt.write_bytes(b"\r\n\x1b[7;8;31;44msecret");
        let f = vt.render_frame().unwrap();
        let hidden = &f.lines[1][0];
        assert_eq!(hidden.fg, hidden.bg);
        assert_eq!(hidden.bg, 0xcc6666);
    }

    #[test]
    fn split_graphemes() {
        let mut vt = VtTerminal::new(10, 2).unwrap();
        for byte in "\x1b[?2027h👩‍🚀!".bytes() {
            vt.write_bytes(&[byte]);
        }
        assert_eq!(vt.plain_text().unwrap(), "👩‍🚀!");
        assert_eq!(vt.render_frame().unwrap().cursor_col, 3);
    }
}
