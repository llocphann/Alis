#!/usr/bin/env python3
"""Structured, non-destructive KDL studio helpers for Niri Settings.

Reads across config.kdl and all included config.d/*.kdl files in exact Niri
evaluation order, preserves comments, formatting, and unrecognized directives,
respects overrides in later included files (e.g. config.d/90-user-extra.kdl),
and validates every mutation via `niri validate` with atomic rollback.
"""

from __future__ import annotations

import json
import math
import os
from pathlib import Path
import re
from typing import Any, Callable


# ─── KDL String, Comment & Structural Helpers ─────────────────────────────────


_HEX_COLOR_RE = re.compile(r"^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")


def _is_valid_hex_color(value: str) -> bool:
    return bool(_HEX_COLOR_RE.match(value.strip()))


def _scan_kdl_string_at(text: str, pos: int) -> tuple[str, int] | None:
    """Scan a KDL normal string ("...") or raw string (r#*"..."#*) starting at pos."""
    n = len(text)
    if pos >= n:
        return None
    ch = text[pos]
    if ch == '"':
        i = pos + 1
        while i < n:
            c = text[i]
            if c == "\\" and i + 1 < n:
                i += 2
                continue
            if c == '"':
                return text[pos : i + 1], i + 1
            i += 1
        return None
    if ch == "r" and (pos == 0 or not (text[pos - 1].isalnum() or text[pos - 1] in "_-")):
        j = pos + 1
        hashes = 0
        while j < n and text[j] == "#":
            hashes += 1
            j += 1
        if j < n and text[j] == '"':
            end_delim = '"' + ("#" * hashes)
            k = text.find(end_delim, j + 1)
            if k != -1:
                end = k + len(end_delim)
                return text[pos:end], end
    return None


def kdl_structural_view(content: str) -> str:
    """Return a copy of KDL text where comments and string interiors are blanked
    so brace depth and top-level keyword scans cannot be fooled by strings or
    comments. Note: `/-` slashdash tokens remain visible and character indices
    match `content` 1-to-1."""
    out: list[str] = []
    i = 0
    n = len(content)
    block_depth = 0
    while i < n:
        ch = content[i]
        nxt = content[i + 1] if i + 1 < n else ""
        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                out.append("  ")
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                out.append("  ")
                i += 2
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue
        if ch == "/" and nxt == "*":
            block_depth = 1
            out.append("  ")
            i += 2
            continue
        if ch == "/" and nxt == "/":
            while i < n and content[i] != "\n":
                out.append(" ")
                i += 1
            continue
        # KDL raw string: r"...", r#"..."#, r##"..."##
        if ch == "r" and (i == 0 or not (content[i - 1].isalnum() or content[i - 1] in "_-")):
            j = i + 1
            hashes = 0
            while j < n and content[j] == "#":
                hashes += 1
                j += 1
            if j < n and content[j] == '"':
                end_delim = '"' + ("#" * hashes)
                out.append(" " * (j - i + 1))
                k = j + 1
                while k < n:
                    if content.startswith(end_delim, k):
                        out.append(" " * len(end_delim))
                        k += len(end_delim)
                        break
                    out.append("\n" if content[k] == "\n" else " ")
                    k += 1
                i = k
                continue
        if ch == '"':
            out.append(" ")
            i += 1
            while i < n:
                c = content[i]
                if c == "\\" and i + 1 < n:
                    out.append("  ")
                    i += 2
                    continue
                if c == '"':
                    out.append(" ")
                    i += 1
                    break
                out.append("\n" if c == "\n" else " ")
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def strip_kdl_comments(content: str) -> str:
    """Strip both // line comments and nested /* ... */ block comments while
    preserving string literals (including raw strings) and line breaks."""
    out: list[str] = []
    i = 0
    n = len(content)
    block_depth = 0
    while i < n:
        ch = content[i]
        nxt = content[i + 1] if i + 1 < n else ""
        if block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                out.append(" ")
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
            continue
        if ch == "/" and nxt == "*":
            block_depth = 1
            i += 2
            continue
        if ch == "/" and nxt == "/":
            while i < n and content[i] != "\n":
                i += 1
            continue
        scanned = _scan_kdl_string_at(content, i)
        if scanned is not None:
            tok, end = scanned
            out.append(tok)
            i = end
            continue
        out.append(ch)
        i += 1
    return "".join(out)


# Backwards-compatible alias
strip_kdl_line_comments = strip_kdl_comments


def brace_depth_before(structure: str, pos: int) -> int:
    depth = 0
    for ch in structure[:pos]:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
    return depth


def decode_kdl_string(token: str) -> str:
    """Decode a KDL string token (normal \"...\" or raw r#\"...\"#)."""
    s = token.strip()
    m_raw = re.match(r'^r(#*)"(.*)"\1$', s, re.DOTALL)
    if m_raw:
        return m_raw.group(2)
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        inner = s[1:-1]
        out: list[str] = []
        i = 0
        while i < len(inner):
            if inner[i] == "\\" and i + 1 < len(inner):
                nxt = inner[i + 1]
                mapping = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\", "/": "/"}
                out.append(mapping.get(nxt, nxt))
                i += 2
            else:
                out.append(inner[i])
                i += 1
        return "".join(out)
    return s


def encode_kdl_string(value: str, prefer_raw_regex: bool = False) -> str:
    """Encode a Python string into valid KDL string syntax."""
    s = str(value)
    if prefer_raw_regex and ("\\" in s or '"' in s) and "\n" not in s and "\r" not in s:
        hashes = "#"
        while f'"{hashes}' in s:
            hashes += "#"
        return f'r{hashes}"{s}"{hashes}'
    escaped = (
        s.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
    )
    return f'"{escaped}"'


def _parse_include_target(line: str) -> str | None:
    """Parse `include [optional=true|false] <kdl-string> [optional=true|false]`."""
    s = line.strip().rstrip(";").strip()
    if not s.startswith("include"):
        return None
    pos = len("include")
    if pos >= len(s) or s[pos] not in " \t":
        return None
    target: str | None = None
    n = len(s)
    while pos < n:
        while pos < n and s[pos] in " \t":
            pos += 1
        if pos >= n:
            break
        scanned = _scan_kdl_string_at(s, pos)
        if scanned is not None:
            tok, end = scanned
            if target is not None:
                return None
            target = decode_kdl_string(tok)
            pos = end
            continue
        m_prop = re.match(r"optional\s*=\s*(?:true|false)(?=[ \t]|$)", s[pos:])
        if m_prop:
            pos += m_prop.end()
            continue
        return None
    return target


def _parse_block_out_from(line: str) -> tuple[str, str] | None:
    """Parse `block-out-from "<target>" [kind="<kind>"]` regardless of property order."""
    s = line.strip().rstrip(";").strip()
    if not s.startswith("block-out-from"):
        return None
    pos = len("block-out-from")
    if pos >= len(s) or s[pos] not in " \t":
        return None
    target: str | None = None
    kind = ""
    n = len(s)
    while pos < n:
        while pos < n and s[pos] in " \t":
            pos += 1
        if pos >= n:
            break
        scanned = _scan_kdl_string_at(s, pos)
        if scanned is not None:
            tok, end = scanned
            if target is not None:
                return None
            target = decode_kdl_string(tok)
            pos = end
            continue
        m_key = re.match(r"([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*", s[pos:])
        if m_key:
            key = m_key.group(1)
            val_pos = pos + m_key.end()
            val_scan = _scan_kdl_string_at(s, val_pos)
            if val_scan is not None:
                tok, end = val_scan
                val = decode_kdl_string(tok)
                pos = end
            else:
                end = val_pos
                while end < n and s[end] not in " \t":
                    end += 1
                val = s[val_pos:end]
                pos = end
            if key == "kind":
                kind = val
            continue
        return None
    if target is None:
        return None
    return target, kind


def _match_keyword_string_arg(line: str, keyword: str) -> str | None:
    """If `line` (stripped, no comments) is `<keyword> <kdl-string>[;]`, return decoded string."""
    s = line.strip().rstrip(";").strip()
    if not s.startswith(keyword):
        return None
    rest_pos = len(keyword)
    if rest_pos >= len(s) or s[rest_pos] not in " \t":
        return None
    while rest_pos < len(s) and s[rest_pos] in " \t":
        rest_pos += 1
    scanned = _scan_kdl_string_at(s, rest_pos)
    if scanned is None:
        return None
    tok, end = scanned
    if s[end:].strip():
        return None
    return decode_kdl_string(tok)


def _find_keyword_string_in_text(cleaned: str, keyword: str) -> list[str]:
    """Return all decoded string values for lines `<keyword> <kdl-string>` inside `cleaned`."""
    results: list[str] = []
    for raw_ln in cleaned.splitlines():
        val = _match_keyword_string_arg(raw_ln, keyword)
        if val is not None:
            results.append(val)
    return results


def _parse_kv_tokens(text: str) -> list[tuple[str, str]]:
    """Parse key=value pairs from a match/exclude or floating-position line using proper KDL string scanning."""
    pairs: list[tuple[str, str]] = []
    i = 0
    n = len(text)
    key_re = re.compile(r"([A-Za-z_][A-Za-z0-9_-]*)\s*=\s*")
    while i < n:
        while i < n and text[i] in " \t;":
            i += 1
        if i >= n:
            break
        m = key_re.match(text, i)
        if not m:
            # Skip unrecognized token
            while i < n and text[i] not in " \t;":
                i += 1
            continue
        key = m.group(1)
        val_pos = m.end()
        scanned = _scan_kdl_string_at(text, val_pos)
        if scanned is not None:
            tok, end = scanned
            pairs.append((key, decode_kdl_string(tok)))
            i = end
        else:
            end = val_pos
            while end < n and text[end] not in " \t;":
                end += 1
            raw_val = text[val_pos:end]
            if raw_val:
                pairs.append((key, raw_val))
            i = end
    return pairs


def _parse_int_arg(raw: Any, label: str) -> tuple[int | None, str | None]:
    try:
        return int(raw), None
    except (TypeError, ValueError):
        return None, f"Invalid integer for {label}: {raw}"


def _parse_float_arg(raw: Any, label: str) -> tuple[float | None, str | None]:
    try:
        val = float(raw)
        if not math.isfinite(val):
            return None, f"Invalid number for {label}: {raw}"
        return val, None
    except (TypeError, ValueError):
        return None, f"Invalid number for {label}: {raw}"


def _format_kdl_float(val: float) -> str:
    """Format a float for Niri KDL where an explicit decimal point is required (e.g. 0.0, 1.0)."""
    text = f"{float(val):.6f}".rstrip("0")
    if text.endswith("."):
        text += "0"
    if text == "-0.0":
        text = "0.0"
    return text


def _resolve_safe_config_file(config_dir: Path, rel_path: str) -> Path | None:
    """Resolve rel_path strictly inside config_dir (no path traversal)."""
    if not rel_path or Path(rel_path).is_absolute():
        return None
    root = config_dir.resolve()
    candidate = (config_dir / rel_path).resolve()
    try:
        candidate.relative_to(root)
    except ValueError:
        return None
    return candidate


def iter_included_config_files(config_dir: Path) -> list[tuple[str, Path]]:
    """Return ordered list of (rel_path, abs_path) following config.kdl includes."""
    root_file = config_dir / "config.kdl"
    if not root_file.exists():
        return []
    ordered: list[tuple[str, Path]] = []
    seen: set[Path] = set()

    def walk(path: Path) -> None:
        resolved = path.resolve()
        if resolved in seen or not resolved.exists():
            return
        seen.add(resolved)
        try:
            rel = str(resolved.relative_to(config_dir.resolve()))
        except ValueError:
            rel = path.name
        ordered.append((rel, resolved))
        try:
            text = resolved.read_text(encoding="utf-8", errors="replace")
        except Exception:
            return
        cleaned = strip_kdl_comments(text)
        for ln in cleaned.splitlines():
            inc_rel = _parse_include_target(ln)
            if not inc_rel:
                continue
            inc_path = (resolved.parent / inc_rel).resolve()
            try:
                inc_path.relative_to(config_dir.resolve())
            except ValueError:
                continue
            walk(inc_path)

    walk(root_file)
    return ordered


def _preferred_user_extra_file(config_dir: Path) -> Path:
    """Return config.d/90-user-extra.kdl when included by config.kdl, else config.kdl."""
    root_cfg = config_dir / "config.kdl"
    extra = config_dir / "config.d" / "90-user-extra.kdl"
    if root_cfg.exists():
        try:
            txt = strip_kdl_comments(root_cfg.read_text(encoding="utf-8", errors="replace"))
            for ln in txt.splitlines():
                if _parse_include_target(ln) == "config.d/90-user-extra.kdl":
                    extra.parent.mkdir(parents=True, exist_ok=True)
                    if not extra.exists():
                        extra.write_text("// User overrides\n", encoding="utf-8")
                    return extra
        except Exception:
            pass
    return root_cfg


def _iter_named_blocks(content: str, block_name: str, include_slashdashed: bool = True):
    """Yield dicts describing top-level `<block_name> { ... }` (and optional `/-<block_name> { ... }`) blocks."""
    structure = kdl_structural_view(content)
    prefix = r"(?:/-[ \t]*)?" if include_slashdashed else ""
    pat = re.compile(rf"^[ \t]*({prefix}){re.escape(block_name)}[ \t]*\{{", re.MULTILINE)
    idx = 0
    for m in pat.finditer(structure):
        if brace_depth_before(structure, m.start()) != 0:
            continue
        inner_start = m.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1
        if depth != 0:
            continue
        enabled = not bool(m.group(1).strip().startswith("/-"))
        yield {
            "index": idx,
            "start": m.start(),
            "inner_start": inner_start,
            "inner_end": i - 1,
            "end": i,
            "enabled": enabled,
            "inner": content[inner_start : i - 1],
            "raw": content[m.start() : i],
        }
        idx += 1


