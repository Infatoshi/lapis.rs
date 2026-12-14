//! Smart link and file opener for Lapis.
//!
//! Routes web URLs, `file://` links, and local paths to sensible macOS apps so
//! clicking an audio clip never imports it into Apple Music, code never launches
//! Xcode, videos never open Apple TV, and archives/binaries reveal safely in Finder.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OpenPlan {
    /// Open `http://` or `https://` in the system default browser.
    Browser { url: String },
    /// Copy a `mailto:` address to the clipboard instead of launching Apple Mail.
    CopyEmail { address: String },
    /// Preview audio (or fallback media) in macOS Quick Look (never Apple Music).
    QuickLook { path: PathBuf },
    /// Open images or PDFs in macOS Preview (never Photos or Books).
    Preview { path: PathBuf },
    /// Play video in QuickTime Player or VLC (never Apple TV).
    Video { app: String, path: PathBuf },
    /// Open source code, markdown, logs, and config files in the configured editor
    /// with optional 1-based line jump (never Xcode).
    Editor {
        editor: String,
        path: PathBuf,
        line: Option<u32>,
    },
    /// Open a directory directly in Finder.
    FinderOpen { path: PathBuf },
    /// Safely reveal a file, `.app`, archive, or binary in Finder (`open -R`).
    FinderReveal { path: PathBuf },
    /// Target could not be opened safely (unsupported scheme or missing path).
    Notice { message: String },
}

impl OpenPlan {
    pub fn tooltip(&self) -> String {
        match self {
            Self::Browser { url } => format!("Open in browser · {url}"),
            Self::CopyEmail { address } => format!("Copy email · {address}"),
            Self::QuickLook { path } => format!("Preview in Quick Look · {}", short_name(path)),
            Self::Preview { path } => format!("Open in Preview · {}", short_name(path)),
            Self::Video { app, path } => format!("Open in {app} · {}", short_name(path)),
            Self::Editor { editor, path, line } => match line {
                Some(n) => format!("Open in {editor} · {}:L{n}", short_name(path)),
                None => format!("Open in {editor} · {}", short_name(path)),
            },
            Self::FinderOpen { path } => format!("Open folder in Finder · {}", short_name(path)),
            Self::FinderReveal { path } => format!("Reveal in Finder · {}", short_name(path)),
            Self::Notice { message } => message.clone(),
        }
    }

    /// Build the exact OS command (`program`, `args`) for this plan, if it spawns a process.
    pub fn command(&self) -> Option<(String, Vec<String>)> {
        match self {
            Self::Browser { url } => Some(("/usr/bin/open".into(), vec![url.clone()])),
            Self::QuickLook { path } => Some((
                "/usr/bin/qlmanage".into(),
                vec!["-p".into(), path.to_string_lossy().into_owned()],
            )),
            Self::Preview { path } => Some((
                "/usr/bin/open".into(),
                vec![
                    "-a".into(),
                    "Preview".into(),
                    path.to_string_lossy().into_owned(),
                ],
            )),
            Self::Video { app, path } => Some((
                "/usr/bin/open".into(),
                vec![
                    "-a".into(),
                    app.clone(),
                    path.to_string_lossy().into_owned(),
                ],
            )),
            Self::Editor { editor, path, line } => Some(editor_command(editor, path, *line)),
            Self::FinderOpen { path } => Some((
                "/usr/bin/open".into(),
                vec![path.to_string_lossy().into_owned()],
            )),
            Self::FinderReveal { path } => Some((
                "/usr/bin/open".into(),
                vec!["-R".into(), path.to_string_lossy().into_owned()],
            )),
            Self::CopyEmail { .. } | Self::Notice { .. } => None,
        }
    }
}

