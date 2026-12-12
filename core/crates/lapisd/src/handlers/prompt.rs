use crate::attention_judge::sha256_hex;
use crate::context_meter::window_for_model;
use crate::launch::resolve_agy_model_id;
use crate::mirror::{
    forward_mirrored_stop, forward_mirrored_submit, forward_to_lapis_control_sock,
};
use crate::session::now_ms;
use crate::state::DaemonState;
use lapis_core::{DaemonRequest, DaemonResponse, normalize_model_display};
use std::sync::{Arc, Mutex};

pub(super) fn handle(req: DaemonRequest, state: &Arc<Mutex<DaemonState>>) -> DaemonResponse {
    match req {
        DaemonRequest::DraftPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.draft_text = text.clone();
                        rec.mirrored
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let _ = forward_to_lapis_control_sock("draftPrompt", &id, Some(&text));
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: false,
            }
        }
        DaemonRequest::SendPrompt { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            rec.draft_text.clear();
                            rec.consume_offer(None);
                            rec.status = "working".into();
                            rec.turn_started_at_ms = now_ms();
                            guard.acknowledge_session(&id);
                            guard.persist();
                            true
                        } else if let Some(pty) = &rec.pty {
                            let payload = format!("{text}\r");
                            match pty.write_input(payload.as_bytes()) {
                                Ok(()) => {
                                    rec.draft_text.clear();
                                    rec.consume_offer(None);
                                    rec.status = "working".into();
                                    rec.turn_started_at_ms = now_ms();
                                    guard.acknowledge_session(&id);
                                    false
                                }
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored
                && let Err(error) = forward_mirrored_submit(&id, &text) {
                    return DaemonResponse::Error { error };
                }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: true,
            }
        }
        DaemonRequest::SendNow { id, text } => {
            let hash = sha256_hex(text.as_bytes());
            let mirrored_ctrl_c = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            let ctrl_c = !matches!(
                                rec.harness.as_str(),
                                "claude" | "codex" | "agy" | "omp"
                            );
                            rec.draft_text.clear();
                            rec.consume_offer(None);
                            rec.status = "working".into();
                            rec.turn_started_at_ms = now_ms();
                            guard.acknowledge_session(&id);
                            guard.persist();
                            Some(ctrl_c)
                        } else if let Some(pty) = &rec.pty {
                            // Harness-specific immediate steer / interrupt-and-send matching Moonshot:
                            // Claude: prompt + Ctrl-X Ctrl-S; Codex: Esc then prompt; Agy: text + Alt-M
                            let res = match rec.harness.as_str() {
                                "claude" => pty
                                    .write_input(format!("{text}\r").as_bytes())
                                    .and_then(|()| pty.write_input(b"\x18\x13")),
                                "codex" => pty
                                    .write_input(b"\x1b")
                                    .and_then(|()| pty.write_input(format!("{text}\r").as_bytes())),
                                "agy" => pty.write_input(format!("{text}\x1bm").as_bytes()),
                                _ => pty
                                    .write_input(b"\x1b")
                                    .and_then(|()| pty.write_input(format!("{text}\r").as_bytes())),
                            };
                            match res {
                                Ok(()) => {
                                    rec.draft_text.clear();
                                    rec.consume_offer(None);
                                    rec.status = "working".into();
                                    rec.turn_started_at_ms = now_ms();
                                    guard.acknowledge_session(&id);
                                    None
                                }
                                Err(error) => return DaemonResponse::Error { error },
                            }
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(ctrl_c) = mirrored_ctrl_c {
                let _ = forward_mirrored_stop(&id, ctrl_c);
                if let Err(error) = forward_mirrored_submit(&id, &text) {
                    return DaemonResponse::Error { error };
                }
            }
            DaemonResponse::PromptAck {
                id,
                sha256: hash,
                sent: true,
            }
        }
        DaemonRequest::Interrupt { id } => {
            let mirrored_ctrl_c = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        if rec.mirrored {
                            let ctrl_c = !matches!(
                                rec.harness.as_str(),
                                "claude" | "codex" | "agy" | "omp"
                            );
                            Some(ctrl_c)
                        } else if let Some(pty) = &rec.pty {
                            let bytes: &[u8] = match rec.harness.as_str() {
                                "claude" | "codex" | "agy" | "omp" => b"\x1b",
                                _ => b"\x03",
                            };
                            if let Err(error) = pty.write_input(bytes) {
                                return DaemonResponse::Error { error };
                            }
                            None
                        } else {
                            return DaemonResponse::Error {
                                error: "session has no PTY".into(),
                            };
                        }
                    }
                    None => {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    }
                },
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(ctrl_c) = mirrored_ctrl_c
                && let Err(error) = forward_mirrored_stop(&id, ctrl_c) {
                    return DaemonResponse::Error { error };
                }
            DaemonResponse::Ok {
                message: "interrupted".into(),
            }
        }
        DaemonRequest::SetModel { id, model, effort } => {
            let mut forward_cmd: Option<String> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let prev_model = rec.model.clone();
                        let prev_effort = rec.effort.clone();
                        let (m, e) = normalize_model_display(&model, &effort);
                        let mut model_changed = false;
                        let mut effort_changed = false;
                        if !m.is_empty() && m != prev_model {
                            rec.model = m;
                            rec.context_window = window_for_model(&model, &rec.model);
                            model_changed = true;
                        } else if !m.is_empty() {
                            rec.context_window = window_for_model(&model, &rec.model);
                        }
                        if !e.is_empty() && e != prev_effort {
                            rec.effort = e;
                            effort_changed = true;
                        }
                        if model_changed || effort_changed {
                            rec.model_override =
                                Some((rec.model.clone(), rec.effort.clone(), now_ms()));
                        }
                        let slash_cmd = if rec.harness == "agy" {
                            if model_changed {
                                resolve_agy_model_id(&model, &rec.model, &rec.effort)
                                    .map(|id| format!("/model {id}"))
                                    .or_else(|| Some(format!("/model {model}")))
                            } else if effort_changed {
                                Some(format!("/effort {}", rec.effort.to_ascii_lowercase()))
                            } else {
                                None
                            }
                        } else if rec.harness == "claude" {
                            if model_changed && !model.is_empty() {
                                Some(format!("/model {model}"))
                            } else if effort_changed && !rec.effort.is_empty() {
                                Some(format!("/effort {}", rec.effort.to_ascii_lowercase()))
                            } else {
                                None
                            }
                        } else {
                            None
                        };
                        if let Some(cmd) = slash_cmd {
                            if rec.mirrored {
                                forward_cmd = Some(cmd);
                            } else if let Some(pty) = &rec.pty {
                                let _ = pty.write_input(format!("{cmd}\r").as_bytes());
                            }
                        }
                        guard.persist();
                        DaemonResponse::Ok {
                            message: "model updated".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some(cmd) = forward_cmd
                && let Err(error) = forward_mirrored_submit(&id, &cmd) {
                    return DaemonResponse::Error { error };
                }
            resp
        }
        DaemonRequest::MarkOfferSeen { id, key } => match state.lock() {
            Ok(mut guard) => match guard.sessions.get_mut(&id) {
                Some(rec) => {
                    if let Some(offer) = &mut rec.offer
                        && offer.key == key
                    {
                        offer.seen = true;
                    }
                    DaemonResponse::Ok {
                        message: "offer seen".into(),
                    }
                }
                None => DaemonResponse::Error {
                    error: format!("unknown session {id}"),
                },
            },
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::UseOffer { id, key, send } => {
            let mut mirrored_forward: Option<(&'static str, String)> = None;
            let resp = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        let text = rec
                            .offer
                            .as_ref()
                            .filter(|o| o.key == key)
                            .map(|o| o.text.clone());
                        if let Some(text) = text {
                            if send {
                                if rec.mirrored {
                                    mirrored_forward = Some(("sendPrompt", text));
                                } else if let Some(pty) = &rec.pty {
                                    let _ = pty.write_input(format!("{text}\r").as_bytes());
                                }
                                rec.consume_offer(Some(&key));
                                guard.acknowledge_session(&id);
                                guard.persist();
                            } else {
                                rec.draft_text = text.clone();
                                if rec.mirrored {
                                    mirrored_forward = Some(("draftPrompt", text));
                                }
                            }
                        }
                        DaemonResponse::Ok {
                            message: "offer used".into(),
                        }
                    }
                    None => DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    },
                },
                Err(_) => DaemonResponse::Error {
                    error: "daemon state poisoned".into(),
                },
            };
            if let Some((op, text)) = mirrored_forward {
                if op == "sendPrompt" {
                    if let Err(error) = forward_mirrored_submit(&id, &text) {
                        return DaemonResponse::Error { error };
                    }
                } else {
                    let _ = forward_to_lapis_control_sock(op, &id, Some(&text));
                }
            }
            resp
        }
        _ => unreachable!(),
    }
}