def _find_child_blocks_in_inner(inner: str, child_name: str) -> list[dict[str, Any]]:
    """Find all depth-0 `<child_name> { ... }` blocks strictly inside `inner`."""
    structure = kdl_structural_view(inner)
    pat = re.compile(rf"^([ \t]*){re.escape(child_name)}[ \t]*\{{", re.MULTILINE)
    blocks: list[dict[str, Any]] = []
    for m in pat.finditer(structure):
        if brace_depth_before(structure, m.start()) != 0:
            continue
        inner_start = m.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1
        if depth != 0:
            continue
        blocks.append(
            {
                "start": m.start(),
                "inner_start": inner_start,
                "inner_end": i - 1,
                "end": i,
                "indent": m.group(1) or "    ",
                "inner": inner[inner_start : i - 1],
            }
        )
    return blocks


def _preceding_comment_span(content: str, block_start: int) -> tuple[int, int, str] | None:
    """Return (line_start, line_end_excl_newline, comment_text) for an immediately
    preceding non-decorative // comment line, or None."""
    before = content[:block_start]
    if not before.endswith("\n"):
        # Only whitespace on the line before block_start? Check previous line.
        last_nl = before.rfind("\n")
        if last_nl == -1 or before[last_nl + 1 :].strip():
            return None
        before = before[: last_nl + 1]
    prev_end = len(before) - 1  # index of '\n'
    prev_start = before.rfind("\n", 0, prev_end) + 1
    line = content[prev_start:prev_end]
    stripped = line.strip()
    if stripped.startswith("//"):
        c = stripped.lstrip("/").strip()
        if c and not set(c) <= set("─═-=*# "):
            return prev_start, prev_end, c
    return None


def _preceding_comment(content: str, block_start: int) -> str:
    span = _preceding_comment_span(content, block_start)
    return span[2] if span else ""


def _write_multi_validated(host_mod, edits: list[tuple[Path, str]]) -> int:
    """Atomically write multiple KDL files, validate with `niri validate`, and
    roll back ALL files if validation fails."""
    if not edits:
        print(json.dumps({"success": True}))
        return 0
    if len(edits) == 1:
        return host_mod._write_validated(edits[0][0], edits[0][1])

    backups: list[tuple[Path, str | None]] = []
    for path, _ in edits:
        backups.append((path, path.read_text(encoding="utf-8") if path.exists() else None))
    try:
        for path, new_content in edits:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(new_content, encoding="utf-8")
        valid, err = host_mod._validate_config()
        if not valid:
            for path, old_content in backups:
                if old_content is not None:
                    path.write_text(old_content, encoding="utf-8")
                else:
                    path.unlink(missing_ok=True)
            print(json.dumps({"success": False, "error": f"Validation failed: {err}"}))
            return 1
    except Exception as exc:
        for path, old_content in backups:
            try:
                if old_content is not None:
                    path.write_text(old_content, encoding="utf-8")
                else:
                    path.unlink(missing_ok=True)
            except Exception:
                pass
        print(json.dumps({"success": False, "error": str(exc)}))
        return 1

    try:
        default_niri_dir = (Path.home() / ".config" / "niri").resolve()
        if (
            os.environ.get("NIRI_SOCKET")
            and not os.environ.get("ALIS_NIRI_SKIP_RELOAD")
            and any(p.resolve().is_relative_to(default_niri_dir) for p, _ in edits)
        ):
            host_mod.run_niri("action", "load-config-file")
    except Exception:
        pass

    print(json.dumps({"success": True, "file": str(edits[-1][0])}))
    return 0


# ─── Scoped Block Mutation Helpers ────────────────────────────────────────────


def _ensure_top_level_block(content: str, section: str) -> str:
    if list(_iter_named_blocks(content, section, include_slashdashed=False)):
        return content
    structure = kdl_structural_view(content)
    m_inc = re.search(r"^[ \t]*include[ \t]+", structure, re.MULTILINE)
    block = f"{section} {{\n}}\n\n"
    if m_inc and brace_depth_before(structure, m_inc.start()) == 0:
        return content[: m_inc.start()] + block + content[m_inc.start() :]
    return (content.rstrip() + "\n\n" + block.rstrip() + "\n") if content.strip() else block


def _ensure_child_block(content: str, parent_section: str, child_name: str) -> str:
    content = _ensure_top_level_block(content, parent_section)
    parents = list(_iter_named_blocks(content, parent_section, include_slashdashed=False))
    if not parents:
        return content
    parent = parents[-1]
    if _find_child_blocks_in_inner(parent["inner"], child_name):
        return content
    new_p_inner = parent["inner"].rstrip() + f"\n    {child_name} {{\n    }}\n"
    return content[: parent["inner_start"]] + new_p_inner + content[parent["inner_end"] :]


def _set_prop_in_inner(inner: str, prop: str, rendered_val: str, indent: str = "    ") -> str:
    """Set `<prop> <rendered_val>` inside a block interior without touching comments or nested blocks."""
    structure = kdl_structural_view(inner)
    pat = re.compile(rf"^([ \t]*){re.escape(prop)}(?=[ \t;]|$)[^\n]*", re.MULTILINE)
    matches = [m for m in pat.finditer(structure) if brace_depth_before(structure, m.start()) == 0]
    if matches:
        m = matches[-1]
        line_indent = m.group(1) or indent
        return inner[: m.start()] + f"{line_indent}{prop} {rendered_val}" + inner[m.end() :]

    # If single-line block like ` off; `, expand cleanly to multi-line so we never break braces
    if "\n" not in inner:
        existing = inner.strip()
        if existing:
            return f"\n{indent}{existing}\n{indent}{prop} {rendered_val}\n"
        return f"\n{indent}{prop} {rendered_val}\n"
    return inner.rstrip() + f"\n{indent}{prop} {rendered_val}\n"


def _remove_prop_in_inner(inner: str, prop: str) -> str:
    """Remove all depth-0 active `<prop>` directives from a block interior."""
    structure = kdl_structural_view(inner)
    pat = re.compile(rf"^[ \t]*{re.escape(prop)}(?=[ \t;]|$)[^\n]*\n?", re.MULTILINE)
    matches = [m for m in pat.finditer(structure) if brace_depth_before(structure, m.start()) == 0]
    if not matches:
        return inner
    updated = inner
    for m in reversed(matches):
        updated = updated[: m.start()] + updated[m.end() :]
    return updated


def _toggle_flag_in_inner(inner: str, flag: str, enable: bool, indent: str = "    ") -> str:
    """Toggle a standalone flag (like `off`, `skip-at-startup`, `hide-when-single-tab`)
    strictly at depth 0 inside a block interior."""
    structure = kdl_structural_view(inner)
    active_pat = re.compile(rf"^[ \t]*{re.escape(flag)}[ \t]*;?[ \t]*$", re.MULTILINE)
    active_matches = [m for m in active_pat.finditer(structure) if brace_depth_before(structure, m.start()) == 0]

    # Also catch inline single-line `{ off; }` or `{ off }`
    inline_active = None
    if not active_matches and "\n" not in inner:
        m_inline = re.search(rf"(?<![A-Za-z0-9_-]){re.escape(flag)}(?![A-Za-z0-9_-])[ \t]*;?", structure)
        if m_inline and brace_depth_before(structure, m_inline.start()) == 0:
            inline_active = m_inline

    if enable:
        if active_matches or inline_active is not None:
            return inner
        commented = re.search(rf"^([ \t]*)//[ \t]*{re.escape(flag)}[ \t]*;?[ \t]*$", inner, re.MULTILINE)
        if commented:
            return inner[: commented.start()] + f"{commented.group(1)}{flag}" + inner[commented.end() :]
        if "\n" not in inner:
            existing = inner.strip()
            return f"\n{indent}{existing}\n{indent}{flag}\n" if existing else f"\n{indent}{flag}\n"
        return inner.rstrip() + f"\n{indent}{flag}\n"

    # Disable: remove all active occurrences
    if inline_active is not None:
        return inner[: inline_active.start()] + inner[inline_active.end() :]
    if not active_matches:
        return inner
    updated = inner
    for m in reversed(active_matches):
        end = m.end()
        if end < len(updated) and updated[end] == "\n":
            end += 1
        updated = updated[: m.start()] + updated[end:]
    return updated


def _mutate_scoped_block(
    content: str,
    parent_section: str,
    mutator: Callable[[str, str], str],
    child_name: str | None = None,
    ensure: bool = True,
    all_occurrences: bool = False,
) -> str:
    """Apply `mutator(inner, indent)` strictly inside top-level `parent_section`
    (or its depth-0 `child_name` subsection). Never leaks into window-rule/layer-rule."""
    if ensure:
        content = (
            _ensure_child_block(content, parent_section, child_name)
            if child_name
            else _ensure_top_level_block(content, parent_section)
        )
    parents = list(_iter_named_blocks(content, parent_section, include_slashdashed=False))
    if not parents:
        return content
    targets = list(reversed(parents)) if all_occurrences else [parents[-1]]
    updated = content
    for parent in targets:
        p_inner = updated[parent["inner_start"] : parent["inner_end"]]
        if child_name is None:
            new_p_inner = mutator(p_inner, "    ")
        else:
            children = _find_child_blocks_in_inner(p_inner, child_name)
            if not children:
                continue
            child_targets = list(reversed(children)) if all_occurrences else [children[-1]]
            new_p_inner = p_inner
            for ch in child_targets:
                sub_inner = new_p_inner[ch["inner_start"] : ch["inner_end"]]
                new_sub = mutator(sub_inner, ch["indent"] + "    ")
                new_p_inner = new_p_inner[: ch["inner_start"]] + new_sub + new_p_inner[ch["inner_end"] :]
        updated = updated[: parent["inner_start"]] + new_p_inner + updated[parent["inner_end"] :]
    return updated


def _replace_subsection_body(content: str, parent_section: str, sub_name: str, new_body_lines: list[str]) -> str:
    content = _ensure_top_level_block(content, parent_section)
    parents = list(_iter_named_blocks(content, parent_section, include_slashdashed=False))
    if not parents:
        return content
    parent = parents[-1]
    p_inner = parent["inner"]
    children = _find_child_blocks_in_inner(p_inner, sub_name)
    indent = children[-1]["indent"] if children else "    "
    if new_body_lines:
        rendered = f"{indent}{sub_name} {{\n" + "\n".join(f"{indent}    {ln}" for ln in new_body_lines) + f"\n{indent}}}"
    else:
        rendered = f"{indent}{sub_name} {{}}"
    if children:
        ch = children[-1]
        new_p_inner = p_inner[: ch["start"]] + rendered + p_inner[ch["end"] :]
    else:
        new_p_inner = p_inner.rstrip() + "\n\n" + rendered + "\n"
    return content[: parent["inner_start"]] + new_p_inner + content[parent["inner_end"] :]


def _toggle_top_level_flag(content: str, flag: str, enable: bool) -> str:
    structure = kdl_structural_view(content)
    pat = re.compile(rf"^[ \t]*{re.escape(flag)}[ \t]*;?[ \t]*$", re.MULTILINE)
    matches = [m for m in pat.finditer(structure) if brace_depth_before(structure, m.start()) == 0]
    if enable:
        if matches:
            return content
        commented = re.search(rf"^([ \t]*)//[ \t]*{re.escape(flag)}[ \t]*;?[ \t]*$", content, re.MULTILINE)
        if commented:
            return content[: commented.start()] + f"{commented.group(1)}{flag}" + content[commented.end() :]
        m_inc = re.search(r"^[ \t]*include[ \t]+", structure, re.MULTILINE)
        if m_inc and brace_depth_before(structure, m_inc.start()) == 0:
            return content[: m_inc.start()] + f"{flag}\n\n" + content[m_inc.start() :]
        return content.rstrip() + f"\n\n{flag}\n"
    else:
        if not matches:
            return content
        updated = content
        for m in reversed(matches):
            line_start = updated.rfind("\n", 0, m.start()) + 1
            indent = re.match(r"^[ \t]*", updated[line_start:]).group(0)
            updated = updated[: m.start()] + f"{indent}// {flag}" + updated[m.end() :]
        return updated


def _has_active_top_level_flag(content: str, flag: str) -> bool:
    structure = kdl_structural_view(content)
    pat = re.compile(rf"^[ \t]*{re.escape(flag)}[ \t]*;?[ \t]*$", re.MULTILINE)
    return any(brace_depth_before(structure, m.start()) == 0 for m in pat.finditer(structure))


def _has_active_child_prop(content: str, parent_section: str, child_name: str | None, prop: str | None = None) -> bool:
    for blk in _iter_named_blocks(content, parent_section, include_slashdashed=False):
        if child_name is None:
            if prop is None:
                return True
            s = kdl_structural_view(blk["inner"])
            if any(
                brace_depth_before(s, m.start()) == 0
                for m in re.finditer(rf"^[ \t]*{re.escape(prop)}(?=[ \t;]|$)", s, re.MULTILINE)
            ):
                return True
        else:
            for ch in _find_child_blocks_in_inner(blk["inner"], child_name):
                if prop is None:
                    return True
                s = kdl_structural_view(ch["inner"])
                if any(
                    brace_depth_before(s, m.start()) == 0
                    for m in re.finditer(rf"(?<![A-Za-z0-9_-]){re.escape(prop)}(?![A-Za-z0-9_-])", s)
                ):
                    return True
    return False


