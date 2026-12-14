use super::probe::{list_ssh_hosts, probe_tools};
use super::{HARNESS_SPECS, home_dir};
use lapis_core::{HarnessCatalogDto, HarnessModelEntryDto, ToolStatusDto, normalize_model_display};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

/// Returns the catalog of all 7 harnesses (with installed status, modes, and merged
/// default + `~/.lapis/lapis.json` + `~/.codex/models_cache.json` + `~/.codex/*.config.toml`
/// models) plus SSH hosts.
pub fn list_harness_catalog() -> (Vec<HarnessCatalogDto>, Vec<String>) {
    let statuses = probe_tools(false);
    let home = home_dir();
    let lapis_json = fs::read_to_string(home.join(".lapis").join("lapis.json")).ok();
    let codex_dir = home.join(".codex");
    let ssh_hosts = list_ssh_hosts();

    let catalog = build_harness_catalog_from(
        &statuses,
        lapis_json.as_deref(),
        codex_dir.is_dir().then_some(codex_dir.as_path()),
    );
    (catalog, ssh_hosts)
}

pub fn build_harness_catalog_from(
    statuses: &[ToolStatusDto],
    lapis_json: Option<&str>,
    codex_dir: Option<&Path>,
) -> Vec<HarnessCatalogDto> {
    let status_map: HashMap<&str, &ToolStatusDto> =
        statuses.iter().map(|s| (s.id.as_str(), s)).collect();

    let lapis_models = lapis_json
        .map(parse_lapis_new_agent_models)
        .unwrap_or_default();
    let codex_profile_models = codex_dir.map(parse_codex_toml_models).unwrap_or_default();
    let codex_cached_models = codex_dir.map(parse_codex_models_cache).unwrap_or_default();

    let modes = vec!["edits".to_string(), "auto".to_string(), "full".to_string()];

    HARNESS_SPECS
        .iter()
        .map(|&(id, label)| {
            let installed = status_map
                .get(id)
                .map(|s| s.state == "working")
                .unwrap_or(false);

            let mut models = default_models_for_harness(id);
            let mut seen_ids: HashSet<String> = models
                .iter()
                .map(|m| canonical_model_key(id, &m.id))
                .collect();

            if let Some(extras) = lapis_models.get(id) {
                for raw in extras {
                    push_merged_model(id, raw, &mut seen_ids, &mut models);
                }
            }

            if id == "codex" {
                for cached in &codex_cached_models {
                    let key = canonical_model_key("codex", &cached.id);
                    if seen_ids.insert(key) {
                        models.push(cached.clone());
                    }
                }
                for raw in &codex_profile_models {
                    push_merged_model("codex", raw, &mut seen_ids, &mut models);
                }
            }

            HarnessCatalogDto {
                id: id.to_string(),
                label: label.to_string(),
                installed,
                models,
                modes: modes.clone(),
            }
        })
        .collect()
}

fn canonical_model_key(harness: &str, raw_id: &str) -> String {
    let lower = raw_id.trim().to_ascii_lowercase();
    if harness == "claude" {
        match lower.as_str() {
            "opus" => return "claude-opus-5-5".to_string(),
            "sonnet" => return "claude-sonnet-5-5".to_string(),
            "haiku" => return "claude-haiku-5-5".to_string(),
            _ => {}
        }
    }
    lower
}

fn push_merged_model(
    harness: &str,
    raw: &str,
    seen_ids: &mut HashSet<String>,
    out: &mut Vec<HarnessModelEntryDto>,
) {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return;
    }
    let key = canonical_model_key(harness, trimmed);
    if !seen_ids.insert(key) {
        return;
    }
    let (norm_label, norm_effort) = normalize_model_display(trimmed, "");
    let label = if norm_label.is_empty() {
        trimmed.to_string()
    } else if trimmed.contains("[1m]") && !norm_label.contains("1M") {
        format!("{norm_label} (1M)")
    } else {
        norm_label
    };
    let (efforts, default_effort) = efforts_for_harness(harness, &norm_effort);
    out.push(HarnessModelEntryDto {
        id: trimmed.to_string(),
        label,
        efforts,
        default_effort,
    });
}

