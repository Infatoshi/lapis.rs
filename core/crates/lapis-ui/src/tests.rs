use super::*;
use lapis_core::DaemonRequest as Q;
use rune::{Env, Key, KeyEvent, Mods, Runtime};

#[test]
fn cli_requires_a_headless_target() {
    let args = offscreen(vec!["--snap".into(), "out.png".into()]).unwrap();
    assert_eq!(args.scene.as_deref(), Some("live"));
    assert!(offscreen(vec!["--scene".into(), "showcase".into()]).is_none());
    assert!(offscreen(vec!["--snap".into(), "out.png".into(), "--native".into()]).is_none());
}

fn app() -> Runtime<State> {
    let mut s = State::new();
    scenes::showcase(&mut s);
    let mut rt = application().with_state(s).headless_runtime(
        (1440., 900.),
        Env {
            system_dark: true,
            scale: 2.,
        },
    );
    rt.frame(0.);
    rt
}
fn press(rt: &mut Runtime<State>, key: Key) {
    let cmd = matches!(key, Key::Command(_));
    rt.key(KeyEvent {
        key,
        mods: Mods {
            cmd,
            ..Default::default()
        },
    });
    rt.frame(1. / 60.);
}
fn click(rt: &mut Runtime<State>, target: &str) {
    let (x, y) = rt
        .find(target)
        .unwrap_or_else(|| panic!("Missing {target}"));
    rt.pointer_down(x, y);
    rt.pointer_up(x, y);
    rt.frame(1. / 60.);
}
#[test]
fn sidebar_switches_and_restores_drafts() {
    let mut rt = app();
    click(&mut rt, "composer");
    press(&mut rt, Key::Text("unfinished".into()));
    click(&mut rt, "session-phonon");
    assert_eq!(rt.state.data.selected, "phonon");
    assert!(rt.state.editor.text.is_empty());
    assert!(rt.state.data.history.items.is_empty());
    click(&mut rt, "session-lapis.rs");
    assert_eq!(rt.state.editor.text, "unfinished");
}
#[test]
fn model_navigation_and_thinking() {
    let mut rt = app();
    click(&mut rt, "composer");
    press(&mut rt, Key::Command('j'));
    press(&mut rt, Key::Down);
    press(&mut rt, Key::Right);
    let p = rt.state.panel.as_ref().unwrap();
    assert_eq!(p.model, 1);
    assert!(
        matches!(p.request(&rt.state),Q::SetModel{model,effort,..} if model=="gpt-6.2-astra"&&effort=="xhigh")
    );
    press(&mut rt, Key::Left);
    assert_eq!(rt.state.panel.as_ref().unwrap().depth, 2);
    press(&mut rt, Key::Tab);
    assert!(rt.state.panel.as_ref().unwrap().harnesses);
    press(&mut rt, Key::Up);
    press(&mut rt, Key::Enter);
    assert!(
        matches!(rt.state.panel.as_ref().unwrap().request(&rt.state),Q::SwitchHarness{harness,..} if harness=="claude")
    );
    press(&mut rt, Key::Escape);
    assert!(rt.state.panel.is_none());
}
#[test]
fn launcher_phases_back_and_dismiss() {
    let mut rt = app();
    for close in [Key::Command('t'), Key::Escape] {
        press(&mut rt, Key::Command('t'));
        assert!(rt.state.panel.as_ref().unwrap().harnesses);
        press(&mut rt, Key::Enter);
        assert!(!rt.state.panel.as_ref().unwrap().harnesses);
        press(&mut rt, Key::Backspace);
        assert!(rt.state.panel.as_ref().unwrap().harnesses);
        press(&mut rt, Key::Enter);
        press(&mut rt, close);
        assert!(rt.state.panel.is_none());
    }
}
#[test]
fn new_chat_fields_build_a_request_without_sending() {
    let mut rt = app();
    press(&mut rt, Key::Command('t'));
    press(&mut rt, Key::Enter);
    press(&mut rt, Key::Tab);
    press(&mut rt, Key::Left);
    for _ in 0..3 {
        press(&mut rt, Key::Tab)
    }
    press(&mut rt, Key::Text("Scratch".into()));
    let p = rt.state.panel.as_ref().unwrap();
    assert!(
        matches!(p.request(&rt.state),Q::Spawn{title:Some(t),mode:Some(m),..} if m=="auto"&&t=="Scratch")
    );
    assert!(rt.state.desktop.is_none());
}
#[test]
fn composer_accepts_offer_and_multiline_input() {
    let mut rt = app();
    let offer = rt.state.offer().unwrap().text.clone();
    click(&mut rt, "composer");
    press(&mut rt, Key::Tab);
    assert_eq!(rt.state.editor.text, offer);
    rt.key(KeyEvent {
        key: Key::Enter,
        mods: Mods {
            shift: true,
            ..Default::default()
        },
    });
    rt.frame(1. / 60.);
    press(&mut rt, Key::Text("One more check".into()));
    assert_eq!(rt.state.editor.text, format!("{offer}\nOne more check"));
}
#[test]
fn tool_steps_toggle_and_terminal_switches() {
    let mut rt = app();
    click(&mut rt, "work-cmd");
    assert!(rt.state.open.contains("work-cmd"));
    click(&mut rt, "mode-toggle");
    assert!(rt.state.terminal);
}
#[test]
fn read_transport_rejects_actions() {
    let err = daemon::read(Q::SetModel {
        id: String::new(),
        model: String::new(),
        effort: String::new(),
    })
    .unwrap_err();
    assert_eq!(err.kind(), std::io::ErrorKind::PermissionDenied)
}

