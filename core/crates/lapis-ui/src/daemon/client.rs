use lapis_core::{DaemonRequest as Q, DaemonResponse as R};
use std::{
    io::{self, BufRead, BufReader, Read, Write},
    os::unix::net::UnixStream,
    path::{Path, PathBuf},
    time::Duration,
};
// Only a typed query may cross the snapshot boundary. In particular the
// daemon's Transcript handler refreshes session metadata, so it is desktop-only.
pub(super) struct ReadOnlyClient;
pub(super) enum Query {
    List,
    Ping,
}
impl TryFrom<Q> for Query {
    type Error = io::Error;
    fn try_from(request: Q) -> io::Result<Self> {
        match request {
            Q::List => Ok(Self::List),
            Q::Ping => Ok(Self::Ping),
            _ => Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "Desktop capability required",
            )),
        }
    }
}
impl ReadOnlyClient {
    #[cfg(test)]
    pub(super) fn request(query: Query) -> io::Result<R> {
        Self::request_at(&lapis_core::default_socket_path(), query)
    }
    pub(super) fn request_at(socket: &Path, query: Query) -> io::Result<R> {
        Self::request_at_timeout(socket, query, Duration::from_secs(6))
    }
    pub(super) fn request_at_timeout(
        socket: &Path,
        query: Query,
        timeout: Duration,
    ) -> io::Result<R> {
        exchange_at_timeout(
            socket,
            &match query {
                Query::List => Q::List,
                Query::Ping => Q::Ping,
            },
            timeout,
        )
    }
}

pub(super) struct ActionClient {
    socket: PathBuf,
}
impl ActionClient {
    pub(super) fn interactive() -> Option<Self> {
        if cfg!(test) || crate::is_headless_snap_mode() {
            None
        } else {
            Some(Self {
                socket: lapis_core::default_socket_path(),
            })
        }
    }
    #[cfg(test)]
    pub(super) fn for_socket(socket: PathBuf) -> Self {
        Self { socket }
    }
    pub(super) fn socket_path(&self) -> &Path {
        &self.socket
    }
    pub(super) fn request(&self, q: &Q) -> io::Result<R> {
        exchange_at(&self.socket, q)
    }
    pub(super) fn connect(&self) -> io::Result<()> {
        use std::{env, process::Stdio};
        match ReadOnlyClient::request_at(&self.socket, Query::Ping) {
            Ok(R::Pong { .. }) => return Ok(()),
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::NotFound | io::ErrorKind::ConnectionRefused
                ) => {}
            Err(e) => return Err(e),
            _ => return Err(io::Error::other("Unexpected daemon response")),
        }
        let executable = env::current_exe()
            .ok()
            .map(|p| p.with_file_name("lapisd"))
            .filter(|p| p.is_file())
            .or_else(|| env::var_os("LAPIS_DAEMON_BIN").map(Into::into))
            .unwrap_or_else(|| "lapisd".into());
        let agent = env::var_os("HOME")
            .map(std::path::PathBuf::from)
            .is_some_and(|home| {
                home.join(format!("Library/LaunchAgents/{AGENT}.plist"))
                    .is_file()
            });
        let mut cmd = startup_command(
            agent,
            rustix::process::getuid().as_raw(),
            &executable,
            &self.socket,
        );
        let mut child = cmd
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()?;
        // A successful kickstart exits before the daemon is ready. Only a ping
        // confirms startup, even if another instance won the socket race.
        std::thread::spawn(move || child.wait());
        for _ in 0..100 {
            std::thread::sleep(Duration::from_millis(50));
            if matches!(
                ReadOnlyClient::request_at(&self.socket, Query::Ping),
                Ok(R::Pong { .. })
            ) {
                return Ok(());
            }
        }
        Err(io::Error::other("lapisd startup failed"))
    }
}
const AGENT: &str = "com.infatoshi.lapis-next.daemon";
fn startup_command(
    agent: bool,
    uid: u32,
    executable: &std::path::Path,
    socket: &std::path::Path,
) -> std::process::Command {
    use std::{os::unix::process::CommandExt, process::Command};
    if agent {
        let mut cmd = Command::new("/bin/launchctl");
        cmd.arg("kickstart").arg(format!("gui/{uid}/{AGENT}"));
        cmd
    } else {
        let mut cmd = Command::new(executable);
        cmd.arg("--socket")
            .arg(socket)
            .args(["--gateway", "127.0.0.1:7350", "daemon"])
            .process_group(0);
        cmd
    }
}

fn exchange_at(socket_path: &Path, request: &Q) -> io::Result<R> {
    exchange_at_timeout(socket_path, request, Duration::from_secs(6))
}

fn exchange_at_timeout(socket_path: &Path, request: &Q, timeout: Duration) -> io::Result<R> {
    let mut socket = UnixStream::connect(socket_path)?;
    let timeout = Some(timeout);
    socket.set_read_timeout(timeout)?;
    socket.set_write_timeout(timeout)?;
    let mut bytes = serde_json::to_vec(request)?;
    bytes.push(b'\n');
    socket.write_all(&bytes)?;
    bytes.clear();
    BufReader::new(socket)
        .take(32 << 20)
        .read_until(b'\n', &mut bytes)?;
    match serde_json::from_slice(&bytes)? {
        R::Error { error } => Err(io::Error::other(error)),
        response => Ok(response),
    }
}
#[test]
fn launch_agent_and_detached_fallback_commands() {
    use std::path::Path;
    let command = |agent| {
        startup_command(
            agent,
            501,
            Path::new("lapisd"),
            Path::new("/tmp/private.sock"),
        )
    };
    let agent = command(true);
    assert_eq!(agent.get_program(), "/bin/launchctl");
    assert_eq!(
        agent.get_args().collect::<Vec<_>>(),
        ["kickstart", "gui/501/com.infatoshi.lapis-next.daemon"]
    );
    let fallback = command(false);
    assert_eq!(fallback.get_program(), "lapisd");
    assert_eq!(
        fallback.get_args().collect::<Vec<_>>(),
        [
            "--socket",
            "/tmp/private.sock",
            "--gateway",
            "127.0.0.1:7350",
            "daemon"
        ]
    );
}
