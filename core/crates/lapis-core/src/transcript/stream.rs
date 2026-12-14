//! Extracts actively streaming assistant reply tokens from a live CLI PTY screen
//! across harnesses (`agy`, `codex`, `claude`, `omp`, and generic TUIs).

fn is_rule_line(line: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return false;
    }
    let mut rule_chars = 0usize;
    let mut other_chars = 0usize;
    for ch in trimmed.chars() {
        if matches!(ch, '─' | '━' | '═' | '╌' | '┄' | '-') {
            rule_chars += 1;
        } else if !ch.is_whitespace() {
            other_chars += 1;
        }
    }
    rule_chars >= 16 && other_chars == 0
}

fn is_compaction_banner(line: &str) -> bool {
    let trimmed = line.trim();
    trimmed.contains("Conversation compacted") && trimmed.contains('─')
}

fn is_braille_spinner(ch: char) -> bool {
    ('\u{2800}'..='\u{28ff}').contains(&ch)
}

fn is_spinner_or_status_line(line: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return false;
    }
    if let Some(first) = trimmed.chars().next()
        && is_braille_spinner(first)
    {
        return true;
    }
    if trimmed.starts_with("▸ ") && trimmed.contains("alt+m") {
        return true;
    }
    if trimmed.contains(" in |") && trimmed.contains(" out") {
        return true;
    }
    if trimmed.starts_with("Worked for ") {
        return true;
    }
    let lower = trimmed.to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "thinking..." | "running command..." | "working..." | "generating..."
    ) {
        return true;
    }
    if trimmed.starts_with(['✳', '✶', '✢', '✻', '✽', '◐', '◓', '◑', '◒'])
        && (lower.contains("esc to interrupt")
            || lower.contains("thinking")
            || lower.contains("tokens")
            || lower.ends_with("…")
            || lower.ends_with("..."))
    {
        return true;
    }
    false
}

fn is_footer_line(line: &str) -> bool {
    let lower = line.trim().to_ascii_lowercase();
    lower.contains("? for shortcuts")
        || lower.contains("esc to cancel")
        || lower.contains("esc to interrupt")
        || lower.contains("press up to edit")
        || lower.contains("← for agents")
        || lower.contains("shift+tab to cycle")
        || lower.contains("bypass permissions")
        || lower.contains("context left")
}

fn is_prompt_echo_line(line: &str) -> bool {
    let leading_spaces = line.bytes().take_while(|&b| b == b' ').count();
    if leading_spaces > 1 {
        return false;
    }
    let trimmed = line.trim_start();
    trimmed == ">"
        || trimmed == "❯"
        || trimmed == "›"
        || trimmed.starts_with("> ")
        || trimmed.starts_with("❯ ")
        || trimmed.starts_with("› ")
}

fn is_codex_tool_bullet(trimmed: &str) -> bool {
    let Some(rest) = trimmed.strip_prefix("• ") else {
        return false;
    };
    const VERBS: &[&str] = &[
        "Ran ",
        "Running ",
        "Edited ",
        "Editing ",
        "Read ",
        "Reading ",
        "Explored",
        "Exploring",
        "Called ",
        "Calling ",
        "Waited",
        "Waiting",
        "Updated ",
        "Created ",
        "Deleted ",
        "Searched ",
        "Searching ",
        "Working ",
        "Working(",
        "Thinking",
    ];
    VERBS.iter().any(|v| rest.starts_with(v))
}

fn is_claude_tool_call(trimmed: &str) -> bool {
    let Some(rest) = trimmed.strip_prefix("⏺ ") else {
        return false;
    };
    let head = rest.split_whitespace().next().unwrap_or("");
    if let Some(paren) = head.find('(') {
        let name = &head[..paren];
        !name.is_empty()
            && name
                .chars()
                .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
    } else {
        false
    }
}