fn short_name(path: &Path) -> String {
    path.file_name()
        .and_then(|n| n.to_str())
        .map(String::from)
        .unwrap_or_else(|| path.to_string_lossy().into_owned())
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3])
            && let Ok(val) = u8::from_str_radix(hex, 16)
        {
            out.push(val);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn home_dir() -> Option<PathBuf> {
    std::env::var_os("HOME").map(PathBuf::from)
}

fn parse_line_anchor(raw: &str) -> (&str, Option<u32>) {
    // Handles `#L123`, `#L123-L145`, `#123`, `:123`, `:123:45`.
    if let Some((path, frag)) = raw.split_once('#') {
        let digits = frag
            .strip_prefix('L')
            .or_else(|| frag.strip_prefix('l'))
            .unwrap_or(frag)
            .split(['-', ':', 'C', 'c'])
            .next()
            .unwrap_or("");
        if let Ok(line) = digits.parse::<u32>()
            && line > 0
        {
            return (path, Some(line));
        }
        return (path, None);
    }
    if let Some((base, rest)) = raw.rsplit_once(':')
        && !base.is_empty()
        && let Ok(n) = rest.parse::<u32>()
        && n > 0
    {
        // Support `path:line:col` by peeling column first if `base` also ends with `:line`.
        if let Some((base2, line_str)) = base.rsplit_once(':')
            && !base2.is_empty()
            && let Ok(line) = line_str.parse::<u32>()
            && line > 0
        {
            return (base2, Some(line));
        }
        return (base, Some(n));
    }
    (raw, None)
}

pub fn parse_local_target(raw: &str, cwd: Option<&str>) -> Option<(PathBuf, Option<u32>)> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(rest) = trimmed.strip_prefix("file://") {
        let without_host = rest.strip_prefix("localhost").unwrap_or(rest);
        let (path_part, line) = parse_line_anchor(without_host);
        let decoded = percent_decode(path_part);
        return Some((PathBuf::from(decoded), line));
    }
    if trimmed.contains("://") || trimmed.starts_with("mailto:") {
        return None;
    }
    let (path_part, line) = parse_line_anchor(trimmed);
    let expanded = if let Some(rest) = path_part.strip_prefix("~/") {
        home_dir()?.join(rest)
    } else if path_part == "~" {
        home_dir()?
    } else if path_part.starts_with('/') {
        PathBuf::from(path_part)
    } else {
        let base = cwd.filter(|c| !c.is_empty())?;
        Path::new(base).join(path_part)
    };
    Some((expanded, line))
}

fn is_audio_ext(ext: &str) -> bool {
    matches!(
        ext,
        "mp3" | "wav" | "m4a" | "aac" | "flac" | "ogg" | "opus" | "aif" | "aiff" | "caf" | "wma"
    )
}

fn is_native_video_ext(ext: &str) -> bool {
    matches!(ext, "mp4" | "mov" | "m4v")
}

fn is_extra_video_ext(ext: &str) -> bool {
    matches!(ext, "mkv" | "webm" | "avi" | "flv" | "wmv" | "ogv")
}

fn is_preview_ext(ext: &str) -> bool {
    matches!(
        ext,
        "png"
            | "jpg"
            | "jpeg"
            | "webp"
            | "gif"
            | "heic"
            | "heif"
            | "bmp"
            | "tif"
            | "tiff"
            | "ico"
            | "icns"
            | "svg"
            | "pdf"
    )
}

fn is_code_or_text_path(path: &Path, ext: &str) -> bool {
    if matches!(
        ext,
        "rs" | "py"
            | "pyi"
            | "ts"
            | "tsx"
            | "js"
            | "jsx"
            | "mjs"
            | "cjs"
            | "c"
            | "h"
            | "cc"
            | "cpp"
            | "cxx"
            | "hpp"
            | "hh"
            | "cu"
            | "cuh"
            | "m"
            | "mm"
            | "swift"
            | "go"
            | "java"
            | "kt"
            | "kts"
            | "rb"
            | "php"
            | "sh"
            | "bash"
            | "zsh"
            | "fish"
            | "sql"
            | "html"
            | "htm"
            | "css"
            | "scss"
            | "sass"
            | "less"
            | "xml"
            | "json"
            | "jsonl"
            | "jsonc"
            | "yaml"
            | "yml"
            | "toml"
            | "ini"
            | "cfg"
            | "conf"
            | "env"
            | "md"
            | "markdown"
            | "mdx"
            | "txt"
            | "log"
            | "csv"
            | "tsv"
            | "diff"
            | "patch"
            | "lock"
            | "cmake"
            | "proto"
            | "graphql"
            | "gql"
            | "nix"
            | "lua"
            | "zig"
            | "v"
            | "sv"
            | "metal"
            | "wgsl"
            | "glsl"
            | "ptx"
            | "plist"
            | "dockerfile"
            | "gitignore"
            | "editorconfig"
            | "vim"
            | "el"
    ) {
        return true;
    }
    if ext.is_empty()
        && let Some(name) = path.file_name().and_then(|n| n.to_str())
    {
        let lower = name.to_ascii_lowercase();
        return matches!(
            lower.as_str(),
            "makefile"
                | "dockerfile"
                | "justfile"
                | "procfile"
                | "gemfile"
                | "rakefile"
                | "readme"
                | "license"
                | "changelog"
                | ".env"
                | ".zshrc"
                | ".bashrc"
                | ".gitconfig"
                | ".gitignore"
        );
    }
    false
}

