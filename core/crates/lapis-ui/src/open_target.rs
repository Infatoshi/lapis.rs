//! Smart link and file opener for Lapis.
//!
//! Routes web URLs, `file://` links, and local paths to sensible macOS apps so
//! audio opens in QuickTime Player (never Apple Music), images/PDFs open in
//! Preview, videos open in QuickTime/VLC (never Apple TV), code/logs copy their
//! path for terminal use (never launching VS Code or Xcode), and apps/archives
//! reveal safely in Finder.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OpenPlan {
    /// Open `http://` or `https://` in the system default browser.
    Browser { url: String },
    /// Copy a `mailto:` address to the clipboard instead of launching Apple Mail.
    CopyEmail { address: String },
    /// Copy a code/log/text file path to the clipboard for opening in terminal.
    CopyPath { path: PathBuf },
    /// Play audio in QuickTime Player (or VLC for formats QuickTime cannot decode; never Apple Music).
    Audio { app: String, path: PathBuf },
    /// Open images or PDFs in macOS Preview (never Photos or Books).
    Preview { path: PathBuf },
    /// Play video in QuickTime Player or VLC (never Apple TV).
    Video { app: String, path: PathBuf },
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
            Self::CopyPath { path } => format!("Copy path · {}", short_name(path)),
            Self::Audio { app, path } => format!("Open in {app} · {}", short_name(path)),
            Self::Preview { path } => format!("Open in Preview · {}", short_name(path)),
            Self::Video { app, path } => format!("Open in {app} · {}", short_name(path)),
            Self::FinderOpen { path } => format!("Open folder in Finder · {}", short_name(path)),
            Self::FinderReveal { path } => format!("Reveal in Finder · {}", short_name(path)),
            Self::Notice { message } => message.clone(),
        }
    }

    /// Build the exact OS command (`program`, `args`) for this plan, if it spawns a process.
    pub fn command(&self) -> Option<(String, Vec<String>)> {
        match self {
            Self::Browser { url } => Some(("/usr/bin/open".into(), vec![url.clone()])),
            Self::Audio { app, path } | Self::Video { app, path } => Some((
                "/usr/bin/open".into(),
                vec![
                    "-a".into(),
                    app.clone(),
                    path.to_string_lossy().into_owned(),
                ],
            )),
            Self::Preview { path } => Some((
                "/usr/bin/open".into(),
                vec![
                    "-a".into(),
                    "Preview".into(),
                    path.to_string_lossy().into_owned(),
                ],
            )),
            Self::FinderOpen { path } => Some((
                "/usr/bin/open".into(),
                vec![path.to_string_lossy().into_owned()],
            )),
            Self::FinderReveal { path } => Some((
                "/usr/bin/open".into(),
                vec!["-R".into(), path.to_string_lossy().into_owned()],
            )),
            Self::CopyEmail { .. } | Self::CopyPath { .. } | Self::Notice { .. } => None,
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

fn strip_line_anchor(raw: &str) -> &str {
    // Strips `#L123`, `#L123-L145`, `#123`, `:123`, `:123:45`.
    if let Some((path, _)) = raw.split_once('#') {
        return path;
    }
    if let Some((base, rest)) = raw.rsplit_once(':')
        && !base.is_empty()
        && let Ok(n) = rest.parse::<u32>()
        && n > 0
    {
        if let Some((base2, line_str)) = base.rsplit_once(':')
            && !base2.is_empty()
            && let Ok(line) = line_str.parse::<u32>()
            && line > 0
        {
            return base2;
        }
        return base;
    }
    raw
}

pub fn parse_local_target(raw: &str, cwd: Option<&str>) -> Option<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    if let Some(rest) = trimmed.strip_prefix("file://") {
        let without_host = rest.strip_prefix("localhost").unwrap_or(rest);
        let path_part = strip_line_anchor(without_host);
        return Some(PathBuf::from(percent_decode(path_part)));
    }
    if trimmed.contains("://") || trimmed.starts_with("mailto:") {
        return None;
    }
    let path_part = strip_line_anchor(trimmed);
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
    Some(expanded)
}

fn is_native_audio_ext(ext: &str) -> bool {
    matches!(
        ext,
        "mp3" | "wav" | "m4a" | "aac" | "flac" | "aif" | "aiff" | "caf"
    )
}

fn is_extra_audio_ext(ext: &str) -> bool {
    matches!(ext, "ogg" | "opus" | "wma")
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

/// Resolves a URL or file path into a safe, predictable [`OpenPlan`].
pub fn plan_open(raw: &str, cwd: Option<&str>) -> OpenPlan {
    plan_open_with_fs(raw, cwd, true)
}

/// Same as [`plan_open`], with `check_disk = false` for fast hover tooltips without stat calls.
pub fn plan_open_for_tooltip(raw: &str, cwd: Option<&str>) -> OpenPlan {
    plan_open_with_fs(raw, cwd, false)
}

fn plan_open_with_fs(raw: &str, cwd: Option<&str>, check_disk: bool) -> OpenPlan {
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
    let Some(path) = parse_local_target(trimmed, cwd) else {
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

    if is_code_or_text_path(&path, &ext) {
        return OpenPlan::CopyPath { path };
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

    if is_native_audio_ext(&ext) {
        return OpenPlan::Audio {
            app: "QuickTime Player".into(),
            path,
        };
    }
    if is_extra_audio_ext(&ext) {
        return OpenPlan::Audio {
            app: if app_installed("VLC") {
                "VLC".into()
            } else {
                "QuickTime Player".into()
            },
            path,
        };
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
        return OpenPlan::Video {
            app: if app_installed("IINA") {
                "IINA".into()
            } else if app_installed("VLC") {
                "VLC".into()
            } else {
                "QuickTime Player".into()
            },
            path,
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
        while end > i && bytes[end - 1] == b':' {
            end -= 1;
        }
        let token = &run[i..end];
        if (token.len() >= 4 && token.contains('/') && !token.ends_with('/'))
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
        OpenPlan::CopyPath { path } => {
            let text = path.to_string_lossy().into_owned();
            if let Ok(mut cb) = arboard::Clipboard::new() {
                let _ = cb.set_text(text.clone());
            }
            Some(format!("Copied {text}"))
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
    fn routes_audio_to_quicktime_never_apple_music() {
        for ext in ["mp3", "wav", "m4a", "flac", "aac", "aiff"] {
            let plan = plan_open_for_tooltip(&format!("file:///tmp/track.{ext}"), None);
            assert!(
                matches!(&plan, OpenPlan::Audio { app, .. } if app == "QuickTime Player"),
                "expected QuickTime Player for .{ext}, got {plan:?}"
            );
            let (prog, args) = plan.command().unwrap();
            assert_eq!(prog, "/usr/bin/open");
            assert_eq!(&args[..2], ["-a", "QuickTime Player"]);
        }
    }

    #[test]
    fn routes_images_pdfs_videos_code_apps_archives_and_urls_safely() {
        assert!(matches!(
            plan_open_for_tooltip("https://github.com/Infatoshi/lapis.rs", None),
            OpenPlan::Browser { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("mailto:test@example.com", None),
            OpenPlan::CopyEmail { address } if address == "test@example.com"
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/shot.png", None),
            OpenPlan::Preview { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/paper.pdf", None),
            OpenPlan::Preview { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/demo.mp4", None),
            OpenPlan::Video { .. }
        ));
        // Code and logs copy their path for terminal use instead of opening an IDE.
        assert!(matches!(
            plan_open_for_tooltip("file:///Users/infatoshi/dev/main.rs#L42-L50", None),
            OpenPlan::CopyPath { path } if path == Path::new("/Users/infatoshi/dev/main.rs")
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/run.log", None),
            OpenPlan::CopyPath { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("/Applications/Lapis.app", None),
            OpenPlan::FinderReveal { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/weights.safetensors", None),
            OpenPlan::FinderReveal { .. }
        ));
        assert!(matches!(
            plan_open_for_tooltip("file:///tmp/archive.dmg", None),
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
