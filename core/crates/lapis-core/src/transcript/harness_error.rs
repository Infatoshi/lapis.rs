use super::text::truncate_chars;
use super::{MAX_TERMINAL_ERROR_CHARS, MAX_TERMINAL_ERROR_LINES};


fn is_prompt_marker_line(trimmed_start: &str) -> bool {
    trimmed_start.starts_with('❯')
        || trimmed_start.starts_with('›')
        || trimmed_start == ">"
        || trimmed_start.starts_with("> ")
}

fn is_spinner_or_working_line(line: &str) -> bool {
    if line.chars().any(|c| ('\u{2800}'..='\u{28FF}').contains(&c)) {
        return true;
    }
    let lower = line.to_ascii_lowercase();
    lower.contains("esc to interrupt")
        || lower.contains("ctrl+c to interrupt")
        || lower.contains("ctrl+c to cancel")
}

fn contains_unexpected_http_status(lower: &str) -> bool {
    let prefix = "unexpected status ";
    let mut rest = lower;
    while let Some(pos) = rest.find(prefix) {
        let after = &rest[pos + prefix.len()..];
        let bytes = after.as_bytes();
        if bytes.len() >= 3
            && (bytes[0] == b'4' || bytes[0] == b'5')
            && bytes[1].is_ascii_digit()
            && bytes[2].is_ascii_digit()
        {
            return true;
        }
        rest = after;
    }
    false
}

fn is_error_line(line: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return false;
    }
    let lower = trimmed.to_ascii_lowercase();

    if lower.contains("api error")
        || lower.contains("rate limit")
        || lower.contains("stream error")
        || lower.contains("resource_exhausted")
        || contains_unexpected_http_status(&lower)
    {
        return true;
    }

    if trimmed.contains("UNAVAILABLE") {
        return true;
    }

    if trimmed.starts_with("Error:")
        || trimmed.starts_with("ERROR:")
        || trimmed.starts_with("Fatal:")
        || trimmed.starts_with("✖ Error:")
        || trimmed.starts_with("✗ Error:")
        || trimmed.starts_with("● Error:")
        || trimmed.starts_with("⎿  Error:")
        || trimmed.starts_with("⎿ Error:")
    {
        return true;
    }

    if trimmed.contains('⚠') {
        return [
            "error",
            "failed",
            "rate limit",
            "limit",
            "quota",
            "exhausted",
            "unavailable",
            "timeout",
            "timed out",
            "overloaded",
            "denied",
            "unexpected status",
            "429",
            "500",
            "502",
            "503",
            "504",
            "529",
        ]
        .iter()
        .any(|kw| lower.contains(kw));
    }

    false
}

/// Scans lines after the last prompt marker (`❯`, `›`, `> `) for terminal-only
/// API/CLI errors, ignoring if an active spinner/working footer is present.
/// Returns up to 3 lines / 400 chars or an empty string.
pub fn detect_terminal_error(screen_plain: &str) -> String {
    let normalized = screen_plain.replace("\r\n", "\n");
    let lines: Vec<&str> = normalized.lines().map(str::trim_end).collect();
    if lines.is_empty() {
        return String::new();
    }

    let last_prompt_idx = lines
        .iter()
        .rposition(|l| is_prompt_marker_line(l.trim_start()));
    let start_idx = last_prompt_idx.map(|i| i + 1).unwrap_or(0);
    if start_idx >= lines.len() {
        return String::new();
    }

    let tail = &lines[start_idx..];

    // Ignore if a spinner or working footer is active near the bottom of the screen.
    if tail
        .iter()
        .rev()
        .filter(|l| !l.trim().is_empty())
        .take(6)
        .any(|l| is_spinner_or_working_line(l))
    {
        return String::new();
    }

    let Some(err_pos) = tail.iter().position(|l| is_error_line(l)) else {
        return String::new();
    };

    let mut collected: Vec<&str> = Vec::new();
    for line in &tail[err_pos..] {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            if !collected.is_empty() {
                break;
            }
            continue;
        }
        if is_prompt_marker_line(trimmed)
            || trimmed.chars().all(|c| c == '─' || c == '━' || c == '-')
        {
            break;
        }
        collected.push(trimmed);
        if collected.len() >= MAX_TERMINAL_ERROR_LINES {
            break;
        }
    }

    let joined = collected.join("\n");
    truncate_chars(&joined, MAX_TERMINAL_ERROR_CHARS)
}
