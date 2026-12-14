#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SNAP_DIR="${LAPIS_E2E_SNAP_DIR:-/tmp/lapis-human-verify}"
mkdir -p "$SNAP_DIR"

echo "==> Building lapisd..."
cargo build --manifest-path "$ROOT/core/Cargo.toml" --bin lapisd

echo "==> Running deterministic workspace + full-stack human E2E suite..."
cargo test --manifest-path "$ROOT/core/Cargo.toml" --workspace

echo "==> Auditing real Codex/Agy/Claude transcripts for leaked harness markup..."
cargo test --manifest-path "$ROOT/core/Cargo.toml" -p lapis-core live_corpus_has_zero_leaked_harness_markup -- --ignored --nocapture

echo "==> Running live real-harness human E2E (real Codex + real Agy)..."
LAPIS_DAEMON_BIN="$ROOT/core/target/debug/lapisd" \
LAPIS_E2E_SNAP_DIR="$SNAP_DIR" \
cargo test --manifest-path "$ROOT/core/Cargo.toml" -p lapis-ui human_e2e_live_real_codex_and_agy -- --ignored --nocapture

echo "==> Human verification passed. Snapshots in $SNAP_DIR"
ls -lh "$SNAP_DIR"/*.png 2>/dev/null || true