fn is_tool_boundary_line(line: &str, harness: &str) -> bool {
    let trimmed = line.trim();
    if trimmed.is_empty() {
        return false;
    }
    let body = trimmed
        .strip_prefix("• ")
        .or_else(|| trimmed.strip_prefix("⏺ "))
        .unwrap_or(trimmed);
    if trimmed.contains("(ctrl+o to expand)")
        || trimmed.starts_with(['⎿', '└', '├', '│'])
        || trimmed.starts_with("● ")
        || trimmed.starts_with("○ ")
        || trimmed.starts_with("◦ ")
        || trimmed.starts_with("✓ ")
        || trimmed.starts_with("✗ ")
        || (body.starts_with("::") && body.contains('{') && body.ends_with('}'))
    {
        return true;
    }
    if harness == "codex" && is_codex_tool_bullet(trimmed) {
        return true;
    }
    if harness == "claude" && is_claude_tool_call(trimmed) {
        return true;
    }
    false
}

fn strip_bottom_chrome<'a>(lines: &'a [&'a str], harness: &str) -> &'a [&'a str] {
    let mut end = lines.len();
    while end > 0 && lines[end - 1].trim().is_empty() {
        end -= 1;
    }
    if end == 0 {
        return &[];
    }

    let search_start = end.saturating_sub(12);

    if harness == "codex" {
        // Codex bottom chrome starts at the `› ...` input prompt line (with a rule
        // immediately above it in v0.177+) above status footers.
        for i in (search_start..end).rev() {
            let t = lines[i].trim_start();
            if t == "›" || t.starts_with("› ") || t == "❯" || t.starts_with("❯ ") {
                end = i;
                break;
            }
        }
        while end > 0 && (lines[end - 1].trim().is_empty() || is_rule_line(lines[end - 1])) {
            end -= 1;
        }
    } else {
        // agy / claude / omp enclose the input prompt between two horizontal rules.
        let mut rule_indices: Vec<usize> = Vec::new();
        for (i, line) in lines.iter().enumerate().take(end).skip(search_start) {
            if is_rule_line(line) {
                rule_indices.push(i);
            }
        }
        if rule_indices.len() >= 2 {
            // Take the top rule of the bottom prompt box.
            let bottom_rule = rule_indices[rule_indices.len() - 1];
            let top_rule = rule_indices[rule_indices.len() - 2];
            if bottom_rule > top_rule && bottom_rule - top_rule <= 6 {
                end = top_rule;
            } else {
                end = bottom_rule;
            }
        } else if let Some(&only_rule) = rule_indices.last() {
            let below_has_chrome = lines[only_rule + 1..end]
                .iter()
                .any(|l| is_prompt_echo_line(l) || is_footer_line(l));
            if below_has_chrome {
                end = only_rule;
            }
        } else {
            // Fallback: strip footer / bare input prompt lines from the bottom.
            while end > search_start
                && (lines[end - 1].trim().is_empty()
                    || is_footer_line(lines[end - 1])
                    || is_prompt_echo_line(lines[end - 1]))
            {
                end -= 1;
            }
        }
    }

    // Peel trailing blank lines, spinners, queued prompts, and status counters above the input box.
    while end > 0 {
        let line = lines[end - 1];
        if line.trim().is_empty()
            || is_spinner_or_status_line(line)
            || is_footer_line(line)
            || (harness == "codex" && is_rule_line(line))
        {
            end -= 1;
        } else {
            break;
        }
    }

    &lines[..end]
}

fn unwrap_cli_markdown(raw_lines: &[&str], harness: &str) -> String {
    // Track whether each line was deeply indented in the raw CLI output (e.g.
    // Agy/Codex/Claude render code blocks indented by 4+ spaces without fences).
    let mut cleaned: Vec<(String, bool)> = Vec::with_capacity(raw_lines.len());
    for (idx, &raw) in raw_lines.iter().enumerate() {
        let trimmed_end = raw.trim_end();
        if trimmed_end.trim().is_empty() {
            cleaned.push((String::new(), false));
            continue;
        }
        let raw_indent = trimmed_end.bytes().take_while(|&b| b == b' ').count();
        let mut s = trimmed_end;
        if idx == 0 {
            if harness == "codex" {
                s = s.trim_start().strip_prefix("• ").unwrap_or(s);
            } else if harness == "claude" {
                s = s.trim_start().strip_prefix("⏺ ").unwrap_or(s);
            }
        }
        if let Some(unindented) = s.strip_prefix("  ") {
            s = unindented;
        } else if idx == 0 {
            s = s.trim_start();
        }
        let indented_code = raw_indent >= 4;
        cleaned.push((s.to_string(), indented_code));
    }

    // Join soft-wrapped prose lines while keeping markdown structure and indented code intact.
    let mut out = String::new();
    let mut in_fence = false;
    let mut prev_was_prose = false;

    for (line, indented_code) in cleaned {
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            if !out.is_empty() {
                out.push('\n');
            }
            out.push_str(&line);
            in_fence = !in_fence;
            prev_was_prose = false;
            continue;
        }
        if in_fence {
            out.push('\n');
            out.push_str(&line);
            continue;
        }
        if trimmed.is_empty() {
            if !out.is_empty() && !out.ends_with("\n\n") {
                out.push_str("\n\n");
            }
            prev_was_prose = false;
            continue;
        }

        let is_structured = indented_code
            || trimmed.starts_with('#')
            || trimmed.starts_with("- ")
            || trimmed.starts_with("* ")
            || trimmed.starts_with("• ")
            || trimmed.starts_with("> ")
            || trimmed.starts_with('|')
            || (trimmed.chars().next().is_some_and(|c| c.is_ascii_digit())
                && trimmed
                    .trim_start_matches(|c: char| c.is_ascii_digit())
                    .starts_with(". "));

        // Normalize CLI bullet glyph `• ` into markdown `- ` so Rune renders clean bullets.
        let normalized_line = if let Some(rest) = trimmed.strip_prefix("• ") {
            let indent = &line[..line.len() - trimmed.len()];
            format!("{indent}- {rest}")
        } else {
            line
        };

        if out.is_empty() || out.ends_with("\n\n") {
            out.push_str(&normalized_line);
        } else if prev_was_prose && !is_structured {
            out.push(' ');
            out.push_str(normalized_line.trim_start());
        } else {
            out.push('\n');
            out.push_str(&normalized_line);
        }
        prev_was_prose = !is_structured;
    }

    out.trim().to_string()
}

