use lapis_core::{
    HarnessCatalogDto, HarnessModelEntryDto, SlashCommandDto, ToolStatusDto,
    normalize_model_display,
};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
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

const HARNESS_SPECS: [(&str, &str); 7] = [
    ("agy", "Antigravity"),
    ("claude", "Claude Code"),
    ("codex", "Codex"),
    ("omp", "OMP"),
    ("opencode", "OpenCode"),
    ("grok", "Grok"),
    ("kimi", "Kimi"),
];

type ProbeCache = OnceLock<Mutex<Option<(Instant, Vec<ToolStatusDto>)>>>;
static PROBE_CACHE: ProbeCache = OnceLock::new();

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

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

/// Returns the catalog of all 7 harnesses (with installed status, modes, and merged
/// default + `~/.lapis/lapis.json` + `~/.codex/*.config.toml` models) plus SSH hosts.
pub fn list_harness_catalog() -> (Vec<HarnessCatalogDto>, Vec<String>) {
    let statuses = probe_tools(false);
    let home = home_dir();
    let lapis_json = fs::read_to_string(home.join(".lapis").join("lapis.json")).ok();
    let codex_dir = home.join(".codex");
    let ssh_hosts = list_ssh_hosts();

    let catalog = build_harness_catalog_from(
        &statuses,
        lapis_json.as_deref(),
        codex_dir.is_dir().then_some(codex_dir.as_path()),
    );
    (catalog, ssh_hosts)
}

pub fn build_harness_catalog_from(
    statuses: &[ToolStatusDto],
    lapis_json: Option<&str>,
    codex_dir: Option<&Path>,
) -> Vec<HarnessCatalogDto> {
    let status_map: HashMap<&str, &ToolStatusDto> =
        statuses.iter().map(|s| (s.id.as_str(), s)).collect();

    let lapis_models = lapis_json
        .map(parse_lapis_new_agent_models)
        .unwrap_or_default();
    let codex_profile_models = codex_dir
        .map(parse_codex_toml_models)
        .unwrap_or_default();
    let codex_cached_models = codex_dir
        .map(parse_codex_models_cache)
        .unwrap_or_default();

    let modes = vec!["edits".to_string(), "auto".to_string(), "full".to_string()];

    HARNESS_SPECS
        .iter()
        .map(|&(id, label)| {
            let installed = status_map
                .get(id)
                .map(|s| s.state == "working")
                .unwrap_or(false);

            let mut models = default_models_for_harness(id);
            let mut seen_ids: HashSet<String> = models
                .iter()
                .map(|m| canonical_model_key(id, &m.id))
                .collect();

            if let Some(extras) = lapis_models.get(id) {
                for raw in extras {
                    push_merged_model(id, raw, &mut seen_ids, &mut models);
                }
            }

            if id == "codex" {
                for cached in &codex_cached_models {
                    let key = canonical_model_key("codex", &cached.id);
                    if seen_ids.insert(key) {
                        models.push(cached.clone());
                    }
                }
                for raw in &codex_profile_models {
                    push_merged_model("codex", raw, &mut seen_ids, &mut models);
                }
            }

            HarnessCatalogDto {
                id: id.to_string(),
                label: label.to_string(),
                installed,
                models,
                modes: modes.clone(),
            }
        })
        .collect()
}

fn canonical_model_key(harness: &str, raw_id: &str) -> String {
    let lower = raw_id.trim().to_ascii_lowercase();
    if harness == "claude" {
        match lower.as_str() {
            "opus" => return "claude-opus-5-5".to_string(),
            "sonnet" => return "claude-sonnet-5-5".to_string(),
            "haiku" => return "claude-haiku-5-5".to_string(),
            _ => {}
        }
    }
    lower
}

fn push_merged_model(
    harness: &str,
    raw: &str,
    seen_ids: &mut HashSet<String>,
    out: &mut Vec<HarnessModelEntryDto>,
) {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return;
    }
    let key = canonical_model_key(harness, trimmed);
    if !seen_ids.insert(key) {
        return;
    }
    let (norm_label, norm_effort) = normalize_model_display(trimmed, "");
    let label = if norm_label.is_empty() {
        trimmed.to_string()
    } else if trimmed.contains("[1m]") && !norm_label.contains("1M") {
        format!("{norm_label} (1M)")
    } else {
        norm_label
    };
    let (efforts, default_effort) = efforts_for_harness(harness, &norm_effort);
    out.push(HarnessModelEntryDto {
        id: trimmed.to_string(),
        label,
        efforts,
        default_effort,
    });
}

