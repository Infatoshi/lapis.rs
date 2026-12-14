# Lapis desktop architecture

The Rust workspace in `core/` builds the Rune desktop executable `lapis` and the per-user daemon `lapisd`. Their only shared runtime root is `LAPIS_NEXT_HOME`, defaulting to `~/.lapis-next`. The legacy workspace can supply mirrored sessions and settings.

- `lapis-core` defines the newline-delimited JSON protocol, transcript parsers, session metadata and render frame types.
- `lapis-vt` owns Alacritty state per PTY. Frame colors include inverse swapping, and the flags preserve the original style bits. Viewport offsets count from the oldest row.
- `lapisd` owns session lifecycle, PTY I/O, transcript indexing, workspace persistence and the socket at `runtime/lapisd.sock`.
- `lapis-ui` owns keyboard routing, drafts, tiles, dialogs and presentation. Interactive workers perform socket I/O. The passive Phonon listener updates a live Rune binding independently of transcript polling.

Interactive launches ignore LaunchServices arguments. Only `--snap` selects snapshot mode, and malformed snapshots fail closed. A snapshot uses Rune headless rendering without desktop setup. The read-only client accepts only ping and session list requests. A live snapshot parses the conversation file locally because the daemon transcript handler updates session metadata.

Desktop settings changes use `PatchConfig` to merge only the edited keys with the latest on-disk object. The paired daemon must support this request. The existing full `UpdateConfig` request remains available for clients replacing all known fields.

The macOS package places both executables in `Lapis.app/Contents/MacOS/`. The bundle executable is `Lapis`. Packaging verifies arm64 and strict code signatures locally. Release signing and notarization are separate from branch verification.
