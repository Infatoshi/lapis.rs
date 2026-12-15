//! The read path is shared by desktop and snapshots. Only a desktop worker can
//! receive an action. Nothing from the transport is ever retried as a write.
use lapis_core::{
    CategoryMetaDto, DaemonRequest as Q, DaemonResponse as R, HarnessCatalogDto, SessionInfo,
    TranscriptItem,
};
use rune::Waker;
use std::{
    collections::HashMap,
    io::{self, BufRead, BufReader},
    os::unix::net::UnixStream,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{self, Receiver, Sender},
    },
    thread,
    time::{Duration, Instant},
};

type Frame = Arc<lapis_core::RenderFrameDto>;

mod client;
#[cfg(test)]
mod permissions;
use client::{ActionClient, Query, ReadOnlyClient};
#[cfg(test)]
pub fn read(q: Q) -> io::Result<R> {
    ReadOnlyClient::request(Query::try_from(q)?)
}

#[derive(Default, PartialEq)]
pub struct History {
    pub items: Vec<TranscriptItem>,
    pub total: usize,
    pub thought: String,
    pub live_reply: String,
    pub started: u64,
    pub steps: u32,
    pub terminal: Option<Frame>,
    pub error: String,
}

#[derive(Default, PartialEq)]
pub struct Snapshot {
    pub frames_only: bool,
    pub transcript_only: bool,
    pub sessions: Vec<SessionInfo>,
    pub categories: Vec<CategoryMetaDto>,
    pub selected: String,
    pub history: History,
    pub peer: Option<Frame>,
}

fn catalog(client: &ActionClient) -> io::Result<(Vec<HarnessCatalogDto>, Vec<String>)> {
    let R::HarnessModels {
        harnesses,
        ssh_hosts,
    } = client.request(&Q::ListHarnessModels)?
    else {
        return Err(io::Error::other("Missing catalog"));
    };
    Ok((harnesses, ssh_hosts))
}

#[derive(Default, Clone, PartialEq)]
pub struct Selection {
    pub prefer_working: bool,
    pub id: String,
    pub terminal: bool,
    pub streaming: bool,
    pub limit: usize,
    pub peer: Option<String>,
}
pub fn snapshot() -> io::Result<Snapshot> {
    snapshot_at(
        &lapis_core::default_socket_path(),
        &Selection {
            prefer_working: true,
            ..Default::default()
        },
        Duration::from_secs(6),
    )
}

/// Fast synchronous first-frame seed for interactive startup so the window
/// opens with the live session list already populated instead of flashing empty.
pub fn seed_snapshot() -> io::Result<Snapshot> {
    snapshot_at(
        &lapis_core::default_socket_path(),
        &Selection::default(),
        Duration::from_millis(250),
    )
}

fn snapshot_at(socket: &std::path::Path, sel: &Selection, timeout: Duration) -> io::Result<Snapshot> {
    let mut data = list_at_timeout(socket, sel, timeout)?;
    if let Some(item) = data.sessions.iter().find(|x| x.id == data.selected)
        && !item.conversation_path.is_empty()
        && let Ok(parsed) = lapis_core::parse_transcript_file(
            std::path::Path::new(&item.conversation_path),
            Some(&item.harness),
            0,
        )
    {
        let mut items = parsed.items;
        let total = items.len();
        data.history = History {
            total,
            items: items.split_off(total.saturating_sub(128)),
            thought: parsed.live_thought,
            started: parsed.work_started_at_ms,
            steps: parsed.active_step_count,
            ..Default::default()
        };
    }
    Ok(data)
}

fn list_at(socket: &std::path::Path, sel: &Selection) -> io::Result<Snapshot> {
    list_at_timeout(socket, sel, Duration::from_secs(6))
}

