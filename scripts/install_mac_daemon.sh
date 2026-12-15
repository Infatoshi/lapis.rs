#!/usr/bin/env zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ -x "/Applications/Lapis.app/Contents/MacOS/lapisd" ]]; then
    DAEMON_BIN="/Applications/Lapis.app/Contents/MacOS/lapisd"
else
    DAEMON_BIN="$ROOT/build/Lapis.app/Contents/MacOS/lapisd"
fi
LABEL="com.infatoshi.lapis-next.daemon"
RUNTIME_DIR="$HOME/.lapis-next/runtime"
SOCK_PATH="$RUNTIME_DIR/lapisd.sock"
LOG_PATH="$RUNTIME_DIR/lapisd.log"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS_DIR/$LABEL.plist"
GUI_DOMAIN="gui/$(id -u)"

if [[ ! -x "$DAEMON_BIN" ]]; then
    echo "error: daemon binary not found or not executable at: $DAEMON_BIN" >&2
    echo "run $ROOT/scripts/package_macos.sh first." >&2
    exit 1
fi

mkdir -p "$RUNTIME_DIR" "$LAUNCH_AGENTS_DIR"

# Boot out any existing LaunchAgent instance first so launchd does not respawn it while stopping.
launchctl bootout "$GUI_DOMAIN/$LABEL" >/dev/null 2>&1 || true

# Stop any unmanaged lapisd bound to ~/.lapis-next/runtime/lapisd.sock without touching ~/.lapis/ or /Applications/lapis.app.
if [[ -S "$SOCK_PATH" ]]; then
    "$DAEMON_BIN" --socket "$SOCK_PATH" stop >/dev/null 2>&1 || true
fi

if pgrep -f "lapisd.*$SOCK_PATH" >/dev/null 2>&1; then
    pkill -TERM -f "lapisd.*$SOCK_PATH" >/dev/null 2>&1 || true
    for _ in {1..20}; do
        if ! pgrep -f "lapisd.*$SOCK_PATH" >/dev/null 2>&1; then
            break
        fi
        sleep 0.1
    done
    if pgrep -f "lapisd.*$SOCK_PATH" >/dev/null 2>&1; then
        pkill -KILL -f "lapisd.*$SOCK_PATH" >/dev/null 2>&1 || true
        sleep 0.1
    fi
fi

xml_escape() {
    local s="$1"
    s="${s//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    printf '%s' "$s"
}

DAEMON_XML="$(xml_escape "$DAEMON_BIN")"
SOCK_XML="$(xml_escape "$SOCK_PATH")"
LOG_XML="$(xml_escape "$LOG_PATH")"
HOME_XML="$(xml_escape "$HOME")"
PATH_XML="$(xml_escape "$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin")"

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>AssociatedBundleIdentifiers</key>
    <string>dev.lapis.rust</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DAEMON_XML</string>
        <string>--socket</string>
        <string>$SOCK_XML</string>
        <string>--gateway</string>
        <string>127.0.0.1:7350</string>
        <string>daemon</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>HOME</key>
        <string>$HOME_XML</string>
        <key>PATH</key>
        <string>$PATH_XML</string>
    </dict>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>2</integer>
    <key>StandardOutPath</key>
    <string>$LOG_XML</string>
    <key>StandardErrorPath</key>
    <string>$LOG_XML</string>
</dict>
</plist>
PLIST

chmod 0644 "$PLIST_PATH"

launchctl bootstrap "$GUI_DOMAIN" "$PLIST_PATH"
launchctl enable "$GUI_DOMAIN/$LABEL" >/dev/null 2>&1 || true

for _ in {1..30}; do
    if "$DAEMON_BIN" --socket "$SOCK_PATH" ping >/dev/null 2>&1; then
        echo "Installed and started $LABEL"
        echo "  Plist:   $PLIST_PATH"
        echo "  Binary:  $DAEMON_BIN"
        echo "  Socket:  $SOCK_PATH"
        echo "  Gateway: http://127.0.0.1:7350"
        echo "  Log:     $LOG_PATH"
        exit 0
    fi
    sleep 0.1
done

echo "Installed $PLIST_PATH, but daemon ping did not succeed within 3s; inspect $LOG_PATH" >&2
exit 1
