use super::*;
use std::{
    collections::VecDeque,
    fs, io,
    os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    sync::mpsc,
};
fn target(dir: &Path, name: &str) -> io::Result<PathBuf> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)?;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let path = dir.join(format!("{now}-{}", name.replace(char::is_whitespace, "_")));
    Ok(path)
}
fn create(path: &Path) -> io::Result<fs::File> {
    fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .mode(0o600)
        .open(path)
}
fn copy(dir: &Path, path: &Path) -> io::Result<PathBuf> {
    let mut file = fs::File::open(path)?;
    if !file.metadata()?.is_file() {
        return Err(io::Error::other("Drop a regular file"));
    }
    let path = target(dir, &path.file_name().unwrap_or_default().to_string_lossy())?;
    // APFS clones are exclusive and independent of later source edits. A
    // hard link would share both data and permissions with the original.
    #[cfg(target_os = "macos")]
    if fs::metadata(dir)?.permissions().mode() & 0o077 == 0
        && rustix::fs::fclonefileat(
            &file,
            rustix::fs::CWD,
            &path,
            rustix::fs::CloneFlags::NOOWNERCOPY,
        )
        .is_ok()
    {
        return finish(
            path.clone(),
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)),
        );
    }
    let mut out = create(&path)?;
    finish(path, io::copy(&mut file, &mut out).map(|_| ()))
}
fn finish(path: PathBuf, result: io::Result<()>) -> io::Result<PathBuf> {
    if let Err(error) = result {
        let _ = fs::remove_file(path);
        return Err(error);
    }
    Ok(path)
}
fn save(dir: &Path, img: arboard::ImageData<'_>) -> io::Result<PathBuf> {
    let path = target(dir, "clipboard.png")?;
    let out = create(&path)?;
    finish(path, encode(out, img))
}
fn encode(out: fs::File, img: arboard::ImageData<'_>) -> io::Result<()> {
    let mut encoder = png::Encoder::new(out, img.width as u32, img.height as u32);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    let mut writer = encoder.write_header()?;
    writer.write_image_data(&img.bytes)?;
    writer.finish()?;
    Ok(())
}

fn primary_image(kind: &str) -> bool {
    matches!(
        kind,
        "public.png"
            | "public.tiff"
            | "public.jpeg"
            | "public.heic"
            | "com.compuserve.gif"
            | "public.image"
    )
}
fn clipboard(dir: &Path) -> Result<Event, String> {
    let mut board = arboard::Clipboard::new().map_err(|e| e.to_string())?;
    #[cfg(target_os = "macos")]
    let primary = objc2_app_kit::NSPasteboard::generalPasteboard()
        .types()
        .and_then(|types| types.firstObject())
        .map(|kind| kind.to_string())
        .unwrap_or_default();
    #[cfg(not(target_os = "macos"))]
    let primary = String::new();
    if !primary_image(&primary)
        && let Ok(text) = board.get_text()
        && !text.is_empty()
    {
        return Ok(Event::PastedText(text));
    }
    match board.get_image() {
        Ok(img) => Ok(Event::Attached(save(dir, img).map_err(|e| e.to_string()))),
        Err(e) => board
            .get_text()
            .map(Event::PastedText)
            .map_err(|_| e.to_string()),
    }
}
enum Upload {
    Drop(PathBuf),
    Clipboard,
}

// One ordered file queue independent of the socket and view threads.
pub(super) struct Worker {
    jobs: mpsc::Sender<Upload>,
    pub events: mpsc::Receiver<Event>,
    owners: VecDeque<String>,
}
impl Worker {
    pub fn start(dir: PathBuf, wake: Waker) -> Self {
        Self::with_clipboard(dir, wake, clipboard)
    }
    fn with_clipboard(
        dir: PathBuf,
        wake: Waker,
        read: impl Fn(&Path) -> Result<Event, String> + Send + 'static,
    ) -> Self {
        let (jobs, rx) = mpsc::channel();
        let (tx, events) = mpsc::channel();
        std::thread::spawn(move || {
            for job in rx {
                let event = match job {
                    Upload::Drop(path) => {
                        Event::Attached(copy(&dir, &path).map_err(|e| e.to_string()))
                    }
                    Upload::Clipboard => read(&dir).unwrap_or_else(|e| Event::Attached(Err(e))),
                };
                if tx.send(event).is_err() {
                    break;
                }
                wake();
            }
        });
        Self {
            jobs,
            events,
            owners: VecDeque::new(),
        }
    }
}
impl State {
    fn enqueue(&mut self, job: Upload) -> bool {
        let Some(worker) = self.uploads.as_mut() else {
            return false;
        };
        if worker.jobs.send(job).is_err() {
            return false;
        }
        self.notice.clear();
        worker.owners.push_back(self.data.selected.clone());
        true
    }
    pub(super) fn attaching(&self) -> bool {
        self.uploads
            .as_ref()
            .is_some_and(|worker| worker.owners.contains(&self.data.selected))
    }
    pub(super) fn attach(&mut self, file: Result<PathBuf, String>) {
        self.finish_upload(file.map(|path| format!("@{} ", path.display())))
    }
    pub(super) fn finish_upload(&mut self, result: Result<String, String>) {
        let owner = self.uploads.as_mut().and_then(|w| w.owners.pop_front());
        match result {
            Ok(text) => {
                let editor = if let Some(id) = owner
                    && id != self.data.selected
                {
                    self.drafts.entry(id).or_default()
                } else {
                    &mut self.editor
                };
                editor.paste(&text);
            }
            Err(e) => self.notice = e,
        }
    }
    pub fn paste_image(&mut self) -> bool {
        self.enqueue(Upload::Clipboard)
    }
    pub fn drop_files(&mut self, paths: &[PathBuf], tx: &mut Tx) {
        for path in paths {
            self.enqueue(Upload::Drop(path.clone()));
        }
        tx.focus("composer", false)
    }
}

