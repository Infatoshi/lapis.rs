use crate::{State, picker::shorten, ui::*};
use lapis_core::{TranscriptItem as Item, TranscriptKind as Kind};
use rune::{ScrollSpec, tok::motion};
use rune_kit_core::{Kit, Markdown, MarkdownStyle};
use std::time::{SystemTime, UNIX_EPOCH};

/// Matches SwiftUI `LapisThemeStore.effectiveReadingSize` (`22` -> `19` pt) so
/// legacy C++/Qt `readingSize` configs stay in crisp `SF Pro Text` below 20 pt.
pub fn reading_size(raw: u16) -> f32 {
    let raw = raw.clamp(10, 32) as f32;
    if raw > 16. {
        (raw * 0.86).round().max(16.)
    } else {
        raw
    }
}

fn duration(ms: u64) -> String {
    let sec = ms / 1000;
    match sec {
        0 => format!("{ms}ms"),
        1..60 => format!("{sec}s"),
        60..3600 => format!("{}m {}s", sec / 60, sec % 60),
        _ => format!("{}h {}m", sec / 3600, sec / 60 % 60),
    }
}
// Use Rune's inline shortcut layout instead of a bold fallback glyph with
// an oversized advance. Parse ranges so samples in code stay byte-for-byte intact.
fn prose(source: &str) -> String {
    use pulldown_cmark::{Event, Parser, Tag};
    if !source.contains('⌘') {
        return source.to_owned();
    }
    let mut result = String::with_capacity(source.len());
    let mut copied = 0;
    for (ev, range) in Parser::new(source).into_offset_iter() {
        if let Event::Start(Tag::Strong) = ev
            && let Some(chord) = source[range.clone()]
                .strip_prefix("**⌘")
                .and_then(|v| v.strip_suffix("**"))
            && chord.trim_start_matches(['⌥', '⇧', '⌃']).chars().count() == 1
            && !chord.contains(['`', '*'])
        {
            result.push_str(&source[copied..range.start]);
            result.push_str("`⌘");
            result.push_str(chord);
            result.push('`');
            copied = range.end;
        }
    }
    result.push_str(&source[copied..]);
    result
}

fn markdown(item: &Item, width: f32, k: &Kit, size: f32) -> El {
    let code_size = (size * 0.84).round().max(12.5);
    let table_size = (size * 0.86).round().max(13.);
    let style = MarkdownStyle::from_kit(k)
        .text(c(TEXT))
        .muted(c(SOFT))
        .link(c(0xedaf7a))
        .body_font(font(size, 400.).lh(size * 1.52))
        .heading_font(1, font(size + 5., 620.).lh((size + 5.) * 1.4))
        .heading_font(2, font(size + 2.5, 600.).lh((size + 2.5) * 1.42))
        .heading_font(3, font(size + 1., 570.).lh((size + 1.) * 1.45))
        .inline_code_bg(c(0x35312d))
        .inline_code_text(c(0xf4c290))
        .inline_code_font(0.86, 440.)
        .code_block_font(font(code_size, 400.).mono().lh(code_size * 1.48))
        .code_block(c(SIDE), c(SIDE))
        .code_block_radius(0.)
        .code_block_padding(16., 11.)
        .code_margin(17., 17.)
        .paragraph_margin(0., 13.)
        .table_full_width(true)
        .table_font(font(table_size, 400.).lh(table_size * 1.45))
        .table_header_text(c(TEXT))
        .table_header_fill(c(0x2b2927))
        .table_header_weight(560.)
        .table_outline(Some(c(LINE)))
        .table_column_rules(None)
        .table_rules(c(LINE))
        .table_cell_padding(14., 7.)
        .table_margin(16., 0.)
        .text_width(width);
    let source = prose(&item.text);
    Markdown::new(source)
        .key(format!("reply-{}", item.id))
        .selectable(true)
        .style(style)
        .code_frame(|card, block| {
            let code = block.source.to_owned();
            let copy = row()
                .center_y()
                .gap(6.)
                .px(5.)
                .h(24.)
                .radius(4.)
                .hover_fill(c(ACTIVE))
                .child(icon(&COPY, 15.).color(c(SOFT)))
                .child(label("Copy", 13., SOFT))
                .on_press(move |_: &mut State, tx: &mut Tx| tx.copy(code.clone()));
            let header = row()
                .h(34.)
                .w_full()
                .center_y()
                .pl(16.)
                .pr(9.)
                .fill(c(0x292724))
                .child(strong(block.language.unwrap_or("Code"), 13.5, SOFT))
                .child(gap())
                .child(copy);
            col()
                .w_full()
                .radius(10.)
                .clip_rounded(10.)
                .border(0.8, c(LINE))
                .fill(c(SIDE))
                .child(header)
                .child(card)
        })
        .build(k)
}
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum PromptPhase {
    Done,
    Processing,
    Queued,
}

