#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APP_SHARE_DIR="$HOME/.local/share/lapis-next"
BIN_DIR="$HOME/.local/bin"
ICON_DIR="$HOME/.local/share/icons/hicolor/scalable/apps"
DESKTOP_DIR="$HOME/.local/share/applications"
SYSTEMD_USER_DIR="$HOME/.config/systemd/user"

mkdir -p "$APP_SHARE_DIR" "$BIN_DIR" "$ICON_DIR" "$DESKTOP_DIR" "$SYSTEMD_USER_DIR"

install -m 0755 "$SCRIPT_DIR/lapis_desktop.py" "$APP_SHARE_DIR/lapis_desktop.py"
install -m 0644 "$SCRIPT_DIR/lapis-next.svg" "$ICON_DIR/lapis-next.svg"

cat > "$BIN_DIR/lapis-next" <<'WRAPPER'
#!/usr/bin/env bash
set -euo pipefail

export WEBKIT_DISABLE_DMABUF_RENDERER=1
export GDK_BACKEND=wayland,x11

TARGET="$HOME/.local/share/lapis-next/lapis_desktop.py"

for arg in "$@"; do
    case "$arg" in
        -h|--help|--foreground)
            exec python3 "$TARGET" "$@"
            ;;
    esac
done

if [[ -t 1 ]]; then
    nohup python3 "$TARGET" "$@" >/dev/null 2>&1 </dev/null &
    disown 2>/dev/null || true
else
    exec python3 "$TARGET" "$@"
fi
WRAPPER

chmod 0755 "$BIN_DIR/lapis-next"
ln -sfn "$BIN_DIR/lapis-next" "$BIN_DIR/lapis"

cat > "$DESKTOP_DIR/lapis-next.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Version=1.0
Name=Lapis
Comment=Manage AI coding agents across Mac and Anvil
Exec=${BIN_DIR}/lapis-next
Icon=lapis-next
Terminal=false
Categories=Development;Utility;
StartupNotify=true
StartupWMClass=lapis-next
DESKTOP

if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
fi
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$DESKTOP_DIR" >/dev/null 2>&1 || true
fi

cat > "$SYSTEMD_USER_DIR/lapis-mac-tunnel.service" <<'UNIT'
[Unit]
Description=Lapis Mac SSH Tunnel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/ssh -NT -o ExitOnForwardFailure=yes -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -o ConnectTimeout=8 -o BatchMode=yes -L 17350:127.0.0.1:7350 mac
Restart=always
RestartSec=2

[Install]
WantedBy=default.target
UNIT

systemctl --user daemon-reload
systemctl --user enable --now lapis-mac-tunnel.service

echo "Installed Lapis desktop launcher and tunnel service:"
echo "  App:     $APP_SHARE_DIR/lapis_desktop.py"
echo "  Bin:     $BIN_DIR/lapis-next (and $BIN_DIR/lapis)"
echo "  Icon:    $ICON_DIR/lapis-next.svg"
echo "  Desktop: $DESKTOP_DIR/lapis-next.desktop"
echo "  Service: $SYSTEMD_USER_DIR/lapis-mac-tunnel.service"
systemctl --user --no-pager --full status lapis-mac-tunnel.service || true