fn app_installed(app_name: &str) -> bool {
    Path::new("/Applications")
        .join(format!("{app_name}.app"))
        .exists()
        || home_dir().is_some_and(|h| {
            h.join("Applications")
                .join(format!("{app_name}.app"))
                .exists()
        })
}

fn preferred_editor_name(configured: &str) -> String {
    let trimmed = configured.trim();
    if !trimmed.is_empty() && !trimmed.eq_ignore_ascii_case("xcode") {
        return trimmed.to_string();
    }
    for candidate in ["Visual Studio Code", "Cursor", "Zed", "Antigravity IDE"] {
        if app_installed(candidate) {
            return candidate.to_string();
        }
    }
    "TextEdit".into()
}

fn find_cli(candidates: &[&str]) -> Option<String> {
    for c in candidates {
        if let Some(rest) = c.strip_prefix("~/") {
            if let Some(h) = home_dir() {
                let p = h.join(rest);
                if p.is_file() {
                    return Some(p.to_string_lossy().into_owned());
                }
            }
        } else if Path::new(c).is_file() {
            return Some((*c).to_string());
        }
    }
    None
}

fn editor_command(editor: &str, path: &Path, line: Option<u32>) -> (String, Vec<String>) {
    let lower = editor.to_ascii_lowercase();
    let target = match line {
        Some(n) => format!("{}:{n}", path.display()),
        None => path.to_string_lossy().into_owned(),
    };
    if lower.contains("visual studio code") || lower == "code" || lower == "vscode" {
        if let Some(cli) = find_cli(&[
            "/usr/local/bin/code",
            "/opt/homebrew/bin/code",
            "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
        ]) {
            let args = if line.is_some() {
                vec!["--goto".into(), target]
            } else {
                vec![target]
            };
            return (cli, args);
        }
        return (
            "/usr/bin/open".into(),
            vec![
                "-a".into(),
                "Visual Studio Code".into(),
                path.to_string_lossy().into_owned(),
            ],
        );
    }
    if lower.contains("cursor") {
        if let Some(cli) = find_cli(&[
            "~/.local/bin/cursor",
            "/usr/local/bin/cursor",
            "/opt/homebrew/bin/cursor",
        ]) {
            let args = if line.is_some() {
                vec!["--goto".into(), target]
            } else {
                vec![target]
            };
            return (cli, args);
        }
        return (
            "/usr/bin/open".into(),
            vec![
                "-a".into(),
                "Cursor".into(),
                path.to_string_lossy().into_owned(),
            ],
        );
    }
    if lower.contains("zed") {
        if let Some(cli) = find_cli(&[
            "~/.local/bin/zed",
            "/usr/local/bin/zed",
            "/opt/homebrew/bin/zed",
        ]) {
            return (cli, vec![target]);
        }
        return (
            "/usr/bin/open".into(),
            vec![
                "-a".into(),
                "Zed".into(),
                path.to_string_lossy().into_owned(),
            ],
        );
    }
    if lower.contains("antigravity") {
        return (
            "/usr/bin/open".into(),
            vec![
                "-a".into(),
                "Antigravity IDE".into(),
                path.to_string_lossy().into_owned(),
            ],
        );
    }
    (
        "/usr/bin/open".into(),
        vec![
            "-a".into(),
            editor.to_string(),
            path.to_string_lossy().into_owned(),
        ],
    )
}

