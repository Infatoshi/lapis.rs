use lapis_vt::VtTerminal;
use std::ffi::CString;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

/// Output-based working/idle estimate, matching the C++ app's terminal-agent
/// estimator: three output chunks within `BURST_MS` mean the program is
/// working, `QUIET_MS` without output means it stopped. Output during the
/// first `SETTLE_MS` after launch (banners, first paint) is ignored.
pub const SETTLE_MS: u64 = 3000;
pub const BURST_MS: u64 = 1500;
pub const QUIET_MS: u64 = 4000;

#[derive(Debug, Default)]
pub struct OutputActivity {
    started_ms: u64,
    recent: [u64; 3],
    count: usize,
    pub last_output_ms: u64,
    active: bool,
}

impl OutputActivity {
    pub fn new(started_ms: u64) -> Self {
        Self {
            started_ms,
            ..Self::default()
        }
    }

    pub fn note_output(&mut self, now: u64) {
        if now.saturating_sub(self.started_ms) < SETTLE_MS {
            return;
        }
        self.last_output_ms = now;
        self.recent.rotate_left(1);
        self.recent[2] = now;
        self.count = (self.count + 1).min(3);
        if !self.active && self.count == 3 && now.saturating_sub(self.recent[0]) <= BURST_MS {
            self.active = true;
        }
    }

    /// True while a burst of output has not yet gone quiet.
    pub fn working(&mut self, now: u64) -> bool {
        if self.active && now.saturating_sub(self.last_output_ms) >= QUIET_MS {
            self.active = false;
        }
        self.active
    }
}

pub fn wall_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

pub struct PtySession {
    pub id: String,
    pub title: String,
    pub program: String,
    pub cwd: String,
    pub pid: u32,
    master_fd: OwnedFd,
    vt: Arc<Mutex<VtTerminal>>,
    alive: Arc<AtomicBool>,
    activity: Arc<Mutex<OutputActivity>>,
}

