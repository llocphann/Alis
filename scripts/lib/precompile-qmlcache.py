#!/usr/bin/env python3
"""Out-of-process silent QML bytecode (.qmlc) precompile worker for Alis.

Compiles hot Alis panel QML files into `${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/qmlcache`
inside a short-lived, 100% silent zero-focus Quickshell process (preferring an isolated
virtual headless `kwin_wayland --virtual` so PanelWindow-backed trees compile cleanly,
with an automatic `QT_QPA_PLATFORM=offscreen` fallback), so the live `qs` shell gets
instant cold-open .qmlc hits without retaining 40+ compiled QQmlComponent trees inside
its permanent QQmlTypeLoader memory.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import time


HOT_SHELL_QMLS = [
    "modules/common/widgets/AlisLoadingScreen.qml",
    "modules/abyss/AbyssEdgeEditor.qml",
    "modules/abyss/content/AbyssWallpaperContent.qml",
    "modules/abyss/content/AbyssDashboardContent.qml",
    "modules/abyss/content/AbyssUtilityContent.qml",
    "modules/abyss/content/AbyssSettingsContent.qml",
    "modules/abyss/content/AbyssOverviewContent.qml",
    "modules/abyss/content/AbyssClipboardContent.qml",
    "modules/abyss/content/AbyssWorkspaceOverlayContent.qml",
    "modules/background/widgets/DesktopWidgetEditToolbar.qml",
    "modules/background/widgets/WidgetManagerPanel.qml",
    "modules/dashboard/DashboardContent.qml",
    "modules/dashboard/DashboardCanvas.qml",
    "modules/overview/OverviewDashboard.qml",
    "modules/cheatsheet/Cheatsheet.qml",
    "modules/cheatsheet/CheatsheetKeybinds.qml",
    "modules/sessionScreen/SessionScreen.qml",
    "modules/settings/AbyssConfig.qml",
    "modules/settings/ThemesConfig.qml",
    "modules/settings/EffectsConfig.qml",
    "modules/settings/IntegrationsConfig.qml",
    "modules/settings/ServicesConfig.qml",
]


def collect_target_urls(shell_root: Path) -> list[str]:
    urls: list[str] = []
    for rel in HOT_SHELL_QMLS:
        p = (shell_root / rel).resolve()
        if p.is_file():
            urls.append("file://" + str(p))
    return urls


def _terminate_pg(proc: subprocess.Popen | None) -> None:
    if proc is None or proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=3.0)
    except Exception:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait(timeout=2.0)
        except Exception:
            pass


def _start_virtual_wayland(runtime_dir: Path, base_env: dict[str, str]) -> tuple[subprocess.Popen | None, str]:
    if os.environ.get("ALIS_PRECOMPILE_OFFSCREEN_ONLY") == "1":
        return None, ""
    kwin = shutil.which("kwin_wayland")
    if not kwin:
        return None, ""
    sock_name = f"wayland-alis-precompile-{os.getpid()}"
    sock_path = runtime_dir / sock_name
    kwin_env = dict(base_env, XDG_RUNTIME_DIR=str(runtime_dir), QT_QPA_PLATFORM="wayland")
    proc: subprocess.Popen | None = None
    try:
        proc = subprocess.Popen(
            [
                kwin,
                "--virtual",
                "--no-lockscreen",
                "--no-global-shortcuts",
                "--width",
                "1280",
                "--height",
                "720",
                "--socket",
                sock_name,
            ],
            env=kwin_env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        deadline = time.monotonic() + 8.0
        while time.monotonic() < deadline:
            if proc.poll() is not None:
                return None, ""
            if sock_path.exists():
                return proc, sock_name
            time.sleep(0.05)
        _terminate_pg(proc)
        return None, ""
    except OSError:
        _terminate_pg(proc)
        return None, ""


def precompile(shell_root: Path, *, qs_bin: str = "qs", timeout_s: int = 45, quiet: bool = False) -> int:
    shell_root = shell_root.resolve()
    urls = collect_target_urls(shell_root)
    if not urls:
        return 0
    if not shutil.which(qs_bin) and not Path(qs_bin).is_file():
        if not quiet:
            print(f"[precompile-qmlcache] qs binary not found: {qs_bin}", file=sys.stderr)
        return 0

    with tempfile.TemporaryDirectory(prefix="alis-precompile-") as td:
        work = Path(td)
        runtime_dir = work / ".runtime"
        runtime_dir.mkdir(mode=0o700, exist_ok=True)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            src = shell_root / entry
            if src.exists():
                (work / entry).symlink_to(src)

        urls_json = json.dumps(urls)
        (work / "shell.qml").write_text(
            f"""import QtQuick
