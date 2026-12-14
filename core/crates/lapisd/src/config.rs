use lapis_core::LapisConfigDto;
use serde_json::Value;
use std::env;
use std::fs;
use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process;
use std::time::{SystemTime, UNIX_EPOCH};

#[allow(dead_code)]
const CATEGORY_SWATCHES: [(&str, &str); 8] = [
    ("blue", "#6fa6ff"),
    ("green", "#71cf8a"),
    ("purple", "#b69cff"),
    ("yellow", "#e6c36a"),
    ("cyan", "#56d0e0"),
    ("pink", "#f29ac6"),
    ("red", "#f2777e"),
    ("grey", "#9ba5b2"),
];

fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

fn base_config_file_path() -> PathBuf {
    home_dir().join(".lapis").join("lapis.json")
}

/// Returns the writable Lapis Next config path (`~/.lapis-next/lapis.json`,
/// or `$LAPIS_NEXT_HOME/lapis.json` when overridden).
pub fn config_file_path() -> PathBuf {
    if let Some(custom) = env::var_os("LAPIS_NEXT_HOME")
        && !custom.is_empty()
    {
        return PathBuf::from(custom).join("lapis.json");
    }
    if cfg!(test) {
        return env::temp_dir().join("lapis-next-test").join("lapis.json");
    }
    home_dir().join(".lapis-next").join("lapis.json")
}

#[allow(dead_code)]
pub fn category_swatches() -> &'static [(&'static str, &'static str)] {
    &CATEGORY_SWATCHES
}

#[allow(dead_code)]
pub fn category_color_by_index(index: usize) -> &'static str {
    CATEGORY_SWATCHES[index % CATEGORY_SWATCHES.len()].1
}

/// Loads configuration by starting from defaults, layering the read-only
/// legacy `~/.lapis/lapis.json` if present, then overlaying `~/.lapis-next/lapis.json`.
pub fn load_config() -> LapisConfigDto {
    let base_path = base_config_file_path();
    let next_path = config_file_path();
    load_config_from(Some(&base_path), &next_path)
}

pub fn load_config_from(base_path: Option<&Path>, next_path: &Path) -> LapisConfigDto {
    let mut cfg = LapisConfigDto::default();

    if let Some(base) = base_path
        && let Ok(raw) = fs::read_to_string(base)
        && let Ok(val) = serde_json::from_str::<Value>(&raw)
    {
        apply_legacy_lapis_json(&mut cfg, &val);
    }

    if let Ok(raw) = fs::read_to_string(next_path)
        && let Ok(val) = serde_json::from_str::<Value>(&raw)
    {
        apply_next_overlay_json(&mut cfg, &val);
    }

    cfg.config_path = next_path.to_string_lossy().into_owned();
    cfg
}

/// Atomically persists `cfg` to `~/.lapis-next/lapis.json` (`tmp` + `0600` + `rename`).
pub fn save_config(cfg: &LapisConfigDto) -> Result<LapisConfigDto, String> {
    let next_path = config_file_path();
    save_config_to(cfg, &next_path)
}

pub fn save_config_to(cfg: &LapisConfigDto, next_path: &Path) -> Result<LapisConfigDto, String> {
    let mut out = cfg.clone();
    out.config_path = next_path.to_string_lossy().into_owned();

    let fields = serde_json::to_value(&out).map_err(|e| e.to_string())?;
    merge_config(next_path, fields.as_object().unwrap())?;
    Ok(out)
}

pub fn patch_config(changes: &serde_json::Map<String, Value>) -> Result<LapisConfigDto, String> {
    let path = config_file_path();
    merge_config(&path, changes)?;
    Ok(load_config())
}

pub fn save_category_colors(cfg: &LapisConfigDto, keys: &[&str]) -> Result<LapisConfigDto, String> {
    let mut colors = load_config().category_colors;
    for &name in keys {
        if let Some(color) = cfg.category_colors.get(name) {
            colors.insert(name.to_owned(), color.clone());
        } else {
            colors.remove(name);
        }
    }
    patch_config(&serde_json::Map::from_iter([(
        "categoryColors".into(),
        serde_json::json!(colors),
    )]))
}