fn efforts_for_harness(harness: &str, hinted: &str) -> (Vec<String>, String) {
    let efforts: Vec<String> = match harness {
        "claude" => vec!["low", "medium", "high", "max"]
            .into_iter()
            .map(String::from)
            .collect(),
        "agy" | "codex" => vec!["low", "medium", "high", "xhigh"]
            .into_iter()
            .map(String::from)
            .collect(),
        _ => vec!["low", "medium", "high"]
            .into_iter()
            .map(String::from)
            .collect(),
    };
    let default_effort = if !hinted.is_empty() && efforts.iter().any(|e| e == hinted) {
        hinted.to_string()
    } else {
        "high".to_string()
    };
    (efforts, default_effort)
}

fn model_entry(
    id: &str,
    label: &str,
    efforts: &[&str],
    default_effort: &str,
) -> HarnessModelEntryDto {
    HarnessModelEntryDto {
        id: id.to_string(),
        label: label.to_string(),
        efforts: efforts.iter().map(|s| (*s).to_string()).collect(),
        default_effort: default_effort.to_string(),
    }
}

fn default_models_for_harness(id: &str) -> Vec<HarnessModelEntryDto> {
    match id {
        "agy" => vec![
            model_entry("gemini-4-neon-xhigh", "Neon", &["low", "medium", "high", "xhigh"], "xhigh"),
            model_entry("gemini-4-hydrogen-medium", "Hydrogen", &["low", "medium", "high", "xhigh"], "medium"),
            model_entry("gemini-4-carbon-high", "Carbon", &["low", "medium", "high"], "high"),
        ],
        "claude" => vec![
            model_entry("claude-opus-5-5", "Opus 5.5", &["low", "medium", "high", "max"], "high"),
            model_entry("claude-fable-5-2[1m]", "Fable 5.2 (1M)", &["low", "medium", "high", "max"], "high"),
            model_entry("claude-sonnet-5-5", "Sonnet 5.5", &["low", "medium", "high", "max"], "high"),
            model_entry("claude-haiku-5-5", "Haiku 5.5", &["low", "medium", "high"], "medium"),
        ],
        "codex" => vec![
            model_entry("gpt-6.3-astra", "GPT-6.3 Astra", &["low", "medium", "high", "xhigh", "max"], "high"),
            model_entry("gpt-6.2-astra", "GPT-6.2 Astra", &["low", "medium", "high", "xhigh", "max"], "high"),
            model_entry("gpt-6.2-sol", "GPT-6.2 Sol", &["low", "medium", "high", "xhigh", "max"], "high"),
            model_entry("gpt-5.3-codex", "Codex 5.3", &["low", "medium", "high", "xhigh"], "high"),
        ],
        "omp" => vec![
            model_entry(
                "infinity/Infatoshi/DeepSeek-V4.1-Flash-1017-MXFP4-heretic:high",
                "OMP DeepSeek V4.1",
                &["low", "medium", "high"],
                "high",
            ),
            model_entry("claude-fable-5-2", "OMP Fable 5.2", &["low", "medium", "high"], "high"),
        ],
        "opencode" => vec![
            model_entry("opencode/default", "Default", &["low", "medium", "high"], "medium"),
        ],
        "grok" => vec![
            model_entry("grok-4", "Grok 4", &["low", "medium", "high"], "high"),
        ],
        "kimi" => vec![
            model_entry("kimi-k2", "Kimi K2", &["low", "medium", "high"], "high"),
        ],
        _ => Vec::new(),
    }
}