const QUEUED_TINT: u32 = 0x74b0e0;

fn prompt(item: &Item, width: f32, size: f32, phase: PromptPhase) -> El {
    let (fill_col, border_col, text_col, glow) = match phase {
        PromptPhase::Done => (c(0x302f2c), None, TEXT, None),
        PromptPhase::Processing => (
            c(0x352d28),
            Some(c(ACCENT).alpha(0.62)),
            TEXT,
            Some(c(ACCENT).alpha(0.16)),
        ),
        PromptPhase::Queued => (
            c(0x232830),
            Some(c(QUEUED_TINT).alpha(0.52)),
            0xd0d8e2,
            Some(c(QUEUED_TINT).alpha(0.10)),
        ),
    };
    let mut bubble = col()
        .max_w((width * 0.86).min(640.))
        .px(19.)
        .py(11.)
        .gap(5.)
        .radius(16.)
        .fill(fill_col)
        .motion(motion::SNAPPY);
    if let Some(bc) = border_col {
        bubble = bubble.border(0.95, bc);
    }
    if let Some(gc) = glow {
        bubble = bubble.shadow(0., 0., gc);
    }
    if phase != PromptPhase::Done {
        let badge = match phase {
            PromptPhase::Processing => row()
                .key(format!("prompt-processing-{}", item.id))
                .center_y()
                .gap(6.)
                .child(el().size(6.5, 6.5).radius(3.25).fill(c(ACCENT)))
                .child(strong("Processing", 12., 0xf2a382)),
            PromptPhase::Queued => row()
                .key(format!("prompt-queued-{}", item.id))
                .center_y()
                .gap(6.)
                .child(el().size(6.5, 6.5).radius(3.25).border(1.3, c(QUEUED_TINT)))
                .child(strong("Queued", 12., 0x8fc3eb)),
            PromptPhase::Done => el(),
        };
        bubble = bubble.child(badge);
    }
    bubble = bubble.child(
        label(&item.text, 19., text_col)
            .font(font(size, 400.).lh(size * 1.55))
            .wrap()
            .wrap_anywhere()
            .selectable(true),
    );
    row().w_full().justify_end().child(bubble)
}

fn summary(items: &[Item]) -> String {
    let mut cmds = 0;
    let mut edits = 0;
    let mut reads = 0;
    for item in items.iter().filter(|x| x.kind == Kind::Tool) {
        match item.tool_name.to_ascii_lowercase().as_str() {
            "exec_command" | "run_command" | "bash" | "shell" => cmds += 1,
            "write_file" | "apply_patch" | "edit" | "write" | "replace_file_content" => edits += 1,
            "read" | "read_file" | "view_file" => reads += 1,
            _ => (),
        }
    }
    let mut labels = Vec::new();
    for (count, v, n) in [
        (cmds, "ran", "command"),
        (edits, "edited", "file"),
        (reads, "read", "file"),
    ] {
        if count > 0 {
            labels.push(format!(
                "{v} {count} {n}{}",
                if count == 1 { "" } else { "s" }
            ))
        }
    }
    if labels.is_empty() {
        format!(
            "{} step{}",
            items.len(),
            if items.len() == 1 { "" } else { "s" }
        )
    } else {
        labels.join(", ")
    }
}

