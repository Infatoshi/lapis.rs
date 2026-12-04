use std::ffi::c_void;
use std::ptr;

#[repr(C)]
#[derive(Debug, Clone, Copy)]
struct RawVtCell {
    codepoint: u32,
    fg_rgb: u32,
    bg_rgb: u32,
    flags: u8,
    wide: u8,
}

#[repr(C)]
#[derive(Debug, Default, Clone, Copy)]
struct RawVtFrameMeta {
    cols: u16,
    rows: u16,
    cursor_col: u16,
    cursor_row: u16,
    cursor_visible: u8,
    default_fg: u32,
    default_bg: u32,
    cell_count: usize,
}

unsafe extern "C" {
    fn lapis_vt_new(cols: u16, rows: u16) -> *mut c_void;
    fn lapis_vt_free(vt: *mut c_void);
    fn lapis_vt_write(vt: *mut c_void, data: *const u8, len: usize);
    fn lapis_vt_resize(vt: *mut c_void, cols: u16, rows: u16) -> i32;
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
    pub default_fg: u32,
    pub default_bg: u32,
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
                let ch = char::from_u32(cell.codepoint).unwrap_or(' ');
                let ch = if ch == '\0' { ' ' } else { ch };
                if let Some(last) = runs.last_mut()
                    && last.fg == cell.fg_rgb
                    && last.bg == cell.bg_rgb
                    && last.flags == cell.flags
                {
                    last.text.push(ch);
                } else {
                    let mut text = String::new();
                    text.push(ch);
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
            default_fg: meta.default_fg,
            default_bg: meta.default_bg,
            lines,
        })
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
}
