use std::ffi::c_void;
use std::ptr;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
struct RawVtCell {
    codepoints: [u32; 4],
    fg_rgb: u32,
    bg_rgb: u32,
    codepoint_len: u8,
    flags: u8,
    wide: u8,
    _pad: u8,
}

#[repr(C)]
#[derive(Debug, Default, Clone, Copy)]
struct RawVtFrameMeta {
    cols: u16,
    rows: u16,
    cursor_col: u16,
    cursor_row: u16,
    cursor_visible: u8,
    cursor_shape: u8,
    bracketed_paste: u8,
    app_cursor_keys: u8,
    default_fg: u32,
    default_bg: u32,
    _reserved: u32,
    scroll_total: u64,
    scroll_offset: u64,
    scroll_len: u64,
    cell_count: usize,
}

unsafe extern "C" {
    fn lapis_vt_new(cols: u16, rows: u16) -> *mut c_void;
    fn lapis_vt_free(vt: *mut c_void);
    fn lapis_vt_write(vt: *mut c_void, data: *const u8, len: usize);
    fn lapis_vt_resize(vt: *mut c_void, cols: u16, rows: u16) -> i32;
    fn lapis_vt_scroll_viewport(vt: *mut c_void, delta: i32);
    fn lapis_vt_scroll_to_bottom(vt: *mut c_void);
    fn lapis_vt_encode_wheel(
        vt: *mut c_void,
        steps: i32,
        col: u16,
        row: u16,
        out: *mut u8,
        cap: usize,
    ) -> std::os::raw::c_long;
    fn lapis_vt_format_plain(vt: *mut c_void, out_ptr: *mut *mut u8, out_len: *mut usize) -> i32;
    fn lapis_vt_free_buf(ptr: *mut u8, len: usize);
    fn lapis_vt_extract_frame(
        vt: *mut c_void,
        meta: *mut RawVtFrameMeta,
        out_cells: *mut *mut RawVtCell,
    ) -> i32;
    fn lapis_vt_free_cells(cells: *mut RawVtCell);
}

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

/// Safe Rust wrapper around pinned `libghostty-vt`.
pub struct VtTerminal {
    raw: *mut c_void,
    cols: u16,
    rows: u16,
    revision: u64,
}

// `VtTerminal` is owned exclusively by one session mutex at a time.
unsafe impl Send for VtTerminal {}

impl VtTerminal {
    pub fn new(cols: u16, rows: u16) -> Result<Self, String> {
        let raw = unsafe { lapis_vt_new(cols.max(1), rows.max(1)) };
        if raw.is_null() {
            return Err("ghostty_terminal_new failed".to_string());
        }
        Ok(Self {
            raw,
            cols: cols.max(1),
            rows: rows.max(1),
            revision: 1,
        })
    }

    pub fn cols(&self) -> u16 {
        self.cols
    }

    pub fn rows(&self) -> u16 {
        self.rows
    }

    pub fn revision(&self) -> u64 {
        self.revision
    }

    pub fn write_bytes(&mut self, bytes: &[u8]) {
        if bytes.is_empty() {
            return;
        }
        unsafe {
            lapis_vt_write(self.raw, bytes.as_ptr(), bytes.len());
        }
        self.revision = self.revision.wrapping_add(1);
    }

    pub fn resize(&mut self, cols: u16, rows: u16) -> Result<(), String> {
        let cols = cols.max(1);
        let rows = rows.max(1);
        let rc = unsafe { lapis_vt_resize(self.raw, cols, rows) };
        if rc != 0 {
            return Err("ghostty_terminal_resize failed".to_string());
        }
        self.cols = cols;
        self.rows = rows;
        self.revision = self.revision.wrapping_add(1);
        Ok(())
    }

