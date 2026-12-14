use super::*;
use crate::daemon::{Desktop, Event, Job};
use crate::modals::Modal;
use std::sync::mpsc;

fn mock() -> (Runtime<State>, mpsc::Receiver<Job>, mpsc::Sender<Event>) {
    let mut rt = app();
    let (jobs, rx) = mpsc::channel();
    let (tx, events) = mpsc::channel();
    rt.update(move |s, _| {
        s.desktop = Some(Desktop { jobs, events });
        s.config_loaded = true;
    });
    rt.frame(0.01);
    (rt, rx, tx)
}
fn actions(rx: &mpsc::Receiver<Job>) -> Vec<Q> {
    rx.try_iter()
        .filter_map(|j| match j {
            Job::Action(q) => Some(*q),
            _ => None,
        })
        .collect()
}
fn chord(rt: &mut Runtime<State>, key: Key) {
    rt.key(KeyEvent {
        key,
        mods: Mods {
            cmd: true,
            shift: true,
            ..Default::default()
        },
    });
    rt.frame(0.01);
}
#[test]
fn command_palette_and_category_actions() {
    let (mut rt, rx, _tx) = mock();
    chord(&mut rt, Key::Command('p'));
    press(&mut rt, Key::Text("New Category".into()));
    assert_eq!(rt.state.dialog.kind, Modal::Palette);
    press(&mut rt, Key::Enter);
    assert_eq!(rt.state.dialog.kind, Modal::Category);
    press(&mut rt, Key::Text("Exact Case".into()));
    press(&mut rt, Key::Enter);
    assert!(
        actions(&rx)
            .iter()
            .any(|a| matches!(a,Q::CreateCategory{name,..} if name=="Exact Case"))
    );
    rt.update(|s, tx| s.category_prompt("apps".into(), tx));
    rt.frame(0.01);
    press(&mut rt, Key::Enter);
    assert!(
        actions(&rx)
            .iter()
            .any(|a| matches!(a,Q::RenameCategory{old_name,..} if old_name=="apps"))
    );
    rt.update(|s, tx| s.show(Modal::Delete, tx));
    rt.frame(0.01);
    press(&mut rt, Key::Enter);
    assert!(
        actions(&rx)
            .iter()
            .any(|a| matches!(a,Q::RemoveCategory{name} if name=="apps"))
    );
}
#[test]
fn settings_health_usage_attention_and_resume() {
    let (mut rt, rx, _tx) = mock();
    for kind in [
        Modal::Tools,
        Modal::Usage,
        Modal::Attention,
        Modal::Resume,
        Modal::Machine,
        Modal::Session,
    ] {
        rt.update(move |s, tx| s.show(kind, tx));
        rt.frame(0.01);
        assert!(rt.find("dialog").is_some());
        press(&mut rt, Key::Escape);
        assert_eq!(rt.state.dialog.kind, Modal::Closed);
    }
    press(&mut rt, Key::Command('b'));
    assert!(!rt.state.config.sidebar_visible);
    press(&mut rt, Key::Command('='));
    chord(&mut rt, Key::Command('r'));
    let jobs = actions(&rx);
    assert!(
        jobs.iter()
            .any(|a| matches!(a, Q::ProbeTools { force: true }))
    );
    assert!(jobs.iter().any(|a| matches!(a, Q::GetUsage)));
    assert!(
        jobs.iter()
            .any(|a| matches!(a, Q::ListConversations { .. }))
    );
    assert!(jobs.iter().any(
        |a| matches!(a,Q::PatchConfig{changes} if changes.len()==1 && changes.get("readingSize")==Some(&serde_json::json!(16)))
    ));
    assert!(jobs.iter().any(|a| matches!(a,Q::PatchConfig{changes} if changes.len()==1 && changes.get("sidebarVisible")==Some(&serde_json::json!(false)))));
    assert!(jobs.iter().any(|a| matches!(a, Q::SyncMirror)));
}
#[test]
fn split_zoom_and_find_use_real_frames() {
    let mut rt = app();
    rt.update(|s, _| {
        scenes::terminal(s);
        s.term.find = false;
    });
    rt.frame(0.01);
    press(&mut rt, Key::Command('d'));
    rt.update(|s, _| s.data.peer = s.data.history.terminal.clone());
    rt.frame(0.01);
    for _ in 0..60 {
        rt.frame(1. / 60.);
    }
    let left = rt.presented("grid-lapis.rs").unwrap().0;
    let right = rt.presented("grid-phonon").unwrap().0;
    assert!(left[2] > 100. && left[0] + left[2] <= right[0]);
    chord(&mut rt, Key::Enter);
    assert!(rt.state.term.zoom);
    for _ in 0..60 {
        rt.frame(1. / 60.);
    }
    assert!(rt.presented("grid-lapis.rs").unwrap().0[2] > left[2]);
    chord(&mut rt, Key::Command('d'));
    rt.update(|s, _| s.data.peer = s.data.history.terminal.clone());
    rt.frame(0.01);
    for _ in 0..60 {
        rt.frame(1. / 60.);
    }
    let top = rt.presented("grid-lapis.rs").unwrap().0;
    let bottom = rt.presented("grid-phonon").unwrap().0;
    assert!(top[3] > 100. && top[1] + top[3] <= bottom[1]);
    press(&mut rt, Key::Command('f'));
    assert!(rt.state.term.find);
    press(&mut rt, Key::Enter);
    assert_eq!(rt.state.term.hit, 1);
    press(&mut rt, Key::Escape);
    assert!(!rt.state.term.find);
    rt.key(KeyEvent {
        key: Key::Command('f'),
        mods: Mods {
            cmd: true,
            ctrl: true,
            ..Default::default()
        },
    });
    rt.frame(0.01);
    assert!(!rt.state.term.find);
}
#[test]
fn stop_and_steer_do_not_clear_an_unacknowledged_draft() {
    let (mut rt, rx, tx) = mock();
    click(&mut rt, "composer");
    press(&mut rt, Key::Escape);
    press(&mut rt, Key::Text("steer".into()));
    rt.key(KeyEvent {
        key: Key::Enter,
        mods: Mods {
            cmd: true,
            ..Default::default()
        },
    });
    rt.frame(0.01);
    let jobs = actions(&rx);
    assert!(jobs.iter().any(|a| matches!(a, Q::Interrupt { .. })));
    let sent = jobs
        .into_iter()
        .find(|a| matches!(a, Q::SendNow { .. }))
        .unwrap();
    tx.send(Event::Done(
        Box::new(sent),
        Box::new(Err(std::io::Error::other("offline"))),
    ))
    .unwrap();
    rt.frame(0.01);
    assert_eq!(rt.state.editor.text, "steer");
    assert!(!rt.state.sending());
}
#[test]
fn shortcut_round_trip_and_terminal_repeat() {
    let (mut rt, rx, _) = mock();
    press(&mut rt, Key::Command('e'));
    assert!(rt.state.terminal && rt.find("thread-toggle").is_some());
    rt.repeat_key(KeyEvent {
        key: Key::Enter,
        mods: Mods::default(),
    });
    rt.frame(0.01);
    assert!(
        actions(&rx)
            .iter()
            .any(|q| matches!(q,Q::Send{text,..} if text=="\r"))
    );
    press(&mut rt, Key::Command('j'));
    assert!(rt.state.panel.is_some() && rt.state.terminal);
    press(&mut rt, Key::Escape);
    press(&mut rt, Key::Command('e'));
    assert!(!rt.state.terminal);
    rt.repeat_key(KeyEvent {
        key: Key::Enter,
        mods: Mods::default(),
    });
    rt.frame(0.01);
    assert!(
        !actions(&rx)
            .iter()
            .any(|q| matches!(q, Q::Send { .. } | Q::SendPrompt { .. }))
    );
}

