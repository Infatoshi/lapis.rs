use std::ffi::c_void;
use std::ptr;

unsafe extern "C" {
    fn lapis_vt_new(cols: u16, rows: u16) -> *mut c_void;
    fn lapis_vt_free(vt: *mut c_void);
    fn lapis_vt_write(vt: *mut c_void, data: *const u8, len: usize);
    fn lapis_vt_resize(vt: *mut c_void, cols: u16, rows: u16) -> i32;
    fn lapis_vt_format_plain(vt: *mut c_void, out_ptr: *mut *mut u8, out_len: *mut usize) -> i32;
    fn lapis_vt_free_buf(ptr: *mut u8, len: usize);
}

/// Safe Rust wrapper around pinned `libghostty-vt`.
pub struct VtTerminal {
    raw: *mut c_void,
    cols: u16,
    rows: u16,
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
        })
    }

    pub fn cols(&self) -> u16 {
        self.cols
    }

    pub fn rows(&self) -> u16 {
        self.rows
    }

    pub fn write_bytes(&mut self, bytes: &[u8]) {
        if bytes.is_empty() {
            return;
        }
        unsafe {
            lapis_vt_write(self.raw, bytes.as_ptr(), bytes.len());
        }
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
    fn resizes_cleanly() {
        let mut vt = VtTerminal::new(40, 10).expect("create vt");
        vt.write_bytes(b"resizable");
        vt.resize(100, 30).expect("resize");
        assert_eq!((vt.cols(), vt.rows()), (100, 30));
        assert!(vt.plain_text().expect("plain").contains("resizable"));
    }
}
