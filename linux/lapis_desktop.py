#!/usr/bin/env python3
"""Standalone GTK3 + WebKit2 desktop wrapper for Lapis Next on Linux."""

from __future__ import annotations

import argparse
import os
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request

# Must be set before importing gi/WebKit2 so NVIDIA RTX Wayland never renders blank frames.
os.environ.setdefault("WEBKIT_DISABLE_DMABUF_RENDERER", "1")

import gi  # noqa: E402

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("Gio", "2.0")
gi.require_version("GLib", "2.0")
try:
    gi.require_version("WebKit2", "4.1")
except ValueError:
    gi.require_version("WebKit2", "4.0")

from gi.repository import Gdk, Gio, GLib, Gtk, WebKit2  # noqa: E402

APP_ID = "com.infatoshi.lapis-next"
DEFAULT_URL = "http://127.0.0.1:17350/"
RETRY_INTERVAL_MS = 1500
HEALTH_TIMEOUT_SEC = 1.0

DARK_CSS = b"""
window,
window.background,
.background {
    background-color: #1F1E1D;
    color: #ECEBE9;
}

headerbar.lapis-header {
    background-color: #1F1E1D;
    background-image: none;
    border-bottom: 1px solid #3E3E38;
    min-height: 32px;
    padding: 0 8px;
    box-shadow: none;
}

headerbar.lapis-header .title {
    color: #9A9892;
    font-size: 12px;
    font-weight: 500;
}

headerbar.lapis-header button {
    background: transparent;
    background-image: none;
    border: none;
    box-shadow: none;
    color: #9A9892;
    min-height: 22px;
    min-width: 22px;
    padding: 2px 6px;
    border-radius: 6px;
}

headerbar.lapis-header button:hover {
    background-color: #2B2A28;
    color: #ECEBE9;
}
"""

WAITING_HTML_TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Lapis — Connecting</title>
<style>
  :root {{
    color-scheme: dark;
    --bg: #1F1E1D;
    --surface: #272624;
    --border: #3E3E38;
    --text: #ECEBE9;
    --muted: #9A9892;
    --accent: #D97757;
  }}
  * {{ box-sizing: border-box; }}
  html, body {{
    margin: 0;
    padding: 0;
    width: 100%;
    height: 100%;
    background: var(--bg);
    color: var(--text);
    font-family: -apple-system, BlinkMacSystemFont, "Inter", "Segoe UI", system-ui, sans-serif;
    display: flex;
    align-items: center;
    justify-content: center;
    -webkit-font-smoothing: antialiased;
    user-select: none;
  }}
  .card {{
    width: min(440px, 88vw);
    padding: 28px 30px;
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 14px;
  }}
  .brand {{
    display: flex;
    align-items: center;
    gap: 12px;
    margin-bottom: 14px;
  }}
  .pulse {{
    width: 10px;
    height: 10px;
    border-radius: 50%;
    background: var(--accent);
    box-shadow: 0 0 0 0 rgba(217, 119, 87, 0.55);
    animation: pulse 1.5s ease-out infinite;
    flex-shrink: 0;
  }}
  @keyframes pulse {{
    0% {{ box-shadow: 0 0 0 0 rgba(217, 119, 87, 0.55); }}
    70% {{ box-shadow: 0 0 0 10px rgba(217, 119, 87, 0); }}
    100% {{ box-shadow: 0 0 0 0 rgba(217, 119, 87, 0); }}
  }}
  h1 {{
    margin: 0;
    font-size: 16px;
    font-weight: 600;
    letter-spacing: -0.01em;
  }}
  p {{
    margin: 8px 0 0;
    font-size: 13px;
    line-height: 1.5;
    color: var(--muted);
  }}
  code {{
    font-family: ui-monospace, "JetBrains Mono", "SF Mono", monospace;
    font-size: 12px;
    color: var(--text);
    background: var(--bg);
    border: 1px solid var(--border);
    padding: 2px 6px;
    border-radius: 5px;
  }}
