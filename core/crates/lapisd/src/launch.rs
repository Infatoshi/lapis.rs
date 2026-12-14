use std::env;
use std::path::PathBuf;

pub(crate) fn resolve_agy_model_id(
    raw_model: &str,
    display_model: &str,
    effort: &str,
) -> Option<String> {
    let raw = raw_model.trim();
    if raw.is_empty() && display_model.is_empty() {
        return None;
    }
    let eff = match effort.trim().to_ascii_lowercase().as_str() {
        "low" => "low",
        "medium" => "medium",
        "high" => "high",
        "xhigh" => "xhigh",
        _ => "",
    };
    let disp_lower = display_model.trim().to_ascii_lowercase();
    let family = if disp_lower.contains("neon") || raw.to_ascii_lowercase().contains("neon") {
        Some(("gemini-4-neon", if eff.is_empty() { "high" } else { eff }))
    } else if disp_lower.contains("hydrogen") || raw.to_ascii_lowercase().contains("hydrogen") {
        Some((
            "gemini-4-hydrogen",
            if eff.is_empty() { "medium" } else { eff },
        ))
    } else if disp_lower.contains("carbon") || raw.to_ascii_lowercase().contains("carbon") {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("gemini-4-carbon", clamped_eff))
    } else if disp_lower.contains("opus 5.5")
        || raw.to_ascii_lowercase().contains("claude-opus-5-5")
    {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("claude-opus-5-5", clamped_eff))
    } else if disp_lower.contains("sonnet 5.5")
        || raw.to_ascii_lowercase().contains("claude-sonnet-5-5")
    {
        let clamped_eff = if eff == "xhigh" || eff.is_empty() {
            "high"
        } else {
            eff
        };
        Some(("claude-sonnet-5-5", clamped_eff))
    } else {
        None
    };

    if let Some((prefix, suffix)) = family {
        return Some(format!("{prefix}-{suffix}"));
    }
    if !raw.is_empty() {
        Some(raw.to_string())
    } else {
        None
    }
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn build_harness_launch(
    harness: &str,
    program_override: Option<String>,
    args_override: Option<Vec<String>>,
    model: Option<&str>,
    effort: Option<&str>,
    mode: Option<&str>,
    resume_id: Option<&str>,
    session_id: Option<&str>,
) -> (String, Vec<String>) {
    // Default to full access (bypass permissions), like the C++ app; the web
    // settings page historically wrote "full-access" for the same mode.
    let mode = match mode.filter(|m| !m.is_empty()).unwrap_or("full") {
        "full-access" => "full",
        m => m,
    };
    if let Some(prog) = program_override {
        if let Some(args) = args_override {
            return (prog, args);
        }
        if harness == "shell" {
            return (prog, Vec::new());
        }
    }

    let resolve_bin = |name: &str| -> String {
        if let Some(home) = env::var_os("HOME") {
            let local = PathBuf::from(home).join(".local/bin").join(name);
            if local.exists() {
                return local.to_string_lossy().into_owned();
            }
        }
        name.to_string()
    };

    let mut args = args_override.unwrap_or_default();
    let prog = match harness {
        "agy" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["--model".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                args.extend(["--effort".into(), e.to_string()]);
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--conversation".into(), r.to_string()]);
            }
            // Same flags as the C++ app's mode table.
            match mode {
                "full" => args.push("--dangerously-skip-permissions".into()),
                "auto" => args.extend(["--mode".into(), "auto".into()]),
                "plan" => args.extend(["--mode".into(), "plan".into()]),
                _ => args.extend(["--mode".into(), "accept-edits".into()]),
            }
            resolve_bin("agy")
        }
        "claude" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["--model".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                let eff = if e == "xhigh" { "high" } else { e };
                args.extend(["--effort".into(), eff.to_string()]);
            }
            match mode {
                "auto" => args.extend(["--permission-mode".into(), "auto".into()]),
                "plan" => args.extend(["--permission-mode".into(), "plan".into()]),
                "full" => args.extend(["--permission-mode".into(), "bypassPermissions".into()]),
                _ => args.extend(["--permission-mode".into(), "acceptEdits".into()]),
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--resume".into(), r.to_string()]);
            } else if let Some(sid) = session_id.filter(|s| !s.is_empty()) {
                args.extend(["--session-id".into(), sid.to_string()]);
            }
            resolve_bin("claude")
        }
        "codex" => {
            args.extend([
                "--no-alt-screen".into(),
                "-c".into(),
                "check_for_update_on_startup=false".into(),
            ]);
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["resume".into(), r.to_string()]);
            }
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["-m".into(), m.to_string()]);
            }
            if let Some(e) = effort.filter(|s| !s.is_empty()) {
                args.extend(["-c".into(), format!("model_reasoning_effort={e}")]);
            }
            match mode {
                "full" => args.push("--dangerously-bypass-approvals-and-sandbox".into()),
                "auto" => args.extend([
                    "-a".into(),
                    "never".into(),
                    "-s".into(),
                    "workspace-write".into(),
                ]),
                _ => args.extend([
                    "-a".into(),
                    "on-request".into(),
                    "-s".into(),
                    "workspace-write".into(),
                ]),
            }
            resolve_bin("codex")
        }
        "omp" => {
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.push(format!("--model={m}"));
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                args.extend(["--resume".into(), r.to_string()]);
            }
            resolve_bin("omp")
        }
        "opencode" | "grok" | "kimi" => {
            if harness == "grok" {
                args.push("--fullscreen".into());
            }
            if let Some(m) = model.filter(|s| !s.is_empty()) {
                args.extend(["-m".into(), m.to_string()]);
            }
            if let Some(r) = resume_id.filter(|s| !s.is_empty()) {
                let flag = if harness == "grok" { "-r" } else { "--session" };
                args.extend([flag.into(), r.to_string()]);
            }
            resolve_bin(harness)
        }
        _ => env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_string()),
    };
    (prog, args)
}

pub(crate) fn build_remote_ssh_args(
    host: &str,
    cwd: &str,
    program: &str,
    args: &[String],
) -> Vec<String> {
    let mut remote_cmd = String::new();
    if !cwd.is_empty() {
        remote_cmd.push_str(&format!("cd {} && ", shell_quote(cwd)));
    }
    remote_cmd.push_str(&shell_quote(program));
    for a in args {
        remote_cmd.push(' ');
        remote_cmd.push_str(&shell_quote(a));
    }
    vec![
        "-o".into(),
        "ControlPath=none".into(),
        "-o".into(),
        "ServerAliveInterval=15".into(),
        "-o".into(),
        "ServerAliveCountMax=4".into(),
        "-o".into(),
        "ConnectTimeout=15".into(),
        "-t".into(),
        host.to_string(),
        format!("zsh -lic {}", shell_quote(&remote_cmd)),
    ]
}

pub(crate) fn shell_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}
