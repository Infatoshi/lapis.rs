use lapis_vt::VtTerminal;
use std::ffi::CString;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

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

/// Cloneable handle for writing to a live PTY without holding `DaemonState`.
#[derive(Clone)]
pub struct PtyWriter {
    master_fd: Arc<Mutex<OwnedFd>>,
    vt: Arc<Mutex<VtTerminal>>,
    spawned_at_ms: u64,
}

const PASTE_SUBMIT_DELAY: Duration = Duration::from_millis(50);
const TUI_BOOT_WAIT_MAX: Duration = Duration::from_millis(2500);
const WRITE_CHUNK_BYTES: usize = 4096;

fn write_all_fd(fd: RawFd, bytes: &[u8]) -> Result<(), String> {
    let mut written = 0;
    while written < bytes.len() {
        let end = (written + WRITE_CHUNK_BYTES).min(bytes.len());
        let n = unsafe {
            libc::write(
                fd,
                bytes[written..end].as_ptr() as *const libc::c_void,
                end - written,
            )
        };
        if n < 0 {
            let err = io::Error::last_os_error();
            if err.kind() == io::ErrorKind::Interrupted {
                continue;
            }
            return Err(format!("pty write failed: {err}"));
        }
        written += n as usize;
    }
    Ok(())
}

fn sanitize_paste_text(text: &str) -> String {
    text.replace("\r\n", "\n")
        .replace('\r', "\n")
        .replace("\x1b[200~", "")
        .replace("\x1b[201~", "")
}

impl PtyWriter {
    pub fn bracketed_paste(&self) -> bool {
        self.vt.lock().map(|g| g.bracketed_paste()).unwrap_or(false)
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
        let guard = self
            .master_fd
            .lock()
            .map_err(|_| "pty master_fd mutex poisoned".to_string())?;
        write_all_fd(guard.as_raw_fd(), bytes)
    }

    /// Submits a prompt to an interactive CLI/TUI using bracketed paste when
    /// active (mode `?2004h`) plus a short pause before the submit key so TUI
    /// paste-burst detectors (Codex/crossterm, Agy, Claude, OMP) treat the
    /// trailing CR as Enter rather than a pasted newline.
    pub fn submit_prompt(
        &self,
        text: &str,
        harness: &str,
        submit_suffix: &[u8],
    ) -> Result<(), String> {
        // Right after spawning a TUI harness, give it a brief window to finish
        // entering raw mode + `?2004h` before pasting.
        if matches!(harness, "codex" | "agy" | "claude" | "omp") && !self.bracketed_paste() {
            let age_ms = wall_ms().saturating_sub(self.spawned_at_ms);
            if age_ms < TUI_BOOT_WAIT_MAX.as_millis() as u64 {
                let deadline = Instant::now()
                    + Duration::from_millis(TUI_BOOT_WAIT_MAX.as_millis() as u64 - age_ms);
                while Instant::now() < deadline && !self.bracketed_paste() {
                    thread::sleep(Duration::from_millis(25));
                }
            }
        }

        let sanitized = sanitize_paste_text(text);
        let use_bracketed = self.bracketed_paste();
        if let Ok(mut guard) = self.vt.lock() {
            guard.scroll_to_bottom();
        }
        let guard = self
            .master_fd
            .lock()
            .map_err(|_| "pty master_fd mutex poisoned".to_string())?;
        let fd = guard.as_raw_fd();
        if use_bracketed {
            write_all_fd(fd, b"\x1b[200~")?;
            write_all_fd(fd, sanitized.as_bytes())?;
            write_all_fd(fd, b"\x1b[201~")?;
        } else {
            write_all_fd(fd, sanitized.as_bytes())?;
        }
        if !submit_suffix.is_empty() {
            thread::sleep(PASTE_SUBMIT_DELAY);
            write_all_fd(fd, submit_suffix)?;
        }
        Ok(())
    }

    /// Harness-specific immediate steer / interrupt-and-send without holding `DaemonState`.
    pub fn send_now(&self, text: &str, harness: &str) -> Result<(), String> {
        match harness {
            "claude" => {
                self.submit_prompt(text, harness, b"\r")?;
                thread::sleep(PASTE_SUBMIT_DELAY);
                self.write_input(b"\x18\x13")
            }
            "codex" => {
                self.write_input(b"\x1b")?;
                thread::sleep(Duration::from_millis(80));
                self.submit_prompt(text, harness, b"\r")
            }
            "agy" => self.submit_prompt(text, harness, b"\x1bm"),
            _ => {
                self.write_input(b"\x1b")?;
                thread::sleep(PASTE_SUBMIT_DELAY);
                self.submit_prompt(text, harness, b"\r")
            }
        }
    }
}

