use crate::config;
use crate::mirror::{forward_mirrored_control, resolve_mirror_category_id};
use crate::palette::resolve_color_hex;
use crate::state::{DaemonState, mirror_enabled};
use lapis_core::{DaemonRequest, DaemonResponse};
use serde_json::json;
use std::sync::{Arc, Mutex};

pub(super) fn handle(req: DaemonRequest, state: &Arc<Mutex<DaemonState>>) -> DaemonResponse {
    match req {
        DaemonRequest::FocusAgent { id } => match state.lock() {
            Ok(mut guard) => {
                if guard.sessions.contains_key(&id) {
                    guard.acknowledge_session(&id);
                    guard.focused_id = Some(id);
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "focused".into(),
                    }
                } else {
                    DaemonResponse::Error {
                        error: format!("unknown session {id}"),
                    }
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::MarkAllSeen => match state.lock() {
            Ok(mut guard) => {
                guard.acknowledge_all();
                guard.persist();
                DaemonResponse::Ok {
                    message: "all notifications cleared".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::BrowserOpen { url } => match state.lock() {
            Ok(mut guard) => {
                guard.browser_url = if url.trim().is_empty() {
                    None
                } else {
                    Some(url.trim().to_string())
                };
                DaemonResponse::Ok {
                    message: "browser updated".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::CreateCategory { name, color } => {
            let trimmed = name.trim().to_string();
            let (resp, existed) = match state.lock() {
                Ok(mut guard) => {
                    let target = if trimmed.is_empty() {
                        "general"
                    } else {
                        trimmed.as_str()
                    };
                    let existed = guard.categories.iter().any(|c| c.name == target);
                    let resolved = guard.ensure_category(&name, color.as_deref());
                    guard
                        .config
                        .category_colors
                        .insert(trimmed.clone(), resolved);
                    let _ = config::save_category_colors(&guard.config, &[&trimmed]);
                    (
                        DaemonResponse::Ok {
                            message: "category created".into(),
                        },
                        existed,
                    )
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if mirror_enabled()
                && !trimmed.is_empty()
                && !existed
                && resolve_mirror_category_id(&trimmed).is_none()
            {
                let _ = forward_mirrored_control(json!({
                    "request": "createCategory",
                    "name": trimmed,
                }));
            }
            resp
        }
        DaemonRequest::RenameCategory { old_name, new_name } => {
            let clean = new_name.trim().to_string();
            if clean.is_empty() {
                return DaemonResponse::Error {
                    error: "category name cannot be empty".into(),
                };
            }
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&old_name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if let Some(cat) = guard.categories.iter_mut().find(|c| c.name == old_name) {
                        cat.name = clean.clone();
                    }
                    if let Some(col) = guard.config.category_colors.remove(&old_name) {
                        guard.config.category_colors.insert(clean.clone(), col);
                        let _ = config::save_category_colors(&guard.config, &[&old_name, &clean]);
                    }
                    for rec in guard.sessions.values_mut() {
                        if rec.category == old_name {
                            rec.category = clean.clone();
                        }
                    }
                    guard.persist();
                    DaemonResponse::Ok {
                        message: "category renamed".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "renameCategory",
                    "id": cid,
                    "name": clean,
                }));
            }
            resp
        }
        DaemonRequest::SetCategoryColor { name, color } => match state.lock() {
            Ok(mut guard) => {
                let hex = resolve_color_hex(&color).unwrap_or_else(|| color.clone());
                let _ = guard.ensure_category(&name, Some(&hex));
                guard
                    .config
                    .category_colors
                    .insert(name.clone(), hex.clone());
                for rec in guard.sessions.values_mut() {
                    if rec.category == name {
                        rec.category_color = hex.clone();
                    }
                }
                let _ = config::save_category_colors(&guard.config, &[&name]);
                DaemonResponse::Ok {
                    message: "category color updated".into(),
                }
            }
            Err(_) => DaemonResponse::Error {
                error: "daemon state poisoned".into(),
            },
        },
        DaemonRequest::RemoveCategory { name } => {
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if guard.categories.len() <= 1 {
                        return DaemonResponse::Error {
                            error: "cannot remove the last category".into(),
                        };
                    }
                    let has_sessions = guard.sessions.values().any(|s| s.category == name);
                    if has_sessions {
                        return DaemonResponse::Error {
                            error: format!("category '{name}' is not empty"),
                        };
                    }
                    guard.categories.retain(|c| c.name != name);
                    guard.config.category_colors.remove(&name);
                    let _ = config::save_category_colors(&guard.config, &[&name]);
                    DaemonResponse::Ok {
                        message: "category removed".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "removeCategory",
                    "id": cid,
                }));
            }
            resp
        }
        DaemonRequest::ReorderCategory { name, index } => {
            let mirror_cat_id = if mirror_enabled() {
                resolve_mirror_category_id(&name)
            } else {
                None
            };
            let resp = match state.lock() {
                Ok(mut guard) => {
                    if let Some(pos) = guard.categories.iter().position(|c| c.name == name) {
                        let item = guard.categories.remove(pos);
                        let target = index.min(guard.categories.len());
                        guard.categories.insert(target, item);
                    }
                    DaemonResponse::Ok {
                        message: "category reordered".into(),
                    }
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if let Some(cid) = mirror_cat_id {
                let _ = forward_mirrored_control(json!({
                    "request": "placeCategory",
                    "id": cid,
                    "index": index,
                }));
            }
            resp
        }
        DaemonRequest::RenameSession { id, title } => {
            let clean = title.trim().to_string();
            let is_mirrored = match state.lock() {
                Ok(mut guard) => match guard.sessions.get_mut(&id) {
                    Some(rec) => {
                        rec.title = clean.clone();
                        let mirrored = rec.mirrored;
                        guard.persist();
                        mirrored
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
                && let Err(error) = forward_mirrored_control(json!({
                    "request": "renameAgent",
                    "id": id,
                    "title": clean,
                }))
            {
                return DaemonResponse::Error { error };
            }
            DaemonResponse::Ok {
                message: "session renamed".into(),
            }
        }
        DaemonRequest::MoveSession {
            id,
            category,
            index,
        } => {
            let is_mirrored = match state.lock() {
                Ok(mut guard) => {
                    let color = guard.ensure_category(&category, None);
                    let mirrored = if let Some(rec) = guard.sessions.get_mut(&id) {
                        rec.category = category.clone();
                        rec.category_color = color;
                        rec.mirrored
                    } else {
                        return DaemonResponse::Error {
                            error: format!("unknown session {id}"),
                        };
                    };
                    if let Some(target_idx) = index {
                        guard.order.retain(|x| x != &id);
                        let cat_positions: Vec<usize> = guard
                            .order
                            .iter()
                            .enumerate()
                            .filter_map(|(pos, sid)| {
                                guard
                                    .sessions
                                    .get(sid)
                                    .filter(|r| r.category == category)
                                    .map(|_| pos)
                            })
                            .collect();
                        let insert_pos = if let Some(&pos) = cat_positions.get(target_idx) {
                            pos
                        } else if let Some(&last_pos) = cat_positions.last() {
                            last_pos + 1
                        } else {
                            guard.order.len()
                        };
                        let clamped = insert_pos.min(guard.order.len());
                        guard.order.insert(clamped, id.clone());
                    }
                    guard.persist();
                    mirrored
                }
                Err(_) => {
                    return DaemonResponse::Error {
                        error: "daemon state poisoned".into(),
                    };
                }
            };
            if is_mirrored {
                let target_cat = resolve_mirror_category_id(&category).unwrap_or(category);
                let _ = forward_mirrored_control(json!({
                    "request": "placeAgent",
                    "id": id,
                    "category": target_cat,
                    "index": index.unwrap_or(1usize << 20),
                }));
            }
            DaemonResponse::Ok {
                message: "session moved".into(),
            }
        }
        _ => unreachable!(),
    }
}
