#!/usr/bin/env python3
"""Check syntax without treating a formatter round-trip failure as invalid QML."""
from pathlib import Path
import json
import re
import shutil
import subprocess
import sys

def check(parser, filename):
    formatted = subprocess.run([parser, filename], capture_output=True, text=True)
    if formatted.returncode == 0:
        return True

    # Qt 6.11 qmlformat cannot round-trip a valid property named `id`.
    # qmllint uses Qt's parser directly; inspect its structured diagnostics,
    # since a zero exit status alone does not guarantee a clean parse.
    parser_path = Path(shutil.which(parser) or parser).resolve()
    candidates = [
        parser_path.with_name("qmllint"),
        parser_path.with_name("qmllint6"),
        Path("/usr/lib/qt6/bin/qmllint"),
        Path("/usr/lib64/qt6/bin/qmllint"),
        Path("/usr/libexec/qt6/qmllint"),
        Path("/usr/lib/x86_64-linux-gnu/qt6/bin/qmllint"),
    ]
    for bin_name in ("qmllint6", "qmllint"):
        found = shutil.which(bin_name)
        if found:
            candidates.append(Path(found))
    for linter in dict.fromkeys(candidates):
        if not linter.is_file():
            continue
        version = subprocess.run([str(linter), "--version"], capture_output=True, text=True)
        match = re.search(r"qmllint6?\s+(\d+)\.(\d+)\.", version.stdout)
        if not match or tuple(map(int, match.groups())) < (6, 8):
            continue
        cmd = [str(linter), "--json", "-"]
        for extra_qml in (
            Path("/usr/local/lib/qt6/qml"),
            Path("/usr/local/lib64/qt6/qml"),
            Path("/usr/local/lib/x86_64-linux-gnu/qt6/qml"),
        ):
            if extra_qml.is_dir():
                cmd.extend(["-I", str(extra_qml)])
        cmd.append(filename)
        result = subprocess.run(cmd, capture_output=True, text=True)
        try:
            files = json.loads(result.stdout)["files"]
            entry = files[0] if len(files) == 1 else None
            warnings = entry.get("warnings", []) if isinstance(entry, dict) else []
            has_syntax_or_error = any(
                d.get("id") == "syntax" or d.get("type") == "error" for d in warnings
            )
            warn_level = [d for d in warnings if d.get("type") == "warning"]
            only_unresolved_imports = (
                len(warn_level) > 0 and all(d.get("id") == "import" for d in warn_level)
            )
            accepted = (
                entry is not None
                and Path(entry["filename"]).resolve() == Path(filename).resolve()
                and not has_syntax_or_error
                and (entry.get("success") is True or only_unresolved_imports)
            )
        except (ValueError, KeyError, TypeError):
            accepted = False
        if accepted:
            print(f"INFO: {filename}: Qt parser accepted; qmlformat round-trip failed", file=sys.stderr)
            return True
        break
    return False

if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: qml-syntax-check.py QMLFORMAT FILE")
    raise SystemExit(0 if check(*sys.argv[1:]) else 1)