fn parse_lapis_new_agent_models(raw: &str) -> HashMap<String, Vec<String>> {
    let mut out = HashMap::new();
    let Ok(val) = serde_json::from_str::<Value>(raw) else {
        return out;
    };
    let Some(models_obj) = val
        .get("newAgent")
        .and_then(|na| na.get("models"))
        .and_then(Value::as_object)
    else {
        return out;
    };
    for (harness, list) in models_obj {
        if let Some(arr) = list.as_array() {
            let items: Vec<String> = arr
                .iter()
                .filter_map(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(String::from)
                .collect();
            if !items.is_empty() {
                out.insert(harness.clone(), items);
            }
        }
    }
    out
}

fn parse_codex_models_cache(codex_dir: &Path) -> Vec<HarnessModelEntryDto> {
    let cache_path = codex_dir.join("models_cache.json");
    let Ok(raw) = fs::read_to_string(cache_path) else {
        return Vec::new();
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(arr) = val.get("models").and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for item in arr {
        let vis = item.get("visibility").and_then(Value::as_str).unwrap_or("");
        if !vis.is_empty() && vis != "list" {
            continue;
        }
        let Some(slug) = item
            .get("slug")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        if !seen.insert(slug.to_ascii_lowercase()) {
            continue;
        }
        let (norm_label, _) = normalize_model_display(slug, "");
        let label = if !norm_label.is_empty() {
            norm_label
        } else {
            item.get("display_name")
                .and_then(Value::as_str)
                .map(|s| s.replace('-', " "))
                .unwrap_or_else(|| slug.to_string())
        };
        let mut efforts: Vec<String> = item
            .get("supported_reasoning_levels")
            .and_then(Value::as_array)
            .map(|levels| {
                levels
                    .iter()
                    .filter_map(|l| l.get("effort").and_then(Value::as_str))
                    .map(|e| e.trim().to_ascii_lowercase())
                    .filter(|e| matches!(e.as_str(), "low" | "medium" | "high" | "xhigh" | "max"))
                    .collect()
            })
            .unwrap_or_default();
        if efforts.is_empty() {
            efforts = vec!["low".into(), "medium".into(), "high".into(), "xhigh".into()];
        }
        let raw_default = item
            .get("default_reasoning_level")
            .and_then(Value::as_str)
            .unwrap_or("high")
            .trim()
            .to_ascii_lowercase();
        let default_effort = if efforts.iter().any(|e| e == &raw_default) {
            raw_default
        } else if efforts.iter().any(|e| e == "high") {
            "high".into()
        } else {
            efforts[0].clone()
        };
        out.push(HarnessModelEntryDto {
            id: slug.to_string(),
            label,
            efforts,
            default_effort,
        });
    }
    out
}

fn parse_codex_toml_models(codex_dir: &Path) -> Vec<String> {
    let Ok(entries) = fs::read_dir(codex_dir) else {
        return Vec::new();
    };
    let mut paths: Vec<PathBuf> = entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| {
            p.is_file()
                && p.file_name()
                    .and_then(|n| n.to_str())
                    .map(|n| n.ends_with(".config.toml") || n == "config.toml")
                    .unwrap_or(false)
        })
        .collect();
    paths.sort();

    let mut models = Vec::new();
    let mut seen = HashSet::new();
    for path in paths {
        let Ok(raw) = fs::read_to_string(&path) else {
            continue;
        };
        for line in raw.lines() {
            let clean = line.split('#').next().unwrap_or("").trim();
            if let Some(rest) = clean.strip_prefix("model") {
                let rest = rest.trim_start();
                if let Some(val_part) = rest.strip_prefix('=') {
                    let trimmed = val_part.trim().trim_matches('"').trim_matches('\'').trim();
                    if !trimmed.is_empty() && seen.insert(trimmed.to_string()) {
                        models.push(trimmed.to_string());
                    }
                }
            }
        }
    }
    models
}

/// Returns builtin slash commands for `harness` plus project and global `.md`/`SKILL.md` commands.
pub fn list_slash_commands(harness: &str, cwd: &str) -> Vec<SlashCommandDto> {
    let home = home_dir();
    let global_dirs = [
        home.join(".claude").join("commands"),
        home.join(".claude").join("skills"),
        home.join(".gemini").join("config").join("skills"),
    ];
    list_slash_commands_with_dirs(harness, cwd, &global_dirs)
}

pub fn list_slash_commands_with_dirs(
    harness: &str,
    cwd: &str,
    global_dirs: &[PathBuf],
) -> Vec<SlashCommandDto> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();

    for cmd in builtin_slash_commands(harness) {
        if seen.insert(cmd.name.clone()) {
            out.push(cmd);
        }
    }

    // Scan project directories walking up to `.git`.
    if !cwd.trim().is_empty() {
        let mut dir = Path::new(cwd.trim()).to_path_buf();
        for _ in 0..16 {
            for rel in [
                ".claude/commands",
                ".claude/skills",
                ".agents/skills",
                ".agent/skills",
            ] {
                let candidate = dir.join(rel);
                if candidate.is_dir() {
                    scan_command_dir(&candidate, "project", &mut seen, &mut out);
                }
            }
            if dir.join(".git").exists() {
                break;
            }
            let Some(parent) = dir.parent() else {
                break;
            };
            dir = parent.to_path_buf();
        }
    }

    for gdir in global_dirs {
        if gdir.is_dir() {
            scan_command_dir(gdir, "global", &mut seen, &mut out);
        }
    }

    out
}

