#!/usr/bin/env python3
"""Regression test: light/dark toggle recovery when wallpaperPath is invalid or a directory."""
from __future__ import annotations

import json
import os
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SWITCHWALL = ROOT / "scripts/colors/switchwall.sh"
WALLPAPERS_QML = ROOT / "services/Wallpapers.qml"


def write_test_png(path: Path, rgb: tuple[int, int, int] = (48, 96, 160), size: int = 8) -> None:
    def chunk(tag: bytes, payload: bytes) -> bytes:
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    r, g, b = rgb
    raw_row = b"\x00" + bytes([r, g, b]) * size
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    idat = zlib.compress(raw_row * size)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b""))


def make_env(tmp: Path) -> tuple[dict[str, str], Path, Path]:
    xdg_cfg = tmp / "config"
    xdg_state = tmp / "state"
    xdg_cache = tmp / "cache"
    stub_bin = tmp / "bin"
    for p in (xdg_cfg / "alis", xdg_state / "alis-framework/alis/generated", xdg_cache / "alis-framework/alis/generated", stub_bin):
        p.mkdir(parents=True, exist_ok=True)
    for tool in ("gsettings", "notify-send", "pkill", "niri", "hyprctl", "cava"):
        stub = stub_bin / tool
        stub.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        stub.chmod(0o755)

    env = os.environ.copy()
    env.update(
        {
            "XDG_CONFIG_HOME": str(xdg_cfg),
            "XDG_STATE_HOME": str(xdg_state),
            "XDG_CACHE_HOME": str(xdg_cache),
            "PATH": f"{stub_bin}:{env.get('PATH', '')}",
            "ALIS_THEME_SKIP_SDDM_SYNC": "1",
        }
    )
    return env, xdg_cfg / "alis/config.json", xdg_state / "alis-framework/alis/generated"


def write_base_config(cfg_path: Path, wallpaper_path: str) -> None:
    base = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    base.setdefault("appearance", {}).setdefault("wallpaperTheming", {})["enableAppsAndShell"] = True
    base["appearance"]["wallpaperTheming"]["enableTerminal"] = False
    base["appearance"]["wallpaperTheming"]["enableVesktop"] = False
    base["appearance"]["wallpaperTheming"]["autoDarkLightMode"] = False
    base["appearance"].setdefault("customTheme", {})["darkmode"] = False
    base["appearance"]["theme"] = "auto"
    base.setdefault("background", {})["wallpaperPath"] = wallpaper_path
    cfg_path.write_text(json.dumps(base, indent=2) + "\n", encoding="utf-8")


def assert_colors_mode(gen_dir: Path, expected_dark: bool) -> None:
    colors = json.loads((gen_dir / "colors.json").read_text(encoding="utf-8"))
    darkmode = colors.get("darkmode")
    if isinstance(darkmode, str):
        darkmode = darkmode.lower() == "true"
    if isinstance(darkmode, bool):
        assert darkmode is expected_dark, f"Expected colors.json darkmode={expected_dark}, got {darkmode!r}"
    meta = json.loads((gen_dir / "theme-meta.json").read_text(encoding="utf-8"))
    expected_mode = "dark" if expected_dark else "light"
    assert meta.get("mode") == expected_mode, f"Expected theme-meta mode={expected_mode}, got {meta!r}"


def run_switchwall(env: dict[str, str], args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["bash", str(SWITCHWALL), *args],
        env=env,
        capture_output=True,
        text=True,
        timeout=30,
    )


