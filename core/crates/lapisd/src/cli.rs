use crate::attention_judge;
use crate::importer;
use crate::next_prompt;
use crate::server::run_daemon;
use crate::turn_watcher;
use lapis_core::{DaemonRequest, DaemonResponse, default_socket_path};
use std::env;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process;

fn send_request(socket_path: &Path, req: &DaemonRequest) -> Result<DaemonResponse, String> {
    let mut stream = UnixStream::connect(socket_path)
        .map_err(|e| format!("connect {}: {e}", socket_path.display()))?;
    let payload = serde_json::to_string(req).map_err(|e| format!("serialize: {e}"))?;
    writeln!(stream, "{payload}").map_err(|e| format!("write: {e}"))?;
    stream.flush().map_err(|e| format!("flush: {e}"))?;
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("read: {e}"))?;
    serde_json::from_str::<DaemonResponse>(line.trim())
        .map_err(|e| format!("parse response: {e}"))
}

fn take_flag(args: &mut Vec<String>, flag: &str) -> Option<String> {
    if let Some(pos) = args.iter().position(|a| a == flag)
        && pos + 1 < args.len()
    {
        let val = args.remove(pos + 1);
        args.remove(pos);
        return Some(val);
    }
    None
}

pub(crate) fn run() {
    let mut args: Vec<String> = env::args().skip(1).collect();
    let socket = take_flag(&mut args, "--socket")
        .map(PathBuf::from)
        .unwrap_or_else(default_socket_path);
    let gateway_addr = take_flag(&mut args, "--gateway");
    let gateway_token = take_flag(&mut args, "--token");
    let cmd = args.first().map(String::as_str).unwrap_or("help");

    let result: Result<(), String> = match cmd {
        "daemon" => run_daemon(&socket, gateway_addr, gateway_token),
        "ping" => send_request(&socket, &DaemonRequest::Ping).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "ls" => send_request(&socket, &DaemonRequest::List).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "sync-mirror" => send_request(&socket, &DaemonRequest::SyncMirror).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "tools" => send_request(&socket, &DaemonRequest::ProbeTools { force: true }).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "usage" => send_request(&socket, &DaemonRequest::GetUsage).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        "conversations" => send_request(
            &socket,
            &DaemonRequest::ListConversations {
                query: args.get(1).cloned(),
                limit: Some(40),
            },
        )
        .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap())),
        "tab-pool" => {
            let pool = next_prompt::load_tab_pool();
            println!("{}", serde_json::to_string_pretty(&pool).unwrap());
            Ok(())
        }
        "spawn" => {
            let title = args.get(1).cloned();
            let program = args.get(2).cloned();
            let extra = if args.len() > 3 {
                Some(args[3..].to_vec())
            } else {
                None
            };
            send_request(
                &socket,
                &DaemonRequest::Spawn {
                    title,
                    category: None,
                    harness: None,
                    program,
                    args: extra,
                    cwd: None,
                    cols: Some(100),
                    rows: Some(32),
                    model: None,
                    effort: None,
                    conversation_path: None,
                    remote_host: None,
                    mode: None,
                },
            )
            .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "send" => {
            if args.len() < 3 {
                Err("usage: lapisd send <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Send {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "send-prompt" => {
            if args.len() < 3 {
                Err("usage: lapisd send-prompt <id> <text>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::SendPrompt {
                        id: args[1].clone(),
                        text: args[2..].join(" "),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "capture" => {
            if args.len() < 2 {
                Err("usage: lapisd capture <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "judge" => {
            if args.len() < 2 {
                Err("usage: lapisd judge <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Capture {
                        id: args[1].clone(),
                    },
                )
                .map(|r| {
                    if let DaemonResponse::Captured { id, text, .. } = r {
                        let verdict =
                            attention_judge::evaluate_live(&id, &id, "Turn finished", &text);
                        println!("{}", serde_json::to_string_pretty(&verdict).unwrap());
                    }
                })
            }
        }
        "predict" => (|| -> Result<(), String> {
            if args.len() < 2 {
                return Err("usage: lapisd predict <id>".into());
            }
            let target_id = args[1].clone();
            let pool = next_prompt::load_tab_pool();
            let entry = pool
                .first()
                .ok_or_else(|| "next-prompt tab pool is empty".to_string())?;
            let resp = send_request(
                &socket,
                &DaemonRequest::Transcript {
                    id: target_id.clone(),
                    max_items: Some(12),
                },
            )?;
            let excerpt = match resp {
                DaemonResponse::Transcript { items, .. } => items
                    .into_iter()
                    .map(|i| format!("[{:?}] {}", i.kind, i.text))
                    .collect::<Vec<_>>()
                    .join("\n"),
                other => return Err(format!("unexpected transcript response: {other:?}")),
            };
            let offer = turn_watcher::run_next_prompt_prediction(entry, &target_id, &excerpt);
            println!("{}", serde_json::to_string_pretty(&offer).unwrap());
            Ok(())
        })(),
        "render" => {
            if args.len() < 2 {
                Err("usage: lapisd render <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Render {
                        id: args[1].clone(),
                        since_revision: None,
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "transcript" => {
            if args.len() < 2 {
                Err("usage: lapisd transcript <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Transcript {
                        id: args[1].clone(),
                        max_items: Some(200),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "browser" => {
            let url = args.get(1).cloned().unwrap_or_default();
            send_request(&socket, &DaemonRequest::BrowserOpen { url })
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
        }
        "import-lapis" => {
            let home = env::var_os("HOME")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/tmp"));
            let ws_path = args
                .get(1)
                .map(PathBuf::from)
                .unwrap_or_else(|| home.join(".lapis/runtime/workspace.json"));
            match importer::read_lapis_workspace(&ws_path) {
                Ok(agents) => {
                    println!("{}", serde_json::to_string_pretty(&agents).unwrap());
                    Ok(())
                }
                Err(e) => Err(e),
            }
        }
        "resize" => {
            if args.len() < 4 {
                Err("usage: lapisd resize <id> <cols> <rows>".into())
            } else {
                match (args[2].parse::<u16>(), args[3].parse::<u16>()) {
                    (Ok(cols), Ok(rows)) => send_request(
                        &socket,
                        &DaemonRequest::Resize {
                            id: args[1].clone(),
                            cols,
                            rows,
                        },
                    )
                    .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap())),
                    _ => Err("invalid cols/rows".into()),
                }
            }
        }
        "kill" => {
            if args.len() < 2 {
                Err("usage: lapisd kill <id>".into())
            } else {
                send_request(
                    &socket,
                    &DaemonRequest::Kill {
                        id: args[1].clone(),
                    },
                )
                .map(|r| println!("{}", serde_json::to_string_pretty(&r).unwrap()))
            }
        }
        "stop" => send_request(&socket, &DaemonRequest::Shutdown).map(|r| {
            println!("{}", serde_json::to_string_pretty(&r).unwrap());
        }),
        _ => {
            println!(
                "lapisd [--socket PATH] [--gateway ADDR] [--token TOK] daemon|ping|ls|sync-mirror|tools|usage|conversations|spawn|send|send-prompt|capture|render|transcript|predict|judge|resize|browser|tab-pool|import-lapis|kill|stop"
            );
            Ok(())
        }
    };

    if let Err(err) = result {
        eprintln!("lapisd: {err}");
        process::exit(1);
    }
}
