use crate::attention_judge::{head_tail_excerpt, sha256_hex};
use crate::next_prompt::TabPoolEntry;
use lapis_core::OfferInfo;
use std::env;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

const MAX_TAIL_EXCERPT_CHARS: usize = 4000;
const MAX_OFFER_CHARS: usize = 280;
const POLL_INTERVAL: Duration = Duration::from_millis(25);

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn resolve_cli_binary(cli: &str) -> String {
    let local = home_dir().join(".local").join("bin").join(cli);
    if local.exists() {
        local.to_string_lossy().into_owned()
    } else {
        cli.to_string()
    }
}

pub fn build_prediction_prompt(title: &str, transcript_tail: &str) -> String {
    let excerpt = head_tail_excerpt(transcript_tail, MAX_TAIL_EXCERPT_CHARS);
    format!(
        "You predict the single best next prompt the user would type next to guide this coding agent.\n\
Output ONLY the raw prompt text (1 short sentence, <= 200 chars, no quotes, no markdown fence, no preamble).\n\n\
Session: {title}\n\
Recent transcript:\n<<<\n{excerpt}\n>>>\n"
    )
}

pub fn build_prediction_command(cli_entry: &TabPoolEntry, prompt: &str) -> Option<Command> {
    let cli = if cli_entry.cli.trim().is_empty() {
        "agy"
    } else {
        cli_entry.cli.trim()
    };
    let program = resolve_cli_binary(cli);
    let mut cmd = Command::new(program);
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .current_dir(env::temp_dir());

    match cli {
        "agy" => {
            cmd.args(["--model", &cli_entry.model]);
            if !cli_entry.effort.trim().is_empty() {
                cmd.args(["--effort", cli_entry.effort.trim()]);
            }
            cmd.args([
                "--sandbox",
                "--disable-slash-commands",
                "-p",
                prompt,
            ]);
            Some(cmd)
        }
        "codex" => {
            cmd.args([
                "exec",
                "--skip-git-repo-check",
                "--sandbox",
                "read-only",
                "--model",
                &cli_entry.model,
            ]);
            if !cli_entry.effort.trim().is_empty() {
                cmd.args([
                    "-c",
                    &format!("model_reasoning_effort={}", cli_entry.effort.trim()),
                ]);
            }
            cmd.arg(prompt);
            Some(cmd)
        }
        "claude" => {
            cmd.args(["--model", &cli_entry.model]);
            let eff = match cli_entry.effort.trim() {
                "xhigh" => "high",
                other => other,
            };
            if !eff.is_empty() {
                cmd.args(["--effort", eff]);
            }
            cmd.args([
                "--no-session-persistence",
                "--output-format",
                "text",
                "-p",
                prompt,
            ]);
            Some(cmd)
        }
        _ => None,
    }
}

fn run_command_with_timeout(mut cmd: Command, timeout: Duration) -> Option<String> {
    let mut child = cmd.spawn().ok()?;
    let stdout = child.stdout.take();
    let reader_handle = thread::spawn(move || -> String {
        let Some(mut out) = stdout else {
            return String::new();
        };
        let mut buf = String::new();
        let _ = std::io::Read::read_to_string(&mut out, &mut buf);
        buf
    });

    let deadline = Instant::now() + timeout;
    let status = loop {
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => {
                if Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    break None;
                }
                thread::sleep(POLL_INTERVAL);
            }
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break None;
            }
        }
    };

    let raw_output = reader_handle.join().unwrap_or_default();
    match status {
        Some(st) if st.success() => Some(raw_output),
        _ => None,
    }
}

fn clean_offer_text(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    if s.starts_with("```") {
        s = s
            .lines()
            .skip(1)
            .take_while(|l| !l.trim_start().starts_with("```"))
            .collect::<Vec<_>>()
            .join(" ");
    }
    let trimmed = s
        .trim()
        .trim_matches(|c| c == '"' || c == '\'' || c == '`')
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    trimmed.chars().take(MAX_OFFER_CHARS).collect()
}