fn read_existing(path: &Path) -> Result<Option<Vec<u8>>, String> {
    match fs::read(path) {
        Ok(bytes) => Ok(Some(bytes)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}
fn merge_config(next_path: &Path, fields: &serde_json::Map<String, Value>) -> Result<(), String> {
    let parent = next_path.parent().ok_or("invalid config path")?;
    fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    let original = read_existing(next_path)?;
    let mut root: serde_json::Map<String, Value> =
        serde_json::from_slice(original.as_deref().unwrap_or(b"{}"))
            .map_err(|e| format!("invalid existing config: {e}"))?;
    // Validate field names and types against the wire DTO without filling
    // unrelated settings (which may be inherited from the legacy config).
    let mut check = serde_json::to_value(LapisConfigDto::default()).map_err(|e| e.to_string())?;
    for (key, value) in fields {
        *check
            .get_mut(key)
            .ok_or_else(|| format!("unknown setting {key}"))? = value.clone();
        root.insert(key.clone(), value.clone());
    }
    serde_json::from_value::<LapisConfigDto>(check).map_err(|e| e.to_string())?;
    let encoded =
        serde_json::to_string_pretty(&root).map_err(|e| format!("serialize config: {e}"))?;

    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp_name = format!(
        ".{}.tmp.{}.{}",
        next_path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("lapis.json"),
        process::id(),
        nanos
    );
    let tmp_path = parent.join(tmp_name);

    let write_res = (|| -> Result<(), String> {
        let mut file = fs::File::create(&tmp_path)
            .map_err(|e| format!("create temp config {}: {e}", tmp_path.display()))?;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))
            .map_err(|e| format!("chmod temp config {}: {e}", tmp_path.display()))?;
        file.write_all(encoded.as_bytes())
            .and_then(|_| file.write_all(b"\n"))
            .and_then(|_| file.sync_all())
            .map_err(|e| format!("write temp config {}: {e}", tmp_path.display()))?;
        if read_existing(next_path)? != original {
            return Err("Config changed during save. Please retry.".into());
        }
        fs::rename(&tmp_path, next_path).map_err(|e| {
            format!(
                "rename {} -> {}: {e}",
                tmp_path.display(),
                next_path.display()
            )
        })?;
        Ok(())
    })();

    if write_res.is_err() {
        let _ = fs::remove_file(&tmp_path);
    }
    write_res
}

fn normalize_reading_size(raw: u64) -> u16 {
    (raw.clamp(10, 32)) as u16
}

fn normalize_legacy_terminal_size(raw: u16) -> u16 {
    raw.clamp(8, 36)
}

fn get_str<'a>(val: &'a Value, key: &str) -> Option<&'a str> {
    val.get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
}

fn get_bool(val: &Value, key: &str) -> Option<bool> {
    val.get(key).and_then(Value::as_bool)
}

fn get_u16(val: &Value, key: &str) -> Option<u16> {
    val.get(key)
        .and_then(Value::as_u64)
        .map(|n| n.min(u16::MAX as u64) as u16)
}

