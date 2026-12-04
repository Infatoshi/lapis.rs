# lapis-swift

Clean-sheet Swift + Rust rewrite of Lapis (`github.com/Infatoshi/lapis-swift`):

- `core/lapis-vt`: Safe Rust wrapper over pinned `libghostty-vt` (C ABI via static archive).
- `core/lapis-core`: Shared session, protocol, transcript, attention, and prediction domain types.
- `core/lapisd`: Single per-user session daemon + CLI (`lapisd daemon|ls|spawn|send|capture|kill|stop`) using isolated runtime directory `~/.lapis-next/` by default.
- `apple/LapisKit`: Shared Swift 6 package for macOS and iOS (`lapisd.sock` client, `@Observable` workspace store, model/effort aura tokens).
- `apple/LapisMac`: Native AppKit + SwiftUI macOS desktop app.
- `scripts/package_macos.sh`: Builds `lapisd` + `LapisMac` into a signed `build/LapisNext.app` bundle.

## Quick start

```zsh
# Run Rust unit tests (including libghostty-vt + PTY daemon tests)
cd core && cargo test

# Build and run Swift tests
cd apple && swift test

# Package signed macOS app bundle (isolated under ~/.lapis-next/)
./scripts/package_macos.sh
```
