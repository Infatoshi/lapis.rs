use crate::{State, ui::*};
use rune::{Span, rich, text_input, tok::motion};
use rune_kit_core::{Kit, ProgressCircle};

fn toolbar(s: &State) -> El {
    let active = s.current();
    let tone = c(aura(active.map_or("", |a| &a.effort)));
    let model = row()
        .key("model-trigger")
        .center_y()
        .gap(6.)
        .h(28.)
        .child(
            strong(s.model_name(), 16., TEXT)
                .truncate()
                .max_w(210.)
                .color(tone)
                .text_shadow(0., 0., 6., tone.alpha(0.19)),
        )
        .child(keycap("⌘J"))
        .child(icon(&DOWN, 13.).color(c(SOFT)))
        .on_press(|s: &mut State, tx: &mut Tx| s.toggle(false, tx));
    let toggle = row()
        .center_y()
        .gap(6.)
        .key("mode-toggle")
        .child(
            el().size(23., 12.)
                .fill(c(0x45423d))
                .radius(6.)
                .border(0.6, c(0x56524c))
                .child(
                    el().key("thumb")
                        .size(8., 8.)
                        .radius(4.)
                        .fill(c(SOFT))
                        .absolute(if s.terminal { 2. } else { 13. }, 2.)
                        .motion(motion::SNAPPY),
                ),
        )
        .child(label(
            if s.terminal { "Terminal" } else { "Thread" },
            15.,
            SOFT,
        ))
        .on_press(State::toggle_terminal);
    let (used, window) = active
        .map(|s| (s.context_tokens, s.context_window))
        .unwrap_or_default();
    let ratio = (used as f32 / window.max(1) as f32).clamp(0., 1.);
    let meter = ProgressCircle::new(ratio)
        .size(18.)
        .thickness(2.1)
        .label("Context used")
        .track_color(c(0x41403b))
        .color(c(if ratio > 0.9 { ACCENT } else { SOFT }))
        .build(&Kit::neutral(true))
        .help(if window == 0 {
            "Context unavailable".into()
        } else {
            format!("{used} of {window} tokens · {:.0}%", ratio * 100.)
        });
    let working = s.is_working();
    let ready = active.is_some() && !s.editor.text.trim().is_empty() && !s.sending();
    row()
        .w_full()
        .center_y()
        .gap(14.)
        .child(
            row()
                .size(22., 26.)
                .center()
                .child(icon(&PLUS, 17.).color(c(SOFT)))
                .help("New Chat  ⌘T")
                .on_press(|s: &mut State, tx: &mut Tx| s.toggle(true, tx)),
        )
        .child(model.shrink())
        .child(el().w(1.))
        .child(toggle)
        .child(gap())
        .child(meter.opacity(if s.hover { 1. } else { 0. }))
        .child(if working {
            row()
                .size(27., 27.)
                .center()
                .radius(14.)
                .border(1., c(LINE))
                .child(el().size(10., 10.).radius(2.).fill(c(TEXT)))
                .label("Stop turn")
                .on_press(State::stop)
        } else {
            el()
        })
        .child(
            row()
                .key("send")
                .role("button")
                .label("Send message")
                .size(28., 28.)
                .center()
                .radius(14.)
                .fill(c(if ready { ACCENT } else { 0x302e2b }))
                .child(icon(&UP, 18.).color(c(if ready { SIDE } else { 0x706c65 })))
                .on_press(State::submit),
        )
}

