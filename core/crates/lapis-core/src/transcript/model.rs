use super::ParsedTranscript;

pub fn normalize_model_display(raw_model: &str, explicit_effort: &str) -> (String, String) {
    let trimmed = raw_model.trim();
    if trimmed.is_empty() || trimmed.starts_with("MODEL_PLACEHOLDER") {
        return (String::new(), normalize_effort(explicit_effort));
    }

    let mut effort = normalize_effort(explicit_effort);
    let mut cleaned = trimmed.to_string();

    if let Some(open) = cleaned.rfind('(')
        && cleaned.ends_with(')')
    {
        let inside = &cleaned[open + 1..cleaned.len() - 1];
        let parsed = normalize_effort(inside);
        if !parsed.is_empty() && effort.is_empty() {
            effort = parsed;
        }
        cleaned.truncate(open);
        cleaned = cleaned.trim().to_string();
    }

    if let Some(b_open) = cleaned.find('[') {
        cleaned.truncate(b_open);
        cleaned = cleaned.trim().to_string();
    }

    let mut tokens: Vec<&str> = cleaned
        .split(|c: char| c == '-' || c == '_' || c == '/' || c.is_whitespace())
        .filter(|t| !t.is_empty())
        .collect();

    if tokens.is_empty() {
        return (String::new(), effort);
    }

    if tokens.len() > 1 {
        let last_effort = normalize_effort(tokens[tokens.len() - 1]);
        if !last_effort.is_empty() {
            if effort.is_empty() {
                effort = last_effort;
            }
            tokens.pop();
        }
    }

    if tokens.len() > 1 {
        let first = tokens[0].to_ascii_lowercase();
        if first == "gpt" && is_version_token(tokens[1]) {
            let mut out_parts: Vec<String> = vec![format!("GPT-{}", tokens[1])];
            for tok in &tokens[2..] {
                out_parts.push(capitalize_word(tok));
            }
            return (out_parts.join(" "), effort);
        }
        let is_vendor = matches!(
            first.as_str(),
            "gemini" | "claude" | "gpt" | "openai" | "anthropic" | "google"
        );
        if is_vendor {
            tokens.remove(0);
        }
    }

    if tokens.len() > 1 && is_version_token(tokens[0]) && !is_version_token(tokens[1]) {
        tokens.remove(0);
    }

    let mut out_parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < tokens.len() {
        if i + 1 < tokens.len()
            && tokens[i].chars().all(|c| c.is_ascii_digit())
            && tokens[i + 1].chars().all(|c| c.is_ascii_digit())
        {
            out_parts.push(format!("{}.{}", tokens[i], tokens[i + 1]));
            i += 2;
        } else {
            out_parts.push(capitalize_word(tokens[i]));
            i += 1;
        }
    }

    (out_parts.join(" "), effort)
}

pub fn normalize_effort(raw: &str) -> String {
    let compact: String = raw
        .trim()
        .to_ascii_lowercase()
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-' && *c != '_')
        .collect();
    match compact.as_str() {
        "minimal" => "minimal".into(),
        "low" => "low".into(),
        "med" | "medium" => "medium".into(),
        "high" => "high".into(),
        "xhigh" | "extrahigh" => "xhigh".into(),
        "max" => "max".into(),
        _ => String::new(),
    }
}

fn is_version_token(tok: &str) -> bool {
    !tok.is_empty()
        && tok
            .split('.')
            .all(|p| !p.is_empty() && p.chars().all(|c| c.is_ascii_digit()))
}

fn capitalize_word(w: &str) -> String {
    let mut chars = w.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
        None => String::new(),
    }
}

pub(super) fn update_model_from_raw(
    out: &mut ParsedTranscript,
    raw_model: &str,
    explicit_effort: &str,
) {
    let trimmed = raw_model.trim();
    if trimmed.is_empty() || trimmed.starts_with("MODEL_PLACEHOLDER") {
        let e = normalize_effort(explicit_effort);
        if !e.is_empty() {
            out.effort = e;
        }
        return;
    }
    out.raw_model = trimmed.to_string();
    let (m, e) = normalize_model_display(trimmed, explicit_effort);
    if !m.is_empty() {
        out.model = m;
    }
    if !e.is_empty() {
        out.effort = e;
    }
}
