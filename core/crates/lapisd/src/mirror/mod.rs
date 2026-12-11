mod control;
mod remote_http;
mod screen;
mod snapshot;

pub use control::{
    forward_mirrored_control, forward_to_lapis_control_sock, resolve_mirror_category_id,
};
pub use remote_http::{fetch_mirrored_render_frame, forward_mirrored_stop, forward_mirrored_submit};
pub use snapshot::{MirroredSession, load_live_lapis_mirror};

use std::env;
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