impl PtySession {
    pub fn spawn(
        id: String,
        title: String,
        program: String,
        args: Vec<String>,
        cwd: String,
        cols: u16,
        rows: u16,
    ) -> Result<Self, String> {
        let cols = cols.max(1);
        let rows = rows.max(1);
        let vt = Arc::new(Mutex::new(VtTerminal::new(cols, rows)?));

        let mut master: libc::c_int = -1;
        let mut slave: libc::c_int = -1;
        let ws = libc::winsize {
            ws_row: rows,
            ws_col: cols,
            ws_xpixel: 0,
            ws_ypixel: 0,
        };
        let rc = unsafe {
            libc::openpty(
                &mut master,
                &mut slave,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
                &ws as *const libc::winsize as *mut libc::winsize,
            )
        };
        if rc != 0 {
            return Err(format!("openpty failed: {}", io::Error::last_os_error()));
        }

        let prog_c = CString::new(program.as_str()).map_err(|e| format!("invalid program: {e}"))?;
        let cwd_c = CString::new(cwd.as_str()).map_err(|e| format!("invalid cwd: {e}"))?;
        let mut argv_c = Vec::with_capacity(args.len() + 1);
        argv_c.push(prog_c.clone());
        for arg in &args {
            argv_c.push(CString::new(arg.as_str()).map_err(|e| format!("invalid arg: {e}"))?);
        }
        let mut argv_ptrs: Vec<*const libc::c_char> = argv_c.iter().map(|s| s.as_ptr()).collect();
        argv_ptrs.push(std::ptr::null());

        let pid = unsafe { libc::fork() };
        if pid < 0 {
            unsafe {
                libc::close(master);
                libc::close(slave);
            }
            return Err(format!("fork failed: {}", io::Error::last_os_error()));
        }

        if pid == 0 {
            unsafe {
                libc::close(master);
                libc::setsid();
                libc::ioctl(slave, libc::TIOCSCTTY as libc::c_ulong, 0);
                libc::dup2(slave, libc::STDIN_FILENO);
                libc::dup2(slave, libc::STDOUT_FILENO);
                libc::dup2(slave, libc::STDERR_FILENO);
                if slave > 2 {
                    libc::close(slave);
                }
                let _ = libc::chdir(cwd_c.as_ptr());
                let term_key = CString::new("TERM").unwrap();
                let term_val = CString::new("xterm-256color").unwrap();
                libc::setenv(term_key.as_ptr(), term_val.as_ptr(), 1);
                libc::execvp(prog_c.as_ptr(), argv_ptrs.as_ptr());
                libc::_exit(127);
            }
        }

        unsafe {
            libc::close(slave);
        }

        let master_fd = unsafe { OwnedFd::from_raw_fd(master) };
        let read_fd = unsafe { libc::dup(master_fd.as_raw_fd()) };
        if read_fd < 0 {
            return Err(format!(
                "dup master fd failed: {}",
                io::Error::last_os_error()
            ));
        }
        let read_owned = unsafe { OwnedFd::from_raw_fd(read_fd) };
        let alive = Arc::new(AtomicBool::new(true));
        let vt_reader = Arc::clone(&vt);
        let alive_reader = Arc::clone(&alive);
        let activity = Arc::new(Mutex::new(OutputActivity::new(wall_ms())));
        let activity_reader = Arc::clone(&activity);
        let child_pid = pid;

        thread::spawn(move || {
            let mut buf = [0u8; 8192];
            loop {
                let n = unsafe {
                    libc::read(
                        read_owned.as_raw_fd(),
                        buf.as_mut_ptr() as *mut libc::c_void,
                        buf.len(),
                    )
                };
                if n > 0 {
                    if let Ok(mut guard) = vt_reader.lock() {
                        guard.write_bytes(&buf[..n as usize]);
                    }
                    if let Ok(mut act) = activity_reader.lock() {
                        act.note_output(wall_ms());
                    }
                } else {
                    break;
                }
            }
            let mut status: libc::c_int = 0;
            unsafe {
                libc::waitpid(child_pid, &mut status, 0);
            }
            alive_reader.store(false, Ordering::SeqCst);
        });

        Ok(Self {
            id,
            title,
            program,
            cwd,
            pid: pid as u32,
            master_fd,
            vt,
            alive,
            activity,
        })
    }

    /// (burst still active, last counted output in ms since epoch).
    pub fn output_activity(&self, now: u64) -> (bool, u64) {
        self.activity
            .lock()
            .map(|mut a| (a.working(now), a.last_output_ms))
            .unwrap_or((false, 0))
    }

    pub fn write_input(&self, bytes: &[u8]) -> Result<(), String> {
        self.write_input_with_scroll(bytes, true)
    }

    pub fn write_input_with_scroll(
        &self,
        bytes: &[u8],
        scroll_to_bottom: bool,
    ) -> Result<(), String> {
        if scroll_to_bottom && let Ok(mut guard) = self.vt.lock() {
            guard.scroll_to_bottom();
        }
        let mut written = 0;
        let fd: RawFd = self.master_fd.as_raw_fd();
        while written < bytes.len() {
            let n = unsafe {
                libc::write(
                    fd,
                    bytes[written..].as_ptr() as *const libc::c_void,
                    bytes.len() - written,
                )
            };
            if n < 0 {
                return Err(format!("pty write failed: {}", io::Error::last_os_error()));
            }
            written += n as usize;
        }
        Ok(())
    }

    /// Scroll by `delta` lines (`< 0` up). A full-screen program (alternate
    /// screen or mouse tracking, e.g. Claude Code's full-screen mode) gets the
    /// wheel as input bytes, like the C++ app; otherwise the local scrollback
    /// viewport moves.
    pub fn scroll_viewport(&self, delta: i32) -> Result<(), String> {
        let wheel = {
            let mut guard = self
                .vt
                .lock()
                .map_err(|_| "vt mutex poisoned".to_string())?;
            let (cols, rows) = (guard.cols(), guard.rows());
            let bytes = guard.encode_wheel(delta.saturating_neg(), cols / 2, rows / 2);
            if bytes.is_empty() {
                guard.scroll_viewport(delta);
            }
            bytes
        };
        if wheel.is_empty() {
            Ok(())
        } else {
            self.write_input_with_scroll(&wheel, false)
        }
    }