fn work(s: &State, items: &[Item], live: bool) -> El {
    let history = &s.data.history;
    let key = items
        .first()
        .map_or_else(|| "active-work".into(), |x| format!("work-{}", x.id));
    let expanded = s.open.contains(&key);
    let mut head = row().key(key.clone()).center_y().w_full().gap(7.);
    let mut body = col().w_full().gap(5.);
    if live {
        let start = history
            .started
            .max(s.current().map_or(0, |a| a.turn_started_at_ms));
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis() as u64;
        let elapsed = s
            .sample_elapsed
            .or_else(|| (start != 0).then(|| now.saturating_sub(start)));
        let mut title = "Working".to_owned();
        if let Some(ms) = elapsed
            && ms >= 1000
        {
            title.push_str(&format!(" · {}", duration(ms)))
        }
        let steps = if history.steps > 0 {
            history.steps as usize
        } else {
            items.len()
        };
        if steps > 0 {
            title.push_str(&format!(
                " · {steps} step{}",
                if steps == 1 { "" } else { "s" }
            ))
        }
        head = head
            .child(
                row()
                    .w(12.)
                    .child(el().size(8., 8.).radius(4.).fill(c(ACCENT))),
            )
            .child(strong(title, 18., 0xdad6cc));
    } else {
        // Timestamp peers often describe the same concurrent tool batch.
        let mut last = None;
        let mut ms = 0;
        for i in items {
            if i.timestamp.is_none() || last != i.timestamp.as_ref() {
                ms += i.duration_ms
            }
            last = i.timestamp.as_ref();
        }
        let title = if ms >= 1000 {
            format!("Worked for {}", duration(ms))
        } else {
            "Worked".into()
        };
        head = head.child(strong(title, 18., 0xdad6cc));
    }
    if !items.is_empty() {
        head = head
            .child(icon(if expanded { &DOWN } else { &RIGHT }, 15.).color(c(SOFT)))
            .on_press(move |s: &mut State| {
                if !s.open.remove(&key) {
                    s.open.insert(key.clone());
                }
            });
    }
    if !live {
        head = head.child(label(summary(items), 17., SOFT).truncate())
    }
    body = body.child(head);
    if expanded {
        for step in items {
            let title = if step.title.is_empty() {
                &step.tool_name
            } else {
                &step.title
            };
            let mut line = row()
                .w_full()
                .center_y()
                .gap(10.)
                .child(strong(title, 15., TEXT).truncate())
                .child(gap());
            if step.added_lines + step.removed_lines > 0 {
                line = line
                    .child(label(format!("+{}", step.added_lines), 14., 0x95c389))
                    .child(label(format!("-{}", step.removed_lines), 14., 0xf09077));
            }
            if step.duration_ms > 0 {
                line = line.child(label(duration(step.duration_ms), 14., DIM))
            }
            let mut detail = col().w_full().gap(4.).py(6.).pl(19.).child(line);
            if !step.text.is_empty() {
                detail = detail.child(
                    label(&step.text, 15., SOFT)
                        .wrap()
                        .wrap_anywhere()
                        .selectable(true),
                )
            }
            if !step.diff_preview.is_empty() {
                detail = detail.child(
                    label(&step.diff_preview, 14., SOFT)
                        .font(font(14., 400.).mono())
                        .wrap()
                        .wrap_anywhere()
                        .selectable(true),
                )
            }
            body = body.child(detail);
        }
    } else if live {
        let thought = if !history.thought.is_empty() {
            &history.thought
        } else {
            items
                .iter()
                .rev()
                .find(|t| t.kind == Kind::Thinking)
                .map_or("", |t| t.text.as_str())
        };
        if !thought.is_empty() {
            body = body.child(
                col().w_full().pl(19.).child(
                    label(thought, 17., SOFT)
                        .font(font(17., 400.).lh(26.))
                        .wrap()
                        .wrap_anywhere()
                        .max_lines(3),
                ),
            );
        }
    }
    body
}