fn list_at_timeout(
    socket: &std::path::Path,
    sel: &Selection,
    timeout: Duration,
) -> io::Result<Snapshot> {
    let R::Sessions {
        sessions,
        mut categories,
        focused_id,
        ..
    } = ReadOnlyClient::request_at_timeout(socket, Query::List, timeout)?
    else {
        return Err(io::Error::other("Missing session list"));
    };
    for item in &sessions {
        if !categories.iter().any(|cat| cat.name == item.category) {
            categories.push(CategoryMetaDto {
                name: item.category.clone(),
                color: item.category_color.clone(),
            });
        }
    }
    let active = sessions
        .iter()
        .find(|x| x.id == sel.id)
        .or_else(|| {
            sessions.iter().find(|x| {
                Some(&x.id) == focused_id.as_ref() && (!sel.prefer_working || x.status == "working")
            })
        })
        .or_else(|| {
            sessions
                .iter()
                .find(|x| x.status == "working" && x.view_mode == "thread")
        })
        .or_else(|| sessions.iter().find(|x| Some(&x.id) == focused_id.as_ref()))
        .or_else(|| sessions.iter().find(|x| x.view_mode == "thread"))
        .or_else(|| sessions.first());
    let selected = active.map(|x| x.id.clone()).unwrap_or_default();
    Ok(Snapshot {
        selected,
        sessions,
        categories,
        ..Default::default()
    })
}

#[derive(Default)]
struct PollCache {
    listed: Option<(Selection, Instant)>,
    panes: HashMap<String, (u64, Frame)>,
}

impl PollCache {
    fn frames_only(&self, sel: &Selection, now: Instant) -> bool {
        (sel.terminal || sel.peer.is_some())
            && !sel.id.is_empty()
            && self.listed.as_ref().is_some_and(|(last, at)| {
                last.id == sel.id
                    && last.terminal == sel.terminal
                    && last.limit == sel.limit
                    && last.peer == sel.peer
                    && now.duration_since(*at) < Duration::from_millis(1500)
            })
    }
    fn transcript_only(&self, sel: &Selection, now: Instant) -> bool {
        !sel.terminal
            && sel.streaming
            && sel.peer.is_none()
            && !sel.id.is_empty()
            && self.listed.as_ref().is_some_and(|(last, at)| {
                last.id == sel.id
                    && last.terminal == sel.terminal
                    && last.limit == sel.limit
                    && last.peer == sel.peer
                    && now.duration_since(*at) < Duration::from_millis(1200)
            })
    }
    fn render(&mut self, id: &str, request: impl FnOnce(&Q) -> io::Result<R>) -> io::Result<Frame> {
        let since_revision = self.panes.get(id).map(|v| v.0);
        let reply = request(&Q::Render {
            id: id.to_owned(),
            since_revision,
        })?;
        if let R::Rendered {
            id: returned,
            revision,
            unchanged,
            frame,
            ..
        } = reply
            && returned == id
        {
            if unchanged && since_revision == Some(revision) {
                return Ok(self.panes[id].1.clone());
            }
            if let Some(frame) = frame {
                let frame = Arc::new(frame);
                self.panes.insert(returned, (revision, frame.clone()));
                return Ok(frame);
            }
        }
        self.panes.remove(id);
        Err(io::Error::other("Missing terminal frame"))
    }

    fn load(&mut self, sel: &Selection, client: &ActionClient) -> io::Result<Snapshot> {
        let now = Instant::now();
        let mut snapshot = if self.frames_only(sel, now) {
            Snapshot {
                selected: sel.id.clone(),
                frames_only: true,
                ..Default::default()
            }
        } else if self.transcript_only(sel, now) {
            Snapshot {
                selected: sel.id.clone(),
                transcript_only: true,
                ..Default::default()
            }
        } else {
            let snapshot = list_at(client.socket_path(), sel)?;
            self.listed = (snapshot.selected == sel.id).then(|| (sel.clone(), now));
            self.panes.retain(|id, _| {
                (sel.terminal && id == &snapshot.selected) || Some(id) == sel.peer.as_ref()
            });
            snapshot
        };
        let history = &mut snapshot.history;
        let id = snapshot.selected.clone();
        if sel.terminal && !id.is_empty() {
            match self.render(&id, |q| client.request(q)) {
                Ok(frame) => history.terminal = Some(frame),
                Err(error) => history.error = error.to_string(),
            }
        } else if !snapshot.frames_only && !id.is_empty() {
            let q = Q::Transcript {
                id,
                max_items: Some(sel.limit.max(128)),
            };
            match client.request(&q) {
                Ok(R::Transcript {
                    items,
                    total_items,
                    live_thought,
                    live_reply,
                    work_started_at_ms,
                    active_step_count,
                    terminal_error,
                    ..
                }) => {
                    *history = History {
                        items,
                        total: total_items,
                        thought: live_thought,
                        live_reply,
                        started: work_started_at_ms,
                        steps: active_step_count,
                        error: terminal_error,
                        ..History::default()
                    };
                }
                Err(e) => history.error = e.to_string(),
                _ => history.error = "Unexpected transcript response".into(),
            }
        }
        if let Some(peer) = &sel.peer {
            snapshot.peer = self.render(peer, |q| client.request(q)).ok();
        }
        Ok(snapshot)
    }
}

