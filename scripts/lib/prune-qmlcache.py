#!/usr/bin/env python3
"""Prune orphaned and temporary (/tmp) Qt QML/JS compilation caches (.qmlc / .jsc).

Safely inspects embedded UTF-8 and UTF-16LE `file:///` unit source URLs inside
`${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/qmlcache`. Never deletes entries
whose source path still exists on disk or cannot be unambiguously identified.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import sys
import urllib.parse

_UTF8_FILE_URL_RE = re.compile(rb"file://(/[^\x00\n\r\"'<>]{3,512})")
_UTF16_NEEDLE = "file:///".encode("utf-16-le")
_UTF16_PATH_RE = re.compile(r"file://(/[^\x00\n\r\"'<>]{3,512})")
_SOURCE_EXTS = (".qml", ".js", ".mjs")


def _extract_unit_source_paths(raw: bytes) -> list[str]:
    found: list[str] = []
    seen: set[str] = set()

    for m in _UTF8_FILE_URL_RE.finditer(raw):
        p = urllib.parse.unquote(m.group(1).decode("utf-8", "ignore"))
        if p and p not in seen:
            seen.add(p)
            found.append(p)

    idx = 0
    step = len(_UTF16_NEEDLE)
    while True:
        pos = raw.find(_UTF16_NEEDLE, idx)
        if pos < 0:
            break
        snippet = raw[pos : pos + 1024].decode("utf-16-le", "ignore")
        m16 = _UTF16_PATH_RE.match(snippet)
        if m16:
            p = urllib.parse.unquote(m16.group(1))
            if p and p not in seen:
                seen.add(p)
                found.append(p)
        idx = pos + step

    return found


def classify_cache_file(path: Path) -> tuple[str, str]:
    """Return `(classification, source_path)` where classification is one of:
    'tmp', 'orphan', 'live', 'unknown'.
    """
    try:
        raw = path.read_bytes()
    except OSError:
        return ("unknown", "")

    candidates = _extract_unit_source_paths(raw)
    if not candidates:
        return ("unknown", "")

    # Prefer concrete QML/JS source file paths; fall back to release-directory URLs
    # (Qt sometimes stores the QML directory base URL when strings are split).
    file_paths = [p for p in candidates if p.endswith(_SOURCE_EXTS)]
    check_list = file_paths if file_paths else candidates

    # If ANY referenced source path still exists outside /tmp, keep the cache file.
    for p in check_list:
        if p.startswith(("/tmp/", "/var/tmp/")):
            continue
        if Path(p).exists():
            return ("live", p)

    for p in check_list:
        if p.startswith(("/tmp/", "/var/tmp/")):
            return ("tmp", p)

    # All candidate source paths are non-/tmp and none exist on disk -> orphan.
    return ("orphan", check_list[0])


def prune_qmlcache(
    cache_dir: Path | None = None,
    *,
    dry_run: bool = False,
    only_under: Path | None = None,
) -> dict[str, int]:
    if cache_dir is None:
        xdg_cache = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache"))
        cache_dir = xdg_cache / "quickshell" / "qmlcache"

    stats = {
        "removed_files": 0,
        "removed_bytes": 0,
        "tmp_files": 0,
        "orphan_files": 0,
        "live_files": 0,
        "unknown_files": 0,
    }
    if not cache_dir.is_dir():
        return stats

    only_prefix = str(only_under.resolve()).rstrip("/") + "/" if only_under is not None else None

    for entry in cache_dir.iterdir():
        if not entry.is_file() or entry.suffix not in (".qmlc", ".jsc"):
            continue
        kind, src = classify_cache_file(entry)
        if kind == "live":
            stats["live_files"] += 1
            continue
        if kind == "unknown":
            stats["unknown_files"] += 1
            continue
        if only_prefix is not None and not src.startswith(only_prefix) and kind != "tmp":
            stats["live_files"] += 1
            continue
        try:
            size = entry.stat().st_size
            if not dry_run:
                entry.unlink(missing_ok=True)
            stats["removed_files"] += 1
            stats["removed_bytes"] += size
            if kind == "tmp":
                stats["tmp_files"] += 1
            else:
                stats["orphan_files"] += 1
        except OSError:
            continue

    return stats


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache-dir", type=Path, default=None)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args(argv)

    stats = prune_qmlcache(args.cache_dir, dry_run=args.dry_run)
    if not args.quiet:
        mb = stats["removed_bytes"] / (1024 * 1024)
        verb = "Would prune" if args.dry_run else "Pruned"
        print(
            f"{verb} {stats['removed_files']} stale QML/JS cache files "
            f"({mb:.1f} MiB: {stats['orphan_files']} orphan, {stats['tmp_files']} /tmp; "
            f"kept {stats['live_files']} live, {stats['unknown_files']} unknown)"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