fn builtin_cmd(name: &str, description: &str, opens_terminal: bool) -> SlashCommandDto {
    SlashCommandDto {
        name: name.to_string(),
        description: description.to_string(),
        source: "builtin".to_string(),
        opens_terminal,
    }
}

fn builtin_slash_commands(harness: &str) -> Vec<SlashCommandDto> {
    match harness.trim().to_ascii_lowercase().as_str() {
        "agy" => vec![
            builtin_cmd("/model", "Switch active model & effort", true),
            builtin_cmd("/config", "Open harness configuration", true),
            builtin_cmd("/resume", "Resume a saved conversation", true),
            builtin_cmd("/login", "Authenticate account", true),
            builtin_cmd("/clear", "Reset current conversation", false),
            builtin_cmd("/compact", "Compact conversation context", false),
            builtin_cmd("/status", "Show session status & usage", false),
            builtin_cmd("/help", "Show available commands", false),
        ],
        "claude" => vec![
            builtin_cmd("/model", "Switch Claude model", true),
            builtin_cmd("/config", "Open Claude Code settings", true),
            builtin_cmd("/resume", "Resume a prior Claude session", true),
            builtin_cmd("/login", "Sign in or switch account", true),
            builtin_cmd("/logout", "Sign out of current account", true),
            builtin_cmd("/permissions", "Manage tool permissions", true),
            builtin_cmd("/mcp", "Inspect MCP server connections", true),
            builtin_cmd("/clear", "Clear conversation history", false),
            builtin_cmd("/compact", "Summarize and compact context", false),
            builtin_cmd("/cost", "Show session token & cost summary", false),
            builtin_cmd("/status", "Show active session status", false),
            builtin_cmd("/review", "Review current git diff", false),
        ],
        "codex" => vec![
            builtin_cmd("/model", "Switch Codex model & reasoning effort", true),
            builtin_cmd("/config", "Open Codex configuration", true),
            builtin_cmd("/resume", "Resume a Codex rollout", true),
            builtin_cmd("/login", "Sign in to Codex", true),
            builtin_cmd("/approvals", "Adjust approval policy", true),
            builtin_cmd("/new", "Start a fresh Codex turn thread", false),
            builtin_cmd("/compact", "Compact context window", false),
            builtin_cmd("/diff", "Show working tree diff", false),
            builtin_cmd("/status", "Show session & rate limit status", false),
        ],
        "omp" => vec![
            builtin_cmd("/model", "Switch OMP model", true),
            builtin_cmd("/config", "Open OMP configuration", true),
            builtin_cmd("/resume", "Resume a saved OMP session", true),
            builtin_cmd("/login", "Configure provider auth", true),
            builtin_cmd("/clear", "Clear current thread", false),
            builtin_cmd("/compact", "Compact conversation history", false),
            builtin_cmd("/status", "Show active model & token usage", false),
        ],
        _ => vec![
            builtin_cmd("/model", "Switch active model", true),
            builtin_cmd("/config", "Open configuration", true),
            builtin_cmd("/resume", "Resume conversation", true),
            builtin_cmd("/login", "Authenticate", true),
            builtin_cmd("/clear", "Clear conversation", false),
            builtin_cmd("/help", "Show help", false),
        ],
    }
}

