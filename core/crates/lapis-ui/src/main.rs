#![forbid(unsafe_code)]

mod daemon;
mod modals;
mod open_target;
mod terminal;
use modals::panels;
use state::picker;
#[cfg(test)]
mod human_e2e;
mod scenes;
mod state;
#[cfg(test)]
mod tests;

mod ui;

use rune::AppSpec;
use state::State;

fn application() -> rune::App<State> {
    build(false)
}
fn build(interactive: bool) -> rune::App<State> {
    let state = State::new();
    let focused = state.focused.clone();
    rune::App::new(AppSpec {
        min_size: Some((640., 520.)),
        families: ("System Font, Inter", "ui-monospace"),
        scenes: &[
            ("live", scenes::live),
            ("showcase", scenes::expanded),
            ("terminal", scenes::terminal),
            ("settings", scenes::settings),
            ("picker", scenes::picker),
            ("launcher", scenes::launcher),
            ("details", scenes::details),
            ("empty", scenes::empty),
        ],
        setup: interactive.then_some(State::setup),
        poll: Some(State::poll),
        ..AppSpec::new("Lapis", (1440., 900.), State::new, ui::view)
    })
    .with_state(state)
    .titlebar(rune::Titlebar::new(42.))
    .on_window_focus(move |event| {
        focused.store(event.focused(), std::sync::atomic::Ordering::Release)
    })
    .on_focus(State::window_focus)
    .on_key_capture(State::keys)
    .font_smoothing(rune::FontSmoothing::Off)
}
// Rune's release process parser can ignore flags. Own the CLI and dispatch
// directly to the offscreen renderer. A malformed snapshot must fail closed.
fn has_snap(args: impl IntoIterator<Item = impl AsRef<std::ffi::OsStr>>) -> bool {
    args.into_iter().any(|arg| {
        let s = arg.as_ref();
        s == "--snap" || s.to_str().is_some_and(|text| text.starts_with("--snap="))
    })
}
fn is_headless_snap_mode() -> bool {
    has_snap(std::env::args_os().skip(1))
}
fn offscreen(argv: Vec<String>) -> Option<rune::tooling::Args> {
    let mut flags = argv.iter();
    while let Some(arg) = flags.next() {
        match arg.as_str() {
            "--settle" => (),
            "--snap" | "--scene" | "--size" | "--scale" if !flags.next()?.starts_with("--") => (),
            _ => return None,
        }
    }
    let mut args = rune::tooling::Args::parse_from(argv);
    if args.snap.is_none() || !args.headless() || args.native {
        return None;
    }
    if args.snap.is_some() && args.scene.is_none() {
        args.scene = Some("live".into())
    }
    Some(args)
}
fn main() {
    if !is_headless_snap_mode() {
        // LaunchServices and NSUserDefaults arguments belong to macOS, not Rune.
        build(true).args([]).run();
        return;
    }
    let Some(args) = offscreen(std::env::args().skip(1).collect()) else {
        eprintln!("Use --snap FILE [--scene NAME] for headless output.");
        std::process::exit(2);
    };
    rune::tooling::headless(application(), args)
}
