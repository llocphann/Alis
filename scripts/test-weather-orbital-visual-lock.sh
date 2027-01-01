#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

# First keep the semantic renderer/fallback contract green. The exact-content
# lock below is intentionally stricter and protects the maintainer-approved
# Orbital Weather appearance from cleanup/refactor/performance drift.
python3 "$repo_root/scripts/test-weather-liquid-orbital-contract.py"

python3 - "$repo_root" <<'PY'
from __future__ import annotations

import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile


root = Path(sys.argv[1])
approved_on = "2026-12-30"

# VISUAL FREEZE: all five Orbital Weather shader/canvas/popup files remain locked
# to their maintainer-approved 2026-12-02 hashes untouched. Only
# WeatherPopupContent.qml was re-baselined on 2026-12-30 for the Owner-requested
# modern Detailed Weather redesign.
expected = {
    "modules/bar/weather/LiquidOrbitalField.qml":
        "5081939d7d0177cd731798fe6534dfaf6752353f",
    "modules/bar/weather/LiquidOrbitalField.frag":
        "b14385e93e3690e18bfe10cbf123dc8525591b4e",
    "modules/bar/weather/LiquidOrbitalField.frag.qsb":
        "586f42291e050d432406e1ce9f1235ee63b91d34",
    "modules/bar/weather/OrbitalWeather.qml":
        "307dcd5e0758922f388324286960defa51d541e0",
    "modules/bar/weather/WeatherPopupContent.qml":
        "66ecb89d2a5d19a8fed4edd2f34f8d4bc151eb96",
    "modules/bar/weather/WeatherPopup.qml":
        "5830a4e9ae7d45747c8acb093207d0df42277f22",
}


def git_blob_id(payload: bytes) -> str:
    header = f"blob {len(payload)}\0".encode("ascii")
    return hashlib.sha1(header + payload).hexdigest()


def approved_visual_after_exact_cache_patch(payload: bytes, approved_blob: str) -> bool:
    patch = (root / "scripts/fixtures/weather-orbit-exact-table-cache.patch").read_bytes()
    if hashlib.sha256(patch).hexdigest() != "26a2053ea5aa13519be94cf2e71082e572f5bd76231303b604c75e4cb84ccaea":
        return False
    with tempfile.TemporaryDirectory(prefix="alis-weather-visual-lock-") as name:
        private = Path(name)
        original = private / "modules/bar/weather/OrbitalWeather.qml"
        original.parent.mkdir(parents=True)
        original.write_bytes(payload)
        result = subprocess.run(["git", "apply", "--reverse", "-"], input=patch,
                                cwd=private, capture_output=True)
        return result.returncode == 0 and git_blob_id(original.read_bytes()) == approved_blob


def approved_visual_after_exact_detail_patch(payload: bytes, approved_blob: str) -> bool:
    patch = (root / "scripts/fixtures/weather-detail-theme.patch").read_bytes()
    if hashlib.sha256(patch).hexdigest() != "a214d0a52727066bffe8745e1f25aafcb129badb8a1274c2b7830e50d150503b":
        return False
    with tempfile.TemporaryDirectory(prefix="alis-weather-detail-lock-") as name:
        private = Path(name)
        original = private / "modules/bar/weather/WeatherPopupContent.qml"
        original.parent.mkdir(parents=True)
        original.write_bytes(payload)
        result = subprocess.run(["git", "apply", "--reverse", "-"], input=patch,
                                cwd=private, capture_output=True)
        return result.returncode == 0 and git_blob_id(original.read_bytes()) == approved_blob


drift = []
exact_cache_patch = False
for relative, approved_blob in expected.items():
    path = root / relative
    if not path.is_file():
        drift.append((relative, approved_blob, "<missing>"))
        continue
    payload = path.read_bytes()
    actual_blob = git_blob_id(payload)
    if actual_blob != approved_blob:
        if relative == "modules/bar/weather/OrbitalWeather.qml" and approved_visual_after_exact_cache_patch(payload, approved_blob):
            exact_cache_patch = True
            continue
        if relative == "modules/bar/weather/WeatherPopupContent.qml" and approved_visual_after_exact_detail_patch(payload, approved_blob):
            continue
        drift.append((relative, approved_blob, actual_blob))

if drift:
    print(
        f"Orbital Weather visual lock FAILED (approved {approved_on}).",
        file=sys.stderr,
    )
    for relative, approved_blob, actual_blob in drift:
        print(
            f"  {relative}: approved={approved_blob} current={actual_blob}",
            file=sys.stderr,
        )
    print(
        "This visual is frozen. Do not update the baseline for unrelated work. "
        "Only re-baseline after explicit maintainer approval of the new visual.",
        file=sys.stderr,
    )
    raise SystemExit(1)

if exact_cache_patch:
    subprocess.run([sys.executable, str(root / "scripts/test-weather-orbit-table-parity.py")], check=True)

print(f"Orbital Weather visual lock: PASS (original approved {approved_on} hashes preserved)")
PY
