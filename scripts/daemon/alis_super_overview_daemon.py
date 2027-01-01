#!/usr/bin/env python3

import asyncio
import os
from pathlib import Path
import re
import shutil
import subprocess
import time

InputDevice = None
categorize = None
ecodes = None
list_devices = None
SUPER_CODES = set()
POINTER_BUTTON_CODES = set()


def _ensure_evdev():
    global InputDevice, categorize, ecodes, list_devices
    global SUPER_CODES, POINTER_BUTTON_CODES
    if ecodes is not None:
        return
    from evdev import (
        InputDevice as _InputDevice,
        categorize as _categorize,
        ecodes as _ecodes,
        list_devices as _list_devices,
    )

    InputDevice = _InputDevice
    categorize = _categorize
    ecodes = _ecodes
    list_devices = _list_devices
    SUPER_CODES = {ecodes.KEY_LEFTMETA, ecodes.KEY_RIGHTMETA}
    POINTER_BUTTON_CODES = {
        ecodes.BTN_LEFT,
        ecodes.BTN_RIGHT,
        ecodes.BTN_MIDDLE,
        ecodes.BTN_SIDE,
        ecodes.BTN_EXTRA,
        ecodes.BTN_FORWARD,
        ecodes.BTN_BACK,
    }

# Debounce window (seconds) to coalesce multiple duplicate events from
# several devices (physical + virtual keyboards).
DEBOUNCE_SEC = 0.25
last_toggle_time = 0.0

super_down_global = False
interaction_since_super_down = False
tap_handled = False

# Cache of alis's environment so we don't hit /proc on every tap.
ALIS_ENV_CACHE = {}
ALIS_ENV_PID = None


def _find_alis_pid():
    """Locate the PID of the running Alis quickshell process by inspecting /proc.

    Matches both legacy ``qs -c alis`` invocations and the current
    path-based ``qs -p <path>`` / ``qs -n -p <path>`` form.
    """
    proc_root = "/proc"
    for entry in os.listdir(proc_root):
        if not entry.isdigit():
            continue
        pid = int(entry)
        cmdline_path = f"{proc_root}/{entry}/cmdline"
        try:
            with open(cmdline_path, "rb") as f:
                raw = f.read().decode("utf-8", errors="ignore")
        except FileNotFoundError:
            continue
        if not raw:
            continue
        args = [a for a in raw.split("\0") if a]
        if len(args) < 2:
            continue
        exe = os.path.basename(args[0])
        if exe != "qs":
            continue
        # Legacy: qs -c alis
        if len(args) >= 3 and args[1] == "-c" and args[2] == "alis":
            return pid
        # Path-based: qs ... -p <path>/shell.qml  or  qs ... -p <path>
        # where <path> ends with /alis or contains /alis/
        for i, arg in enumerate(args[1:], 1):
            if arg == "-p" and i + 1 < len(args):
                p = args[i + 1]
                if p.rstrip("/").endswith("/alis") or "/alis/" in p:
                    return pid
                break
    return None


def get_alis_env():
    """Get relevant environment variables from the running Alis quickshell
    session to reuse them when calling IPC.

    Caches the environment while the PID stays the same to reduce
    perceived latency for Super taps.
    """
    global ALIS_ENV_CACHE, ALIS_ENV_PID
    try:
        pid = _find_alis_pid()
        if pid is None:
            print("[alis-super-daemon] alis not running, cannot import env", flush=True)
            ALIS_ENV_CACHE = {}
            ALIS_ENV_PID = None
            return {}

        if ALIS_ENV_PID == pid and ALIS_ENV_CACHE:
            return ALIS_ENV_CACHE

        print(f"[alis-super-daemon] Found alis pid={pid}", flush=True)
        environ_path = f"/proc/{pid}/environ"
        with open(environ_path, "rb") as f:
            raw = f.read().decode("utf-8", errors="ignore")
        env_vars = {}
        for entry in raw.split("\0"):
            if not entry or "=" not in entry:
                continue
            k, v = entry.split("=", 1)
            # Only keep what matters for Wayland / Qt
            if k in (
                "WAYLAND_DISPLAY",
                "XDG_RUNTIME_DIR",
                "QT_QPA_PLATFORM",
                "NIRI_SOCKET",
            ):
                env_vars[k] = v
        ALIS_ENV_CACHE = env_vars
        ALIS_ENV_PID = pid
        print(f"[alis-super-daemon] Imported env from alis: {env_vars}", flush=True)
        return ALIS_ENV_CACHE
    except Exception as e:
        print(f"[alis-super-daemon] Error reading alis env: {e}", flush=True)
        return {}


