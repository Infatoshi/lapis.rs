use super::diff::{looks_like_unified_diff, parse_unified_diff_text};
use super::model::normalize_model_display;
use super::text::{clean_sender_token, extract_tag_inner, truncate_chars};
use super::{ParseState, ParsedTranscript, RunningTaskDto, RunningTaskState};
use serde_json::Value;

pub(super) fn is_subagent_tool(name: &str) -> bool {
    matches!(
        name,
        "invoke_subagent" | "Agent" | "Task" | "spawn_agent" | "CollabAgentToolCall" | "task"
    )
}

pub(super) fn is_background_command_tool(name: &str, args: Option<&Value>) -> Option<&'static str> {
    let obj = args.and_then(Value::as_object);
    if name == "Monitor" {
        return Some("monitor");
    }
    if name == "run_command"
        && let Some(obj) = obj
    {
        let is_daemon = obj
            .get("IsDaemon")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let bg = obj
            .get("background")
            .and_then(Value::as_bool)
            .unwrap_or(false)
            || obj
                .get("run_in_background")
                .and_then(Value::as_bool)
                .unwrap_or(false);
        let wait_ms = obj
            .get("WaitMsBeforeAsync")
            .and_then(Value::as_u64)
            .unwrap_or(u64::MAX);
        if is_daemon || bg || wait_ms <= 1000 {
            return Some("background");
        }
    }
    if matches!(name, "Bash" | "bash" | "exec_command" | "exec")
        && let Some(obj) = obj
    {
        let bg = obj
            .get("run_in_background")
            .and_then(Value::as_bool)
            .unwrap_or(false)
            || obj
                .get("background")
                .and_then(Value::as_bool)
                .unwrap_or(false)
            || obj
                .get("is_background")
                .and_then(Value::as_bool)
                .unwrap_or(false);
        if bg {
            return Some("background");
        }
    }
    None
}

pub(super) fn register_running_task_if_applicable(
    state: &mut ParseState,
    call_id: &str,
    tool_name: &str,
    args: Option<&Value>,
    summary: &str,
    started_at_ms: u64,
) {
    let obj = args.and_then(Value::as_object);
    if is_subagent_tool(tool_name) {
        let title = obj
            .and_then(|o| {
                [
                    "name",
                    "Name",
                    "nickname",
                    "description",
                    "Description",
                    "subagent_type",
                    "agent_type",
                    "role",
                    "toolSummary",
                ]
                .iter()
                .find_map(|k| {
                    o.get(*k)
                        .and_then(Value::as_str)
                        .filter(|s| !s.trim().is_empty())
                })
            })
            .map(|s| truncate_chars(s.trim(), 80))
            .unwrap_or_else(|| "Subagent".to_string());

        let subtitle = obj
            .and_then(|o| {
                [
                    "prompt",
                    "Prompt",
                    "message",
                    "task",
                    "instructions",
                    "description",
                    "Description",
                ]
                .iter()
                .find_map(|k| {
                    o.get(*k)
                        .and_then(Value::as_str)
                        .filter(|s| !s.trim().is_empty())
                })
            })
            .map(|s| truncate_chars(s.trim().lines().next().unwrap_or(s.trim()), 120))
            .unwrap_or_else(|| summary.to_string());

        let raw_model = obj
            .and_then(|o| {
                o.get("model")
                    .or_else(|| o.get("Model"))
                    .and_then(Value::as_str)
            })
            .unwrap_or("");
        let (model, _) = normalize_model_display(raw_model, "");
        let bg = obj
            .and_then(|o| {
                o.get("run_in_background")
                    .or_else(|| o.get("background"))
                    .or_else(|| o.get("async"))
                    .and_then(Value::as_bool)
            })
            .unwrap_or(false);

        state.pending_tasks.push(RunningTaskState {
            dto: RunningTaskDto {
                id: call_id.to_string(),
                kind: "subagent".into(),
                title,
                subtitle,
                model,
                started_at_ms,
                step_count: 1,
                status: "running".into(),
            },
            aliases: vec![call_id.to_string()],
            background: bg,
        });
        return;
    }

    if let Some(kind) = is_background_command_tool(tool_name, args) {
        let cmd = obj
            .and_then(|o| {
                [
                    "CommandLine",
                    "command",
                    "cmd",
                    "description",
                    "toolSummary",
                ]
                .iter()
                .find_map(|k| {
                    o.get(*k)
                        .and_then(Value::as_str)
                        .filter(|s| !s.trim().is_empty())
                })
            })
            .unwrap_or(summary);
        let bg = obj
            .and_then(|o| {
                o.get("IsDaemon")
                    .or_else(|| o.get("run_in_background"))
                    .or_else(|| o.get("background"))
                    .and_then(Value::as_bool)
            })
            .unwrap_or(kind == "monitor");
        state.pending_tasks.push(RunningTaskState {
            dto: RunningTaskDto {
                id: call_id.to_string(),
                kind: kind.to_string(),
                title: truncate_chars(cmd.trim().lines().next().unwrap_or(cmd.trim()), 64),
                subtitle: truncate_chars(cmd.trim(), 140),
                model: String::new(),
                started_at_ms,
                step_count: 1,
                status: "running".into(),
            },
            aliases: vec![call_id.to_string()],
            background: bg,
        });
    }
}

