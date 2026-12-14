use lapis_core::normalize_model_display;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedAgent {
    pub title: String,
    pub category: String,
    pub harness: String,
    pub program: String,
    pub args: Vec<String>,
    pub cwd: String,
    pub model: String,
    pub effort: String,
    pub view_mode: String,
    pub conversation_path: String,
}

/// Reads `~/.lapis/runtime/workspace.json` (read-only) and resolves each agent's
/// metadata and transcript file so `lapis.rs` can import live sessions cleanly.
pub fn read_lapis_workspace(path: &Path) -> Result<Vec<ImportedAgent>, String> {
    let raw = fs::read_to_string(path).map_err(|e| format!("read {}: {e}", path.display()))?;
    let root: Value =
        serde_json::from_str(&raw).map_err(|e| format!("parse workspace.json: {e}"))?;

    let mut categories: HashMap<String, String> = HashMap::new();
    if let Some(cats) = root.get("categories").and_then(Value::as_array) {
        for c in cats {
            if let (Some(id), Some(name)) = (
                c.get("id").and_then(Value::as_str),
                c.get("name").and_then(Value::as_str),
            ) {
                categories.insert(id.to_string(), name.to_string());
            }
        }
    }

    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));

    let mut out = Vec::new();
    if let Some(agents) = root.get("agents").and_then(Value::as_array) {
        for a in agents {
            let title = a
                .get("title")
                .and_then(Value::as_str)
                .unwrap_or("agent")
                .to_string();
            let cat_id = a.get("category").and_then(Value::as_str).unwrap_or("");
            let category = categories
                .get(cat_id)
                .cloned()
                .unwrap_or_else(|| "general".into());
            let harness = a
                .get("harness")
                .and_then(Value::as_str)
                .unwrap_or("shell")
                .to_string();
            let program = a
                .get("program")
                .and_then(Value::as_str)
                .unwrap_or("/bin/zsh")
                .to_string();
            let args: Vec<String> = a
                .get("arguments")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(Value::as_str)
                        .map(String::from)
                        .collect()
                })
                .unwrap_or_default();
            let cwd = a
                .get("directory")
                .and_then(Value::as_str)
                .unwrap_or(".")
                .to_string();
            let view_mode = a
                .get("view")
                .and_then(Value::as_str)
                .filter(|v| !v.is_empty())
                .unwrap_or("thread")
                .to_string();
            let conv_id = a.get("conversation").and_then(Value::as_str).unwrap_or("");

            // Extract launch --model if present.
            let mut raw_model = String::new();
            for pair in args.windows(2) {
                if pair[0] == "--model" {
                    raw_model = pair[1].clone();
                    break;
                }
            }
            let (model, effort) = normalize_model_display(&raw_model, "");

            // Resolve agy conversation path if present.
            let mut conversation_path = String::new();
            if harness == "agy" && !conv_id.is_empty() {
                let candidate = home
                    .join(".gemini/antigravity-cli/brain")
                    .join(conv_id)
                    .join(".system_generated/logs/transcript.jsonl");
                if candidate.exists() {
                    conversation_path = candidate.to_string_lossy().into_owned();
                }
            }

            out.push(ImportedAgent {
                title,
                category,
                harness,
                program,
                args,
                cwd,
                model,
                effort,
                view_mode,
                conversation_path,
            });
        }
    }

    Ok(out)
}