pub struct PtySession {
    pub id: String,
    pub title: String,
    pub program: String,
    pub cwd: String,
    pub pid: u32,
    master_fd: Arc<Mutex<OwnedFd>>,
    vt: Arc<Mutex<VtTerminal>>,
    alive: Arc<AtomicBool>,
    activity: Arc<Mutex<OutputActivity>>,
    spawned_at_ms: u64,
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
        let spawned_at_ms = wall_ms();
        let activity = Arc::new(Mutex::new(OutputActivity::new(spawned_at_ms)));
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
            master_fd: Arc::new(Mutex::new(master_fd)),
            vt,
            alive,
            activity,
            spawned_at_ms,
        })
    }

    pub fn writer_handle(&self) -> PtyWriter {
        PtyWriter {
            master_fd: Arc::clone(&self.master_fd),
            vt: Arc::clone(&self.vt),
            spawned_at_ms: self.spawned_at_ms,
        }
    }

    /// (burst still active, last counted output in ms since epoch).
    pub fn output_activity(&self, now: u64) -> (bool, u64) {
        self.activity
            .lock()
            .map(|mut a| (a.working(now), a.last_output_ms))
            .unwrap_or((false, 0))
    }

    pub fn write_input(&self, bytes: &[u8]) -> Result<(), String> {
        self.writer_handle().write_input(bytes)
    }

    pub fn write_input_with_scroll(
        &self,
        bytes: &[u8],
        scroll_to_bottom: bool,
    ) -> Result<(), String> {
        self.writer_handle()
            .write_input_with_scroll(bytes, scroll_to_bottom)
    }

    #[cfg(test)]
    pub fn submit_prompt(
        &self,
        text: &str,
        harness: &str,
        submit_suffix: &[u8],
    ) -> Result<(), String> {
        self.writer_handle()
            .submit_prompt(text, harness, submit_suffix)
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
        let fd = self
            .master_fd
            .lock()
            .map_err(|_| "pty master_fd mutex poisoned".to_string())?
            .as_raw_fd();
        unsafe {
            libc::ioctl(fd, libc::TIOCSWINSZ, &ws);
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

    #[test]
    fn submit_prompt_passes_strict_codex_paste_burst_tui() {
        // Strict TUI simulator replicating Codex/crossterm:
        // 1) Enables bracketed paste (?2004h) after 120ms boot delay.
        // 2) Treats CR inside bracketed paste or within 25ms of prior input as a newline, NOT submit.
        // 3) Only emits "SUBMITTED:<payload>" when CR arrives outside paste >=25ms after paste end.
        let script = r#"
import os, sys, time, tty, termios, select
fd = sys.stdin.fileno()
old = termios.tcgetattr(fd)
tty.setraw(fd)
try:
    time.sleep(0.12)
    sys.stdout.write("\x1b[?2004hREADY\r\n")
    sys.stdout.flush()
    buf = b""
    in_paste = False
    paste_buf = bytearray()
    last_rx = 0.0
    while True:
        r, _, _ = select.select([fd], [], [], 0.05)
        if not r:
            continue
        chunk = os.read(fd, 4096)
        if not chunk:
            break
        now = time.monotonic()
        gap = now - last_rx if last_rx else 1.0
        last_rx = now
        buf += chunk
        while buf:
            if not in_paste:
                if buf.startswith(b"\x1b[200~"):
                    in_paste = True
                    buf = buf[6:]
                elif buf[0:1] == b"\r":
                    buf = buf[1:]
                    if gap >= 0.025:
                        text = paste_buf.decode("utf-8", "replace").replace("\n", "\\n")
                        sys.stdout.write(f"SUBMITTED:{text}\r\n")
                        sys.stdout.flush()
                        paste_buf.clear()
                    else:
                        sys.stdout.write("DROPPED_BURST_CR\r\n")
                        sys.stdout.flush()
                else:
                    paste_buf.append(buf[0])
                    buf = buf[1:]
            else:
                idx = buf.find(b"\x1b[201~")
                if idx == -1:
                    paste_buf.extend(buf)
                    buf = b""
                else:
                    paste_buf.extend(buf[:idx])
                    buf = buf[idx + 6:]
                    in_paste = False
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
"#;
        let session = PtySession::spawn(
            "codex-paste-test".into(),
            "codex".into(),
            "/usr/bin/python3".into(),
            vec!["-u".into(), "-c".into(), script.into()],
            "/tmp".into(),
            100,
            24,
        )
        .expect("spawn strict paste-burst tui");

        // Send IMMEDIATELY after spawn (before the 120ms ?2004h boot finishes) to prove
        // submit_prompt waits for bracketed paste readiness and still submits cleanly.
        session
            .submit_prompt("line1\nline2\x1b[201~safe", "codex", b"\r")
            .expect("submit multiline with injection");

        let mut plain = String::new();
        for _ in 0..80 {
            thread::sleep(Duration::from_millis(25));
            plain = session.capture_plain().expect("capture");
            if plain.contains("SUBMITTED:") {
                break;
            }
        }
        assert!(
            !plain.contains("DROPPED_BURST_CR"),
            "CR arrived inside paste-burst window: {plain:?}"
        );
        assert!(
            plain.contains("SUBMITTED:line1\\nline2safe"),
            "expected sanitized multiline submission, got: {plain:?}"
        );
    }
}
