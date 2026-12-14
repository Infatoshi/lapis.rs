mod control;
mod remote_http;
mod screen;
pub mod session_wire;
mod snapshot;

pub use control::{
    forward_mirrored_control, forward_to_lapis_control_sock, resolve_mirror_category_id,
};
pub use remote_http::{
    fetch_mirrored_render_frame, forward_mirrored_stop, forward_mirrored_submit,
};
pub use session_wire::{
    fetch_wire_render_frame, has_local_session_socket, resize_session, send_raw_session_input,
    terminate_session, wheel_session,
};
pub use snapshot::{MirroredSession, load_live_lapis_mirror};

use std::env;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;

pub(super) fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

pub(super) fn workspace_control_sock_path() -> PathBuf {
    home_dir()
        .join(".lapis")
        .join("runtime")
        .join("workspace-control.sock")
}

/// Returns true only when the legacy C++ `lapis` control socket is actively accepting connections.
pub fn cpp_lapis_daemon_alive() -> bool {
    let sock = workspace_control_sock_path();
    sock.exists() && UnixStream::connect(&sock).is_ok()
}
