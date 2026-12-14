mod attention_judge;
mod chime;
mod cli;
mod config;
mod context_meter;
mod conversation_index;
mod gateway;
mod handlers;
mod importer;
mod launch;
mod mirror;
mod next_prompt;
mod palette;
mod pty;
mod server;
mod session;
mod state;
mod tools_and_models;
mod transcript_locator;
mod turn_watcher;
mod usage_meter;

fn main() {
    cli::run();
}

#[cfg(test)]
mod styled_pty;

#[cfg(test)]
mod tests {
    use super::attention_judge::sha256_hex;
    use super::gateway;
    use super::handlers::handle_request;
    use super::launch::resolve_agy_model_id;
    use super::mirror::MirroredSession;
    use super::pty::PtySession;
    use super::session::{SessionRecord, now_ms};
    use super::state::DaemonState;
    use lapis_core::{DaemonRequest, DaemonResponse, OfferInfo};
    use std::env;
    use std::fs;
    use std::io::Read;
    use std::io::Write;
    use std::net::TcpStream;
    use std::sync::atomic::AtomicBool;
    use std::sync::{Arc, Mutex};
    use std::thread;
    use std::time::Duration;
    use uuid::Uuid;

    #[test]
    fn spawns_real_pty_and_captures_alacritty_output() {
        let session = PtySession::spawn(
            "test-1".into(),
            "echo-test".into(),
            "/bin/sh".into(),
            vec!["-c".into(), "printf 'lapis-rs-pty-ok\\n'; sleep 0.2".into()],
            "/tmp".into(),
            80,
            24,
        )
        .expect("spawn pty");

        let mut captured = String::new();
        for _ in 0..30 {
            thread::sleep(Duration::from_millis(25));
            captured = session.capture_plain().expect("capture");
            if captured.contains("lapis-rs-pty-ok") {
                break;
            }
        }
        assert!(
            captured.contains("lapis-rs-pty-ok"),
            "expected PTY output via Alacritty, got: {captured:?}"
        );
    }

    #[test]
    fn eight_session_concurrent_burst_soak_zero_dropped_bytes() {
        let mut sessions = Vec::new();
        for idx in 0..8 {
            let script = format!(
                "i=1; while [ $i -le 120 ]; do printf 'S{idx}-LINE-%03d\\n' $i; i=$((i+1)); done; printf 'S{idx}-END-OK\\n'; sleep 0.3"
            );
            let session = PtySession::spawn(
                format!("soak-{idx}"),
                format!("soak-{idx}"),
                "/bin/sh".into(),
                vec!["-c".into(), script],
                "/tmp".into(),
                80,
                24,
            )
            .expect("spawn soak pty");
            sessions.push((idx, session));
        }

        for (idx, session) in &sessions {
            let sentinel = format!("S{idx}-END-OK");
            let mut plain = String::new();
            for _ in 0..80 {
                thread::sleep(Duration::from_millis(25));
                plain = session.capture_plain().expect("capture");
                if plain.contains(&sentinel) {
                    break;
                }
            }
            assert!(
                plain.contains(&sentinel),
                "session {idx} missed end sentinel {sentinel}: {plain:?}"
            );
            let (rev, frame) = session.render_frame(None).expect("render");
            assert!(rev > 1 && frame.is_some());
            let (rev2, unchanged) = session.render_frame(Some(rev)).expect("unchanged");
            assert_eq!(rev, rev2);
            assert!(unchanged.is_none());
        }
    }

