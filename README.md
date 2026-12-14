# Lapis

Lapis is a Rust desktop workspace for coding agents and shells on Apple silicon. Rune draws the desktop. The per-user `lapisd` process owns PTYs and preserves sessions across UI restarts.

The Cargo workspace lives in `core/`. The `lapis-vt` crate uses Alacritty to parse terminal output, track scrollback and produce styled frames. The `lapis-core` crate shares transcript parsers and the socket protocol with `lapisd` and the `lapis-ui` desktop binary, `lapis`.

## Build on macOS 14 or later

Install Rust with Cargo and the Xcode command line tools. From the repository root, run

```sh
(cd core && cargo test --workspace && cargo build --release --workspace)
./scripts/package_macos.sh
```

The local bundle is `build/Lapis.app`. On interactive launch the client connects to `~/.lapis-next/runtime/lapisd.sock` and starts the adjacent daemon if needed. Set `LAPIS_NEXT_HOME` to change the workspace root. Settings live in `lapis.json` under that root.

Press ⌘T to start a chat, ⌘J to change model or thinking level, ⌘E to switch between the thread and terminal, ⌘K to search agents and ⌘⇧P for commands. Return sends a prompt, Shift+Return adds a line and ⌘Return steers a running turn.

For a windowless preview, run

```sh
core/target/release/lapis --snap /tmp/lapis.png --scene showcase --size 1440x900 --scale 2 --settle
```

The `showcase`, `terminal`, `picker`, `launcher`, `details`, `settings` and `empty` scenes use local fixtures. The `live` scene requires a running daemon and a readable local transcript. It lists sessions and parses the selected file directly. Snapshots never start the daemon.

[MIT license](LICENSE)
