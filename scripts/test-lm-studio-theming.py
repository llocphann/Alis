#!/usr/bin/env python3
"""Headless regression tests for LM Studio auto-theming target, wrapper, CSS, and CDP injector."""
from __future__ import annotations

import base64
import hashlib
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
LIST_TARGETS = ROOT / "scripts/colors/list-targets.py"
TARGET_JSON = ROOT / "scripts/colors/targets/lm-studio.json"
MODULE_SH = ROOT / "scripts/colors/modules/85-lm-studio.sh"
LAUNCH_SH = ROOT / "scripts/colors/lm-studio-launch.sh"
INJECT_PY = ROOT / "scripts/colors/lm-studio-css-inject.py"


def _ws_handshake_accept(key: str) -> str:
    return base64.b64encode(
        hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode("ascii")).digest()
    ).decode("ascii")


def _read_ws_frame(conn: socket.socket) -> str:
    hdr = conn.recv(2)
    b2 = hdr[1]
    plen = b2 & 0x7F
    if plen == 126:
        plen = struct.unpack("!H", conn.recv(2))[0]
    elif plen == 127:
        plen = struct.unpack("!Q", conn.recv(8))[0]
    mask = conn.recv(4) if (b2 & 0x80) else b""
    buf = bytearray()
    while len(buf) < plen:
        buf.extend(conn.recv(plen - len(buf)))
    if mask:
        return bytes(b ^ mask[i % 4] for i, b in enumerate(buf)).decode("utf-8")
    return bytes(buf).decode("utf-8")


def _send_ws_frame(conn: socket.socket, text: str) -> None:
    payload = text.encode("utf-8")
    n = len(payload)
    if n < 126:
        hdr = struct.pack("!BB", 0x81, n)
    elif n < 65536:
        hdr = struct.pack("!BBH", 0x81, 126, n)
    else:
        hdr = struct.pack("!BBQ", 0x81, 127, n)
    conn.sendall(hdr + payload)