fn efforts_for_harness(harness: &str, hinted: &str) -> (Vec<String>, String) {
    let efforts: Vec<String> = match harness {
        "claude" => vec!["low", "medium", "high", "max"]
            .into_iter()
            .map(String::from)
            .collect(),
        "agy" | "codex" => vec!["low", "medium", "high", "xhigh"]
            .into_iter()
            .map(String::from)
            .collect(),
        _ => vec!["low", "medium", "high"]
            .into_iter()
            .map(String::from)
            .collect(),
    };
    let default_effort = if !hinted.is_empty() && efforts.iter().any(|e| e == hinted) {
        hinted.to_string()
    } else {
        "high".to_string()
    };
    (efforts, default_effort)
}

fn model_entry(
    id: &str,
    label: &str,
    efforts: &[&str],
    default_effort: &str,
) -> HarnessModelEntryDto {
    HarnessModelEntryDto {
        id: id.to_string(),
        label: label.to_string(),
        efforts: efforts.iter().map(|s| (*s).to_string()).collect(),
        default_effort: default_effort.to_string(),
    }
}

fn default_models_for_harness(id: &str) -> Vec<HarnessModelEntryDto> {
    match id {
        "agy" => vec![
            model_entry(
                "gemini-4-neon-xhigh",
                "Neon",
                &["low", "medium", "high", "xhigh"],
                "xhigh",
            ),
            model_entry(
                "gemini-4-hydrogen-medium",
                "Hydrogen",
                &["low", "medium", "high", "xhigh"],
                "medium",
            ),
            model_entry(
                "gemini-4-carbon-high",
                "Carbon",
                &["low", "medium", "high"],
                "high",
            ),
        ],
        "claude" => vec![
            model_entry(
                "claude-opus-5-5",
                "Opus 5.5",
                &["low", "medium", "high", "max"],
                "high",
            ),
            model_entry(
                "claude-fable-5-2[1m]",
                "Fable 5.2 (1M)",
                &["low", "medium", "high", "max"],
                "high",
            ),
            model_entry(
                "claude-sonnet-5-5",
                "Sonnet 5.5",
                &["low", "medium", "high", "max"],
                "high",
            ),
            model_entry(
                "claude-haiku-5-5",
                "Haiku 5.5",
                &["low", "medium", "high"],
                "medium",
            ),
        ],
        "codex" => vec![
            model_entry(
                "gpt-6.3-astra",
                "GPT-6.3 Astra",
                &["low", "medium", "high", "xhigh", "max"],
                "high",
            ),
            model_entry(
                "gpt-6.2-astra",
                "GPT-6.2 Astra",
                &["low", "medium", "high", "xhigh", "max"],
                "high",
            ),
            model_entry(
                "gpt-6.2-sol",
                "GPT-6.2 Sol",
                &["low", "medium", "high", "xhigh", "max"],
                "high",
            ),
            model_entry(
                "gpt-5.3-codex",
                "Codex 5.3",
                &["low", "medium", "high", "xhigh"],
                "high",
            ),
        ],
        "omp" => vec![
            model_entry(
                "infinity/Infatoshi/DeepSeek-V4.1-Flash-1017-MXFP4-heretic:high",
                "OMP DeepSeek V4.1",
                &["low", "medium", "high"],
                "high",
            ),
            model_entry(
                "claude-fable-5-2",
                "OMP Fable 5.2",
                &["low", "medium", "high"],
                "high",
            ),
        ],
        "opencode" => vec![model_entry(
            "opencode/default",
            "Default",
            &["low", "medium", "high"],
            "medium",
        )],
        "grok" => vec![model_entry(
            "grok-4",
            "Grok 4",
            &["low", "medium", "high"],
            "high",
        )],
        "kimi" => vec![model_entry(
            "kimi-k2",
            "Kimi K2",
            &["low", "medium", "high"],
            "high",
        )],
        _ => Vec::new(),
    }
}