fn empty(s: &State) -> El {
    let mut body = col().grow(1.).w_full().center().gap(13.);
    if let Some(session) = s.current() {
        let tone = c(aura(&session.effort));
        body = body
            .child(mark(&session.harness, 35., SOFT))
            .child(strong(s.model_name(), 24., TEXT).color(tone).text_shadow(
                0.,
                0.,
                8.,
                tone.alpha(0.24),
            ))
            .child(
                row()
                    .center_y()
                    .gap(10.)
                    .child(icon(&LAPTOP, 21.).color(c(DIM)))
                    .child(label(
                        if session.remote_host.is_empty() {
                            "This Mac"
                        } else {
                            &session.remote_host
                        },
                        16.,
                        SOFT,
                    ))
                    .child(label("·", 16., DIM))
                    .child(
                        label(shorten(&session.cwd), 16., SOFT)
                            .font(font(16., 400.).mono())
                            .truncate_middle(),
                    ),
            );
    } else {
        body = body
            .child(strong("New Chat", 23., TEXT))
            .child(keycap("⌘T"))
            .on_press(|s: &mut State, tx: &mut Tx| s.toggle(true, tx));
    }
    body
}
fn prepare_streaming_markdown(raw: &str) -> String {
    let trimmed = raw.trim_end();
    let fence_count = trimmed
        .lines()
        .filter(|l| l.trim_start().starts_with("```"))
        .count();
    if fence_count % 2 == 1 {
        format!("{trimmed}\n```")
    } else {
        trimmed.to_string()
    }
}

