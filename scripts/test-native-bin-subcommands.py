#!/usr/bin/env python3
"""Verify every QML direct NativeBin invocation targets a valid alis-native subcommand."""
from __future__ import annotations

from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
ALIS_NATIVE = ROOT / "native" / "bin" / "alis-native"


def parse_subcommands(args: list[str]) -> set[str]:
    proc = subprocess.run(
        [str(ALIS_NATIVE), *args, "--help"],
        capture_output=True,
        text=True,
        check=True,
    )
    commands: set[str] = set()
    in_commands = False
    for line in proc.stdout.splitlines():
        stripped = line.strip()
        if stripped == "Commands:":
            in_commands = True
            continue
        if in_commands:
            if not stripped:
                break
            cmd = stripped.split()[0]
            if cmd != "help":
                commands.add(cmd)
    return commands


def audit_direct_nativebin_usages(valid_top: set[str], valid_audio: set[str]) -> list[str]:
    errors: list[str] = []

    # 1. Explicit service subcommand contracts (regression guards for Wave 3.5).
    cava_text = (ROOT / "services/deferred/CavaService.qml").read_text(encoding="utf-8")
    if "NativeBin.executablePath" in cava_text:
        errors.append("CavaService.qml must not alias NativeBin.executablePath as nativeDispatchPath")
    if 'audio spectrum -p' in cava_text:
        if 'exec \\"$1\\" audio spectrum -p' not in cava_text and 'exec "$1" audio spectrum -p' not in cava_text:
            errors.append("CavaService.qml direct branch must exec `audio spectrum`")
    else:
        errors.append("CavaService.qml missing `audio spectrum` direct invocation")
    if 'audio-spectrum -p' not in cava_text:
        errors.append("CavaService.qml fallback branch missing `audio-spectrum` for scripts/native-dispatch")

    mic_text = (ROOT / "services/MicLevelService.qml").read_text(encoding="utf-8")
    if "NativeBin.executablePath" in mic_text:
        errors.append("MicLevelService.qml must not alias NativeBin.executablePath as nativeDispatchPath")
    if '[NativeBin.directPath, "audio", "mic-meter"' not in mic_text:
        errors.append("MicLevelService.qml direct branch must invoke `audio mic-meter`")
    if '[root.nativeDispatchPath, "mic-meter"' not in mic_text:
        errors.append("MicLevelService.qml fallback branch must invoke `mic-meter`")

    kbd_text = (ROOT / "services/KeyboardIndicators.qml").read_text(encoding="utf-8")
    if "NativeBin.executablePath" in kbd_text:
        errors.append("KeyboardIndicators.qml must not use NativeBin.executablePath for `input-lock` (owned by alis-inputd)")
    if "NativeBin.dispatchPath" not in kbd_text:
        errors.append("KeyboardIndicators.qml must use NativeBin.dispatchPath")

    # 2. Scan all QML files under services/ and modules/ for `[NativeBin.executablePath|directPath, "<subcmd>", ...]`
    # or `NativeBin.command("<subcmd>", ...)` and verify every direct subcommand exists in `alis-native`.
    pattern_array = re.compile(
        r'\[\s*(?:NativeBin\.(?:executablePath|directPath)|root\._nativeBin(?:Path)?)\s*,\s*"([^"]+)"(?:\s*,\s*"([^"]+)")?',
        re.MULTILINE,
    )
    pattern_helper = re.compile(r'NativeBin\.command\(\s*"([^"]+)"', re.MULTILINE)

    for search_dir in ("services", "modules"):
        for qml in sorted((ROOT / search_dir).rglob("*.qml")):
            text = qml.read_text(encoding="utf-8", errors="replace")
            if "NativeBin" not in text:
                continue
            rel = str(qml.relative_to(ROOT))
            for m in pattern_array.finditer(text):
                top = m.group(1)
                sub = m.group(2)
                if top not in valid_top:
                    errors.append(f"{rel}: direct NativeBin invokes unknown top-level subcommand {top!r}")
                elif top == "audio" and sub and sub not in valid_audio:
                    errors.append(f"{rel}: direct NativeBin invokes unknown audio subcommand {sub!r}")
            for m in pattern_helper.finditer(text):
                top = m.group(1)
                if top not in valid_top:
                    errors.append(f"{rel}: NativeBin.command invokes unknown top-level subcommand {top!r}")

    return errors


def main() -> None:
    if not ALIS_NATIVE.is_file():
        raise SystemExit(f"FAIL: missing binary {ALIS_NATIVE}")

    valid_top = parse_subcommands([])
    valid_audio = parse_subcommands(["audio"])
    assert {"audio", "calc", "gamma", "idle", "layer-helper", "power-profile", "screencopy", "stats"} <= valid_top, valid_top
    assert {"spectrum", "mic-meter", "easyeffects-status", "easyeffects-unbypass"} <= valid_audio, valid_audio

    for sub in ("spectrum", "mic-meter"):
        subprocess.run([str(ALIS_NATIVE), "audio", sub, "--help"], capture_output=True, text=True, check=True)

    errors = audit_direct_nativebin_usages(valid_top, valid_audio)
    if errors:
        raise SystemExit("FAIL: NativeBin subcommand audit failed:\n- " + "\n- ".join(errors))

    print(f"NATIVEBIN_SUBCOMMANDS_PASS top={len(valid_top)} audio={len(valid_audio)}")


if __name__ == "__main__":
    main()