fn parse_lapis_new_agent_models(raw: &str) -> HashMap<String, Vec<String>> {
    let mut out = HashMap::new();
    let Ok(val) = serde_json::from_str::<Value>(raw) else {
        return out;
    };
    let Some(models_obj) = val
        .get("newAgent")
        .and_then(|na| na.get("models"))
        .and_then(Value::as_object)
    else {
        return out;
    };
    for (harness, list) in models_obj {
        if let Some(arr) = list.as_array() {
            let items: Vec<String> = arr
                .iter()
                .filter_map(Value::as_str)
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(String::from)
                .collect();
            if !items.is_empty() {
                out.insert(harness.clone(), items);
            }
        }
    }
    out
}

fn parse_codex_models_cache(codex_dir: &Path) -> Vec<HarnessModelEntryDto> {
    let cache_path = codex_dir.join("models_cache.json");
    let Ok(raw) = fs::read_to_string(cache_path) else {
        return Vec::new();
    };
    let Ok(val) = serde_json::from_str::<Value>(&raw) else {
        return Vec::new();
    };
    let Some(arr) = val.get("models").and_then(Value::as_array) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for item in arr {
        let vis = item.get("visibility").and_then(Value::as_str).unwrap_or("");
        if !vis.is_empty() && vis != "list" {
            continue;
        }
        let Some(slug) = item
            .get("slug")
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        if !seen.insert(slug.to_ascii_lowercase()) {
            continue;
        }
        let (norm_label, _) = normalize_model_display(slug, "");
        let label = if !norm_label.is_empty() {
            norm_label
        } else {
            item.get("display_name")
                .and_then(Value::as_str)
                .map(|s| s.replace('-', " "))
                .unwrap_or_else(|| slug.to_string())
        };
        let mut efforts: Vec<String> = item
            .get("supported_reasoning_levels")
            .and_then(Value::as_array)
            .map(|levels| {
                levels
                    .iter()
                    .filter_map(|l| l.get("effort").and_then(Value::as_str))
                    .map(|e| e.trim().to_ascii_lowercase())
                    .filter(|e| matches!(e.as_str(), "low" | "medium" | "high" | "xhigh" | "max"))
                    .collect()
            })
            .unwrap_or_default();
        if efforts.is_empty() {
            efforts = vec!["low".into(), "medium".into(), "high".into(), "xhigh".into()];
        }
        let raw_default = item
            .get("default_reasoning_level")
            .and_then(Value::as_str)
            .unwrap_or("high")
            .trim()
            .to_ascii_lowercase();
        let default_effort = if efforts.iter().any(|e| e == &raw_default) {
            raw_default
        } else if efforts.iter().any(|e| e == "high") {
            "high".into()
        } else {
            efforts[0].clone()
        };
        out.push(HarnessModelEntryDto {
            id: slug.to_string(),
            label,
            efforts,
            default_effort,
        });
    }
    out
}

