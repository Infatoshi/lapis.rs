#!/usr/bin/env zsh
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${LAPIS_OUT_DIR:-$ROOT/build}"
APP_NAME="${LAPIS_APP_NAME:-Lapis.app}"
APP_DIR="$OUT_DIR/$APP_NAME"
VERSION="${LAPIS_VERSION:-0.1.0}"
BUILD_NUMBER="${LAPIS_BUILD_NUMBER:-1}"
SIGN_ID="${LAPIS_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application:/ { print $2; exit }')"
fi
if [ -z "$SIGN_ID" ]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Apple Development:/ { print $2; exit }')"
fi

echo "Building the Rune desktop and lapisd..."
(cd "$ROOT/core" && cargo build --release -p lapisd -p lapis-ui)

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT/core/target/release/lapis" "$APP_DIR/Contents/MacOS/Lapis"
cp "$ROOT/core/target/release/lapisd" "$APP_DIR/Contents/MacOS/lapisd"
cp "$ROOT/assets/lapis-rust.icns" "$APP_DIR/Contents/Resources/lapis.icns"
chmod +x "$APP_DIR/Contents/MacOS/Lapis" "$APP_DIR/Contents/MacOS/lapisd"

printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Lapis</string>
    <key>CFBundleExecutable</key>
    <string>Lapis</string>
    <key>CFBundleIconFile</key>
    <string>lapis</string>
    <key>CFBundleIdentifier</key>
    <string>dev.lapis.rust</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Lapis</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>'"$VERSION"'</string>
    <key>CFBundleVersion</key>
    <string>'"$BUILD_NUMBER"'</string>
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
</plist>' > "$APP_DIR/Contents/Info.plist"

echo "Signing $APP_DIR..."
if [ -n "$SIGN_ID" ] && security find-identity -v -p codesigning | grep -Fq "$SIGN_ID"; then
    echo "Using stable signing identity: $SIGN_ID"
    codesign --force --options runtime --timestamp --identifier dev.lapis.rust.daemon --sign "$SIGN_ID" "$APP_DIR/Contents/MacOS/lapisd"
    codesign --force --options runtime --timestamp --identifier dev.lapis.rust --sign "$SIGN_ID" "$APP_DIR/Contents/MacOS/Lapis"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP_DIR"
else
    echo "Warning: no Developer ID / Apple Development identity found; falling back to ad-hoc signing"
    codesign --force --identifier dev.lapis.rust.daemon --sign - "$APP_DIR/Contents/MacOS/lapisd"
    codesign --force --identifier dev.lapis.rust --sign - "$APP_DIR/Contents/MacOS/Lapis"
    codesign --force --sign - "$APP_DIR"
fi

for executable in "$APP_DIR/Contents/MacOS/Lapis" "$APP_DIR/Contents/MacOS/lapisd"; do
    lipo "$executable" -verify_arch arm64
    codesign --verify --strict "$executable"
done
codesign --verify --deep --strict "$APP_DIR"
echo "Packaged and verified: $APP_DIR"
du -sh "$APP_DIR"
