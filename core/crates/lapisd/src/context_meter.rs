use lapis_core::transcript::detect_harness_from_path;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::Path;

const TAIL_BYTES: u64 = 64 * 1024;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ContextUsage {
    pub tokens: u64,
    pub window: u64,
}

/// Returns the nominal context window (in tokens) for a model name.
pub fn window_for_model(raw_model: &str, normalized_model: &str) -> u64 {
    let raw_lower = raw_model.to_ascii_lowercase();
    let norm_lower = normalized_model.to_ascii_lowercase();

    // Check explicit 1M overrides and Fable before generic Claude family checks.
    if raw_lower.contains("[1m]")
        || norm_lower.contains("[1m]")
        || raw_lower.contains("fable")
        || norm_lower.contains("fable")
    {
        return 1_000_000;
    }

    if contains_any(
        &raw_lower,
        &norm_lower,
        &["gemini", "neon", "hydrogen", "carbon", "helium"],
    ) {
        return 1_048_576;
    }

    if contains_any(&raw_lower, &norm_lower, &["codex", "astra", "gpt-"])
        || has_token(&raw_lower, "sol")
        || has_token(&norm_lower, "sol")
    {
        return 400_000;
    }

    if contains_any(
        &raw_lower,
        &norm_lower,
        &["claude", "opus", "sonnet", "haiku"],
    ) {
        return 200_000;
    }

    200_000
}

fn contains_any(a: &str, b: &str, needles: &[&str]) -> bool {
    needles.iter().any(|n| a.contains(n) || b.contains(n))
}

fn has_token(text: &str, target: &str) -> bool {
    text.split(|c: char| !c.is_ascii_alphanumeric())
        .any(|tok| tok == target)
}

/// Reads only the last 64 KB of a JSONL transcript (O(1) tail seek) and extracts
/// the latest turn's context token count plus the model's context window.
pub fn measure_transcript_context(path: &Path, harness: &str, model: &str) -> ContextUsage {
    let mut window = window_for_model(model, model);
    if path.as_os_str().is_empty() {
        return ContextUsage { tokens: 0, window };
    }

    let Ok(mut file) = File::open(path) else {
        return ContextUsage { tokens: 0, window };
    };
    let Ok(meta) = file.metadata() else {
        return ContextUsage { tokens: 0, window };
    };
    let file_len = meta.len();
    if file_len == 0 {
        return ContextUsage { tokens: 0, window };
    }

    let start_offset = file_len.saturating_sub(TAIL_BYTES);
    if file.seek(SeekFrom::Start(start_offset)).is_err() {
        return ContextUsage { tokens: 0, window };
    }

    let mut buf = Vec::with_capacity((file_len - start_offset) as usize);
    if file.read_to_end(&mut buf).is_err() {
        return ContextUsage { tokens: 0, window };
    }

    let mut tail = String::from_utf8_lossy(&buf).into_owned();
    if start_offset > 0 {
        if let Some(first_nl) = tail.find('\n') {
            tail.drain(..=first_nl);
        } else {
            return ContextUsage { tokens: 0, window };
        }
    }

    let resolved_harness = if harness.trim().is_empty() {
        detect_harness_from_path(path)
    } else {
        harness.trim()
    };

    let mut tokens = 0u64;
    for line in tail.lines().rev() {
        let trimmed = line.trim();
        if trimmed.is_empty() || !trimmed.starts_with('{') {
            continue;
        }
        let Ok(val) = serde_json::from_str::<Value>(trimmed) else {
            continue;
        };

        if model.trim().is_empty()
            && let Some(rec_model) = extract_record_model(&val)
        {
            window = window_for_model(rec_model, rec_model);
        }

        if let Some(count) = extract_tokens_for_harness(&val, resolved_harness) {
            tokens = count;
            break;
        }
    }

    ContextUsage { tokens, window }
}

fn extract_record_model(val: &Value) -> Option<&str> {
    val.get("model")
        .and_then(Value::as_str)
        .or_else(|| {
            val.get("message")
                .and_then(|m| m.get("model"))
                .and_then(Value::as_str)
        })
        .or_else(|| {
            val.get("payload")
                .and_then(|p| p.get("model"))
                .and_then(Value::as_str)
        })
        .filter(|m| !m.trim().is_empty() && !m.starts_with("MODEL_PLACEHOLDER"))
}

fn extract_tokens_for_harness(val: &Value, harness: &str) -> Option<u64> {
    match harness {
        "agy" => extract_agy_tokens(val),
        "codex" => extract_codex_tokens(val),
        "claude" | "omp" => extract_claude_tokens(val),
        _ => extract_claude_tokens(val)
            .or_else(|| extract_agy_tokens(val))
            .or_else(|| extract_codex_tokens(val)),
    }
}