def _find_last_file_with(config_dir: Path, predicate: Callable[[str], bool]) -> Path | None:
    """Return the last included file (in Niri evaluation order) satisfying `predicate`."""
    found: Path | None = None
    for _, path in iter_included_config_files(config_dir):
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        if predicate(text):
            found = path
    return found


# ─── Named Workspaces ─────────────────────────────────────────────────────────


def _iter_block_statements(cleaned_inner: str) -> list[str]:
    """Split a KDL block interior into top-level statements by newline or `;` outside `{}` and strings."""
    struct = kdl_structural_view(cleaned_inner)
    stmts: list[str] = []
    depth = 0
    start = 0
    n = len(cleaned_inner)
    for pos in range(n):
        sc = struct[pos]
        if sc == "{":
            depth += 1
        elif sc == "}":
            depth = max(0, depth - 1)
        elif depth == 0 and sc in ("\n", ";"):
            part = cleaned_inner[start:pos].strip()
            if part:
                stmts.append(part)
            start = pos + 1
    if depth == 0 and start < n:
        part = cleaned_inner[start:n].strip()
        if part:
            stmts.append(part)
    return stmts


def _iter_workspace_decls(content: str):
    """Yield top-level `workspace "name"` or `workspace "name" { ... }` spans."""
    structure = kdl_structural_view(content)
    pat = re.compile(r"^[ \t]*workspace(?=[ \t])", re.MULTILINE)
    idx = 0
    for m in pat.finditer(structure):
        if brace_depth_before(structure, m.start()) != 0:
            continue
        pos = m.end()
        while pos < len(content) and content[pos] in " \t":
            pos += 1
        scanned = _scan_kdl_string_at(content, pos)
        if scanned is None:
            continue
        name_tok, after_name_pos = scanned
        name = decode_kdl_string(name_tok)
        line_end = content.find("\n", after_name_pos)
        if line_end == -1:
            line_end = len(content)
        tail_struct = structure[after_name_pos:line_end]
        brace_off = tail_struct.find("{")
        open_on_outputs: list[str] = []
        has_block = False
        extra_lines: list[str] = []
        if brace_off != -1:
            has_block = True
            inner_start = after_name_pos + brace_off + 1
            depth = 1
            i = inner_start
            while i < len(structure) and depth > 0:
                if structure[i] == "{":
                    depth += 1
                elif structure[i] == "}":
                    depth -= 1
                i += 1
            if depth != 0:
                continue
            block_end = i
            inner = content[inner_start : i - 1]
            cleaned_inner = strip_kdl_comments(inner)
            for stmt in _iter_block_statements(cleaned_inner):
                stmt_struct = kdl_structural_view(stmt)
                if "{" in stmt_struct:
                    extra_lines.append("\n".join(ln.rstrip() for ln in stmt.splitlines()))
                    continue
                out_val = _match_keyword_string_arg(stmt, "open-on-output")
                if out_val is not None:
                    if out_val not in open_on_outputs:
                        open_on_outputs.append(out_val)
                    if len(open_on_outputs) > 1:
                        fallback_line = f"open-on-output {encode_kdl_string(out_val)}"
                        if fallback_line not in extra_lines:
                            extra_lines.append(fallback_line)
                else:
                    extra_lines.append(stmt)
        else:
            block_end = line_end
        open_on_output = open_on_outputs[0] if open_on_outputs else ""
        yield {
            "index": idx,
            "start": m.start(),
            "end": block_end,
            "name": name,
            "open_on_output": open_on_output,
            "open_on_outputs": open_on_outputs,
            "has_block": has_block,
            "extra_lines": extra_lines,
        }
        idx += 1


def _render_workspace_decl(name: str, open_on_output: str = "", extra_lines: list[str] | None = None) -> str:
    extra = [str(ln).rstrip() for ln in (extra_lines or []) if str(ln).strip()]
    out = str(open_on_output or "").strip()
    seen_outputs: set[str] = {out} if out else set()
    deduped_extra: list[str] = []
    for block in extra:
        stripped_block = block.strip()
        extra_out = _match_keyword_string_arg(stripped_block, "open-on-output") if "\n" not in stripped_block else None
        if extra_out is not None:
            if extra_out in seen_outputs:
                continue
            seen_outputs.add(extra_out)
        deduped_extra.append(block)
    if out or deduped_extra:
        lines = [f"workspace {encode_kdl_string(name)} {{"]
        if out:
            lines.append(f"    open-on-output {encode_kdl_string(out)}")
        for block in deduped_extra:
            for sub in block.splitlines():
                lines.append(f"    {sub.strip()}" if not sub.startswith("    ") else sub)
        lines.append("}")
        return "\n".join(lines)
    return f"workspace {encode_kdl_string(name)}"


# ─── Window Rules (Global & Per-App) ──────────────────────────────────────────


def _is_global_rule_inner(inner: str) -> bool:
    cleaned = strip_kdl_comments(inner)
    return not bool(re.search(r"^\s*(?:match|exclude)\b", cleaned, re.MULTILINE))


def _is_inactive_only_rule_inner(inner: str) -> bool:
    cleaned = strip_kdl_comments(inner)
    has_inactive = bool(re.search(r"^\s*match\s+is-active\s*=\s*false\s*;?\s*$", cleaned, re.MULTILINE))
    has_other = bool(re.search(r"^\s*(?:match\s+(?!is-active\s*=\s*false)|exclude\b)", cleaned, re.MULTILINE))
    return has_inactive and not has_other


def _parse_window_rule_inner(inner: str) -> dict[str, Any]:
    """Parse a window-rule block interior into structured fields + preserved extra_lines."""
    matches: list[dict[str, Any]] = []
    excludes: list[dict[str, Any]] = []
    props: dict[str, Any] = {
        "open_on_workspace": "",
        "open_on_output": "",
        "open_on_outputs": [],
        "open_floating": "unset",
        "open_maximized": "unset",
        "open_maximized_to_edges": "unset",
        "open_fullscreen": "unset",
        "open_focused": "unset",
        "opacity": "",
        "geometry_corner_radius": "",
        "clip_to_geometry": "unset",
        "draw_border_with_background": "unset",
        "block_out_from": "",
        "block_out_from_kind": "",
        "variable_refresh_rate": "unset",
        "default_column_width_mode": "unset",
        "default_column_width_value": 0.5,
        "default_window_height_mode": "unset",
        "default_window_height_value": 0.5,
        "floating_pos_enabled": False,
        "floating_pos_x": 0,
        "floating_pos_y": 0,
        "floating_pos_relative_to": "top-left",
        "focus_ring_off": False,
        "border_off": False,
        "shadow_off": False,
    }
    extra_lines: list[str] = []

    cleaned = strip_kdl_comments(inner)
    for raw_ln in _iter_block_statements(cleaned):
        stmt_struct = kdl_structural_view(raw_ln)
        if "{" in stmt_struct:
            norm = re.sub(r"\s+", " ", raw_ln).strip()
            if re.match(r"^focus-ring\s*\{\s*off;?\s*\}$", norm):
                props["focus_ring_off"] = True
            elif re.match(r"^border\s*\{\s*off;?\s*\}$", norm):
                props["border_off"] = True
            elif re.match(r"^shadow\s*\{\s*off;?\s*\}$", norm):
                props["shadow_off"] = True
            elif norm.startswith("default-column-width"):
                _parse_size_block(norm, props, "default_column_width")
            elif norm.startswith("default-window-height"):
                _parse_size_block(norm, props, "default_window_height")
            else:
                extra_lines.append("\n".join(sub.strip() for sub in raw_ln.splitlines()))
            continue

        ln = raw_ln.rstrip(";").strip()

        if re.match(r"^match\b", ln):
            kv = dict(_parse_kv_tokens(ln[5:]))
            if kv:
                matches.append(kv)
            else:
                extra_lines.append(raw_ln)
            continue
        if re.match(r"^exclude\b", ln):
            kv = dict(_parse_kv_tokens(ln[7:]))
            if kv:
                excludes.append(kv)
            else:
                extra_lines.append(raw_ln)
            continue

        bof_parsed = _parse_block_out_from(ln)
        if bof_parsed is not None:
            props["block_out_from"], props["block_out_from_kind"] = bof_parsed
            continue

        out_val = _match_keyword_string_arg(ln, "open-on-output")
        if out_val is not None:
            if out_val not in props["open_on_outputs"]:
                props["open_on_outputs"].append(out_val)
            if not props["open_on_output"]:
                props["open_on_output"] = out_val
            else:
                fallback_line = f"open-on-output {encode_kdl_string(out_val)}"
                if fallback_line not in extra_lines:
                    extra_lines.append(fallback_line)
            continue

        ws_val = _match_keyword_string_arg(ln, "open-on-workspace")
        if ws_val is not None:
            props["open_on_workspace"] = ws_val
            continue

        vrr_str = _match_keyword_string_arg(ln, "variable-refresh-rate")
        if vrr_str == "fullscreen-only":
            props["variable_refresh_rate"] = "fullscreen-only"
            continue
        if ln == "variable-refresh-rate":
            props["variable_refresh_rate"] = "true"
            continue

        m_bool = re.match(
            r"^(open-floating|open-maximized|open-maximized-to-edges|open-fullscreen|open-focused|clip-to-geometry|draw-border-with-background|variable-refresh-rate)\s+(true|false)$",
            ln,
        )
        if m_bool:
            props[m_bool.group(1).replace("-", "_")] = m_bool.group(2)
            continue

        m_op = re.match(r"^opacity\s+([0-9.]+)$", ln)
        if m_op:
            props["opacity"] = m_op.group(1)
            continue

        m_rad = re.match(r"^geometry-corner-radius\s+([0-9.]+)$", ln)
        if m_rad:
            props["geometry_corner_radius"] = m_rad.group(1)
            continue

        if ln.startswith("default-column-width"):
            _parse_size_block(ln, props, "default_column_width")
            continue

        if ln.startswith("default-window-height"):
            _parse_size_block(ln, props, "default_window_height")
            continue

        if ln.startswith("default-floating-position"):
            kv = dict(_parse_kv_tokens(ln[len("default-floating-position") :]))
            props["floating_pos_enabled"] = True
            try:
                props["floating_pos_x"] = int(float(kv.get("x", 0)))
            except ValueError:
                props["floating_pos_x"] = 0
            try:
                props["floating_pos_y"] = int(float(kv.get("y", 0)))
            except ValueError:
                props["floating_pos_y"] = 0
            props["floating_pos_relative_to"] = kv.get("relative-to", "top-left")
            continue

        norm = re.sub(r"\s+", " ", ln)
        if re.match(r"^focus-ring\s*\{\s*off;?\s*\}$", norm):
            props["focus_ring_off"] = True
            continue
        if re.match(r"^border\s*\{\s*off;?\s*\}$", norm):
            props["border_off"] = True
            continue
        if re.match(r"^shadow\s*\{\s*off;?\s*\}$", norm):
            props["shadow_off"] = True
            continue

        extra_lines.append(raw_ln)

    return {
        "matches": matches,
        "excludes": excludes,
        "props": props,
        "extra_lines": extra_lines,
    }


def _parse_size_block(text: str, props: dict[str, Any], prefix: str) -> None:
    m_inner = re.search(r"\{(.*)\}", text, re.DOTALL)
    if not m_inner:
        return
    body = m_inner.group(1).strip().rstrip(";").strip()
    if not body:
        props[f"{prefix}_mode"] = "auto"
        props[f"{prefix}_value"] = 0
        return
    m_p = re.match(r"^proportion\s+([0-9.]+)$", body)
    if m_p:
        props[f"{prefix}_mode"] = "proportion"
        props[f"{prefix}_value"] = float(m_p.group(1))
        return
    m_f = re.match(r"^fixed\s+(\d+)$", body)
    if m_f:
        props[f"{prefix}_mode"] = "fixed"
        props[f"{prefix}_value"] = int(m_f.group(1))
        return


def _render_match_clause(keyword: str, clause: dict[str, Any]) -> str:
    parts = [keyword]
    ordered_keys = (
        "app-id",
        "title",
        "namespace",
        "is-active",
        "is-floating",
        "is-focused",
        "is-urgent",
        "is-window-cast-target",
        "at-startup",
    )
    for key in ordered_keys:
        if key not in clause:
            continue
        val = clause[key]
        if val is None or str(val) == "":
            continue
        if key in ("app-id", "title", "namespace"):
            parts.append(f"{key}={encode_kdl_string(str(val), prefer_raw_regex=True)}")
        else:
            parts.append(f"{key}={str(val).lower()}")
    for key, val in clause.items():
        if key in ordered_keys:
            continue
        if val is None or str(val) == "":
            continue
        if str(val).lower() in ("true", "false"):
            parts.append(f"{key}={str(val).lower()}")
        else:
            parts.append(f"{key}={encode_kdl_string(str(val))}")
    return " ".join(parts) if len(parts) > 1 else ""