    /// Scroll the viewport by `delta` rows (`delta < 0` up into older history,
    /// `delta > 0` down toward newer output).
    pub fn scroll_viewport(&mut self, delta: i32) {
        unsafe {
            lapis_vt_scroll_viewport(self.raw, delta);
        }
        self.revision = self.revision.wrapping_add(1);
    }

    /// Scroll the viewport back to the active bottom area.
    pub fn scroll_to_bottom(&mut self) {
        unsafe {
            lapis_vt_scroll_to_bottom(self.raw);
        }
        self.revision = self.revision.wrapping_add(1);
    }

    /// Bytes a wheel turn sends to a full-screen program (`steps > 0` back/up,
    /// `steps < 0` forward/down): mouse wheel events when the program tracks
    /// the mouse, arrow keys on the alternate screen, and empty on the primary
    /// screen, whose history the viewport scrolls instead.
    pub fn encode_wheel(&self, steps: i32, col: u16, row: u16) -> Vec<u8> {
        let mut buf = vec![0u8; 64 * 32];
        let n = unsafe {
            lapis_vt_encode_wheel(self.raw, steps, col, row, buf.as_mut_ptr(), buf.len())
        };
        if n <= 0 {
            return Vec::new();
        }
        buf.truncate(n as usize);
        buf
    }

    pub fn plain_text(&self) -> Result<String, String> {
        let mut ptr: *mut u8 = ptr::null_mut();
        let mut len: usize = 0;
        let rc = unsafe { lapis_vt_format_plain(self.raw, &mut ptr, &mut len) };
        if rc != 0 {
            return Err("ghostty_formatter_format_alloc failed".to_string());
        }
        if ptr.is_null() || len == 0 {
            return Ok(String::new());
        }
        let slice = unsafe { std::slice::from_raw_parts(ptr, len) };
        let text = String::from_utf8_lossy(slice).into_owned();
        unsafe { lapis_vt_free_buf(ptr, len) };
        Ok(text)
    }

    pub fn render_frame(&self) -> Result<RenderFrame, String> {
        let mut meta = RawVtFrameMeta::default();
        let mut cells_ptr: *mut RawVtCell = ptr::null_mut();
        let rc = unsafe { lapis_vt_extract_frame(self.raw, &mut meta, &mut cells_ptr) };
        if rc != 0 || cells_ptr.is_null() {
            return Err("ghostty_render_state_update failed".to_string());
        }
        let cells = unsafe { std::slice::from_raw_parts(cells_ptr, meta.cell_count) };
        let cols = meta.cols as usize;
        let rows = meta.rows as usize;
        let mut lines = Vec::with_capacity(rows);

        for r in 0..rows {
            let start = r * cols;
            let end = (start + cols).min(cells.len());
            let row_slice = &cells[start..end];
            let mut runs: Vec<StyledRun> = Vec::new();
            for cell in row_slice {
                // Skip spacer tail cells of wide characters.
                if cell.wide == 2 {
                    continue;
                }
                if let Some(last) = runs.last_mut()
                    && last.fg == cell.fg_rgb
                    && last.bg == cell.bg_rgb
                    && last.flags == cell.flags
                {
                    push_cell_text(&mut last.text, cell);
                } else {
                    let mut text = String::new();
                    push_cell_text(&mut text, cell);
                    runs.push(StyledRun {
                        text,
                        fg: cell.fg_rgb,
                        bg: cell.bg_rgb,
                        flags: cell.flags,
                    });
                }
            }
            lines.push(runs);
        }

        unsafe { lapis_vt_free_cells(cells_ptr) };

        Ok(RenderFrame {
            cols: meta.cols,
            rows: meta.rows,
            cursor_col: meta.cursor_col,
            cursor_row: meta.cursor_row,
            cursor_visible: meta.cursor_visible != 0,
            cursor_shape: meta.cursor_shape,
            bracketed_paste: meta.bracketed_paste != 0,
            app_cursor_keys: meta.app_cursor_keys != 0,
            default_fg: meta.default_fg,
            default_bg: meta.default_bg,
            scroll_total: meta.scroll_total,
            scroll_offset: meta.scroll_offset,
            scroll_len: meta.scroll_len,
            lines,
        })
    }
}