#[test]
fn resize_is_deduplicated_per_pane_even_before_list_ack() {
    let (mut rt, rx, _) = mock();
    rt.update(|s, _| {
        for _ in 0..3 {
            s.resize_pane("lapis.rs", 90, 30);
            s.resize_pane("phonon", 90, 30);
        }
        s.resize_pane("lapis.rs", 100, 32);
    });
    let sizes: Vec<_> = actions(&rx)
        .into_iter()
        .filter_map(|q| {
            if let Q::Resize { id, cols, rows } = q {
                Some((id, cols, rows))
            } else {
                None
            }
        })
        .collect();
    assert_eq!(
        sizes,
        [
            ("lapis.rs".into(), 90, 30),
            ("phonon".into(), 90, 30),
            ("lapis.rs".into(), 100, 32)
        ]
    );
}

#[test]
fn voice_ignores_background_and_clears_on_blur() {
    let (mut rt, _, tx) = mock();
    rt.window_focus(true);
    rt.window_focus(false);
    tx.send(Event::Voice(Some(0.7))).unwrap();
    rt.frame(0.01);
    assert_eq!(rt.state.voice, None);
    rt.window_focus(true);
    tx.send(Event::Voice(Some(0.7))).unwrap();
    rt.frame(0.01);
    assert_eq!(rt.state.voice, Some(0.7));
    let level = rt.state.level.as_ref().unwrap().clone();
    let height = |r: &Runtime<State>| {
        r.elements()
            .into_iter()
            .find(|e| e.key.as_deref() == Some("wave4"))
            .unwrap()
            .rect[3]
    };
    level.set(0.2);
    rt.frame(0.01);
    let quiet = height(&rt);
    level.set(0.9);
    rt.frame(0.01);
    assert!(height(&rt) > quiet * 3.);
    rt.window_focus(false);
    assert_eq!(rt.state.voice, None);
    assert_eq!(level.get(), 0.);
}

#[test]
fn fresh_configs_win_and_idle_sessions_release_awake() {
    use lapis_core::DaemonResponse as R;
    let (mut rt, rx, tx) = mock();
    for size in [17, 23] {
        let mut config = rt.state.config.clone();
        config.keep_awake = true;
        config.reading_size = size;
        tx.send(Event::Done(
            Box::new(Q::GetConfig),
            Box::new(Ok(R::Config { config })),
        ))
        .unwrap();
        rt.frame(0.01);
        assert_eq!(rt.state.config.reading_size, size);
        assert!(rt.state.should_stay_awake());
    }
    let sel = rx
        .try_iter()
        .find_map(|job| {
            if let Job::Read(sel) = job {
                Some(sel)
            } else {
                None
            }
        })
        .unwrap();
    let mut data = crate::daemon::Snapshot {
        selected: sel.id.clone(),
        sessions: rt.state.data.sessions.clone(),
        categories: rt.state.data.categories.clone(),
        ..Default::default()
    };
    for session in &mut data.sessions {
        session.status = "idle".into();
    }
    tx.send(Event::Refresh(sel, Box::new(Ok(data)))).unwrap();
    rt.frame(0.01);
    assert!(!rt.state.should_stay_awake());
    rt.update(|s, _| {
        s.config.keep_awake = false;
        s.data.sessions[1].status = "working".into();
    });
    assert!(!rt.state.should_stay_awake());
}