</style>
</head>
<body>
  <main class="card">
    <div class="brand">
      <span class="pulse"></span>
      <h1>Waiting for Lapis gateway</h1>
    </div>
    <p>Checking <code>{health_url}</code> every 1.5s. Start <code>lapis-mac-tunnel.service</code> or the Mac daemon to connect automatically.</p>
  </main>
</body>
</html>
"""


def build_health_url(target_url: str) -> str:
    parsed = urllib.parse.urlsplit(target_url)
    scheme = parsed.scheme or "http"
    netloc = parsed.netloc or "127.0.0.1:17350"
    return f"{scheme}://{netloc}/api/health"


def is_local_uri(uri: str, target_host: str | None) -> bool:
    parsed = urllib.parse.urlsplit(uri)
    if parsed.scheme not in ("http", "https"):
        return False
    host = (parsed.hostname or "").lower()
    local_hosts = {"127.0.0.1", "localhost", "::1"}
    if target_host:
        local_hosts.add(target_host.lower())
    return host in local_hosts


def set_setting_if_present(settings: WebKit2.Settings, prop: str, value: object) -> None:
    try:
        settings.set_property(prop, value)
    except (TypeError, ValueError):
        pass


class LapisDesktopApp(Gtk.Application):
    """Single-instance GTK application hosting the Lapis web gateway."""

    def __init__(self, target_url: str, devtools: bool = False) -> None:
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.FLAGS_NONE)
        self.target_url = target_url
        self.health_url = build_health_url(target_url)
        self.target_host = urllib.parse.urlsplit(target_url).hostname
        self.devtools = devtools

        self.window: Gtk.ApplicationWindow | None = None
        self.webview: WebKit2.WebView | None = None
        self._retry_timer_id: int | None = None
        self._probe_in_flight = False
        self._showing_waiting = False
        self._css_installed = False

    def do_startup(self) -> None:
        Gtk.Application.do_startup(self)
        GLib.set_prgname("lapis-next")
        GLib.set_application_name("Lapis")

        gtk_settings = Gtk.Settings.get_default()
        if gtk_settings is not None:
            gtk_settings.set_property("gtk-application-prefer-dark-theme", True)

        if not self._css_installed:
            provider = Gtk.CssProvider()
            provider.load_from_data(DARK_CSS)
            screen = Gdk.Screen.get_default()
            if screen is not None:
                Gtk.StyleContext.add_provider_for_screen(
                    screen,
                    provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
                )
            self._css_installed = True

    def do_activate(self) -> None:
        if self.window is not None:
            self.window.present()
            return

        window = Gtk.ApplicationWindow(application=self)
        window.set_title("Lapis")
        window.set_default_size(1280, 840)
        window.set_position(Gtk.WindowPosition.CENTER)
        window.set_wmclass("lapis-next", "lapis-next")
        self._apply_window_icon(window)

        header = self._build_headerbar()
        window.set_titlebar(header)

        webview = self._build_webview()
        window.add(webview)
        window.connect("key-press-event", self._on_key_press)
        window.connect("destroy", self._on_destroy)

        self.window = window
        self.webview = webview

        self._show_waiting_page()
        window.show_all()
        self._start_health_probe()

    def _apply_window_icon(self, window: Gtk.Window) -> None:
        Gtk.Window.set_default_icon_name("lapis-next")
        candidates = [
            os.path.join(
                os.path.expanduser("~"),
                ".local/share/icons/hicolor/scalable/apps/lapis-next.svg",
            ),
            os.path.join(os.path.dirname(os.path.abspath(__file__)), "lapis-next.svg"),
        ]
        for path in candidates:
            if os.path.isfile(path):
                try:
                    window.set_icon_from_file(path)
                    return
                except GLib.Error:
                    pass

    def _build_headerbar(self) -> Gtk.HeaderBar:
        header = Gtk.HeaderBar()
        header.set_title("Lapis")
        header.set_show_close_button(True)
        header.set_decoration_layout("menu:minimize,maximize,close")
        header.get_style_context().add_class("lapis-header")

        reload_btn = Gtk.Button()
        reload_btn.set_tooltip_text("Reload (Ctrl+R)")
        reload_icon = Gtk.Image.new_from_icon_name("view-refresh-symbolic", Gtk.IconSize.MENU)
        reload_btn.add(reload_icon)
        reload_btn.connect("clicked", lambda _btn: self.reload_or_retry())
        header.pack_start(reload_btn)
        return header

    def _build_webview(self) -> WebKit2.WebView:
        try:
            WebKit2.WebContext.get_default().set_cache_model(WebKit2.CacheModel.DOCUMENT_VIEWER)
        except Exception:
            pass
        settings = WebKit2.Settings()
        set_setting_if_present(settings, "enable-javascript", True)
        set_setting_if_present(settings, "javascript-can-access-clipboard", True)
        set_setting_if_present(settings, "enable-smooth-scrolling", True)
        set_setting_if_present(settings, "enable-developer-extras", self.devtools)

        webview = WebKit2.WebView.new_with_settings(settings)
        bg = Gdk.RGBA(0x1F / 255.0, 0x1E / 255.0, 0x1D / 255.0, 1.0)
        webview.set_background_color(bg)

        webview.connect("decide-policy", self._on_decide_policy)
        webview.connect("load-failed", self._on_load_failed)
        return webview

    def _show_waiting_page(self) -> None:
        if self.webview is None:
            return
        self._showing_waiting = True
        html = WAITING_HTML_TEMPLATE.format(health_url=GLib.markup_escape_text(self.health_url))
        self.webview.load_html(html, None)

    def _cancel_retry_timer(self) -> None:
        if self._retry_timer_id is not None:
            GLib.source_remove(self._retry_timer_id)
            self._retry_timer_id = None

    def _schedule_retry(self) -> None:
        if self._retry_timer_id is not None:
            return
        self._retry_timer_id = GLib.timeout_add(RETRY_INTERVAL_MS, self._on_retry_timer)

    def _on_retry_timer(self) -> bool:
        self._retry_timer_id = None
        self._start_health_probe()
        return False

    def _start_health_probe(self) -> None:
        if self._probe_in_flight:
            return
        self._probe_in_flight = True

        def worker() -> None:
            healthy = False
            try:
                req = urllib.request.Request(self.health_url, method="GET")
                with urllib.request.urlopen(req, timeout=HEALTH_TIMEOUT_SEC) as resp:
                    healthy = 200 <= resp.status < 300
            except (urllib.error.URLError, OSError, ValueError):
                healthy = False
            GLib.idle_add(self._on_health_result, healthy)

        threading.Thread(target=worker, daemon=True).start()

    def _on_health_result(self, healthy: bool) -> bool:
        self._probe_in_flight = False
        if self.webview is None:
            return False

        if healthy:
            self._cancel_retry_timer()
            if self._showing_waiting:
                self._showing_waiting = False
                self.webview.load_uri(self.target_url)
        else:
            if not self._showing_waiting:
                self._show_waiting_page()
            self._schedule_retry()
        return False

    def reload_or_retry(self, bypass_cache: bool = True) -> None:
        if self.webview is None:
            return
        if self._showing_waiting:
            self._start_health_probe()
        elif bypass_cache:
            self.webview.reload_bypass_cache()
        else:
            self.webview.reload()

    def _open_external(self, uri: str) -> None:
        try:
            Gio.AppInfo.launch_default_for_uri(uri, None)
        except GLib.Error as err:
            print(f"lapis-desktop: failed to launch external URI {uri}: {err}", file=sys.stderr)

    def _on_decide_policy(
        self,
        webview: WebKit2.WebView,
        decision: WebKit2.PolicyDecision,
        decision_type: WebKit2.PolicyDecisionType,
    ) -> bool:
        if decision_type not in (
            WebKit2.PolicyDecisionType.NAVIGATION_ACTION,
            WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION,
        ):
            return False

        action = decision.get_navigation_action()
        uri = action.get_request().get_uri()
        if not uri:
            return False

        parsed = urllib.parse.urlsplit(uri)
        scheme = parsed.scheme.lower()
        if scheme in ("http", "https"):
            if is_local_uri(uri, self.target_host):
                is_app_root = parsed.path in ("", "/", "/index.html")
                if not is_app_root and (
                    parsed.path.startswith("/api/media")
                    or parsed.path.startswith("/api/file")
                    or decision_type == WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION
                ):
                    self._open_external(uri)
                    decision.ignore()
                    return True
                if decision_type == WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION:
                    decision.ignore()
                    self._showing_waiting = False
                    webview.load_uri(uri)
                    return True
                return False
            self._open_external(uri)
            decision.ignore()
            return True

        if scheme == "file" or (
            decision_type == WebKit2.PolicyDecisionType.NEW_WINDOW_ACTION
            and scheme not in ("about", "data", "blob")
        ):
            self._open_external(uri)
            decision.ignore()
            return True

        return False

    def _on_load_failed(
        self,
        _webview: WebKit2.WebView,
        _load_event: WebKit2.LoadEvent,
        failing_uri: str,
        error: GLib.Error,
    ) -> bool:
        # Ignore cancelled loads (code 302 in WebKitNetworkError or explicit reload).
        if error is not None and "cancelled" in error.message.lower():
            return False

        if failing_uri and is_local_uri(failing_uri, self.target_host):
            self._show_waiting_page()
            self._schedule_retry()
            return True
        return False

    def _on_key_press(self, _window: Gtk.Window, event: Gdk.EventKey) -> bool:
        ctrl = bool(event.state & Gdk.ModifierType.CONTROL_MASK)
        shift = bool(event.state & Gdk.ModifierType.SHIFT_MASK)
        keyval = event.keyval

        if keyval == Gdk.KEY_F5 or (ctrl and keyval in (Gdk.KEY_r, Gdk.KEY_R)):
            self.reload_or_retry(bypass_cache=True)
            return True
        if ctrl and keyval in (Gdk.KEY_q, Gdk.KEY_Q):
            self.quit()
            return True
        if self.webview is not None:
            if ctrl and keyval in (Gdk.KEY_plus, Gdk.KEY_equal):
                self.webview.set_zoom_level(min(self.webview.get_zoom_level() + 0.1, 2.5))
                return True
            if ctrl and keyval == Gdk.KEY_minus:
                self.webview.set_zoom_level(max(self.webview.get_zoom_level() - 0.1, 0.5))
                return True
            if ctrl and keyval == Gdk.KEY_0:
                self.webview.set_zoom_level(1.0)
                return True
            if self.devtools and (keyval == Gdk.KEY_F12 or (ctrl and shift and keyval in (Gdk.KEY_i, Gdk.KEY_I))):
                self.webview.get_inspector().show()
                return True
        return False

    def _on_destroy(self, _window: Gtk.Window) -> None:
        self._cancel_retry_timer()
        self.window = None
        self.webview = None


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Launch the Lapis Next desktop window.")
    parser.add_argument(
        "--url",
        default=os.environ.get("LAPIS_URL", DEFAULT_URL),
        help=f"Gateway URL to load (default: {DEFAULT_URL}, env: LAPIS_URL)",
    )
    parser.add_argument(
        "--devtools",
        action="store_true",
        help="Enable WebKit developer extras and inspector shortcut (F12 / Ctrl+Shift+I)",
    )
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args(sys.argv[1:])
    app = LapisDesktopApp(target_url=args.url, devtools=args.devtools)
    return app.run([sys.argv[0]])


if __name__ == "__main__":
    raise SystemExit(main())