fn scan_command_dir(
    dir: &Path,
    source: &str,
    seen: &mut HashSet<String>,
    out: &mut Vec<SlashCommandDto>,
) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    paths.sort();

    let is_skills_root = dir
        .file_name()
        .and_then(|n| n.to_str())
        .map(|n| n == "skills")
        .unwrap_or(false);

    for path in paths {
        if path.is_dir() {
            let skill_md = path.join("SKILL.md");
            if skill_md.is_file() {
                let fallback = path
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or("skill");
                if let Some(cmd) = parse_markdown_command(&skill_md, fallback, source)
                    && seen.insert(cmd.name.clone())
                {
                    out.push(cmd);
                }
            } else if !is_skills_root {
                // Nested commands namespace, e.g. `.claude/commands/git/sync.md`
                let prefix = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
                if let Ok(sub_entries) = fs::read_dir(&path) {
                    let mut sub_paths: Vec<PathBuf> =
                        sub_entries.flatten().map(|e| e.path()).collect();
                    sub_paths.sort();
                    for sp in sub_paths {
                        if sp.is_file() && sp.extension().and_then(|e| e.to_str()) == Some("md") {
                            let stem = sp.file_stem().and_then(|n| n.to_str()).unwrap_or("");
                            if !stem.is_empty() {
                                let fallback = if prefix.is_empty() {
                                    stem.to_string()
                                } else {
                                    format!("{prefix}:{stem}")
                                };
                                if let Some(cmd) = parse_markdown_command(&sp, &fallback, source)
                                    && seen.insert(cmd.name.clone())
                                {
                                    out.push(cmd);
                                }
                            }
                        }
                    }
                }
            }
        } else if path.is_file() && path.extension().and_then(|e| e.to_str()) == Some("md") {
            let stem = path.file_stem().and_then(|n| n.to_str()).unwrap_or("");
            if !stem.is_empty()
                && !stem.eq_ignore_ascii_case("README")
                && let Some(cmd) = parse_markdown_command(&path, stem, source)
                && seen.insert(cmd.name.clone())
            {
                out.push(cmd);
            }
        }
    }
}

