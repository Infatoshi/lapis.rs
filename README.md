# lapis.rs

Native macOS workspace for running and supervising AI coding agents (`claude`, `codex`, `agy`, `omp`, and shell sessions), built with a Rust daemon core (`libghostty-vt` PTYs + JSONL transcript parsers) and a native SwiftUI / AppKit desktop shell.

## Install on macOS (Apple silicon, macOS 14+)

### Homebrew (recommended)

```zsh
brew install --cask infatoshi/tap/lapis
```

This installs the Developer ID-signed and Apple-notarized `Lapis.app` into `/Applications` and links the `lapisd` CLI.

### Direct download

Download the signed, notarized `Lapis.dmg` from the [latest GitHub Release](https://github.com/Infatoshi/lapis.rs/releases/latest), open it, and drag **Lapis** to **Applications**.

## Features

- **Thread and Terminal modes (`⌘T`)**: Read clean, grouped Markdown transcripts with collapsible work blocks and diffs, or drop straight into the live `libghostty-vt` terminal at any time.
- **Single Rust daemon (`lapisd`)**: Keeps all PTYs alive across UI restarts, caches parsed JSONL transcripts by file mtime/size, and exposes a local Unix socket + CLI (`lapisd ls|spawn|send|capture|kill|stop`).
- **Tab next-prompt autocomplete**: Displays full multi-line predictions inline with muted italic model attribution; press `Tab` to fill or accept.
- **Image paste and drag-and-drop**: Paste clipboard screenshots (`⌘V`) or drag images, PDFs, documents, and folders anywhere onto the conversation stage or prompt bar.
- **Phonon voice integration**: Optional prompt-bar voice aura when running [Phonon](https://github.com/Infatoshi/phonon) on macOS.

## Architecture

- `core/crates/lapis-vt`: Safe Rust wrapper over pinned `libghostty-vt`.
- `core/crates/lapis-core`: Shared session, protocol, and JSONL transcript parsers (`agy`, `claude`, `codex`, `omp`).
- `core/crates/lapisd`: Per-user session daemon + CLI (isolated under `~/.lapis-next/` by default; override via `LAPIS_NEXT_HOME`).
- `apple/Sources/LapisKit`: Shared Swift 6 client and `@Observable` workspace store.
- `apple/Sources/LapisMac`: Native AppKit + SwiftUI macOS desktop app.

## Build from source

Requires macOS 14+, Xcode 16+ (Swift 6), and Rust (`cargo`).

```zsh
# Run Rust tests
cd core && cargo test

# Run Swift tests
cd apple && swift test

# Build a local app bundle
./scripts/package_macos.sh

# Build a Developer ID-signed, Apple-notarized DMG
./scripts/release_dmg.sh
```

## License

MIT — see [LICENSE](LICENSE).