fn parse_codex_toml_models(codex_dir: &Path) -> Vec<String> {
    let Ok(entries) = fs::read_dir(codex_dir) else {
        return Vec::new();
    };
    let mut paths: Vec<PathBuf> = entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| {
            p.is_file()
                && p.file_name()
                    .and_then(|n| n.to_str())
                    .map(|n| n.ends_with(".config.toml") || n == "config.toml")
                    .unwrap_or(false)
        })
        .collect();
    paths.sort();

    let mut models = Vec::new();
    let mut seen = HashSet::new();
    for path in paths {
        let Ok(raw) = fs::read_to_string(&path) else {
            continue;
        };
        for line in raw.lines() {
            let clean = line.split('#').next().unwrap_or("").trim();
            if let Some(rest) = clean.strip_prefix("model") {
                let rest = rest.trim_start();
                if let Some(val_part) = rest.strip_prefix('=') {
                    let trimmed = val_part.trim().trim_matches('"').trim_matches('\'').trim();
                    if !trimmed.is_empty() && seen.insert(trimmed.to_string()) {
                        models.push(trimmed.to_string());
                    }
                }
            }
        }
    }
    models
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;
    use std::process;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = env::temp_dir().join(format!(
            "lapisd_catalog_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn builds_merged_harness_catalog_from_defaults_json_and_codex_toml() {
        let dir = temp_dir("catalog");
        let codex_dir = dir.join("codex");
        fs::create_dir_all(&codex_dir).unwrap();
        fs::write(
            codex_dir.join("ergo.config.toml"),
            "model = \"global.amazon.ergo-1.0\"\nmodel_reasoning_effort = \"high\"\n",
        )
        .unwrap();
        fs::write(
            codex_dir.join("models_cache.json"),
            r#"{
                "models": [
                    {
                        "slug": "gpt-6.3-astra",
                        "display_name": "GPT-6.3-Astra",
                        "visibility": "list",
                        "default_reasoning_level": "medium",
                        "supported_reasoning_levels": [
                            {"effort": "low"},
                            {"effort": "medium"},
                            {"effort": "high"},
                            {"effort": "xhigh"},
                            {"effort": "max"}
                        ]
                    },
                    {
                        "slug": "gpt-6.4-nova",
                        "display_name": "GPT-6.4-Nova",
                        "visibility": "list",
                        "default_reasoning_level": "high",
                        "supported_reasoning_levels": [{"effort": "high"}, {"effort": "xhigh"}]
                    },
                    {
                        "slug": "hidden-internal-model",
                        "visibility": "hide"
                    }
                ]
            }"#,
        )
        .unwrap();

        let lapis_json = r#"{
            "newAgent": {
                "models": {
                    "claude": ["opus", "claude-fable-5-1[1m]"],
                    "omp": ["custom/deepseek-r2"]
                }
            }
        }"#;

        let statuses = vec![ToolStatusDto {
            id: "agy".into(),
            label: "Antigravity".into(),
            state: "working".into(),
            command: "/opt/homebrew/bin/agy".into(),
            detail: "1.0".into(),
            checked_at_ms: 1,
        }];

        let catalog = build_harness_catalog_from(&statuses, Some(lapis_json), Some(&codex_dir));
        assert_eq!(catalog.len(), 7);
        assert!(catalog[0].installed);
        assert_eq!(catalog[0].modes, vec!["edits", "auto", "full"]);

        let claude = catalog.iter().find(|h| h.id == "claude").unwrap();
        assert!(claude.models.iter().any(|m| m.id == "claude-fable-5-1[1m]"));
        assert_eq!(
            claude
                .models
                .iter()
                .filter(|m| m.id == "opus" || m.id == "claude-opus-5-5")
                .count(),
            1
        );

        let codex = catalog.iter().find(|h| h.id == "codex").unwrap();
        assert_eq!(codex.models[0].id, "gpt-6.3-astra");
        assert_eq!(codex.models[0].label, "GPT-6.3 Astra");
        assert_eq!(
            codex
                .models
                .iter()
                .filter(|m| m.id == "gpt-6.3-astra")
                .count(),
            1
        );
        assert!(
            codex
                .models
                .iter()
                .any(|m| m.id == "gpt-6.4-nova" && m.label == "GPT-6.4 Nova")
        );
        assert!(!codex.models.iter().any(|m| m.id == "hidden-internal-model"));
        assert!(
            codex
                .models
                .iter()
                .any(|m| m.id == "global.amazon.ergo-1.0")
        );

        let omp = catalog.iter().find(|h| h.id == "omp").unwrap();
        assert!(omp.models.iter().any(|m| m.id == "custom/deepseek-r2"));

        let _ = fs::remove_dir_all(&dir);
    }
}
