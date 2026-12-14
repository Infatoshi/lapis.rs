use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct TabPoolEntry {
    pub name: String,
    pub cli: String,
    pub model: String,
    pub effort: String,
    pub label: String,
    pub timeout_seconds: u64,
}

/// Loads the user's `nextPrompt.random` pool from `~/.lapis/lapis.json` (read-only),
/// falling back to a default 6-model pool if the file is absent.
pub fn load_tab_pool() -> Vec<TabPoolEntry> {
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    let path = home.join(".lapis").join("lapis.json");
    if let Ok(raw) = fs::read_to_string(&path)
        && let Ok(root) = serde_json::from_str::<Value>(&raw)
        && let Some(arr) = root
            .get("nextPrompt")
            .and_then(|n| n.get("random"))
            .and_then(Value::as_array)
    {
        let mut parsed = Vec::new();
        for item in arr {
            let cli = item.get("cli").and_then(Value::as_str).unwrap_or("");
            let model = item.get("model").and_then(Value::as_str).unwrap_or("");
            if cli.is_empty() || model.is_empty() {
                continue;
            }
            let effort = item
                .get("effort")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let name = item
                .get("name")
                .and_then(Value::as_str)
                .unwrap_or(model)
                .to_string();
            let label = item
                .get("label")
                .and_then(Value::as_str)
                .map(String::from)
                .unwrap_or_else(|| {
                    if effort.is_empty() {
                        model.to_string()
                    } else {
                        format!("{model} · {effort}")
                    }
                });
            let timeout_seconds = item
                .get("timeoutSeconds")
                .and_then(Value::as_u64)
                .unwrap_or(75);
            parsed.push(TabPoolEntry {
                name,
                cli: cli.to_string(),
                model: model.to_string(),
                effort,
                label,
                timeout_seconds,
            });
        }
        if !parsed.is_empty() {
            return parsed;
        }
    }

    vec![
        TabPoolEntry {
            name: "fable".into(),
            cli: "claude".into(),
            model: "claude-fable-5-2".into(),
            effort: "high".into(),
            label: "Fable 5.2 · high".into(),
            timeout_seconds: 75,
        },
        TabPoolEntry {
            name: "astra".into(),
            cli: "codex".into(),
            model: "gpt-6.2-astra".into(),
            effort: "high".into(),
            label: "GPT-6.2 Astra · high".into(),
            timeout_seconds: 75,
        },
        TabPoolEntry {
            name: "neon".into(),
            cli: "agy".into(),
            model: "gemini-4-neon-xhigh".into(),
            effort: "xhigh".into(),
            label: "Gemini 4 Neon · xhigh".into(),
            timeout_seconds: 75,
        },
    ]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tab_pool_never_empty() {
        let pool = load_tab_pool();
        assert!(!pool.is_empty());
        assert!(
            pool.iter()
                .all(|e| !e.model.is_empty() && !e.label.is_empty())
        );
    }
}
