//! A private, in-memory daemon session. No daemon socket or live workspace.
use crate::{handlers::handle_request, state::DaemonState};
use lapis_core::{DaemonRequest as Q, DaemonResponse as R};
use std::{
    sync::{Arc, Mutex, atomic::AtomicBool},
    time::{Duration, Instant},
};

#[test]
fn styled_frame_round_trips_through_pty_and_wire() {
    let state = Arc::new(Mutex::new(DaemonState::new(None)));
    let shutdown = Arc::new(AtomicBool::new(false));
    let call = |q| {
        let r = handle_request(q, &state, &shutdown);
        serde_json::from_slice::<R>(&serde_json::to_vec(&r).unwrap()).unwrap()
    };
    let R::Spawned{session}=call(Q::Spawn{
        title:Some("frame-test".into()),category:None,harness:Some("shell".into()),program:Some("/bin/sh".into()),
        args:Some(vec!["-c".into(),r#"read word; printf '\033[2J\033[H\033[1;38;2;56;189;248m%s\033[0m\033[5 q\033[?2004h' "$word"; read done"#.into()]),
        cwd:Some("/tmp".into()),cols:Some(80),rows:Some(24),model:None,effort:None,conversation_path:None,remote_host:None,mode:None
    })else{panic!("spawn failed")};
    let id = session.id;
    assert!(matches!(
        call(Q::Resize {
            id: id.clone(),
            cols: 96,
            rows: 28
        }),
        R::Ok { .. }
    ));
    assert!(matches!(
        call(Q::Send {
            id: id.clone(),
            text: "lapis-frame\r".into()
        }),
        R::Ok { .. }
    ));
    let deadline = Instant::now() + Duration::from_secs(3);
    let (frame, rev) = loop {
        if let R::Rendered {
            frame: Some(f),
            revision,
            ..
        } = call(Q::Render {
            id: id.clone(),
            since_revision: None,
        }) && f.bracketed_paste
        {
            break (f, revision);
        }
        assert!(Instant::now() < deadline, "PTY did not respond");
        std::thread::sleep(Duration::from_millis(10));
    };
    assert_eq!((frame.cols, frame.rows, frame.cursor_shape), (96, 28, 0));
    assert_eq!(frame.lines[0][0].text, "lapis-frame");
    assert_eq!(
        (frame.lines[0][0].flags, frame.lines[0][0].fg),
        (1, 0x38bdf8)
    );
    assert!(matches!(
        call(Q::Render {
            id: id.clone(),
            since_revision: Some(rev)
        }),
        R::Rendered {
            unchanged: true,
            frame: None,
            ..
        }
    ));
    assert!(matches!(call(Q::Kill { id }), R::Ok { .. }));
}