    pub fn resize(&self, cols: u16, rows: u16) -> Result<(), String> {
        let cols = cols.max(1);
        let rows = rows.max(1);
        let ws = libc::winsize {
            ws_row: rows,
            ws_col: cols,
            ws_xpixel: 0,
            ws_ypixel: 0,
        };
        unsafe {
            libc::ioctl(self.master_fd.as_raw_fd(), libc::TIOCSWINSZ, &ws);
        }
        let mut guard = self
            .vt
            .lock()
            .map_err(|_| "vt mutex poisoned".to_string())?;
        guard.resize(cols, rows)
    }

    pub fn capture_plain(&self) -> Result<String, String> {
        let mut guard = self
            .vt
            .lock()
            .map_err(|_| "vt mutex poisoned".to_string())?;
        guard.flush_expired_sync();
        guard.plain_text()
    }

    pub fn render_frame(
        &self,
        since_revision: Option<u64>,
    ) -> Result<(u64, Option<lapis_vt::RenderFrame>), String> {
        let mut guard = self
            .vt
            .lock()
            .map_err(|_| "vt mutex poisoned".to_string())?;
        guard.flush_expired_sync();
        let rev = guard.revision();
        if since_revision == Some(rev) {
            return Ok((rev, None));
        }
        Ok((rev, Some(guard.render_frame()?)))
    }

    pub fn dims(&self) -> (u16, u16) {
        self.vt
            .lock()
            .map(|g| (g.cols(), g.rows()))
            .unwrap_or((80, 24))
    }

    pub fn is_alive(&self) -> bool {
        self.alive.load(Ordering::SeqCst)
    }

    pub fn terminate(&self) {
        if self.is_alive() {
            unsafe {
                libc::kill(-(self.pid as libc::pid_t), libc::SIGTERM);
                libc::kill(self.pid as libc::pid_t, libc::SIGTERM);
            }
        }
    }
}

impl Drop for PtySession {
    fn drop(&mut self) {
        self.terminate();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expired_sync_invalidates_cached_render_and_plain_capture() {
        let spawn = || {
            PtySession::spawn(
                "test".into(),
                "sync".into(),
                "/bin/cat".into(),
                vec![],
                "/tmp".into(),
                40,
                4,
            )
            .unwrap()
        };
        let render = spawn();
        let capture = spawn();
        for pty in [&render, &capture] {
            pty.vt.lock().unwrap().write_bytes(b"\x1b[?2026hhello");
        }
        let rev = render.vt.lock().unwrap().revision();
        std::thread::sleep(std::time::Duration::from_millis(210));
        let (new, frame) = render.render_frame(Some(rev)).unwrap();
        assert_ne!(new, rev);
        assert!(frame.unwrap().lines[0][0].text.starts_with("hello"));
        assert_eq!(capture.capture_plain().unwrap(), "hello");
    }

    #[test]
    fn output_burst_is_working_and_quiet_is_idle() {
        let t0 = 1_000_000;
        let mut a = OutputActivity::new(t0);
        // Launch output inside the settle window never counts.
        for dt in [10, 20, 30] {
            a.note_output(t0 + dt);
        }
        assert!(!a.working(t0 + 40));
        // Three chunks within BURST_MS after settling: working.
        let s = t0 + SETTLE_MS;
        for dt in [0, 400, 800] {
            a.note_output(s + dt);
        }
        assert!(a.working(s + 900));
        assert!(a.working(s + 800 + QUIET_MS - 1));
        // QUIET_MS of silence: idle.
        assert!(!a.working(s + 800 + QUIET_MS));
        // Sparse output (typing echo every 2 s) is not a burst.
        let u = s + 20_000;
        for dt in [0, 2000, 4000] {
            a.note_output(u + dt);
        }
        assert!(!a.working(u + 4001));
    }
}
