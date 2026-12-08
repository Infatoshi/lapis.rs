use lapis_vt::VtTerminal;
use std::ffi::CString;
use std::io;
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

pub struct PtySession {
    pub id: String,
    pub title: String,
    pub program: String,
    pub cwd: String,
    pub pid: u32,
    master_fd: OwnedFd,
    vt: Arc<Mutex<VtTerminal>>,
    alive: Arc<AtomicBool>,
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
        let mut argv_ptrs: Vec<*const libc::c_char> =
            argv_c.iter().map(|s| s.as_ptr()).collect();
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
            return Err(format!("dup master fd failed: {}", io::Error::last_os_error()));
        }
        let read_owned = unsafe { OwnedFd::from_raw_fd(read_fd) };
        let alive = Arc::new(AtomicBool::new(true));
        let vt_reader = Arc::clone(&vt);
        let alive_reader = Arc::clone(&alive);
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
        })
    }

    pub fn write_input(&self, bytes: &[u8]) -> Result<(), String> {
        self.write_input_with_scroll(bytes, true)
    }

    pub fn write_input_with_scroll(&self, bytes: &[u8], scroll_to_bottom: bool) -> Result<(), String> {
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

    pub fn scroll_viewport(&self, delta: i32) -> Result<(), String> {
        let mut guard = self.vt.lock().map_err(|_| "vt mutex poisoned".to_string())?;
        guard.scroll_viewport(delta);
        Ok(())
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
        let mut guard = self.vt.lock().map_err(|_| "vt mutex poisoned".to_string())?;
        guard.resize(cols, rows)
    }

    pub fn capture_plain(&self) -> Result<String, String> {
        let guard = self.vt.lock().map_err(|_| "vt mutex poisoned".to_string())?;
        guard.plain_text()
    }

    pub fn render_frame(
        &self,
        since_revision: Option<u64>,
    ) -> Result<(u64, Option<lapis_vt::RenderFrame>), String> {
        let guard = self.vt.lock().map_err(|_| "vt mutex poisoned".to_string())?;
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