fn suggestion(o: &lapis_core::OfferInfo) -> El {
    let mut prompt = o.text.trim().to_string();
    let start = prompt.len();
    if !o.author.is_empty() {
        prompt.push_str("  ");
        prompt.push_str(&o.author)
    }
    let credit = Span::new(start, prompt.len())
        .italic()
        .color(c(DIM))
        .size(15.5);
    row()
        .key("suggestion")
        .w_full()
        .items_start()
        .gap(11.)
        .child(
            col().pt(3.).child(
                row()
                    .key("accept-offer")
                    .w(55.)
                    .h(21.)
                    .center()
                    .radius(5.)
                    .border(0.9, c(0x655448))
                    .hover_fill(c(0x2b2724))
                    .child(strong("tab  ⇥", 13., SOFT))
                    .on_press(State::accept_offer),
            ),
        )
        .child(
            rich(prompt, vec![credit])
                .font(font(18., 400.).lh(26.))
                .color(c(SOFT))
                .grow(1.)
                .wrap()
                .wrap_anywhere()
                .max_lines(5),
        )
        .on_press(State::dismiss_offer_and_focus)
}

pub fn view(s: &State, width: f32) -> El {
    let voice = s.voice;
    let energy = voice.unwrap_or_default();
    let offer = s.offer();
    let mut frame = col()
        .key("compose-frame")
        .on_hover_change(|s: &mut State, inside, _| s.hover = inside)
        .on_press(|_: &mut State, tx: &mut Tx| tx.focus("composer", false))
        .w(width)
        .pt(14.)
        .pb(10.)
        .pl(18.)
        .pr(15.)
        .gap(12.)
        .fill(c(0x191817))
        .radius(15.)
        .border(0.9, c(if voice.is_some() { 0x985334 } else { 0x624133 }))
        .motion(motion::SNAPPY);
    let hint = if voice.is_some() {
        "Listening…"
    } else if s.terminal {
        "Send to terminal"
    } else {
        "Message the agent"
    };
    let field = text_input(&s.editor, font(18., 400.).lh(26.))
        .key("composer")
        .label("Message the agent")
        .w_full()
        .wrap_anywhere()
        .color(c(TEXT))
        .placeholder(hint, c(DIM))
        .caret(c(ACCENT), c(0x77452d))
        .on_edit(|s: &mut State| {
            s.slash_hidden = false;
            s.slash_index = 0;
            &mut s.editor
        })
        .on_submit(State::submit);
    let mut input = rune::auto_grow(field, 1, 6)
        .key("draft-scroll")
        .min_h(34.)
        .w(width - 36.);
    if offer.is_some() && voice.is_none() {
        input = input.absolute(18., 14.).opacity(0.);
    }
    if let Some(level) = voice {
        let mut glow = el()
            .absolute(0., 0.)
            .w_full()
            .h_full()
            .radius(15.)
            .radial_gradient(
                [0.54, 1.0],
                [width * 0.61, 205.],
                [
                    (0., c(0x8e3517).alpha(0.38 + level * 0.12)),
                    (0.64, c(0x7c2b0d).alpha(0.07)),
                    (1., c(SIDE).alpha(0.)),
                ],
            )
            .shadow(0., 15., c(0xe5551b).alpha(0.04 + energy * 0.09));
        if let Some(level) = &s.level {
            glow = glow.live_opacity(level);
        }
        frame = frame.child(glow);
        if s.editor.text.is_empty() {
            let mut wave = row().gap(2.6).center_y().h(24.);
            for (i, amp) in [
                0.14, 0.38, 0.73, 0.46, 0.94, 0.59, 0.25, 0.57, 0.78, 0.36, 0.18,
            ]
            .iter()
            .enumerate()
            {
                let mut bar = el()
                    .key(format!("wave{i}"))
                    .w(2.4)
                    .h(3. + 21. * amp)
                    .radius(1.2)
                    .fill(c(ACCENT).alpha(0.84))
                    .origin(0.5, 0.5);
                if let Some(level) = &s.level {
                    bar = bar.live_h_frac(level);
                }
                wave = wave.child(bar);
            }
            input = input.child(wave.absolute(width - 103., 1.));
        }
    }
    // Align with the trigger horizontally but clear the full auto-growing draft.
    frame = frame
        .child(
            el().key("model-anchor")
                .absolute(18. + 22. + 14., 0.)
                .size(1., 1.),
        )
        .child(input);
    if let Some(o) = offer {
        frame = frame.child(suggestion(o));
    }
    frame.child(toolbar(s))
}