import Quickshell
ShellRoot {{
    id: root
    readonly property var targets: {urls_json}
    property int idx: 0
    property int compiled: 0
    property var pending: null

    function step(): void {{
        if (pending !== null) {{
            if (pending.status === Component.Loading)
                return
            if (pending.status === Component.Ready)
                compiled++
            if (typeof pending.destroy === "function")
                pending.destroy()
            pending = null
        }}
        while (idx < targets.length) {{
            const url = targets[idx++]
            const comp = Qt.createComponent(url, Component.Asynchronous)
            if (!comp) continue
            if (comp.status === Component.Ready) {{
                compiled++
                if (typeof comp.destroy === "function")
                    comp.destroy()
                continue
            }}
            if (comp.status === Component.Loading) {{
                pending = comp
                comp.statusChanged.connect(() => {{
                    if (pending === comp && comp.status !== Component.Loading)
                        Qt.callLater(root.step)
                }})
                return
            }}
            if (typeof comp.destroy === "function")
                comp.destroy()
        }}
        console.info("ALIS_PRECOMPILE_DONE compiled=" + compiled + "/" + targets.length)
        Qt.callLater(Qt.quit)
    }}

    Component.onCompleted: {{
        Quickshell.watchFiles = false
        Qt.callLater(root.step)
    }}
}}
"""
        )

        env = os.environ.copy()
        for key in (
            "WAYLAND_DISPLAY",
            "DISPLAY",
            "NIRI_SOCKET",
            "HYPRLAND_INSTANCE_SIGNATURE",
            "QS_CONFIG_PATH",
            "QS_CONFIG_NAME",
            "QS_MANIFEST",
        ):
            env.pop(key, None)
        env["XDG_RUNTIME_DIR"] = str(runtime_dir)
        env["QT_QUICK_BACKEND"] = "software"
        env["QT_NO_XDG_DESKTOP_PORTAL"] = "1"
        env["ALIS_NATIVE_LAYER_HELPER"] = "0"
        env["DBUS_SYSTEM_BUS_ADDRESS"] = "unix:path=/dev/null"

        kwin_proc, wl_sock = _start_virtual_wayland(runtime_dir, env)
        if wl_sock:
            env["WAYLAND_DISPLAY"] = wl_sock
            env["QT_QPA_PLATFORM"] = "wayland"
        else:
            env["QT_QPA_PLATFORM"] = "offscreen"

        try:
            proc = subprocess.run(
                [qs_bin, "-p", str(work), "--no-color"],
                env=env,
                capture_output=True,
                text=True,
                timeout=timeout_s,
            )
            if not quiet:
                for line in (proc.stdout + "\n" + proc.stderr).splitlines():
                    if "ALIS_PRECOMPILE_DONE" in line:
                        print(line.strip())
            return 0 if proc.returncode == 0 else proc.returncode
        except subprocess.TimeoutExpired:
            if not quiet:
                print("[precompile-qmlcache] timed out", file=sys.stderr)
            return 1
        finally:
            _terminate_pg(kwin_proc)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shell-root", type=Path, required=True)
    parser.add_argument("--qs-bin", default=os.environ.get("ALIS_QS_BIN", "/usr/bin/qs"))
    parser.add_argument("--timeout", type=int, default=45)
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)
    return precompile(args.shell_root, qs_bin=args.qs_bin, timeout_s=args.timeout, quiet=args.quiet)


if __name__ == "__main__":
    raise SystemExit(main())