/// Resolves a URL or file path into a safe, predictable [`OpenPlan`].
pub fn plan_open(raw: &str, cwd: Option<&str>, configured_editor: &str) -> OpenPlan {
    plan_open_with_fs(raw, cwd, configured_editor, true)
}

/// Same as [`plan_open`], with `check_disk = false` for fast hover tooltips without stat calls.
pub fn plan_open_for_tooltip(raw: &str, cwd: Option<&str>, configured_editor: &str) -> OpenPlan {
    plan_open_with_fs(raw, cwd, configured_editor, false)
}

fn plan_open_with_fs(
    raw: &str,
    cwd: Option<&str>,
    configured_editor: &str,
    check_disk: bool,
) -> OpenPlan {
    let trimmed = raw.trim();
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        return OpenPlan::Browser {
            url: trimmed.to_string(),
        };
    }
    if let Some(addr) = trimmed.strip_prefix("mailto:") {
        let clean = addr.split('?').next().unwrap_or(addr).trim();
        return OpenPlan::CopyEmail {
            address: clean.to_string(),
        };
    }
    let Some((path, line)) = parse_local_target(trimmed, cwd) else {
        return OpenPlan::Notice {
            message: format!("Unsupported link: {trimmed}"),
        };
    };

    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();

    // `.app` bundles are directories on macOS; reveal in Finder instead of launching!
    if ext == "app" {
        return OpenPlan::FinderReveal { path };
    }

    if check_disk {
        if !path.exists() {
            if let Some(parent) = path.parent()
                && parent.is_dir()
            {
                return OpenPlan::FinderOpen {
                    path: parent.to_path_buf(),
                };
            }
            return OpenPlan::Notice {
                message: format!("Not found: {}", path.display()),
            };
        }
        if path.is_dir() {
            return OpenPlan::FinderOpen { path };
        }
    } else if ext.is_empty() && trimmed.ends_with('/') {
        return OpenPlan::FinderOpen { path };
    }

    if is_audio_ext(&ext) {
        return OpenPlan::QuickLook { path };
    }
    if is_preview_ext(&ext) {
        return OpenPlan::Preview { path };
    }
    if is_native_video_ext(&ext) {
        return OpenPlan::Video {
            app: if app_installed("IINA") {
                "IINA".into()
            } else {
                "QuickTime Player".into()
            },
            path,
        };
    }
    if is_extra_video_ext(&ext) {
        if app_installed("IINA") {
            return OpenPlan::Video {
                app: "IINA".into(),
                path,
            };
        }
        if app_installed("VLC") {
            return OpenPlan::Video {
                app: "VLC".into(),
                path,
            };
        }
        return OpenPlan::QuickLook { path };
    }
    if is_code_or_text_path(&path, &ext) {
        return OpenPlan::Editor {
            editor: preferred_editor_name(configured_editor),
            path,
            line,
        };
    }
    OpenPlan::FinderReveal { path }
}

/// Finds bare local file paths (`/Users/...`, `~/...`, `/Applications/...`, `/tmp/...`)
/// in a parsed Markdown text run so they become clickable alongside URLs and `[text](url)`.
pub fn find_bare_path_links(run: &str) -> Vec<rune_kit_core::TextLink> {
    let mut out = Vec::new();
    let bytes = run.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        let at_word_start = i == 0
            || matches!(
                bytes[i - 1],
                b' ' | b'\t' | b'\n' | b'(' | b'[' | b'{' | b'"' | b'\'' | b'<'
            );
        if !at_word_start {
            i += 1;
            continue;
        }
        let rest = &run[i..];
        let matched_prefix = rest.starts_with("~/")
            || rest.starts_with("/Users/")
            || rest.starts_with("/Applications/")
            || rest.starts_with("/tmp/")
            || rest.starts_with("/private/tmp/")
            || rest.starts_with("/opt/");
        if !matched_prefix {
            i += 1;
            continue;
        }
        let mut end = i;
        while end < bytes.len() {
            let b = bytes[end];
            if b.is_ascii_whitespace() || matches!(b, b'"' | b'\'' | b'<' | b'>' | b'`') {
                break;
            }
            end += 1;
        }
        // Trim trailing sentence punctuation (`foo.rs.`, `foo.rs,`, `(foo.rs)`).
        while end > i
            && matches!(
                bytes[end - 1],
                b'.' | b',' | b';' | b')' | b']' | b'}' | b'!' | b'?'
            )
        {
            end -= 1;
        }
        // Trim trailing bare colon unless followed by digits (already handled above).
        while end > i && bytes[end - 1] == b':' {
            end -= 1;
        }
        let token = &run[i..end];
        if token.len() >= 4 && token.contains('/') && !token.ends_with('/')
            || token.matches('/').count() >= 2
        {
            out.push(rune_kit_core::TextLink::new(i..end, token.to_string()));
            i = end;
            continue;
        }
        i += 1;
    }
    out
}

