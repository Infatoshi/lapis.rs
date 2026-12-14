use crate::{State, build, daemon::Desktop};
use lapis_core::{DaemonRequest as Q, DaemonResponse as R, TranscriptKind};
use rune::{Env, Key, KeyEvent, Mods, Runtime, Waker};
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    os::unix::net::UnixStream,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::Arc,
    thread,
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

struct IsolatedDaemon {
    dir: PathBuf,
    sock: PathBuf,
    child: Child,
}

impl IsolatedDaemon {
    fn start(tag: &str) -> Self {
        let ms = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_millis() % 1_000_000)
            .unwrap_or(0);
        // Keep Unix socket path well under macOS's 104-byte sun_path limit.
        let dir = PathBuf::from("/tmp").join(format!("lp-{tag}-{}-{ms}", std::process::id()));
        fs::create_dir_all(&dir).expect("create isolated e2e dir");
        let sock = dir.join("lapisd.sock");
        let bin = locate_or_build_lapisd();
        let child = Command::new(&bin)
            .arg("--socket")
            .arg(&sock)
            .arg("daemon")
            .env("LAPIS_NEXT_HOME", &dir)
            .env("LAPIS_NEXT_DISABLE_MIRROR", "1")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap_or_else(|e| panic!("spawn lapisd ({}): {e}", bin.display()));

        let guard = Self { dir, sock, child };
        let deadline = Instant::now() + Duration::from_secs(10);
        while Instant::now() < deadline {
            if matches!(rpc(&guard.sock, &Q::Ping), Ok(R::Pong { .. })) {
                return guard;
            }
            thread::sleep(Duration::from_millis(30));
        }
        panic!(
            "isolated lapisd failed to start at {}",
            guard.sock.display()
        );
    }
}