fn push_cell_text(out: &mut String, cell: &RawVtCell) {
    let count = (cell.codepoint_len as usize).min(4);
    if count == 0 {
        out.push(' ');
        return;
    }
    let mut pushed = false;
    for &cp in &cell.codepoints[..count] {
        if let Some(ch) = char::from_u32(cp) {
            out.push(if ch == '\0' { ' ' } else { ch });
            pushed = true;
        }
    }
    if !pushed {
        out.push(' ');
    }
}

impl Drop for VtTerminal {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe { lapis_vt_free(self.raw) };
            self.raw = ptr::null_mut();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Mirrors the C++ session service's wheel_input test.
    #[test]
    fn wheel_reaches_full_screen_programs() {
        let mut vt = VtTerminal::new(12, 4).expect("create vt");
        assert!(vt.encode_wheel(1, 0, 0).is_empty(), "primary screen took the wheel");
        vt.write_bytes(b"\x1b[?1049h");
        assert_eq!(vt.encode_wheel(1, 0, 0), b"\x1b[A\x1b[A\x1b[A");
        assert_eq!(vt.encode_wheel(-1, 0, 0), b"\x1b[B\x1b[B\x1b[B");
        vt.write_bytes(b"\x1b[?1000h\x1b[?1006h");
        assert_eq!(vt.encode_wheel(2, 4, 2), b"\x1b[<64;5;3M\x1b[<64;5;3M");
        assert_eq!(vt.encode_wheel(-1, 99, 99), b"\x1b[<65;12;4M");
        assert_eq!(vt.encode_wheel(i32::MIN, 4, 2), vt.encode_wheel(-64, 4, 2));
        vt.write_bytes(b"\x1b[?1006l");
        assert_eq!(vt.encode_wheel(1, 0, 0), [b'\x1b', b'[', b'M', 32 + 64, b'!', b'!']);
        vt.write_bytes(b"\x1b[?1000l\x1b[?1049l");
        assert!(vt.encode_wheel(1, 0, 0).is_empty(), "wheel reached a program that left");
    }

    #[test]
    fn feeds_ansi_and_formats_plain_text() {
        let mut vt = VtTerminal::new(80, 24).expect("create vt");
        vt.write_bytes(b"\x1b[32mhello lapis-swift\x1b[0m\r\nsecond line");
        let text = vt.plain_text().expect("format plain");
        assert!(text.contains("hello lapis-swift"), "got: {text:?}");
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
        assert_eq!(bottom.scroll_offset + bottom.scroll_len, bottom.scroll_total);
        assert!(row_text(&bottom, 2).contains("line 12"), "got: {:?}", row_text(&bottom, 2));

        vt.scroll_viewport(-5);
        let scrolled_up = vt.render_frame().expect("scrolled up");
        assert!(scrolled_up.scroll_offset < bottom.scroll_offset);
        assert!(row_text(&scrolled_up, 0).contains("line 05"), "got: {:?}", row_text(&scrolled_up, 0));

        vt.scroll_viewport(2);
        let scrolled_down = vt.render_frame().expect("scrolled down");
        assert_eq!(scrolled_down.scroll_offset, scrolled_up.scroll_offset + 2);
        assert!(row_text(&scrolled_down, 0).contains("line 07"), "got: {:?}", row_text(&scrolled_down, 0));

        vt.scroll_to_bottom();
        let reset = vt.render_frame().expect("reset bottom");
        assert_eq!(reset.scroll_offset, bottom.scroll_offset);
        assert!(row_text(&reset, 2).contains("line 12"), "got: {:?}", row_text(&reset, 2));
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
        assert!(row_text(&f1, 0).starts_with("e\u{0301}"), "got: {:?}", row_text(&f1, 0));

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
}
