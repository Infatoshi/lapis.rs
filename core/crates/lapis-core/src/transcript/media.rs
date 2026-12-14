use super::{
    MAX_DISCOVERED_MEDIA, MEDIA_EXTENSIONS, ParseState, ParsedTranscript, TranscriptKind, new_item,
    push_item,
};
use std::env;
use std::path::PathBuf;

pub(super) fn has_media_extension(path: &str) -> bool {
    let lower = path.to_ascii_lowercase();
    MEDIA_EXTENSIONS.iter().any(|ext| lower.ends_with(ext))
}

pub(super) fn resolve_existing_media_path(raw: &str) -> Option<PathBuf> {
    let mut cleaned = raw.trim();
    cleaned = cleaned.trim_matches(|c| matches!(c, '<' | '>' | '"' | '\'' | '`'));
    if let Some(stripped) = cleaned.strip_prefix("file://") {
        cleaned = stripped;
    }
    if let Some(space_idx) = cleaned.find(" \"") {
        cleaned = &cleaned[..space_idx];
    }
    let cleaned = cleaned.trim_end_matches(['.', ',', ';', ':', ')', ']']);
    if cleaned.is_empty() || !has_media_extension(cleaned) {
        return None;
    }
    let path = if let Some(rest) = cleaned.strip_prefix("~/") {
        let home = env::var_os("HOME")?;
        PathBuf::from(home).join(rest)
    } else if cleaned.starts_with('/') {
        PathBuf::from(cleaned)
    } else {
        return None;
    };
    if path.is_file() { Some(path) } else { None }
}

fn extract_media_candidates_from_reply(text: &str) -> Vec<(String, String)> {
    let mut found: Vec<(String, String)> = Vec::new();
    let bytes = text.as_bytes();
    let mut i = 0;

    // 1. Markdown ![alt](target) and [label](target)
    while i < bytes.len() {
        if bytes[i] == b'[' {
            let is_image = i > 0 && bytes[i - 1] == b'!';
            if let Some(close_bracket) = text[i + 1..].find(']') {
                let label_start = i + 1;
                let label_end = label_start + close_bracket;
                let after_bracket = label_end + 1;
                if after_bracket < bytes.len()
                    && bytes[after_bracket] == b'('
                    && let Some(close_paren) = text[after_bracket + 1..].find(')')
                {
                    let target_start = after_bracket + 1;
                    let target_end = target_start + close_paren;
                    let label = text[label_start..label_end].trim();
                    let target = text[target_start..target_end].trim();
                    if is_image || target.starts_with("file://") || has_media_extension(target) {
                        found.push((target.to_string(), label.to_string()));
                    }
                    i = target_end + 1;
                    continue;
                }
            }
        }
        i += 1;
    }

    // 2. Bare /... or ~/... tokens
    for raw_tok in text.split_whitespace() {
        let trimmed = raw_tok.trim_matches(|c: char| {
            matches!(
                c,
                '(' | '[' | '<' | '"' | '\'' | '`' | ')' | ']' | '>' | ',' | ';' | '.'
            )
        });
        let candidate = if let Some(pos) = trimmed.find("~/") {
            &trimmed[pos..]
        } else if let Some(pos) = trimmed.find('/') {
            if pos == 0 || trimmed.as_bytes()[pos - 1] == b':' || trimmed[..pos].ends_with("file:/")
            {
                if let Some(stripped) = trimmed.strip_prefix("file://") {
                    stripped
                } else {
                    &trimmed[pos..]
                }
            } else {
                continue;
            }
        } else {
            continue;
        };
        if has_media_extension(candidate) {
            found.push((candidate.to_string(), String::new()));
        }
    }

    found
}

pub(super) fn emit_discovered_reply_media(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    reply_id: &str,
    reply_text: &str,
    ts: &Option<String>,
    ts_ms: u64,
) {
    if state.discovered_media_count >= MAX_DISCOVERED_MEDIA {
        return;
    }
    let candidates = extract_media_candidates_from_reply(reply_text);
    let mut local_idx = 0usize;
    for (raw_target, caption) in candidates {
        if state.discovered_media_count >= MAX_DISCOVERED_MEDIA {
            break;
        }
        let Some(resolved) = resolve_existing_media_path(&raw_target) else {
            continue;
        };
        let path_str = resolved.to_string_lossy().to_string();
        if !state.seen_media_paths.insert(path_str.clone()) {
            continue;
        }
        let filename = resolved
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("Attachment")
            .to_string();
        let display_caption = if caption.is_empty() {
            filename.clone()
        } else {
            caption
        };
        let mut item = new_item(
            format!("{reply_id}:media:{local_idx}"),
            TranscriptKind::Media,
            filename,
            display_caption,
            ts.clone(),
        );
        item.media_path = Some(path_str);
        push_item(out, state, item, ts_ms);
        state.discovered_media_count += 1;
        local_idx += 1;
    }
}
