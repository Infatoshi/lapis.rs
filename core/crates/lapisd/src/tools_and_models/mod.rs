mod catalog;
mod probe;
mod slash_commands;

pub use catalog::list_harness_catalog;
pub use probe::probe_tools;
pub use slash_commands::list_slash_commands;

use std::env;
use std::path::PathBuf;

pub(super) const HARNESS_SPECS: [(&str, &str); 7] = [
    ("agy", "Antigravity"),
    ("claude", "Claude Code"),
    ("codex", "Codex"),
    ("omp", "OMP"),
    ("opencode", "OpenCode"),
    ("grok", "Grok"),
    ("kimi", "Kimi"),
];

pub(super) fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn public_wrappers_are_callable() {
        let _ = probe::list_ssh_hosts();
        let _ = list_slash_commands("agy", ".");
        let statuses = probe_tools(false);
        assert_eq!(statuses.len(), 7);
        let (catalog, _) = list_harness_catalog();
        assert_eq!(catalog.len(), 7);
    }
}