def _render_window_rule_block(payload: dict[str, Any], enabled: bool = True) -> tuple[str | None, str | None]:
    prefix = "window-rule {" if enabled else "/-window-rule {"
    lines = [prefix]
    match_count = 0
    for clause in payload.get("matches") or []:
        if isinstance(clause, dict):
            rendered = _render_match_clause("match", clause)
            if rendered:
                lines.append(f"    {rendered}")
                match_count += 1
    exclude_count = 0
    for clause in payload.get("excludes") or []:
        if isinstance(clause, dict):
            rendered = _render_match_clause("exclude", clause)
            if rendered:
                lines.append(f"    {rendered}")
                exclude_count += 1

    if match_count == 0 and exclude_count == 0:
        return None, "App window rule must include at least one match or exclude condition"

    props = payload.get("props") or {}
    if props.get("open_on_workspace"):
        lines.append(f"    open-on-workspace {encode_kdl_string(str(props['open_on_workspace']))}")
    primary_out = str(props.get("open_on_output", "") or "").strip()
    if primary_out:
        lines.append(f"    open-on-output {encode_kdl_string(primary_out)}")
    for key in (
        "open_floating",
        "open_maximized",
        "open_maximized_to_edges",
        "open_fullscreen",
        "open_focused",
        "clip_to_geometry",
        "draw_border_with_background",
    ):
        val = str(props.get(key, "unset")).lower()
        if val in ("true", "false"):
            lines.append(f"    {key.replace('_', '-')} {val}")

    vrr_val = str(props.get("variable_refresh_rate", "unset")).strip()
    vrr_low = vrr_val.lower()
    if vrr_low in ("true", "false"):
        lines.append(f"    variable-refresh-rate {vrr_low}")
    elif vrr_low == "fullscreen-only":
        lines.append('    variable-refresh-rate "fullscreen-only"')

    op = str(props.get("opacity", "")).strip()
    if op:
        op_f, err = _parse_float_arg(op, "opacity")
        if err or op_f is None or op_f < 0.0 or op_f > 1.0:
            return None, f"Opacity must be a number between 0.0 and 1.0 (got: {op})"
        lines.append(f"    opacity {_format_kdl_float(op_f)}")

    rad = str(props.get("geometry_corner_radius", "")).strip()
    if rad:
        rad_f, err = _parse_float_arg(rad, "geometry-corner-radius")
        if err or rad_f is None or rad_f < 0.0:
            return None, f"Corner radius must be a non-negative number (got: {rad})"
        lines.append(f"    geometry-corner-radius {rad_f:g}")

    bof = str(props.get("block_out_from", "")).strip()
    bof_kind = str(props.get("block_out_from_kind", "")).strip()
    if bof in ("screencast", "screen-capture"):
        if bof_kind and "\n" not in bof_kind and "\r" not in bof_kind:
            lines.append(f"    block-out-from {encode_kdl_string(bof)} kind={encode_kdl_string(bof_kind)}")
        else:
            lines.append(f"    block-out-from {encode_kdl_string(bof)}")

    for prefix_key, kdl_name in (
        ("default_column_width", "default-column-width"),
        ("default_window_height", "default-window-height"),
    ):
        mode = str(props.get(f"{prefix_key}_mode", "unset"))
        val = props.get(f"{prefix_key}_value", 0)
        if mode == "auto":
            lines.append(f"    {kdl_name} {{}}")
        elif mode == "proportion":
            val_f, err = _parse_float_arg(val, kdl_name)
            if err or val_f is None or val_f <= 0.0 or val_f > 1.0:
                return None, f"{kdl_name} proportion must be between 0.05 and 1.0"
            lines.append(f"    {kdl_name} {{ proportion {_format_kdl_float(val_f)}; }}")
        elif mode == "fixed":
            val_f, err = _parse_float_arg(val, kdl_name)
            if err or val_f is None or val_f <= 0:
                return None, f"{kdl_name} fixed size must be positive"
            lines.append(f"    {kdl_name} {{ fixed {int(round(val_f))}; }}")

    if props.get("floating_pos_enabled"):
        fx_f, err_x = _parse_float_arg(props.get("floating_pos_x", 0), "floating_pos_x")
        fy_f, err_y = _parse_float_arg(props.get("floating_pos_y", 0), "floating_pos_y")
        if err_x or err_y or fx_f is None or fy_f is None:
            return None, "Floating position X/Y must be valid numbers"
        rel = str(props.get("floating_pos_relative_to", "top-left") or "top-left")
        lines.append(
            f"    default-floating-position x={int(round(fx_f))} y={int(round(fy_f))} relative-to={encode_kdl_string(rel)}"
        )

    if props.get("focus_ring_off"):
        lines.append("    focus-ring { off; }")
    if props.get("border_off"):
        lines.append("    border { off; }")
    if props.get("shadow_off"):
        lines.append("    shadow { off; }")

    seen_outputs: set[str] = {primary_out} if primary_out else set()
    for extra in payload.get("extra_lines") or []:
        ex = str(extra).strip()
        if not ex:
            continue
        if "\n" not in ex:
            if _parse_block_out_from(ex) is not None and bof in ("screencast", "screen-capture"):
                continue
            extra_out = _match_keyword_string_arg(ex, "open-on-output")
            if extra_out is not None:
                if extra_out in seen_outputs:
                    continue
                seen_outputs.add(extra_out)
        for sub in ex.splitlines():
            lines.append(f"    {sub.strip()}")

    lines.append("}")
    return "\n".join(lines), None


# ─── Layer Rules ──────────────────────────────────────────────────────────────


def _parse_layer_rule_inner(inner: str) -> dict[str, Any]:
    cleaned = strip_kdl_comments(inner)
    matches: list[dict[str, Any]] = []
    excludes: list[dict[str, Any]] = []
    rule: dict[str, Any] = {
        "namespace": "",
        "at_startup": "unset",
        "matches": matches,
        "excludes": excludes,
        "place_within_backdrop": "unset",
        "opacity": "",
        "block_out_from": "",
        "block_out_from_kind": "",
        "geometry_corner_radius": "",
        "shadow_off": False,
        "extra_lines": [],
    }
    for raw_ln in _iter_block_statements(cleaned):
        stmt_struct = kdl_structural_view(raw_ln)
        if "{" in stmt_struct:
            norm = re.sub(r"\s+", " ", raw_ln).strip()
            if re.match(r"^shadow\s*\{\s*off;?\s*\}$", norm):
                rule["shadow_off"] = True
            else:
                rule["extra_lines"].append("\n".join(sub.strip() for sub in raw_ln.splitlines()))
            continue
        ln = raw_ln.rstrip(";").strip()
        if re.match(r"^match\b", ln):
            kv = dict(_parse_kv_tokens(ln[5:]))
            if kv:
                matches.append(kv)
            else:
                rule["extra_lines"].append(raw_ln)
            continue
        if re.match(r"^exclude\b", ln):
            kv = dict(_parse_kv_tokens(ln[7:]))
            if kv:
                excludes.append(kv)
            else:
                rule["extra_lines"].append(raw_ln)
            continue
        m_pwb = re.match(r"^place-within-backdrop\s+(true|false)$", ln)
        if m_pwb:
            rule["place_within_backdrop"] = m_pwb.group(1)
            continue
        m_op = re.match(r"^opacity\s+([0-9.]+)$", ln)
        if m_op:
            rule["opacity"] = m_op.group(1)
            continue
        m_rad = re.match(r"^geometry-corner-radius\s+([0-9.]+)$", ln)
        if m_rad:
            rule["geometry_corner_radius"] = m_rad.group(1)
            continue
        bof_parsed = _parse_block_out_from(ln)
        if bof_parsed is not None:
            rule["block_out_from"], rule["block_out_from_kind"] = bof_parsed
            continue
        if re.match(r"^shadow\s*\{\s*off;?\s*\}$", re.sub(r"\s+", " ", ln)):
            rule["shadow_off"] = True
            continue
        rule["extra_lines"].append(raw_ln)

    if matches:
        m0 = matches[0]
        if "namespace" in m0:
            rule["namespace"] = str(m0["namespace"])
        if "at-startup" in m0:
            rule["at_startup"] = str(m0["at-startup"]).lower()
    return rule


def _render_layer_rule_block(payload: dict[str, Any], enabled: bool = True) -> tuple[str | None, str | None]:
    prefix = "layer-rule {" if enabled else "/-layer-rule {"
    lines = [prefix]

    raw_matches = payload.get("matches")
    if isinstance(raw_matches, list) and len(raw_matches) > 0:
        for clause in raw_matches:
            if isinstance(clause, dict):
                rendered = _render_match_clause("match", clause)
                if rendered:
                    lines.append(f"    {rendered}")
    else:
        match_parts = ["match"]
        ns = str(payload.get("namespace", "")).strip()
        if ns:
            match_parts.append(f"namespace={encode_kdl_string(ns, prefer_raw_regex=True)}")
        at_st = str(payload.get("at_startup", "unset")).lower()
        if at_st in ("true", "false"):
            match_parts.append(f"at-startup={at_st}")
        if len(match_parts) > 1:
            lines.append("    " + " ".join(match_parts))

    for clause in payload.get("excludes") or []:
        if isinstance(clause, dict):
            rendered = _render_match_clause("exclude", clause)
            if rendered:
                lines.append(f"    {rendered}")

    pwb = str(payload.get("place_within_backdrop", "unset")).lower()
    if pwb in ("true", "false"):
        lines.append(f"    place-within-backdrop {pwb}")
    op = str(payload.get("opacity", "")).strip()
    if op:
        op_f, err = _parse_float_arg(op, "opacity")
        if err or op_f is None or op_f < 0.0 or op_f > 1.0:
            return None, f"Opacity must be a number between 0.0 and 1.0 (got: {op})"
        lines.append(f"    opacity {_format_kdl_float(op_f)}")
    rad = str(payload.get("geometry_corner_radius", "")).strip()
    if rad:
        rad_f, err = _parse_float_arg(rad, "geometry-corner-radius")
        if err or rad_f is None or rad_f < 0.0:
            return None, f"Corner radius must be a non-negative number (got: {rad})"
        lines.append(f"    geometry-corner-radius {rad_f:g}")
    bof = str(payload.get("block_out_from", "")).strip()
    bof_kind = str(payload.get("block_out_from_kind", "")).strip()
    if bof in ("screencast", "screen-capture"):
        if bof_kind and "\n" not in bof_kind and "\r" not in bof_kind:
            lines.append(f"    block-out-from {encode_kdl_string(bof)} kind={encode_kdl_string(bof_kind)}")
        else:
            lines.append(f"    block-out-from {encode_kdl_string(bof)}")
    if payload.get("shadow_off"):
        lines.append("    shadow { off; }")
    for extra in payload.get("extra_lines") or []:
        ex = str(extra).strip()
        if ex:
            if "\n" not in ex and _parse_block_out_from(ex) is not None and bof in ("screencast", "screen-capture"):
                continue
            for sub in ex.splitlines():
                lines.append(f"    {sub.strip()}")
    lines.append("}")
    return "\n".join(lines), None


# ─── Environment Variables ────────────────────────────────────────────────────


def _parse_env_line(raw: str) -> dict[str, Any] | None:
    """Parse an active or // commented env var line inside environment { ... }."""
    s = raw.lstrip(" \t")
    enabled = True
    if s.startswith("//"):
        enabled = False
        s = s[2:].lstrip(" \t")
    m_key = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)[ \t]+", s)
    if not m_key:
        return None
    key = m_key.group(1)
    pos = m_key.end()
    if s[pos:].startswith("null"):
        tail = s[pos + 4 :].lstrip(" \t;")
        if tail == "" or tail.startswith("//"):
            return {"key": key, "value": "", "unset": True, "enabled": enabled}
        return None
    scanned = _scan_kdl_string_at(s, pos)
    if scanned is None:
        return None
    tok, end = scanned
    tail = s[end:].lstrip(" \t;")
    if tail == "" or tail.startswith("//"):
        return {"key": key, "value": decode_kdl_string(tok), "unset": False, "enabled": enabled}
    return None


def _iter_env_entries_in_block(inner: str):
    """Yield env var records (line_index, key, value, unset, enabled) inside environment { ... }."""
    for line_idx, raw in enumerate(inner.splitlines()):
        parsed = _parse_env_line(raw)
        if parsed is not None:
            yield {"line_index": line_idx, **parsed}


# ─── Comprehensive Studio Read (`get-studio`) ─────────────────────────────────


