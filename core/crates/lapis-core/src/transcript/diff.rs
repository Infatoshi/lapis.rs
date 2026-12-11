use super::text::truncate_chars;
use super::{DiffMetrics, MAX_DIFF_PREVIEW_LINES};
use serde_json::Value;


pub(super) fn looks_like_unified_diff(text: &str) -> bool {
    text.contains("diff --git ")
        || text.starts_with("@@ ")
        || text.contains("\n@@ ")
        || text.contains("*** Begin Patch")
        || text.contains("*** Update File:")
        || (text.contains("--- ") && text.contains("\n+++ "))
}

pub(super) fn parse_unified_diff_text(text: &str) -> DiffMetrics {
    let mut metrics = DiffMetrics::default();
    let mut preview_lines: Vec<String> = Vec::new();
    let mut in_diff = false;

    for line in text.lines() {
        let is_header = line.starts_with("diff --git ")
            || line.starts_with("@@ ")
            || line.starts_with("--- ")
            || line.starts_with("+++ ")
            || line.starts_with("*** Begin Patch")
            || line.starts_with("*** Update File:")
            || line.starts_with("*** Add File:")
            || line.starts_with("*** Delete File:");
        if is_header {
            in_diff = true;
        }
        if !in_diff {
            continue;
        }
        if line.starts_with("*** End Patch") {
            if preview_lines.len() < MAX_DIFF_PREVIEW_LINES {
                preview_lines.push(line.to_string());
            }
            break;
        }

        let is_meta = is_header
            || line.starts_with("index ")
            || line.starts_with("new file mode")
            || line.starts_with("deleted file mode")
            || line.starts_with("*** End of File")
            || line.starts_with("\\ No newline");

        if !is_meta {
            if line.starts_with('+') {
                metrics.added_lines += 1;
            } else if line.starts_with('-') {
                metrics.removed_lines += 1;
            }
        }

        if preview_lines.len() < MAX_DIFF_PREVIEW_LINES {
            preview_lines.push(truncate_chars(line, 200));
        }
    }

    metrics.diff_preview = preview_lines.join("\n");
    metrics
}

pub(super) fn diff_old_new_pair(old: &str, new: &str) -> DiffMetrics {
    let old_lines: Vec<&str> = if old.is_empty() {
        Vec::new()
    } else {
        old.lines().collect()
    };
    let new_lines: Vec<&str> = if new.is_empty() {
        Vec::new()
    } else {
        new.lines().collect()
    };

    if old_lines.is_empty() && new_lines.is_empty() {
        return DiffMetrics::default();
    }

    if old_lines.len() * new_lines.len() > 250_000 {
        let mut preview = Vec::new();
        for l in old_lines.iter().take(MAX_DIFF_PREVIEW_LINES / 2) {
            preview.push(format!("-{}", truncate_chars(l, 198)));
        }
        for l in new_lines
            .iter()
            .take(MAX_DIFF_PREVIEW_LINES.saturating_sub(preview.len()))
        {
            preview.push(format!("+{}", truncate_chars(l, 198)));
        }
        return DiffMetrics {
            added_lines: new_lines.len() as u32,
            removed_lines: old_lines.len() as u32,
            diff_preview: preview.join("\n"),
        };
    }

    // Standard LCS DP table over lines for accurate added/removed counts and unified preview.
    let m = old_lines.len();
    let n = new_lines.len();
    let stride = n + 1;
    let mut dp = vec![0u32; (m + 1) * stride];
    for i in (0..m).rev() {
        for j in (0..n).rev() {
            dp[i * stride + j] = if old_lines[i] == new_lines[j] {
                dp[(i + 1) * stride + (j + 1)] + 1
            } else {
                dp[(i + 1) * stride + j].max(dp[i * stride + (j + 1)])
            };
        }
    }

    let mut i = 0;
    let mut j = 0;
    let mut metrics = DiffMetrics::default();
    let mut preview: Vec<String> = Vec::new();

    while i < m && j < n {
        if old_lines[i] == new_lines[j] {
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!(" {}", truncate_chars(old_lines[i], 198)));
            }
            i += 1;
            j += 1;
        } else if dp[(i + 1) * stride + j] >= dp[i * stride + (j + 1)] {
            metrics.removed_lines += 1;
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!("-{}", truncate_chars(old_lines[i], 198)));
            }
            i += 1;
        } else {
            metrics.added_lines += 1;
            if preview.len() < MAX_DIFF_PREVIEW_LINES {
                preview.push(format!("+{}", truncate_chars(new_lines[j], 198)));
            }
            j += 1;
        }
    }
    while i < m {
        metrics.removed_lines += 1;
        if preview.len() < MAX_DIFF_PREVIEW_LINES {
            preview.push(format!("-{}", truncate_chars(old_lines[i], 198)));
        }
        i += 1;
    }
    while j < n {
        metrics.added_lines += 1;
        if preview.len() < MAX_DIFF_PREVIEW_LINES {
            preview.push(format!("+{}", truncate_chars(new_lines[j], 198)));
        }
        j += 1;
    }

    metrics.diff_preview = preview.join("\n");
    metrics
}

