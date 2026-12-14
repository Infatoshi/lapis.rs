use super::home_dir;
use lapis_core::SlashCommandDto;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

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
                let fallback = path.file_name().and_then(|n| n.to_str()).unwrap_or("skill");
                if let Some(cmd) = parse_markdown_command(&skill_md, fallback, source)
                    && seen.insert(cmd.name.clone())
                {
                    out.push(cmd);
                }
            } else if !is_skills_root {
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

fn parse_markdown_command(
    path: &Path,
    fallback_name: &str,
    source: &str,
) -> Option<SlashCommandDto> {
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
    use std::env;
    use std::process;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = env::temp_dir().join(format!(
            "lapisd_slash_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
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
            repo.join(".agents")
                .join("skills")
                .join("ship-it")
                .join("SKILL.md"),
            "# Ship changes safely\n",
        )
        .unwrap();
        fs::write(outside.join("leak.md"), "# Should not escape git root\n").unwrap();
        fs::write(
            global_skills.join("bench-run").join("SKILL.md"),
            "---\nname: bench\ndescription: Run latency bench\n---\n",
        )
        .unwrap();

        let cmds = list_slash_commands_with_dirs("claude", sub.to_str().unwrap(), &[global_skills]);
        assert!(cmds.iter().any(|c| c.name == "/model" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/config" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/resume" && c.opens_terminal));
        assert!(cmds.iter().any(|c| c.name == "/login" && c.opens_terminal));
        assert!(
            cmds.iter()
                .any(|c| c.name == "/deploy" && c.source == "project" && !c.opens_terminal)
        );
        assert!(
            cmds.iter()
                .any(|c| c.name == "/ship-it" && c.source == "project")
        );
        assert!(
            cmds.iter()
                .any(|c| c.name == "/bench" && c.source == "global")
        );
        assert!(!cmds.iter().any(|c| c.name == "/leak"));

        let _ = fs::remove_dir_all(&dir);
    }
}