def main() -> None:
    # 1. Verify QML folder filtering guards in Wallpapers.qml
    qml = WALLPAPERS_QML.read_text(encoding="utf-8")
    assert "_collectMediaFilesFromFolderModel" in qml, "Wallpapers.qml must filter media files from folderModel"
    assert "folderModel.isFolder(i)" in qml and 'folderModel.get(i, "fileIsDir")' in qml, (
        "Wallpapers.qml must explicitly exclude directories in _collectMediaFilesFromFolderModel"
    )
    assert 'normalizedPath.endsWith("/")' in qml, "Wallpapers.qml apply helpers must reject trailing-slash directory paths"

    # 2. Recovery from directory wallpaperPath via valid theme-meta source_path (then dark toggle back)
    with tempfile.TemporaryDirectory(prefix="alis-darkmode-meta-") as td:
        tmp = Path(td)
        env, cfg_path, gen_dir = make_env(tmp)
        bad_dir = tmp / "Templates"
        bad_dir.mkdir()
        img = tmp / "valid-wall.png"
        write_test_png(img, (40, 80, 140))
        write_base_config(cfg_path, str(bad_dir))
        (gen_dir / "theme-meta.json").write_text(
            json.dumps({"source": "image", "source_path": str(img), "seed_color": "#28508C", "mode": "dark"}),
            encoding="utf-8",
        )

        res_light = run_switchwall(env, ["--mode", "light", "--noswitch"])
        assert res_light.returncode == 0, f"light toggle recovery failed: {res_light.stderr}"
        assert_colors_mode(gen_dir, False)
        healed_cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        assert healed_cfg["background"]["wallpaperPath"] == str(img), (
            f"Expected config.json wallpaperPath healed to {img}, got {healed_cfg['background']['wallpaperPath']}"
        )

        res_dark = run_switchwall(env, ["--mode", "dark", "--noswitch"])
        assert res_dark.returncode == 0, f"dark toggle failed after recovery: {res_dark.stderr}"
        assert_colors_mode(gen_dir, True)

    # 3. Recovery when both wallpaperPath (dir) and source_path (deleted) are missing -> theme-meta seed_color fallback
    with tempfile.TemporaryDirectory(prefix="alis-darkmode-seed-") as td:
        tmp = Path(td)
        env, cfg_path, gen_dir = make_env(tmp)
        bad_dir = tmp / "Public"
        bad_dir.mkdir()
        write_base_config(cfg_path, str(bad_dir))
        (gen_dir / "theme-meta.json").write_text(
            json.dumps({"source": "image", "source_path": str(tmp / "deleted.png"), "seed_color": "#C44B5F", "mode": "dark"}),
            encoding="utf-8",
        )

        res = run_switchwall(env, ["--mode", "light", "--noswitch"])
        assert res.returncode == 0, f"seed_color fallback failed: {res.stderr}"
        assert_colors_mode(gen_dir, False)

    # 4. Recovery when theme-meta.json is absent -> color.txt fallback
    with tempfile.TemporaryDirectory(prefix="alis-darkmode-colortxt-") as td:
        tmp = Path(td)
        env, cfg_path, gen_dir = make_env(tmp)
        bad_dir = tmp / "logs"
        bad_dir.mkdir()
        write_base_config(cfg_path, str(bad_dir))
        (gen_dir / "color.txt").write_text("#336699\n", encoding="utf-8")

        res = run_switchwall(env, ["--mode", "light", "--noswitch"])
        assert res.returncode == 0, f"color.txt fallback failed: {res.stderr}"
        assert_colors_mode(gen_dir, False)

    # 5. Explicit --image <dir> without --noswitch must fail non-zero and preserve existing wallpaperPath
    with tempfile.TemporaryDirectory(prefix="alis-darkmode-reject-dir-") as td:
        tmp = Path(td)
        env, cfg_path, _gen_dir = make_env(tmp)
        img = tmp / "keep-wall.png"
        write_test_png(img)
        bad_dir = tmp / "NotAnImageDir"
        bad_dir.mkdir()
        write_base_config(cfg_path, str(img))

        res = run_switchwall(env, ["--image", str(bad_dir), "--mode", "light"])
        assert res.returncode != 0, "Expected explicit --image <dir> to exit non-zero"
        after_cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
        assert after_cfg["background"]["wallpaperPath"] == str(img), "Rejected dir write should keep previous wallpaperPath"

    print("DARKMODE_RECOVERY_PASS meta-source, seed-color, color-txt, dir-reject, and Wallpapers.qml filter verified")


if __name__ == "__main__":
    main()