pub enum Event {
    Attached(Result<std::path::PathBuf, String>),
    PastedText(String),
    PickedFolder(std::path::PathBuf),
    Refresh(Selection, Box<io::Result<Snapshot>>),
    Catalog(Vec<HarnessCatalogDto>, Vec<String>),
    Done(Box<Q>, Box<io::Result<R>>),
    Voice(Option<f32>),
}
pub enum Job {
    Read(Selection),
    Action(Box<Q>),
}
pub struct Desktop {
    pub jobs: Sender<Job>,
    pub events: Receiver<Event>,
}

impl Desktop {
    pub fn start(wake: Waker, level: rune::Live<f32>, focused: Arc<AtomicBool>) -> Option<Self> {
        let client = ActionClient::interactive()?;
        Some(Self::start_with_client(
            client,
            wake,
            Some((level, focused)),
        ))
    }

    #[cfg(test)]
    pub fn start_test_socket(socket: std::path::PathBuf, wake: Waker) -> Self {
        Self::start_with_client(ActionClient::for_socket(socket), wake, None)
    }

    fn start_with_client(
        client: ActionClient,
        wake: Waker,
        phonon: Option<(rune::Live<f32>, Arc<AtomicBool>)>,
    ) -> Self {
        let (jobs, rx) = mpsc::channel();
        let (tx, events) = mpsc::channel();
        if let Some((level, focused)) = phonon {
            let voice = tx.clone();
            let pulse = wake.clone();
            thread::spawn(move || listen(voice, pulse, level, focused));
        }
        thread::spawn(move || {
            let mut catalog_loaded = false;
            let mut cache = PollCache::default();
            let mut last_config = None;
            let mut connected = false;
            while let Ok(job) = rx.recv() {
                let event = match job {
                    Job::Read(sel) => {
                        let result = if connected {
                            cache.load(&sel, &client)
                        } else {
                            client.connect().and_then(|_| cache.load(&sel, &client))
                        };
                        connected = result.is_ok();
                        if !connected {
                            cache = PollCache::default();
                        }
                        Event::Refresh(sel, Box::new(result))
                    }
                    Job::Action(q) => {
                        if matches!(
                            *q,
                            Q::RestartSession { .. }
                                | Q::Kill { .. }
                                | Q::ReopenClosed
                                | Q::SwitchHarness { .. }
                        ) {
                            cache = PollCache::default();
                        } else if matches!(
                            *q,
                            Q::SendPrompt { .. }
                                | Q::SendNow { .. }
                                | Q::Interrupt { .. }
                                | Q::SetModel { .. }
                        ) {
                            cache.listed = None;
                        }
                        let response = client.request(&q);
                        Event::Done(q, Box::new(response))
                    }
                };
                if tx.send(event).is_err() {
                    break;
                }
                wake();
                if connected
                    && last_config.is_none_or(|t: Instant| t.elapsed() >= Duration::from_secs(3))
                {
                    let request = Q::GetConfig;
                    let result = client.request(&request);
                    last_config = Some(Instant::now());
                    if tx
                        .send(Event::Done(Box::new(request), Box::new(result)))
                        .is_err()
                    {
                        break;
                    }
                    wake();
                }
                if connected
                    && !catalog_loaded
                    && let Ok((groups, hosts)) = catalog(&client)
                {
                    catalog_loaded = true;
                    if tx.send(Event::Catalog(groups, hosts)).is_err() {
                        break;
                    }
                    wake();
                }
            }
        });
        Self { jobs, events }
    }
}