fn parse_markdown_command(path: &Path, fallback_name: &str, source: &str) -> Option<SlashCommandDto> {
    let raw = fs::read_to_string(path).ok()?;
    let mut name = fallback_name.trim().to_string();
    let mut description = String::new();

    let mut lines = raw.lines();
    if let Some(first) = lines.next()
        && first.trim() == "---"
    {
        for line in lines.by_ref() {
            let trimmed = line.trim();
            if trimmed == "---" {
                break;
            }
            if let Some(rest) = trimmed.strip_prefix("name:") {
                let candidate = rest.trim().trim_matches('"').trim_matches('\'').trim();
                if !candidate.is_empty() {
                    name = candidate.to_string();
                }
            } else if let Some(rest) = trimmed.strip_prefix("description:") {
                let candidate = rest.trim().trim_matches('"').trim_matches('\'').trim();
                if !candidate.is_empty() {
                    description = candidate.to_string();
                }
            }
        }
    }

    if description.is_empty() {
        for line in raw.lines() {
            let trimmed = line.trim();
            if trimmed.is_empty() || trimmed == "---" {
                continue;
            }
            if let Some(heading) = trimmed.strip_prefix('#') {
                let clean = heading.trim_start_matches('#').trim();
                if !clean.is_empty() {
                    description = clean.to_string();
                    break;
                }
            } else if !trimmed.starts_with("name:") && !trimmed.starts_with("description:") {
                description = trimmed.to_string();
                break;
            }
        }
    }

    if description.is_empty() {
        description = format!("Custom {source} command");
    }
    let normalized_name = if name.starts_with('/') {
        name
    } else {
        format!("/{name}")
    };

    Some(SlashCommandDto {
        name: normalized_name,
        description: description.chars().take(120).collect(),
        source: source.to_string(),
        opens_terminal: false,
    })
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
            "lapisd_tools_test_{}_{}_{}",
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

    #[test]
    fn builds_merged_harness_catalog_from_defaults_json_and_codex_toml() {
        let dir = temp_dir("catalog");
        let codex_dir = dir.join("codex");
        fs::create_dir_all(&codex_dir).unwrap();
        fs::write(
            codex_dir.join("ergo.config.toml"),
            "model = \"global.amazon.ergo-1.0\"\nmodel_reasoning_effort = \"high\"\n",
        )
        .unwrap();
        fs::write(
            codex_dir.join("models_cache.json"),
            r#"{
                "models": [
                    {
                        "slug": "gpt-6.3-astra",
                        "display_name": "GPT-6.3-Astra",
                        "visibility": "list",
                        "default_reasoning_level": "medium",
                        "supported_reasoning_levels": [
                            {"effort": "low"},
                            {"effort": "medium"},
                            {"effort": "high"},
                            {"effort": "xhigh"},
                            {"effort": "max"}
                        ]
                    },
                    {
                        "slug": "gpt-6.4-nova",
                        "display_name": "GPT-6.4-Nova",
                        "visibility": "list",
                        "default_reasoning_level": "high",
                        "supported_reasoning_levels": [{"effort": "high"}, {"effort": "xhigh"}]
                    },
                    {
                        "slug": "hidden-internal-model",
                        "visibility": "hide"
                    }
                ]
            }"#,
        )
        .unwrap();

        let lapis_json = r#"{
            "newAgent": {
                "models": {
                    "claude": ["opus", "claude-fable-5-1[1m]"],
                    "omp": ["custom/deepseek-r2"]
                }
            }
        }"#;

        let statuses = vec![ToolStatusDto {
            id: "agy".into(),
            label: "Antigravity".into(),
            state: "working".into(),
            command: "/opt/homebrew/bin/agy".into(),
            detail: "1.0".into(),
            checked_at_ms: 1,
        }];

        let catalog = build_harness_catalog_from(&statuses, Some(lapis_json), Some(&codex_dir));
        assert_eq!(catalog.len(), 7);
        assert!(catalog[0].installed);
        assert_eq!(catalog[0].modes, vec!["edits", "auto", "full"]);

        let claude = catalog.iter().find(|h| h.id == "claude").unwrap();
        // "opus" maps to canonical claude-opus-5-5 so it should not duplicate; fable-5-1 should merge.
        assert!(claude.models.iter().any(|m| m.id == "claude-fable-5-1[1m]"));
        assert_eq!(
            claude
                .models
                .iter()
                .filter(|m| m.id == "opus" || m.id == "claude-opus-5-5")
                .count(),
            1
        );

        let codex = catalog.iter().find(|h| h.id == "codex").unwrap();
        assert_eq!(codex.models[0].id, "gpt-6.3-astra");
        assert_eq!(codex.models[0].label, "GPT-6.3 Astra");
        assert_eq!(
            codex.models.iter().filter(|m| m.id == "gpt-6.3-astra").count(),
            1
        );
        assert!(codex
            .models
            .iter()
            .any(|m| m.id == "gpt-6.4-nova" && m.label == "GPT-6.4 Nova"));
        assert!(!codex.models.iter().any(|m| m.id == "hidden-internal-model"));
        assert!(codex.models.iter().any(|m| m.id == "global.amazon.ergo-1.0"));

        let omp = catalog.iter().find(|h| h.id == "omp").unwrap();
        assert!(omp.models.iter().any(|m| m.id == "custom/deepseek-r2"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn scans_builtin_project_and_global_slash_commands() {
        let dir = temp_dir("slash");
        let repo = dir.join("repo");
        let sub = repo.join("crates").join("app");
        let outside = dir.join(".claude").join("commands");
        let global_skills = dir.join("global_skills");
        fs::create_dir_all(repo.join(".git")).unwrap();
        fs::create_dir_all(&sub).unwrap();
        fs::create_dir_all(repo.join(".claude").join("commands")).unwrap();
        fs::create_dir_all(repo.join(".agents").join("skills").join("ship-it")).unwrap();
        fs::create_dir_all(&outside).unwrap();
        fs::create_dir_all(global_skills.join("bench-run")).unwrap();

        fs::write(
            repo.join(".claude").join("commands").join("deploy.md"),
            "---\ndescription: Deploy staging build\n---\nRun deploy.\n",
        )
        .unwrap();
        fs::write(
            repo.join(".agents").join("skills").join("ship-it").join("SKILL.md"),
            "# Ship changes safely\n",
        )
        .unwrap();
        // Should NOT be picked up because walk stops at `.git`
        fs::write(outside.join("leak.md"), "# Should not escape git root\n").unwrap();
        fs::write(
            global_skills.join("bench-run").join("SKILL.md"),
            "---\nname: bench\ndescription: Run latency bench\n---\n",
        )
        .unwrap();

        let cmds =
            list_slash_commands_with_dirs("claude", sub.to_str().unwrap(), &[global_skills]);
        assert!(cmds.iter().any(|c| c.name == "/model" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/config" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/resume" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/login" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/deploy" && c.source == "project" && !c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/ship-it" && c.source == "project"));
        assert!(cmds.iter().any(|c| c.name == "/bench" && c.source == "global"));
        assert!(!cmds.iter().any(|c| c.name == "/leak"));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn public_wrappers_are_callable() {
        let _ = list_ssh_hosts();
        let _ = list_slash_commands("agy", ".");
        let statuses = probe_tools(false);
        assert_eq!(statuses.len(), 7);
        let (catalog, _) = list_harness_catalog();
        assert_eq!(catalog.len(), 7);
    }
}