def find_keyboard_devices():
    keyboards = []
    pointers = []
    for path in list_devices():
        try:
            dev = InputDevice(path)
            caps = dev.capabilities().get(ecodes.EV_KEY, [])
        except Exception as e:
            print(f"[alis-super-daemon] Error inspecting {path}: {e}", flush=True)
            continue

        name = (dev.name or "").lower()

        # Ignore clearly virtual devices (ydotoold, etc.) to avoid echo.
        if "ydotool" in name or "virtual" in name:
            continue

        has_super = any(code in SUPER_CODES for code in caps)
        has_pointer_button = any(code in POINTER_BUTTON_CODES for code in caps)

        if has_super:
            print(
                f"[alis-super-daemon] Using keyboard device {path} ({dev.name}), has_super={has_super}",
                flush=True,
            )
            keyboards.append(path)

        if has_pointer_button:
            print(
                f"[alis-super-daemon] Using pointer device {path} ({dev.name}), has_pointer_button={has_pointer_button}",
                flush=True,
            )
            pointers.append(path)

    if not keyboards:
        print("[alis-super-daemon] No suitable keyboard devices found", flush=True)

    return keyboards, pointers


async def monitor_device(path):
    global \
        super_down_global, \
        interaction_since_super_down, \
        last_toggle_time, \
        tap_handled
    super_down = False
    chord = False

    try:
        dev = InputDevice(path)
        async for event in dev.async_read_loop():
            if event.type != ecodes.EV_KEY:
                continue

            key_event = categorize(event)
            code = key_event.scancode
            value = key_event.keystate  # 1=down, 2=hold, 0=up

            if code in SUPER_CODES:
                if value == key_event.key_down:
                    super_down = True
                    chord = False
                    super_down_global = True
                    interaction_since_super_down = False
                    tap_handled = False
                elif value == key_event.key_up:
                    if (
                        super_down
                        and not chord
                        and not interaction_since_super_down
                        and not tap_handled
                    ):
                        # Tap of Super with no other keys or clicks: toggle alis overview
                        # with a global debounce so multiple devices don't double-trigger.
                        now = time.monotonic()
                        if now - last_toggle_time >= DEBOUNCE_SEC:
                            last_toggle_time = now
                            tap_handled = True
                            print(
                                "[alis-super-daemon] Super tap detected, toggling alis overview",
                                flush=True,
                            )
                            try:
                                alis_env = get_alis_env()
                                if not alis_env:
                                    print(
                                        "[alis-super-daemon] No alis env available, skipping toggle",
                                        flush=True,
                                    )
                                    super_down = False
                                    super_down_global = False
                                    interaction_since_super_down = False
                                    continue

                                env = os.environ.copy()
                                env.update(alis_env)

                                # Resolve the alis launcher for the IPC call
                                alis_bin = os.environ.get(
                                    "ALIS_LAUNCHER_PATH",
                                    shutil.which("alis") or "alis",
                                )
                                subprocess.Popen(
                                    [alis_bin, "overview", "toggle"],
                                    env=env,
                                    stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL,
                                )
                            except Exception as e:
                                print(
                                    f"[alis-super-daemon] Error running toggle command: {e}",
                                    flush=True,
                                )
                    super_down = False
                    chord = False
                    super_down_global = False
                    interaction_since_super_down = False
                continue

            # Any other key while Super is down marks this as a chord.
            if super_down and value == key_event.key_down:
                chord = True
            if super_down_global and value == key_event.key_down:
                interaction_since_super_down = True
    except asyncio.CancelledError:
        return
    except OSError:
        # Device vanished (unplug, suspend/resume). Returning lets the supervisor
        # in main() re-adopt it on the next rescan instead of killing the daemon.
        return


