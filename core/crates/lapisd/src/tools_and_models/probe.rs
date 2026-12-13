use super::{HARNESS_SPECS, home_dir};
use lapis_core::ToolStatusDto;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::io::Read;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::{Mutex, OnceLock};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const TOOL_CACHE_TTL: Duration = Duration::from_secs(300);
const PROBE_TIMEOUT: Duration = Duration::from_secs(3);

type ProbeCache = OnceLock<Mutex<Option<(Instant, Vec<ToolStatusDto>)>>>;
static PROBE_CACHE: ProbeCache = OnceLock::new();

fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Probes all 7 supported harnesses concurrently with a bounded 3s timeout,
/// caching results for 5 minutes unless `force` is true.
pub fn probe_tools(force: bool) -> Vec<ToolStatusDto> {
    let cache = PROBE_CACHE.get_or_init(|| Mutex::new(None));
    if !force
        && let Ok(guard) = cache.lock()
        && let Some((ts, cached)) = guard.as_ref()
        && ts.elapsed() < TOOL_CACHE_TTL
    {
        return cached.clone();
    }

    let results: Vec<ToolStatusDto> = thread::scope(|scope| {
        let handles: Vec<_> = HARNESS_SPECS
            .iter()
            .map(|&(id, label)| {
                scope.spawn(move || {
                    let bin = resolve_binary(id);
                    probe_tool_with_binary(id, label, bin.as_deref(), PROBE_TIMEOUT)
                })
            })
            .collect();

        handles
            .into_iter()
            .filter_map(|h| h.join().ok())
            .collect()
    });

    if let Ok(mut guard) = cache.lock() {
        *guard = Some((Instant::now(), results.clone()));
    }

    results
}

fn is_executable_file(path: &Path) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    meta.is_file() && (meta.permissions().mode() & 0o111 != 0)
}

fn resolve_binary(id: &str) -> Option<PathBuf> {
    let home = home_dir();
    let local_bin = home.join(".local").join("bin").join(id);
    if is_executable_file(&local_bin) {
        return Some(local_bin);
    }

    let brew_bin = Path::new("/opt/homebrew/bin").join(id);
    if is_executable_file(&brew_bin) {
        return Some(brew_bin);
    }

    if let Some(path_env) = env::var_os("PATH") {
        for dir in env::split_paths(&path_env) {
            let candidate = dir.join(id);
            if is_executable_file(&candidate) {
                return Some(candidate);
            }
        }
    }

    let usr_local_bin = Path::new("/usr/local/bin").join(id);
    if is_executable_file(&usr_local_bin) {
        return Some(usr_local_bin);
    }

    None
}

pub fn probe_tool_with_binary(
    id: &str,
    label: &str,
    bin: Option<&Path>,
    timeout: Duration,
) -> ToolStatusDto {
    let checked_at_ms = now_epoch_ms();
    let Some(bin_path) = bin else {
        return ToolStatusDto {
            id: id.to_string(),
            label: label.to_string(),
            state: "missing".to_string(),
            command: id.to_string(),
            detail: "not found in ~/.local/bin, /opt/homebrew/bin, or PATH".to_string(),
            checked_at_ms,
        };
    };

    let command_str = bin_path.to_string_lossy().into_owned();
    let mut child = match Command::new(bin_path)
        .arg("--version")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            return ToolStatusDto {
                id: id.to_string(),
                label: label.to_string(),
                state: "failed".to_string(),
                command: command_str,
                detail: format!("spawn failed: {e}"),
                checked_at_ms,
            };
        }
    };

    let started = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                let mut stdout = String::new();
                let mut stderr = String::new();
                if let Some(mut out) = child.stdout.take() {
                    let _ = out.read_to_string(&mut stdout);
                }
                if let Some(mut err) = child.stderr.take() {
                    let _ = err.read_to_string(&mut stderr);
                }
                let detail = first_line(&stdout)
                    .or_else(|| first_line(&stderr))
                    .unwrap_or_else(|| {
                        if status.success() {
                            "installed".to_string()
                        } else {
                            format!("exit {}", status.code().unwrap_or(-1))
                        }
                    });
                return ToolStatusDto {
                    id: id.to_string(),
                    label: label.to_string(),
                    state: if status.success() {
                        "working".to_string()
                    } else {
                        "failed".to_string()
                    },
                    command: command_str,
                    detail,
                    checked_at_ms: now_epoch_ms(),
                };
            }
            Ok(None) => {
                if started.elapsed() >= timeout {
                    let _ = child.kill();
                    let _ = child.wait();
                    return ToolStatusDto {
                        id: id.to_string(),
                        label: label.to_string(),
                        state: "timeout".to_string(),
                        command: command_str,
                        detail: format!("timed out after {}ms", timeout.as_millis()),
                        checked_at_ms: now_epoch_ms(),
                    };
                }
                thread::sleep(Duration::from_millis(20));
            }
            Err(e) => {
                let _ = child.kill();
                let _ = child.wait();
                return ToolStatusDto {
                    id: id.to_string(),
                    label: label.to_string(),
                    state: "unknown".to_string(),
                    command: command_str,
                    detail: format!("wait error: {e}"),
                    checked_at_ms: now_epoch_ms(),
                };
            }
        }
    }
}