fn apply_legacy_lapis_json(cfg: &mut LapisConfigDto, root: &Value) {
    if let Some(v) = get_str(root, "theme") {
        cfg.window_theme = v.to_string();
    }
    if let Some(v) = get_str(root, "density") {
        cfg.density = v.to_string();
    }
    if let Some(v) = get_bool(root, "sidebarVisible") {
        cfg.sidebar_visible = v;
    }
    if let Some(v) = get_u16(root, "sidebarWidth") {
        cfg.sidebar_width = v.clamp(180, 520);
    }
    if let Some(v) = get_bool(root, "previewsVisible") {
        cfg.previews_visible = v;
    }
    if let Some(v) = get_bool(root, "scrollToBottomOnTyping") {
        cfg.scroll_to_bottom_on_typing = v;
    }
    if let Some(v) = get_str(root, "editor") {
        cfg.editor = v.to_string();
    }
    if let Some(v) = get_bool(root, "keepAwake") {
        cfg.keep_awake = v;
    }

    if let Some(alerts) = root.get("alerts") {
        if let Some(v) = get_bool(alerts, "sound") {
            cfg.alert_sound = v;
        }
        if let Some(v) = get_bool(alerts, "finished") {
            cfg.finish_sound = v;
        }
        if let Some(v) = get_bool(alerts, "notify") {
            cfg.notify = v;
        }
    }

    if let Some(tf) = root.get("terminalFont") {
        if let Some(v) = get_str(tf, "family") {
            cfg.terminal_font_family = v.to_string();
        }
        if let Some(v) = get_u16(tf, "size") {
            cfg.terminal_font_size = normalize_legacy_terminal_size(v);
        }
    }

    if let Some(na) = root.get("newAgent") {
        if let Some(v) = get_str(na, "harness") {
            cfg.default_harness = v.to_string();
        }
        if let Some(v) = get_str(na, "folder") {
            cfg.default_folder = v.to_string();
        }
        if let Some(v) = get_str(na, "mode") {
            cfg.default_mode = v.to_string();
        }
    }

    if let Some(np) = root.get("nextPrompt")
        && let Some(v) = get_bool(np, "auto")
    {
        cfg.guess_next_prompt = v;
    }

    if let Some(ta) = root.get("tabAway")
        && let Some(v) = get_u16(ta, "overdueHours")
    {
        cfg.overdue_hours = v.clamp(1, 168);
    }

    if let Some(vis) = root.get("visual") {
        if let Some(v) = get_str(vis, "theme") {
            cfg.visual_theme = v.to_string();
        }
        if let Some(v) = get_str(vis, "darkTheme") {
            cfg.dark_visual_theme = v.to_string();
        }
        if let Some(v) = get_str(vis, "lightTheme") {
            cfg.light_visual_theme = v.to_string();
        }
        if let Some(v) = get_str(vis, "appearance") {
            cfg.appearance = v.to_string();
        }
        if get_str(root, "theme").is_none() {
            if cfg.appearance == "light" {
                if let Some(v) = get_str(vis, "lightWindowTheme") {
                    cfg.window_theme = v.to_string();
                }
            } else if let Some(v) = get_str(vis, "darkWindowTheme") {
                cfg.window_theme = v.to_string();
            }
        }
        if let Some(v) = get_str(vis, "font") {
            cfg.reading_font = v.to_string();
        }
        if let Some(v) = get_str(vis, "codeFont") {
            cfg.code_font = v.to_string();
        }
        if let Some(raw_size) = vis.get("size").and_then(Value::as_u64) {
            cfg.reading_size = normalize_reading_size(raw_size);
        }
        if let Some(v) = get_u16(vis, "width") {
            cfg.reading_width = v.clamp(40, 100);
        }
        if let Some(v) = get_bool(vis, "all") {
            cfg.visual_all = v;
        }
        if cfg.editor.is_empty()
            && let Some(v) = get_str(vis, "editor")
        {
            cfg.editor = v.to_string();
        }
    }

    if let Some(colors) = root.get("categoryColors").and_then(Value::as_object) {
        for (k, v) in colors {
            if let Some(hex) = v.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                cfg.category_colors.insert(k.clone(), hex.to_string());
            }
        }
    }
}

