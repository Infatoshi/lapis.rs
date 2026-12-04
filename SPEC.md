# Lapis-Swift Architecture Spec

## Identity & Isolation
- Owner: `github.com/Infatoshi/lapis-swift` (independent of `RESMP-DEV/lapis`).
- Runtime directory: `~/.lapis-next/` (override via `LAPIS_NEXT_HOME`), so development and benchmarks coexist safely beside live `/Applications/lapis.app`.

## Architecture
1. **Rust single-daemon core (`core/`):**
   - `lapis-vt`: Pinned `libghostty-vt` static archive behind a minimal C ABI shim (`vt_shim.c`) for VT parsing, reflow, and screen formatting.
   - `lapis-core`: Shared domain types (`SessionId`, `SessionInfo`, `DaemonRequest`, `DaemonResponse`, NDJSON Unix socket wire protocol) and future UniFFI-exported transcript, `AttentionJudge`, and `NextPrompt` engines.
   - `lapisd`: Single per-user session daemon owning all PTYs (`openpty`), VT screens, and state persistence, plus a thin CLI (`ls`, `spawn`, `send`, `capture`, `resize`, `kill`, `stop`).
2. **Native Swift UI (`apple/`):**
   - `LapisKit`: Shared Swift 6 package for macOS and iOS (`DaemonClient`, `@Observable` `WorkspaceStore`, thinking-depth aura palette).
   - `LapisMac`: Native AppKit + SwiftUI macOS desktop shell embedding `lapisd` inside `Contents/MacOS/lapisd`.
   - `LapisIOS` (P4): Native SwiftUI iPhone companion consuming `LapisKit`.

## Phased Delivery Ladder
- **P0 (Bootstrap):** Repo, Rust workspace (`lapis-vt`, `lapis-core`, `lapisd`), Swift package (`LapisKit`, `LapisMac`), signed `LapisNext.app` booting and talking to live `lapisd` with 1 real PTY.
- **P1 (Daemon + Metal VT):** `MTKView` + `CoreText` glyph-atlas terminal renderer, `daemon.state` persistence, 8-session soak (<150 MB GUI RSS, 0 dropped bytes).
- **P2 (Transcript + Thread):** Rust incremental JSONL parsers (`agy`, `claude`, `codex`, `omp`), atomic `(session_id, path)` model/effort truth, 120 Hz virtualized Thread view.
- **P3 (Intelligence + Tab):** `AttentionJudge` (`mental_state.json`), `NextPrompt` multi-model Tab ensemble, `studiod` bridge.
- **P4 (Remote + iOS):** `iroh` QUIC `lapisd remote serve`, shared `LapisKit` iPhone app.
- **P5 (Browser + Cutover):** Native `WKWebView` pane (`lapis browser`) and zero-drop migration from Qt Lapis.