def test_target_discovery_and_config() -> None:
    res = subprocess.run([sys.executable, str(LIST_TARGETS), "--json"], capture_output=True, text=True, check=True)
    targets = json.loads(res.stdout)
    match = [t for t in targets if t.get("id") == "lm-studio"]
    assert len(match) == 1, f"lm-studio target missing from list-targets.py: {targets}"
    t = match[0]
    mod_file = ROOT / "scripts/colors/modules" / t["module"]
    assert mod_file.is_file() and os.access(mod_file, os.X_OK), mod_file
    assert t["configKey"] == "appearance.wallpaperTheming.enableLmStudio", t
    manifest = json.loads(TARGET_JSON.read_text(encoding="utf-8"))
    assert manifest["id"] == "lm-studio"
    assert (ROOT / "defaults/config.json").read_text(encoding="utf-8").find('"enableLmStudio": true') != -1
    assert (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8").find("enableLmStudio") != -1
    assert (ROOT / "services/ThemeService.qml").read_text(encoding="utf-8").find("enableLmStudio") != -1
    assert (ROOT / "modules/settings/AdvancedConfig.qml").read_text(encoding="utf-8").find("enableLmStudio") != -1


def test_module_css_wrapper_and_disable_restore() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-lms-test-") as td:
        tmp = Path(td)
        home = tmp / "home"
        cfg_dir = home / ".config/alis"
        state_gen = home / ".local/state/quickshell/user/generated"
        apps_dir = home / ".local/share/applications"
        app_reg_dir = home / ".local/share/alis/applications"
        for d in (cfg_dir, state_gen, apps_dir, app_reg_dir):
            d.mkdir(parents=True)

        fake_bin = tmp / "LM-Studio-0.4.30-2-linux-x64.AppImage"
        fake_bin.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\"\n", encoding="utf-8")
        fake_bin.chmod(0o755)

        desktop = apps_dir / "alis-app-lm-studio.desktop"
        desktop.write_text(
            "[Desktop Entry]\nType=Application\nName=LM-Studio\n"
            "Exec=/missing/LM-Studio-old.AppImage --ozone-platform=wayland %U\n"
            "TryExec=/missing/LM-Studio-old.AppImage\n"
            "\n[Desktop Action NewWindow]\nName=New Window\nExec=/usr/bin/lm-studio --new-window\n",
            encoding="utf-8",
        )
        (app_reg_dir / "registry.json").write_text(
            json.dumps({"apps": [{"id": "lm-studio", "execPath": str(fake_bin), "desktopFile": str(desktop)}]}),
            encoding="utf-8",
        )
        (cfg_dir / "config.json").write_text(
            json.dumps({"appearance": {"wallpaperTheming": {"enableLmStudio": True}}}),
            encoding="utf-8",
        )

        # Dark palette test
        palette = {
            "app_background": "#101418",
            "app_sidebar_bg": "#151a1f",
            "app_card_bg": "#181e24",
            "app_surface_elevated": "#1f272e",
            "app_surface_popup": "#263038",
            "app_foreground": "#e0e8ef",
            "app_on_surface": "#a8b4c0",
            "app_subtext": "#788490",
            "app_accent": "#7cc8ff",
            "app_on_accent": "#002233",
            "app_accent_container": "#1d4b6e",
            "app_success": "#70d690",
            "app_error": "#fa746f",
        }
        (state_gen / "app-palette.json").write_text(json.dumps(palette), encoding="utf-8")

        env = {
            "PATH": os.environ.get("PATH", ""),
            "HOME": str(home),
            "XDG_CONFIG_HOME": str(home / ".config"),
            "XDG_STATE_HOME": str(home / ".local/state"),
            "XDG_DATA_HOME": str(home / ".local/share"),
            "XDG_CACHE_HOME": str(home / ".cache"),
        }

        r1 = subprocess.run(["bash", str(MODULE_SH)], env=env, capture_output=True, text=True, check=True)
        css_file = state_gen / "lm-studio-theme.css"
        assert css_file.is_file(), f"Missing generated CSS: {r1.stdout} {r1.stderr}"
        css = css_file.read_text(encoding="utf-8")
        assert "color-scheme: dark !important;" in css
        assert "--background: 16 20 24 !important;" in css
        assert "--brand: 124 200 255 !important;" in css
        assert "--appsidebar: 21 26 31 !important;" in css

        d_txt = desktop.read_text(encoding="utf-8")
        assert f"Exec={LAUNCH_SH} {fake_bin} --ozone-platform=wayland %U" in d_txt, d_txt
        assert f"X-Alis-Original-Exec={fake_bin}" in d_txt, d_txt
        assert "X-Alis-Original-Args=--ozone-platform=wayland %U" in d_txt, d_txt
        assert f"TryExec={fake_bin}" in d_txt, d_txt
        assert "Exec=/usr/bin/lm-studio --new-window" in d_txt, "Desktop Action Exec was clobbered: " + d_txt
        assert d_txt.index("X-Alis-Original-Exec=") < d_txt.index("[Desktop Action NewWindow]"), d_txt

        # Launch wrapper adds loopback debug address and debug port when enabled
        l1 = subprocess.run(["bash", str(LAUNCH_SH), str(fake_bin), "--test-arg"], env=env, capture_output=True, text=True, check=True)
        assert "--remote-debugging-address=127.0.0.1 --remote-debugging-port=9224 --test-arg" in l1.stdout, l1.stdout

        # Light palette switch
        palette["app_background"] = "#f4f6f8"
        palette["app_foreground"] = "#161c22"
        (state_gen / "app-palette.json").write_text(json.dumps(palette), encoding="utf-8")
        subprocess.run(["bash", str(MODULE_SH)], env=env, capture_output=True, text=True, check=True)
        css_light = css_file.read_text(encoding="utf-8")
        assert "color-scheme: light !important;" in css_light
        assert "--background: 244 246 248 !important;" in css_light

        # Disable restores desktop Exec and deletes CSS
        (cfg_dir / "config.json").write_text(
            json.dumps({"appearance": {"wallpaperTheming": {"enableLmStudio": False}}}),
            encoding="utf-8",
        )
        subprocess.run(["bash", str(MODULE_SH)], env=env, capture_output=True, text=True, check=True)
        assert not css_file.exists(), "lm-studio-theme.css must be removed on disable"
        d_restored = desktop.read_text(encoding="utf-8")
        assert f"Exec={fake_bin} --ozone-platform=wayland %U" in d_restored, d_restored
        assert "Exec=/usr/bin/lm-studio --new-window" in d_restored, d_restored
        assert "X-Alis-Original-Exec=" not in d_restored, d_restored
        assert "X-Alis-Original-Args=" not in d_restored, d_restored

        # Space-containing path uses Desktop Entry double-quoting (never single quotes)
        spaced_dir = tmp / "My Apps"
        spaced_dir.mkdir(parents=True)
        spaced_bin = spaced_dir / "LM Studio.AppImage"
        spaced_bin.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        spaced_bin.chmod(0o755)
        (app_reg_dir / "registry.json").write_text(
            json.dumps({"apps": [{"id": "lm-studio", "execPath": str(spaced_bin), "desktopFile": str(desktop)}]}),
            encoding="utf-8",
        )
        (cfg_dir / "config.json").write_text(
            json.dumps({"appearance": {"wallpaperTheming": {"enableLmStudio": True}}}),
            encoding="utf-8",
        )
        subprocess.run(["bash", str(MODULE_SH)], env=env, capture_output=True, text=True, check=True)
        d_spaced = desktop.read_text(encoding="utf-8")
        assert f'"{spaced_bin}"' in d_spaced, d_spaced
        assert f"'{spaced_bin}'" not in d_spaced, d_spaced

        # Legacy pre-patch desktop file (has X-Alis-Original-Exec= and wrapped Exec=, but NO X-Alis-Original-Args=)
        legacy_desktop = apps_dir / "lmstudio-legacy.desktop"
        legacy_desktop.write_text(
            "[Desktop Entry]\n"
            "Type=Application\n"
            "Name=LM Studio Legacy\n"
            f"Exec={ROOT}/scripts/colors/lm-studio-launch.sh {fake_bin} --no-sandbox --ozone-platform=wayland %U\n"
            f"X-Alis-Original-Exec={fake_bin}\n",
            encoding="utf-8",
        )
        (cfg_dir / "config.json").write_text(
            json.dumps({"appearance": {"wallpaperTheming": {"enableLmStudio": False}}}),
            encoding="utf-8",
        )
        subprocess.run(["bash", str(MODULE_SH)], env=env, capture_output=True, text=True, check=True)
        d_legacy_restored = legacy_desktop.read_text(encoding="utf-8")
        assert f"Exec={fake_bin} --no-sandbox --ozone-platform=wayland %U" in d_legacy_restored, d_legacy_restored
        assert "X-Alis-Original-Exec=" not in d_legacy_restored, d_legacy_restored