def get_studio_data(host_mod) -> dict[str, Any]:
    """Read all structured Niri config sections across all included KDL files."""
    config_dir = host_mod.get_niri_config_dir()
    files = iter_included_config_files(config_dir)

    general: dict[str, Any] = {
        "prefer_no_csd": False,
        "hotkey_overlay_skip_at_startup": False,
        "hotkey_overlay_hide_not_bound": False,
        "screenshot_path": "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png",
        "screenshot_disabled": False,
        "disable_primary_clipboard": False,
        "honor_xdg_activation": False,
        "workspace_auto_back_and_forth": False,
        "disable_power_key_handling": False,
        "cursor_hide_after_inactive_ms": 0,
        "hot_corners_mode": "all",
        "hot_corners": ["top-left"],
        "overview_workspace_shadow": True,
        "recent_windows": {
            "open_delay_ms": 150,
            "debounce_ms": 750,
            "max_height": 520,
            "max_scale": 0.55,
        },
    }

    layout_extra: dict[str, Any] = {
        "border": {"active_color": "#707070", "inactive_color": "#d0d0d0", "urgent_color": "#cc4444"},
        "focus_ring": {"active_color": "#808080", "inactive_color": "#505050", "urgent_color": "#cc4444"},
        "shadow": {"color": "#0007", "draw_behind_window": False},
        "default_column_width": {"mode": "proportion", "value": 0.5},
        "preset_column_widths": [
            {"mode": "proportion", "value": 0.33333},
            {"mode": "proportion", "value": 0.5},
            {"mode": "proportion", "value": 0.66667},
        ],
        "tab_indicator": {
            "enabled": True,
            "hide_when_single_tab": False,
            "place_within_column": False,
            "position": "left",
            "width": 4,
            "gap": 4,
            "corner_radius": 0,
        },
    }

    global_window_defaults: dict[str, Any] = {
        "open_maximized": "unset",
        "open_focused": "unset",
        "open_floating": "unset",
        "draw_border_with_background": "unset",
    }

    workspaces: list[dict[str, Any]] = []
    app_window_rules: list[dict[str, Any]] = []
    layer_rules: list[dict[str, Any]] = []
    env_vars: list[dict[str, Any]] = []
    outputs_extra: dict[str, dict[str, bool]] = {}

    for rel, path in files:
        try:
            content = path.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        cleaned = strip_kdl_comments(content)
        structure = kdl_structural_view(content)

        # Top-level flags in config.kdl / overrides
        if _has_active_top_level_flag(content, "prefer-no-csd"):
            general["prefer_no_csd"] = True

        for m in re.finditer(r"^[ \t]*screenshot-path(?=[ \t])", structure, re.MULTILINE):
            if brace_depth_before(structure, m.start()) != 0:
                continue
            pos = m.end()
            while pos < len(content) and content[pos] in " \t":
                pos += 1
            if re.match(r"^null\b", content[pos:]):
                general["screenshot_disabled"] = True
                general["screenshot_path"] = ""
            else:
                scanned = _scan_kdl_string_at(content, pos)
                if scanned is not None:
                    general["screenshot_disabled"] = False
                    general["screenshot_path"] = decode_kdl_string(scanned[0])

        for blk in _iter_named_blocks(content, "hotkey-overlay", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            if re.search(r"^\s*skip-at-startup\s*;?\s*$", c, re.MULTILINE):
                general["hotkey_overlay_skip_at_startup"] = True
            if re.search(r"^\s*hide-not-bound\s*;?\s*$", c, re.MULTILINE):
                general["hotkey_overlay_hide_not_bound"] = True

        for blk in _iter_named_blocks(content, "clipboard", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            if re.search(r"^\s*disable-primary\s*;?\s*$", c, re.MULTILINE):
                general["disable_primary_clipboard"] = True

        for blk in _iter_named_blocks(content, "debug", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            if re.search(r"^\s*honor-xdg-activation-with-invalid-serial\s*;?\s*$", c, re.MULTILINE):
                general["honor_xdg_activation"] = True

        for blk in _iter_named_blocks(content, "input", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            if host_mod._has_top_level_flag(c, "workspace-auto-back-and-forth"):
                general["workspace_auto_back_and_forth"] = True
            if host_mod._has_top_level_flag(c, "disable-power-key-handling"):
                general["disable_power_key_handling"] = True

        for blk in _iter_named_blocks(content, "cursor", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            m_idle = re.search(r"^\s*hide-after-inactive-ms\s+(\d+)", c, re.MULTILINE)
            if m_idle:
                general["cursor_hide_after_inactive_ms"] = int(m_idle.group(1))

        for blk in _iter_named_blocks(content, "gestures", include_slashdashed=False):
            for hc in _find_child_blocks_in_inner(blk["inner"], "hot-corners"):
                hc_clean = strip_kdl_comments(hc["inner"])
                if re.search(r"(?:^|\s)off(?:\s*;?\s*$|;)", hc_clean, re.MULTILINE):
                    general["hot_corners_mode"] = "off"
                    general["hot_corners"] = []
                else:
                    corners = [
                        corner
                        for corner in ("top-left", "top-right", "bottom-left", "bottom-right")
                        if re.search(rf"(?:^|\s){corner}(?:\s*;?\s*$|;)", hc_clean, re.MULTILINE)
                    ]
                    if corners:
                        general["hot_corners_mode"] = "custom"
                        general["hot_corners"] = corners
                    else:
                        general["hot_corners_mode"] = "all"
                        general["hot_corners"] = ["top-left"]

        for blk in _iter_named_blocks(content, "overview", include_slashdashed=False):
            for ws_sh in _find_child_blocks_in_inner(blk["inner"], "workspace-shadow"):
                ws_clean = strip_kdl_comments(ws_sh["inner"])
                if re.search(r"(?:^|\s)off(?:\s*;?\s*$|;)", ws_clean, re.MULTILINE):
                    general["overview_workspace_shadow"] = False
                elif re.search(r"(?:^|\s)on(?:\s*;?\s*$|;)", ws_clean, re.MULTILINE):
                    general["overview_workspace_shadow"] = True

        for blk in _iter_named_blocks(content, "recent-windows", include_slashdashed=False):
            c = strip_kdl_comments(blk["inner"])
            m_od = re.search(r"^\s*open-delay-ms\s+(\d+)", c, re.MULTILINE)
            if m_od:
                general["recent_windows"]["open_delay_ms"] = int(m_od.group(1))
            m_db = re.search(r"^\s*debounce-ms\s+(\d+)", c, re.MULTILINE)
            if m_db:
                general["recent_windows"]["debounce_ms"] = int(m_db.group(1))
            for prev in _find_child_blocks_in_inner(blk["inner"], "previews"):
                pc = strip_kdl_comments(prev["inner"])
                m_mh = re.search(r"^\s*max-height\s+(\d+)", pc, re.MULTILINE)
                if m_mh:
                    general["recent_windows"]["max_height"] = int(m_mh.group(1))
                m_ms = re.search(r"^\s*max-scale\s+([0-9.]+)", pc, re.MULTILINE)
                if m_ms:
                    general["recent_windows"]["max_scale"] = float(m_ms.group(1))

        # Layout extras (strictly scoped inside top-level `layout { ... }`)
        for blk in _iter_named_blocks(content, "layout", include_slashdashed=False):
            inner = blk["inner"]
            for sub_name, key in (("border", "border"), ("focus-ring", "focus_ring")):
                for sub in _find_child_blocks_in_inner(inner, sub_name):
                    sc = strip_kdl_comments(sub["inner"])
                    for ck in ("active-color", "inactive-color", "urgent-color"):
                        vals = _find_keyword_string_in_text(sc, ck)
                        if vals:
                            layout_extra[key][ck.replace("-", "_")] = vals[-1]
            for sh in _find_child_blocks_in_inner(inner, "shadow"):
                sc = strip_kdl_comments(sh["inner"])
                vals = _find_keyword_string_in_text(sc, "color")
                if vals:
                    layout_extra["shadow"]["color"] = vals[-1]
                md = re.search(r"^\s*draw-behind-window\s+(true|false)", sc, re.MULTILINE)
                if md:
                    layout_extra["shadow"]["draw_behind_window"] = md.group(1) == "true"

            for dcw in _find_child_blocks_in_inner(inner, "default-column-width"):
                dc = strip_kdl_comments(dcw["inner"]).strip().rstrip(";").strip()
                if not dc:
                    layout_extra["default_column_width"] = {"mode": "auto", "value": 0.5}
                else:
                    mp = re.search(r"(?:^|\s)proportion\s+([0-9.]+)", dc, re.MULTILINE)
                    mf = re.search(r"(?:^|\s)fixed\s+(\d+)", dc, re.MULTILINE)
                    if mp:
                        layout_extra["default_column_width"] = {"mode": "proportion", "value": float(mp.group(1))}
                    elif mf:
                        layout_extra["default_column_width"] = {"mode": "fixed", "value": int(mf.group(1))}

            for pcw in _find_child_blocks_in_inner(inner, "preset-column-widths"):
                presets: list[dict[str, Any]] = []
                for ln in strip_kdl_comments(pcw["inner"]).splitlines():
                    ln = ln.strip().rstrip(";").strip()
                    mp = re.match(r"^proportion\s+([0-9.]+)$", ln)
                    if mp:
                        presets.append({"mode": "proportion", "value": float(mp.group(1))})
                        continue
                    mf = re.match(r"^fixed\s+(\d+)$", ln)
                    if mf:
                        presets.append({"mode": "fixed", "value": int(mf.group(1))})
                if presets:
                    layout_extra["preset_column_widths"] = presets

            for ti in _find_child_blocks_in_inner(inner, "tab-indicator"):
                tc = strip_kdl_comments(ti["inner"])
                ti_obj = layout_extra["tab_indicator"]
                if re.search(r"(?:^|\s)off(?:\s*;?\s*$|;)", tc, re.MULTILINE):
                    ti_obj["enabled"] = False
                elif re.search(r"(?:^|\s)on(?:\s*;?\s*$|;)", tc, re.MULTILINE):
                    ti_obj["enabled"] = True
                if re.search(r"^\s*hide-when-single-tab\s*;?\s*$", tc, re.MULTILINE):
                    ti_obj["hide_when_single_tab"] = True
                if re.search(r"^\s*place-within-column\s*;?\s*$", tc, re.MULTILINE):
                    ti_obj["place_within_column"] = True
                positions = _find_keyword_string_in_text(tc, "position")
                if positions:
                    ti_obj["position"] = positions[-1]
                for num_k in ("width", "gap", "corner-radius"):
                    mn = re.search(rf"^\s*{num_k}\s+([0-9.-]+)", tc, re.MULTILINE)
                    if mn:
                        ti_obj[num_k.replace("-", "_")] = int(float(mn.group(1)))

        # Named workspaces
        for ws in _iter_workspace_decls(content):
            workspaces.append(
                {
                    "id": f"{rel}::{ws['index']}",
                    "file": rel,
                    "index": ws["index"],
                    "name": ws["name"],
                    "open_on_output": ws["open_on_output"],
                    "open_on_outputs": ws["open_on_outputs"],
                    "extra_lines": ws["extra_lines"],
                }
            )

        # Window rules
        for blk in _iter_named_blocks(content, "window-rule", include_slashdashed=True):
            inner = blk["inner"]
            if blk["enabled"] and _is_global_rule_inner(inner):
                parsed_g = _parse_window_rule_inner(inner)["props"]
                for gk in ("open_maximized", "open_focused", "open_floating", "draw_border_with_background"):
                    if parsed_g[gk] != "unset":
                        global_window_defaults[gk] = parsed_g[gk]
                continue
            if blk["enabled"] and _is_inactive_only_rule_inner(inner):
                continue
            parsed = _parse_window_rule_inner(inner)
            app_window_rules.append(
                {
                    "id": f"{rel}::{blk['index']}",
                    "file": rel,
                    "index": blk["index"],
                    "enabled": blk["enabled"],
                    "comment": _preceding_comment(content, blk["start"]),
                    "matches": parsed["matches"],
                    "excludes": parsed["excludes"],
                    "props": parsed["props"],
                    "extra_lines": parsed["extra_lines"],
                }
            )

        # Layer rules
        for blk in _iter_named_blocks(content, "layer-rule", include_slashdashed=True):
            parsed = _parse_layer_rule_inner(blk["inner"])
            layer_rules.append(
                {
                    "id": f"{rel}::{blk['index']}",
                    "file": rel,
                    "index": blk["index"],
                    "enabled": blk["enabled"],
                    "comment": _preceding_comment(content, blk["start"]),
                    **parsed,
                }
            )

        # Environment variables
        for b_idx, blk in enumerate(_iter_named_blocks(content, "environment", include_slashdashed=False)):
            for entry in _iter_env_entries_in_block(blk["inner"]):
                env_vars.append(
                    {
                        "id": f"{rel}::{b_idx}::{entry['line_index']}",
                        "file": rel,
                        "block_index": b_idx,
                        "line_index": entry["line_index"],
                        "key": entry["key"],
                        "value": entry["value"],
                        "unset": entry["unset"],
                        "enabled": entry["enabled"],
                    }
                )

        # Output extra flags (off, focus-at-startup)
        for out_name, out_body in host_mod._iter_output_blocks(cleaned):
            entry = outputs_extra.setdefault(out_name, {"off": False, "focus_at_startup": False})
            if re.search(r"^\s*off\s*;?\s*$", out_body, re.MULTILINE):
                entry["off"] = True
            if re.search(r"^\s*focus-at-startup\s*;?\s*$", out_body, re.MULTILINE):
                entry["focus_at_startup"] = True

    return {
        "general": general,
        "layout_extra": layout_extra,
        "global_window_defaults": global_window_defaults,
        "workspaces": workspaces,
        "app_window_rules": app_window_rules,
        "layer_rules": layer_rules,
        "env_vars": env_vars,
        "outputs_extra": outputs_extra,
        "config_files": [rel for rel, _ in files],
    }


# ─── Surgical Setters (`set-studio`) ──────────────────────────────────────────


def _clear_flag_across_files(
    host_mod,
    config_dir: Path,
    default_target: Path,
    parent_section: str | None,
    flag: str,
    enable: bool,
    child_name: str | None = None,
) -> int:
    """When enabling, set the flag in the last file already defining `parent_section`
    (or `default_target`). When disabling, clear the flag from EVERY included file
    that has it active so later overrides (e.g. 90-user-extra.kdl) can never shadow."""
    if not enable:
        edits: list[tuple[Path, str]] = []
        for _, path in iter_included_config_files(config_dir):
            txt = path.read_text(encoding="utf-8", errors="replace")
            if parent_section is None:
                if not _has_active_top_level_flag(txt, flag):
                    continue
                new_txt = _toggle_top_level_flag(txt, flag, False)
            else:
                if not _has_active_child_prop(txt, parent_section, child_name, flag):
                    continue
                new_txt = _mutate_scoped_block(
                    txt,
                    parent_section,
                    lambda inner, indent: _toggle_flag_in_inner(inner, flag, False, indent),
                    child_name=child_name,
                    ensure=False,
                    all_occurrences=True,
                )
            if new_txt != txt:
                edits.append((path, new_txt))
        return _write_multi_validated(host_mod, edits)

    # Enable
    if parent_section is None:
        target = _find_last_file_with(config_dir, lambda t: _has_active_top_level_flag(t, flag)) or default_target
        txt = target.read_text(encoding="utf-8")
        return host_mod._write_validated(target, _toggle_top_level_flag(txt, flag, True))

    target = _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, parent_section, child_name)) or default_target
    txt = target.read_text(encoding="utf-8")
    new_txt = _mutate_scoped_block(
        txt,
        parent_section,
        lambda inner, indent: _toggle_flag_in_inner(inner, flag, True, indent),
        child_name=child_name,
        ensure=True,
    )
    return host_mod._write_validated(target, new_txt)


def cmd_set_studio(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: set-studio <key> <value>"}))
        return 1
    key, value = args[0], args[1]
    config_dir = host_mod.get_niri_config_dir()
    root_cfg = host_mod.get_niri_config_path()
    if not root_cfg.exists():
        print(json.dumps({"error": "Niri config.kdl not found"}))
        return 1

    # ── Core config.kdl directives (override-aware across all included files) ──
    if key == "general.prefer-no-csd":
        return _clear_flag_across_files(host_mod, config_dir, root_cfg, None, "prefer-no-csd", value in ("on", "true", "1"))

    if key in ("general.hotkey-overlay.skip-at-startup", "general.hotkey-overlay.hide-not-bound"):
        flag = key.split(".")[-1]
        return _clear_flag_across_files(host_mod, config_dir, root_cfg, "hotkey-overlay", flag, value in ("on", "true", "1"))

    if key == "general.clipboard.disable-primary":
        return _clear_flag_across_files(host_mod, config_dir, root_cfg, "clipboard", "disable-primary", value in ("on", "true", "1"))

    if key == "general.debug.honor-xdg-activation":
        return _clear_flag_across_files(
            host_mod, config_dir, root_cfg, "debug", "honor-xdg-activation-with-invalid-serial", value in ("on", "true", "1")
        )

    if key == "general.screenshot-path":
        rendered = "screenshot-path null" if value == "__null__" else f"screenshot-path {encode_kdl_string(value)}"

        def has_screenshot_path(txt: str) -> bool:
            st = kdl_structural_view(txt)
            return any(
                brace_depth_before(st, m.start()) == 0
                for m in re.finditer(r"^[ \t]*screenshot-path(?=[ \t])", st, re.MULTILINE)
            )

        target = _find_last_file_with(config_dir, has_screenshot_path) or root_cfg
        content = target.read_text(encoding="utf-8")
        structure = kdl_structural_view(content)
        pat = re.compile(r"^[ \t]*screenshot-path[ \t]+[^\n]*$", re.MULTILINE)
        matches = [m for m in pat.finditer(structure) if brace_depth_before(structure, m.start()) == 0]
        if matches:
            m = matches[-1]
            content = content[: m.start()] + rendered + content[m.end() :]
        else:
            m_inc = re.search(r"^[ \t]*include[ \t]+", structure, re.MULTILINE)
            if m_inc and brace_depth_before(structure, m_inc.start()) == 0:
                content = content[: m_inc.start()] + rendered + "\n\n" + content[m_inc.start() :]
            else:
                content = content.rstrip() + "\n\n" + rendered + "\n"
        return host_mod._write_validated(target, content)

    # ── Input / Cursor / Gestures (10-input-and-cursor.kdl + overrides) ──
    if key in ("general.input.workspace-auto-back-and-forth", "general.input.disable-power-key-handling"):
        default_target = host_mod.resolve_niri_section_file("config.d/10-input-and-cursor.kdl")
        flag = key.split(".")[-1]
        return _clear_flag_across_files(host_mod, config_dir, default_target, "input", flag, value in ("on", "true", "1"))

    if key == "general.cursor.hide-after-inactive-ms":
        ms_f, err = _parse_float_arg(value, "hide-after-inactive-ms")
        if err or ms_f is None:
            print(json.dumps({"error": err or "Invalid hide-after-inactive-ms"}))
            return 1
        ms = int(round(ms_f))
        default_target = host_mod.resolve_niri_section_file("config.d/10-input-and-cursor.kdl")
        if ms <= 0:
            edits: list[tuple[Path, str]] = []
            for _, path in iter_included_config_files(config_dir):
                txt = path.read_text(encoding="utf-8", errors="replace")
                if not _has_active_child_prop(txt, "cursor", None, "hide-after-inactive-ms"):
                    continue
                new_txt = _mutate_scoped_block(
                    txt,
                    "cursor",
                    lambda inner, indent: _remove_prop_in_inner(inner, "hide-after-inactive-ms"),
                    ensure=False,
                    all_occurrences=True,
                )
                if new_txt != txt:
                    edits.append((path, new_txt))
            return _write_multi_validated(host_mod, edits)
        target = (
            _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "cursor", None, "hide-after-inactive-ms"))
            or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "cursor", None))
            or default_target
        )
        txt = target.read_text(encoding="utf-8")
        new_txt = _mutate_scoped_block(
            txt,
            "cursor",
            lambda inner, indent: _set_prop_in_inner(inner, "hide-after-inactive-ms", str(ms), indent),
            ensure=True,
        )
        return host_mod._write_validated(target, new_txt)

    if key == "general.gestures.hot-corners":
        default_target = host_mod.resolve_niri_section_file("config.d/10-input-and-cursor.kdl")
        if value == "off":
            lines = ["off"]
        elif value == "all":
            lines = []
        else:
            allowed = {"top-left", "top-right", "bottom-left", "bottom-right"}
            lines = [c.strip() for c in value.split(",") if c.strip() in allowed]
            if not lines:
                lines = ["off"]
        target = (
            _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "gestures", "hot-corners"))
            or default_target
        )
        content = target.read_text(encoding="utf-8")
        content = _replace_subsection_body(content, "gestures", "hot-corners", lines)
        # If enabling ("all" or custom), ensure no earlier file still leaves `hot-corners { off }`
        # (Niri merges hot-corners blocks; replacing the last file is sufficient when non-empty or
        # when we clear `off` from any earlier hot-corners block too.)
        if value != "off":
            edits: list[tuple[Path, str]] = []
            for _, path in iter_included_config_files(config_dir):
                if path == target:
                    edits.append((target, content))
                    continue
                txt = path.read_text(encoding="utf-8", errors="replace")
                if _has_active_child_prop(txt, "gestures", "hot-corners", "off"):
                    cleared = _replace_subsection_body(txt, "gestures", "hot-corners", lines)
                    if cleared != txt:
                        edits.append((path, cleared))
            return _write_multi_validated(host_mod, edits)
        return host_mod._write_validated(target, content)

    # ── Overview / Recent Windows / Layout Extras (20-layout-and-overview.kdl + overrides) ──
    if key == "general.overview.workspace-shadow":
        default_target = host_mod.resolve_niri_section_file("config.d/20-layout-and-overview.kdl")
        enable = value in ("on", "true", "1")
        if enable:
            edits = []
            for _, path in iter_included_config_files(config_dir):
                txt = path.read_text(encoding="utf-8", errors="replace")
                if _has_active_child_prop(txt, "overview", "workspace-shadow", "off"):
                    new_txt = _replace_subsection_body(txt, "overview", "workspace-shadow", [])
                    if new_txt != txt:
                        edits.append((path, new_txt))
            if not edits:
                content = _replace_subsection_body(default_target.read_text(encoding="utf-8"), "overview", "workspace-shadow", [])
                return host_mod._write_validated(default_target, content)
            return _write_multi_validated(host_mod, edits)
        target = (
            _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "overview", "workspace-shadow"))
            or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "overview", None))
            or default_target
        )
        content = _replace_subsection_body(target.read_text(encoding="utf-8"), "overview", "workspace-shadow", ["off"])
        return host_mod._write_validated(target, content)

    if key.startswith("general.recent-windows."):
        default_target = host_mod.resolve_niri_section_file("config.d/20-layout-and-overview.kdl")
        subkey = key[len("general.recent-windows.") :]
        if subkey in ("open-delay-ms", "debounce-ms"):
            val_f, err = _parse_float_arg(value, subkey)
            if err or val_f is None or val_f < 0:
                print(json.dumps({"error": err or f"Invalid {subkey}"}))
                return 1
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "recent-windows", None, subkey))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "recent-windows", None))
                or default_target
            )
            txt = target.read_text(encoding="utf-8")
            new_txt = _mutate_scoped_block(
                txt,
                "recent-windows",
                lambda inner, indent: _set_prop_in_inner(inner, subkey, str(int(round(val_f))), indent),
                ensure=True,
            )
            return host_mod._write_validated(target, new_txt)
        if subkey in ("max-height", "max-scale"):
            val_f, err = _parse_float_arg(value, subkey)
            if err or val_f is None or val_f <= 0:
                print(json.dumps({"error": err or f"Invalid {subkey}"}))
                return 1
            val_str = str(int(round(val_f))) if subkey == "max-height" else f"{val_f:.2f}"
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "recent-windows", "previews", subkey))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "recent-windows", "previews"))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "recent-windows", None))
                or default_target
            )
            txt = target.read_text(encoding="utf-8")
            new_txt = _mutate_scoped_block(
                txt,
                "recent-windows",
                lambda inner, indent: _set_prop_in_inner(inner, subkey, val_str, indent),
                child_name="previews",
                ensure=True,
            )
            return host_mod._write_validated(target, new_txt)
        print(json.dumps({"error": f"Unknown recent-windows key: {subkey}"}))
        return 1

    if key.startswith("layout_extra."):
        default_target = host_mod.resolve_niri_section_file("config.d/20-layout-and-overview.kdl")
        sub = key[len("layout_extra.") :]

        m_col = re.match(r"^(border|focus-ring)\.(active-color|inactive-color|urgent-color)$", sub)
        if m_col:
            sec, prop = m_col.group(1), m_col.group(2)
            col_val = value.strip()
            if not _is_valid_hex_color(col_val):
                print(json.dumps({"error": f"Invalid hex color: {col_val}"}))
                return 1
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", sec, prop))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", sec))
                or default_target
            )
            txt = target.read_text(encoding="utf-8")
            new_txt = _mutate_scoped_block(
                txt,
                "layout",
                lambda inner, indent: _set_prop_in_inner(inner, prop, encode_kdl_string(col_val), indent),
                child_name=sec,
                ensure=True,
            )
            return host_mod._write_validated(target, new_txt)

        if sub == "shadow.color":
            col_val = value.strip()
            if not _is_valid_hex_color(col_val):
                print(json.dumps({"error": f"Invalid hex color: {col_val}"}))
                return 1
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "shadow", "color"))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "shadow"))
                or default_target
            )
            txt = target.read_text(encoding="utf-8")
            new_txt = _mutate_scoped_block(
                txt,
                "layout",
                lambda inner, indent: _set_prop_in_inner(inner, "color", encode_kdl_string(col_val), indent),
                child_name="shadow",
                ensure=True,
            )
            return host_mod._write_validated(target, new_txt)

        if sub == "shadow.draw-behind-window":
            bval = "true" if value in ("on", "true", "1") else "false"
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "shadow", "draw-behind-window"))
                or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "shadow"))
                or default_target
            )
            txt = target.read_text(encoding="utf-8")
            new_txt = _mutate_scoped_block(
                txt,
                "layout",
                lambda inner, indent: _set_prop_in_inner(inner, "draw-behind-window", bval, indent),
                child_name="shadow",
                ensure=True,
            )
            return host_mod._write_validated(target, new_txt)

        if sub == "default-column-width":
            if value == "auto":
                lines = []
            elif value.startswith("proportion:"):
                raw_f, err = _parse_float_arg(value.split(":", 1)[1], "proportion")
                if err or raw_f is None:
                    print(json.dumps({"error": err or "Invalid proportion"}))
                    return 1
                val_f = max(0.1, min(1.0, raw_f))
                lines = [f"proportion {_format_kdl_float(val_f)}"]
            elif value.startswith("fixed:"):
                raw_f, err = _parse_float_arg(value.split(":", 1)[1], "fixed")
                if err or raw_f is None:
                    print(json.dumps({"error": err or "Invalid fixed width"}))
                    return 1
                val_i = max(100, min(7680, int(round(raw_f))))
                lines = [f"fixed {val_i}"]
            else:
                print(json.dumps({"error": f"Invalid default-column-width: {value}"}))
                return 1
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "default-column-width"))
                or default_target
            )
            content = _replace_subsection_body(target.read_text(encoding="utf-8"), "layout", "default-column-width", lines)
            return host_mod._write_validated(target, content)

        if sub == "preset-column-widths":
            try:
                items = json.loads(value)
            except Exception as exc:
                print(json.dumps({"error": f"Invalid JSON preset-column-widths: {exc}"}))
                return 1
            if not isinstance(items, list):
                print(json.dumps({"error": "preset-column-widths must be a JSON array"}))
                return 1
            lines = []
            for item in items:
                if not isinstance(item, dict):
                    continue
                if item.get("mode") == "fixed":
                    v_f, err = _parse_float_arg(item.get("value", 800), "fixed preset")
                    if err or v_f is None:
                        print(json.dumps({"error": err or "Invalid fixed preset"}))
                        return 1
                    lines.append(f"fixed {max(100, min(7680, int(round(v_f))))}")
                else:
                    v_f, err = _parse_float_arg(item.get("value", 0.5), "proportion preset")
                    if err or v_f is None:
                        print(json.dumps({"error": err or "Invalid proportion preset"}))
                        return 1
                    lines.append(f"proportion {_format_kdl_float(max(0.1, min(1.0, v_f)))}")
            if not lines:
                print(json.dumps({"error": "preset-column-widths must contain at least one entry"}))
                return 1
            target = (
                _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "preset-column-widths"))
                or default_target
            )
            content = _replace_subsection_body(target.read_text(encoding="utf-8"), "layout", "preset-column-widths", lines)
            return host_mod._write_validated(target, content)

        if sub.startswith("tab-indicator."):
            prop = sub[len("tab-indicator.") :]
            if prop == "enabled":
                enable = value in ("on", "true", "1")
                # Enabling clears `off` from EVERY file; disabling sets `off` in last tab-indicator file
                return _clear_flag_across_files(host_mod, config_dir, default_target, "layout", "off", not enable, child_name="tab-indicator")
            if prop in ("hide-when-single-tab", "place-within-column"):
                return _clear_flag_across_files(
                    host_mod, config_dir, default_target, "layout", prop, value in ("on", "true", "1"), child_name="tab-indicator"
                )
            if prop == "position":
                if value not in ("left", "right", "top", "bottom"):
                    print(json.dumps({"error": f"Invalid tab-indicator position: {value}"}))
                    return 1
                target = (
                    _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "tab-indicator", "position"))
                    or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "tab-indicator"))
                    or default_target
                )
                txt = target.read_text(encoding="utf-8")
                new_txt = _mutate_scoped_block(
                    txt,
                    "layout",
                    lambda inner, indent: _set_prop_in_inner(inner, "position", encode_kdl_string(value), indent),
                    child_name="tab-indicator",
                    ensure=True,
                )
                return host_mod._write_validated(target, new_txt)
            if prop in ("width", "gap", "corner-radius"):
                v_f, err = _parse_float_arg(value, f"tab-indicator.{prop}")
                if err or v_f is None:
                    print(json.dumps({"error": err or f"Invalid {prop}"}))
                    return 1
                target = (
                    _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "tab-indicator", prop))
                    or _find_last_file_with(config_dir, lambda t: _has_active_child_prop(t, "layout", "tab-indicator"))
                    or default_target
                )
                txt = target.read_text(encoding="utf-8")
                new_txt = _mutate_scoped_block(
                    txt,
                    "layout",
                    lambda inner, indent: _set_prop_in_inner(inner, prop, str(int(round(v_f))), indent),
                    child_name="tab-indicator",
                    ensure=True,
                )
                return host_mod._write_validated(target, new_txt)
            print(json.dumps({"error": f"Unknown tab-indicator prop: {prop}"}))
            return 1

        print(json.dumps({"error": f"Unknown layout_extra key: {sub}"}))
        return 1

    # ── Global window-rule defaults (e.g. open-maximized, open-focused) ──
    if key.startswith("global_window_defaults."):
        prop = key[len("global_window_defaults.") :]
        if prop not in ("open-maximized", "open-focused", "open-floating", "draw-border-with-background"):
            print(json.dumps({"error": f"Unsupported global window default: {prop}"}))
            return 1
        rules_file = host_mod.resolve_niri_section_file("config.d/30-window-rules.kdl")
        if value == "unset":
            edits = []
            for _, path in iter_included_config_files(config_dir):
                txt = path.read_text(encoding="utf-8", errors="replace")
                new_txt = txt
                for blk in reversed(list(_iter_named_blocks(txt, "window-rule", False))):
                    if _is_global_rule_inner(blk["inner"]):
                        inner_cleaned = _remove_prop_in_inner(blk["inner"], prop)
                        if inner_cleaned != blk["inner"]:
                            new_txt = new_txt[: blk["inner_start"]] + inner_cleaned + new_txt[blk["inner_end"] :]
                if new_txt != txt:
                    edits.append((path, new_txt))
            return _write_multi_validated(host_mod, edits)

        # Find the last included file that has a global window-rule (e.g. 90-user-extra.kdl), else 30-window-rules.kdl
        target = (
            _find_last_file_with(
                config_dir,
                lambda t: any(_is_global_rule_inner(b["inner"]) for b in _iter_named_blocks(t, "window-rule", False)),
            )
            or rules_file
        )
        content = target.read_text(encoding="utf-8") if target.exists() else ""
        bval = "true" if value in ("true", "on", "1") else "false"
        content, _ = host_mod._update_global_window_rule_prop(content, prop, bval, create_if_missing=True)
        return host_mod._write_validated(target, content)

    # ── Output extra flags (off, focus-at-startup); supports dots inside output names ──
    if key.startswith("output_extra."):
        rest = key[len("output_extra.") :]
        if "." not in rest:
            print(json.dumps({"error": f"Invalid output_extra key: {key}"}))
            return 1
        out_name, prop = rest.rsplit(".", 1)
        if not out_name or prop not in ("off", "focus-at-startup"):
            print(json.dumps({"error": f"Unsupported output_extra prop: {prop}"}))
            return 1
        enable = value in ("on", "true", "1")
        if not enable:
            edits = []
            for _, path in iter_included_config_files(config_dir):
                txt = path.read_text(encoding="utf-8", errors="replace")
                bounds = host_mod._find_output_block_bounds(txt, out_name)
                if bounds is None:
                    continue
                _, inner_start, inner_end, _ = bounds
                inner = txt[inner_start:inner_end]
                new_inner = _toggle_flag_in_inner(inner, prop, False, "    ")
                if new_inner != inner:
                    edits.append((path, txt[:inner_start] + new_inner + txt[inner_end:]))
            return _write_multi_validated(host_mod, edits)

        target = None
        for _, path in reversed(iter_included_config_files(config_dir)):
            txt = path.read_text(encoding="utf-8", errors="replace")
            if host_mod._find_output_block_bounds(txt, out_name) is not None:
                target = path
                break
        if target is None:
            target = _preferred_user_extra_file(config_dir)
            txt = target.read_text(encoding="utf-8") if target.exists() else ""
            block = f"\noutput {encode_kdl_string(out_name)} {{\n    {prop}\n}}\n"
            return host_mod._write_validated(target, txt.rstrip() + "\n" + block)
        txt = target.read_text(encoding="utf-8")
        bounds = host_mod._find_output_block_bounds(txt, out_name)
        if bounds is None:
            print(json.dumps({"error": f"Output block not found: {out_name}"}))
            return 1
        _, inner_start, inner_end, _ = bounds
        inner = txt[inner_start:inner_end]
        new_inner = _toggle_flag_in_inner(inner, prop, True, "    ")
        return host_mod._write_validated(target, txt[:inner_start] + new_inner + txt[inner_end:])

    print(json.dumps({"error": f"Unknown set-studio key: {key}"}))
    return 1