#[test]
fn file_and_image_uploads_stay_in_the_private_directory() {
    use std::os::unix::fs::PermissionsExt;
    let dir = std::env::temp_dir().join(format!("lapis-ui-uploads-{}", std::process::id()));
    fs::create_dir(&dir).unwrap();
    let image = arboard::ImageData {
        width: 1,
        height: 1,
        bytes: std::borrow::Cow::Borrowed(&[50, 80, 100, 255]),
    };
    let png = save(&dir, image).unwrap();
    let duplicate = copy(&dir, &png).unwrap();
    let bytes = fs::read(&png).unwrap();
    assert!(bytes.starts_with(b"\x89PNG"));
    assert_eq!(bytes, fs::read(&duplicate).unwrap());
    assert_eq!(
        fs::metadata(&png).unwrap().permissions().mode() & 0o777,
        0o600
    );
    let mut s = State::new();
    s.attach(Ok(duplicate.clone()));
    assert_eq!(s.editor.text, format!("@{} ", duplicate.display()));
    fs::remove_dir_all(dir).unwrap();
}
#[test]
fn worker_keeps_drop_in_original_draft_and_private_copy() {
    let dir = std::env::temp_dir().join(format!("lapis-worker-{}", std::process::id()));
    fs::DirBuilder::new().mode(0o700).create(&dir).unwrap();
    let source = dir.join("screen recording");
    fs::write(&source, b"before").unwrap();
    let mut s = State::new();
    s.data.selected = "first".into();
    let (tx, rx) = mpsc::channel();
    s.uploads = Some(Worker::start(
        dir.clone(),
        std::sync::Arc::new(move || {
            tx.send(std::thread::current().id()).unwrap();
        }),
    ));
    assert!(s.enqueue(Upload::Drop(source.clone())));
    assert_eq!(s.status(), "Attaching…");
    s.swap_editor("second");
    s.data.selected = "second".into();
    assert_ne!(
        rx.recv_timeout(Duration::from_secs(3)).unwrap(),
        std::thread::current().id()
    );
    let Event::Attached(Ok(path)) = s.uploads.as_ref().unwrap().events.recv().unwrap() else {
        panic!()
    };
    fs::write(&source, b"after").unwrap();
    assert_eq!(fs::read(&path).unwrap(), b"before");
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    s.attach(Ok(path.clone()));
    assert_eq!(s.drafts["first"].text, format!("@{} ", path.display()));
    assert!(s.editor.text.is_empty() && !s.attaching());
    fs::remove_dir_all(dir).unwrap();
}
#[test]
fn clipboard_prefers_text_for_rich_content() {
    for kind in [
        "public.utf8-plain-text",
        "public.rtf",
        "public.html",
        "com.microsoft.Excel.Sheet.12",
        "",
    ] {
        assert!(!primary_image(kind));
    }
    assert!(primary_image("public.png") && primary_image("public.tiff"));
}
#[test]
fn clipboard_worker_encodes_png_and_delivers_text_without_reading_system_clipboard() {
    let dir = std::env::temp_dir().join(format!("lapis-clipboard-{}", std::process::id()));
    let ui = std::thread::current().id();
    let worker = Worker::with_clipboard(dir.clone(), std::sync::Arc::new(|| {}), move |dir| {
        assert_ne!(ui, std::thread::current().id());
        if dir.exists() {
            return Ok(Event::PastedText("one\ttwo".into()));
        }
        let image = arboard::ImageData {
            width: 1,
            height: 1,
            bytes: std::borrow::Cow::Borrowed(&[8, 16, 32, 255]),
        };
        Ok(Event::Attached(save(dir, image).map_err(|e| e.to_string())))
    });
    let mut state = State::new();
    state.uploads = Some(worker);
    for _ in 0..2 {
        assert!(state.paste_image());
    }
    let recv = |s: &State| {
        s.uploads
            .as_ref()
            .unwrap()
            .events
            .recv_timeout(Duration::from_secs(3))
            .unwrap()
    };
    let Event::Attached(Ok(path)) = recv(&state) else {
        panic!()
    };
    assert!(fs::read(&path).unwrap().starts_with(b"\x89PNG"));
    state.attach(Ok(path.clone()));
    assert!(state.attaching());
    let Event::PastedText(text) = recv(&state) else {
        panic!()
    };
    state.finish_upload(Ok(text));
    assert_eq!(state.editor.text, format!("@{} one\ttwo", path.display()));
    assert!(!state.attaching());
    fs::remove_dir_all(dir).unwrap();
}