fn apply_next_overlay_json(cfg: &mut LapisConfigDto, root: &Value) {
    if let Some(v) = get_str(root, "windowTheme") {
        cfg.window_theme = v.to_string();
    }
    if let Some(v) = get_str(root, "visualTheme") {
        cfg.visual_theme = v.to_string();
    }
    if let Some(v) = get_str(root, "darkVisualTheme") {
        cfg.dark_visual_theme = v.to_string();
    }
    if let Some(v) = get_str(root, "lightVisualTheme") {
        cfg.light_visual_theme = v.to_string();
    }
    if let Some(v) = get_str(root, "appearance") {
        cfg.appearance = v.to_string();
    }
    if let Some(v) = get_str(root, "density") {
        cfg.density = v.to_string();
    }
    if let Some(v) = get_bool(root, "sidebarVisible") {
        cfg.sidebar_visible = v;
    }
    if let Some(v) = get_u16(root, "sidebarWidth") {
        cfg.sidebar_width = v.clamp(180, 520);
    }
    if let Some(v) = get_bool(root, "previewsVisible") {
        cfg.previews_visible = v;
    }
    if let Some(v) = get_str(root, "readingFont") {
        cfg.reading_font = v.to_string();
    }
    if let Some(v) = get_str(root, "codeFont") {
        cfg.code_font = v.to_string();
    }
    if let Some(v) = root.get("readingSize").and_then(Value::as_u64) {
        cfg.reading_size = normalize_reading_size(v);
    }
    if let Some(v) = get_u16(root, "readingWidth") {
        cfg.reading_width = v.clamp(40, 100);
    }
    if let Some(v) = get_bool(root, "visualAll") {
        cfg.visual_all = v;
    }
    if let Some(v) = get_str(root, "terminalFontFamily") {
        cfg.terminal_font_family = v.to_string();
    }
    if let Some(v) = get_u16(root, "terminalFontSize") {
        cfg.terminal_font_size = v.clamp(8, 48);
    }
    if let Some(v) = get_bool(root, "scrollToBottomOnTyping") {
        cfg.scroll_to_bottom_on_typing = v;
    }
    if let Some(v) = get_str(root, "editor") {
        cfg.editor = v.to_string();
    }
    if let Some(v) = get_bool(root, "alertSound") {
        cfg.alert_sound = v;
    }
    if let Some(v) = get_bool(root, "finishSound") {
        cfg.finish_sound = v;
    }
    if let Some(v) = get_bool(root, "notify") {
        cfg.notify = v;
    }
    if let Some(v) = get_bool(root, "keepAwake") {
        cfg.keep_awake = v;
    }
    if let Some(v) = get_bool(root, "guessNextPrompt") {
        cfg.guess_next_prompt = v;
    }
    if let Some(v) = get_str(root, "defaultHarness") {
        cfg.default_harness = v.to_string();
    }
    if let Some(v) = get_str(root, "defaultMode") {
        cfg.default_mode = v.to_string();
    }
    if let Some(v) = root.get("defaultFolder").and_then(Value::as_str) {
        cfg.default_folder = v.trim().to_string();
    }
    if let Some(v) = get_u16(root, "overdueHours") {
        cfg.overdue_hours = v.clamp(1, 168);
    }
    if let Some(colors) = root.get("categoryColors").and_then(Value::as_object) {
        for (k, v) in colors {
            if let Some(hex) = v.as_str().map(str::trim).filter(|s| !s.is_empty()) {
                cfg.category_colors.insert(k.clone(), hex.to_string());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = env::temp_dir().join(format!(
            "lapisd_config_test_{}_{}_{}",
            tag,
            process::id(),
            nanos
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn swatches_and_cycle_match_palette() {
        let swatches = category_swatches();
        assert_eq!(swatches.len(), 8);
        assert_eq!(swatches[0], ("blue", "#6fa6ff"));
        assert_eq!(swatches[7], ("grey", "#9ba5b2"));
        assert_eq!(category_color_by_index(0), "#6fa6ff");
        assert_eq!(category_color_by_index(1), "#71cf8a");
        assert_eq!(category_color_by_index(8), "#6fa6ff");
        assert_eq!(category_color_by_index(15), "#9ba5b2");
    }

    #[test]
    fn loads_legacy_base_then_overlays_next_config() {
        let dir = temp_dir("overlay");
        let base_path = dir.join("legacy.json");
        let next_path = dir.join("next.json");

        fs::write(
            &base_path,
            r##"{
                "theme": "amber",
                "density": "compact",
                "sidebarVisible": false,
                "sidebarWidth": 310,
                "previewsVisible": true,
                "scrollToBottomOnTyping": false,
                "editor": "Cursor",
                "keepAwake": false,
                "alerts": { "sound": true, "finished": true, "notify": true },
                "terminalFont": { "family": "JetBrains Mono", "size": 18 },
                "newAgent": { "harness": "claude", "folder": "~/src", "mode": "auto" },
                "nextPrompt": { "auto": false },
                "tabAway": { "overdueHours": 24 },
                "visual": {
                    "theme": "solarized",
                    "darkTheme": "obsidian",
                    "lightTheme": "paper",
                    "appearance": "system",
                    "font": "serif",
                    "codeFont": "fira",
                    "size": 30,
                    "width": 82,
                    "all": false,
                    "darkWindowTheme": "amber",
                    "lightWindowTheme": "daylight"
                },
                "categoryColors": { "apps": "#6fa6ff" }
            }"##,
        )
        .unwrap();

        fs::write(
            &next_path,
            r##"{
                "windowTheme": "lapis",
                "readingSize": 17,
                "categoryColors": { "infra": "#71cf8a" }
            }"##,
        )
        .unwrap();

        let cfg = load_config_from(Some(&base_path), &next_path);
        assert_eq!(cfg.window_theme, "lapis");
        assert_eq!(cfg.density, "compact");
        assert!(!cfg.sidebar_visible);
        assert_eq!(cfg.sidebar_width, 310);
        assert!(cfg.previews_visible);
        assert!(!cfg.scroll_to_bottom_on_typing);
        assert_eq!(cfg.editor, "Cursor");
        assert!(!cfg.keep_awake);
        assert!(cfg.alert_sound && cfg.finish_sound && cfg.notify);
        assert_eq!(cfg.terminal_font_family, "JetBrains Mono");
        assert_eq!(cfg.terminal_font_size, 18);
        assert_eq!(cfg.default_harness, "claude");
        assert_eq!(cfg.default_folder, "~/src");
        assert_eq!(cfg.default_mode, "auto");
        assert!(!cfg.guess_next_prompt);
        assert_eq!(cfg.overdue_hours, 24);
        assert_eq!(cfg.visual_theme, "solarized");
        assert_eq!(cfg.dark_visual_theme, "obsidian");
        assert_eq!(cfg.light_visual_theme, "paper");
        assert_eq!(cfg.appearance, "system");
        assert_eq!(cfg.reading_font, "serif");
        assert_eq!(cfg.code_font, "fira");
        assert_eq!(cfg.reading_size, 17);
        assert_eq!(cfg.reading_width, 82);
        assert!(!cfg.visual_all);
        assert_eq!(
            cfg.category_colors.get("apps").map(String::as_str),
            Some("#6fa6ff")
        );
        assert_eq!(
            cfg.category_colors.get("infra").map(String::as_str),
            Some("#71cf8a")
        );
        assert_eq!(cfg.config_path, next_path.to_string_lossy());

        // Also check base-only reading_size passthrough.
        let base_only = load_config_from(Some(&base_path), &dir.join("missing.json"));
        assert_eq!(base_only.reading_size, 30);

        // Also check darkWindowTheme fallback when top-level theme is omitted and terminalFont.size passthrough.
        let wt_path = dir.join("wt.json");
        fs::write(
            &wt_path,
            r##"{
                "terminalFont": { "size": 29 },
                "visual": { "appearance": "system", "darkWindowTheme": "amber", "size": 22, "width": 70, "font": "system" }
            }"##,
        )
        .unwrap();
        let wt_cfg = load_config_from(Some(&wt_path), &dir.join("missing.json"));
        assert_eq!(wt_cfg.window_theme, "amber");
        assert_eq!(wt_cfg.terminal_font_size, 29);
        assert_eq!(wt_cfg.reading_size, 22);
        assert_eq!(wt_cfg.reading_width, 70);
        assert_eq!(wt_cfg.reading_font, "system");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn saving_preserves_unknown_fields_and_patch_keeps_hand_edits() {
        let dir = temp_dir("merge");
        let path = dir.join("lapis.json");
        fs::write(&path, r#"{"future":{"list":[1,true]}}"#).unwrap();
        save_config_to(&LapisConfigDto::default(), &path).unwrap();
        let mut edited: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
        assert_eq!(edited["future"]["list"], serde_json::json!([1, true]));
        edited["readingSize"] = Value::from(22);
        fs::write(&path, edited.to_string()).unwrap();
        merge_config(
            &path,
            &serde_json::Map::from_iter([("sidebarVisible".into(), Value::Bool(false))]),
        )
        .unwrap();
        let reloaded = load_config_from(None, &path);
        assert_eq!(reloaded.reading_size, 22);
        assert!(!reloaded.sidebar_visible);
        fs::write(&path, "{").unwrap();
        assert!(save_config_to(&reloaded, &path).is_err());
        assert_eq!(fs::read_to_string(&path).unwrap(), "{");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn saves_atomically_with_0600_permissions() {
        let dir = temp_dir("save");
        let next_path = dir.join("nested").join("lapis.json");

        let mut cfg = LapisConfigDto {
            window_theme: "midnight".into(),
            ..Default::default()
        };
        cfg.category_colors.insert("gpu".into(), "#b69cff".into());

        let saved = save_config_to(&cfg, &next_path).unwrap();
        assert_eq!(saved.window_theme, "midnight");
        assert_eq!(saved.config_path, next_path.to_string_lossy());

        let mode = fs::metadata(&next_path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode, 0o600);

        let reloaded = load_config_from(None, &next_path);
        assert_eq!(reloaded.window_theme, "midnight");
        assert_eq!(
            reloaded.category_colors.get("gpu").map(String::as_str),
            Some("#b69cff")
        );

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn public_entry_points_are_callable() {
        let path = config_file_path();
        assert!(path.ends_with("lapis.json"));
        let _ = load_config();
    }
}