pub(super) fn task_matches_id(task: &RunningTaskState, target: &str) -> bool {
    !target.is_empty() && (task.dto.id == target || task.aliases.iter().any(|a| a == target))
}

pub(super) fn extract_spawned_agent_id(text: &str) -> Option<String> {
    if let Ok(val) = serde_json::from_str::<Value>(text.trim()) {
        for key in [
            "agent_id",
            "agentId",
            "task_id",
            "taskId",
            "backgroundTaskId",
            "shellId",
            "command_id",
        ] {
            if let Some(id) = val.get(key).and_then(Value::as_str)
                && !id.trim().is_empty()
            {
                return Some(id.trim().to_string());
            }
        }
    }
    for prefix in [
        "agentId:",
        "agent_id:",
        "task_id:",
        "taskId:",
        "backgroundTaskId:",
        "Command ID:",
    ] {
        if let Some(pos) = text.find(prefix) {
            let tok = clean_sender_token(&text[pos + prefix.len()..]);
            if !tok.is_empty() {
                return Some(tok);
            }
        }
    }
    None
}

fn is_async_launch_ack(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    lower.contains("launched successfully")
        || lower.contains("running in background")
        || lower.contains("command running in the background")
        || lower.contains("async agent launched")
        || (extract_spawned_agent_id(text).is_some()
            && !lower.contains("completed")
            && !lower.contains("finished")
            && !lower.contains("exited"))
}

pub(super) fn complete_or_update_task_on_tool_result(
    state: &mut ParseState,
    call_id: &str,
    result_text: &str,
) {
    if call_id.is_empty() {
        return;
    }
    let spawned_alias = extract_spawned_agent_id(result_text);
    let async_ack = is_async_launch_ack(result_text);

    if let Some(idx) = state
        .pending_tasks
        .iter()
        .position(|t| task_matches_id(t, call_id))
    {
        let keep_running =
            async_ack || (state.pending_tasks[idx].background && spawned_alias.is_some());
        if keep_running {
            if let Some(alias) = spawned_alias
                && !state.pending_tasks[idx].aliases.contains(&alias)
            {
                state.pending_tasks[idx].aliases.push(alias);
            }
            return;
        }
        state.pending_tasks.remove(idx);
    }
}

pub(super) fn complete_task_from_notification(state: &mut ParseState, text: &str) {
    if !text.contains("<task-notification>") && !text.contains("<subagent_notification>") {
        return;
    }
    let lower = text.to_ascii_lowercase();
    let is_terminal_status = [
        "completed",
        "failed",
        "killed",
        "error",
        "done",
        "stopped",
        "finished",
    ]
    .iter()
    .any(|kw| {
        extract_tag_inner(text, "status")
            .map(|s| s.to_ascii_lowercase().contains(kw))
            .unwrap_or_else(|| lower.contains(kw))
    });
    if !is_terminal_status {
        return;
    }
    for tag in ["task-id", "agent-id", "tool-use-id", "id"] {
        if let Some(tid) = extract_tag_inner(text, tag) {
            state.pending_tasks.retain(|t| !task_matches_id(t, tid));
        }
    }
}

pub(super) fn complete_task_by_stop_tool(state: &mut ParseState, name: &str, args: Option<&Value>) {
    if !matches!(name, "TaskStop" | "KillShell" | "close_agent") {
        return;
    }
    let Some(obj) = args.and_then(Value::as_object) else {
        return;
    };
    for key in ["task_id", "shell_id", "id", "agent_id", "target"] {
        if let Some(tid) = obj.get(key).and_then(Value::as_str) {
            state.pending_tasks.retain(|t| !task_matches_id(t, tid));
        }
    }
}

pub(super) fn finish_tool_call(
    out: &mut ParsedTranscript,
    state: &mut ParseState,
    call_id: &str,
    end_ts_ms: u64,
    explicit_duration_ms: u64,
    is_error: bool,
    result_text: &str,
) {
    if let Some((item_idx, start_ts_ms, _)) = state.pending_tools.remove(call_id)
        && let Some(item) = out.items.get_mut(item_idx)
    {
        if explicit_duration_ms > 0 {
            item.duration_ms = explicit_duration_ms;
        } else if start_ts_ms > 0 && end_ts_ms >= start_ts_ms {
            item.duration_ms = end_ts_ms - start_ts_ms;
        }
        item.status = if is_error {
            "error".into()
        } else {
            "done".into()
        };
        if item.added_lines == 0 && item.removed_lines == 0 && looks_like_unified_diff(result_text)
        {
            let diff = parse_unified_diff_text(result_text);
            item.added_lines = diff.added_lines;
            item.removed_lines = diff.removed_lines;
            item.diff_preview = diff.diff_preview;
        }
    }
    complete_or_update_task_on_tool_result(state, call_id, result_text);
}