    #[test]
    fn category_crud_reopen_closed_and_gateway_work_end_to_end() {
        let state = Arc::new(Mutex::new(DaemonState::new(None)));
        let shutdown = Arc::new(AtomicBool::new(false));
        let spawned = handle_request(
            DaemonRequest::Spawn {
                title: Some("gw".into()),
                category: Some("apps".into()),
                harness: Some("agy".into()),
                program: Some("/bin/sh".into()),
                args: Some(vec!["-c".into(), "sleep 0.5".into()]),
                cwd: Some("/tmp".into()),
                cols: Some(80),
                rows: Some(24),
                model: Some("gemini-4-neon-xhigh".into()),
                effort: Some("xhigh".into()),
                conversation_path: None,
                remote_host: None,
                mode: None,
            },
            &state,
            &shutdown,
        );
        let sid = match spawned {
            DaemonResponse::Spawned { session } => {
                assert_eq!(
                    (session.model.as_str(), session.effort.as_str()),
                    ("Neon", "xhigh")
                );
                assert!(!session.category_color.is_empty());
                assert!(!session.mirrored);
                session.id
            }
            other => panic!("expected Spawned, got {other:?}"),
        };

        assert!(matches!(
            handle_request(
                DaemonRequest::CreateCategory {
                    name: "research".into(),
                    color: Some("#b69cff".into()),
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(
                DaemonRequest::MoveSession {
                    id: sid.clone(),
                    category: "research".into(),
                    index: None,
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(
                DaemonRequest::Scroll {
                    id: sid.clone(),
                    delta: -3,
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));

        let ack = handle_request(
            DaemonRequest::DraftPrompt {
                id: sid.clone(),
                text: "ship it".into(),
            },
            &state,
            &shutdown,
        );
        match ack {
            DaemonResponse::PromptAck { sha256, sent, .. } => {
                assert!(!sent);
                assert_eq!(sha256, sha256_hex(b"ship it"));
            }
            other => panic!("expected PromptAck, got {other:?}"),
        }

        let st = Arc::clone(&state);
        let sd = Arc::clone(&shutdown);
        let bound = gateway::spawn_gateway(
            "127.0.0.1:0".into(),
            Some("secret-tok".into()),
            Arc::new(move |r| handle_request(r, &st, &sd)),
        )
        .expect("spawn gateway");

        let mut stream = TcpStream::connect(bound).expect("connect gateway");
        stream
            .write_all(b"GET /api/sessions HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer secret-tok\r\n\r\n")
            .unwrap();
        let mut resp = String::new();
        stream.read_to_string(&mut resp).unwrap();
        assert!(resp.contains("200 OK"), "got: {resp}");
        assert!(
            resp.contains(&sid),
            "expected session id in gateway body: {resp}"
        );

        // Kill and reopen closed agent
        assert!(matches!(
            handle_request(DaemonRequest::Kill { id: sid }, &state, &shutdown),
            DaemonResponse::Ok { .. }
        ));
        assert!(matches!(
            handle_request(DaemonRequest::ReopenClosed, &state, &shutdown),
            DaemonResponse::Spawned { .. }
        ));
    }

    #[test]
    fn mirrored_ping_acknowledgement_persists_across_snapshots_and_restart() {
        let dir = env::temp_dir().join(format!("lapis-ack-test-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).unwrap();
        let state_path = dir.join("daemon.state.json");

        let make_mirror = |id: &str, needed_at_ms: u64, status: &str| MirroredSession {
            id: id.into(),
            title: id.into(),
            category: "apps".into(),
            category_color: "#6fa6ff".into(),
            harness: "agy".into(),
            program: "agy".into(),
            cwd: "/tmp".into(),
            model: "Neon".into(),
            effort: "high".into(),
            view_mode: "thread".into(),
            status: status.into(),
            needs_me: true,
            unseen: true,
            judge_reason: "Done".into(),
            conversation_path: String::new(),
            remote_host: String::new(),
            context_tokens: 0,
            context_window: 0,
            offer: None,
            attention_requests: Vec::new(),
            turn_started_at_ms: 0,
            needed_at_ms,
            queue_mode: "queue".into(),
        };

        let now = now_ms();
        let recent = now.saturating_sub(5_000);
        let stale_old = now.saturating_sub(2 * 60 * 60 * 1000);

        let mut ds = DaemonState::new(Some(state_path.clone()));
        ds.apply_mirror_snapshot(
            vec![
                make_mirror("m-recent", recent, "idle"),
                make_mirror("m-stale", stale_old, "idle"),
                make_mirror("m-other", recent, "idle"),
            ],
            false,
        );
        // Focused session m-recent and >15m pre-boot stale m-stale are clean; m-other stays unseen.
        assert!(!ds.sessions["m-recent"].unseen);
        assert!(!ds.sessions["m-stale"].unseen);
        assert!(ds.sessions["m-other"].unseen);

        // Focusing m-other clears it and keeps it cleared across subsequent mirror polls + restarts.
        let state = Arc::new(Mutex::new(ds));
        let shutdown = Arc::new(AtomicBool::new(false));
        assert!(matches!(
            handle_request(
                DaemonRequest::FocusAgent {
                    id: "m-other".into()
                },
                &state,
                &shutdown,
            ),
            DaemonResponse::Ok { .. }
        ));
        {
            let mut g = state.lock().unwrap();
            g.apply_mirror_snapshot(
                vec![
                    make_mirror("m-recent", recent, "idle"),
                    make_mirror("m-other", recent, "idle"),
                ],
                false,
            );
            assert!(!g.sessions["m-other"].unseen);
            assert!(!g.sessions["m-other"].needs_me);
        }

        // Simulate restart loading persisted acknowledged_at_ms
        let mut reloaded = DaemonState::new(Some(state_path.clone()));
        reloaded.apply_mirror_snapshot(vec![make_mirror("m-other", recent, "idle")], false);
        assert!(!reloaded.sessions["m-other"].unseen);

        // Genuine newer turn (newer timestamp) surfaces cleanly until cleared via MarkAllSeen
        let newer = now_ms() + 10_000;
        reloaded.focused_id = Some("m-recent".into());
        reloaded.apply_mirror_snapshot(
            vec![
                make_mirror("m-recent", recent, "idle"),
                make_mirror("m-other", newer, "idle"),
            ],
            false,
        );
        assert!(reloaded.sessions["m-other"].unseen);
        let state2 = Arc::new(Mutex::new(reloaded));
        assert!(matches!(
            handle_request(DaemonRequest::MarkAllSeen, &state2, &shutdown),
            DaemonResponse::Ok { .. }
        ));
        assert!(!state2.lock().unwrap().sessions["m-other"].unseen);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn resolve_agy_model_and_override_prevent_mirror_snapback() {
        assert_eq!(
            resolve_agy_model_id("Hydrogen", "Hydrogen", "Medium").as_deref(),
            Some("gemini-4-hydrogen-medium")
        );
        assert_eq!(
            resolve_agy_model_id("gemini-4-neon-high", "Neon", "High").as_deref(),
            Some("gemini-4-neon-high")
        );
        assert_eq!(
            resolve_agy_model_id("Carbon", "Carbon", "xhigh").as_deref(),
            Some("gemini-4-carbon-high")
        );
        assert_eq!(
            resolve_agy_model_id("Opus 5.5", "Opus 5.5", "medium").as_deref(),
            Some("claude-opus-5-5-medium")
        );

        let stale = MirroredSession {
            id: "s-agy".into(),
            title: "Test".into(),
            category: "General".into(),
            category_color: "".into(),
            harness: "agy".into(),
            program: "agy".into(),
            cwd: "/tmp".into(),
            model: "Neon".into(),
            effort: "High".into(),
            view_mode: "visual".into(),
            status: "idle".into(),
            needs_me: false,
            unseen: false,
            judge_reason: "".into(),
            conversation_path: "".into(),
            remote_host: "".into(),
            context_tokens: 0,
            context_window: 1_000_000,
            offer: None,
            attention_requests: vec![],
            turn_started_at_ms: 0,
            needed_at_ms: 0,
            queue_mode: "queue".into(),
        };
        let mut rec = SessionRecord::from_mirrored(stale.clone(), false);
        rec.model = "Hydrogen".into();
        rec.effort = "Medium".into();
        rec.model_override = Some(("Hydrogen".into(), "Medium".into(), now_ms()));

        // Mirror still reports stale Neon/High -> override must hold.
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false, true);
        assert_eq!(rec.model, "Hydrogen");
        assert_eq!(rec.effort, "Medium");
        assert!(rec.model_override.is_some());

        // Mirror catches up to Hydrogen/Medium -> override clears cleanly.
        let mut caught_up = stale;
        caught_up.model = "Hydrogen".into();
        caught_up.effort = "Medium".into();
        let _ = rec.update_from_mirrored(caught_up, None, 0, false, true);
        assert_eq!(rec.model, "Hydrogen");
        assert_eq!(rec.effort, "Medium");
        assert!(rec.model_override.is_none());
    }

    #[test]
    fn consume_offer_suppresses_stale_mirror_until_offer_changes() {
        let stale_offer = OfferInfo {
            key: "offer-1".into(),
            text: "run tests".into(),
            author: "assistant".into(),
            seen: false,
        };
        let mut stale = MirroredSession {
            id: "s-offer".into(),
            title: "Offer".into(),
            category: "General".into(),
            category_color: "".into(),
            harness: "codex".into(),
            program: "codex".into(),
            cwd: "/tmp".into(),
            model: "GPT".into(),
            effort: "high".into(),
            view_mode: "thread".into(),
            status: "idle".into(),
            needs_me: true,
            unseen: true,
            judge_reason: "".into(),
            conversation_path: "".into(),
            remote_host: "".into(),
            context_tokens: 0,
            context_window: 200_000,
            offer: Some(stale_offer.clone()),
            attention_requests: vec![],
            turn_started_at_ms: 0,
            needed_at_ms: 0,
            queue_mode: "queue".into(),
        };
        let mut rec = SessionRecord::from_mirrored(stale.clone(), false);
        rec.consume_offer(None);
        assert!(rec.offer.is_none());
        assert_eq!(rec.suppressed_offer_key.as_deref(), Some("offer-1"));

        // Mirror still carries stale offer-1 -> stays suppressed.
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false, true);
        assert!(rec.offer.is_none());

        // Mirror clears offer, then later emits a new offer-2 -> surfaces normally.
        stale.offer = None;
        let _ = rec.update_from_mirrored(stale.clone(), None, 0, false, true);
        assert!(rec.suppressed_offer_key.is_none());

        stale.offer = Some(OfferInfo {
            key: "offer-2".into(),
            text: "push changes".into(),
            author: "assistant".into(),
            seen: false,
        });
        let _ = rec.update_from_mirrored(stale, None, 0, false, true);
        assert_eq!(rec.offer.as_ref().map(|o| o.key.as_str()), Some("offer-2"));
    }
}