fn normalize_ws(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Extracts the currently streaming assistant prose from a live PTY screen capture,
/// returning an empty string when the agent is only thinking, running tools, or showing
/// an already-committed reply from an earlier turn.
pub fn extract_live_stream_reply(
    screen: &str,
    harness: &str,
    last_prompt: &str,
    last_reply: &str,
) -> String {
    if screen.trim().is_empty() {
        return String::new();
    }
    let lines: Vec<&str> = screen.lines().collect();
    let body = strip_bottom_chrome(&lines, harness);
    if body.is_empty() {
        return String::new();
    }

    // If the very last visible content above the input box is a tool call, spinner, or prompt echo,
    // the assistant has not started streaming reply prose yet.
    let tail = body[body.len() - 1];
    if is_tool_boundary_line(tail, harness)
        || is_prompt_echo_line(tail)
        || is_rule_line(tail)
        || is_compaction_banner(tail)
        || is_spinner_or_status_line(tail)
    {
        return String::new();
    }

    // Scan upward to find the start of the active streaming assistant block.
    let mut start = 0usize;
    let mut found_boundary = false;
    for i in (0..body.len()).rev() {
        let line = body[i];
        let trimmed = line.trim();
        if is_rule_line(line)
            || is_compaction_banner(line)
            || is_prompt_echo_line(line)
            || is_tool_boundary_line(line, harness)
            || is_spinner_or_status_line(line)
        {
            start = i + 1;
            found_boundary = true;
            break;
        }
        if harness == "codex" && trimmed.starts_with("• ") && !is_codex_tool_bullet(trimmed) {
            start = i;
            found_boundary = true;
            break;
        }
        if harness == "claude" && trimmed.starts_with("⏺ ") && !is_claude_tool_call(trimmed) {
            start = i;
            found_boundary = true;
            break;
        }
    }

    // If we hit a prompt echo right above, skip continuation lines of a multi-line user prompt
    // (which sit immediately after `> ...` with 2-space indent before any blank line).
    if found_boundary && start > 0 && is_prompt_echo_line(body[start - 1]) {
        while start < body.len() && !body[start].trim().is_empty() {
            start += 1;
        }
    }

    while start < body.len() && body[start].trim().is_empty() {
        start += 1;
    }
    if start >= body.len() {
        return String::new();
    }
    // Codex assistant replies always begin with `• `; never scrape startup banners.
    if harness == "codex" && (!found_boundary || !body[start].trim_start().starts_with("• ")) {
        return String::new();
    }

    let candidate = unwrap_cli_markdown(&body[start..], harness);
    if candidate.is_empty() {
        return String::new();
    }
    let lower_cand = candidate.to_ascii_lowercase();
    if candidate.contains("▀▀▀▀")
        || candidate.contains("▄▀▀")
        || lower_cand.contains("openai codex")
        || lower_cand.contains("permissions: yolo")
        || lower_cand.contains("google ai ultra")
        || lower_cand.starts_with("tip: use the desktop app")
    {
        return String::new();
    }

    let norm_cand = normalize_ws(&candidate);
    if !last_prompt.trim().is_empty() {
        let norm_prompt = normalize_ws(last_prompt);
        if norm_cand == norm_prompt || (norm_cand.len() >= 12 && norm_prompt.contains(&norm_cand)) {
            return String::new();
        }
    }

    if !last_reply.trim().is_empty() {
        let norm_last = normalize_ws(last_reply);
        if norm_last == norm_cand || norm_last.contains(&norm_cand) {
            return String::new();
        }
        let probe_len = norm_cand.len().min(norm_last.len()).min(80);
        if probe_len >= 24 {
            // Check prefix/suffix overlap to avoid echoing the tail of a previously committed reply.
            let cand_prefix = &norm_cand[..norm_cand.floor_char_boundary(probe_len)];
            let last_prefix = &norm_last[..norm_last.floor_char_boundary(probe_len)];
            if cand_prefix == last_prefix || norm_last.ends_with(cand_prefix) {
                return String::new();
            }
            let cand_tail_start = norm_cand.ceil_char_boundary(norm_cand.len() - probe_len);
            let cand_tail = &norm_cand[cand_tail_start..];
            if norm_last.ends_with(cand_tail) {
                return String::new();
            }
        }
    }

    candidate
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_agy_streaming_reply_and_ignores_tool_spinners() {
        let thinking_screen = "\
────────────────────────────────────────────────────────────
> just like the cli, i want to see tokens streaming
  across the screen

11.5k in | 2.0k out | 1.6k thinking
○ Bash(cargo test) (ctrl+o to expand)
⡿  Running command...
────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────
esc to cancel                           auto · Gemini 4 Neon";

        assert_eq!(
            extract_live_stream_reply(
                thinking_screen,
                "agy",
                "just like the cli, i want to see tokens streaming across the screen",
                ""
            ),
            ""
        );

        let streaming_screen = "\
────────────────────────────────────────────────────────────
> explain how kv cache works

11.5k in | 2.0k out | 1.6k thinking
● Read(cache.rs) (ctrl+o to expand)

  KV caching stores the key and value projections for prior
  tokens so autoregressive decoding avoids recomputing them.

  • Prefill computes K and V across the prompt once.
  • Decode appends one token per step.
────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────
esc to cancel                           auto · Gemini 4 Neon";

        let got = extract_live_stream_reply(
            streaming_screen,
            "agy",
            "explain how kv cache works",
            "Previous turn reply that should not match.",
        );
        assert!(got.contains("KV caching stores the key and value projections for prior tokens"));
        assert!(got.contains("- Prefill computes K and V across the prompt once."));
        assert!(got.contains("- Decode appends one token per step."));
    }

    #[test]
    fn extracts_codex_and_claude_streaming_and_dedups_previous_reply() {
        let codex_screen = "\
• Ran cargo test
  └ 127 passed

• Streaming tokens directly from the live PTY keeps every
  harness responsive without waiting for jsonl flush.

› Ask Codex to do anything

  GPT-6.3-Astra high · ~/dev/lapis.rs
  ← for agents · ? for shortcuts";

        let got = extract_live_stream_reply(codex_screen, "codex", "make it stream", "");
        assert_eq!(
            got,
            "Streaming tokens directly from the live PTY keeps every harness responsive without waiting for jsonl flush."
        );

        // Once committed into last_reply, live stream suppresses duplicates.
        assert_eq!(
            extract_live_stream_reply(codex_screen, "codex", "make it stream", &got),
            ""
        );

        let claude_screen = "\
⏺ Read(src/main.rs)
  ⎿ 42 lines

⏺ Here is the live streaming answer from Claude as tokens
  arrive on the screen.
────────────────────────────────────────────────────────────
❯
────────────────────────────────────────────────────────────
? for shortcuts";

        let got_claude = extract_live_stream_reply(claude_screen, "claude", "hi", "");
        assert_eq!(
            got_claude,
            "Here is the live streaming answer from Claude as tokens arrive on the screen."
        );
    }

    #[test]
    fn codex_v0177_ruled_input_box_banner_suppression_and_short_reply() {
        let banner_only = "\
  >_ OpenAI Codex (v0.177.4)
     ~
  permissions: YOLO mode

  Tip: Use the desktop app. Run codex app to open it.

› reply with just 42

• Working (0s • esc to interrupt)

────────────────────────────────────────────────────────────────────────
› Ask Codex to do anything
────────────────────────────────────────────────────────────────────────
  GPT-6.3-Astra low fast · ~";

        assert_eq!(
            extract_live_stream_reply(banner_only, "codex", "reply with just 42", ""),
            ""
        );

        let streaming_short = "\
› reply with just 42

• 42

────────────────────────────────────────────────────────────────────────
› Ask Codex to do anything
────────────────────────────────────────────────────────────────────────
  GPT-6.3-Astra low fast · ~";

        assert_eq!(
            extract_live_stream_reply(streaming_short, "codex", "reply with just 42", ""),
            "42"
        );
    }

    #[test]
    fn preserves_indented_cli_code_lines_and_ignores_codex_directives() {
        let agy_code_screen = "\
────────────────────────────────────────────────────────────
> show python socket

  A TCP handshake connects client and server.

    import socket
    with socket.create_connection((\"example.com\", 80)) as s:
        print(s.recv(16))
────────────────────────────────────────────────────────────
>
────────────────────────────────────────────────────────────
esc to cancel                           auto · Gemini 4 Neon";

        let got = extract_live_stream_reply(agy_code_screen, "agy", "show python socket", "");
        assert!(
            got.contains("import socket\n  with socket.create_connection"),
            "got: {got:?}"
        );
        assert!(got.contains("print(s.recv(16))"), "got: {got:?}");

        let directive_screen = "\
• ::browser-complete{title=\"Encountered ChatGPT sidebar access restriction\"}
────────────────────────────────────────────────────────────
› Ask Codex to do anything";
        assert_eq!(
            extract_live_stream_reply(directive_screen, "codex", "check browser", ""),
            ""
        );
    }
}