fn extract_agy_tokens(val: &Value) -> Option<u64> {
    let usage = val.get("usage").unwrap_or(val);
    let input = usage
        .get("input_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let cache_read = usage
        .get("cache_read_tokens")
        .or_else(|| usage.get("cache_read_input_tokens"))
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let output = usage
        .get("output_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let sum = input + cache_read + output;
    (sum > 0).then_some(sum)
}

fn extract_claude_tokens(val: &Value) -> Option<u64> {
    let usage = val
        .get("message")
        .and_then(|m| m.get("usage"))
        .or_else(|| val.get("usage"))?;
    let input = usage
        .get("input_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let cache_create = usage
        .get("cache_creation_input_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let cache_read = usage
        .get("cache_read_input_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let output = usage
        .get("output_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let sum = input + cache_create + cache_read + output;
    (sum > 0).then_some(sum)
}

fn extract_codex_tokens(val: &Value) -> Option<u64> {
    let payload = val.get("payload").unwrap_or(val);
    if let Some(info) = payload.get("info")
        && let Some(last) = info.get("last_token_usage")
        && let Some(t) = sum_codex_usage_obj(last)
    {
        return Some(t);
    }
    if let Some(usage) = val.get("usage").or_else(|| payload.get("usage"))
        && let Some(t) = sum_codex_usage_obj(usage)
    {
        return Some(t);
    }
    sum_codex_usage_obj(payload)
}

fn sum_codex_usage_obj(obj: &Value) -> Option<u64> {
    if let Some(total) = obj.get("total_tokens").and_then(Value::as_u64)
        && total > 0
    {
        return Some(total);
    }
    let input = obj.get("input_tokens").and_then(Value::as_u64).unwrap_or(0);
    let output = obj
        .get("output_tokens")
        .and_then(Value::as_u64)
        .unwrap_or(0);
    let sum = input + output;
    (sum > 0).then_some(sum)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn resolves_windows_for_known_models() {
        assert_eq!(window_for_model("gemini-4-neon-high", "Neon"), 1_048_576);
        assert_eq!(window_for_model("", "Hydrogen"), 1_048_576);
        assert_eq!(window_for_model("claude-fable-5-2", "Fable 5.2"), 1_000_000);
        assert_eq!(
            window_for_model("claude-opus-5-5[1m]", "Opus 5.5"),
            1_000_000
        );
        assert_eq!(window_for_model("gpt-6.2-astra", "Astra"), 400_000);
        assert_eq!(window_for_model("codex-max", "Codex"), 400_000);
        assert_eq!(window_for_model("gpt-6-sol", "Sol"), 400_000);
        assert_eq!(window_for_model("claude-opus-5-5", "Opus 5.5"), 200_000);
        assert_eq!(window_for_model("claude-sonnet-4-5", "Sonnet 4.5"), 200_000);
        assert_eq!(window_for_model("claude-haiku-4-5", "Haiku 4.5"), 200_000);
        assert_eq!(window_for_model("unknown-model", ""), 200_000);
    }

    #[test]
    fn measures_agy_claude_codex_and_seeks_only_tail() {
        let dir = std::env::temp_dir();

        // AGY with > 64KB prefix so tail seek skips old lines cleanly.
        let agy_path = dir.join("lapisd_context_meter_agy.jsonl");
        {
            let mut f = File::create(&agy_path).unwrap();
            let filler = "x".repeat(2048);
            for idx in 0..40 {
                writeln!(
                    f,
                    r#"{{"step_index":{idx},"type":"PLANNER_RESPONSE","input_tokens":10,"cache_read_tokens":20,"output_tokens":5,"content":"{filler}"}}"#
                )
                .unwrap();
            }
            writeln!(
                f,
                r#"{{"step_index":99,"type":"PLANNER_RESPONSE","model":"gemini-4-neon-high","input_tokens":3423,"cache_read_tokens":448361,"output_tokens":828}}"#
            )
            .unwrap();
        }
        let agy_usage = measure_transcript_context(&agy_path, "agy", "gemini-4-neon-high");
        assert_eq!(agy_usage.tokens, 3423 + 448361 + 828);
        assert_eq!(agy_usage.window, 1_048_576);
        let _ = std::fs::remove_file(&agy_path);

        // Claude message.usage
        let claude_path = dir.join("lapisd_context_meter_claude.jsonl");
        {
            let mut f = File::create(&claude_path).unwrap();
            writeln!(
                f,
                r#"{{"type":"assistant","message":{{"model":"claude-opus-5-5","usage":{{"input_tokens":12,"cache_creation_input_tokens":767,"cache_read_input_tokens":154197,"output_tokens":1719}}}}}}"#
            )
            .unwrap();
        }
        let claude_usage = measure_transcript_context(&claude_path, "claude", "claude-opus-5-5");
        assert_eq!(claude_usage.tokens, 12 + 767 + 154197 + 1719);
        assert_eq!(claude_usage.window, 200_000);
        let _ = std::fs::remove_file(&claude_path);

        // Codex token_count event
        let codex_path = dir.join("lapisd_context_meter_codex.jsonl");
        {
            let mut f = File::create(&codex_path).unwrap();
            writeln!(
                f,
                r#"{{"type":"event_msg","payload":{{"type":"token_count","info":{{"last_token_usage":{{"input_tokens":52201,"output_tokens":912,"total_tokens":53113}}}}}}}}"#
            )
            .unwrap();
        }
        let codex_usage = measure_transcript_context(&codex_path, "codex", "gpt-6.2-astra");
        assert_eq!(codex_usage.tokens, 53113);
        assert_eq!(codex_usage.window, 400_000);
        let _ = std::fs::remove_file(&codex_path);
    }
}