// These two channels terminate in the test. There is no socket or worker.
#[test]
fn desktop_actions_reach_the_queue_and_keep_newer_edits() {
    use daemon::{Desktop, Event, Job};
    use std::sync::mpsc;
    let mut rt = app();
    let (jobs, requests) = mpsc::channel();
    let (tx, events) = mpsc::channel();
    rt.update(move |s, _| s.desktop = Some(Desktop { jobs, events }));
    rt.frame(1. / 60.);
    let outgoing = || {
        requests
            .try_iter()
            .find_map(|job| match job {
                Job::Action(q) => Some(*q),
                Job::Read(_) => None,
            })
            .expect("no action in desktop queue")
    };
    click(&mut rt, "composer");
    press(&mut rt, Key::Text("draft".into()));
    press(&mut rt, Key::Enter);
    let prompt = outgoing();
    assert!(matches!(&prompt,Q::SendPrompt{id,text} if id=="lapis.rs" && text=="draft"));
    press(&mut rt, Key::Text(" 2".into()));
    tx.send(Event::Done(
        Box::new(prompt),
        Box::new(Ok(lapis_core::DaemonResponse::PromptAck {
            id: "lapis.rs".into(),
            sha256: String::new(),
            sent: true,
        })),
    ))
    .unwrap();
    rt.frame(1. / 60.);
    assert_eq!(rt.state.editor.text, "draft 2");
    press(&mut rt, Key::Command('j'));
    press(&mut rt, Key::Left);
    press(&mut rt, Key::Enter);
    assert!(matches!(outgoing(),Q::SetModel{effort,..} if effort=="medium"));
    press(&mut rt, Key::Command('t'));
    press(&mut rt, Key::Enter);
    rt.key(KeyEvent {
        key: Key::Enter,
        mods: Mods {
            cmd: true,
            ..Default::default()
        },
    });
    rt.frame(1. / 60.);
    assert!(
        matches!(outgoing(),Q::Spawn{harness:Some(h),model:Some(m),..} if h=="codex"&&m=="gpt-6.3-astra")
    );
}

#[test]
fn tab_without_a_voice_frame_and_escape_restore_editor() {
    let mut rt = app();
    rt.update(|s, tx| {
        s.voice = None;
        tx.focus("composer", false)
    });
    rt.frame(1. / 60.);
    let offer = rt.state.offer().unwrap().text.clone();
    press(&mut rt, Key::Tab);
    press(&mut rt, Key::Command('j'));
    press(&mut rt, Key::Escape);
    press(&mut rt, Key::Text(" Now.".into()));
    assert_eq!(rt.state.editor.text, format!("{offer} Now."));
}

#[test]
fn long_drafts_scroll_above_send_controls() {
    let mut rt = app();
    click(&mut rt, "composer");
    press(
        &mut rt,
        Key::Text("A long line of draft text.\n".repeat(20)),
    );
    for _ in 0..60 {
        rt.frame(1. / 60.);
    }
    assert!(rt.scroll_max_f64("draft-scroll").unwrap().1 > 0.);
    let [_, y, _, h] = rt.presented("draft-scroll").unwrap().0;
    let [_, send_y, _, _] = rt.presented("send").unwrap().0;
    assert!(y + h <= send_y);
}