async def monitor_pointer_device(path):
    global interaction_since_super_down

    try:
        dev = InputDevice(path)
        async for event in dev.async_read_loop():
            if event.type != ecodes.EV_KEY:
                continue

            key_event = categorize(event)
            code = key_event.scancode
            value = key_event.keystate

            if code in POINTER_BUTTON_CODES and value == key_event.key_down:
                if super_down_global:
                    interaction_since_super_down = True
    except asyncio.CancelledError:
        return
    except OSError:
        return


def _running_niri_version():
    """Return (major, minor) of the running Niri compositor, or None."""
    if not os.environ.get("NIRI_SOCKET") or not shutil.which("niri"):
        return None
    try:
        res = subprocess.run(
            ["niri", "msg", "version"],
            capture_output=True,
            text=True,
            timeout=2,
        )
    except Exception:
        return None
    m = re.search(r"Compositor version:\s*(\d+)\.(\d+)", res.stdout + "\n" + res.stderr)
    if not m:
        return None
    return (int(m.group(1)), int(m.group(2)))


def _has_native_super_release_bind(cfg_root: Path | None = None) -> bool:
    """Detect whether the active Niri config handles bare Super release natively."""
    if cfg_root is None:
        cfg_root = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "niri"
    else:
        cfg_root = Path(cfg_root)
    candidates = [cfg_root / "config.kdl"]
    config_d = cfg_root / "config.d"
    if config_d.is_dir():
        candidates.extend(sorted(config_d.glob("*.kdl")))

    stripped_chunks = []
    for cand in candidates:
        if not cand.is_file():
            continue
        try:
            text = cand.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        lines = [ln.split("//", 1)[0] for ln in text.splitlines()]
        stripped_chunks.append("\n".join(lines))

    combined = "\n".join(stripped_chunks)
    if not combined:
        return False
    # Braces inside quoted shell arguments (e.g. ${XDG_BIN_HOME:-...}) must not
    # prematurely close the release { ... } match before "overview".
    sanitized = re.sub(
        r'"(?:\\.|[^"\\])*"',
        lambda m: m.group(0).replace("{", " ").replace("}", " "),
        combined,
    )
    return bool(
        re.search(
            r"(?ms)\b(?:Super|Super_L|Super_R)\b[^{;\n]*\{[^{}]*\brelease\s*\{[^}]*\b(?:overview|toggle-overview)\b",
            sanitized,
        )
    )


async def main():
    niri_ver = _running_niri_version()
    if niri_ver is not None and niri_ver >= (26, 12) and _has_native_super_release_bind():
        print(
            f"[alis-super-daemon] Niri {niri_ver[0]}.{niri_ver[1]} natively handles Super release overview bind; exiting cleanly.",
            flush=True,
        )
        return

    _ensure_evdev()

    # Retry keyboard detection until we have at least one device with Super,
    # so the service still works if it starts before the session is fully up.
    keyboard_paths = []
    while not keyboard_paths:
        keyboard_paths, _ = find_keyboard_devices()
        if keyboard_paths:
            break
        print(
            "[alis-super-daemon] No keyboards with Super yet, retrying in 5s",
            flush=True,
        )
        await asyncio.sleep(5)

    # Supervise: a monitor returns when its device disappears, so rescan on a
    # tick and (re)adopt anything unmonitored. Without this, unplugging a
    # keyboard left the daemon alive but deaf, and one plugged in after startup
    # was never watched at all.
    tasks = {}
    while True:
        keyboard_paths, pointer_paths = find_keyboard_devices()
        for path, monitor in [
            *((p, monitor_device) for p in keyboard_paths),
            *((p, monitor_pointer_device) for p in pointer_paths),
        ]:
            task = tasks.get(path)
            if task is None or task.done():
                tasks[path] = asyncio.create_task(monitor(path))
        await asyncio.sleep(5)


if __name__ == "__main__":
    asyncio.run(main())