pub fn offer_key_for(cli_entry: &TabPoolEntry, title: &str, transcript_tail: &str) -> String {
    let input = format!("{}:{title}:{transcript_tail}", cli_entry.name);
    let hex = sha256_hex(input.as_bytes());
    format!("{}:{}", cli_entry.name, &hex[..16])
}

/// Runs a non-blocking (bounded-timeout, non-hanging) single-shot CLI prediction
/// (`agy` / `codex` / `claude`) and falls back cleanly to `None` on timeout or failure.
pub fn run_next_prompt_prediction(
    cli_entry: &TabPoolEntry,
    title: &str,
    transcript_tail: &str,
) -> Option<OfferInfo> {
    if transcript_tail.trim().is_empty() || cli_entry.model.trim().is_empty() {
        return None;
    }

    let prompt = build_prediction_prompt(title, transcript_tail);
    let cmd = build_prediction_command(cli_entry, &prompt)?;
    let timeout = Duration::from_secs(cli_entry.timeout_seconds.clamp(5, 120));
    let raw = run_command_with_timeout(cmd, timeout)?;
    let text = clean_offer_text(&raw);
    if text.is_empty() {
        return None;
    }

    Some(OfferInfo {
        key: offer_key_for(cli_entry, title, transcript_tail),
        text,
        author: cli_entry.label.clone(),
        seen: false,
    })
}

/// Plays `~/.lapis/sounds/xp-orb.wav` (if present) via a non-blocking `afplay` spawn
/// when an `AttentionJudge` verdict flips `needs_me` to `true`.
pub fn play_attention_chime() {
    let path = home_dir().join(".lapis").join("sounds").join("xp-orb.wav");
    play_attention_chime_at(&path);
}

pub fn play_attention_chime_at(sound_path: &Path) {
    if !sound_path.exists() {
        return;
    }
    let afplay = if Path::new("/usr/bin/afplay").exists() {
        "/usr/bin/afplay"
    } else {
        "afplay"
    };
    if let Ok(mut child) = Command::new(afplay)
        .arg(sound_path)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        // Reap asynchronously so the daemon does not block or accumulate zombies.
        thread::spawn(move || {
            let _ = child.wait();
        });
    }
}

/// Triggers the attention chime strictly on a `false -> true` transition.
pub fn notify_if_needs_me_flipped(was_needs_me: bool, now_needs_me: bool) {
    if !was_needs_me && now_needs_me {
        play_attention_chime();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample_entry(cli: &str) -> TabPoolEntry {
        TabPoolEntry {
            name: "neon".into(),
            cli: cli.into(),
            model: "gemini-4-neon-xhigh".into(),
            effort: "xhigh".into(),
            label: "Gemini 4 Neon · xhigh".into(),
            timeout_seconds: 15,
        }
    }

    #[test]
    fn builds_commands_for_supported_clis_and_rejects_unknown() {
        assert!(build_prediction_command(&sample_entry("agy"), "hi").is_some());
        assert!(build_prediction_command(&sample_entry("codex"), "hi").is_some());
        assert!(build_prediction_command(&sample_entry("claude"), "hi").is_some());
        assert!(build_prediction_command(&sample_entry("unknown-cli"), "hi").is_none());
    }

    #[test]
    fn cleans_offer_text_and_generates_stable_key() {
        assert_eq!(
            clean_offer_text("```text\n\"run cargo test next\"\n```"),
            "run cargo test next"
        );
        let entry = sample_entry("agy");
        let k1 = offer_key_for(&entry, "lapis", "tail");
        let k2 = offer_key_for(&entry, "lapis", "tail");
        assert_eq!(k1, k2);
        assert!(k1.starts_with("neon:"));
        assert!(run_next_prompt_prediction(&entry, "lapis", "   ").is_none());
    }

    #[test]
    fn timeout_kills_slow_subprocess_promptly() {
        let mut cmd = Command::new("/bin/sleep");
        cmd.arg("5")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let start = Instant::now();
        let res = run_command_with_timeout(cmd, Duration::from_millis(80));
        assert!(res.is_none());
        assert!(start.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn missing_chime_file_is_noop() {
        play_attention_chime_at(Path::new("/tmp/nonexistent-lapis-xp-orb-test.wav"));
    }
}