#[test]
fn strict_cli_accepts_retina_and_rejects_native() {
    let args = "--snap out.png --scene terminal --size 1440x900 --scale 2 --settle";
    let parsed = offscreen(args.split_whitespace().map(String::from).collect()).unwrap();
    assert_eq!(parsed.scene.as_deref(), Some("terminal"));
    assert!(offscreen(vec!["--snap".into()]).is_none());
    assert!(offscreen(vec!["--native".into()]).is_none());
}
#[test]
fn category_navigation_and_search() {
    let mut rt = app();
    press(&mut rt, Key::Command('2'));
    assert_eq!(rt.state.data.selected, "brrr");
    press(&mut rt, Key::Command('k'));
    press(&mut rt, Key::Text("phonon".into()));
    press(&mut rt, Key::Enter);
    assert_eq!(rt.state.data.selected, "phonon");
    assert!(rt.state.desktop.is_none());
}
#[test]
fn history_keeps_the_unsent_line() {
    let mut rt = app();
    click(&mut rt, "composer");
    press(&mut rt, Key::Text("saved".into()));
    press(&mut rt, Key::Up);
    assert!(rt.state.editor.text.contains("model"));
    press(&mut rt, Key::Down);
    assert_eq!(rt.state.editor.text, "saved");
}
#[test]
fn slash_and_keyboard_settings() {
    let mut rt = app();
    rt.update(|s, _| {
        s.commands.push(lapis_core::SlashCommandDto {
            name: "help".into(),
            description: "Help".into(),
            opens_terminal: false,
            source: "builtin".into(),
        })
    });
    click(&mut rt, "composer");
    press(&mut rt, Key::Text("/h".into()));
    press(&mut rt, Key::Tab);
    assert_eq!(rt.state.editor.text, "/help ");
    press(&mut rt, Key::Command(','));
    press(&mut rt, Key::Down);
    press(&mut rt, Key::Right);
    assert_eq!(rt.state.config.reading_size, 16);
    press(&mut rt, Key::Escape);
    assert_eq!(rt.state.editor.text, "/help ");
}
#[test]
fn terminal_and_session_commands_use_only_a_mock_queue() {
    use daemon::{Desktop, Job};
    use std::sync::mpsc;
    let mut rt = app();
    let (jobs, rx) = mpsc::channel();
    let (_tx, events) = mpsc::channel();
    rt.update(move |s, _| {
        scenes::terminal(s);
        s.term.find = false;
        s.desktop = Some(Desktop { jobs, events });
    });
    rt.frame(0.01);
    press(&mut rt, Key::Text("pwd".into()));
    press(&mut rt, Key::Enter);
    press(&mut rt, Key::Command('w'));
    rt.key(KeyEvent {
        key: Key::Command('t'),
        mods: Mods {
            cmd: true,
            shift: true,
            ..Default::default()
        },
    });
    rt.frame(1. / 60.);
    let actions = rx
        .try_iter()
        .filter_map(|j| match j {
            Job::Action(q) => Some(*q),
            _ => None,
        })
        .collect::<Vec<_>>();
    assert!(
        actions
            .iter()
            .any(|a| matches!(a,Q::Send{text,..} if text=="pwd"))
    );
    assert!(
        actions
            .iter()
            .any(|a| matches!(a,Q::Send{text,..} if text=="\r"))
    );
    assert!(
        actions
            .iter()
            .any(|a| matches!(a,Q::Kill{id} if id=="lapis.rs"))
    );
    assert!(actions.iter().any(|a| matches!(a, Q::ReopenClosed)));
}
#[test]
fn picker_never_obscures_long_drafts() {
    let mut rt = app();
    click(&mut rt, "composer");
    let text = "Line one\n".repeat(8);
    press(&mut rt, Key::Text(text.clone()));
    press(&mut rt, Key::Command('j'));
    for _ in 0..60 {
        rt.frame(1. / 60.);
    }
    let [_, top, _, h] = rt.presented("model-list").unwrap().0;
    let [_, draft, _, _] = rt.presented("compose-frame").unwrap().0;
    assert!(top + h <= draft);
    assert_eq!(rt.state.editor.text, text);
}

mod workspace;
#[test]
fn launch_services_arguments_stay_interactive_unless_snap_is_present() {
    assert!(!has_snap(["-psn_0_12345"]));
    assert!(!has_snap(["-NSDocumentRevisionsDebugMode", "YES"]));
    assert!(has_snap(["-psn_0_12345", "--snap", "file.png"]));
    assert!(has_snap(["--snap"]));
    assert!(has_snap(["--snap=out.png"]));
}