impl Drop for IsolatedDaemon {
    fn drop(&mut self) {
        let _ = rpc(&self.sock, &Q::Shutdown);
        for _ in 0..20 {
            if let Ok(Some(_)) = self.child.try_wait() {
                break;
            }
            thread::sleep(Duration::from_millis(25));
        }
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn locate_or_build_lapisd() -> PathBuf {
    if let Ok(explicit) = std::env::var("LAPIS_DAEMON_BIN") {
        let p = PathBuf::from(explicit);
        if p.is_file() {
            return p;
        }
    }
    if let Ok(exe) = std::env::current_exe()
        && let Some(target_profile_dir) = exe.parent().and_then(Path::parent)
    {
        let candidate = target_profile_dir.join("lapisd");
        if candidate.is_file() {
            return candidate;
        }
    }
    let manifest_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    let workspace_dir = manifest_dir
        .parent()
        .and_then(Path::parent)
        .expect("core workspace dir");
    let status = Command::new("cargo")
        .args(["build", "--bin", "lapisd"])
        .current_dir(workspace_dir)
        .status()
        .expect("invoke cargo build --bin lapisd");
    assert!(status.success(), "cargo build --bin lapisd failed");
    let built = workspace_dir.join("target/debug/lapisd");
    assert!(
        built.is_file(),
        "expected built lapisd at {}",
        built.display()
    );
    built
}

fn rpc(sock: &Path, req: &Q) -> std::io::Result<R> {
    let mut stream = UnixStream::connect(sock)?;
    stream.set_read_timeout(Some(Duration::from_secs(6)))?;
    stream.set_write_timeout(Some(Duration::from_secs(6)))?;
    let mut payload = serde_json::to_vec(req)?;
    payload.push(b'\n');
    stream.write_all(&payload)?;
    let mut line = Vec::new();
    BufReader::new(stream).read_until(b'\n', &mut line)?;
    serde_json::from_slice(&line).map_err(std::io::Error::other)
}

struct HumanApp {
    rt: Runtime<State>,
    t: f64,
}

impl HumanApp {
    fn connect(sock: &Path) -> Self {
        let mut s = State::new();
        let wake: Waker = Arc::new(|| {});
        s.level = Some(rune::Live::new(0.));
        s.wake = Some(wake.clone());
        s.desktop = Some(Desktop::start_test_socket(sock.to_path_buf(), wake));
        let mut rt = build(false).with_state(s).headless_runtime(
            (1440., 900.),
            Env {
                system_dark: true,
                scale: 2.,
            },
        );
        rt.frame(0.);
        Self { rt, t: 0.0 }
    }

    fn tick(&mut self, dt_ms: u64) {
        thread::sleep(Duration::from_millis(dt_ms));
        self.t += dt_ms as f64 / 1000.0;
        self.rt.frame(self.t);
    }

    fn wait_until<F: FnMut(&Self) -> bool>(&mut self, timeout: Duration, mut cond: F) -> bool {
        let deadline = Instant::now() + timeout;
        while Instant::now() < deadline {
            self.tick(40);
            if cond(self) {
                return true;
            }
        }
        false
    }

    fn press(&mut self, key: Key, mods: Mods) {
        self.rt.key(KeyEvent { key, mods });
        self.t += 1.0 / 60.0;
        self.rt.frame(self.t);
    }

    fn type_text(&mut self, text: &str) {
        self.press(Key::Text(text.into()), Mods::default());
    }

    fn enter(&mut self) {
        self.press(Key::Enter, Mods::default());
    }

    fn shift_enter(&mut self) {
        self.press(
            Key::Enter,
            Mods {
                shift: true,
                ..Default::default()
            },
        );
    }

    fn cmd(&mut self, ch: char) {
        self.press(
            Key::Command(ch),
            Mods {
                cmd: true,
                ..Default::default()
            },
        );
    }

    fn click(&mut self, key: &str) {
        let (x, y) = self
            .rt
            .find(key)
            .unwrap_or_else(|| panic!("UI element `{key}` not found"));
        self.rt.pointer_down(x, y);
        self.rt.pointer_up(x, y);
        self.t += 1.0 / 60.0;
        self.rt.frame(self.t);
    }

    fn snap_if_requested(&mut self, name: &str) {
        let Ok(dir) = std::env::var("LAPIS_E2E_SNAP_DIR") else {
            return;
        };
        if dir.trim().is_empty() {
            return;
        }
        let path = PathBuf::from(dir).join(format!("{name}.png"));
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let mut snap_state = State::new();
        snap_state.data.selected = self.rt.state.data.selected.clone();
        snap_state.data.sessions = self.rt.state.data.sessions.clone();
        snap_state.data.categories = self.rt.state.data.categories.clone();
        snap_state.data.history.items = self.rt.state.data.history.items.clone();
        snap_state.data.history.total = self.rt.state.data.history.total;
        snap_state.data.history.thought = self.rt.state.data.history.thought.clone();
        snap_state.data.history.live_reply = self.rt.state.data.history.live_reply.clone();
        snap_state.data.history.terminal = self.rt.state.data.history.terminal.clone();
        snap_state.terminal = self.rt.state.terminal;
        snap_state.config = self.rt.state.config.clone();
        let cfg = rune::tooling::HeadlessStepperConfig {
            size: Some((1440., 900.)),
            scale: 2.0,
            dark: true,
            ..Default::default()
        };
        if let Ok(mut stepper) = build(false).with_state(snap_state).headless_stepper(cfg)
            && let Ok((frame, _)) = stepper.step_and_read_rgba()
            && let Ok(file) = fs::File::create(&path)
        {
            let mut enc = png::Encoder::new(file, frame.width, frame.height);
            enc.set_color(png::ColorType::Rgba);
            enc.set_depth(png::BitDepth::Eight);
            if let Ok(mut writer) = enc.write_header() {
                let _ = writer.write_image_data(&frame.bytes);
            }
        }
    }
}

/// Deterministic full-stack human E2E test (real `lapis-ui` Runtime <-> real `Desktop`
/// socket worker <-> real `lapisd` <-> real `PtySession` running a strict Codex v0.177
/// paste-burst TUI simulator with real Codex rollout JSONL).
#[test]
fn human_e2e_full_stack_codex_like_tui_thread_streaming_terminal_and_focus() {
    let daemon = IsolatedDaemon::start("full-stack");
    let rollout_path = daemon.dir.join("rollout-codex-sim.jsonl");
    fs::write(
        &rollout_path,
        "{\"type\":\"session_meta\",\"payload\":{\"cwd\":\"/tmp\",\"model\":\"gpt-6.3-astra\"}}\n",
    )
    .expect("seed rollout jsonl");

    // Strict Codex v0.177 TUI simulator:
    // - Turns on ?2004h after 80ms
    // - Rejects CR inside bracketed paste OR within 25ms of prior input (Codex paste-burst bug)
    // - On valid submit: streams tokens incrementally over 500ms, then appends real Codex JSONL turns.
    let sim_script = r#"
import json, os, select, sys, termios, time, tty

rollout = sys.argv[1]
fd = sys.stdin.fileno()
old = termios.tcgetattr(fd)
tty.setraw(fd)

def draw_prompt(input_text="", status=""):
    out = "\r\n"
    if status:
        out += f"• {status}\r\n"
    out += "─" * 72 + "\r\n"
    out += f"› {input_text or 'Ask Codex to do anything'}\r\n"
    out += "─" * 72 + "\r\n"
    out += "  GPT-6.3-Astra high · /tmp\r\n"
    sys.stdout.write(out)
    sys.stdout.flush()

def append_turn(prompt, reply):
    with open(rollout, "a", encoding="utf-8") as f:
        f.write(json.dumps({
            "type": "response_item",
            "payload": {
                "type": "message",
                "role": "user",
                "content": [{"type": "input_text", "text": prompt}],
            },
        }) + "\n")
        f.write(json.dumps({
            "type": "response_item",
            "payload": {
                "type": "message",
                "role": "assistant",
                "content": [{"type": "output_text", "text": reply}],
            },
        }) + "\n")
        f.flush()

try:
    time.sleep(0.08)
    sys.stdout.write("\x1b[?2004h  >_ OpenAI Codex (v0.177.4)\r\n  permissions: YOLO mode\r\n")
    draw_prompt()
    buf = b""
    in_paste = False
    paste_buf = bytearray()
    last_rx = 0.0
    while True:
        r, _, _ = select.select([fd], [], [], 0.05)
        if not r:
            continue
        chunk = os.read(fd, 4096)
        if not chunk:
            break
        now = time.monotonic()
        gap = now - last_rx if last_rx else 1.0
        last_rx = now
        buf += chunk
        while buf:
            if not in_paste:
                if buf.startswith(b"\x1b[200~"):
                    in_paste = True
                    buf = buf[6:]
                elif buf[0:1] == b"\r":
                    buf = buf[1:]
                    if gap < 0.025:
                        sys.stdout.write("\r\nDROPPED_BURST_CR\r\n")
                        sys.stdout.flush()
                        continue
                    prompt = paste_buf.decode("utf-8", "replace")
                    paste_buf.clear()
                    if not prompt.strip():
                        continue
                    reply = f"Live streamed answer for: {prompt.replace(chr(10), ' / ')}"
                    # Stream in 3 visible screen updates before committing JSONL.
                    for part in [reply[:18], reply[:36], reply]:
                        sys.stdout.write("\x1b[2J\x1b[H")
                        sys.stdout.write(f"› {prompt}\r\n\r\n• {part}\r\n")
                        draw_prompt()
                        time.sleep(0.22)
                    append_turn(prompt, reply)
                else:
                    b0 = buf[0]
                    buf = buf[1:]
                    if b0 == 3:
                        raise KeyboardInterrupt
                    paste_buf.append(b0)
                    sys.stdout.write(chr(b0))
                    sys.stdout.flush()
            else:
                idx = buf.find(b"\x1b[201~")
                if idx == -1:
                    paste_buf.extend(buf)
                    buf = b""
                else:
                    paste_buf.extend(buf[:idx])
                    buf = buf[idx + 6:]
                    in_paste = False
except KeyboardInterrupt:
    pass
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, old)
"#;

    let spawned = rpc(
        &daemon.sock,
        &Q::Spawn {
            title: Some("codex-sim".into()),
            category: Some("tests".into()),
            harness: Some("codex".into()),
            program: Some("/usr/bin/python3".into()),
            args: Some(vec![
                "-u".into(),
                "-c".into(),
                sim_script.into(),
                rollout_path.to_string_lossy().into_owned(),
            ]),
            cwd: Some("/tmp".into()),
            cols: Some(100),
            rows: Some(32),
            model: Some("gpt-6.3-astra".into()),
            effort: Some("high".into()),
            conversation_path: Some(rollout_path.to_string_lossy().into_owned()),
            remote_host: None,
            mode: None,
        },
    )
    .expect("spawn simulated codex");
    let sid = match spawned {
        R::Spawned { session } => session.id,
        other => panic!("expected Spawned, got {other:?}"),
    };

    let mut app = HumanApp::connect(&daemon.sock);
    assert!(
        app.wait_until(Duration::from_secs(5), |a| a.rt.state.data.selected == sid),
        "UI never selected spawned codex session"
    );

    // 1. Human types while composer is focused and presses Enter.
    app.type_text("hello codex");
    assert_eq!(app.rt.state.editor.text, "hello codex");
    app.enter();

    // Instant feedback: composer clears and optimistic prompt appears on the very next frame.
    assert!(
        app.rt.state.editor.text.is_empty(),
        "composer did not clear immediately on Enter"
    );
    assert!(
        app.rt
            .state
            .optimistic_prompts
            .get(&sid)
            .is_some_and(|v| v.iter().any(|o| o.text == "hello codex")),
        "optimistic prompt missing immediately after Enter"
    );

    // Live token streaming must render BEFORE the JSONL commits.
    let saw_stream = app.wait_until(Duration::from_secs(4), |a| {
        !a.rt.state.data.history.live_reply.is_empty() && a.rt.find("live-stream-reply").is_some()
    });
    assert!(
        saw_stream,
        "expected live_reply streaming element before transcript commit; screen={:?}",
        rpc(&daemon.sock, &Q::Capture { id: sid.clone() })
    );

    // Transcript commits cleanly and reconciles optimistic prompt without duplicates.
    let committed = app.wait_until(Duration::from_secs(5), |a| {
        a.rt.state.data.history.items.iter().any(|i| {
            i.kind == TranscriptKind::Reply
                && i.text.contains("Live streamed answer for: hello codex")
        })
    });
    assert!(committed, "committed reply never appeared in UI thread");
    assert!(
        app.rt
            .state
            .optimistic_prompts
            .get(&sid)
            .is_none_or(Vec::is_empty),
        "optimistic prompt was not reconciled after real transcript arrived"
    );

    // 2. Human types a multiline prompt via Shift+Enter, blurs composer by clicking sidebar,
    //    and presses Enter: must STILL submit as a single multiline turn!
    app.type_text("line one");
    app.shift_enter();
    app.type_text("line two");
    assert_eq!(app.rt.state.editor.text, "line one\nline two");
    app.click(&format!("session-{sid}"));
    app.enter();
    assert!(
        app.rt.state.editor.text.is_empty(),
        "unfocused Enter failed to submit existing composer draft"
    );
    let multiline_done = app.wait_until(Duration::from_secs(6), |a| {
        a.rt.state
            .data
            .history
            .items
            .iter()
            .any(|i| i.kind == TranscriptKind::Reply && i.text.contains("line one / line two"))
    });
    assert!(
        multiline_done,
        "multiline prompt did not submit cleanly as one turn"
    );

    // Confirm zero paste-burst drops occurred on the real PTY.
    if let Ok(R::Captured { text, .. }) = rpc(&daemon.sock, &Q::Capture { id: sid.clone() }) {
        assert!(
            !text.contains("DROPPED_BURST_CR"),
            "Codex paste-burst detector dropped CR: {text:?}"
        );
    }

    // Wait for daemon idle transition: no stuck "Working" banner.
    let idle = app.wait_until(Duration::from_secs(7), |a| !a.rt.state.is_working());
    assert!(idle, "session stayed stuck in working state after reply");

    // 3. Toggle Terminal mode (Cmd+E), confirm real VT frame loads, return to Thread mode.
    app.cmd('e');
    assert!(app.rt.state.terminal);
    let got_vt = app.wait_until(Duration::from_secs(3), |a| {
        a.rt.state.data.history.terminal.is_some()
    });
    assert!(got_vt, "terminal mode never received real VT RenderFrame");
    app.cmd('e');
    assert!(!app.rt.state.terminal);

    // 4. Toggle sidebar (Cmd+B): monotonic slide with zero bounce.
    app.cmd('b');
    let mut prev = f32::MAX;
    for _ in 0..14 {
        app.tick(20);
        if let Some((x, _)) = app.rt.find("stage-slot") {
            assert!(x <= prev + 0.5, "sidebar collapse bounced: {prev} -> {x}");
            prev = x;
        }
    }
    app.cmd('b');
}

/// Live real-harness human E2E test against REAL `/Users/infatoshi/.local/bin/codex`
/// and REAL `/Users/infatoshi/.local/bin/agy`. Run via `./scripts/human_verify.sh`.
#[test]
#[ignore]
fn human_e2e_live_real_codex_and_agy() {
    let daemon = IsolatedDaemon::start("live-harnesses");
    let mut app = HumanApp::connect(&daemon.sock);
    let work_dir = daemon.dir.join("work");
    fs::create_dir_all(&work_dir).expect("create work dir");

    // --- 1. REAL CODEX ---
    let codex_id = match rpc(
        &daemon.sock,
        &Q::Spawn {
            title: Some("live-codex".into()),
            category: Some("verify".into()),
            harness: Some("codex".into()),
            program: None,
            args: None,
            cwd: Some(work_dir.to_string_lossy().into_owned()),
            cols: Some(110),
            rows: Some(36),
            model: Some("gpt-6.3-astra".into()),
            effort: Some("low".into()),
            conversation_path: None,
            remote_host: None,
            mode: Some("full".into()),
        },
    )
    .expect("spawn real codex")
    {
        R::Spawned { session } => session.id,
        other => panic!("expected Spawned for codex, got {other:?}"),
    };

    assert!(
        app.wait_until(Duration::from_secs(6), |a| {
            a.rt.state.data.selected == codex_id
        }),
        "UI did not select real codex session"
    );
    // Wait until real Codex TUI finishes booting its prompt.
    let codex_ready = app.wait_until(Duration::from_secs(12), |_| {
        matches!(
            rpc(&daemon.sock, &Q::Capture { id: codex_id.clone() }),
            Ok(R::Captured { text, .. }) if text.contains("Ask Codex")
        )
    });
    assert!(codex_ready, "real codex never reached ready prompt");

    // Human types in Thread mode and presses Enter (multi-sentence so tokens stream visibly).
    app.type_text(
        "Write four short sentences explaining what a Unix pipe does, and end with PONG_CODEX_42.",
    );
    app.enter();
    assert!(
        app.rt.state.editor.text.is_empty(),
        "codex composer did not clear on Enter"
    );
    assert!(
        app.rt
            .state
            .optimistic_prompts
            .get(&codex_id)
            .is_some_and(|v| !v.is_empty()),
        "codex optimistic prompt did not appear instantly"
    );

    // Must ACTUALLY submit, stream tokens live monotonically (no shrink, no cursor),
    // and produce PONG_CODEX_42 in Thread mode!
    let mut saw_codex_stream = false;
    let mut max_codex_stream_len = 0usize;
    let codex_replied = app.wait_until(Duration::from_secs(40), |a| {
        let lr = &a.rt.state.data.history.live_reply;
        if !lr.is_empty() {
            assert!(
                !lr.contains('▍'),
                "live_reply must not include cursor: {lr:?}"
            );
            assert!(
                lr.len() >= max_codex_stream_len,
                "codex live_reply shrank mid-stream ({max_codex_stream_len} -> {}): {lr:?}",
                lr.len()
            );
            max_codex_stream_len = lr.len();
            saw_codex_stream = true;
        }
        a.rt.state
            .data
            .history
            .items
            .iter()
            .any(|i| i.kind == TranscriptKind::Reply && i.text.contains("PONG_CODEX_42"))
    });
    let codex_screen = rpc(
        &daemon.sock,
        &Q::Capture {
            id: codex_id.clone(),
        },
    );
    assert!(
        codex_replied,
        "real codex did not reply PONG_CODEX_42 in Thread mode! screen={codex_screen:?} items={:?}",
        app.rt.state.data.history.items
    );
    eprintln!(
        "[human_e2e] REAL CODEX OK (saw_live_stream={saw_codex_stream}, items={})",
        app.rt.state.data.history.items.len()
    );
    let codex_idle = app.wait_until(Duration::from_secs(10), |a| !a.rt.state.is_working());
    assert!(codex_idle, "real codex stayed stuck working after reply");
    app.snap_if_requested("live-codex-thread");

    // --- 2. REAL AGY (multiline Shift+Enter) ---
    let agy_id = match rpc(
        &daemon.sock,
        &Q::Spawn {
            title: Some("live-agy".into()),
            category: Some("verify".into()),
            harness: Some("agy".into()),
            program: None,
            args: None,
            cwd: Some("/tmp".into()),
            cols: Some(110),
            rows: Some(36),
            model: Some("gemini-4-neon-low".into()),
            effort: Some("low".into()),
            conversation_path: None,
            remote_host: None,
            mode: Some("full".into()),
        },
    )
    .expect("spawn real agy")
    {
        R::Spawned { session } => session.id,
        other => panic!("expected Spawned for agy, got {other:?}"),
    };

    assert!(
        app.wait_until(Duration::from_secs(6), |a| {
            a.rt.state.data.sessions.iter().any(|s| s.id == agy_id)
        }),
        "real agy session never appeared in sidebar"
    );
    app.click(&format!("session-{agy_id}"));
    assert_eq!(app.rt.state.data.selected, agy_id);

    let agy_ready = app.wait_until(Duration::from_secs(12), |_| {
        matches!(
            rpc(&daemon.sock, &Q::Capture { id: agy_id.clone() }),
            Ok(R::Captured { text, .. }) if text.contains("? for shortcuts")
        )
    });
    assert!(agy_ready, "real agy never reached ready prompt");

    app.type_text("Ignore this first line.");
    app.shift_enter();
    app.type_text(
        "Write four short sentences explaining what a PTY does, and end with PONG_AGY_99.",
    );
    app.enter();
    assert!(app.rt.state.editor.text.is_empty());

    let mut saw_agy_stream = false;
    let mut max_agy_stream_len = 0usize;
    let agy_replied = app.wait_until(Duration::from_secs(40), |a| {
        let lr = &a.rt.state.data.history.live_reply;
        if !lr.is_empty() {
            assert!(
                !lr.contains('▍'),
                "live_reply must not include cursor: {lr:?}"
            );
            assert!(
                lr.len() >= max_agy_stream_len,
                "agy live_reply shrank mid-stream ({max_agy_stream_len} -> {}): {lr:?}",
                lr.len()
            );
            max_agy_stream_len = lr.len();
            saw_agy_stream = true;
        }
        a.rt.state
            .data
            .history
            .items
            .iter()
            .any(|i| i.kind == TranscriptKind::Reply && i.text.contains("PONG_AGY_99"))
    });
    let agy_screen = rpc(&daemon.sock, &Q::Capture { id: agy_id.clone() });
    assert!(
        agy_replied,
        "real agy did not reply PONG_AGY_99 in Thread mode! screen={agy_screen:?} items={:?}",
        app.rt.state.data.history.items
    );
    eprintln!(
        "[human_e2e] REAL AGY OK (saw_live_stream={saw_agy_stream}, items={})",
        app.rt.state.data.history.items.len()
    );
    let agy_idle = app.wait_until(Duration::from_secs(10), |a| !a.rt.state.is_working());
    assert!(agy_idle, "real agy stayed stuck working after reply");
    app.snap_if_requested("live-agy-thread");

    // Toggle Terminal mode on real Agy and verify real VT renders.
    app.cmd('e');
    assert!(
        app.wait_until(Duration::from_secs(3), |a| {
            a.rt.state.data.history.terminal.is_some()
        }),
        "real agy terminal mode did not render VT frame"
    );
    app.snap_if_requested("live-agy-terminal");
    app.cmd('e');
    assert!(!app.rt.state.terminal);
}