fn merge_diff_metrics(into: &mut DiffMetrics, part: DiffMetrics) {
    into.added_lines += part.added_lines;
    into.removed_lines += part.removed_lines;
    if !part.diff_preview.is_empty() {
        let mut lines: Vec<String> = if into.diff_preview.is_empty() {
            Vec::new()
        } else {
            into.diff_preview.lines().map(String::from).collect()
        };
        for l in part.diff_preview.lines() {
            if lines.len() >= MAX_DIFF_PREVIEW_LINES {
                break;
            }
            lines.push(l.to_string());
        }
        into.diff_preview = lines.join("\n");
    }
}

fn extract_edit_pair(obj: &serde_json::Map<String, Value>) -> Option<(&str, &str)> {
    for (old_k, new_k) in [
        ("Target", "Replacement"),
        ("TargetContent", "ReplacementContent"),
        ("old_string", "new_string"),
        ("oldString", "newString"),
        ("old_text", "new_text"),
        ("oldText", "newText"),
    ] {
        let old = obj.get(old_k).and_then(Value::as_str);
        let new = obj.get(new_k).and_then(Value::as_str);
        if old.is_some() || new.is_some() {
            return Some((old.unwrap_or(""), new.unwrap_or("")));
        }
    }
    None
}

fn is_write_tool_name(name: &str) -> bool {
    matches!(
        name.to_ascii_lowercase().as_str(),
        "write_file" | "write" | "write_to_file" | "create_file"
    )
}

pub(super) fn extract_diff_from_tool(
    tool_name: &str,
    args: Option<&Value>,
    raw_input: Option<&Value>,
) -> DiffMetrics {
    if let Some(raw_str) = raw_input.and_then(Value::as_str)
        && looks_like_unified_diff(raw_str)
    {
        return parse_unified_diff_text(raw_str);
    }

    let Some(obj) = args.and_then(Value::as_object) else {
        return DiffMetrics::default();
    };

    for key in ["diff", "patch", "unified_diff", "input"] {
        if let Some(s) = obj.get(key).and_then(Value::as_str)
            && looks_like_unified_diff(s)
        {
            return parse_unified_diff_text(s);
        }
    }

    if let Some((old, new)) = extract_edit_pair(obj) {
        return diff_old_new_pair(old, new);
    }

    let mut combined = DiffMetrics::default();
    for arr_key in ["edits", "ReplacementChunks", "chunks"] {
        if let Some(arr) = obj.get(arr_key).and_then(Value::as_array) {
            for entry in arr {
                if let Some(eobj) = entry.as_object()
                    && let Some((old, new)) = extract_edit_pair(eobj)
                {
                    merge_diff_metrics(&mut combined, diff_old_new_pair(old, new));
                }
            }
        }
    }
    if combined.added_lines > 0 || combined.removed_lines > 0 || !combined.diff_preview.is_empty() {
        return combined;
    }

    if is_write_tool_name(tool_name) {
        for key in ["CodeContent", "content", "Content", "text"] {
            if let Some(content) = obj.get(key).and_then(Value::as_str)
                && !content.is_empty()
            {
                return diff_old_new_pair("", content);
            }
        }
    }

    DiffMetrics::default()
}