# ─── Workspace CRUD ───────────────────────────────────────────────────────────


def cmd_save_workspace(host_mod, args: list[str]) -> int:
    if not args:
        print(json.dumps({"error": "Usage: save-workspace <json>"}))
        return 1
    try:
        payload = json.loads(args[0])
    except Exception as exc:
        print(json.dumps({"error": f"Invalid JSON: {exc}"}))
        return 1
    if not isinstance(payload, dict):
        print(json.dumps({"error": "Payload must be a JSON object"}))
        return 1
    name = str(payload.get("name", "")).strip()
    if not name or "\n" in name or "\r" in name:
        print(json.dumps({"error": "Workspace name must be a non-empty single line"}))
        return 1
    open_on_output = str(payload.get("open_on_output", "")).strip()
    extra_lines = payload.get("extra_lines") or []
    config_dir = host_mod.get_niri_config_dir()

    file_rel = str(payload.get("file", "")).strip()
    idx = payload.get("index", -1)
    if file_rel and isinstance(idx, int) and idx >= 0:
        target = _resolve_safe_config_file(config_dir, file_rel)
        if target is None or not target.exists():
            print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
            return 1
        content = target.read_text(encoding="utf-8")
        decls = list(_iter_workspace_decls(content))
        if idx >= len(decls):
            print(json.dumps({"error": f"Workspace index out of range: {idx}"}))
            return 1
        d = decls[idx]
        effective_extra = payload["extra_lines"] if "extra_lines" in payload else d["extra_lines"]
        rendered = _render_workspace_decl(name, open_on_output, effective_extra)
        new_content = content[: d["start"]] + rendered + content[d["end"] :]
        return host_mod._write_validated(target, new_content)

    target = _preferred_user_extra_file(config_dir)
    content = target.read_text(encoding="utf-8") if target.exists() else ""
    decls = list(_iter_workspace_decls(content))
    rendered = _render_workspace_decl(name, open_on_output, extra_lines)
    if decls:
        last = decls[-1]
        new_content = content[: last["end"]] + "\n" + rendered + content[last["end"] :]
    else:
        new_content = (content.rstrip() + "\n\n" + rendered + "\n") if content.strip() else (rendered + "\n")
    return host_mod._write_validated(target, new_content)