// Passive Phonon listener. No capture commands, audio, or dictation text.
fn listen(tx: Sender<Event>, wake: Waker, live: rune::Live<f32>, focused: Arc<AtomicBool>) {
    let Some(home) = std::env::var_os("HOME") else {
        return;
    };
    let path =
        std::path::PathBuf::from(home).join("Library/Application Support/Phonon/capture.sock");
    loop {
        if let Ok(mut socket) = UnixStream::connect(&path) {
            use std::io::Write;
            let _ = writeln!(
                socket,
                "{}",
                serde_json::json!({"op":"hello","v":1,"client":"lapis-rune"})
            );
            read_levels(socket, &tx, &wake, &live, &focused);
            if tx.send(Event::Voice(None)).is_err() {
                return;
            }
            wake();
        }
        thread::sleep(Duration::from_secs(4));
    }
}
fn read_levels(
    socket: UnixStream,
    tx: &Sender<Event>,
    wake: &Waker,
    live: &rune::Live<f32>,
    focused: &AtomicBool,
) {
    let mut listening = false;
    for line in BufReader::new(socket).lines().map_while(Result::ok) {
        let Ok(obj) = serde_json::from_str::<serde_json::Value>(&line) else {
            continue;
        };
        let level = match obj["op"].as_str() {
            Some("dictation.state") => {
                listening = focused.load(Ordering::Acquire)
                    && matches!(
                        obj["mode"].as_str(),
                        Some("listening" | "recording" | "active")
                    );
                live.set(0.08);
                listening.then_some(0.08)
            }
            Some("level") if listening && focused.load(Ordering::Acquire) => {
                live.set(obj["level"].as_f64().unwrap_or_default().clamp(0., 1.) as f32);
                continue;
            }
            Some("cancelled" | "final" | "error") => {
                listening = false;
                None
            }
            _ => continue,
        };
        if tx.send(Event::Voice(level)).is_err() {
            return;
        }
        wake();
    }
}
#[test]
fn phonon_levels_do_not_enqueue_view_rebuilds() {
    use std::io::Write;
    let (mut producer, consumer) = UnixStream::pair().unwrap();
    for msg in [
        r#"{"op":"dictation.state","mode":"listening"}"#,
        r#"{"op":"level","level":0.24}"#,
        r#"{"op":"level","level":0.75}"#,
        r#"{"op":"final"}"#,
    ] {
        writeln!(producer, "{msg}").unwrap();
    }
    drop(producer);
    let (tx, rx) = mpsc::channel();
    let level = rune::Live::new(0.);
    let wake: Waker = std::sync::Arc::new(|| {});
    read_levels(consumer, &tx, &wake, &level, &AtomicBool::new(true));
    assert_eq!(level.get(), 0.75);
    assert!(matches!(rx.try_recv(), Ok(Event::Voice(Some(_)))));
    assert!(matches!(rx.try_recv(), Ok(Event::Voice(None))));
    assert!(rx.try_recv().is_err());
}
#[test]
fn split_poll_reuses_each_pane_and_throttles_list() {
    let sel = Selection {
        terminal: true,
        id: "a".into(),
        peer: Some("b".into()),
        ..Default::default()
    };
    let now = Instant::now();
    let mut cache = PollCache::default();
    assert!(!cache.frames_only(&sel, now));
    cache.listed = Some((sel.clone(), now));
    assert!(cache.frames_only(&sel, now + Duration::from_millis(1499)));
    assert!(!cache.frames_only(&sel, now + Duration::from_millis(1500)));
    assert!(!cache.frames_only(
        &Selection {
            id: "other".into(),
            ..sel.clone()
        },
        now
    ));
    let mut s = crate::State::new();
    crate::scenes::terminal(&mut s);
    let source = s.data.history.terminal.unwrap();
    for (id, revision) in [("a", 7), ("b", 12)] {
        cache
            .render(id, |q| {
                assert!(matches!(
                    q,
                    Q::Render {
                        since_revision: None,
                        ..
                    }
                ));
                Ok(R::Rendered {
                    id: id.into(),
                    revision,
                    unchanged: false,
                    alive: true,
                    frame: Some((*source).clone()),
                })
            })
            .unwrap();
    }
    for (id, rev) in [("a", 7), ("b", 12)] {
        let old = cache.panes[id].1.clone();
        let same = cache
            .render(id, |q| {
                assert!(matches!(q,Q::Render{since_revision:Some(r),..} if *r==rev));
                Ok(R::Rendered {
                    id: id.into(),
                    revision: rev,
                    unchanged: true,
                    alive: true,
                    frame: None,
                })
            })
            .unwrap();
        assert!(Arc::ptr_eq(&old, &same));
    }
}
