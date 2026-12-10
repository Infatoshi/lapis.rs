#!/usr/bin/env zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/build/lapis-rust.app"
SIGN_ID="${LAPIS_SIGN_IDENTITY:-}"

if command -v sccache >/dev/null 2>&1; then
    export RUSTC_WRAPPER="$(command -v sccache)"
fi

echo "Building Rust lapisd and Swift LapisMac (release, parallel)..."
(cd "$ROOT/core" && cargo build --release -p lapisd) &
RUST_PID=$!
(cd "$ROOT/apple" && swift build -c release --product LapisMac) &
SWIFT_PID=$!
wait "$RUST_PID"
wait "$SWIFT_PID"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT/apple/.build/release/LapisMac" "$APP_DIR/Contents/MacOS/LapisMac"
cp "$ROOT/core/target/release/lapisd" "$APP_DIR/Contents/MacOS/lapisd"
cp "$ROOT/assets/lapis-rust.icns" "$APP_DIR/Contents/Resources/lapis.icns"
chmod +x "$APP_DIR/Contents/MacOS/LapisMac" "$APP_DIR/Contents/MacOS/lapisd"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>lapis</string>
    <key>CFBundleExecutable</key>
    <string>LapisMac</string>
    <key>CFBundleIconFile</key>
    <string>lapis</string>
    <key>CFBundleIdentifier</key>
    <string>dev.lapis.rust</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>lapis</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

echo "Signing $APP_DIR..."
if [ -n "$SIGN_ID" ] && security find-identity -v -p codesigning | grep -q "$SIGN_ID"; then
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP_DIR/Contents/MacOS/lapisd"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP_DIR"
else
    codesign --force --sign - "$APP_DIR/Contents/MacOS/lapisd"
    codesign --force --sign - "$APP_DIR"
fi

codesign --verify --deep --strict "$APP_DIR"
echo "Packaged and verified: $APP_DIR"
du -sh "$APP_DIR"