def cmd_delete_workspace(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: delete-workspace <file> <index>"}))
        return 1
    file_rel = args[0]
    idx, err = _parse_int_arg(args[1], "index")
    if err or idx is None:
        print(json.dumps({"error": err or "Invalid index"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    decls = list(_iter_workspace_decls(content))
    if idx < 0 or idx >= len(decls):
        print(json.dumps({"error": f"Workspace index out of range: {idx}"}))
        return 1
    d = decls[idx]
    end = d["end"]
    if end < len(content) and content[end] == "\n":
        end += 1
    new_content = content[: d["start"]] + content[end:]
    return host_mod._write_validated(target, new_content)


def cmd_move_workspace(host_mod, args: list[str]) -> int:
    if len(args) < 3:
        print(json.dumps({"error": "Usage: move-workspace <file> <index> <delta>"}))
        return 1
    file_rel = args[0]
    idx, err1 = _parse_int_arg(args[1], "index")
    delta, err2 = _parse_int_arg(args[2], "delta")
    if err1 or err2 or idx is None or delta is None:
        print(json.dumps({"error": err1 or err2 or "Invalid arguments"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    decls = list(_iter_workspace_decls(content))
    swap_idx = idx + (-1 if delta < 0 else 1)
    if idx < 0 or idx >= len(decls) or swap_idx < 0 or swap_idx >= len(decls):
        print(json.dumps({"success": True, "file": str(target)}))
        return 0
    a, b = (decls[idx], decls[swap_idx]) if idx < swap_idx else (decls[swap_idx], decls[idx])
    raw_a = content[a["start"] : a["end"]]
    raw_b = content[b["start"] : b["end"]]
    new_content = content[: a["start"]] + raw_b + content[a["end"] : b["start"]] + raw_a + content[b["end"] :]
    return host_mod._write_validated(target, new_content)


# ─── Window Rule CRUD ─────────────────────────────────────────────────────────


def _replace_block_with_comment(content: str, blk: dict[str, Any], rendered: str, new_comment: str | None) -> str:
    """Replace `blk` with `rendered`, updating the immediately preceding non-decorative // comment if provided."""
    if new_comment is None:
        return content[: blk["start"]] + rendered + content[blk["end"] :]
    clean_comment = " ".join(new_comment.splitlines()).strip()
    span = _preceding_comment_span(content, blk["start"])
    if span is not None:
        c_start, c_end, _ = span
        if clean_comment:
            return content[:c_start] + f"// {clean_comment}\n" + rendered + content[blk["end"] :]
        return content[:c_start] + rendered + content[blk["end"] :]
    if clean_comment:
        return content[: blk["start"]] + f"// {clean_comment}\n" + rendered + content[blk["end"] :]
    return content[: blk["start"]] + rendered + content[blk["end"] :]


def cmd_save_window_rule(host_mod, args: list[str]) -> int:
    if not args:
        print(json.dumps({"error": "Usage: save-window-rule <json>"}))
        return 1
    try:
        payload = json.loads(args[0])
    except Exception as exc:
        print(json.dumps({"error": f"Invalid JSON: {exc}"}))
        return 1
    if not isinstance(payload, dict):
        print(json.dumps({"error": "Payload must be a JSON object"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    enabled = bool(payload.get("enabled", True))
    file_rel = str(payload.get("file", "")).strip()
    idx = payload.get("index", -1)

    rendered, err = _render_window_rule_block(payload, enabled=enabled)
    if err or rendered is None:
        print(json.dumps({"error": err or "Invalid window rule"}))
        return 1

    if file_rel and isinstance(idx, int) and idx >= 0:
        target = _resolve_safe_config_file(config_dir, file_rel)
        if target is None or not target.exists():
            print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
            return 1
        content = target.read_text(encoding="utf-8")
        blocks = list(_iter_named_blocks(content, "window-rule", include_slashdashed=True))
        if idx >= len(blocks):
            print(json.dumps({"error": f"Window rule index out of range: {idx}"}))
            return 1
        blk = blocks[idx]
        req_props = payload.get("props")
        if isinstance(req_props, dict) and "block_out_from_kind" not in req_props:
            old_props = _parse_window_rule_inner(blk["inner"])["props"]
            if old_props.get("block_out_from_kind") and req_props.get("block_out_from") == old_props.get("block_out_from"):
                payload = dict(payload, props=dict(req_props, block_out_from_kind=old_props["block_out_from_kind"]))
                rendered, err = _render_window_rule_block(payload, enabled=enabled)
                if err or rendered is None:
                    print(json.dumps({"error": err or "Invalid window rule"}))
                    return 1
        comment_arg = str(payload["comment"]) if "comment" in payload else None
        new_content = _replace_block_with_comment(content, blk, rendered, comment_arg)
        return host_mod._write_validated(target, new_content)

    target = _preferred_user_extra_file(config_dir)
    content = target.read_text(encoding="utf-8") if target.exists() else ""
    comment = " ".join(str(payload.get("comment", "")).splitlines()).strip()
    if comment:
        rendered = f"// {comment}\n{rendered}"
    new_content = (content.rstrip() + "\n\n" + rendered + "\n") if content.strip() else (rendered + "\n")
    return host_mod._write_validated(target, new_content)


def cmd_toggle_window_rule(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: toggle-window-rule <file> <index>"}))
        return 1
    file_rel = args[0]
    idx, err = _parse_int_arg(args[1], "index")
    if err or idx is None:
        print(json.dumps({"error": err or "Invalid index"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "window-rule", include_slashdashed=True))
    if idx < 0 or idx >= len(blocks):
        print(json.dumps({"error": f"Window rule index out of range: {idx}"}))
        return 1
    blk = blocks[idx]
    raw = blk["raw"]
    if blk["enabled"]:
        toggled = re.sub(r"^([ \t]*)window-rule\b", r"\1/-window-rule", raw, count=1)
    else:
        toggled = re.sub(r"^([ \t]*)/-[ \t]*window-rule\b", r"\1window-rule", raw, count=1)
    return host_mod._write_validated(target, content[: blk["start"]] + toggled + content[blk["end"] :])


def cmd_delete_window_rule(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: delete-window-rule <file> <index>"}))
        return 1
    file_rel = args[0]
    idx, err = _parse_int_arg(args[1], "index")
    if err or idx is None:
        print(json.dumps({"error": err or "Invalid index"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "window-rule", include_slashdashed=True))
    if idx < 0 or idx >= len(blocks):
        print(json.dumps({"error": f"Window rule index out of range: {idx}"}))
        return 1
    blk = blocks[idx]
    start, end = blk["start"], blk["end"]
    while end < len(content) and content[end] == "\n":
        end += 1
        if end < len(content) and content[end] == "\n":
            end += 1
            break
    new_content = content[:start] + content[end:]
    return host_mod._write_validated(target, new_content)


# ─── Layer Rule CRUD ──────────────────────────────────────────────────────────


def cmd_save_layer_rule(host_mod, args: list[str]) -> int:
    if not args:
        print(json.dumps({"error": "Usage: save-layer-rule <json>"}))
        return 1
    try:
        payload = json.loads(args[0])
    except Exception as exc:
        print(json.dumps({"error": f"Invalid JSON: {exc}"}))
        return 1
    if not isinstance(payload, dict):
        print(json.dumps({"error": "Payload must be a JSON object"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    enabled = bool(payload.get("enabled", True))
    file_rel = str(payload.get("file", "")).strip()
    idx = payload.get("index", -1)

    rendered, err = _render_layer_rule_block(payload, enabled=enabled)
    if err or rendered is None:
        print(json.dumps({"error": err or "Invalid layer rule"}))
        return 1

    if file_rel and isinstance(idx, int) and idx >= 0:
        target = _resolve_safe_config_file(config_dir, file_rel)
        if target is None or not target.exists():
            print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
            return 1
        content = target.read_text(encoding="utf-8")
        blocks = list(_iter_named_blocks(content, "layer-rule", include_slashdashed=True))
        if idx >= len(blocks):
            print(json.dumps({"error": f"Layer rule index out of range: {idx}"}))
            return 1
        blk = blocks[idx]
        if "block_out_from_kind" not in payload:
            old_rule = _parse_layer_rule_inner(blk["inner"])
            if old_rule.get("block_out_from_kind") and payload.get("block_out_from") == old_rule.get("block_out_from"):
                payload = dict(payload, block_out_from_kind=old_rule["block_out_from_kind"])
                rendered, err = _render_layer_rule_block(payload, enabled=enabled)
                if err or rendered is None:
                    print(json.dumps({"error": err or "Invalid layer rule"}))
                    return 1
        comment_arg = str(payload["comment"]) if "comment" in payload else None
        new_content = _replace_block_with_comment(content, blk, rendered, comment_arg)
        return host_mod._write_validated(target, new_content)

    target = _preferred_user_extra_file(config_dir)
    content = target.read_text(encoding="utf-8") if target.exists() else ""
    comment = " ".join(str(payload.get("comment", "")).splitlines()).strip()
    if comment:
        rendered = f"// {comment}\n{rendered}"
    new_content = (content.rstrip() + "\n\n" + rendered + "\n") if content.strip() else (rendered + "\n")
    return host_mod._write_validated(target, new_content)


def cmd_toggle_layer_rule(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: toggle-layer-rule <file> <index>"}))
        return 1
    file_rel = args[0]
    idx, err = _parse_int_arg(args[1], "index")
    if err or idx is None:
        print(json.dumps({"error": err or "Invalid index"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "layer-rule", include_slashdashed=True))
    if idx < 0 or idx >= len(blocks):
        print(json.dumps({"error": f"Layer rule index out of range: {idx}"}))
        return 1
    blk = blocks[idx]
    raw = blk["raw"]
    if blk["enabled"]:
        toggled = re.sub(r"^([ \t]*)layer-rule\b", r"\1/-layer-rule", raw, count=1)
    else:
        toggled = re.sub(r"^([ \t]*)/-[ \t]*layer-rule\b", r"\1layer-rule", raw, count=1)
    return host_mod._write_validated(target, content[: blk["start"]] + toggled + content[blk["end"] :])


def cmd_delete_layer_rule(host_mod, args: list[str]) -> int:
    if len(args) < 2:
        print(json.dumps({"error": "Usage: delete-layer-rule <file> <index>"}))
        return 1
    file_rel = args[0]
    idx, err = _parse_int_arg(args[1], "index")
    if err or idx is None:
        print(json.dumps({"error": err or "Invalid index"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "layer-rule", include_slashdashed=True))
    if idx < 0 or idx >= len(blocks):
        print(json.dumps({"error": f"Layer rule index out of range: {idx}"}))
        return 1
    blk = blocks[idx]
    start, end = blk["start"], blk["end"]
    while end < len(content) and content[end] == "\n":
        end += 1
        if end < len(content) and content[end] == "\n":
            end += 1
            break
    return host_mod._write_validated(target, content[:start] + content[end:])


# ─── Environment Variable CRUD ────────────────────────────────────────────────


def _render_env_line(key: str, value: str, unset: bool, enabled: bool) -> str:
    rhs = "null" if unset else encode_kdl_string(value)
    return f"    {key} {rhs}" if enabled else f"    // {key} {rhs}"


def cmd_save_env(host_mod, args: list[str]) -> int:
    if not args:
        print(json.dumps({"error": "Usage: save-env <json>"}))
        return 1
    try:
        payload = json.loads(args[0])
    except Exception as exc:
        print(json.dumps({"error": f"Invalid JSON: {exc}"}))
        return 1
    if not isinstance(payload, dict):
        print(json.dumps({"error": "Payload must be a JSON object"}))
        return 1
    env_key = str(payload.get("key", "")).strip()
    if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", env_key):
        print(json.dumps({"error": f"Invalid environment variable name: {env_key}"}))
        return 1
    env_val = str(payload.get("value", ""))
    unset = bool(payload.get("unset", False))
    enabled = bool(payload.get("enabled", True))
    config_dir = host_mod.get_niri_config_dir()

    file_rel = str(payload.get("file", "")).strip()
    block_idx = payload.get("block_index", -1)
    line_idx = payload.get("line_index", -1)

    if file_rel and isinstance(block_idx, int) and block_idx >= 0 and isinstance(line_idx, int) and line_idx >= 0:
        target = _resolve_safe_config_file(config_dir, file_rel)
        if target is None or not target.exists():
            print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
            return 1
        content = target.read_text(encoding="utf-8")
        blocks = list(_iter_named_blocks(content, "environment", include_slashdashed=False))
        if block_idx >= len(blocks):
            print(json.dumps({"error": f"Environment block index out of range: {block_idx}"}))
            return 1
        blk = blocks[block_idx]
        inner_lines = blk["inner"].splitlines()
        if line_idx >= len(inner_lines):
            print(json.dumps({"error": f"Environment line index out of range: {line_idx}"}))
            return 1
        inner_lines[line_idx] = _render_env_line(env_key, env_val, unset, enabled)
        new_inner = "\n".join(inner_lines) + ("\n" if blk["inner"].endswith("\n") else "")
        return host_mod._write_validated(target, content[: blk["inner_start"]] + new_inner + content[blk["inner_end"] :])

    target = host_mod.resolve_niri_section_file("config.d/40-environment.kdl")
    content = target.read_text(encoding="utf-8") if target.exists() else ""
    content = _ensure_top_level_block(content, "environment")
    blocks = list(_iter_named_blocks(content, "environment", include_slashdashed=False))
    blk = blocks[-1]
    new_line = _render_env_line(env_key, env_val, unset, enabled)
    new_inner = blk["inner"].rstrip("\n") + "\n" + new_line + "\n"
    return host_mod._write_validated(target, content[: blk["inner_start"]] + new_inner + content[blk["inner_end"] :])


def cmd_toggle_env(host_mod, args: list[str]) -> int:
    if len(args) < 3:
        print(json.dumps({"error": "Usage: toggle-env <file> <block_index> <line_index>"}))
        return 1
    file_rel = args[0]
    block_idx, err1 = _parse_int_arg(args[1], "block_index")
    line_idx, err2 = _parse_int_arg(args[2], "line_index")
    if err1 or err2 or block_idx is None or line_idx is None:
        print(json.dumps({"error": err1 or err2 or "Invalid arguments"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "environment", include_slashdashed=False))
    if block_idx < 0 or block_idx >= len(blocks):
        print(json.dumps({"error": f"Environment block index out of range: {block_idx}"}))
        return 1
    blk = blocks[block_idx]
    inner_lines = blk["inner"].splitlines()
    if line_idx < 0 or line_idx >= len(inner_lines):
        print(json.dumps({"error": f"Environment line index out of range: {line_idx}"}))
        return 1
    raw = inner_lines[line_idx]
    parsed = _parse_env_line(raw)
    if parsed is not None:
        if parsed["enabled"]:
            inner_lines[line_idx] = re.sub(r"^([ \t]*)", r"\1// ", raw, count=1)
        else:
            inner_lines[line_idx] = re.sub(r"^([ \t]*)//[ \t]*", r"\1", raw, count=1)
    new_inner = "\n".join(inner_lines) + ("\n" if blk["inner"].endswith("\n") else "")
    return host_mod._write_validated(target, content[: blk["inner_start"]] + new_inner + content[blk["inner_end"] :])


def cmd_delete_env(host_mod, args: list[str]) -> int:
    if len(args) < 3:
        print(json.dumps({"error": "Usage: delete-env <file> <block_index> <line_index>"}))
        return 1
    file_rel = args[0]
    block_idx, err1 = _parse_int_arg(args[1], "block_index")
    line_idx, err2 = _parse_int_arg(args[2], "line_index")
    if err1 or err2 or block_idx is None or line_idx is None:
        print(json.dumps({"error": err1 or err2 or "Invalid arguments"}))
        return 1
    config_dir = host_mod.get_niri_config_dir()
    target = _resolve_safe_config_file(config_dir, file_rel)
    if target is None or not target.exists():
        print(json.dumps({"error": f"Invalid config file: {file_rel}"}))
        return 1
    content = target.read_text(encoding="utf-8")
    blocks = list(_iter_named_blocks(content, "environment", include_slashdashed=False))
    if block_idx < 0 or block_idx >= len(blocks):
        print(json.dumps({"error": f"Environment block index out of range: {block_idx}"}))
        return 1
    blk = blocks[block_idx]
    inner_lines = blk["inner"].splitlines()
    if line_idx < 0 or line_idx >= len(inner_lines):
        print(json.dumps({"error": f"Environment line index out of range: {line_idx}"}))
        return 1
    del inner_lines[line_idx]
    new_inner = "\n".join(inner_lines) + ("\n" if blk["inner"].endswith("\n") else "")
    return host_mod._write_validated(target, content[: blk["inner_start"]] + new_inner + content[blk["inner_end"] :])


# ─── Running Windows Picker ───────────────────────────────────────────────────


def cmd_running_windows(host_mod) -> int:
    out, rc = host_mod.run_niri("--json", "windows")
    if rc != 0 or not out:
        print(json.dumps({"windows": []}))
        return 0
    try:
        raw = json.loads(out)
    except Exception:
        print(json.dumps({"windows": []}))
        return 0
    seen: set[tuple[str, str]] = set()
    windows: list[dict[str, Any]] = []
    if isinstance(raw, list):
        for win in raw:
            if not isinstance(win, dict):
                continue
            app_id = str(win.get("app_id") or "").strip()
            title = str(win.get("title") or "").strip()
            if not app_id and not title:
                continue
            sig = (app_id, title)
            if sig in seen:
                continue
            seen.add(sig)
            windows.append(
                {
                    "app_id": app_id,
                    "title": title,
                    "is_floating": bool(win.get("is_floating", False)),
                    "workspace_id": win.get("workspace_id"),
                }
            )
    windows.sort(key=lambda w: (w["app_id"].lower(), w["title"].lower()))
    print(json.dumps({"windows": windows}))
    return 0