pub fn view(s: &State, width: f32) -> El {
    let size = reading_size(s.config.reading_size);
    let h = &s.data.history;
    let working = s.is_working();
    let optimistic = s
        .optimistic_prompts
        .get(&s.data.selected)
        .map(Vec::as_slice)
        .unwrap_or(&[]);
    if !s.terminal
        && h.items.is_empty()
        && optimistic.is_empty()
        && h.live_reply.is_empty()
        && !working
        && h.error.is_empty()
    {
        return empty(s);
    }
    let mut content = col().w(width).gap(30.).pt(25.).pb(35.);
    {
        if h.total > h.items.len() {
            content = content.child(
                row()
                    .w_full()
                    .center()
                    .h(32.)
                    .child(label("Load earlier messages", 15., SOFT))
                    .on_press(State::older),
            );
        }
        let k = Kit::neutral(true);
        // Identify which prompts belong to the active turn so the first prompt
        // being worked on is highlighted as Processing and any follow-up prompts
        // waiting behind it are clearly marked Queued.
        let last_reply_idx = h
            .items
            .iter()
            .rposition(|item| matches!(item.kind, Kind::Reply | Kind::Media));
        let active_start = last_reply_idx.map_or(0, |idx| idx + 1);
        let first_active_prompt = if working {
            h.items[active_start..]
                .iter()
                .position(|item| item.kind == Kind::Prompt)
                .map(|rel| active_start + rel)
        } else {
            None
        };
        let mut i = 0;
        let mut active = false;
        while i < h.items.len() {
            let item = &h.items[i];
            let start = i;
            i += 1;
            content = content.child(match item.kind {
                Kind::Prompt => {
                    let phase = if !working || start < active_start {
                        PromptPhase::Done
                    } else if first_active_prompt == Some(start) {
                        PromptPhase::Processing
                    } else {
                        PromptPhase::Queued
                    };
                    let phase_tag = phase as u8;
                    rune::memo(
                        format!("prompt-{}", item.id),
                        (&item.text, width.to_bits(), size.to_bits(), phase_tag),
                        || prompt(item, width, size, phase),
                    )
                }
                Kind::Reply => rune::memo(
                    format!("reply-{}", item.id),
                    (&item.text, width.to_bits(), size.to_bits()),
                    || markdown(item, width, &k, size),
                ),
                Kind::Thinking | Kind::Tool => {
                    while i < h.items.len()
                        && matches!(h.items[i].kind, Kind::Thinking | Kind::Tool)
                    {
                        i += 1
                    }
                    active = i == h.items.len() && working;
                    work(s, &h.items[start..i], active)
                }
                Kind::Error => label(&item.text, 17., ACCENT)
                    .wrap()
                    .wrap_anywhere()
                    .selectable(true),
                Kind::Media => super::media::card(s, item, width),
            });
        }
        let has_real_active_prompt = first_active_prompt.is_some();
        let make_opt_item = |opt: &crate::state::OptimisticPrompt| Item {
            id: opt.id.clone(),
            kind: Kind::Prompt,
            title: "You".into(),
            text: opt.text.clone(),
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
        let mut queued_opts: Vec<&crate::state::OptimisticPrompt> = Vec::new();
        for (opt_idx, opt) in optimistic.iter().enumerate() {
            let is_queued = working && (opt.queued || has_real_active_prompt || opt_idx > 0);
            if is_queued {
                queued_opts.push(opt);
            } else {
                let phase = if working {
                    PromptPhase::Processing
                } else {
                    PromptPhase::Done
                };
                let fake = make_opt_item(opt);
                content = content.child(prompt(&fake, width, size, phase));
            }
        }
        if working && !active {
            content = content.child(work(s, &[], true))
        }
        if !h.live_reply.is_empty() {
            let prepared = prepare_streaming_markdown(&h.live_reply);
            content = content.child(rune::memo(
                "live-stream-reply",
                (prepared.clone(), width.to_bits(), size.to_bits()),
                move || {
                    let stream_item = Item {
                        id: "live-stream".into(),
                        kind: Kind::Reply,
                        title: "Assistant".into(),
                        text: prepared,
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
                        status: "streaming".into(),
                    };
                    col().key("live-stream-reply").w(width).child(markdown(
                        &stream_item,
                        width,
                        &Kit::neutral(true),
                        size,
                    ))
                },
            ));
        }
        for opt in queued_opts {
            let fake = make_opt_item(opt);
            content = content.child(prompt(&fake, width, size, PromptPhase::Queued));
        }
    }
    if !h.error.is_empty() {
        content = content.child(label(&h.error, 16., ACCENT).wrap().wrap_anywhere())
    }
    let scroll_key = s.thread_scroll_key();
    let scrolled_up_flag = s.scrolled_up.clone();
    let wake = s.wake.clone();
    let scroller = scrollbar(
        col()
            .key(scroll_key)
            .grow(1.)
            .w_full()
            .min_h(0.)
            .items_center()
            .scroll(ScrollSpec { stick_bottom: true })
            .chain_scroll_offset(move |pos: rune::ScrollPos| {
                let dist = (pos.max[1] - pos.offset[1]).max(0.);
                let away = pos.max[1] > 80. && dist > 140.;
                if scrolled_up_flag.swap(away, std::sync::atomic::Ordering::AcqRel) != away
                    && let Some(w) = &wake
                {
                    w();
                }
            })
            .scroll_fade(rune::ScrollFade::feather(44.).with_end(rune::ScrollFade::feather(20.)))
            .child(content),
    );
    col()
        .w_full()
        .grow(1.)
        .min_h(0.)
        .items_center()
        .child(el().w_full().h(42.).window_drag())
        .child(scroller)
}
#[test]
fn keyboard_chords_use_keycaps_and_inline_code_stays_whole() {
    assert_eq!(prose("Press **⌘J** to open."), "Press `⌘J` to open.");
    let source = "Use `rune-alacritty-ui` and `**⌘J**`.\n\n```\n**⌘J**\n```";
    assert_eq!(prose(source), source);
    assert_eq!(reading_size(22), 19.);
    assert_eq!(reading_size(15), 15.);
    assert_eq!(prepare_streaming_markdown("hello world"), "hello world");
    assert_eq!(
        prepare_streaming_markdown("```rs\nfn main()"),
        "```rs\nfn main()\n```"
    );
}