fn first_line(raw: &str) -> Option<String> {
    raw.lines()
        .map(str::trim)
        .find(|l| !l.is_empty())
        .map(|l| l.chars().take(120).collect())
}

/// Parses `~/.ssh/config` `Host` entries, filtering wildcards (`*`, `?`) and negations.
pub fn list_ssh_hosts() -> Vec<String> {
    let ssh_cfg = home_dir().join(".ssh").join("config");
    let Ok(contents) = fs::read_to_string(ssh_cfg) else {
        return Vec::new();
    };
    parse_ssh_config(&contents)
}

pub fn parse_ssh_config(contents: &str) -> Vec<String> {
    let mut seen = HashSet::new();
    let mut hosts = Vec::new();

    for raw_line in contents.lines() {
        let without_comment = raw_line.split('#').next().unwrap_or("").trim();
        if without_comment.is_empty() {
            continue;
        }
        let mut parts = without_comment.split_whitespace();
        let Some(keyword) = parts.next() else {
            continue;
        };
        if !keyword.eq_ignore_ascii_case("host") {
            continue;
        }
        for token in parts {
            if token.contains('*') || token.contains('?') || token.starts_with('!') {
                continue;
            }
            if seen.insert(token.to_string()) {
                hosts.push(token.to_string());
            }
        }
    }

    hosts
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::process;

    fn temp_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = env::temp_dir().join(format!(
            "lapisd_probe_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn probes_missing_working_failed_and_timeout_binaries() {
        let missing = probe_tool_with_binary("x", "X", None, Duration::from_secs(1));
        assert_eq!(missing.state, "missing");

        let dir = temp_dir("probe");
        let ok_script = dir.join("ok.sh");
        fs::write(&ok_script, "#!/bin/sh\necho '1.2.3-test'\n").unwrap();
        fs::set_permissions(&ok_script, fs::Permissions::from_mode(0o755)).unwrap();
        let working = probe_tool_with_binary("ok", "OK", Some(&ok_script), Duration::from_secs(2));
        assert_eq!(working.state, "working");
        assert_eq!(working.detail, "1.2.3-test");

        let fail_script = dir.join("fail.sh");
        fs::write(&fail_script, "#!/bin/sh\necho 'bad flag' >&2\nexit 2\n").unwrap();
        fs::set_permissions(&fail_script, fs::Permissions::from_mode(0o755)).unwrap();
        let failed =
            probe_tool_with_binary("fail", "Fail", Some(&fail_script), Duration::from_secs(2));
        assert_eq!(failed.state, "failed");
        assert_eq!(failed.detail, "bad flag");

        let slow_script = dir.join("slow.sh");
        fs::write(&slow_script, "#!/bin/sh\nsleep 2\n").unwrap();
        fs::set_permissions(&slow_script, fs::Permissions::from_mode(0o755)).unwrap();
        let timed_out = probe_tool_with_binary(
            "slow",
            "Slow",
            Some(&slow_script),
            Duration::from_millis(80),
        );
        assert_eq!(timed_out.state, "timeout");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn parses_ssh_config_filtering_wildcards() {
        let cfg = r#"
# Comment
Host gpu-box-1 gpu-box-2
    User dev

Host *.internal !bastion-old ?temp
    User root

Host tetra
    HostName 10.0.0.2
"#;
        assert_eq!(
            parse_ssh_config(cfg),
            vec!["gpu-box-1", "gpu-box-2", "tetra"]
        );
    }
}