/// Executes an [`OpenPlan`] on a background thread (no-op in `cfg!(test)`).
pub fn execute_plan(plan: &OpenPlan) -> Option<String> {
    if cfg!(test) {
        return None;
    }
    match plan {
        OpenPlan::CopyEmail { address } => {
            if let Ok(mut cb) = arboard::Clipboard::new() {
                let _ = cb.set_text(address.clone());
            }
            Some(format!("Copied {address}"))
        }
        OpenPlan::Notice { message } => Some(message.clone()),
        _ => {
            if let Some((prog, args)) = plan.command() {
                std::thread::spawn(move || {
                    let _ = Command::new(&prog)
                        .args(&args)
                        .stdin(Stdio::null())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .spawn();
                });
            }
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn routes_audio_to_quick_look_never_apple_music() {
        for ext in ["mp3", "wav", "m4a", "flac", "ogg", "aac", "aiff"] {
            let plan = plan_open_for_tooltip(
                &format!("file:///tmp/track.{ext}"),
                None,
                "Visual Studio Code",
            );
            assert!(
                matches!(plan, OpenPlan::QuickLook { .. }),
                "expected QuickLook for .{ext}, got {plan:?}"
            );
            let (prog, _) = plan.command().unwrap();
            assert_eq!(prog, "/usr/bin/qlmanage");
        }
    }

    #[test]
    fn routes_images_pdfs_videos_code_apps_archives_and_urls_safely() {
        assert!(matches!(
            plan_open_for_tooltip(
                "https://github.com/Infatoshi/lapis.rs",
                None,
                "Visual Studio Code"
            ),
            OpenPlan::Browser { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("mailto:test@example.com", None, "Visual Studio Code"),
            OpenPlan::CopyEmail { address } if address == "test@example.com"
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/shot.png", None, "Visual Studio Code"),
            OpenPlan::Preview { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/paper.pdf", None, "Visual Studio Code"),
            OpenPlan::Preview { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/demo.mp4", None, "Visual Studio Code"),
            OpenPlan::Video { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip(
                "file:///Users/infatoshi/dev/main.rs#L42-L50",
                None,
                "Visual Studio Code"
            ),
            OpenPlan::Editor { line: Some(42), .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("/Applications/Lapis.app", None, "Visual Studio Code"),
            OpenPlan::FinderReveal { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip(
                "file:///tmp/weights.safetensors",
                None,
                "Visual Studio Code"
            ),
            OpenPlan::FinderReveal { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/archive.dmg", None, "Visual Studio Code"),
            OpenPlan::FinderReveal { .. }
        ));
    }

    #[test]
    fn finds_bare_paths_with_line_numbers_and_ignores_prose_slashes() {
        let text = "Check /Users/infatoshi/dev/main.rs:42 and ~/notes/todo.md, not 10/10 or a/b.";
        let links = find_bare_path_links(text);
        let first = text.find("/Users/infatoshi/dev/main.rs:42").unwrap();
        let second = text.find("~/notes/todo.md").unwrap();
        assert_eq!(
            links,
            vec![
                rune_kit_core::TextLink::new(
                    first..first + "/Users/infatoshi/dev/main.rs:42".len(),
                    "/Users/infatoshi/dev/main.rs:42"
                ),
                rune_kit_core::TextLink::new(
                    second..second + "~/notes/todo.md".len(),
                    "~/notes/todo.md"
                ),
            ]
        );
    }
}