def test_cdp_injector_roundtrip() -> None:
    captured_js: list[str] = []
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.bind(("127.0.0.1", 0))
    srv.listen(8)
    port = srv.getsockname()[1]
    stop_flag = False

    def serve() -> None:
        srv.settimeout(0.2)
        while not stop_flag:
            try:
                conn, _ = srv.accept()
            except TimeoutError:
                continue
            except OSError:
                break
            with conn:
                head = conn.recv(4096).decode("latin1", errors="ignore")
                first = head.splitlines()[0] if head else ""
                if "GET /json" in first:
                    body = json.dumps([
                        {
                            "id": "main",
                            "type": "page",
                            "url": "file:///app/index.html",
                            "webSocketDebuggerUrl": f"ws://127.0.0.1:{port}/devtools/page/main",
                        }
                    ]).encode("utf-8")
                    conn.sendall(
                        b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                        + f"Content-Length: {len(body)}\r\nConnection: close\r\n\r\n".encode("ascii")
                        + body
                    )
                elif "Upgrade: websocket" in head:
                    key = ""
                    for ln in head.splitlines():
                        if ln.lower().startswith("sec-websocket-key:"):
                            key = ln.split(":", 1)[1].strip()
                            break
                    resp = (
                        "HTTP/1.1 101 Switching Protocols\r\n"
                        "Upgrade: websocket\r\n"
                        "Connection: Upgrade\r\n"
                        f"Sec-WebSocket-Accept: {_ws_handshake_accept(key)}\r\n\r\n"
                    )
                    conn.sendall(resp.encode("ascii"))
                    req = json.loads(_read_ws_frame(conn))
                    captured_js.append(req["params"]["expression"])
                    # Send an unsolicited CDP event, then a Ping, then a fragmented reply to verify RFC 6455 handling
                    _send_ws_frame(conn, json.dumps({"method": "Runtime.consoleAPICalled", "params": {}}))
                    conn.sendall(struct.pack("!BB", 0x89, 4) + b"ping")
                    reply_bytes = json.dumps({"id": req["id"], "result": {"result": {"value": True}}}).encode("utf-8")
                    mid = len(reply_bytes) // 2
                    conn.sendall(struct.pack("!BB", 0x01, mid) + reply_bytes[:mid])
                    conn.sendall(struct.pack("!BB", 0x80, len(reply_bytes) - mid) + reply_bytes[mid:])

    t = threading.Thread(target=serve, daemon=True)
    t.start()
    try:
        with tempfile.NamedTemporaryFile("w", suffix=".css", delete=False) as tf:
            tf.write(":root { --background: 10 20 30 !important; }\n")
            css_path = tf.name
        try:
            r_inj = subprocess.run(
                [sys.executable, str(INJECT_PY), css_path, "--port", str(port), "--mode", "dark"],
                capture_output=True, text=True, check=True,
            )
            assert r_inj.returncode == 0
            r_rem = subprocess.run(
                [sys.executable, str(INJECT_PY), "--remove", "--port", str(port)],
                capture_output=True, text=True, check=True,
            )
            assert r_rem.returncode == 0
        finally:
            os.unlink(css_path)
    finally:
        stop_flag = True
        srv.close()
        t.join(timeout=2)

    assert len(captured_js) == 2, f"Expected inject + remove evals, got {len(captured_js)}"
    assert "alis-lm-studio-theme" in captured_js[0] and "10 20 30" in captured_js[0]
    assert "e.remove()" in captured_js[1]
    assert "__alisLmApplyTheme" in captured_js[1]
    assert "data-alis-theme-mode" in captured_js[1]

    # Stdlib fallback must catch connection/EOF errors cleanly instead of crashing asyncio.gather
    import asyncio, importlib.util
    spec = importlib.util.spec_from_file_location("lm_studio_css_inject_test", INJECT_PY)
    mod = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(mod)
    orig_ws = sys.modules.get("websockets")
    sys.modules["websockets"] = None
    try:
        dead_ok = asyncio.run(mod._inject_into_page("ws://127.0.0.1:1/devtools/page/dead", "true"))
        assert dead_ok is False, f"Expected False on dead stdlib ws target, got {dead_ok}"
    finally:
        if orig_ws is None:
            sys.modules.pop("websockets", None)
        else:
            sys.modules["websockets"] = orig_ws


