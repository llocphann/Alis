#!/usr/bin/env python3
"""Verify cross-toolchain QSB stage, shader-target, and reflection ABI parity via `qsb --dump`."""
from __future__ import annotations

import json
import re
import subprocess
import sys


def _parse_qsb_dump(qsb_bin: str, qsb_path: str) -> dict:
    proc = subprocess.run(
        [qsb_bin, "--dump", qsb_path],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        check=True,
    )
    text = proc.stdout
    stage_m = re.search(r"^Stage:\s*(.+)$", text, re.M)
    if not stage_m:
        raise ValueError(f"Could not parse Stage from qsb --dump output for {qsb_path}")
    stage = stage_m.group(1).strip()

    shaders = sorted(set(re.findall(r"^\s*Shader\s+\d+:\s*(.+)$", text, re.M)))
    if not shaders:
        raise ValueError(f"No shader variants found in qsb --dump output for {qsb_path}")

    refl_marker = "Reflection info:"
    idx = text.find(refl_marker)
    if idx < 0:
        raise ValueError(f"Reflection info JSON not found in qsb --dump output for {qsb_path}")
    json_start = text.find("{", idx)
    if json_start < 0:
        raise ValueError(f"Malformed Reflection info block in {qsb_path}")
    decoder = json.JSONDecoder()
    reflection, _ = decoder.raw_decode(text[json_start:])

    # Canonicalize lists whose ordering can vary across qsb/SPIRV-Cross builds.
    for key in ("combinedImageSamplers", "inputs", "outputs", "separateImages", "separateSamplers"):
        if isinstance(reflection.get(key), list):
            reflection[key] = sorted(
                reflection[key],
                key=lambda item: (item.get("binding", -1), item.get("location", -1), str(item.get("name", ""))),
            )
    if isinstance(reflection.get("uniformBlocks"), list):
        blocks = []
        for blk in reflection["uniformBlocks"]:
            bcopy = dict(blk)
            if isinstance(bcopy.get("members"), list):
                bcopy["members"] = sorted(
                    bcopy["members"],
                    key=lambda m: (m.get("offset", -1), str(m.get("name", ""))),
                )
            blocks.append(bcopy)
        reflection["uniformBlocks"] = sorted(
            blocks,
            key=lambda b: (b.get("binding", -1), str(b.get("blockName", ""))),
        )

    return {
        "stage": stage,
        "shaders": shaders,
        "reflection": reflection,
    }


def main() -> int:
    if len(sys.argv) != 4:
        print(f"Usage: {sys.argv[0]} <qsb-bin> <committed.qsb> <rebuilt.qsb>", file=sys.stderr)
        return 2
    qsb_bin, committed_path, rebuilt_path = sys.argv[1:4]
    committed = _parse_qsb_dump(qsb_bin, committed_path)
    rebuilt = _parse_qsb_dump(qsb_bin, rebuilt_path)

    if committed["stage"] != rebuilt["stage"]:
        raise SystemExit(
            f"QSB stage mismatch: committed={committed['stage']!r} rebuilt={rebuilt['stage']!r}"
        )
    if committed["shaders"] != rebuilt["shaders"]:
        raise SystemExit(
            f"QSB shader target mismatch:\n  committed={committed['shaders']}\n  rebuilt={rebuilt['shaders']}"
        )
    if committed["reflection"] != rebuilt["reflection"]:
        raise SystemExit(
            "QSB reflection ABI mismatch:\n"
            f"  committed={json.dumps(committed['reflection'], sort_keys=True)}\n"
            f"  rebuilt={json.dumps(rebuilt['reflection'], sort_keys=True)}"
        )

    print(
        f"PASS: QSB stage/target/reflection parity verified "
        f"({committed['stage']}, {len(committed['shaders'])} shader targets)"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