#[test]
fn async_folder_result_is_scoped_to_its_launcher() {
    let (mut rt, _, _) = mock();
    press(&mut rt, Key::Command('t'));
    press(&mut rt, Key::Enter);
    let (send, result) = mpsc::channel();
    rt.update(move |s, _| s.panel.as_mut().unwrap().folder_result = Some(result));
    rt.frame(0.01);
    send.send(Event::PickedFolder("/tmp/with spaces".into()))
        .unwrap();
    rt.frame(0.01);
    assert_eq!(
        rt.state.panel.as_ref().unwrap().folder.text,
        "/tmp/with spaces"
    );
    press(&mut rt, Key::Escape);
    assert!(send.send(Event::PickedFolder("/tmp/stale".into())).is_err());
}

#[test]
fn category_pencil_edits_spawn_without_renaming_a_group() {
    let mut rt = app();
    press(&mut rt, Key::Command('t'));
    press(&mut rt, Key::Enter);
    assert!(rt.find("selected-apps").is_some() && rt.find("selected-Full access").is_some());
    click(&mut rt, "edit-category");
    press(&mut rt, Key::Text("scratch".into()));
    let p = rt.state.panel.as_ref().unwrap();
    assert_eq!(p.field, picker::Field::Category);
    assert!(matches!(p.request(&rt.state),Q::Spawn{category:Some(name),..} if name=="scratch"));
    assert_eq!(rt.state.data.categories[0].name, "apps");
}

#[test]
fn settings_columns_keycaps_and_steppers_align() {
    let mut rt = app();
    press(&mut rt, Key::Command(','));
    rt.settle_all();
    let bounds = |key: &str| rt.presented(key).unwrap().0;
    for keys in [
        ["⌘T", "⌘N", "⌘J", "⌘E", "⌘`", "⌘⌥J", "⌘B"],
        ["⌘K", "⌘O", "⌘⇧P", "⌘F", "⌘D", "⌘W", "⌘,"],
    ] {
        let mut first = None;
        for key in keys {
            let [x, _, w, _] = bounds(&format!("key-{key}"));
            let edges = (bounds(&format!("label-{key}"))[0], x + w);
            assert_eq!(*first.get_or_insert(edges), edges);
        }
    }
    for i in 1..6 {
        assert_eq!(bounds("decrease-0")[0], bounds(&format!("decrease-{i}"))[0]);
    }
}

#[test]
fn picker_matches_trigger_and_ring_is_larger_than_dot() {
    let mut rt = app();
    assert_eq!(rt.presented("working-lapis.rs").unwrap().0[2], 6.);
    assert_eq!(rt.presented("unseen-lapis-studio").unwrap().0[2], 7.);
    assert!(rt.find("thread-context").is_none());
    press(&mut rt, Key::Command('j'));
    rt.settle_all();
    let [menu_x, y, _, h] = rt.presented("model-list").unwrap().0;
    let trigger = rt.presented("model-trigger").unwrap().0;
    assert!((menu_x - trigger[0]).abs() < 1.);
    assert!(y + h <= rt.presented("compose-frame").unwrap().0[1]);
}

#[test]
fn terminal_scene_uses_production_palette_and_centered_find() {
    let mut rt = app();
    rt.update(|s, _| scenes::terminal(s));
    rt.frame(0.01);
    let frame = rt.state.data.history.terminal.as_ref().unwrap();
    assert_eq!((frame.default_fg, frame.default_bg), (ui::TEXT, ui::STAGE));
    assert_eq!(rt.presented("find").unwrap().0[3], 28.);
    assert!(rt.find("model-trigger").is_some() && rt.find("thread-toggle").is_some());
}

