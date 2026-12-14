use super::*;
use std::{
    cell::RefCell,
    collections::HashMap,
    path::{Path, PathBuf},
    time::{Duration, Instant},
};

#[derive(Default)]
pub(crate) struct Files(RefCell<HashMap<PathBuf, (Instant, bool)>>);
impl Files {
    fn contains(&self, path: &Path) -> bool {
        let mut entries = self.0.borrow_mut();
        let now = Instant::now();
        if let Some(&(time, exists)) = entries.get(path)
            && now.duration_since(time) < Duration::from_secs(5)
        {
            return exists;
        }
        if entries.len() >= 512 {
            entries.clear();
        }
        let exists = path.is_file();
        entries.insert(path.to_owned(), (now, exists));
        exists
    }
}
pub fn card(s: &State, item: &lapis_core::TranscriptItem, width: f32) -> El {
    let path = item.media_path.as_deref().unwrap_or(&item.text);
    let file = Path::new(path);
    let mut body = col()
        .w_full()
        .gap(8.)
        .radius(10.)
        .fill(c(SIDE))
        .px(12.)
        .py(10.);
    if let Some(cache) = &s.images
        && s.files.contains(file)
        && let Some(ext) = file.extension().and_then(|e| e.to_str())
        && matches!(
            ext.to_ascii_lowercase().as_str(),
            "png" | "jpg" | "jpeg" | "webp" | "svg" | "gif"
        )
    {
        let image = cache.file_scaled(file, width, 2.);
        let h = image
            .size()
            .map_or(210., |[w, h]| width * h as f32 / w.max(1) as f32)
            .min(410.);
        body = body.child(
            el().w_full()
                .h(h)
                .pixels_fit(image.pixels(), rune::SurfaceFit::Fit),
        )
    }
    let path = path.to_owned();
    let ext = file
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    let audio = matches!(ext.as_str(), "m4a" | "wav" | "mp3");
    if audio || matches!(ext.as_str(), "mp4" | "mov" | "webm") {
        let mut control = "Play";
        if let Some((playing, player)) = &s.player
            && *playing == path
        {
            if !audio {
                body = body.child(el().w_full().h(300.).video(player, rune::SurfaceFit::Fit));
            }
            if player.is_playing() {
                control = "Pause"
            }
            body = body.child(label(
                format!(
                    "{:.0} s   /   {:.0} s",
                    player.time(),
                    player.duration().unwrap_or_default()
                ),
                13.,
                DIM,
            ));
        }
        let source = path.clone();
        body = body.child(strong(control, 15., ACCENT).on_press(move |s: &mut State| {
            if cfg!(test) || s.desktop.is_none() || !s.files.contains(Path::new(&source)) {
                return;
            }
            if let Some((path, clip)) = &s.player
                && path == &source
            {
                if clip.is_playing() {
                    clip.pause()
                } else {
                    clip.play()
                }
                return;
            }
            let media: rune::MediaSource = source.clone().into();
            let player = if audio {
                rune::Player::audio(media)
            } else {
                rune::Player::new(media)
            };
            if let Some(waker) = &s.wake {
                player.set_waker(waker.clone());
            }
            player.play();
            s.player = Some((source.clone(), player));
        }));
    }
    body.child(
        label(&path, 14., SOFT)
            .truncate_middle()
            .on_press(move |s: &mut State| {
                if s.desktop.is_some() && !cfg!(test) && s.files.contains(Path::new(&path)) {
                    let path = path.clone();
                    std::thread::spawn(move || {
                        std::process::Command::new("qlmanage")
                            .args(["-p", &path])
                            .status()
                    });
                }
            }),
    )
}
#[test]
fn media_stats_cache_hits_and_misses_until_expiry() {
    let files = Files::default();
    let path = std::env::temp_dir().join(format!("lapis-cache-{}", std::process::id()));
    assert!(!files.contains(&path));
    std::fs::File::create_new(&path).unwrap();
    assert!(!files.contains(&path));
    files.0.borrow_mut().get_mut(&path).unwrap().0 -= Duration::from_secs(6);
    assert!(files.contains(&path));
    std::fs::remove_file(&path).unwrap();
    assert!(files.contains(&path));
}
