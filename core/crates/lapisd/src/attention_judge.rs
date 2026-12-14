use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const MAX_EXCERPT_CHARS: usize = 6000;
pub const MENTAL_STATE_MAX_AGE_MS: i64 = 10 * 60 * 1000;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct AttentionVerdict {
    pub needs_me: bool,
    pub reason: String,
}

pub fn sha256_hex(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    let digest = hasher.finalize();
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn now_epoch_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn head_tail_excerpt(text: &str, max_chars: usize) -> String {
    let total = text.chars().count();
    if max_chars == 0 || total <= max_chars {
        return text.to_string();
    }
    let marker = "\n[... truncated ...]\n";
    let marker_len = marker.chars().count();
    if max_chars <= marker_len + 2 {
        return text.chars().skip(total - max_chars).collect();
    }
    let budget = max_chars - marker_len;
    let head_len = (budget * 2) / 5;
    let tail_len = budget - head_len;
    let head: String = text.chars().take(head_len).collect();
    let tail: String = text.chars().skip(total - tail_len).collect();
    format!("{head}{marker}{tail}")
}

pub fn default_mental_state_path() -> PathBuf {
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    home.join(".lapis").join("studio").join("mental_state.json")
}

fn parse_computed_at_ms(val: &Value) -> i64 {
    if let Some(n) = val.as_f64() {
        if n <= 0.0 {
            return 0;
        }
        return if n < 100_000_000_000.0 {
            (n * 1000.0) as i64
        } else {
            n as i64
        };
    }
    if let Some(s) = val.as_str() {
        return parse_rfc3339_utc_ms(s).unwrap_or(0);
    }
    0
}

/// Minimal dependency-free UTC RFC3339/ISO-8601 parser (`YYYY-MM-DDTHH:MM:SS(.fff)?Z`).
fn parse_rfc3339_utc_ms(s: &str) -> Option<i64> {
    let s = s.trim();
    if s.len() < 19 {
        return None;
    }
    let year: i64 = s.get(0..4)?.parse().ok()?;
    let month: i64 = s.get(5..7)?.parse().ok()?;
    let day: i64 = s.get(8..10)?.parse().ok()?;
    let hour: i64 = s.get(11..13)?.parse().ok()?;
    let min: i64 = s.get(14..16)?.parse().ok()?;
    let sec: i64 = s.get(17..19)?.parse().ok()?;
    // Howard Hinnant civil-from-days inverse (UTC)
    let y = if month <= 2 { year - 1 } else { year };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let mp = if month > 2 { month - 3 } else { month + 9 };
    let doy = (153 * mp + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146097 + doe - 719468;
    let secs = days * 86400 + hour * 3600 + min * 60 + sec;
    Some(secs * 1000)
}

fn session_id_matches(a: &str, b: &str) -> bool {
    if a.is_empty() || b.is_empty() {
        return false;
    }
    if a == b {
        return true;
    }
    a.len() >= 8 && b.len() >= 8 && (a.starts_with(b) || b.starts_with(a))
}

/// Reads optional `~/.lapis/studio/mental_state.json`; returns empty string if missing or stale (>10m).
pub fn mental_state_summary(path: &Path, agent_id: &str, now_ms: i64) -> String {
    let Ok(raw) = fs::read_to_string(path) else {
        return String::new();
    };
    let Ok(root) = serde_json::from_str::<Value>(&raw) else {
        return String::new();
    };
    let computed_at = root
        .get("computedAt")
        .map(parse_computed_at_ms)
        .unwrap_or(0);
    let now = if now_ms > 0 { now_ms } else { now_epoch_ms() };
    if computed_at <= 0 || (now - computed_at) > MENTAL_STATE_MAX_AGE_MS {
        return String::new();
    }

    let mut lines =
        vec!["User Mental State & Care Profile (fresh snapshot from studiod):".to_string()];
    let mut global = Vec::new();
    if let Some(fs_str) = root.get("flowState").and_then(Value::as_str)
        && !fs_str.trim().is_empty()
    {
        global.push(format!("flowState={}", fs_str.trim()));
    }
    if let Some(active_id) = root.get("activeSessionId").and_then(Value::as_str)
        && !active_id.trim().is_empty()
    {
        let same = session_id_matches(active_id, agent_id);
        let title = root
            .get("activeSessionTitle")
            .and_then(Value::as_str)
            .unwrap_or(active_id);
        global.push(format!(
            "activeSession={} ({})",
            title,
            if same {
                "this session"
            } else {
                "another session"
            }
        ));
    }
    if let Some(sw) = root.get("switchesLast5m").and_then(Value::as_i64) {
        global.push(format!("switchesLast5m={sw}"));
    }
    if let Some(away) = root.get("awayMinutesLastGap").and_then(Value::as_f64) {
        global.push(format!("awayMinutesLastGap={away:.1}"));
    }
    if !global.is_empty() {
        lines.push(format!("- Global: {}", global.join(", ")));
    }

    if let Some(sessions) = root.get("sessions").and_then(Value::as_array) {
        for s in sessions {
            let sid = s.get("id").and_then(Value::as_str).unwrap_or("");
            if !session_id_matches(sid, agent_id) {
                continue;
            }
            let mut parts = Vec::new();
            if let Some(v) = s.get("careWeight").and_then(Value::as_f64) {
                parts.push(format!("careWeight={v:.2}"));
            }
            if let Some(v) = s.get("loopFreshness").and_then(Value::as_f64) {
                parts.push(format!("loopFreshness={v:.2}"));
            }
            if let Some(v) = s.get("readDepth").and_then(Value::as_f64) {
                parts.push(format!("readDepth={v:.2}"));
            }
            if let Some(v) = s.get("steeringMode").and_then(Value::as_str)
                && !v.trim().is_empty()
            {
                parts.push(format!("steeringMode={}", v.trim()));
            }
            if !parts.is_empty() {
                lines.push(format!("- This session: {}", parts.join(", ")));
            }
            break;
        }
    }

    if lines.len() > 1 {
        format!("{}\n\n", lines.join("\n"))
    } else {
        String::new()
    }
}

pub fn build_judge_prompt(title: &str, status: &str, excerpt: &str, mental_block: &str) -> String {
    let body = head_tail_excerpt(excerpt, MAX_EXCERPT_CHARS);
    format!(
        "You triage a coding agent's finished turn for the person supervising many agents.\n\
Decide whether the agent is now genuinely stalled on that person.\n\n\
needsMe=true ONLY when the agent is genuinely stalled on the person's eyes, ears or hands; \
a taste or design choice; a priority fork; a spend, prod or external-send gate; a concrete \
unanswered question that blocks progress; or a prepared-artifact declarative gate stop where \
the agent drafted an outbound message, PR, post, email, commit, patch, or plan ready for \
review/send/approval and paused awaiting explicit go (even without a question mark).\n\
needsMe=false for rhetorical questions, quoted prompts, \"Want me to...\" fluff, strategic \
roadmap advice or optional future next-step ideas that do not block current work, an agent \
still actively working that is not paused on a gate, or completed work.\n\
If a User Mental State & Care Profile is provided below:\n\
- During flowState=deep_flow on another session, suppress low-care (careWeight < 0.25) \
medium-urgency nudges (answer needsMe=false unless it is a critical spend, prod, destructive, \
or external-send hard gate).\n\
- During flowState=triage or flowState=cold_return, prioritize high-care (careWeight >= 0.50) \
blockers and approval gates.\n\
When unsure, answer needsMe=false.\n\n\
Reply with strict JSON only, no prose and no code fence:\n\
{{\"needsMe\": true|false, \"reason\": \"short phrase\"}}\n\n\
{mental_block}Agent: {title}\nStatus: {status}\nLatest output (head+tail):\n<<<\n{body}\n>>>\n"
    )
}

pub fn parse_verdict(raw: &str) -> Option<AttentionVerdict> {
    let bytes = raw.as_bytes();
    for (i, &b) in bytes.iter().enumerate() {
        if b != b'{' {
            continue;
        }
        let mut depth = 0i32;
        let mut in_str = false;
        let mut esc = false;
        for j in i..bytes.len() {
            let c = bytes[j];
            if in_str {
                if esc {
                    esc = false;
                } else if c == b'\\' {
                    esc = true;
                } else if c == b'"' {
                    in_str = false;
                }
                continue;
            }
            if c == b'"' {
                in_str = true;
            } else if c == b'{' {
                depth += 1;
            } else if c == b'}' {
                depth -= 1;
                if depth == 0 {
                    let slice = &raw[i..=j];
                    if let Ok(obj) = serde_json::from_str::<Value>(slice)
                        && let Some(needs) = obj
                            .get("needsMe")
                            .or_else(|| obj.get("needs_me"))
                            .and_then(Value::as_bool)
                    {
                        let reason = obj
                            .get("reason")
                            .and_then(Value::as_str)
                            .unwrap_or("")
                            .trim()
                            .chars()
                            .take(200)
                            .collect();
                        return Some(AttentionVerdict {
                            needs_me: needs,
                            reason,
                        });
                    }
                    break;
                }
            }
        }
    }
    None
}

pub fn evaluate_live(agent_id: &str, title: &str, status: &str, excerpt: &str) -> AttentionVerdict {
    let mental_path = default_mental_state_path();
    let mental = mental_state_summary(&mental_path, agent_id, now_epoch_ms());
    let prompt = build_judge_prompt(title, status, excerpt, &mental);
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    let local_agy = home.join(".local/bin/agy");
    let program = if local_agy.exists() {
        local_agy.to_string_lossy().into_owned()
    } else {
        "agy".to_string()
    };
    let output = std::process::Command::new(program)
        .args([
            "--model",
            "gemini-4-hydrogen-medium",
            "--sandbox",
            "--disable-slash-commands",
            "-p",
            &prompt,
        ])
        .current_dir(std::env::temp_dir())
        .output();
    match output {
        Ok(out) if out.status.success() => {
            let text = String::from_utf8_lossy(&out.stdout);
            parse_verdict(&text).unwrap_or(AttentionVerdict {
                needs_me: false,
                reason: "judge failed: unreadable answer".into(),
            })
        }
        Ok(out) => AttentionVerdict {
            needs_me: false,
            reason: format!("judge failed: agy exited {:?}", out.status.code()),
        },
        Err(e) => AttentionVerdict {
            needs_me: false,
            reason: format!("judge failed: {e}"),
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn head_tail_preserves_opening_and_closing() {
        let s = format!(
            "OPEN_GATE\n{}\nCLOSE_GATE",
            "x".repeat(MAX_EXCERPT_CHARS + 500)
        );
        let out = head_tail_excerpt(&s, MAX_EXCERPT_CHARS);
        assert!(out.chars().count() <= MAX_EXCERPT_CHARS);
        assert!(out.contains("OPEN_GATE"));
        assert!(out.contains("CLOSE_GATE"));
    }

    #[test]
    fn parses_fenced_and_noisy_verdicts() {
        let v = parse_verdict("```json\n{\"needsMe\": true, \"reason\": \"draft ready\"}\n```")
            .expect("verdict");
        assert!(v.needs_me && v.reason == "draft ready");
    }

    #[test]
    fn mental_state_respects_freshness_and_formats_care_profile() {
        let tmp = std::env::temp_dir().join("lapisd_mental_state_test.json");
        let now = now_epoch_ms();
        let stale = format!(
            r#"{{"computedAt":{},"flowState":"deep_flow","sessions":[{{"id":"a1","careWeight":0.1}}]}}"#,
            now - 11 * 60 * 1000
        );
        fs::write(&tmp, stale).unwrap();
        assert!(mental_state_summary(&tmp, "a1", now).is_empty());

        let fresh = format!(
            r#"{{"computedAt":{},"flowState":"deep_flow","activeSessionId":"other","activeSessionTitle":"kernel","sessions":[{{"id":"a1","careWeight":0.15,"steeringMode":"hands_off"}}]}}"#,
            now - 30_000
        );
        fs::write(&tmp, fresh).unwrap();
        let summary = mental_state_summary(&tmp, "a1", now);
        assert!(summary.contains("flowState=deep_flow"));
        assert!(summary.contains("careWeight=0.15"));
        let _ = fs::remove_file(&tmp);
    }
}