def test_launch_wrapper_stops_headless_llmster() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-lms-llmster-test-") as td:
        tmp = Path(td)
        home = tmp / "home"
        internal_dir = home / ".lmstudio/.internal"
        cfg_dir = home / ".config/alis"
        state_gen = home / ".local/state/quickshell/user/generated"
        for d in (internal_dir, cfg_dir, state_gen):
            d.mkdir(parents=True)
        (cfg_dir / "config.json").write_text(
            json.dumps({"appearance": {"wallpaperTheming": {"enableLmStudio": False}}}),
            encoding="utf-8",
        )

        # Dummy background process simulating an active standalone llmster daemon
        dummy = subprocess.Popen(["sleep", "30"])
        try:
            lock_path = internal_dir / "llmster-pid.lock"
            lock_path.write_text(str(dummy.pid), encoding="utf-8")

            lms_log = tmp / "lms-calls.log"
            fake_lms = tmp / "fake-lms"
            fake_lms.write_text(
                f"#!/usr/bin/env python3\n"
                f"import os, pathlib, signal, sys\n"
                f"pathlib.Path({str(lms_log)!r}).write_text(' '.join(sys.argv[1:]) + '\\n')\n"
                f"if sys.argv[1:3] == ['daemon', 'down']:\n"
                f"    os.kill({dummy.pid}, signal.SIGTERM)\n",
                encoding="utf-8",
            )
            fake_lms.chmod(0o755)

            app_out = tmp / "app-args.log"
            fake_app = tmp / "fake-lm-studio"
            fake_app.write_text(
                f"#!/usr/bin/env bash\nprintf '%s\\n' \"$*\" > {str(app_out)!r}\n",
                encoding="utf-8",
            )
            fake_app.chmod(0o755)

            env = dict(os.environ)
            env["HOME"] = str(home)
            env["XDG_CONFIG_HOME"] = str(home / ".config")
            env["XDG_STATE_HOME"] = str(home / ".local/state")
            env["ALIS_LMS_BIN"] = str(fake_lms)
            env["ALIS_LMS_PID_CHECK_SKIP_COMM"] = "1"

            subprocess.run([str(LAUNCH_SH), str(fake_app), "--test-arg"], env=env, check=True, timeout=15)
            # Poll briefly so zombie dummy reaps cleanly before checking poll()
            dummy.wait(timeout=3)
            assert "daemon down" in lms_log.read_text(encoding="utf-8")
            assert "--test-arg" in app_out.read_text(encoding="utf-8")
            assert not lock_path.exists(), "stale llmster-pid.lock should be removed once daemon exits"
        finally:
            if dummy.poll() is None:
                dummy.terminate()
                dummy.wait(timeout=2)


def main() -> None:
    test_target_discovery_and_config()
    test_module_css_wrapper_and_disable_restore()
    test_cdp_injector_roundtrip()
    test_launch_wrapper_stops_headless_llmster()
    print("LM_STUDIO_THEMING_PASS")


if __name__ == "__main__":
    main()