#[test]
fn package_defaults_to_macos_fourteen_before_build() {
    let script = include_str!("../../../../../scripts/package_macos.sh");
    assert!(
        script
            .split("cargo build")
            .next()
            .unwrap()
            .contains(r#"export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}""#)
    );
}
#[test]
fn positioned_fallback_and_caret_share_the_same_font_advance() {
    let mut rt = app();
    rt.update(|s, _| {
        scenes::terminal(s);
        let frame = std::sync::Arc::make_mut(s.data.history.terminal.as_mut().unwrap());
        let run = |text: &str| lapis_core::StyledRunDto {
            text: text.into(),
            fg: ui::TEXT,
            bg: ui::STAGE,
            flags: 0,
        };
        frame.lines = vec![vec![run("漢"), run("👩‍🚀"), run("!")]];
        frame.cursor_row = 0;
        frame.cursor_col = 5;
        frame.cursor_visible = true;
    });
    rt.frame(0.01);
    let x = |t: &str| {
        rt.elements()
            .iter()
            .find(|el| el.text.as_deref() == Some(t))
            .unwrap()
            .rect[0]
    };
    let cw = rt.presented("cursor-lapis.rs").unwrap().0[0] - x("!");
    assert!(cw > 5.);
    assert!((x("!") - x("漢") - 4. * cw).abs() < 1.);
    assert!((x("!") - x("👩‍🚀") - 2. * cw).abs() < 1.);
}

#[test]
fn completed_reply_suppresses_stale_working_banner() {
    let mut rt = app();
    rt.update(|s, _| {
        // Showcase session 0 has status="working"; truncate after the final Reply
        // and clear active steps/thought to simulate a finished turn with stale daemon status.
        s.data.sessions[0].status = "working".into();
        s.data.history.items.truncate(4);
        s.data.history.total = 4;
        s.data.history.steps = 0;
        s.data.history.thought.clear();
    });
    rt.frame(0.01);
    assert!(!rt.state.is_working());
    assert!(rt.find("active-work").is_none());
}

#[test]
fn clicking_terminal_grid_closes_find_and_routes_keys() {
    let mut rt = app();
    let (jobs, rx) = mpsc::channel();
    let (_tx, events) = mpsc::channel();
    rt.update(move |s, _| {
        scenes::terminal(s);
        s.desktop = Some(Desktop { jobs, events });
    });
    rt.frame(0.01);
    assert!(rt.state.term.find);
    rt.click("grid-lapis.rs");
    rt.frame(0.01);
    assert!(!rt.state.term.find);
    press(&mut rt, Key::Text("ls".into()));
    let jobs = actions(&rx);
    assert!(
        jobs.iter()
            .any(|a| matches!(a, Q::Send { text, .. } if text == "ls"))
    );
}

#[test]
fn wheel_scrolls_terminal_and_mirrored_pane_resizes() {
    let mut rt = app();
    let (jobs, rx) = mpsc::channel();
    let (_tx, events) = mpsc::channel();
    rt.update(move |s, _| {
        scenes::terminal(s);
        s.data.sessions[0].mirrored = true;
        if let Some(frame) = s.data.history.terminal.as_mut() {
            let f = std::sync::Arc::make_mut(frame);
            f.cols = 87;
            f.rows = 29;
        }
        s.desktop = Some(Desktop { jobs, events });
    });
    rt.frame(0.01);
    rt.frame(0.01);
    let initial = actions(&rx);
    assert!(
        initial
            .iter()
            .any(|a| matches!(a, Q::Resize { id, cols, rows } if id == "lapis.rs" && *cols > 87 && *rows > 29)),
        "expected local mirrored terminal to resize to pane bounds, got {initial:?}"
    );
    // Zooming in via Cmd+= immediately resizes the PTY to fewer cols/rows.
    press(&mut rt, Key::Command('='));
    let zoomed = actions(&rx);
    assert!(
        zoomed
            .iter()
            .any(|a| matches!(a, Q::Resize { id, .. } if id == "lapis.rs")),
        "expected Cmd+= zoom to trigger Q::Resize, got {zoomed:?}"
    );
    let [x, y, w, h] = rt.presented("grid-lapis.rs").unwrap().0;
    rt.wheel_event(
        rune::WheelEvent::new(0., 80.)
            .at(x + w * 0.5, y + h * 0.5)
            .precise(true),
    );
    rt.frame(0.01);
    let up = actions(&rx);
    assert!(
        up.iter()
            .any(|a| matches!(a, Q::Scroll { id, delta } if id == "lapis.rs" && *delta < 0)),
        "expected scroll-up wheel event to emit negative Q::Scroll delta, got {up:?}"
    );
}

#[test]
fn sidebar_toggle_slides_smoothly_and_settles_full_bleed() {
    let mut rt = app();
    rt.settle_all();
    rt.frame(0.01);
    assert_eq!(rt.presented("sidebar-drawer").unwrap().0[2], 261.);
    assert_eq!(rt.presented("stage-slot").unwrap().0[0], 261.);

    // Close: drawer width, stage x, and composer x must decrease monotonically with zero bounce.
    press(&mut rt, Key::Command('b'));
    let mut prev_w = rt.presented("sidebar-drawer").unwrap().0[2];
    let mut prev_cx = rt.presented("compose-frame").unwrap().0[0];
    assert!(
        prev_w > 1. && prev_w < 260.,
        "expected sidebar-drawer to animate mid-flight, got {prev_w}"
    );
    for _ in 0..20 {
        rt.frame(1. / 60.);
        let w = rt.presented("sidebar-drawer").unwrap().0[2];
        let cx = rt.presented("compose-frame").unwrap().0[0];
        assert!(
            w <= prev_w + 1e-3 && w >= -1e-3,
            "drawer bounced: {prev_w} -> {w}"
        );
        assert!(
            cx <= prev_cx + 1e-3,
            "composer bounced while closing: {prev_cx} -> {cx}"
        );
        prev_w = w;
        prev_cx = cx;
    }
    assert!(
        prev_w < 0.5,
        "expected sidebar-drawer to settle closed, got {prev_w}"
    );
    assert!(
        rt.presented("stage-slot").unwrap().0[0] < 0.5,
        "expected stage-slot to settle full-bleed at x=0"
    );

    // Reopen: drawer width and composer x must increase monotonically with zero bounce.
    press(&mut rt, Key::Command('b'));
    let mut prev_w = rt.presented("sidebar-drawer").unwrap().0[2];
    let mut prev_cx = rt.presented("compose-frame").unwrap().0[0];
    assert!(
        prev_w > 1. && prev_w < 260.,
        "expected sidebar-drawer to animate opening, got {prev_w}"
    );
    for _ in 0..20 {
        rt.frame(1. / 60.);
        let w = rt.presented("sidebar-drawer").unwrap().0[2];
        let cx = rt.presented("compose-frame").unwrap().0[0];
        assert!(
            w >= prev_w - 1e-3 && w <= 261. + 1e-3,
            "drawer bounced opening: {prev_w} -> {w}"
        );
        assert!(
            cx >= prev_cx - 1e-3,
            "composer bounced while opening: {prev_cx} -> {cx}"
        );
        prev_w = w;
        prev_cx = cx;
    }
    assert!(
        (prev_w - 261.).abs() < 0.5,
        "expected sidebar-drawer to settle open at 261, got {prev_w}"
    );
    assert!(
        (rt.presented("stage-slot").unwrap().0[0] - 261.).abs() < 0.5,
        "expected stage-slot to settle at x=261"
    );
}

#[test]
fn clicking_suggestion_text_dismisses_offer_and_typing_always_focuses_composer() {
    let mut rt = app();
    rt.settle_all();
    rt.frame(0.01);
    assert!(rt.state.offer().is_some());

    // Clicking the suggestion text (outside the tab badge) dismisses the offer
    // instead of accepting it, letting the user type a custom prompt.
    let [sx, sy, sw, sh] = rt.presented("suggestion").unwrap().0;
    rt.pointer_down(sx + sw * 0.75, sy + sh * 0.5);
    rt.pointer_up(sx + sw * 0.75, sy + sh * 0.5);
    rt.frame(0.01);
    assert!(rt.state.offer().is_none());
    assert!(rt.state.editor.text.is_empty());

    press(&mut rt, Key::Text("custom prompt".into()));
    assert_eq!(rt.state.editor.text, "custom prompt");

    // Clicking the tab badge itself (by real pointer coordinates) still accepts an offer.
    rt.update(|s, _| {
        s.editor.replace_text("");
        s.dismissed_offers.clear();
    });
    rt.frame(0.01);
    assert!(rt.state.offer().is_some());
    let [ax, ay, aw, ah] = rt.presented("accept-offer").unwrap().0;
    rt.pointer_down(ax + aw * 0.5, ay + ah * 0.5);
    rt.pointer_up(ax + aw * 0.5, ay + ah * 0.5);
    rt.frame(0.01);
    assert!(rt.state.editor.text.contains("Check both shortcuts"));

    // Clicking outside the composer (blurring it) still captures the very first typed character.
    rt.update(|s, tx| {
        s.editor.replace_text("");
        tx.blur();
    });
    rt.frame(0.01);
    press(&mut rt, Key::Text("h".into()));
    press(&mut rt, Key::Text("i".into()));
    assert_eq!(rt.state.editor.text, "hi");
}

#[test]
fn sending_prompt_renders_instantly_and_live_reply_streams_before_commit() {
    let (mut rt, rx, tx) = mock();
    rt.update(|s, _| {
        s.data.sessions[0].status = "idle".into();
        s.data.sessions[0].offer = None;
        s.data.history.items.truncate(4);
        s.data.history.total = 4;
        s.data.history.steps = 0;
        s.data.history.thought.clear();
    });
    rt.frame(0.01);

    // Submitting clears editor immediately and renders the prompt bubble on the very next frame.
    press(&mut rt, Key::Text("stream this live".into()));
    press(&mut rt, Key::Enter);
    assert!(rt.state.editor.text.is_empty());
    assert!(rt.state.is_working());
    assert!(
        rt.elements()
            .iter()
            .any(|el| el.text.as_deref() == Some("stream this live")),
        "expected optimistic prompt bubble to appear immediately on Enter"
    );
    let sent = actions(&rx)
        .into_iter()
        .find(|q| matches!(q, Q::SendPrompt { .. }))
        .expect("SendPrompt queued");

    tx.send(Event::Done(
        Box::new(sent),
        Box::new(Ok(lapis_core::DaemonResponse::PromptAck {
            id: "lapis.rs".into(),
            sha256: String::new(),
            sent: true,
        })),
    ))
    .unwrap();
    rt.frame(0.01);

    // Live streaming tokens render under live-stream-reply before the final reply lands.
    rt.update(|s, _| {
        s.data.history.live_reply = "Streaming tokens right across the screen".into();
    });
    rt.frame(0.01);
    assert!(rt.find("live-stream-reply").is_some());
}

#[test]
fn reconcile_optimistic_deduplicates_when_window_evicts_old_prompts() {
    use crate::daemon::{History, Selection, Snapshot};
    let (mut rt, rx, tx) = mock();
    let template = rt.state.data.history.items[0].clone();
    let make_prompt = |id: usize, text: &str| lapis_core::TranscriptItem {
        id: format!("p-{id}"),
        kind: lapis_core::TranscriptKind::Prompt,
        title: String::new(),
        text: text.into(),
        ..template.clone()
    };
    let initial_items: Vec<_> = (0..128)
        .map(|i| make_prompt(i, &format!("old prompt {i}")))
        .collect();
    rt.update(move |s, _| {
        s.data.sessions[0].status = "idle".into();
        s.data.sessions[0].offer = None;
        s.data.history.items = initial_items;
        s.data.history.total = 500;
    });
    rt.frame(0.01);

    press(&mut rt, Key::Text("so?".into()));
    press(&mut rt, Key::Enter);
    let _ = actions(&rx);
    assert_eq!(
        rt.elements()
            .iter()
            .filter(|el| el.text.as_deref() == Some("so?"))
            .count(),
        1
    );

    // Next poll shifts the 128-item window by 1 (evicting old prompt 0, appending "so?"),
    // keeping items.len() == 128 and prompt count == 128 while total grows 500 -> 501.
    let mut shifted: Vec<_> = (1..128)
        .map(|i| make_prompt(i, &format!("old prompt {i}")))
        .collect();
    shifted.push(make_prompt(128, "so?"));
    let sel = Selection {
        prefer_working: false,
        id: "lapis.rs".into(),
        terminal: false,
        streaming: true,
        limit: 128,
        peer: None,
    };
    tx.send(Event::Refresh(
        sel,
        Box::new(Ok(Snapshot {
            transcript_only: true,
            selected: "lapis.rs".into(),
            history: History {
                items: shifted,
                total: 501,
                ..History::default()
            },
            ..Snapshot::default()
        })),
    ))
    .unwrap();
    rt.frame(0.02);

    assert!(
        rt.state
            .optimistic_prompts
            .get("lapis.rs")
            .is_none_or(Vec::is_empty),
        "optimistic prompt must reconcile even when sliding window evicts an older prompt"
    );
    assert_eq!(
        rt.elements()
            .iter()
            .filter(|el| el.text.as_deref() == Some("so?"))
            .count(),
        1,
        "must render exactly one 'so?' bubble, never a duplicate"
    );
}

#[test]
fn stream_stabilizer_blocks_shrink_empty_flicker_and_has_no_cursor() {
    use crate::state::StreamStabilizer;
    let mut stab = StreamStabilizer::default();
    let reply_item = |text: &str| lapis_core::TranscriptItem {
        id: "r1".into(),
        kind: lapis_core::TranscriptKind::Reply,
        title: "Assistant".into(),
        text: text.into(),
        media_path: None,
        timestamp: None,
        duration_ms: 0,
        added_lines: 0,
        removed_lines: 0,
        is_peer: false,
        peer_from: String::new(),
        steered: false,
        tool_name: String::new(),
        diff_preview: String::new(),
        status: "done".into(),
    };

    let s1 = stab.update("codex", true, &[], 0, "TCP uses a three-way handshake.");
    assert_eq!(s1, "TCP uses a three-way handshake.");
    assert!(!s1.contains('▍'));

    // Single-frame PTY reflow shrink (like 287 -> 214) must NOT shrink displayed text.
    let s2 = stab.update("codex", true, &[], 0, "TCP uses a three");
    assert_eq!(s2, "TCP uses a three-way handshake.");

    // Single-frame empty redraw must NOT flash/vanish the streaming text.
    let s3 = stab.update("codex", true, &[], 0, "");
    assert_eq!(s3, "TCP uses a three-way handshake.");

    // Next token growth resumes seamlessly.
    let s4 = stab.update(
        "codex",
        true,
        &[],
        0,
        "TCP uses a three-way handshake. SYN, SYN-ACK, ACK.",
    );
    assert_eq!(s4, "TCP uses a three-way handshake. SYN, SYN-ACK, ACK.");

    // Committing the real reply immediately clears live_reply with zero overlap.
    let items = vec![reply_item(
        "TCP uses a three-way handshake. SYN, SYN-ACK, ACK.",
    )];
    let s5 = stab.update("codex", true, &items, 1, &s4);
    assert!(s5.is_empty());
}

#[test]
fn half_size_window_uses_wide_stage_no_ms_counter_and_distinguishes_processing_vs_queued() {
    let mut s = State::new();
    scenes::showcase(&mut s);
    s.config.reading_width = 70;
    s.data.sessions[0].status = "working".into();
    s.data.sessions[0].offer = None;
    s.sample_elapsed = Some(420); // < 1000 ms must NOT show "420ms"
    let mut rt = application().with_state(s).headless_runtime(
        (860., 900.),
        Env {
            system_dark: true,
            scale: 2.,
        },
    );
    rt.frame(0.);

    // Half-size composer must be wide (> 600 px at 860 px window with sidebar open).
    let compose = rt
        .elements()
        .into_iter()
        .find(|el| el.key.as_deref() == Some("compose-frame"))
        .expect("compose-frame present");
    assert!(
        compose.rect[2] >= 610.,
        "half-size composer too narrow: {}",
        compose.rect[2]
    );

    // Milliseconds must never appear in Working header.
    assert!(
        !rt.elements()
            .iter()
            .any(|el| el.text.as_deref().is_some_and(|t| t.contains("420ms"))),
        "sub-second milliseconds should not be shown on Working header"
    );

    // Queue a second prompt while the first turn is actively working:
    // first prompt -> Processing, follow-up -> Queued.
    let (jobs, _rx) = std::sync::mpsc::channel();
    let (_tx, events) = std::sync::mpsc::channel();
    rt.update(|st, _| {
        st.desktop = Some(crate::daemon::Desktop { jobs, events });
        st.data.history.items.truncate(1); // single Prompt item
        st.data.history.total = 1;
        st.data.history.live_reply = "Streaming active answer smoothly".into();
    });
    rt.frame(0.01);
    press(&mut rt, Key::Text("follow up queued prompt".into()));
    press(&mut rt, Key::Enter);

    assert!(
        !rt.elements()
            .iter()
            .any(|el| el.text.as_deref() == Some("Processing")),
        "active prompt must not show a Processing badge"
    );
    assert!(
        rt.elements()
            .iter()
            .any(|el| el.text.as_deref() == Some("Queued")),
        "expected subtle Queued label on queued follow-up prompt"
    );
    // Optional PNG render when inspecting visually.
    if let Ok(path) = std::env::var("LAPIS_TEST_HALF_SNAP") {
        let mut snap_state = State::new();
        scenes::showcase(&mut snap_state);
        snap_state.config.reading_width = 70;
        snap_state.data.sessions[0].status = "working".into();
        snap_state.data.sessions[0].offer = None;
        snap_state.sample_elapsed = Some(420);
        snap_state.data.history.items.truncate(1);
        snap_state.data.history.total = 1;
        snap_state.data.history.live_reply =
            "Streaming active answer smoothly without any cursor or jitter.".into();
        snap_state.optimistic_prompts.insert(
            snap_state.data.selected.clone(),
            vec![crate::state::OptimisticPrompt {
                id: "opt-q1".into(),
                text: "And right after this, check the deploy status too.".into(),
                baseline_total: 1,
                baseline_prompts: 1,
                queued: true,
                sent_at: std::time::Instant::now(),
                confirmed: true,
            }],
        );
        let cfg = rune::tooling::HeadlessStepperConfig {
            size: Some((860., 900.)),
            scale: 2.0,
            dark: true,
            ..Default::default()
        };
        if let Ok(mut stepper) = application().with_state(snap_state).headless_stepper(cfg)
            && let Ok((frame, _)) = stepper.step_and_read_rgba()
            && let Ok(file) = std::fs::File::create(&path)
        {
            let mut enc = png::Encoder::new(file, frame.width, frame.height);
            enc.set_color(png::ColorType::Rgba);
            enc.set_depth(png::BitDepth::Eight);
            if let Ok(mut w) = enc.write_header() {
                let _ = w.write_image_data(&frame.bytes);
            }
        }
    }
}

#[test]
fn switching_sessions_lands_at_bottom_and_scroll_bottom_button_works() {
    use crate::daemon::{History, Selection, Snapshot};
    let (mut rt, _rx, tx) = mock();
    let template = rt.state.data.history.items[0].clone();
    let make_tall_items = |prefix: &str| -> Vec<lapis_core::TranscriptItem> {
        (0..40)
            .map(|i| lapis_core::TranscriptItem {
                id: format!("{prefix}-{i}"),
                kind: if i % 2 == 0 {
                    lapis_core::TranscriptKind::Prompt
                } else {
                    lapis_core::TranscriptKind::Reply
                },
                title: if i % 2 == 0 { "You" } else { "Assistant" }.into(),
                text: format!(
                    "{prefix} turn {i}: Detailed multi-line paragraph so the thread viewport has substantial scrollable height across many turns."
                ),
                ..template.clone()
            })
            .collect()
    };

    let items_a = make_tall_items("alpha");
    rt.update(move |s, tx| {
        s.data.history.items = items_a;
        s.data.history.total = 40;
        tx.scroll_to_bottom_instant(s.thread_scroll_key());
    });
    rt.frame(0.01);
    rt.frame(0.02);

    // At bottom initially: floating scroll-to-bottom button must stay hidden.
    assert!(
        rt.find("scroll-bottom").is_none(),
        "scroll-bottom button should be hidden when already at bottom"
    );

    // Scroll up inside the thread viewport: scroll-bottom button must appear.
    let (tx_x, tx_y) = rt
        .find("thread-lapis.rs")
        .expect("per-session thread scroller key present");
    for step in 0..12 {
        rt.wheel(tx_x, tx_y, 160.);
        rt.frame(0.05 + step as f64 * 0.02);
    }
    rt.frame(0.35);
    assert!(
        rt.state
            .scrolled_up
            .load(std::sync::atomic::Ordering::Acquire),
        "scrolled_up flag should flip true after scrolling up"
    );
    assert!(
        rt.find("scroll-bottom").is_some(),
        "scroll-bottom button should appear when scrolled up"
    );

    // Optional visual snapshot of the scroll-to-bottom button in place.
    if let Ok(path) = std::env::var("LAPIS_TEST_SCROLL_BTN_SNAP") {
        let mut snap_state = State::new();
        scenes::showcase(&mut snap_state);
        snap_state.data.history.items = make_tall_items("alpha");
        snap_state.data.history.total = 40;
        snap_state
            .scrolled_up
            .store(true, std::sync::atomic::Ordering::Release);
        let cfg = rune::tooling::HeadlessStepperConfig {
            size: Some((1120., 840.)),
            scale: 2.0,
            dark: true,
            ..Default::default()
        };
        if let Ok(mut stepper) = application().with_state(snap_state).headless_stepper(cfg)
            && let Ok((frame, _)) = stepper.step_and_read_rgba()
            && let Ok(file) = std::fs::File::create(&path)
        {
            let mut enc = png::Encoder::new(file, frame.width, frame.height);
            enc.set_color(png::ColorType::Rgba);
            enc.set_depth(png::BitDepth::Eight);
            if let Ok(mut w) = enc.write_header() {
                let _ = w.write_image_data(&frame.bytes);
            }
        }
    }

    // Clicking scroll-bottom jumps back to the bottom and hides the button.
    click(&mut rt, "scroll-bottom");
    for step in 0..25 {
        rt.frame(0.08 + step as f64 * 0.03);
    }
    assert!(
        !rt.state
            .scrolled_up
            .load(std::sync::atomic::Ordering::Acquire),
        "clicking scroll-bottom must return to bottom"
    );
    assert!(
        rt.find("scroll-bottom").is_none(),
        "scroll-bottom button must hide once back at bottom"
    );

    // Scroll Session A back into the middle, then switch to Session B and deliver
    // Session B's tall history: Session B must land at its bottom, never Session A's offset.
    for step in 0..10 {
        rt.wheel(tx_x, tx_y, 140.);
        rt.frame(1.2 + step as f64 * 0.02);
    }
    rt.frame(1.5);
    assert!(
        rt.state
            .scrolled_up
            .load(std::sync::atomic::Ordering::Acquire)
    );
    click(&mut rt, "session-phonon");
    assert_eq!(rt.state.data.selected, "phonon");
    assert!(rt.state.pin_bottom);

    let items_b = make_tall_items("beta");
    let sel_b = Selection {
        prefer_working: false,
        id: "phonon".into(),
        terminal: false,
        streaming: false,
        limit: 128,
        peer: None,
    };
    let sessions_clone = rt.state.data.sessions.clone();
    let cats_clone = rt.state.data.categories.clone();
    tx.send(Event::Refresh(
        sel_b,
        Box::new(Ok(Snapshot {
            selected: "phonon".into(),
            sessions: sessions_clone,
            categories: cats_clone,
            history: History {
                items: items_b,
                total: 40,
                ..History::default()
            },
            ..Snapshot::default()
        })),
    ))
    .unwrap();
    rt.frame(1.8);
    rt.frame(1.9);
    assert!(
        !rt.state
            .scrolled_up
            .load(std::sync::atomic::Ordering::Acquire),
        "switching to Session B must land cleanly at the bottom, not a random middle section"
    );
    assert!(rt.find("scroll-bottom").is_none());
}

#[test]
fn markdown_links_and_bare_paths_are_clickable_and_route_safely() {
    use crate::open_target::OpenPlan;
    let mut s = State::new();
    scenes::showcase(&mut s);
    let template = s.data.history.items[0].clone();
    let reply = lapis_core::TranscriptItem {
        id: "links-reply".into(),
        kind: lapis_core::TranscriptKind::Reply,
        title: "Assistant".into(),
        text: "See [GitHub](https://github.com/Infatoshi/lapis.rs), [thread.rs](file:///Users/infatoshi/dev/lapis.rs/core/crates/lapis-ui/src/ui/thread.rs#L124-L148), [clip.mp3](file:///tmp/clip.mp3), bare https://example.com/docs and /Users/infatoshi/dev/lapis.rs/README.md.".into(),
        ..template
    };
    s.data.history.items = vec![reply];
    s.data.history.total = 1;
    let mut rt = application().with_state(s).headless_runtime(
        (1120., 800.),
        Env {
            system_dark: true,
            scale: 2.,
        },
    );
    rt.frame(0.);

    let links: Vec<_> = rt
        .elements()
        .into_iter()
        .filter(|el| el.role == "link")
        .collect();
    assert!(
        links.len() >= 5,
        "expected >= 5 clickable links (md web, md file, md audio, bare url, bare path), got {}: {:?}",
        links.len(),
        links
            .iter()
            .map(|e| (&e.text, &e.label))
            .collect::<Vec<_>>()
    );

    // Click the audio link -> must route to QuickLook, never Apple Music.
    let audio_el = links
        .iter()
        .find(|el| {
            el.text.as_deref() == Some("clip.mp3")
                || el.label.as_deref().is_some_and(|l| l.contains("clip.mp3"))
        })
        .expect("clip.mp3 link element");
    let ax = audio_el.rect[0] + audio_el.rect[2] * 0.5;
    let ay = audio_el.rect[1] + audio_el.rect[3] * 0.5;
    rt.pointer_down(ax, ay);
    rt.pointer_up(ax, ay);
    rt.frame(0.05);
    assert!(
        matches!(rt.state.last_opened_plan, Some(OpenPlan::QuickLook { .. })),
        "expected QuickLook plan on audio click, got {:?}",
        rt.state.last_opened_plan
    );

    // Click the file:// code link -> must route to configured Editor with line 124.
    let code_el = links
        .iter()
        .find(|el| {
            el.text.as_deref() == Some("thread.rs")
                || el.label.as_deref().is_some_and(|l| l.contains("thread.rs"))
        })
        .expect("thread.rs link element");
    let cx = code_el.rect[0] + code_el.rect[2] * 0.5;
    let cy = code_el.rect[1] + code_el.rect[3] * 0.5;
    rt.pointer_down(cx, cy);
    rt.pointer_up(cx, cy);
    rt.frame(0.1);
    assert!(
        matches!(
            rt.state.last_opened_plan,
            Some(OpenPlan::Editor {
                line: Some(124),
                ..
            })
        ),
        "expected Editor line 124 plan on code click, got {:?}",
        rt.state.last_opened_plan
    );

    if let Ok(path) = std::env::var("LAPIS_TEST_LINKS_SNAP") {
        let mut snap_state = State::new();
        scenes::showcase(&mut snap_state);
        snap_state.data.history.items = rt.state.data.history.items.clone();
        snap_state.data.history.total = 1;
        let cfg = rune::tooling::HeadlessStepperConfig {
            size: Some((1120., 700.)),
            scale: 2.0,
            dark: true,
            ..Default::default()
        };
        if let Ok(mut stepper) = application().with_state(snap_state).headless_stepper(cfg)
            && let Ok((frame, _)) = stepper.step_and_read_rgba()
            && let Ok(file) = std::fs::File::create(&path)
        {
            let mut enc = png::Encoder::new(file, frame.width, frame.height);
            enc.set_color(png::ColorType::Rgba);
            enc.set_depth(png::BitDepth::Eight);
            if let Ok(mut w) = enc.write_header() {
                let _ = w.write_image_data(&frame.bytes);
            }
        }
    }
}
