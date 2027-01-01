#!/usr/bin/env python3
"""
niri-config.py — Niri compositor configuration helper for Alis settings UI.

SAFETY: All persist/set commands do SURGICAL edits on existing KDL files.
They NEVER rewrite files from scratch. Unknown settings, comments, and
structure are always preserved.

Commands:
  outputs              JSON array of outputs with modes/capabilities
  apply-output NAME    Apply temporary output changes via niri msg
  persist-output NAME  Write one output config to KDL config.d/15-outputs.kdl
  persist-layout JSON  Persist all connected output positions atomically
  get-input            Read current input config from KDL
  get-hot-corners      Read effective Niri overview hot corners
  get-layout           Read current layout config from KDL
  get-animations       Read current animation config from KDL (with per-type springs)
  get-window-rules     Read window-rule globals from KDL
  list-cursor-themes   List available cursor themes from icon dirs
  validate             Validate current Niri config via niri validate
  detect-customizations Report Niri files that differ from shipped Alis defaults
  sync-backdrop-overview-shadow on|off  Manage the backdrop-only overview shadow override
  set SECTION KEY VAL  Surgical edit of a single config value
  get-binds            JSON of all keybinds from 70-binds.kdl with categories/metadata
  set-bind KEY ACTION  Add or update a keybind in 70-binds.kdl (surgical edit)
  remove-bind KEY      Comment out a keybind in 70-binds.kdl (surgical edit)
"""

from difflib import unified_diff
import glob
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path


DEFAULT_NIRI_FILES = [
    "config.kdl",
    "config.d/10-input-and-cursor.kdl",
    "config.d/20-layout-and-overview.kdl",
    "config.d/30-window-rules.kdl",
    "config.d/40-environment.kdl",
    "config.d/50-startup.kdl",
    "config.d/60-animations.kdl",
    "config.d/70-binds.kdl",
    "config.d/80-layer-rules.kdl",
    "config.d/90-user-extra.kdl",
]

BACKDROP_SHADOW_OVERRIDE_START = "// >>> alis-backdrop-only >>>"
BACKDROP_SHADOW_OVERRIDE_END = "// <<< alis-backdrop-only <<<"


def get_niri_config_dir():
    """Resolve the Niri config directory."""
    xdg = os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config"))
    return Path(xdg) / "niri"


def get_niri_config_path():
    return get_niri_config_dir() / "config.kdl"


def get_repo_default_niri_dir():
    return Path(__file__).resolve().parent / ".." / "defaults" / "niri"


def _parse_include_directive(line: str) -> str | None:
    """Parse KDL `include [optional=true|false] "path"` directives cleanly."""
    cleaned = _strip_kdl_line_comments(line).strip().rstrip(";").strip()
    if not re.match(r"^include(?=[ \t])", cleaned):
        return None
    rest = cleaned[len("include") :].strip()
    rest = re.sub(r"\boptional\s*=\s*(?:true|false)\b", "", rest).strip()
    match = re.match(r'^"((?:\\.|[^"\\])*)"$', rest)
    if not match:
        return None
    return (
        match.group(1)
        .replace('\\"', '"')
        .replace("\\\\", "\\")
    )


def _root_includes(relative_path: str) -> bool:
    config_file = get_niri_config_path()
    if not config_file.exists():
        return False

    try:
        content = config_file.read_text()
    except Exception:
        return False

    for line in content.splitlines():
        if _parse_include_directive(line) == relative_path:
            return True
    return False


def resolve_niri_section_file(relative_path: str) -> Path:
    config_dir = get_niri_config_dir()
    root_config = get_niri_config_path()
    modular_file = config_dir / relative_path

    if modular_file.exists() and _root_includes(relative_path):
        return modular_file
    if root_config.exists():
        return root_config
    return modular_file


def run_niri(*args):
    """Run niri msg and return output."""
    try:
        r = subprocess.run(
            ["niri", "msg", *args], capture_output=True, text=True, timeout=5
        )
        return r.stdout.strip(), r.returncode
    except Exception as e:
        return str(e), 1


# ─── Outputs ──────────────────────────────────────────────────────────


VRR_WINDOW_RULE = """
// On-demand VRR: variable refresh rate only turns on for windows matched here.
// Add your own app-ids to extend it, or remove the block to keep VRR always off.
window-rule {
    match app-id="^(gamescope|steam_app_[0-9]+|lutris|heroic|com\\\\.heroicgameslauncher\\\\.hgl|mpv|vlc)$"

    variable-refresh-rate true
}
"""

VRR_FULLSCREEN_ONLY_RULE = """
// On-demand VRR: enable adaptive sync for fullscreen windows (Niri 26.12+).
window-rule {
    variable-refresh-rate "fullscreen-only"
}
"""


def _niri_v2612_live_compositor_active() -> bool:
    override = os.environ.get("ALIS_NIRI_CONFIG_TARGET", "").strip()
    if override == "26.12":
        return True
    if override == "26.04":
        return False
    if not os.environ.get("NIRI_SOCKET"):
        return False
    try:
        cli = subprocess.run(["niri", "--version"], capture_output=True, text=True, timeout=2)
    except Exception:
        return False
    if cli.returncode != 0:
        return False
    cm = re.search(r"(\d+)\.(\d+)", (cli.stdout or "") + "\n" + (cli.stderr or ""))
    if not cm or (int(cm.group(1)), int(cm.group(2))) < (26, 12):
        return False
    try:
        msg = subprocess.run(["niri", "msg", "version"], capture_output=True, text=True, timeout=2)
    except Exception:
        return False
    mm = re.search(
        r"Compositor version:\s*(\d+)\.(\d+)",
        (msg.stdout or "") + "\n" + (msg.stderr or ""),
    )
    return bool(mm and (int(mm.group(1)), int(mm.group(2))) >= (26, 12))

WL_MIRROR_WINDOW_RULE = """
// Keep wl-mirror sharp, opaque, unfocused, and square when duplicating onto HDMI/DP.
window-rule {
    match app-id=r#"^at\\.yrlf\\.wl_mirror$"#
    opacity 1.0
    geometry-corner-radius 0
    open-focused false
}
"""


def read_vrr_modes():
    """Map output name -> configured VRR mode ("off" | "on" | "on-demand").

    Niri's IPC only reports whether VRR is currently active, which is always
    false for on-demand outputs with no matching window on screen. The mode
    itself only exists in the KDL config, so read it from there.
    """
    outputs_file = resolve_niri_section_file("config.d/15-outputs.kdl")
    if not outputs_file.exists():
        return {}

    try:
        content = outputs_file.read_text()
    except Exception:
        return {}

    modes = {}
    vrr_pattern = re.compile(r"(?m)^([ \t]*)variable-refresh-rate([^\n]*)")
    for name, block in _iter_output_blocks(content):
        structure = _kdl_structural_view(block)
        vrr = None
        for m in vrr_pattern.finditer(block):
            if structure[: m.start()].count("{") - structure[: m.start()].count("}") != 0:
                continue
            key_start = m.start() + len(m.group(1))
            if structure[key_start : key_start + len("variable-refresh-rate")] != "variable-refresh-rate":
                continue
            vrr = m
            break
        if not vrr:
            modes[name] = "off"
        else:
            vrr_rest = _strip_kdl_line_comments(vrr.group(2)).strip().rstrip(";").strip()
            if re.search(r'"fullscreen-only"', vrr_rest):
                modes[name] = "fullscreen-only"
            elif "on-demand=true" in vrr_rest:
                modes[name] = "on-demand"
            else:
                modes[name] = "on"
    return modes


def cmd_outputs():
    """Get structured output info from Niri."""
    raw, rc = run_niri("-j", "outputs")
    if rc != 0:
        print(json.dumps({"error": f"niri msg failed: {raw}"}))
        return 1

    data = json.loads(raw)
    vrr_modes = read_vrr_modes()
    result = []

    for name, out in data.items():
        modes = out.get("modes", [])
        raw_current_idx = out.get("current_mode")
        logical = out.get("logical") or {}
        enabled = out.get("logical") is not None

        res_map = {}
        preferred_mode = ""
        for i, m in enumerate(modes):
            key = f"{m['width']}x{m['height']}"
            rate = round(m["refresh_rate"] / 1000, 3)
            rate_string = f"{rate:.3f}"
            if m.get("is_preferred", False) and not preferred_mode:
                preferred_mode = f"{key}@{rate_string}"
            if key not in res_map:
                res_map[key] = {
                    "width": m["width"],
                    "height": m["height"],
                    "rates": [],
                    "preferred": m.get("is_preferred", False),
                }
            if rate not in [r["rate"] for r in res_map[key]["rates"]]:
                res_map[key]["rates"].append(
                    {
                        "rate": rate,
                        "rate_string": rate_string,
                        "mode_index": i,
                        "preferred": m.get("is_preferred", False),
                    }
                )
            elif m.get("is_preferred", False):
                res_map[key]["preferred"] = True

        if not preferred_mode and modes:
            first_m = modes[0]
            first_rate = round(first_m["refresh_rate"] / 1000, 3)
            preferred_mode = f"{first_m['width']}x{first_m['height']}@{first_rate:.3f}"

        current_mode = (
            modes[raw_current_idx]
            if isinstance(raw_current_idx, int) and 0 <= raw_current_idx < len(modes)
            else None
        )
        current_res = ""
        current_rate = 0.0
        current_rate_string = ""
        if current_mode:
            current_res = f"{current_mode['width']}x{current_mode['height']}"
            current_rate = round(current_mode["refresh_rate"] / 1000, 3)
            current_rate_string = f"{current_rate:.3f}"

        result.append(
            {
                "name": name,
                "make": out.get("make", ""),
                "model": out.get("model", ""),
                "serial": out.get("serial", ""),
                "physical_size": out.get("physical_size", [0, 0]),
                "enabled": enabled,
                "preferred_mode": preferred_mode,
                "current_resolution": current_res,
                "current_rate": current_rate,
                "current_rate_string": current_rate_string,
                "scale": logical.get("scale", 1.0),
                "transform": logical.get("transform", "Normal"),
                "position": {"x": logical.get("x", 0), "y": logical.get("y", 0)},
                "vrr_supported": out.get("vrr_supported", False),
                "vrr_enabled": out.get("vrr_enabled", False),
                "vrr_mode": vrr_modes.get(
                    name, "on" if out.get("vrr_enabled", False) else "off"
                ),
                "resolutions": list(res_map.values()),
            }
        )

    print(json.dumps(result))
    return 0


def cmd_apply_output(args):
    """Apply temporary output changes via niri msg output."""
    if len(args) < 2:
        print(json.dumps({"error": "Usage: apply-output <name> <key=value>..."}))
        return 1

    output_name = args[0]
    changes = args[1:]
    results = []

    for change in changes:
        key, _, value = change.partition("=")
        if not value:
            results.append({"key": key, "error": "missing value"})
            continue

        if key == "mode":
            out, rc = run_niri("output", output_name, "mode", value)
        elif key == "scale":
            out, rc = run_niri("output", output_name, "scale", value)
        elif key == "transform":
            out, rc = run_niri("output", output_name, "transform", value)
        elif key == "vrr":
            # niri msg syntax is `vrr [--on-demand] <on|off>`; "on-demand" is a
            # flag on top of "on", not a value the CLI accepts on its own.
            if value == "on-demand":
                out, rc = run_niri("output", output_name, "vrr", "--on-demand", "on")
            else:
                out, rc = run_niri("output", output_name, "vrr", value)
        elif key == "position":
            parts = value.split(",")
            if len(parts) == 2:
                out, rc = run_niri(
                    "output", output_name, "position", "set", parts[0], parts[1]
                )
            else:
                out, rc = run_niri("output", output_name, "position", "auto")
        elif key == "dpms":
            out, rc = run_niri("output", output_name, value)
        else:
            results.append({"key": key, "error": "unknown key"})
            continue

        results.append({"key": key, "value": value, "success": rc == 0, "output": out})

    print(json.dumps({"results": results}))
    # Return non-zero if any individual apply step failed
    any_failed = any(not r.get("success", True) for r in results)
    return 1 if any_failed else 0


def cmd_persist_output(args):
    """Write output config to KDL config.d/15-outputs.kdl using surgical edits."""
    if len(args) < 2:
        print(json.dumps({"error": "Usage: persist-output <name> <key=value>..."}))
        return 1

    output_name = args[0]
    invalid_args = [arg for arg in args[1:] if "=" not in arg or arg.startswith("=")]
    if invalid_args:
        print(
            json.dumps(
                {"error": f"Invalid output change arguments: {', '.join(invalid_args)}"}
            )
        )
        return 1

    changes = dict(arg.split("=", 1) for arg in args[1:])
    if not changes:
        print(json.dumps({"error": "No output changes provided."}))
        return 1

    allowed_keys = {"mode", "scale", "transform", "vrr", "position"}
    unknown_keys = sorted([key for key in changes.keys() if key not in allowed_keys])
    if unknown_keys:
        print(
            json.dumps({"error": f"Unknown output key(s): {', '.join(unknown_keys)}"})
        )
        return 1

    # On-demand VRR does nothing unless some window rule opts a window into it.
    if changes.get("vrr") == "on-demand":
        _ensure_vrr_window_rule()

    outputs_file = resolve_niri_section_file("config.d/15-outputs.kdl")
    outputs_file.parent.mkdir(parents=True, exist_ok=True)

    existing = outputs_file.read_text() if outputs_file.exists() else ""

    # Find existing output block for this name using brace-balanced scanning
    bounds = _find_output_block_bounds(existing, output_name)

    if bounds:
        # Surgical edit within existing block (preserves nested blocks like hot-corners/layout)
        _, inner_start, inner_end, _ = bounds
        block_content = existing[inner_start:inner_end]

        for key, value in changes.items():
            if key == "mode":
                block_content = _set_in_block(block_content, "mode", f'"{value}"')
            elif key == "scale":
                block_content = _set_in_block(block_content, "scale", value)
            elif key == "transform":
                block_content = _set_in_block(block_content, "transform", f'"{value}"')
            elif key == "vrr":
                if value == "off":
                    # Remove top-level variable-refresh-rate line(s), leaving nested blocks/strings untouched
                    structure = _kdl_structural_view(block_content)
                    vrr_rm = re.compile(r"(?m)\n?([ \t]*)variable-refresh-rate[^\n]*")
                    spans = []
                    for m in vrr_rm.finditer(block_content):
                        if structure[: m.start()].count("{") - structure[: m.start()].count("}") != 0:
                            continue
                        lead_nl = 1 if block_content[m.start() : m.start() + 1] == "\n" else 0
                        key_start = m.start() + lead_nl + len(m.group(1))
                        if structure[key_start : key_start + len("variable-refresh-rate")] != "variable-refresh-rate":
                            continue
                        spans.append((m.start(), m.end()))
                    for start, end in reversed(spans):
                        block_content = block_content[:start] + block_content[end:]
                elif value == "on-demand":
                    block_content = _set_in_block(
                        block_content, "variable-refresh-rate", "on-demand=true"
                    )
                elif value == "fullscreen-only":
                    block_content = _set_in_block(
                        block_content, "variable-refresh-rate", '"fullscreen-only"'
                    )
                else:
                    block_content = _set_in_block(
                        block_content, "variable-refresh-rate", ""
                    )
            elif key == "position":
                parts = value.split(",")
                if len(parts) == 2:
                    block_content = _set_in_block(
                        block_content, "position", f"x={parts[0]} y={parts[1]}"
                    )

        result = existing[:inner_start] + block_content + existing[inner_end:]
    else:
        # Create new output block
        lines = []
        if "mode" in changes:
            lines.append(f'    mode "{changes["mode"]}"')
        if "scale" in changes:
            lines.append(f"    scale {changes['scale']}")
        if "transform" in changes:
            lines.append(f'    transform "{changes["transform"]}"')
        if "position" in changes:
            parts = changes["position"].split(",")
            if len(parts) == 2:
                lines.append(f"    position x={parts[0]} y={parts[1]}")
        if "vrr" in changes:
            vrr_val = changes["vrr"]
            if vrr_val == "on-demand":
                lines.append("    variable-refresh-rate on-demand=true")
            elif vrr_val == "fullscreen-only":
                lines.append('    variable-refresh-rate "fullscreen-only"')
            elif vrr_val != "off":
                lines.append("    variable-refresh-rate")

        new_block = f'output "{output_name}" {{\n' + "\n".join(lines) + "\n}"

        if existing.strip():
            result = existing.rstrip() + "\n\n" + new_block + "\n"
        else:
            result = new_block + "\n"

    return _write_validated(outputs_file, result)


def cmd_persist_layout(args):
    """Persist a complete connected-output layout in one validated write.

    The Settings drag surface sends every connected output position, not only the
    monitor that moved. Niri re-runs automatic placement whenever the output
    configuration changes, so a durable multi-monitor layout must make every
    connected position explicit together.
    """
    if len(args) != 1:
        print(json.dumps({"error": "Usage: persist-layout <json-object>"}))
        return 1

    try:
        layout = json.loads(args[0])
    except Exception as e:
        print(json.dumps({"error": f"Invalid layout JSON: {e}"}))
        return 1

    if not isinstance(layout, dict) or not layout:
        print(json.dumps({"error": "Layout must be a non-empty object."}))
        return 1

    normalized = {}
    for output_name, position in layout.items():
        if not isinstance(output_name, str) or not output_name:
            print(json.dumps({"error": "Every output must have a non-empty name."}))
            return 1
        if not isinstance(position, dict) or "x" not in position or "y" not in position:
            print(json.dumps({"error": f"Missing x/y position for {output_name}."}))
            return 1
        try:
            x = int(position["x"])
            y = int(position["y"])
        except (TypeError, ValueError):
            print(json.dumps({"error": f"Invalid x/y position for {output_name}."}))
            return 1
        normalized[output_name] = (x, y)

    outputs_file = resolve_niri_section_file("config.d/15-outputs.kdl")
    outputs_file.parent.mkdir(parents=True, exist_ok=True)
    result = outputs_file.read_text() if outputs_file.exists() else ""

    for output_name, (x, y) in normalized.items():
        bounds = _find_output_block_bounds(result, output_name)
        if bounds:
            _, inner_start, inner_end, _ = bounds
            block_content = _set_in_block(
                result[inner_start:inner_end], "position", f"x={x} y={y}"
            )
            result = result[:inner_start] + block_content + result[inner_end:]
            continue

        new_block = f'output "{output_name}" {{\n    position x={x} y={y}\n}}'
        if result.strip():
            result = result.rstrip() + "\n\n" + new_block + "\n"
        else:
            result = new_block + "\n"

    return _write_validated(outputs_file, result)


def _ensure_vrr_window_rule():
    """Add the default on-demand VRR window rule if no rule opts into VRR yet.

    Best-effort: a failure here still leaves the output change persistable, and
    an unmatched VRR window rule is inert on its own.
    """
    rules_file = resolve_niri_section_file("config.d/30-window-rules.kdl")
    existing = rules_file.read_text() if rules_file.exists() else ""

    if re.search(r"^\s*variable-refresh-rate\b", existing, re.MULTILINE):
        return

    rules_file.parent.mkdir(parents=True, exist_ok=True)
    backup = existing if rules_file.exists() else None
    snippet = VRR_FULLSCREEN_ONLY_RULE if _niri_v2612_live_compositor_active() else VRR_WINDOW_RULE
    rules_file.write_text(existing.rstrip() + "\n" + snippet)

    valid, _ = _validate_config()
    if not valid:
        if backup is not None:
            rules_file.write_text(backup)
        else:
            rules_file.unlink(missing_ok=True)


def cmd_ensure_mirror_rule():
    """Ensure existing Niri configs have the at.yrlf.wl_mirror rule (idempotent)."""
    rules_file = resolve_niri_section_file("config.d/30-window-rules.kdl")
    candidates = [rules_file, get_niri_config_path(), get_niri_config_dir() / "config.d/90-user-extra.kdl"]
    for path in candidates:
        if path.exists():
            try:
                text = path.read_text()
            except Exception:
                continue
            if re.search(r"^\s*match\b[^\n]*wl_mirror", text, re.MULTILINE):
                print(json.dumps({"success": True, "changed": False, "file": str(rules_file)}))
                return 0

    existing = rules_file.read_text() if rules_file.exists() else ""
    rules_file.parent.mkdir(parents=True, exist_ok=True)
    updated = (existing.rstrip() + "\n" + WL_MIRROR_WINDOW_RULE) if existing.strip() else WL_MIRROR_WINDOW_RULE.lstrip()
    rc = _write_validated(rules_file, updated, silent=True)
    if rc != 0:
        print(json.dumps({"success": False, "changed": False, "error": "Validation failed while adding wl-mirror rule."}))
        return 1
    print(json.dumps({"success": True, "changed": True, "file": str(rules_file)}))
    return 0


def _set_in_block(block_content, key, value):
    """Set a top-level key=value inside a KDL block, preserving nested blocks and other content.
    If a depth-0 key exists, replace that line. If not, append it."""
    # Escape key for regex (handles hyphens). Anchored to line start and gated
    # on _kdl_structural_view depth-0 so nested blocks, comments, and strings
    # mentioning the key are never edited.
    escaped = re.escape(key)
    pattern = re.compile(rf"(?m)^([ \t]*){escaped}(?:[ \t]+[^\n]*)?[ \t]*;?[ \t]*$")
    structure = _kdl_structural_view(block_content)
    for m in pattern.finditer(block_content):
        if structure[: m.start()].count("{") - structure[: m.start()].count("}") != 0:
            continue
        key_start = m.start() + len(m.group(1))
        if structure[key_start : key_start + len(key)] != key:
            continue
        replacement = f"{m.group(1)}{key} {value}" if value else f"{m.group(1)}{key}"
        return block_content[: m.start()] + replacement + block_content[m.end() :]

    # Append
    indent = "    "
    if value:
        return block_content.rstrip() + f"\n{indent}{key} {value}\n"
    else:
        return block_content.rstrip() + f"\n{indent}{key}\n"


# ─── Input ────────────────────────────────────────────────────────────


def cmd_get_input():
    """Read current input config from KDL file."""
    input_file = resolve_niri_section_file("config.d/10-input-and-cursor.kdl")

    result = {
        "keyboard": {
            "layout": "us",
            "variant": "",
            "options": "",
            "track_layout": "global",
            "repeat_delay": 250,
            "repeat_rate": 50,
            "numlock": False,
        },
        "touchpad": {
            "off": False,
            "tap": True,
            "natural_scroll": False,
            "dwt": False,
            "dwtp": False,
            "drag_lock": False,
            "disabled_on_external_mouse": False,
            "left_handed": False,
            "middle_emulation": False,
            "accel_profile": "adaptive",
            "accel_speed": 0.0,
            "tap_button_map": "left-right-middle",
            "click_method": "button-areas",
            "scroll_method": "two-finger",
            "scroll_button_lock": False,
        },
        "mouse": {
            "natural_scroll": False,
            "left_handed": False,
            "middle_emulation": False,
            "scroll_button_lock": False,
            "accel_profile": "flat",
            "accel_speed": 0.0,
            "scroll_method": "no-scroll",
        },
        "trackpoint": {
            "natural_scroll": False,
            "left_handed": False,
            "middle_emulation": False,
            "scroll_button_lock": False,
            "accel_profile": "flat",
            "accel_speed": 0.0,
            "scroll_method": "on-button-down",
        },
        "cursor": {
            "theme": "capitaine-cursors-light",
            "size": 24,
            "hide_when_typing": True,
        },
        "general": {
            "disable_power_key_handling": False,
            "warp_mouse_to_focus": False,
            "warp_mouse_to_focus_mode": "separate",
            "focus_follows_mouse": False,
            "focus_follows_mouse_max_scroll": 0,
            "workspace_auto_back_and_forth": False,
            "mod_key": "Super",
            "mod_key_nested": "Alt",
        },
    }

    if not input_file.exists():
        print(json.dumps(result))
        return 0

    content = _strip_kdl_line_comments(input_file.read_text())

    # Extract subsections — handle nested braces properly
    input_block = _extract_block(content, "input", top_level=True)
    cursor_block = _extract_block(content, "cursor", top_level=True)

    if input_block:
        kb_block = _extract_block(input_block, "keyboard")
        tp_block = _extract_block(input_block, "touchpad")
        mouse_block = _extract_block(input_block, "mouse")
        trackpoint_block = _extract_block(input_block, "trackpoint")

        # Keyboard
        if kb_block:
            xkb_block = _extract_block(kb_block, "xkb")
            if xkb_block:
                m = re.search(r'^[ \t]*layout\s+"([^"]*)"', xkb_block, re.MULTILINE)
                if m:
                    result["keyboard"]["layout"] = m.group(1)
                m = re.search(r'^[ \t]*variant\s+"([^"]*)"', xkb_block, re.MULTILINE)
                if m:
                    result["keyboard"]["variant"] = m.group(1)
                m = re.search(r'^[ \t]*options\s+"([^"]*)"', xkb_block, re.MULTILINE)
                if m:
                    result["keyboard"]["options"] = m.group(1)
            m = re.search(r"repeat-delay\s+(\d+)", kb_block)
            if m:
                result["keyboard"]["repeat_delay"] = int(m.group(1))
            m = re.search(r"repeat-rate\s+(\d+)", kb_block)
            if m:
                result["keyboard"]["repeat_rate"] = int(m.group(1))
            m = re.search(r'track-layout\s+"([^"]*)"', kb_block)
            if m:
                result["keyboard"]["track_layout"] = m.group(1)
            # numlock is a standalone flag
            result["keyboard"]["numlock"] = bool(
                re.search(r"^\s*numlock\s*$", kb_block, re.MULTILINE)
            )

        # Touchpad
        if tp_block:
            result["touchpad"]["off"] = bool(
                re.search(r"^\s*off(?:\s+true)?\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["tap"] = bool(
                re.search(r"^\s*tap\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["natural_scroll"] = bool(
                re.search(r"^\s*natural-scroll\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["dwt"] = bool(
                re.search(r"^\s*dwt\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["dwtp"] = bool(
                re.search(r"^\s*dwtp\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["drag_lock"] = bool(
                re.search(r"^\s*drag-lock\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["disabled_on_external_mouse"] = bool(
                re.search(
                    r"^\s*disabled-on-external-mouse\s*$",
                    tp_block,
                    re.MULTILINE,
                )
            )
            result["touchpad"]["left_handed"] = bool(
                re.search(r"^\s*left-handed\s*$", tp_block, re.MULTILINE)
            )
            result["touchpad"]["middle_emulation"] = bool(
                re.search(r"^\s*middle-emulation\s*$", tp_block, re.MULTILINE)
            )
            m = re.search(r'accel-profile\s+"([^"]*)"', tp_block)
            if m:
                result["touchpad"]["accel_profile"] = m.group(1)
            m = re.search(r"accel-speed\s+([\d.-]+)", tp_block)
            if m:
                result["touchpad"]["accel_speed"] = float(m.group(1))
            m = re.search(r'tap-button-map\s+"([^"]*)"', tp_block)
            if m:
                result["touchpad"]["tap_button_map"] = m.group(1)
            m = re.search(r'click-method\s+"([^"]*)"', tp_block)
            if m:
                result["touchpad"]["click_method"] = m.group(1)
            m = re.search(r'scroll-method\s+"([^"]*)"', tp_block)
            if m:
                result["touchpad"]["scroll_method"] = m.group(1)
            result["touchpad"]["scroll_button_lock"] = bool(
                re.search(r"^\s*scroll-button-lock\s*$", tp_block, re.MULTILINE)
            )

        # Mouse
        if mouse_block:
            m = re.search(r'accel-profile\s+"([^"]*)"', mouse_block)
            if m:
                result["mouse"]["accel_profile"] = m.group(1)
            result["mouse"]["natural_scroll"] = bool(
                re.search(r"^\s*natural-scroll\s*$", mouse_block, re.MULTILINE)
            )
            m = re.search(r"accel-speed\s+([\d.-]+)", mouse_block)
            if m:
                result["mouse"]["accel_speed"] = float(m.group(1))
            m = re.search(r'scroll-method\s+"([^"]*)"', mouse_block)
            if m:
                result["mouse"]["scroll_method"] = m.group(1)
            result["mouse"]["left_handed"] = bool(
                re.search(r"^\s*left-handed\s*$", mouse_block, re.MULTILINE)
            )
            result["mouse"]["middle_emulation"] = bool(
                re.search(r"^\s*middle-emulation\s*$", mouse_block, re.MULTILINE)
            )
            result["mouse"]["scroll_button_lock"] = bool(
                re.search(r"^\s*scroll-button-lock\s*$", mouse_block, re.MULTILINE)
            )

        # Trackpoint
        if trackpoint_block:
            m = re.search(r'accel-profile\s+"([^"]*)"', trackpoint_block)
            if m:
                result["trackpoint"]["accel_profile"] = m.group(1)
            result["trackpoint"]["natural_scroll"] = bool(
                re.search(r"^\s*natural-scroll\s*$", trackpoint_block, re.MULTILINE)
            )
            m = re.search(r"accel-speed\s+([\d.-]+)", trackpoint_block)
            if m:
                result["trackpoint"]["accel_speed"] = float(m.group(1))
            m = re.search(r'scroll-method\s+"([^"]*)"', trackpoint_block)
            if m:
                result["trackpoint"]["scroll_method"] = m.group(1)
            result["trackpoint"]["left_handed"] = bool(
                re.search(r"^\s*left-handed\s*$", trackpoint_block, re.MULTILINE)
            )
            result["trackpoint"]["middle_emulation"] = bool(
                re.search(r"^\s*middle-emulation\s*$", trackpoint_block, re.MULTILINE)
            )
            result["trackpoint"]["scroll_button_lock"] = bool(
                re.search(r"^\s*scroll-button-lock\s*$", trackpoint_block, re.MULTILINE)
            )

        result["general"]["disable_power_key_handling"] = bool(
            re.search(r"^\s*disable-power-key-handling\s*$", input_block, re.MULTILINE)
        )
        result["general"]["workspace_auto_back_and_forth"] = bool(
            re.search(
                r"^\s*workspace-auto-back-and-forth\s*$",
                input_block,
                re.MULTILINE,
            )
        )

        m = re.search(r'^\s*mod-key\s+"([^"]*)"', input_block, re.MULTILINE)
        if m:
            result["general"]["mod_key"] = m.group(1)

        m = re.search(r'^\s*mod-key-nested\s+"([^"]*)"', input_block, re.MULTILINE)
        if m:
            result["general"]["mod_key_nested"] = m.group(1)

        m = re.search(
            r'^\s*warp-mouse-to-focus(?:\s+mode="([^"]*)")?\s*$',
            input_block,
            re.MULTILINE,
        )
        if m:
            result["general"]["warp_mouse_to_focus"] = True
            result["general"]["warp_mouse_to_focus_mode"] = m.group(1) or "separate"

        m = re.search(
            r'^\s*focus-follows-mouse(?:\s+max-scroll-amount="(\d+)%")?\s*$',
            input_block,
            re.MULTILINE,
        )
        if m:
            result["general"]["focus_follows_mouse"] = True
            if m.group(1):
                result["general"]["focus_follows_mouse_max_scroll"] = int(m.group(1))

    # Cursor (top-level section, not inside input)
    if cursor_block:
        m = re.search(r'xcursor-theme\s+"([^"]*)"', cursor_block)
        if m:
            result["cursor"]["theme"] = m.group(1)
        m = re.search(r"xcursor-size\s+(\d+)", cursor_block)
        if m:
            result["cursor"]["size"] = int(m.group(1))
        result["cursor"]["hide_when_typing"] = bool(
            re.search(r"^\s*hide-when-typing\s*$", cursor_block, re.MULTILINE)
        )

    print(json.dumps(result))
    return 0


def _extract_block(content, section_name, top_level=False):
    """Extract the content of a top-level block { ... } handling nested braces.
    Returns the content BETWEEN the outermost braces, or None."""
    bounds = _find_block_bounds(content, section_name, top_level=top_level)
    if not bounds:
        return None

    _, inner_start, inner_end, _ = bounds
    return content[inner_start:inner_end]


def _find_block_bounds(content, section_name, top_level=False):
    structure = _kdl_structural_view(content)
    pattern = re.compile(rf"^[ \t]*{re.escape(section_name)}[ \t]*\{{", re.MULTILINE)
    for match in pattern.finditer(structure):
        if top_level and _brace_depth_before(structure, match.start()) != 0:
            continue

        inner_start = match.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1

        if depth == 0:
            return match.start(), inner_start, i - 1, i

    return None


def _brace_depth_before(content, pos):
    structure = _kdl_structural_view(content)
    return structure[:pos].count("{") - structure[:pos].count("}")


def _raw_string_start(content, index):
    """If content[index:] starts a KDL raw string (r"...", r#"..."#, ...),
    return (hash_count, after_opening_quote_index); otherwise None."""
    if content[index] != "r":
        return None
    if index > 0 and (content[index - 1].isalnum() or content[index - 1] in ("_", "-")):
        return None
    j = index + 1
    while j < len(content) and content[j] == "#":
        j += 1
    if j < len(content) and content[j] == '"':
        return j - (index + 1), j + 1
    return None


def _kdl_structural_view(content):
    """Keep structural braces and line positions, masking strings, raw strings, and // or /* */ comments."""
    view = []
    in_string = False
    escaped = False
    raw_hashes = -1
    in_comment = False
    block_depth = 0
    i = 0
    length = len(content)
    while i < length:
        char = content[i]
        nxt = content[i + 1] if i + 1 < length else ""
        if in_comment:
            if char == "\n":
                in_comment = False
                view.append("\n")
            else:
                view.append(" ")
            i += 1
        elif block_depth > 0:
            if char == "/" and nxt == "*":
                block_depth += 1
                view.append("  ")
                i += 2
            elif char == "*" and nxt == "/":
                block_depth -= 1
                view.append("  ")
                i += 2
            else:
                view.append("\n" if char == "\n" else " ")
                i += 1
        elif raw_hashes >= 0:
            if char == '"' and content[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                view.extend(" " * (1 + raw_hashes))
                i += 1 + raw_hashes
                raw_hashes = -1
            else:
                view.append("\n" if char == "\n" else " ")
                i += 1
        elif in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            view.append("\n" if char == "\n" else " ")
            i += 1
        else:
            raw = _raw_string_start(content, i)
            if raw is not None:
                raw_hashes, next_i = raw
                view.extend(" " * (next_i - i))
                i = next_i
            elif char == '"':
                in_string = True
                view.append(" ")
                i += 1
            elif char == "/" and nxt == "/":
                in_comment = True
                view.append("  ")
                i += 2
            elif char == "/" and nxt == "*":
                block_depth = 1
                view.append("  ")
                i += 2
            else:
                view.append(char)
                i += 1
    return "".join(view)


def _kdl_top_level_statements(block_content):
    """Yield trimmed top-level KDL statements (depth 0), splitting on newlines and semicolons."""
    view = _kdl_structural_view(block_content)
    depth = 0
    buf = []
    for ch in view:
        if ch == "{":
            if depth == 0:
                stmt = "".join(buf).strip()
                if stmt:
                    yield stmt
                buf = []
            depth += 1
        elif ch == "}":
            depth = max(0, depth - 1)
        elif depth == 0 and ch in ("\n", ";"):
            stmt = "".join(buf).strip()
            if stmt:
                yield stmt
            buf = []
        elif depth == 0:
            buf.append(ch)
    if depth == 0:
        stmt = "".join(buf).strip()
        if stmt:
            yield stmt


def _has_top_level_flag(block_content, flag_name):
    for stmt in _kdl_top_level_statements(block_content):
        if stmt == flag_name or stmt == f"{flag_name} true":
            return True
    return False


def _strip_kdl_line_comments(content):
    """Remove // and /* */ comments while preserving quoted strings, KDL raw strings, and line structure."""
    out = []
    in_string = False
    escaped = False
    raw_hashes = -1
    in_comment = False
    block_depth = 0
    i = 0
    length = len(content)
    while i < length:
        ch = content[i]
        nxt = content[i + 1] if i + 1 < length else ""
        if in_comment:
            if ch == "\n":
                in_comment = False
                out.append("\n")
            i += 1
        elif block_depth > 0:
            if ch == "/" and nxt == "*":
                block_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_depth -= 1
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        elif raw_hashes >= 0:
            if ch == '"' and content[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                out.append(content[i : i + 1 + raw_hashes])
                i += 1 + raw_hashes
                raw_hashes = -1
            else:
                out.append(ch)
                i += 1
        elif in_string:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
            i += 1
        else:
            raw = _raw_string_start(content, i)
            if raw is not None:
                raw_hashes, next_i = raw
                out.append(content[i:next_i])
                i = next_i
            elif ch == '"':
                in_string = True
                out.append(ch)
                i += 1
            elif ch == "/" and nxt == "/":
                in_comment = True
                i += 2
            elif ch == "/" and nxt == "*":
                block_depth = 1
                i += 2
            else:
                out.append(ch)
                i += 1
    return "".join(out)


def _flatten_niri_config(path, seen=None):
    """Expand active include directives in-place for read-only config inspection."""
    if seen is None:
        seen = set()

    try:
        resolved = path.expanduser().resolve()
    except Exception:
        resolved = path.expanduser()
    if resolved in seen or not resolved.exists():
        return ""
    seen.add(resolved)

    try:
        content = resolved.read_text()
    except Exception:
        return ""

    chunks = []
    for line in content.splitlines(keepends=True):
        inc_target = _parse_include_directive(line)
        if not inc_target:
            chunks.append(line)
            continue

        include_pattern = os.path.expandvars(os.path.expanduser(inc_target))
        if not os.path.isabs(include_pattern):
            include_pattern = str(resolved.parent / include_pattern)
        for included in sorted(glob.glob(include_pattern)):
            nested = _flatten_niri_config(Path(included), seen)
            chunks.append(nested)
            if nested and not nested.endswith("\n"):
                chunks.append("\n")
    return "".join(chunks)


def _iter_output_blocks(content):
    structure = _kdl_structural_view(content)
    pattern = re.compile(r'(?m)^[ \t]*output\s+"([^"]+)"\s*\{')
    for match in pattern.finditer(content):
        if structure[match.end() - 1] != "{":
            continue
        if not structure[match.start() : match.end()].lstrip().startswith("output"):
            continue
        if structure[: match.start()].count("{") - structure[: match.start()].count("}") != 0:
            continue
        inner_start = match.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1
        if depth == 0:
            yield match.group(1), content[inner_start:i - 1]


def _find_output_block_bounds(content, output_name):
    """Return (block_start, inner_start, inner_end, block_end) for a top-level output.

    Unlike the legacy regex-only output writer this keeps nested per-output blocks
    (hot-corners, layout, etc.) intact while changing the outer position.
    """
    structure = _kdl_structural_view(content)
    pattern = re.compile(
        rf'(?m)^[ \t]*output\s+"{re.escape(output_name)}"\s*\{{'
    )
    for match in pattern.finditer(content):
        if structure[match.end() - 1] != "{":
            continue
        if not structure[match.start() : match.end()].lstrip().startswith("output"):
            continue
        if structure[: match.start()].count("{") - structure[: match.start()].count("}") != 0:
            continue
        inner_start = match.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1
        if depth == 0:
            return match.start(), inner_start, i - 1, i
    return None


def _parse_hot_corner_block(block):
    if block is None:
        return None

    entries = []
    for raw in block.splitlines():
        token = raw.strip()
        if token in {"off", "top-left", "top-right", "bottom-left", "bottom-right"}:
            entries.append(token)
    if "off" in entries:
        return []

    mapping = {
        "top-left": "topLeft",
        "top-right": "topRight",
        "bottom-left": "bottomLeft",
        "bottom-right": "bottomRight",
    }
    corners = [mapping[token] for token in entries if token in mapping]
    return corners if corners else ["topLeft"]


def cmd_get_hot_corners():
    """Read effective Niri overview hot corners without mutating compositor config."""
    flattened = _strip_kdl_line_comments(_flatten_niri_config(get_niri_config_path()))

    gestures = _extract_block(flattened, "gestures", top_level=True)
    global_block = _extract_block(gestures, "hot-corners", top_level=True) if gestures is not None else None
    global_corners = _parse_hot_corner_block(global_block)
    if global_corners is None:
        global_corners = ["topLeft"]

    configured_overrides = {}
    for output_name, output_block in _iter_output_blocks(flattened):
        override = _parse_hot_corner_block(
            _extract_block(output_block, "hot-corners", top_level=True)
        )
        if override is not None:
            configured_overrides[output_name] = override

    effective = {}
    raw_outputs, rc = run_niri("-j", "outputs")
    if rc == 0:
        try:
            output_data = json.loads(raw_outputs)
        except Exception:
            output_data = {}
        for connector, data in output_data.items():
            aliases = {connector}
            identity = " ".join(
                str(data.get(key, "")).strip()
                for key in ("make", "model", "serial")
                if str(data.get(key, "")).strip()
            ).strip()
            if identity:
                aliases.add(identity)

            override = None
            for alias in aliases:
                if alias in configured_overrides:
                    override = configured_overrides[alias]
            effective[connector] = list(global_corners if override is None else override)

    print(json.dumps({
        "global": global_corners,
        "overrides": configured_overrides,
        "effective": effective,
    }))
    return 0


# ─── Layout ───────────────────────────────────────────────────────────


def cmd_get_layout():
    """Read current layout config from KDL file."""
    layout_file = resolve_niri_section_file("config.d/20-layout-and-overview.kdl")

    result = {
        "gaps": 25,
        "center_focused": "never",
        "always_center_single_column": True,
        "empty_workspace_above_first": False,
        "default_column_display": "normal",
        "border": {
            "enabled": False,
            "width": 4,
            "active_color": "#707070",
            "inactive_color": "#d0d0d0",
            "urgent_color": "#cc4444",
        },
        "focus_ring": {
            "enabled": False,
            "width": 1,
            "active_color": "#808080",
            "inactive_color": "#505050",
        },
        "shadow": {
            "enabled": True,
            "softness": 30,
            "spread": 5,
            "offset_x": 0,
            "offset_y": 5,
            "color": "#0007",
        },
        "struts": {"left": 0, "right": 0, "top": 0, "bottom": 0},
        "overview_zoom": 0.75,
    }

    if not layout_file.exists():
        print(json.dumps(result))
        return 0

    content = _strip_kdl_line_comments(layout_file.read_text())
    layout_block = _extract_block(content, "layout", top_level=True)

    if layout_block:
        m = re.search(r"gaps\s+([\d.]+)", layout_block)
        if m:
            result["gaps"] = int(float(m.group(1)))

        m = re.search(r'center-focused-column\s+"([^"]*)"', layout_block)
        if m:
            result["center_focused"] = m.group(1)

        result["always_center_single_column"] = (
            result["center_focused"] == "always"
            or bool(
                re.search(
                    r"^\s*always-center-single-column(?:\s+true)?\s*;?\s*$",
                    layout_block,
                    re.MULTILINE,
                )
            )
        )
        result["empty_workspace_above_first"] = bool(
            re.search(
                r"^\s*empty-workspace-above-first(?:\s+true)?\s*;?\s*$",
                layout_block,
                re.MULTILINE,
            )
        )

        m = re.search(r'default-column-display\s+"([^"]*)"', layout_block)
        if m:
            result["default_column_display"] = m.group(1)

        # Subsections with on/off flags
        for section in ["border", "focus-ring", "shadow"]:
            block = _extract_block(layout_block, section)
            if block is not None:
                py_key = section.replace("-", "_")
                # "off" on its own line means disabled
                has_off = bool(re.search(r"^\s*off\s*$", block, re.MULTILINE))
                result[py_key]["enabled"] = not has_off
                m = re.search(r"width\s+(\d+)", block)
                if m and "width" in result[py_key]:
                    result[py_key]["width"] = int(m.group(1))
                # Parse color properties (border, focus-ring, shadow)
                for color_key in [
                    "active-color",
                    "inactive-color",
                    "urgent-color",
                    "color",
                ]:
                    m = re.search(rf'{re.escape(color_key)}\s+"([^"]*)"', block)
                    if m:
                        py_color_key = color_key.replace("-", "_")
                        if py_color_key in result[py_key]:
                            result[py_key][py_color_key] = m.group(1)

                if py_key == "shadow":
                    for setting in ["softness", "spread"]:
                        m = re.search(rf"{setting}\s+([\d.-]+)", block)
                        if m:
                            result[py_key][setting] = int(float(m.group(1)))
                    m = re.search(r"offset\s+x=([\d.-]+)\s+y=([\d.-]+)", block)
                    if m:
                        result[py_key]["offset_x"] = int(float(m.group(1)))
                        result[py_key]["offset_y"] = int(float(m.group(2)))

        # Struts
        struts_block = _extract_block(layout_block, "struts")
        if struts_block:
            for edge in ["left", "right", "top", "bottom"]:
                m = re.search(rf"{edge}\s+(\d+)", struts_block)
                if m:
                    result["struts"][edge] = int(m.group(1))

    overview_block = _extract_block(content, "overview", top_level=True)
    if overview_block:
        m = re.search(r"zoom\s+([\d.]+)", overview_block)
        if m:
            result["overview_zoom"] = float(m.group(1))

    print(json.dumps(result))
    return 0


# ─── Animations ───────────────────────────────────────────────────────


ANIMATION_TYPES = [
    "workspace-switch",
    "window-open",
    "window-close",
    "horizontal-view-movement",
    "window-movement",
    "window-resize",
    "config-notification-open-close",
    "exit-confirmation-open-close",
    "screenshot-ui-open",
    "overview-open-close",
    "recent-windows-close",
]

ANIMATION_DEFAULTS = {
    "workspace-switch": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "window-open": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "window-close": {
        "mode": "spring",
        "damping_ratio": 0.18,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "horizontal-view-movement": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "window-movement": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 900,
        "epsilon": 0.0001,
    },
    "window-resize": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "config-notification-open-close": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "exit-confirmation-open-close": {
        "mode": "spring",
        "damping_ratio": 0.6,
        "stiffness": 500,
        "epsilon": 0.01,
    },
    "screenshot-ui-open": {
        "mode": "spring",
        "damping_ratio": 0.98,
        "stiffness": 300,
        "epsilon": 0.0001,
    },
    "overview-open-close": {
        "mode": "spring",
        "damping_ratio": 1.0,
        "stiffness": 800,
        "epsilon": 0.0001,
    },
    "recent-windows-close": {
        "mode": "spring",
        "damping_ratio": 1.0,
        "stiffness": 800,
        "epsilon": 0.001,
    },
}


ABYSS_LIQUID_TRANSITION_MARKER = "alis:window-transition=abyss-liquid"
FADE_TRANSITION_MARKER = "alis:window-transition=fade"
ABYSS_LIQUID_SHADER_DIR = Path(__file__).resolve().parents[1] / "defaults" / "niri" / "shaders"
_OPEN_SCREEN_WIDTH_RE = re.compile(
    r"(float[ \t]+abyss_open_screen_width[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)"
    r"([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*;[ \t]*\})"
)
_OPEN_SCREEN_HEIGHT_RE = re.compile(
    r"(float[ \t]+abyss_open_screen_height[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)"
    r"([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*;[ \t]*\})"
)
_BOTTOM_EDGE_INSET_RE = re.compile(
    r"(float[ \t]+abyss_bottom_edge_inset[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)"
    r"([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*;[ \t]*\})"
)
_LIQUID_SURFACE_RE = re.compile(
    r"(vec3[ \t]+abyss_theme_surface[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+vec3\([ \t]*)"
    r"([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*\)[ \t]*;[ \t]*\})"
)
_LIQUID_ACCENT_RE = re.compile(
    r"(vec3[ \t]+abyss_theme_accent[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+vec3\([ \t]*)"
    r"([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*\)[ \t]*;[ \t]*\})"
)
_LIQUID_OPACITY_RE = re.compile(
    r"(float[ \t]+abyss_theme_surface_opacity[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)"
    r"([0-9]+(?:\.[0-9]+)?)"
    r"([ \t]*;[ \t]*\})"
)


def _load_abyss_liquid_shader(anim_type):
    filename = "abyss-liquid-open.glsl" if anim_type == "window-open" else "abyss-liquid-close.glsl"
    return (ABYSS_LIQUID_SHADER_DIR / filename).read_text(encoding="utf-8").strip("\n")


def _load_fade_shader(anim_type):
    filename = "fade-open.glsl" if anim_type == "window-open" else "fade-close.glsl"
    return (ABYSS_LIQUID_SHADER_DIR / filename).read_text(encoding="utf-8").strip("\n")


def _validate_open_screen_width_value(value):
    text = str(value).strip()
    if not text or "_" in text:
        return None
    try:
        val = float(text)
    except ValueError:
        return None
    if not math.isfinite(val):
        return None
    if val == 0.0:
        return 0.0
    if 320.0 <= val <= 16384.0:
        return val
    return None


def _parse_open_screen_width(open_block):
    if not open_block:
        return 0.0
    m = _OPEN_SCREEN_WIDTH_RE.search(open_block)
    if not m:
        return 0.0
    parsed = _validate_open_screen_width_value(m.group(2))
    return parsed if parsed is not None else 0.0


def _apply_open_screen_width_to_shader(shader, width):
    clean = 0.0 if width == 0.0 else width
    literal = f"{clean:.1f}"
    return _OPEN_SCREEN_WIDTH_RE.sub(
        lambda m: f"{m.group(1)}{literal}{m.group(3)}",
        shader,
        count=1,
    )


def _validate_open_screen_height_value(value):
    text = str(value).strip()
    if not text or "_" in text:
        return None
    try:
        val = float(text)
    except ValueError:
        return None
    if not math.isfinite(val):
        return None
    if val == 0.0:
        return 0.0
    if 240.0 <= val <= 16384.0:
        return val
    return None


def _parse_open_screen_height(open_block):
    if not open_block:
        return 0.0
    m = _OPEN_SCREEN_HEIGHT_RE.search(open_block)
    if not m:
        return 0.0
    parsed = _validate_open_screen_height_value(m.group(2))
    return parsed if parsed is not None else 0.0


def _apply_open_screen_height_to_shader(shader, height):
    clean = 0.0 if height == 0.0 else height
    literal = f"{clean:.1f}"
    return _OPEN_SCREEN_HEIGHT_RE.sub(
        lambda m: f"{m.group(1)}{literal}{m.group(3)}",
        shader,
        count=1,
    )


def _validate_bottom_edge_inset_value(value):
    text = str(value).strip()
    if not text or "_" in text:
        return None
    try:
        val = float(text)
    except ValueError:
        return None
    if not math.isfinite(val):
        return None
    if 0.0 <= val <= 160.0:
        return 0.0 if val == 0.0 else val
    return None


def _parse_bottom_edge_inset(open_block, close_block):
    for block in (open_block, close_block):
        if not block:
            continue
        m = _BOTTOM_EDGE_INSET_RE.search(block)
        if m:
            parsed = _validate_bottom_edge_inset_value(m.group(2))
            if parsed is not None:
                return parsed
    return 0.0


def _apply_bottom_edge_inset_to_shader(shader, inset):
    clean = 0.0 if inset == 0.0 else inset
    literal = f"{clean:.1f}"
    return _BOTTOM_EDGE_INSET_RE.sub(
        lambda m: f"{m.group(1)}{literal}{m.group(3)}",
        shader,
        count=1,
    )


def _parse_hex6_color(token):
    s = str(token).strip()
    if s.startswith("#"):
        s = s[1:]
    if len(s) != 6 or any(ch not in "0123456789abcdefABCDEF" for ch in s):
        return None
    return "#" + s.lower()


def _validate_liquid_theme_value(value):
    parts = str(value).split(",")
    if len(parts) != 2:
        return None
    surface_hex = _parse_hex6_color(parts[0])
    accent_hex = _parse_hex6_color(parts[1])
    if not surface_hex or not accent_hex:
        return None
    return (surface_hex, accent_hex)


def _hex_to_vec3_literal(hex6):
    raw = hex6[1:]
    r = int(raw[0:2], 16) / 255.0
    g = int(raw[2:4], 16) / 255.0
    b = int(raw[4:6], 16) / 255.0
    return f"{r:.3f}, {g:.3f}, {b:.3f}"


def _vec3_to_hex(r_str, g_str, b_str):
    vals = []
    for tok in (r_str, g_str, b_str):
        try:
            v = float(tok)
        except ValueError:
            return None
        if not math.isfinite(v) or v < 0.0 or v > 1.0:
            return None
        byte_val = max(0, min(255, int(math.floor(v * 255.0 + 0.5))))
        vals.append(byte_val)
    return f"#{vals[0]:02x}{vals[1]:02x}{vals[2]:02x}"


def _parse_liquid_theme_colors(open_block, close_block):
    surface_hex = ""
    accent_hex = ""
    for block in (open_block, close_block):
        if not block:
            continue
        if not surface_hex:
            sm = _LIQUID_SURFACE_RE.search(block)
            if sm:
                parsed = _vec3_to_hex(sm.group(2), sm.group(3), sm.group(4))
                if parsed:
                    surface_hex = parsed
        if not accent_hex:
            am = _LIQUID_ACCENT_RE.search(block)
            if am:
                parsed = _vec3_to_hex(am.group(2), am.group(3), am.group(4))
                if parsed:
                    accent_hex = parsed
    return (surface_hex, accent_hex)


def _apply_liquid_theme_to_shader(shader, surface_hex="", accent_hex=""):
    out = shader
    if surface_hex:
        surf_lit = _hex_to_vec3_literal(surface_hex)
        out = _LIQUID_SURFACE_RE.sub(lambda m: f"{m.group(1)}{surf_lit}{m.group(5)}", out, count=1)
    if accent_hex:
        acc_lit = _hex_to_vec3_literal(accent_hex)
        out = _LIQUID_ACCENT_RE.sub(lambda m: f"{m.group(1)}{acc_lit}{m.group(5)}", out, count=1)
    return out


def _validate_liquid_opacity_value(value):
    text = str(value).strip()
    if not text or "_" in text:
        return None
    try:
        val = float(text)
    except ValueError:
        return None
    if not math.isfinite(val):
        return None
    if 0.0 <= val <= 1.0:
        return 0.0 if val == 0.0 else round(val, 3)
    return None


def _parse_liquid_opacity(open_block, close_block):
    for block in (open_block, close_block):
        if not block:
            continue
        m = _LIQUID_OPACITY_RE.search(block)
        if m:
            parsed = _validate_liquid_opacity_value(m.group(2))
            if parsed is not None:
                return parsed
    return 1.0


def _apply_liquid_opacity_to_shader(shader, opacity):
    clean = 0.0 if opacity == 0.0 else max(0.0, min(1.0, float(opacity)))
    literal = f"{clean:.3f}"
    return _LIQUID_OPACITY_RE.sub(
        lambda m: f"{m.group(1)}{literal}{m.group(3)}",
        shader,
        count=1,
    )


def _preceded_by_keyword(content, quote_index, keyword):
    j = quote_index - 1
    while j >= 0 and content[j] in (" ", "\t"):
        j -= 1
    end = j + 1
    start = end - len(keyword)
    if start < 0 or content[start:end] != keyword:
        return False
    if start > 0 and (content[start - 1].isalnum() or content[start - 1] in ("_", "-", "/")):
        return False
    return True


def _preceded_by_custom_shader(content, quote_index):
    if _preceded_by_keyword(content, quote_index, "custom-shader"):
        return True
    j = quote_index - 1
    while j >= 0 and content[j] in (" ", "\t"):
        j -= 1
    if j < 0 or content[j] != "=":
        return False
    j -= 1
    while j >= 0 and content[j] in (" ", "\t"):
        j -= 1
    end = j + 1
    start = end - len("path")
    if start < 0 or content[start:end] != "path":
        return False
    return _preceded_by_keyword(content, start, "custom-shader")


def _mask_kdl_shader_strings(content):
    """Mask raw strings, multiline quoted strings, and custom-shader quoted payloads while preserving normal single-line values."""
    out = []
    raw_hashes = -1
    i = 0
    length = len(content)
    while i < length:
        ch = content[i]
        if raw_hashes >= 0:
            if ch == '"' and content[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                out.extend(" " * (1 + raw_hashes))
                i += 1 + raw_hashes
                raw_hashes = -1
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
        else:
            raw = _raw_string_start(content, i)
            if raw is not None:
                raw_hashes, next_i = raw
                out.extend(" " * (next_i - i))
                i = next_i
            elif ch == '"':
                j = i + 1
                escaped = False
                has_newline = False
                while j < length:
                    c2 = content[j]
                    if escaped:
                        escaped = False
                    elif c2 == "\\":
                        escaped = True
                    elif c2 == '"':
                        j += 1
                        break
                    elif c2 == "\n":
                        has_newline = True
                    j += 1
                if has_newline or _preceded_by_custom_shader(content, i):
                    for c2 in content[i:j]:
                        out.append("\n" if c2 == "\n" else " ")
                else:
                    out.append(content[i:j])
                i = j
            else:
                out.append(ch)
                i += 1
    return "".join(out)


def _split_kdl_header_statements(header_block):
    """Split top-level KDL statements on newlines/semicolons while preserving single-line quoted values."""
    stmts = []
    buf = []
    depth = 0
    in_string = False
    escaped = False
    for ch in header_block:
        if in_string:
            if depth == 0:
                buf.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
        elif ch == '"':
            in_string = True
            if depth == 0:
                buf.append(ch)
        elif ch == "{":
            if depth == 0:
                stmt = "".join(buf).strip()
                if stmt:
                    stmts.append(stmt)
                buf = []
            depth += 1
        elif ch == "}":
            depth = max(0, depth - 1)
        elif depth == 0 and ch in ("\n", ";"):
            stmt = "".join(buf).strip()
            if stmt:
                stmts.append(stmt)
            buf = []
        elif depth == 0:
            buf.append(ch)
    if depth == 0:
        stmt = "".join(buf).strip()
        if stmt:
            stmts.append(stmt)
    return stmts


def _has_custom_shader(type_block):
    if not type_block:
        return False
    for stmt in _kdl_top_level_statements(type_block):
        if stmt == "custom-shader" or stmt.startswith("custom-shader ") or stmt.startswith("custom-shader\t"):
            return True
    return False


def _kdl_top_level_statement_spans(block_content):
    view = _kdl_structural_view(block_content)
    spans = []
    depth = 0
    stmt_start = 0
    for idx, ch in enumerate(view):
        if ch == "{":
            if depth == 0 and stmt_start < idx and view[stmt_start:idx].strip():
                spans.append((stmt_start, idx))
            depth += 1
        elif ch == "}":
            depth = max(0, depth - 1)
            if depth == 0:
                stmt_start = idx + 1
        elif depth == 0 and ch in ("\n", ";"):
            if stmt_start < idx and view[stmt_start:idx].strip():
                spans.append((stmt_start, idx))
            stmt_start = idx + 1
    if depth == 0 and stmt_start < len(view) and view[stmt_start:].strip():
        spans.append((stmt_start, len(view)))
    return view, spans


def _extract_custom_shader_path(type_block):
    if not type_block:
        return None
    view, spans = _kdl_top_level_statement_spans(type_block)
    for s, e in spans:
        vstmt = view[s:e].strip()
        if vstmt.startswith("custom-shader ") or vstmt.startswith("custom-shader\t"):
            kw_rel = view[s:e].find("custom-shader")
            if kw_rel < 0:
                continue
            offset = s + kw_rel + len("custom-shader")
            raw_rest = type_block[offset:e]
            view_rest = view[offset:e]
            for m in re.finditer(r'(?:^|[ \t])path[ \t]*=[ \t]*"((?:\\.|[^"\\])*)"', raw_rest):
                if view_rest[m.start():m.end()].strip():
                    return m.group(1).replace('\\"', '"').replace("\\\\", "\\")
    return None


def _resolve_shader_file_path(anim_file: Path, raw_path: str) -> Path:
    trimmed = raw_path.strip()
    if trimmed.startswith("~/"):
        return Path.home() / trimmed[2:]
    p = Path(trimmed)
    if p.is_absolute():
        return p
    return anim_file.parent / p


def _external_shader_targets(anim_file: Path, anim_type: str, existing_path=None):
    if existing_path and str(existing_path).strip():
        return _resolve_shader_file_path(anim_file, existing_path), str(existing_path)
    file_name = "alis-window-open.glsl" if anim_type == "window-open" else "alis-window-close.glsl"
    if anim_file.parent.name == "config.d" and anim_file.parent.parent != anim_file.parent:
        return (
            anim_file.parent.parent / "shaders" / file_name,
            f"../shaders/{file_name}",
        )
    cfg_dir = get_niri_config_dir()
    if anim_file.parent == cfg_dir:
        return anim_file.parent / "shaders" / file_name, f"shaders/{file_name}"
    disk_path = cfg_dir / "shaders" / file_name
    return disk_path, str(disk_path)


def _effective_shader_text(type_block, anim_file: Path) -> str:
    if not type_block:
        return ""
    raw_path = _extract_custom_shader_path(type_block)
    if raw_path is not None:
        resolved = _resolve_shader_file_path(anim_file, raw_path)
        try:
            return resolved.read_text(encoding="utf-8")
        except OSError:
            return ""
    return type_block


def _detect_window_transition(open_block, close_block, anim_file=None):
    if anim_file is None:
        anim_file = resolve_niri_section_file("config.d/60-animations.kdl")
    open_has = _has_custom_shader(open_block)
    close_has = _has_custom_shader(close_block)
    if not open_has and not close_has:
        return "standard"
    open_src = _effective_shader_text(open_block, anim_file)
    close_src = _effective_shader_text(close_block, anim_file)
    if (
        open_has
        and close_has
        and (ABYSS_LIQUID_TRANSITION_MARKER in open_src or ABYSS_LIQUID_TRANSITION_MARKER in (open_block or ""))
        and (ABYSS_LIQUID_TRANSITION_MARKER in close_src or ABYSS_LIQUID_TRANSITION_MARKER in (close_block or ""))
    ):
        return "abyss-liquid"
    if (
        open_has
        and close_has
        and (FADE_TRANSITION_MARKER in open_src or FADE_TRANSITION_MARKER in (open_block or ""))
        and (FADE_TRANSITION_MARKER in close_src or FADE_TRANSITION_MARKER in (close_block or ""))
    ):
        return "fade"
    return "custom"


def _render_window_transition_shader(
    anim_type,
    style,
    open_screen_width=0.0,
    surface_hex="",
    accent_hex="",
    open_screen_height=0.0,
    bottom_edge_inset=0.0,
    liquid_opacity=1.0,
):
    if style == "abyss-liquid":
        shader = _load_abyss_liquid_shader(anim_type)
        if anim_type == "window-open":
            shader = _apply_open_screen_width_to_shader(shader, open_screen_width)
            shader = _apply_open_screen_height_to_shader(shader, open_screen_height)
        shader = _apply_bottom_edge_inset_to_shader(shader, bottom_edge_inset)
        shader = _apply_liquid_theme_to_shader(shader, surface_hex, accent_hex)
        shader = _apply_liquid_opacity_to_shader(shader, liquid_opacity)
        return 950, "linear", shader
    duration = 160 if anim_type == "window-open" else 140
    shader = _load_fade_shader(anim_type)
    return duration, "ease-out-quad", shader


def _render_external_transition_kdl_body(anim_type, style, kdl_path):
    if style == "abyss-liquid":
        duration, curve, marker = 950, "linear", ABYSS_LIQUID_TRANSITION_MARKER
    else:
        duration = 160 if anim_type == "window-open" else 140
        curve, marker = "ease-out-quad", FADE_TRANSITION_MARKER
    escaped = str(kdl_path).replace("\\", "\\\\").replace('"', '\\"')
    return (
        f"        duration-ms {duration}\n"
        f'        curve "{curve}"\n'
        f"        /* {marker} */\n"
        f'        custom-shader path="{escaped}"\n'
    )


def _render_window_transition_body(
    anim_type,
    style,
    open_screen_width=0.0,
    surface_hex="",
    accent_hex="",
    open_screen_height=0.0,
    bottom_edge_inset=0.0,
    liquid_opacity=1.0,
):
    if style == "abyss-liquid":
        duration = 950
        shader = _load_abyss_liquid_shader(anim_type)
        if anim_type == "window-open":
            shader = _apply_open_screen_width_to_shader(shader, open_screen_width)
            shader = _apply_open_screen_height_to_shader(shader, open_screen_height)
        shader = _apply_bottom_edge_inset_to_shader(shader, bottom_edge_inset)
        shader = _apply_liquid_theme_to_shader(shader, surface_hex, accent_hex)
        shader = _apply_liquid_opacity_to_shader(shader, liquid_opacity)
        indented = "\n".join(
            ("            " + line) if line else "" for line in shader.splitlines()
        )
        return (
            f"        duration-ms {duration}\n"
            f'        curve "linear"\n'
            f'        custom-shader r#"\n'
            f"{indented}\n"
            f'        "#\n'
        )
    if style == "fade":
        duration = 160 if anim_type == "window-open" else 140
        shader = _load_fade_shader(anim_type)
        indented = "\n".join(
            ("            " + line) if line else "" for line in shader.splitlines()
        )
        return (
            f"        duration-ms {duration}\n"
            f'        curve "ease-out-quad"\n'
            f'        custom-shader r#"\n'
            f"{indented}\n"
            f'        "#\n'
        )
    duration = 200 if anim_type == "window-open" else 175
    return f'        duration-ms {duration}\n        curve "ease-out-quad"\n'


def _replace_animation_type_block(content, anim_type, body):
    anim_bounds = _find_block_bounds(content, "animations", top_level=True)
    if anim_bounds is None:
        trimmed = content.rstrip("\n")
        prefix = f"{trimmed}\n\n" if trimmed else ""
        return f"{prefix}animations {{\n    {anim_type} {{\n{body}    }}\n}}\n"
    _, anim_start, anim_end, _ = anim_bounds
    anim_inner = content[anim_start:anim_end]
    sub_bounds = _find_block_bounds(anim_inner, anim_type, top_level=True)
    if sub_bounds is not None:
        _, sub_start, sub_end, _ = sub_bounds
        existing_clean = _strip_kdl_line_comments(anim_inner[sub_start:sub_end])
        has_off = _has_top_level_flag(existing_clean, "off")
        off_line = "        off\n" if has_off else ""
        next_sub = f"\n{off_line}{body}    "
        next_anim = anim_inner[:sub_start] + next_sub + anim_inner[sub_end:]
    else:
        trimmed = anim_inner.rstrip(" \t\n\r")
        next_anim = f"{trimmed}\n    {anim_type} {{\n{body}    }}\n"
    return content[:anim_start] + next_anim + content[anim_end:]


def cmd_get_animations():
    anim_file = resolve_niri_section_file("config.d/60-animations.kdl")

    result = {
        "enabled": True,
        "slowdown": 1.0,
        "window_transition": "standard",
        "open_screen_width": 0.0,
        "open_screen_height": 0.0,
        "bottom_edge_inset": 0.0,
        "liquid_surface_color": "",
        "liquid_accent_color": "",
        "liquid_surface_opacity": 1.0,
        "types": {},
    }

    if not anim_file.exists():
        for t in ANIMATION_TYPES:
            result["types"][t] = dict(ANIMATION_DEFAULTS[t])
        print(json.dumps(result))
        return 0

    content = _strip_kdl_line_comments(anim_file.read_text())
    anim_block = _extract_block(content, "animations", top_level=True)

    if anim_block:
        result["enabled"] = not _has_top_level_flag(anim_block, "off")
        for stmt in _split_kdl_header_statements(_mask_kdl_shader_strings(anim_block)):
            m = re.match(r"^slowdown[ \t]+([\d.]+)", stmt)
            if m:
                result["slowdown"] = float(m.group(1))
                break

        extracted_blocks = {}
        for anim_type in ANIMATION_TYPES:
            anim_settings = dict(ANIMATION_DEFAULTS[anim_type])
            type_block = _extract_block(anim_block, anim_type, top_level=True)
            extracted_blocks[anim_type] = type_block
            if type_block:
                header_stmts = _split_kdl_header_statements(_mask_kdl_shader_strings(type_block))
                spring_params = None
                duration_val = None
                curve_name = None
                curve_args = ""
                for stmt in header_stmts:
                    sm = re.match(r"^spring[ \t]+(.*)", stmt)
                    if sm and spring_params is None:
                        spring_params = sm.group(1)
                    dm = re.match(r"^duration-ms[ \t]+(\d+)", stmt)
                    if dm and duration_val is None:
                        duration_val = int(dm.group(1))
                    cm = re.match(r'^curve[ \t]+"([^"]*)"(.*)', stmt)
                    if cm and curve_name is None:
                        curve_name = cm.group(1)
                        curve_args = cm.group(2).strip()

                if spring_params is not None:
                    anim_settings["mode"] = "spring"
                    for param, py_key in [
                        ("damping-ratio", "damping_ratio"),
                        ("stiffness", "stiffness"),
                        ("epsilon", "epsilon"),
                    ]:
                        m = re.search(rf"{param}=([\d.]+)", spring_params)
                        if m:
                            anim_settings[py_key] = float(m.group(1))
                elif duration_val is not None or curve_name is not None:
                    anim_settings = {
                        "mode": "easing",
                        "duration_ms": duration_val if duration_val is not None else 150,
                        "curve": curve_name if curve_name is not None else "ease-out-expo",
                        "curve_args": curve_args,
                    }

                if _has_top_level_flag(type_block, "off"):
                    anim_settings["off"] = True
            result["types"][anim_type] = anim_settings

        transition = _detect_window_transition(
            extracted_blocks.get("window-open"),
            extracted_blocks.get("window-close"),
            anim_file=anim_file,
        )
        open_src = _effective_shader_text(extracted_blocks.get("window-open"), anim_file)
        close_src = _effective_shader_text(extracted_blocks.get("window-close"), anim_file)
        result["window_transition"] = transition
        result["open_screen_width"] = (
            _parse_open_screen_width(open_src)
            if transition == "abyss-liquid"
            else 0.0
        )
        result["open_screen_height"] = (
            _parse_open_screen_height(open_src)
            if transition == "abyss-liquid"
            else 0.0
        )
        result["bottom_edge_inset"] = (
            _parse_bottom_edge_inset(open_src, close_src)
            if transition == "abyss-liquid"
            else 0.0
        )
        if transition == "abyss-liquid":
            liq_surface, liq_accent = _parse_liquid_theme_colors(open_src, close_src)
            result["liquid_surface_color"] = liq_surface
            result["liquid_accent_color"] = liq_accent
            result["liquid_surface_opacity"] = _parse_liquid_opacity(open_src, close_src)
    else:
        for t in ANIMATION_TYPES:
            result["types"][t] = dict(ANIMATION_DEFAULTS[t])

    print(json.dumps(result))
    return 0


# ─── Window Rules ─────────────────────────────────────────────────────


def _iter_window_rule_blocks(content: str):
    """Yield (block_start, inner_start, inner_end, block_end, inner_text) for top-level window-rule blocks."""
    structure = _kdl_structural_view(content)
    pattern = re.compile(r"^[ \t]*window-rule[ \t]*\{", re.MULTILINE)
    for match in pattern.finditer(structure):
        if _brace_depth_before(structure, match.start()) != 0:
            continue
        inner_start = match.end()
        depth = 1
        i = inner_start
        while i < len(structure) and depth > 0:
            if structure[i] == "{":
                depth += 1
            elif structure[i] == "}":
                depth -= 1
            i += 1
        if depth == 0:
            yield match.start(), inner_start, i - 1, i, content[inner_start : i - 1]


def _is_global_window_rule_block(block: str) -> bool:
    cleaned = _strip_kdl_line_comments(block)
    return not bool(re.search(r"^\s*(?:match|exclude)\b", cleaned, re.MULTILINE))


def _is_inactive_window_rule_block(block: str) -> bool:
    cleaned = _strip_kdl_line_comments(block)
    has_inactive = bool(re.search(r"^\s*match\s+is-active\s*=\s*false\s*;?\s*$", cleaned, re.MULTILINE))
    has_other_match = bool(re.search(r"^\s*(?:match\s+(?!is-active\s*=\s*false)|exclude\b)", cleaned, re.MULTILINE))
    return has_inactive and not has_other_match


def cmd_get_window_rules():
    rules_file = resolve_niri_section_file("config.d/30-window-rules.kdl")
    extra_file = resolve_niri_section_file("config.d/90-user-extra.kdl")

    result = {
        "corner_radius": 16,
        "clip_to_geometry": True,
        "inactive_opacity": 0.9,
    }

    candidate_files = []
    if rules_file.exists():
        candidate_files.append(rules_file)
    if extra_file.exists() and extra_file != rules_file:
        candidate_files.append(extra_file)

    if not candidate_files:
        print(json.dumps(result))
        return 0

    for file_path in candidate_files:
        content = file_path.read_text()
        for _, _, _, _, block in _iter_window_rule_blocks(content):
            cleaned_block = _strip_kdl_line_comments(block)
            if _is_inactive_window_rule_block(cleaned_block):
                m = re.search(r"^\s*opacity\s+([\d.]+)", cleaned_block, re.MULTILINE)
                if m:
                    result["inactive_opacity"] = float(m.group(1))
                elif file_path == rules_file:
                    result["inactive_opacity"] = 1.0
            elif _is_global_window_rule_block(cleaned_block):
                m = re.search(r"^\s*geometry-corner-radius\s+(\d+)", cleaned_block, re.MULTILINE)
                if m:
                    result["corner_radius"] = int(m.group(1))
                m = re.search(r"^\s*clip-to-geometry\s+(true|false)", cleaned_block, re.MULTILINE)
                if m:
                    result["clip_to_geometry"] = m.group(1) == "true"

    print(json.dumps(result))
    return 0


# ─── Cursor Themes ────────────────────────────────────────────────────


def cmd_list_cursor_themes():
    themes = set()
    search_dirs = []

    xdg_data = os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share"))
    search_dirs.append(Path(xdg_data) / "icons")
    search_dirs.append(Path("/usr/share/icons"))
    search_dirs.append(Path(os.path.expanduser("~/.icons")))

    for icons_dir in search_dirs:
        if not icons_dir.is_dir():
            continue
        for entry in icons_dir.iterdir():
            if entry.is_dir() and (entry / "cursors").is_dir():
                themes.add(entry.name)

    print(json.dumps(sorted(themes)))
    return 0


# ─── Validate ─────────────────────────────────────────────────────────


def cmd_validate():
    config_file = get_niri_config_path()
    if not config_file.exists():
        print(
            json.dumps(
                {
                    "valid": False,
                    "config_path": str(config_file),
                    "output": "config.kdl not found",
                }
            )
        )
        return 0

    try:
        r = subprocess.run(
            ["niri", "validate", "-c", str(config_file)],
            capture_output=True,
            text=True,
            timeout=5,
        )
        print(
            json.dumps(
                {
                    "valid": r.returncode == 0,
                    "config_path": str(config_file),
                    "output": (r.stdout + r.stderr).strip(),
                }
            )
        )
    except Exception as e:
        print(
            json.dumps(
                {"valid": False, "config_path": str(config_file), "output": str(e)}
            )
        )
    return 0


def _meaningful_lines(text: str):
    return [
        line.rstrip()
        for line in text.splitlines()
        if line.strip() and not line.lstrip().startswith("//")
    ]


def _normalized_meaningful_text(text: str) -> str:
    return "\n".join(_meaningful_lines(text))


def _preview_diff(default_text: str, user_text: str, max_lines: int = 8):
    preview = []
    for line in unified_diff(
        _meaningful_lines(default_text),
        _meaningful_lines(user_text),
        fromfile="default",
        tofile="user",
        lineterm="",
    ):
        if line.startswith(("@@", "---", "+++")):
            continue
        if line.startswith(("+", "-")):
            preview.append(line)
        if len(preview) >= max_lines:
            break
    return preview


def _preview_lines(text: str, max_lines: int = 8):
    return _meaningful_lines(text)[:max_lines]


def cmd_detect_customizations():
    config_dir = get_niri_config_dir()
    defaults_dir = get_repo_default_niri_dir()
    files = []
    summary = {
        "managed_override": 0,
        "extra_file": 0,
        "expected_generated": 0,
        "user_extra": 0,
    }

    def add_file(entry):
        kind = entry.get("kind", "")
        if kind == "managed-override":
            summary["managed_override"] += 1
        elif kind == "extra-file":
            summary["extra_file"] += 1
        elif kind == "expected-generated":
            summary["expected_generated"] += 1
        elif kind == "user-extra":
            summary["user_extra"] += 1
        files.append(entry)

    for relative_path in DEFAULT_NIRI_FILES:
        user_path = config_dir / relative_path
        default_path = defaults_dir / relative_path

        if not user_path.exists() or not default_path.exists():
            continue

        user_text = user_path.read_text()
        default_text = default_path.read_text()

        if relative_path == "config.d/90-user-extra.kdl":
            preview = _preview_lines(user_text)
            if preview:
                add_file(
                    {
                        "path": relative_path,
                        "kind": "user-extra",
                        "reason": "User-owned extension file for personal Niri rules.",
                        "preview": preview,
                        "line_count": len(_meaningful_lines(user_text)),
                    }
                )
            continue

        if _normalized_meaningful_text(user_text) == _normalized_meaningful_text(
            default_text
        ):
            continue

        preview = _preview_diff(default_text, user_text)
        add_file(
            {
                "path": relative_path,
                "kind": "managed-override",
                "reason": "This managed Niri file differs from the shipped Alis default.",
                "preview": preview if preview else _preview_lines(user_text),
                "line_count": len(_meaningful_lines(user_text)),
            }
        )

    config_d_dir = config_dir / "config.d"
    if config_d_dir.exists():
        default_set = set(DEFAULT_NIRI_FILES)
        for extra_file in sorted(config_d_dir.glob("*.kdl")):
            relative_path = str(extra_file.relative_to(config_dir))
            if relative_path in default_set:
                continue

            extra_text = extra_file.read_text()
            preview = _preview_lines(extra_text)
            if not preview:
                continue

            add_file(
                {
                    "path": relative_path,
                    "kind": "expected-generated"
                    if relative_path == "config.d/15-outputs.kdl"
                    else "extra-file",
                    "reason": "Generated by Niri output settings and expected in customized setups."
                    if relative_path == "config.d/15-outputs.kdl"
                    else "Additional user config file not shipped by Alis defaults.",
                    "preview": preview,
                    "line_count": len(_meaningful_lines(extra_text)),
                }
            )

    actionable_count = summary["managed_override"] + summary["extra_file"]

    print(
        json.dumps(
            {
                "customized": actionable_count > 0,
                "config_dir": str(config_dir),
                "summary": {
                    **summary,
                    "actionable": actionable_count,
                    "total": len(files),
                },
                "files": files,
            }
        )
    )
    return 0


def _validate_config():
    """Run niri validate silently. Returns (valid, error_msg)."""
    config_file = get_niri_config_path()
    if not config_file.exists():
        return True, ""  # no config to validate
    try:
        r = subprocess.run(
            ["niri", "validate", "-c", str(config_file)],
            capture_output=True,
            text=True,
            timeout=5,
        )
        return r.returncode == 0, (r.stdout + r.stderr).strip()
    except Exception:
        return True, ""  # can't validate, proceed anyway


# ─── Surgical Set ─────────────────────────────────────────────────────


def cmd_set(args):
    """Surgical edit of a single config value.

    Usage: set <section> <key> <value>

    Sections and keys:
      input  keyboard.layout "es"
      input  keyboard.repeat-delay 250
      input  keyboard.repeat-rate 50
      input  keyboard.numlock on|off
      input  touchpad.tap on|off
      input  touchpad.natural-scroll on|off
      input  touchpad.dwt on|off
      input  touchpad.accel-profile "flat"|"adaptive"
      input  touchpad.accel-speed -1.0..1.0
      input  mouse.accel-profile "flat"|"adaptive"
      input  mouse.natural-scroll on|off
      input  mouse.accel-speed -1.0..1.0
      input  cursor.xcursor-theme "name"
      input  cursor.xcursor-size 24
      input  cursor.hide-when-typing on|off
      layout gaps 25
      layout center-focused-column "never"|"always"|"on-overflow"
      layout border.enabled on|off
      layout border.width 4
      layout focus-ring.enabled on|off
      layout focus-ring.width 4
      layout shadow.enabled on|off
      layout overview.zoom 0.7
      animations enabled on|off
      animations slowdown 1.0
      output <name>.<key> <value>
    """
    if len(args) < 3:
        print(json.dumps({"error": "Usage: set <section> <key> <value>"}))
        return 1

    section = args[0]
    key = args[1]
    value = args[2]

    config_dir = get_niri_config_dir()

    if section == "input":
        return _set_input(config_dir, key, value)
    elif section == "layout":
        return _set_layout(config_dir, key, value)
    elif section == "animations":
        return _set_animations(config_dir, key, value)
    elif section == "window-rules":
        return _set_window_rules(config_dir, key, value)
    elif section == "output":
        # output HDMI-A-2.mode 1920x1080@74.973
        parts = key.split(".", 1)
        if len(parts) != 2:
            print(json.dumps({"error": "output key must be <name>.<prop>"}))
            return 1
        output_name, output_key = parts
        allowed_output_keys = {"mode", "scale", "transform", "vrr", "position"}
        if output_key not in allowed_output_keys:
            print(json.dumps({"error": f"Unknown output prop: {output_key}"}))
            return 1
        return cmd_persist_output([output_name, f"{output_key}={value}"])
    else:
        print(json.dumps({"error": f"Unknown section: {section}"}))
        return 1


def cmd_sync_backdrop_overview_shadow(args):
    if len(args) != 1 or args[0] not in ("on", "off"):
        print(json.dumps({"error": "Usage: sync-backdrop-overview-shadow on|off"}))
        return 1

    target_file = resolve_niri_section_file("config.d/90-user-extra.kdl")
    content = target_file.read_text() if target_file.exists() else ""
    managed_pattern = re.compile(
        rf"\n?{re.escape(BACKDROP_SHADOW_OVERRIDE_START)}.*?"
        rf"{re.escape(BACKDROP_SHADOW_OVERRIDE_END)}\n?",
        re.DOTALL,
    )
    next_content = managed_pattern.sub("\n", content).rstrip()

    if args[0] == "on":
        managed_block = (
            f"{BACKDROP_SHADOW_OVERRIDE_START}\n"
            "overview {\n"
            "    workspace-shadow {\n"
            "        off\n"
            "    }\n"
            "}\n"
            f"{BACKDROP_SHADOW_OVERRIDE_END}"
        )
        next_content = f"{next_content}\n\n{managed_block}\n" if next_content else f"{managed_block}\n"
    elif next_content:
        next_content += "\n"

    if next_content == content:
        print(json.dumps({"success": True, "file": str(target_file), "changed": False}))
        return 0

    return _write_validated(target_file, next_content)


def _sync_cursor_env(theme=None, size=None):
    """Sync cursor theme/size to environment.d, gsettings, and running session.

    When the user changes cursor in Settings > Niri, we update the KDL file
    (what Niri itself uses) but also need to sync to all the other places
    that apps read cursor from:
    - ~/.config/environment.d/ (session env for new processes)
    - gsettings org.gnome.desktop.interface (GTK apps)
    - systemctl --user set-environment (already-running session)

    The install may place XCURSOR_THEME in alis.conf or the user might have
    a standalone cursor.conf. We update whichever file already has the key,
    falling back to cursor.conf if neither does.
    """
    env_dir = Path.home() / ".config" / "environment.d"
    env_dir.mkdir(parents=True, exist_ok=True)

    # Find which file has XCURSOR_THEME currently
    target_file = None
    for candidate in ["alis.conf", "cursor.conf"]:
        path = env_dir / candidate
        if path.exists():
            content = path.read_text()
            if "XCURSOR_THEME=" in content or "XCURSOR_SIZE=" in content:
                target_file = path
                break

    if target_file is None:
        target_file = env_dir / "cursor.conf"

    # Read and update the file
    lines = []
    found_theme = False
    found_size = False
    if target_file.exists():
        for line in target_file.read_text().splitlines():
            stripped = line.strip()
            if stripped.startswith("XCURSOR_THEME=") and theme is not None:
                lines.append(f"XCURSOR_THEME={theme}")
                found_theme = True
            elif stripped.startswith("XCURSOR_SIZE=") and size is not None:
                lines.append(f"XCURSOR_SIZE={size}")
                found_size = True
            else:
                lines.append(line)

    if theme is not None and not found_theme:
        lines.append(f"XCURSOR_THEME={theme}")
    if size is not None and not found_size:
        lines.append(f"XCURSOR_SIZE={size}")

    target_file.write_text("\n".join(lines) + "\n")

    # Sync to gsettings (GTK apps)
    if theme is not None:
        try:
            subprocess.run(
                ["gsettings", "set", "org.gnome.desktop.interface", "cursor-theme", theme],
                capture_output=True,
                timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            pass
    if size is not None:
        try:
            subprocess.run(
                ["gsettings", "set", "org.gnome.desktop.interface", "cursor-size", str(size)],
                capture_output=True,
                timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            pass

    # Update running session env so new processes pick it up immediately
    env_vars = []
    if theme is not None:
        env_vars.append(f"XCURSOR_THEME={theme}")
    if size is not None:
        env_vars.append(f"XCURSOR_SIZE={size}")
    if env_vars:
        try:
            subprocess.run(
                ["systemctl", "--user", "set-environment"] + env_vars,
                capture_output=True,
                timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            pass

    # Materialize the libXcursor "default" fallback. XWayland apps (Spotify and
    # other X11/Electron clients) that request the X "core" cursor never read
    # XCURSOR_THEME — libXcursor resolves them through ~/.icons/default, which by
    # default inherits Adwaita, so their pointer differs from the Wayland cursor.
    # Pointing the default theme at ours closes that gap without env vars.
    # See the Arch Wiki "Cursor themes > The default cursor theme".
    if theme is not None:
        _ensure_default_cursor_inherits(theme)


def _ensure_default_cursor_inherits(theme):
    """Write ~/.local/share/icons/default/index.theme -> Inherits=<theme>.

    This is the passive fallback libXcursor uses when a client asks for the
    core X cursor without honoring XCURSOR_THEME. Never point "default" at
    itself, which would create an inheritance loop."""
    if not theme or theme == "default":
        return
    default_dir = Path.home() / ".local" / "share" / "icons" / "default"
    default_dir.mkdir(parents=True, exist_ok=True)
    index = default_dir / "index.theme"
    desired = f"[Icon Theme]\nName=Default\nComment=Default cursor theme\nInherits={theme}\n"
    try:
        if index.exists() and index.read_text() == desired:
            return
        index.write_text(desired)
    except OSError:
        pass


def cmd_sync_cursor():
    """Read the cursor theme/size from the KDL and materialize it everywhere.

    Idempotent — safe to call on every install/update so XWayland apps inherit
    the configured cursor even before the user ever opens Settings > Niri."""
    input_file = resolve_niri_section_file("config.d/10-input-and-cursor.kdl")
    theme = None
    size = None
    try:
        content = Path(input_file).read_text()
        cursor_block = _extract_block(content, "cursor", top_level=True)
        if cursor_block:
            m = re.search(r'xcursor-theme\s+"([^"]*)"', cursor_block)
            if m:
                theme = m.group(1)
            m = re.search(r"xcursor-size\s+(\d+)", cursor_block)
            if m:
                size = int(m.group(1))
    except OSError:
        pass

    if theme is None and size is None:
        print(json.dumps({"error": "No cursor theme/size found in niri config"}))
        return 1

    _sync_cursor_env(theme=theme, size=size)
    print(json.dumps({"synced": True, "theme": theme, "size": size}))
    return 0


_XKB_LAYOUT_SPEC_RE = re.compile(
    r"^[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?(?:,[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?)*$"
)


def _is_valid_xkb_layout_spec(raw):
    trimmed = str(raw if raw is not None else "").strip()
    if not trimmed or trimmed == "__custom__":
        return False
    return bool(_XKB_LAYOUT_SPEC_RE.match(trimmed))


def _set_input(config_dir, key, value):
    """Surgical edit in 10-input-and-cursor.kdl."""
    input_file = resolve_niri_section_file("config.d/10-input-and-cursor.kdl")
    if not input_file.exists():
        print(json.dumps({"error": "input config file not found"}))
        return 1

    content = input_file.read_text()
    parts = key.split(".", 1)

    if len(parts) == 1:
        if key == "disable-power-key-handling":
            content = _toggle_flag(content, "input", key, value == "on", top_level=True)
        elif key == "workspace-auto-back-and-forth":
            content = _toggle_flag(content, "input", key, value == "on", top_level=True)
        elif key == "warp-mouse-to-focus":
            if value == "off":
                content = _remove_key_from_section(
                    content, "input", key, top_level=True
                )
            else:
                content = _set_value_in_block(
                    content,
                    "input",
                    key,
                    'mode="center-xy"'
                    if value == "center-xy"
                    else 'mode="center-xy-always"'
                    if value == "center-xy-always"
                    else "",
                    top_level=True,
                )
        elif key == "focus-follows-mouse":
            if value == "off":
                content = _remove_key_from_section(
                    content, "input", key, top_level=True
                )
            else:
                content = _set_value_in_block(
                    content, "input", key, value if value else "", top_level=True
                )
        elif key in ("mod-key", "mod-key-nested"):
            content = _set_value_in_block(
                content, "input", key, f'"{value}"', top_level=True
            )
        else:
            print(json.dumps({"error": f"Unknown input key: {key}"}))
            return 1

        return _write_validated(input_file, content)

    subsection, prop = parts

    if subsection == "keyboard":
        if prop in ("layout", "variant", "options"):
            effective_value = value
            if prop == "layout":
                effective_value = str(value).strip()
                if not _is_valid_xkb_layout_spec(effective_value):
                    print(json.dumps({"error": f"Invalid XKB keyboard layout: {value}"}))
                    return 1
            content = _set_xkb_value(content, prop, effective_value)
        elif prop in ("repeat-delay", "repeat-rate"):
            content = _set_value_in_block(content, "keyboard", prop, str(value))
        elif prop == "track-layout":
            content = _set_value_in_block(content, "keyboard", prop, f'"{value}"')
        elif prop == "numlock":
            content = _toggle_flag(content, "keyboard", "numlock", value == "on")
        else:
            print(json.dumps({"error": f"Unknown keyboard prop: {prop}"}))
            return 1

    elif subsection == "touchpad":
        if prop in ("off", "enabled", "enable"):
            input_blk = _extract_block(content, "input", top_level=True) or ""
            tp_blk = _extract_block(input_blk, "touchpad") or ""
            current_off = bool(
                re.search(r"^\s*off(?:\s+true)?\s*$", tp_blk, re.MULTILINE)
            )
            if value == "toggle":
                next_off = not current_off
            elif prop == "off":
                next_off = value in ("on", "true", "1")
            else:
                next_off = value in ("off", "false", "0")
            content = _toggle_flag(content, "touchpad", "off", next_off)
        elif prop in ("tap", "natural-scroll", "dwt", "dwtp"):
            content = _toggle_flag(content, "touchpad", prop, value == "on")
        elif prop in (
            "drag-lock",
            "disabled-on-external-mouse",
            "left-handed",
            "middle-emulation",
            "scroll-button-lock",
        ):
            content = _toggle_flag(content, "touchpad", prop, value == "on")
        elif prop == "accel-profile":
            content = _set_value_in_subsection(
                content, "touchpad", "accel-profile", f'"{value}"'
            )
        elif prop == "accel-speed":
            content = _set_value_in_subsection(
                content, "touchpad", "accel-speed", value
            )
        elif prop in ("tap-button-map", "click-method", "scroll-method"):
            content = _set_value_in_subsection(content, "touchpad", prop, f'"{value}"')
        else:
            print(json.dumps({"error": f"Unknown touchpad prop: {prop}"}))
            return 1

    elif subsection == "mouse":
        if prop == "natural-scroll":
            content = _toggle_flag(content, "mouse", prop, value == "on")
        elif prop in ("left-handed", "middle-emulation", "scroll-button-lock"):
            content = _toggle_flag(content, "mouse", prop, value == "on")
        elif prop == "accel-profile":
            content = _set_value_in_subsection(
                content, "mouse", "accel-profile", f'"{value}"'
            )
        elif prop == "accel-speed":
            content = _set_value_in_subsection(content, "mouse", "accel-speed", value)
        elif prop == "scroll-method":
            content = _set_value_in_subsection(content, "mouse", prop, f'"{value}"')
        else:
            print(json.dumps({"error": f"Unknown mouse prop: {prop}"}))
            return 1

    elif subsection == "trackpoint":
        content = _ensure_subsection(content, "input", "trackpoint")
        if prop == "natural-scroll":
            content = _toggle_flag(content, "trackpoint", prop, value == "on")
        elif prop in ("left-handed", "middle-emulation", "scroll-button-lock"):
            content = _toggle_flag(content, "trackpoint", prop, value == "on")
        elif prop == "accel-profile":
            content = _set_value_in_subsection(
                content, "trackpoint", "accel-profile", f'"{value}"'
            )
        elif prop == "accel-speed":
            content = _set_value_in_subsection(
                content, "trackpoint", "accel-speed", value
            )
        elif prop == "scroll-method":
            content = _set_value_in_subsection(
                content, "trackpoint", prop, f'"{value}"'
            )
        else:
            print(json.dumps({"error": f"Unknown trackpoint prop: {prop}"}))
            return 1

    elif subsection == "cursor":
        if prop == "xcursor-theme":
            content = _set_value_in_block(
                content, "cursor", prop, f'"{value}"', top_level=True
            )
            _sync_cursor_env(theme=value)
        elif prop == "xcursor-size":
            content = _set_value_in_block(
                content, "cursor", prop, str(value), top_level=True
            )
            _sync_cursor_env(size=value)
        elif prop == "hide-when-typing":
            content = _toggle_flag(
                content, "cursor", "hide-when-typing", value == "on", top_level=True
            )
        else:
            print(json.dumps({"error": f"Unknown cursor prop: {prop}"}))
            return 1
    else:
        print(json.dumps({"error": f"Unknown input subsection: {subsection}"}))
        return 1

    return _write_validated(input_file, content)


def _set_layout(config_dir, key, value):
    layout_file = resolve_niri_section_file("config.d/20-layout-and-overview.kdl")
    if not layout_file.exists():
        print(json.dumps({"error": "layout config file not found"}))
        return 1

    content = layout_file.read_text()

    if key == "gaps":
        content = _set_value_in_block(
            content, "layout", "gaps", str(value), top_level=True
        )

    elif key == "center-focused-column":
        content = _set_value_in_block(
            content, "layout", "center-focused-column", f'"{value}"', top_level=True
        )
        if value == "always":
            content = _toggle_flag(
                content, "layout", "always-center-single-column", True, top_level=True
            )

    elif key == "always-center-single-column":
        enable = value == "on"
        content = _toggle_flag(content, "layout", key, enable, top_level=True)
        if not enable:
            layout_blk = _strip_kdl_line_comments(
                _extract_block(content, "layout", top_level=True) or ""
            )
            if re.search(r'center-focused-column\s+"always"', layout_blk):
                content = _set_value_in_block(
                    content, "layout", "center-focused-column", '"never"', top_level=True
                )

    elif key == "empty-workspace-above-first":
        content = _toggle_flag(content, "layout", key, value == "on", top_level=True)

    elif key == "default-column-display":
        content = _set_value_in_block(
            content, "layout", key, f'"{value}"', top_level=True
        )

    elif key == "overview.zoom" or key == "overview-zoom":
        content = _set_value_in_block(
            content, "overview", "zoom", str(value), top_level=True
        )

    elif "." in key:
        subsection, prop = key.split(".", 1)

        if prop == "enabled":
            # Toggle off/on flag inside a subsection block
            content = _toggle_subsection_enabled(content, subsection, value == "on")
        elif prop == "width":
            content = _set_value_in_subsection(content, subsection, "width", value)
        elif prop in ("active-color", "inactive-color", "urgent-color", "color"):
            # Color properties for border, focus-ring, shadow
            content = _set_value_in_subsection(content, subsection, prop, f'"{value}"')
        elif subsection == "shadow" and prop in ("softness", "spread"):
            content = _set_value_in_subsection(content, subsection, prop, value)
        elif subsection == "shadow" and prop == "offset":
            content = _set_shadow_offset(content, value)
        elif subsection == "struts" and prop in ("left", "right", "top", "bottom"):
            content = _ensure_subsection(content, "layout", "struts")
            content = _set_value_in_subsection(content, "struts", prop, value)
        else:
            print(json.dumps({"error": f"Unknown layout sub-prop: {key}"}))
            return 1

    else:
        print(json.dumps({"error": f"Unknown layout key: {key}"}))
        return 1

    return _write_validated(layout_file, content)


def _set_animations(config_dir, key, value):
    anim_file = resolve_niri_section_file("config.d/60-animations.kdl")
    if not anim_file.exists():
        print(json.dumps({"error": "animations config file not found"}))
        return 1

    content = anim_file.read_text()
    extra_shader_writes = []

    def _write_external_all(
        kdl_src,
        open_ext,
        close_ext,
        style,
        width=0.0,
        height=0.0,
        inset=0.0,
        surface="",
        accent="",
        opacity=1.0,
    ):
        next_kdl = kdl_src
        writes = []
        for atype in ("window-open", "window-close"):
            existing = open_ext if atype == "window-open" else close_ext
            disk_path, kdl_path = _external_shader_targets(anim_file, atype, existing)
            _, _, shader = _render_window_transition_shader(
                atype,
                style,
                width if atype == "window-open" else 0.0,
                surface,
                accent,
                height if atype == "window-open" else 0.0,
                inset,
                opacity,
            )
            writes.append((disk_path, shader + "\n"))
            updated = _replace_animation_type_block(
                next_kdl, atype, _render_external_transition_kdl_body(atype, style, kdl_path)
            )
            if updated is None:
                return None, []
            next_kdl = updated
        return next_kdl, writes

    if key == "enabled":
        anim_block = _extract_block(content, "animations", top_level=True)
        if anim_block is None:
            print(json.dumps({"error": "animations block not found"}))
            return 1

        has_off = _has_top_level_flag(anim_block, "off")

        if value == "on" and has_off:
            content = re.sub(
                r"(animations\s*\{)\s*\n\s*off\s*\n",
                r"\g<1>\n",
                content,
                count=1,
            )
        elif value == "off" and not has_off:
            content = re.sub(
                r"(animations\s*\{)\s*\n",
                r"\g<1>\n    off\n",
                content,
                count=1,
            )

    elif key == "slowdown":
        anim_block = _strip_kdl_line_comments(
            _extract_block(content, "animations", top_level=True) or ""
        )
        if re.search(r"^\s*slowdown\s+[\d.]+", anim_block, re.MULTILINE):
            content = re.sub(
                r"(?m)^(\s*slowdown\s+)[\d.]+", rf"\g<1>{value}", content, count=1
            )
        else:
            content = re.sub(
                r"(animations\s*\{)\s*\n",
                rf"\g<1>\n    slowdown {value}\n",
                content,
                count=1,
            )

    elif key == "window-transition":
        if value not in ("standard", "fade", "abyss-liquid"):
            print(json.dumps({"error": f"Unknown window transition style: {value}"}))
            return 1
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        use_external = _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        preserved_width = _parse_open_screen_width(open_src) if value == "abyss-liquid" else 0.0
        preserved_height = _parse_open_screen_height(open_src) if value == "abyss-liquid" else 0.0
        preserved_inset = (
            _parse_bottom_edge_inset(open_src, close_src)
            if value == "abyss-liquid"
            else 0.0
        )
        preserved_surface, preserved_accent = (
            _parse_liquid_theme_colors(open_src, close_src)
            if value == "abyss-liquid"
            else ("", "")
        )
        preserved_opacity = (
            _parse_liquid_opacity(open_src, close_src)
            if value == "abyss-liquid"
            else 1.0
        )
        if use_external and value in ("abyss-liquid", "fade"):
            next_kdl, writes = _write_external_all(
                content,
                open_ext,
                close_ext,
                value,
                preserved_width,
                preserved_height,
                preserved_inset,
                preserved_surface,
                preserved_accent,
                preserved_opacity,
            )
            if next_kdl is None:
                print(json.dumps({"error": "animations block not found"}))
                return 1
            content = next_kdl
            extra_shader_writes = writes
        else:
            for anim_type in ("window-open", "window-close"):
                updated = _replace_animation_type_block(
                    content,
                    anim_type,
                    _render_window_transition_body(
                        anim_type,
                        value,
                        preserved_width if anim_type == "window-open" else 0.0,
                        preserved_surface,
                        preserved_accent,
                        preserved_height if anim_type == "window-open" else 0.0,
                        preserved_inset,
                        preserved_opacity,
                    ),
                )
                if updated is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                content = updated

    elif key == "open-screen-width":
        parsed_width = _validate_open_screen_width_value(value)
        if parsed_width is None:
            print(json.dumps({"error": f"Invalid open screen width: {value}"}))
            return 1
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        if _detect_window_transition(open_block, close_block, anim_file=anim_file) != "abyss-liquid":
            print(json.dumps({"success": True, "changed": False, "skipped": True}))
            return 0

        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        if open_ext is not None and _OPEN_SCREEN_WIDTH_RE.search(open_src):
            disk_path = _resolve_shader_file_path(anim_file, open_ext)
            updated_shader = _apply_open_screen_width_to_shader(open_src, parsed_width)
            if updated_shader == open_src:
                print(json.dumps({"success": True, "changed": False}))
                return 0
            return _write_validated_files(disk_path, None, None, [(disk_path, updated_shader)])

        next_content = content
        if open_ext is None and open_block and _OPEN_SCREEN_WIDTH_RE.search(open_block):
            anim_bounds = _find_block_bounds(content, "animations", top_level=True)
            open_bounds = (
                _find_block_bounds(content[anim_bounds[1] : anim_bounds[2]], "window-open", top_level=True)
                if anim_bounds is not None
                else None
            )
            if anim_bounds is not None and open_bounds is not None:
                abs_start = anim_bounds[1] + open_bounds[1]
                abs_end = anim_bounds[1] + open_bounds[2]
                updated_open = _apply_open_screen_width_to_shader(
                    content[abs_start:abs_end], parsed_width
                )
                next_content = content[:abs_start] + updated_open + content[abs_end:]
        else:
            preserved_height = _parse_open_screen_height(open_src)
            preserved_inset = _parse_bottom_edge_inset(open_src, close_src)
            preserved_surface, preserved_accent = _parse_liquid_theme_colors(open_src, close_src)
            preserved_opacity = _parse_liquid_opacity(open_src, close_src)
            if _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None:
                next_kdl, writes = _write_external_all(
                    content,
                    open_ext,
                    close_ext,
                    "abyss-liquid",
                    parsed_width,
                    preserved_height,
                    preserved_inset,
                    preserved_surface,
                    preserved_accent,
                    preserved_opacity,
                )
                if next_kdl is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                next_content = next_kdl
                extra_shader_writes = writes
            else:
                for anim_type in ("window-open", "window-close"):
                    updated = _replace_animation_type_block(
                        next_content,
                        anim_type,
                        _render_window_transition_body(
                            anim_type,
                            "abyss-liquid",
                            parsed_width if anim_type == "window-open" else 0.0,
                            preserved_surface,
                            preserved_accent,
                            preserved_height if anim_type == "window-open" else 0.0,
                            preserved_inset,
                            preserved_opacity,
                        ),
                    )
                    if updated is None:
                        print(json.dumps({"error": "animations block not found"}))
                        return 1
                    next_content = updated

        if next_content == content and not extra_shader_writes:
            print(json.dumps({"success": True, "changed": False}))
            return 0
        content = next_content

    elif key == "open-screen-height":
        parsed_height = _validate_open_screen_height_value(value)
        if parsed_height is None:
            print(json.dumps({"error": f"Invalid open screen height: {value}"}))
            return 1
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        if _detect_window_transition(open_block, close_block, anim_file=anim_file) != "abyss-liquid":
            print(json.dumps({"success": True, "changed": False, "skipped": True}))
            return 0

        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        if open_ext is not None and _OPEN_SCREEN_HEIGHT_RE.search(open_src):
            disk_path = _resolve_shader_file_path(anim_file, open_ext)
            updated_shader = _apply_open_screen_height_to_shader(open_src, parsed_height)
            if updated_shader == open_src:
                print(json.dumps({"success": True, "changed": False}))
                return 0
            return _write_validated_files(disk_path, None, None, [(disk_path, updated_shader)])

        next_content = content
        if open_ext is None and open_block and _OPEN_SCREEN_HEIGHT_RE.search(open_block):
            anim_bounds = _find_block_bounds(content, "animations", top_level=True)
            open_bounds = (
                _find_block_bounds(content[anim_bounds[1] : anim_bounds[2]], "window-open", top_level=True)
                if anim_bounds is not None
                else None
            )
            if anim_bounds is not None and open_bounds is not None:
                abs_start = anim_bounds[1] + open_bounds[1]
                abs_end = anim_bounds[1] + open_bounds[2]
                updated_open = _apply_open_screen_height_to_shader(
                    content[abs_start:abs_end], parsed_height
                )
                next_content = content[:abs_start] + updated_open + content[abs_end:]
        else:
            preserved_width = _parse_open_screen_width(open_src)
            preserved_inset = _parse_bottom_edge_inset(open_src, close_src)
            preserved_surface, preserved_accent = _parse_liquid_theme_colors(open_src, close_src)
            preserved_opacity = _parse_liquid_opacity(open_src, close_src)
            if _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None:
                next_kdl, writes = _write_external_all(
                    content,
                    open_ext,
                    close_ext,
                    "abyss-liquid",
                    preserved_width,
                    parsed_height,
                    preserved_inset,
                    preserved_surface,
                    preserved_accent,
                    preserved_opacity,
                )
                if next_kdl is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                next_content = next_kdl
                extra_shader_writes = writes
            else:
                for anim_type in ("window-open", "window-close"):
                    updated = _replace_animation_type_block(
                        next_content,
                        anim_type,
                        _render_window_transition_body(
                            anim_type,
                            "abyss-liquid",
                            preserved_width if anim_type == "window-open" else 0.0,
                            preserved_surface,
                            preserved_accent,
                            parsed_height if anim_type == "window-open" else 0.0,
                            preserved_inset,
                            preserved_opacity,
                        ),
                    )
                    if updated is None:
                        print(json.dumps({"error": "animations block not found"}))
                        return 1
                    next_content = updated

        if next_content == content and not extra_shader_writes:
            print(json.dumps({"success": True, "changed": False}))
            return 0
        content = next_content

    elif key == "liquid-theme":
        parsed_theme = _validate_liquid_theme_value(value)
        if parsed_theme is None:
            print(json.dumps({"error": f"Invalid liquid theme colors: {value}"}))
            return 1
        surface_hex, accent_hex = parsed_theme
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        if _detect_window_transition(open_block, close_block, anim_file=anim_file) != "abyss-liquid":
            print(json.dumps({"success": True, "changed": False, "skipped": True}))
            return 0

        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        has_helpers = bool(
            _LIQUID_SURFACE_RE.search(open_src)
            and _LIQUID_ACCENT_RE.search(open_src)
            and _LIQUID_SURFACE_RE.search(close_src)
            and _LIQUID_ACCENT_RE.search(close_src)
        )
        next_content = content
        if has_helpers:
            if open_ext is not None and close_ext is not None:
                o_new = _apply_liquid_theme_to_shader(open_src, surface_hex, accent_hex)
                c_new = _apply_liquid_theme_to_shader(close_src, surface_hex, accent_hex)
                if o_new == open_src and c_new == close_src:
                    print(json.dumps({"success": True, "changed": False}))
                    return 0
                writes = []
                if o_new != open_src:
                    writes.append((_resolve_shader_file_path(anim_file, open_ext), o_new))
                if c_new != close_src:
                    writes.append((_resolve_shader_file_path(anim_file, close_ext), c_new))
                return _write_validated_files(writes[0][0], None, None, writes)
            for anim_type in ("window-open", "window-close"):
                ext = open_ext if anim_type == "window-open" else close_ext
                if ext is not None:
                    cur_src = open_src if anim_type == "window-open" else close_src
                    upd = _apply_liquid_theme_to_shader(cur_src, surface_hex, accent_hex)
                    if upd != cur_src:
                        extra_shader_writes.append((_resolve_shader_file_path(anim_file, ext), upd))
                    continue
                anim_bounds = _find_block_bounds(next_content, "animations", top_level=True)
                sub_bounds = (
                    _find_block_bounds(
                        next_content[anim_bounds[1] : anim_bounds[2]],
                        anim_type,
                        top_level=True,
                    )
                    if anim_bounds is not None
                    else None
                )
                if anim_bounds is not None and sub_bounds is not None:
                    abs_start = anim_bounds[1] + sub_bounds[1]
                    abs_end = anim_bounds[1] + sub_bounds[2]
                    updated_sub = _apply_liquid_theme_to_shader(
                        next_content[abs_start:abs_end], surface_hex, accent_hex
                    )
                    next_content = (
                        next_content[:abs_start] + updated_sub + next_content[abs_end:]
                    )
        else:
            preserved_width = _parse_open_screen_width(open_src)
            preserved_height = _parse_open_screen_height(open_src)
            preserved_inset = _parse_bottom_edge_inset(open_src, close_src)
            preserved_opacity = _parse_liquid_opacity(open_src, close_src)
            if _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None:
                next_kdl, writes = _write_external_all(
                    content,
                    open_ext,
                    close_ext,
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    preserved_inset,
                    surface_hex,
                    accent_hex,
                    preserved_opacity,
                )
                if next_kdl is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                next_content = next_kdl
                extra_shader_writes = writes
            else:
                for anim_type in ("window-open", "window-close"):
                    updated = _replace_animation_type_block(
                        next_content,
                        anim_type,
                        _render_window_transition_body(
                            anim_type,
                            "abyss-liquid",
                            preserved_width if anim_type == "window-open" else 0.0,
                            surface_hex,
                            accent_hex,
                            preserved_height if anim_type == "window-open" else 0.0,
                            preserved_inset,
                            preserved_opacity,
                        ),
                    )
                    if updated is None:
                        print(json.dumps({"error": "animations block not found"}))
                        return 1
                    next_content = updated

        if next_content == content and not extra_shader_writes:
            print(json.dumps({"success": True, "changed": False}))
            return 0
        content = next_content

    elif key == "bottom-edge-inset":
        parsed_inset = _validate_bottom_edge_inset_value(value)
        if parsed_inset is None:
            print(json.dumps({"error": f"Invalid bottom edge inset: {value}"}))
            return 1
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        if _detect_window_transition(open_block, close_block, anim_file=anim_file) != "abyss-liquid":
            print(json.dumps({"success": True, "changed": False, "skipped": True}))
            return 0

        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        has_helpers = bool(_BOTTOM_EDGE_INSET_RE.search(open_src) and _BOTTOM_EDGE_INSET_RE.search(close_src))
        next_content = content
        if has_helpers:
            if open_ext is not None and close_ext is not None:
                o_new = _apply_bottom_edge_inset_to_shader(open_src, parsed_inset)
                c_new = _apply_bottom_edge_inset_to_shader(close_src, parsed_inset)
                if o_new == open_src and c_new == close_src:
                    print(json.dumps({"success": True, "changed": False}))
                    return 0
                writes = []
                if o_new != open_src:
                    writes.append((_resolve_shader_file_path(anim_file, open_ext), o_new))
                if c_new != close_src:
                    writes.append((_resolve_shader_file_path(anim_file, close_ext), c_new))
                return _write_validated_files(writes[0][0], None, None, writes)
            for anim_type in ("window-open", "window-close"):
                ext = open_ext if anim_type == "window-open" else close_ext
                if ext is not None:
                    cur_src = open_src if anim_type == "window-open" else close_src
                    upd = _apply_bottom_edge_inset_to_shader(cur_src, parsed_inset)
                    if upd != cur_src:
                        extra_shader_writes.append((_resolve_shader_file_path(anim_file, ext), upd))
                    continue
                anim_bounds = _find_block_bounds(next_content, "animations", top_level=True)
                sub_bounds = (
                    _find_block_bounds(
                        next_content[anim_bounds[1] : anim_bounds[2]],
                        anim_type,
                        top_level=True,
                    )
                    if anim_bounds is not None
                    else None
                )
                if anim_bounds is not None and sub_bounds is not None:
                    abs_start = anim_bounds[1] + sub_bounds[1]
                    abs_end = anim_bounds[1] + sub_bounds[2]
                    updated_sub = _apply_bottom_edge_inset_to_shader(
                        next_content[abs_start:abs_end], parsed_inset
                    )
                    next_content = (
                        next_content[:abs_start] + updated_sub + next_content[abs_end:]
                    )
        else:
            preserved_width = _parse_open_screen_width(open_src)
            preserved_height = _parse_open_screen_height(open_src)
            preserved_surface, preserved_accent = _parse_liquid_theme_colors(open_src, close_src)
            preserved_opacity = _parse_liquid_opacity(open_src, close_src)
            if _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None:
                next_kdl, writes = _write_external_all(
                    content,
                    open_ext,
                    close_ext,
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    parsed_inset,
                    preserved_surface,
                    preserved_accent,
                    preserved_opacity,
                )
                if next_kdl is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                next_content = next_kdl
                extra_shader_writes = writes
            else:
                for anim_type in ("window-open", "window-close"):
                    updated = _replace_animation_type_block(
                        next_content,
                        anim_type,
                        _render_window_transition_body(
                            anim_type,
                            "abyss-liquid",
                            preserved_width if anim_type == "window-open" else 0.0,
                            preserved_surface,
                            preserved_accent,
                            preserved_height if anim_type == "window-open" else 0.0,
                            parsed_inset,
                            preserved_opacity,
                        ),
                    )
                    if updated is None:
                        print(json.dumps({"error": "animations block not found"}))
                        return 1
                    next_content = updated

        if next_content == content and not extra_shader_writes:
            print(json.dumps({"success": True, "changed": False}))
            return 0
        content = next_content

    elif key == "liquid-opacity":
        parsed_opacity = _validate_liquid_opacity_value(value)
        if parsed_opacity is None:
            print(json.dumps({"error": f"Invalid liquid opacity: {value}"}))
            return 1
        clean = _strip_kdl_line_comments(content)
        anim_block = _extract_block(clean, "animations", top_level=True)
        open_block = _extract_block(anim_block, "window-open", top_level=True) if anim_block else None
        close_block = _extract_block(anim_block, "window-close", top_level=True) if anim_block else None
        if _detect_window_transition(open_block, close_block, anim_file=anim_file) != "abyss-liquid":
            print(json.dumps({"success": True, "changed": False, "skipped": True}))
            return 0

        open_ext = _extract_custom_shader_path(open_block)
        close_ext = _extract_custom_shader_path(close_block)
        open_src = _effective_shader_text(open_block, anim_file)
        close_src = _effective_shader_text(close_block, anim_file)
        has_helpers = bool(_LIQUID_OPACITY_RE.search(open_src) and _LIQUID_OPACITY_RE.search(close_src))
        next_content = content
        if has_helpers:
            if open_ext is not None and close_ext is not None:
                o_new = _apply_liquid_opacity_to_shader(open_src, parsed_opacity)
                c_new = _apply_liquid_opacity_to_shader(close_src, parsed_opacity)
                if o_new == open_src and c_new == close_src:
                    print(json.dumps({"success": True, "changed": False}))
                    return 0
                writes = []
                if o_new != open_src:
                    writes.append((_resolve_shader_file_path(anim_file, open_ext), o_new))
                if c_new != close_src:
                    writes.append((_resolve_shader_file_path(anim_file, close_ext), c_new))
                return _write_validated_files(writes[0][0], None, None, writes)
            for anim_type in ("window-open", "window-close"):
                ext = open_ext if anim_type == "window-open" else close_ext
                if ext is not None:
                    cur_src = open_src if anim_type == "window-open" else close_src
                    upd = _apply_liquid_opacity_to_shader(cur_src, parsed_opacity)
                    if upd != cur_src:
                        extra_shader_writes.append((_resolve_shader_file_path(anim_file, ext), upd))
                    continue
                anim_bounds = _find_block_bounds(next_content, "animations", top_level=True)
                sub_bounds = (
                    _find_block_bounds(
                        next_content[anim_bounds[1] : anim_bounds[2]],
                        anim_type,
                        top_level=True,
                    )
                    if anim_bounds is not None
                    else None
                )
                if anim_bounds is not None and sub_bounds is not None:
                    abs_start = anim_bounds[1] + sub_bounds[1]
                    abs_end = anim_bounds[1] + sub_bounds[2]
                    updated_sub = _apply_liquid_opacity_to_shader(
                        next_content[abs_start:abs_end], parsed_opacity
                    )
                    next_content = (
                        next_content[:abs_start] + updated_sub + next_content[abs_end:]
                    )
        else:
            preserved_width = _parse_open_screen_width(open_src)
            preserved_height = _parse_open_screen_height(open_src)
            preserved_inset = _parse_bottom_edge_inset(open_src, close_src)
            preserved_surface, preserved_accent = _parse_liquid_theme_colors(open_src, close_src)
            if _niri_v2612_live_compositor_active() or open_ext is not None or close_ext is not None:
                next_kdl, writes = _write_external_all(
                    content,
                    open_ext,
                    close_ext,
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    preserved_inset,
                    preserved_surface,
                    preserved_accent,
                    parsed_opacity,
                )
                if next_kdl is None:
                    print(json.dumps({"error": "animations block not found"}))
                    return 1
                next_content = next_kdl
                extra_shader_writes = writes
            else:
                for anim_type in ("window-open", "window-close"):
                    updated = _replace_animation_type_block(
                        next_content,
                        anim_type,
                        _render_window_transition_body(
                            anim_type,
                            "abyss-liquid",
                            preserved_width if anim_type == "window-open" else 0.0,
                            preserved_surface,
                            preserved_accent,
                            preserved_height if anim_type == "window-open" else 0.0,
                            preserved_inset,
                            parsed_opacity,
                        ),
                    )
                    if updated is None:
                        print(json.dumps({"error": "animations block not found"}))
                        return 1
                    next_content = updated

        if next_content == content and not extra_shader_writes:
            print(json.dumps({"success": True, "changed": False}))
            return 0
        content = next_content

    elif "." in key:
        # Per-type spring param: e.g. "window-open.damping-ratio" "0.98"
        anim_type, param = key.split(".", 1)
        if anim_type not in ANIMATION_TYPES:
            print(json.dumps({"error": f"Unknown animation type: {anim_type}"}))
            return 1
        if param not in ("enabled", "damping-ratio", "stiffness", "epsilon"):
            print(json.dumps({"error": f"Unknown spring param: {param}"}))
            return 1

        anim_block = _extract_block(content, "animations", top_level=True)
        if anim_block is None:
            print(json.dumps({"error": "animations block not found"}))
            return 1

        type_block = _extract_block(anim_block, anim_type)

        if param == "enabled":
            if type_block is not None:
                content = _toggle_flag(content, anim_type, "off", value != "on")
            elif value != "on":
                content = re.sub(
                    r"(animations\s*\{)\s*\n",
                    rf"\g<1>\n    {anim_type} {{\n        off\n    }}\n",
                    content,
                    count=1,
                )
            return _write_validated(anim_file, content)

        defaults = ANIMATION_DEFAULTS[anim_type]
        default_spring_map = {
            "damping-ratio": str(defaults["damping_ratio"]),
            "stiffness": str(int(defaults["stiffness"])),
            "epsilon": str(defaults["epsilon"]),
        }
        default_spring_map[param] = str(value)
        full_spring_line = (
            f"spring damping-ratio={default_spring_map['damping-ratio']} "
            f"stiffness={default_spring_map['stiffness']} "
            f"epsilon={default_spring_map['epsilon']}"
        )

        if type_block is not None:
            spring_match = re.search(r"spring\s+(.*)", type_block)
            if spring_match:
                old_spring_line = spring_match.group(0)
                if re.search(rf"{re.escape(param)}=[\d.]+", old_spring_line):
                    new_spring_line = re.sub(
                        rf"{re.escape(param)}=[\d.]+",
                        f"{param}={value}",
                        old_spring_line,
                    )
                else:
                    new_spring_line = old_spring_line + f" {param}={value}"
                content = content.replace(old_spring_line, new_spring_line, 1)
            else:
                type_pattern = rf"({re.escape(anim_type)}\s*\{{)"
                content = re.sub(
                    type_pattern,
                    rf"\g<1>\n        {full_spring_line}",
                    content,
                    count=1,
                )
        else:
            content = re.sub(
                r"(animations\s*\{)\s*\n",
                rf"\g<1>\n    {anim_type} {{\n        {full_spring_line}\n    }}\n",
                content,
                count=1,
            )

    else:
        print(json.dumps({"error": f"Unknown animations key: {key}"}))
        return 1

    return _write_validated_files(anim_file, anim_file, content, extra_shader_writes)


def _write_validated_files(report_path, kdl_path, kdl_content, extra_files=None, silent=False):
    extra_files = list(extra_files or [])
    backups = []
    for p, content in extra_files:
        backups.append((p, p.read_bytes() if p.exists() else None))
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8")
    if kdl_path is not None and kdl_content is not None:
        backups.append((kdl_path, kdl_path.read_bytes() if kdl_path.exists() else None))
        kdl_path.parent.mkdir(parents=True, exist_ok=True)
        kdl_path.write_text(kdl_content, encoding="utf-8")

    valid, err = _validate_config()
    if not valid:
        for p, backup in reversed(backups):
            if backup is not None:
                p.write_bytes(backup)
            else:
                p.unlink(missing_ok=True)
        if not silent:
            print(json.dumps({"success": False, "error": f"Validation failed: {err}"}))
        return 1

    try:
        default_niri_dir = (Path.home() / ".config" / "niri").resolve()
        modified_paths = [p for p, _ in backups]
        if (
            os.environ.get("NIRI_SOCKET")
            and not os.environ.get("ALIS_NIRI_SKIP_RELOAD")
            and any(p.resolve().is_relative_to(default_niri_dir) for p in modified_paths)
        ):
            run_niri("action", "load-config-file")
    except Exception:
        pass

    if not silent:
        print(json.dumps({"success": True, "file": str(report_path)}))
    return 0


def _update_global_window_rule_prop(content: str, kdl_prop: str, value: str, create_if_missing: bool) -> tuple[str, bool]:
    for _, inner_start, inner_end, _, block in _iter_window_rule_blocks(content):
        if _is_global_window_rule_block(block):
            new_block = _set_in_block(block, kdl_prop, str(value))
            return content[:inner_start] + new_block + content[inner_end:], True
    if not create_if_missing:
        return content, False
    new_rule = f"window-rule {{\n    {kdl_prop} {value}\n}}\n\n"
    first_rule = next(_iter_window_rule_blocks(content), None)
    if first_rule is not None:
        idx = first_rule[0]
        return content[:idx] + new_rule + content[idx:], True
    return (content.rstrip() + "\n\n" + new_rule.strip() + "\n") if content.strip() else (new_rule.strip() + "\n"), True


def _update_inactive_window_rule_opacity(content: str, value: str, create_if_missing: bool) -> tuple[str, bool]:
    for _, inner_start, inner_end, _, block in _iter_window_rule_blocks(content):
        if _is_inactive_window_rule_block(block):
            new_block = _set_in_block(block, "opacity", str(value))
            return content[:inner_start] + new_block + content[inner_end:], True
    if not create_if_missing:
        return content, False
    return (
        content.rstrip()
        + f"\n\nwindow-rule {{\n    match is-active=false\n    opacity {value}\n}}\n",
        True,
    )


def _set_window_rules(config_dir, key, value):
    rules_file = resolve_niri_section_file("config.d/30-window-rules.kdl")
    extra_file = resolve_niri_section_file("config.d/90-user-extra.kdl")
    if not rules_file.exists():
        print(json.dumps({"error": "window rules config file not found"}))
        return 1

    content = rules_file.read_text()

    if key == "corner-radius":
        content, _ = _update_global_window_rule_prop(
            content, "geometry-corner-radius", str(value), create_if_missing=True
        )
        if extra_file.exists() and extra_file != rules_file:
            extra_content = extra_file.read_text()
            for _, _, _, _, block in _iter_window_rule_blocks(extra_content):
                if _is_global_window_rule_block(block) and re.search(
                    r"^\s*geometry-corner-radius\b", _strip_kdl_line_comments(block), re.MULTILINE
                ):
                    next_extra, changed = _update_global_window_rule_prop(
                        extra_content, "geometry-corner-radius", str(value), create_if_missing=False
                    )
                    if changed:
                        _write_validated(extra_file, next_extra, silent=True)
                    break

    elif key == "inactive-opacity":
        content, _ = _update_inactive_window_rule_opacity(
            content, str(value), create_if_missing=True
        )
        if extra_file.exists() and extra_file != rules_file:
            extra_content = extra_file.read_text()
            for _, _, _, _, block in _iter_window_rule_blocks(extra_content):
                if _is_inactive_window_rule_block(block) and re.search(
                    r"^\s*opacity\b", _strip_kdl_line_comments(block), re.MULTILINE
                ):
                    next_extra, changed = _update_inactive_window_rule_opacity(
                        extra_content, str(value), create_if_missing=False
                    )
                    if changed:
                        _write_validated(extra_file, next_extra, silent=True)
                    break

    elif key == "clip-to-geometry":
        content, _ = _update_global_window_rule_prop(
            content, "clip-to-geometry", str(value), create_if_missing=True
        )
        if extra_file.exists() and extra_file != rules_file:
            extra_content = extra_file.read_text()
            for _, _, _, _, block in _iter_window_rule_blocks(extra_content):
                if _is_global_window_rule_block(block) and re.search(
                    r"^\s*clip-to-geometry\b", _strip_kdl_line_comments(block), re.MULTILINE
                ):
                    next_extra, changed = _update_global_window_rule_prop(
                        extra_content, "clip-to-geometry", str(value), create_if_missing=False
                    )
                    if changed:
                        _write_validated(extra_file, next_extra, silent=True)
                    break

    else:
        print(json.dumps({"error": f"Unknown window-rules key: {key}"}))
        return 1

    return _write_validated(rules_file, content)


# ─── Surgical helpers ─────────────────────────────────────────────────


def _write_validated(filepath, content, silent=False):
    """Write content to file, then validate. If invalid, restore original and report error."""
    backup = filepath.read_text() if filepath.exists() else None
    filepath.write_text(content)

    valid, err = _validate_config()
    if not valid:
        if backup is not None:
            filepath.write_text(backup)
        else:
            filepath.unlink(missing_ok=True)
        if not silent:
            print(json.dumps({"success": False, "error": f"Validation failed: {err}"}))
        return 1

    # Trigger Niri hot-reload when editing the active user config under ~/.config/niri
    try:
        default_niri_dir = (Path.home() / ".config" / "niri").resolve()
        if (
            os.environ.get("NIRI_SOCKET")
            and not os.environ.get("ALIS_NIRI_SKIP_RELOAD")
            and filepath.resolve().is_relative_to(default_niri_dir)
        ):
            run_niri("action", "load-config-file")
    except Exception:
        pass

    if not silent:
        print(json.dumps({"success": True, "file": str(filepath)}))
    return 0


def _toggle_flag(content, parent_section, flag_name, enable, top_level=False):
    """Toggle a standalone flag (like `tap`, `natural-scroll`, `numlock`)
    inside a KDL subsection. Enable=True adds/uncomments, Enable=False
    removes/comments the flag line."""
    escaped_flag = re.escape(flag_name)

    bounds = _find_block_bounds(content, parent_section, top_level=top_level)
    if bounds is None:
        return content

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]

    # Check if flag exists (uncommented)
    has_flag = bool(re.search(rf"^\s*{escaped_flag}\s*$", block_content, re.MULTILINE))
    # Check if flag exists commented out
    has_commented = bool(
        re.search(rf"^\s*//\s*{escaped_flag}\s*$", block_content, re.MULTILINE)
    )

    if enable and has_flag:
        return content  # Already enabled
    elif enable and has_commented:
        # Uncomment
        new_block = re.sub(
            rf"^(\s*)//\s*{escaped_flag}\s*$",
            rf"\g<1>{flag_name}",
            block_content,
            flags=re.MULTILINE,
            count=1,
        )
    elif enable:
        # Add flag — find good insertion point (before closing brace)
        new_block = block_content.rstrip() + f"\n        {flag_name}\n    "
    elif not enable and has_flag:
        new_block = re.sub(
            rf"^[ \t]*{escaped_flag}[ \t]*\n",
            "",
            block_content,
            flags=re.MULTILINE,
            count=1,
        )
    elif not enable and has_commented:
        return content  # Already disabled
    else:
        return content  # Flag doesn't exist and we want it off — nothing to do

    return content[:inner_start] + new_block + content[inner_end:]


def _set_value_in_subsection(content, section, prop, value):
    """Replace a key-value pair inside a section block."""
    return _set_value_in_block(content, section, prop, value)


def _remove_key_from_section(content, section, prop, top_level=False):
    bounds = _find_block_bounds(content, section, top_level=top_level)
    if not bounds:
        return content

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    new_block = _remove_key_from_block_content(block_content, prop)
    return content[:inner_start] + new_block + content[inner_end:]


def _ensure_subsection(content, parent_section, subsection):
    parent_bounds = _find_block_bounds(content, parent_section, top_level=True)
    if not parent_bounds:
        return content

    if _find_block_bounds(content, subsection):
        return content

    _, inner_start, inner_end, _ = parent_bounds
    parent_content = content[inner_start:inner_end]
    new_parent_content = parent_content.rstrip() + f"\n    {subsection} {{\n    }}\n"
    return content[:inner_start] + new_parent_content + content[inner_end:]


def _set_value_in_block(content, section, prop, value, top_level=False):
    bounds = _find_block_bounds(content, section, top_level=top_level)
    if not bounds:
        return content

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    new_block = _set_in_block(block_content, prop, value)
    return content[:inner_start] + new_block + content[inner_end:]


def _toggle_subsection_enabled(content, section, enable):
    """Toggle the `off` flag inside a subsection block (border, focus-ring, shadow)."""
    bounds = _find_block_bounds(content, section)
    if not bounds:
        return content

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    has_off = bool(re.search(r"^\s*off\s*$", block_content, re.MULTILINE))

    if enable and has_off:
        new_block = re.sub(
            r"^[ \t]*off\s*\n", "", block_content, flags=re.MULTILINE, count=1
        )
    elif not enable and not has_off:
        new_block = "\n        off\n" + block_content.lstrip("\n")
    else:
        return content  # Already in desired state

    return content[:inner_start] + new_block + content[inner_end:]


def _remove_key_from_block_content(block_content, key):
    return re.sub(
        rf"(?m)^[ \t]*{re.escape(key)}(?:[ \t]+[^\n]*)?[ \t]*;?[ \t]*(?:\r?\n|$)",
        "",
        block_content,
        count=1,
    )


def _set_xkb_value(content, prop, value):
    kb_bounds = _find_block_bounds(content, "keyboard")
    if not kb_bounds:
        return content

    kb_start, kb_inner_start, kb_inner_end, kb_end = kb_bounds
    kb_content = content[kb_inner_start:kb_inner_end]
    xkb_bounds = _find_block_bounds(kb_content, "xkb")
    if not xkb_bounds:
        if not value:
            return content
        opening_line = content[kb_start:kb_inner_start].splitlines()[-1]
        keyboard_indent = re.match(r"\s*", opening_line).group(0)
        xkb_indent = keyboard_indent + "    "
        prop_indent = xkb_indent + "    "
        trailing = kb_content[len(kb_content.rstrip()) :]
        if not trailing:
            trailing = "\n" + keyboard_indent
        new_xkb_block = (
            f'{xkb_indent}xkb {{\n'
            f'{prop_indent}{prop} "{value}"\n'
            f"{xkb_indent}}}"
        )
        new_kb_content = kb_content.rstrip() + "\n" + new_xkb_block + trailing
        return content[:kb_inner_start] + new_kb_content + content[kb_inner_end:]

    _, xkb_inner_start, xkb_inner_end, _ = xkb_bounds
    xkb_content = kb_content[xkb_inner_start:xkb_inner_end]
    if value:
        new_xkb_content = _set_in_block(xkb_content, prop, f'"{value}"')
    else:
        new_xkb_content = _remove_key_from_block_content(xkb_content, prop)

    new_kb_content = (
        kb_content[:xkb_inner_start] + new_xkb_content + kb_content[xkb_inner_end:]
    )
    return content[:kb_inner_start] + new_kb_content + content[kb_inner_end:]


def _set_shadow_offset(content, value):
    parts = [part.strip() for part in str(value).split(",", 1)]
    if len(parts) != 2:
        return content
    return _set_value_in_block(
        content, "shadow", "offset", f"x={parts[0]} y={parts[1]}"
    )


# ─── Keybinds ──────────────────────────────────────────────────────────
#
# Inlined from parse_niri_keybinds.py to avoid import-path fragility when
# niri-config.py is called with a full path from the alis launcher.

_KB_ACTION_MAP = {
    "toggle-overview": "Niri Overview",
    "quit": "Quit Niri",
    "toggle-keyboard-shortcuts-inhibit": "Toggle shortcuts inhibit",
    "power-off-monitors": "Power off monitors",
    "show-hotkey-overlay": "Niri hotkey overlay",
    "close-window": "Close window",
    "maximize-column": "Maximize column",
    "maximize-window-to-edges": "Maximize to edges",
    "fullscreen-window": "Fullscreen",
    "toggle-window-floating": "Toggle floating",
    "switch-focus-between-floating-and-tiling": "Switch float/tile focus",
    "center-column": "Center column",
    "center-visible-columns": "Center visible columns",
    "expand-column-to-available-width": "Expand to available width",
    "consume-or-expel-window-left": "Consume/expel left",
    "consume-or-expel-window-right": "Consume/expel right",
    "expel-window-from-column": "Expel from column",
    "consume-window-into-column": "Consume into column",
    "switch-preset-column-width": "Cycle column width",
    "switch-preset-window-height": "Cycle window height",
    "reset-window-height": "Reset window height",
    "toggle-column-tabbed-display": "Toggle tabbed display",
    "focus-column-left": "Focus left",
    "focus-column-right": "Focus right",
    "focus-window-up": "Focus up",
    "focus-window-down": "Focus down",
    "focus-column-first": "Focus first column",
    "focus-column-last": "Focus last column",
    "focus-monitor-left": "Focus monitor left",
    "focus-monitor-right": "Focus monitor right",
    "focus-monitor-up": "Focus monitor up",
    "focus-monitor-down": "Focus monitor down",
    "move-column-left": "Move left",
    "move-column-right": "Move right",
    "move-window-up": "Move up",
    "move-window-down": "Move down",
    "move-column-to-first": "Move to first",
    "move-column-to-last": "Move to last",
    "move-column-to-monitor-left": "Move to monitor left",
    "move-column-to-monitor-right": "Move to monitor right",
    "move-column-to-monitor-up": "Move to monitor up",
    "move-column-to-monitor-down": "Move to monitor down",
    "focus-workspace-up": "Previous workspace",
    "focus-workspace-down": "Next workspace",
    "move-column-to-workspace-up": "Move to prev workspace",
    "move-column-to-workspace-down": "Move to next workspace",
    "move-workspace-up": "Move workspace up",
    "move-workspace-down": "Move workspace down",
    "screenshot": "Screenshot",
    "screenshot-screen": "Screenshot screen",
    "screenshot-window": "Screenshot window",
}

_KB_IPC_MAP = {
    ("altSwitcher", "next"): "Next window",
    ("altSwitcher", "previous"): "Previous window",
    ("overview", "toggle"): "Alis Overview",
    ("dashboard", "toggle"): "Dashboard",
    ("clipboard", "toggle"): "Clipboard",
    ("lock", "activate"): "Lock screen",
    ("lock", "focus"): "Focus lock screen",
    ("region", "screenshot"): "Screenshot region",
    ("region", "ocr"): "OCR region",
    ("region", "search"): "Reverse image search",
    ("region", "menu"): "Snip menu",
    ("region", "recordWithSound"): "Record region (with audio)",
    ("region", "record"): "Record region",
    ("colorpicker", "start"): "Color picker",
    ("wallpaperSelector", "toggle"): "Wallpaper selector",
    ("settings", "open"): "Settings",
    ("cheatsheet", "toggle"): "Cheatsheet",
    ("panelFamily", "cycle"): "Cycle panel style",
    ("session", "toggle"): "Session dialog",
    ("sidebarLeft", "toggle"): "Left sidebar",
    ("sidebarRight", "toggle"): "Right sidebar",
    ("ipc", "aqua"): "Companion Chatbox",
    ("aqua", "chat"): "Companion Chatbox",
    ("aqua", "toggleVoice"): "Companion Voice",
    ("aqua", "panicStop"): "Companion Panic Stop",
    ("ipc", "companion"): "Companion Chatbox",
    ("companion", "chat"): "Companion Chatbox",
    ("touchpad", "toggle"): "Toggle touchpad",
    ("browser", "open"): "Browser",
    ("browser", "new"): "Browser (new window)",
    ("audio", "volumeUp"): "Volume up",
    ("audio", "volumeDown"): "Volume down",
    ("audio", "mute"): "Mute audio",
    ("audio", "micMute"): "Mute microphone",
    ("brightness", "increment"): "Brightness up",
    ("brightness", "decrement"): "Brightness down",
    ("mpris", "playPause"): "Play/Pause",
    ("mpris", "next"): "Next track",
    ("mpris", "previous"): "Previous track",
    ("notifications", "clearAll"): "Clear notifications",
    ("gamemode", "toggle"): "Toggle game mode",
    ("launcher", "terminal"): "Terminal",
    ("launcher", "terminal-new"): "Terminal (new window)",
    ("launcher", "terminal-yazi"): "Terminal (yazi)",
    ("launcher", "files"): "File manager",
    ("launcher", "files-new"): "File manager (new window)",
    ("launcher", "editor"): "Text editor",
    ("launcher", "editor-new"): "Text editor (new window)",
    ("launcher", "close-window"): "Close window",
    ("nexus", "toggle"): "Nexus",
    ("nexus", "open"): "Nexus",
    ("nexus", "openOverlay"): "Nexus (overlay)",
    ("nexus", "openWindow"): "Nexus (window)",
    ("nexus", "close"): "Nexus (close)",
    ("nexus", "quit"): "Nexus (quit)",
    ("nexus", "daily"): "Nexus (daily note)",
    ("local-music", "toggle"): "Local Music",
    ("local-music", "open"): "Local Music",
    ("local-music", "openOverlay"): "Local Music (overlay)",
    ("local-music", "openWindow"): "Local Music (window)",
    ("local-music", "close"): "Local Music (close)",
    ("local-music", "quit"): "Local Music (quit)",
    ("exercises-tracker", "toggle"): "Exercises Tracker",
    ("exercises-tracker", "open"): "Exercises Tracker",
    ("exercises-tracker", "openOverlay"): "Exercises Tracker (overlay)",
    ("exercises-tracker", "openWindow"): "Exercises Tracker (window)",
    ("exercises-tracker", "close"): "Exercises Tracker (close)",
    ("exercises-tracker", "quit"): "Exercises Tracker (quit)",
    ("spaced-repetition", "toggle"): "Spaced Repetition",
    ("spaced-repetition", "open"): "Spaced Repetition",
    ("spaced-repetition", "openOverlay"): "Spaced Repetition (overlay)",
    ("spaced-repetition", "openWindow"): "Spaced Repetition (window)",
    ("spaced-repetition", "close"): "Spaced Repetition (close)",
    ("spaced-repetition", "quit"): "Spaced Repetition (quit)",
    ("planner", "toggle"): "Planner",
    ("planner", "open"): "Planner",
    ("planner", "openOverlay"): "Planner (overlay)",
    ("planner", "openWindow"): "Planner (window)",
    ("planner", "openWeek"): "Planner (weekly)",
    ("planner", "openYear"): "Planner (yearly)",
    ("planner", "openDate"): "Planner (date)",
    ("planner", "close"): "Planner (close)",
    ("planner", "quit"): "Planner (quit)",
}

_KB_TERMINALS = [
    "foot",
    "kitty",
    "alacritty",
    "wezterm",
    "ghostty",
    "konsole",
    "gnome-terminal",
]
_KB_FILE_MANAGERS = ["alis-files", "dolphin", "nautilus", "thunar", "nemo", "pcmanfm", "ranger", "yazi"]
_KB_BROWSERS = ["firefox", "zen-browser", "chromium", "brave", "vivaldi"]


def _kb_parse_alis_action(action: str):
    """Detect alis IPC calls and return (target, function) or None."""
    m = re.search(
        r'spawn\s+"(?:[^"]*/)?alis"\s+"ipc"\s+"call"\s+"([\w-]+)"\s+"([\w-]+)"', action
    )
    if m:
        return m.group(1), m.group(2)
    m = re.search(
        r'spawn\s+"(?:[^"]*/)?alis"\s+"ipc"\s+"([\w-]+)"\s+"([\w-]+)"', action
    )
    if m:
        return m.group(1), m.group(2)
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"settings"(?:\s|;|$)', action):
        return "settings", "open"
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"terminal"(?:\s|;|$)', action):
        if '"yazi"' in action:
            return "launcher", "terminal-yazi"
        if '"--new"' in action:
            return "launcher", "terminal-new"
        return "launcher", "terminal"
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"close-window"(?:\s|;|$)', action):
        return "launcher", "close-window"
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"browser"(?:\s|;|$)', action):
        if '"--new"' in action:
            return "browser", "new"
        return "browser", "open"
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"(?:files|file-manager)"(?:\s|;|$)', action):
        if '"--new"' in action:
            return "launcher", "files-new"
        return "launcher", "files"
    if re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"editor"(?:\s|;|$)', action):
        if '"--new"' in action:
            return "launcher", "editor-new"
        return "launcher", "editor"
    m = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"([\w-]+)"\s+"([\w-]+)"', action)
    if m:
        return m.group(1), m.group(2)
    return None


def _kb_generate_comment(action: str) -> str:
    """Return a human-readable description for a niri action string."""
    action = action.strip()
    if action in _KB_ACTION_MAP:
        return _KB_ACTION_MAP[action]
    m = re.match(r"(focus-workspace|move-column-to-workspace)\s+(\d+)", action)
    if m:
        verb = "Focus" if "focus" in m.group(1) else "Move to"
        return f"{verb} workspace {m.group(2)}"
    m = re.match(r'set-(column-width|window-height)\s+"([+-]\d+%?)"', action)
    if m:
        target = "column" if "column" in m.group(1) else "window"
        val = m.group(2)
        direction = "Shrink" if val.startswith("-") else "Grow"
        return f"{direction} {target} {val.lstrip('+-')}"
    if action.startswith("spawn"):
        alis = _kb_parse_alis_action(action)
        if alis:
            return _KB_IPC_MAP.get(alis, f"{alis[0]} {alis[1]}")
        m = re.search(r'ipc.*call.*"(\w+)".*"(\w+)"', action)
        if m:
            return _KB_IPC_MAP.get(
                (m.group(1), m.group(2)), f"{m.group(1)} {m.group(2)}"
            )
        if "launch-terminal.sh" in action or any(t in action for t in _KB_TERMINALS):
            return "Terminal"
        if any(fm in action for fm in _KB_FILE_MANAGERS):
            return "File manager"
        if any(br in action for br in _KB_BROWSERS):
            return "Browser"
        if "wpctl" in action:
            return (
                ("Volume up" if "+" in action else "Volume down")
                if "set-volume" in action
                else "Mute toggle"
            )
        if "brightnessctl" in action or "light" in action:
            return (
                "Brightness up"
                if ("+" in action or "inc" in action)
                else "Brightness down"
            )
        if "close-window" in action:
            return "Close window"
        m = re.search(r'spawn\s+"([^"]+)"', action)
        if m:
            app = m.group(1)
            base = app.split("/")[-1] if "/" in app else app
            if base.count(".") >= 2:
                base = base.split(".")[-1]
            return base
    return action[:30] + "..." if len(action) > 30 else action


def _kb_categorize(description: str, action: str) -> str:
    """Return the category name for a keybind given its description and action."""
    desc = description.lower()
    act = action.lower()

    if any(
        x in desc
        for x in [
            "niri overview",
            "quit niri",
            "inhibit",
            "power off",
            "hotkey overlay",
        ]
    ):
        return "System"
    if any(
        x in desc
        for x in [
            "alis ",
            "clipboard",
            "lock screen",
            "wallpaper",
            "settings",
            "cheatsheet",
            "panel style",
            "left sidebar",
            "right sidebar",
            "companion chat",
            "companion chatbox",
            "companion voice",
            "companion panic",
            "dashboard",
        ]
    ):
        return "Alis Shell"
    alis = _kb_parse_alis_action(action)
    if alis:
        target, fn = alis
        if target in (
            "overview",
            "dashboard",
            "clipboard",
            "lock",
            "wallpaperSelector",
            "settings",
            "cheatsheet",
            "panelFamily",
            "session",
            "sidebarLeft",
            "sidebarRight",
            "aqua",
            "companion",
            "ipc",
        ):
            return "Alis Shell"
        if target == "touchpad":
            return "System"
        if target in ("region", "colorpicker"):
            return "Screenshots"
        if target in ("launcher", "browser", "nexus", "local-music", "exercises-tracker", "spaced-repetition", "planner") and fn != "close-window":
            return "Applications"
        if target == "altSwitcher":
            return "Window Switcher"
        if target in ("audio", "mpris"):
            return "Media"
        if target == "brightness":
            return "Brightness"
    if re.search(
        r"ipc.*call.*(overview|dashboard|clipboard|lock|wallpaper|settings|cheatsheet|panelfamily)",
        act,
    ):
        return "Alis Shell"
    if "window" in desc and ("next" in desc or "previous" in desc):
        return "Window Switcher"
    if "altswitcher" in act:
        return "Window Switcher"
    if any(x in desc for x in ["screenshot", "ocr", "image search", "snip menu", "record region", "color picker"]):
        return "Screenshots"
    if any(x in desc for x in ["terminal", "file manager", "browser", "text editor", "nexus", "local music", "exercises tracker", "spaced repetition"]):
        return "Applications"
    if any(x in act for x in _KB_TERMINALS + _KB_FILE_MANAGERS + _KB_BROWSERS):
        return "Applications"
    if any(
        x in desc
        for x in [
            "close",
            "maximize",
            "fullscreen",
            "floating",
            "consume",
            "expel",
            "float/tile",
        ]
    ):
        return "Window Management"
    if "close-window" in act:
        return "Window Management"
    if any(
        x in desc
        for x in [
            "cycle column",
            "cycle window",
            "reset window",
            "center column",
            "center visible",
            "expand to available",
            "tabbed",
        ]
    ):
        return "Layout"
    if any(
        x in act
        for x in [
            "switch-preset-column",
            "switch-preset-window",
            "reset-window-height",
            "center-column",
            "center-visible",
            "expand-column",
            "toggle-column-tabbed",
        ]
    ):
        return "Layout"
    if any(
        x in desc
        for x in ["shrink column", "grow column", "shrink window", "grow window"]
    ):
        return "Resize"
    if any(x in act for x in ["set-column-width", "set-window-height"]):
        return "Resize"
    if "monitor" in desc:
        return "Monitors"
    if any(
        x in act
        for x in [
            "focus-monitor",
            "move-column-to-monitor",
            "move-window-to-monitor",
            "move-workspace-to-monitor",
        ]
    ):
        return "Monitors"
    if "focus" in desc and "workspace" not in desc:
        return "Focus"
    if "move" in desc and "workspace" not in desc and "track" not in desc:
        return "Move Windows"
    if "workspace" in desc:
        return "Workspaces"
    if any(
        x in desc
        for x in ["volume", "mute", "play", "pause", "track", "audio", "microphone"]
    ):
        return "Media"
    if "mpris" in act or "audio" in act:
        return "Media"
    if "brightness" in desc:
        return "Brightness"
    if act.startswith("spawn "):
        return "Applications"
    return "Other"


def _kb_extract_child_block(text: str, keyword: str) -> str | None:
    struct = _kdl_structural_view(text)
    pat = re.compile(rf"(?<![A-Za-z0-9_-]){re.escape(keyword)}\s*\{{")
    for m in pat.finditer(struct):
        if struct[: m.start()].count("{") != struct[: m.start()].count("}"):
            continue
        depth = 1
        i = m.end()
        while i < len(struct) and depth > 0:
            if struct[i] == "{":
                depth += 1
            elif struct[i] == "}":
                depth -= 1
            i += 1
        if depth == 0:
            return text[m.end() : i - 1].strip()
    return None


def _kb_effective_action(action: str) -> str:
    struct = _kdl_structural_view(action)
    if "{" not in struct:
        return action
    for kw in ("press", "release"):
        sub = _kb_extract_child_block(action, kw)
        if sub is not None:
            cleaned = sub.rstrip(";").strip()
            if cleaned:
                return cleaned
    return action


def _kb_match_bind_head(candidate: str, cand_struct: str):
    """Match `<key_combo> [options] {` against structural view so `{` inside quotes is ignored."""
    m = re.match(r"^([A-Za-z0-9_][A-Za-z0-9+_-]*)\s*(.*?)\{", cand_struct)
    if not m:
        return None
    brace_col = m.end(0) - 1
    key_combo = candidate[m.start(1) : m.end(1)]
    options_raw = candidate[m.end(1) : brace_col].strip()
    return (key_combo, options_raw, brace_col)


def _kb_scan_brace_span(
    block_lines: list,
    struct_lines: list,
    start_idx: int,
    brace_col_in_candidate: int,
    commented: bool,
):
    """Scan balanced `{ ... }` span starting at `start_idx`, supporting nested press/release blocks."""
    raw_first = block_lines[start_idx]
    stripped_first = raw_first.strip()
    if commented:
        cand_first = stripped_first[2:].lstrip()
        first_struct = _kdl_structural_view(cand_first)
    else:
        cand_first = raw_first
        lead_ws = len(raw_first) - len(raw_first.lstrip())
        brace_col_in_candidate = lead_ws + brace_col_in_candidate
        first_struct = struct_lines[start_idx]

    if brace_col_in_candidate >= len(first_struct) or first_struct[brace_col_in_candidate] != "{":
        return None

    depth = 0
    chunks = []
    li = start_idx
    n = len(block_lines)
    while li < n:
        if commented:
            if li == start_idx:
                cand_raw = cand_first
                st_ln = first_struct
                seg_start = brace_col_in_candidate + 1
            else:
                st_raw = block_lines[li].strip()
                if not st_raw:
                    cand_raw = ""
                    st_ln = ""
                    seg_start = 0
                elif st_raw.startswith("//"):
                    cand_raw = st_raw[2:].lstrip()
                    st_ln = _kdl_structural_view(cand_raw)
                    seg_start = 0
                else:
                    return None
        else:
            cand_raw = block_lines[li]
            st_ln = struct_lines[li]
            seg_start = (brace_col_in_candidate + 1) if li == start_idx else 0

        pos = seg_start
        closed = False
        while pos < len(st_ln):
            ch = st_ln[pos]
            if ch == "{":
                depth += 1
            elif ch == "}":
                if depth == 0:
                    chunks.append(cand_raw[seg_start:pos])
                    closed = True
                    break
                depth -= 1
            pos += 1
        if closed:
            return (li + 1, "\n".join(chunks))
        chunks.append(cand_raw[seg_start:])
        li += 1
    return None


def _kb_find_in_block(
    block_lines: list,
    key_combo: str,
    check_commented: bool = False,
    match_normalized: bool = False,
):
    """Locate a keybind in block_lines.

    Returns (start_idx, end_idx_exclusive) covering all lines of the bind
    (including any nested multi-line press/release body), or None if not found.
    """
    escaped = re.escape(key_combo)
    target_norm = _kb_normalize_combo(key_combo) if match_normalized else ""
    struct_lines = _kdl_structural_view("\n".join(block_lines)).split("\n")
    i = 0
    while i < len(block_lines):
        raw_line = block_lines[i]
        stripped = raw_line.strip()
        if check_commented:
            if not stripped.startswith("//"):
                i += 1
                continue
            candidate = stripped[2:].lstrip()
            cand_struct = _kdl_structural_view(candidate)
        else:
            if stripped.startswith("//"):
                i += 1
                continue
            candidate = stripped
            lead_ws = len(raw_line) - len(raw_line.lstrip())
            cand_struct = struct_lines[i][lead_ws:]

        head = _kb_match_bind_head(candidate, cand_struct)
        if head and head[0] in ("press", "release"):
            i += 1
            continue

        matched = False
        if match_normalized:
            m = re.match(r"^([A-Za-z0-9_][A-Za-z0-9+_-]*)(?:\s|$|\{)", cand_struct)
            if m and _kb_normalize_combo(candidate[m.start(1) : m.end(1)]) == target_norm:
                matched = True
        else:
            if re.match(rf"^{escaped}(?:\s|$|\{{)", cand_struct):
                matched = True

        if not matched:
            if head:
                span = _kb_scan_brace_span(block_lines, struct_lines, i, head[2], check_commented)
                if span is not None:
                    i = span[0]
                    continue
            i += 1
            continue

        if head:
            span = _kb_scan_brace_span(block_lines, struct_lines, i, head[2], check_commented)
            if span is not None:
                return (i, span[0])
        return (i, i + 1)

    return None


def _kb_comment_out_span(block_lines: list, start_idx: int, end_idx: int) -> list:
    commented_lines = []
    for line in block_lines[start_idx:end_idx]:
        if line.strip():
            lead = re.match(r"^([ \t]*)", line).group(1)
            commented_lines.append(f"{lead}// {line[len(lead) :]}")
        else:
            commented_lines.append(line)

    prev_idx = start_idx - 1
    while prev_idx >= 0 and not block_lines[prev_idx].strip():
        prev_idx -= 1

    if prev_idx >= 0:
        prev_stripped = block_lines[prev_idx].strip()
        is_desc_comment = (
            prev_stripped.startswith("//")
            and "\u2550" not in prev_stripped
            and "═" not in prev_stripped
        )
        if is_desc_comment:
            prev_line = block_lines[prev_idx]
            lead = re.match(r"^([ \t]*)", prev_line).group(1)
            extra_prefix = [f"{lead}// {prev_line[len(lead) :]}"]
            return (
                block_lines[:prev_idx]
                + extra_prefix
                + commented_lines
                + block_lines[end_idx:]
            )
    return block_lines[:start_idx] + commented_lines + block_lines[end_idx:]


# ─── Keybind commands ──────────────────────────────────────────────────


def _kb_normalize_combo(combo: str) -> str:
    parts = [p for p in (combo or "").split("+") if p]
    if len(parts) <= 1:
        return combo
    mods = sorted({"Super" if p == "Mod" else p for p in parts[:-1]})
    return "+".join(mods + [parts[-1]])


def _kb_parse_binds_block(block_content: str, base_line: int) -> list[dict]:
    parsed = []
    block_lines = block_content.split("\n")
    struct_lines = _kdl_structural_view(block_content).split("\n")
    i = 0
    while i < len(block_lines):
        raw_line = block_lines[i]
        stripped = raw_line.strip()

        # Determine whether this is a commented-out bind
        commented = False
        candidate = stripped
        if stripped.startswith("//"):
            inner = stripped[2:].lstrip()
            inner_struct = _kdl_structural_view(inner)
            # Only promote to "commented bind" if it matches the keybind pattern
            if _kb_match_bind_head(inner, inner_struct) is not None:
                commented = True
                candidate = inner
                cand_struct = inner_struct
            else:
                cand_struct = ""
        else:
            lead_ws = len(raw_line) - len(raw_line.lstrip())
            cand_struct = struct_lines[i][lead_ws:]

        if not candidate or (stripped.startswith("//") and not commented):
            i += 1
            continue

        head = _kb_match_bind_head(candidate, cand_struct)
        if not head:
            i += 1
            continue

        key_combo, options_raw, brace_col = head
        if key_combo in ("press", "release"):
            i += 1
            continue
        # Strip hotkey-overlay-title from the options string — it's KDL metadata, not a bind option
        options_clean = re.sub(
            r'\s*hotkey-overlay-title=(?:"(?:\\.|[^"\\])*"|null)', "", options_raw
        ).strip()

        line_number = base_line + i
        span = _kb_scan_brace_span(
            block_lines, struct_lines, i, brace_col, commented
        )
        if span is None:
            i += 1
            continue
        next_i, raw_body = span
        i = next_i

        cleaned_body = _strip_kdl_line_comments(raw_body)
        body_lines = [ln.strip() for ln in cleaned_body.splitlines() if ln.strip()]
        action_raw = " ".join(body_lines)
        body_struct = _kdl_structural_view(action_raw)
        if "{" in body_struct:
            action = action_raw
        else:
            action = " ".join(ln.rstrip(";") for ln in body_lines)

        desc_action = _kb_effective_action(action)
        description = _kb_generate_comment(desc_action)
        category = _kb_categorize(description, desc_action)

        parsed.append(
            {
                "key_combo": key_combo,
                "options": options_clean,
                "action": action,
                "action_raw": action_raw,
                "category": category,
                "description": description,
                "line_number": line_number,
                "commented": commented,
            }
        )
    return parsed


def cmd_get_binds():
    """Return structured JSON of all keybinds from 70-binds.kdl and 90-user-extra.kdl.

    Output: { binds: [...], categories: [...], config_file: "..." }
    Each bind entry includes key_combo, options, action, action_raw,
    category, description, line_number (1-based, in the file), commented.
    """
    binds_file = resolve_niri_section_file("config.d/70-binds.kdl")
    if not binds_file.exists():
        print(json.dumps({"error": f"Binds file not found: {binds_file}"}))
        return 1

    content = binds_file.read_text()
    bounds = _find_block_bounds(content, "binds", top_level=True)
    if not bounds:
        print(json.dumps({"error": "No binds { } block found in file"}))
        return 1

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    base_line = content[:inner_start].count("\n") + 1
    all_binds = _kb_parse_binds_block(block_content, base_line)

    # Also merge active binds from config.d/90-user-extra.kdl and root config.kdl
    cfg_dir = get_niri_config_dir()
    extra_files = [
        cfg_dir / "config.d/90-user-extra.kdl",
        cfg_dir / "config.kdl",
    ]
    for extra_path in extra_files:
        if extra_path == binds_file or not extra_path.is_file():
            continue
        try:
            extra_content = extra_path.read_text()
        except Exception:
            continue
        extra_bounds = _find_block_bounds(extra_content, "binds", top_level=True)
        if not extra_bounds:
            continue
        _, ex_start, ex_end, _ = extra_bounds
        ex_base_line = extra_content[:ex_start].count("\n") + 1
        extra_binds = _kb_parse_binds_block(extra_content[ex_start:ex_end], ex_base_line)
        for eb in extra_binds:
            if eb.get("commented"):
                continue
            norm = _kb_normalize_combo(eb["key_combo"])
            replaced = False
            for idx, existing in enumerate(all_binds):
                if _kb_normalize_combo(existing["key_combo"]) == norm:
                    all_binds[idx] = eb
                    replaced = True
                    break
            if not replaced:
                all_binds.append(eb)

    _KB_CATEGORY_ORDER = [
        "System",
        "Alis Shell",
        "Window Switcher",
        "Screenshots",
        "Applications",
        "Window Management",
        "Layout",
        "Resize",
        "Focus",
        "Move Windows",
        "Monitors",
        "Workspaces",
        "Media",
        "Brightness",
        "Other",
    ]
    cat_map: dict = {}
    for idx, bind in enumerate(all_binds):
        cat_map.setdefault(bind["category"], []).append(idx)

    categories = []
    seen: set = set()
    for cat in _KB_CATEGORY_ORDER:
        if cat in cat_map:
            categories.append({"name": cat, "binds": cat_map[cat]})
            seen.add(cat)
    for cat, indices in cat_map.items():
        if cat not in seen:
            categories.append({"name": cat, "binds": indices})

    print(
        json.dumps(
            {
                "binds": all_binds,
                "categories": categories,
                "config_file": str(binds_file),
            }
        )
    )
    return 0


def _kb_find_any_span(block_lines: list, combo: str, check_commented: bool = False):
    span = _kb_find_in_block(
        block_lines, combo, check_commented=check_commented, match_normalized=False
    )
    if span is None:
        span = _kb_find_in_block(
            block_lines, combo, check_commented=check_commented, match_normalized=True
        )
    return span


_TUI_APP_BINS = {
    "yazi", "ranger", "lf", "nnn", "vifm", "mc",
    "nvim", "vim", "vi", "nano", "hx", "helix", "micro", "kak",
    "btop", "htop", "top", "nvtop", "nmtui", "pulsemixer", "alsamixer", "lazygit",
}


def _normalize_kdl_bind_action(action: str) -> str:
    """Normalize accidental single-string multi-word or bare TUI `spawn` KDL actions."""
    text = str(action or "").strip()
    if text.endswith(";"):
        text = text[:-1].strip()
    m = re.match(r'^spawn\s+"([^"]+)"$', text)
    if not m:
        return text
    inner = m.group(1).strip()
    if not inner:
        return text
    if any(ch.isspace() for ch in inner) and not Path(inner).exists():
        try:
            parts = shlex.split(inner)
        except ValueError:
            parts = inner.split()
        if len(parts) >= 2 and shutil.which(parts[0]):
            if len(parts) == 2 and Path(parts[0]).name in {"kitty", "foot", "alacritty"} and Path(parts[1]).name.lower() in _TUI_APP_BINS:
                parts = [parts[0], "-e", parts[1]]
            return "spawn " + " ".join(json.dumps(p) for p in parts)
    elif Path(inner).name.lower() in _TUI_APP_BINS:
        local_alis = Path.home() / ".local/bin/alis"
        alis_bin = str(local_alis) if local_alis.exists() else "alis"
        return f'spawn {json.dumps(alis_bin)} "terminal" "-e" {json.dumps(inner)}'
    return text


def _kb_format_bind_line(indent: str, key_combo: str, options: str, action: str) -> str:
    body_suffix = "" if action.rstrip().endswith(";") else ";"
    if options:
        return f"{indent}{key_combo} {options} {{ {action}{body_suffix} }}"
    return f"{indent}{key_combo} {{ {action}{body_suffix} }}"


def cmd_set_bind(args):
    """Add or update a keybind in 70-binds.kdl or 90-user-extra.kdl (surgical edit).

    Usage: set-bind KEY_COMBO ACTION [--options OPTIONS_STRING] [--replace OLD_KEY_COMBO]

    If an active bind with OLD_KEY_COMBO or KEY_COMBO exists in 90-user-extra.kdl
    or 70-binds.kdl it is replaced in-place.
    If a commented bind exists it is uncommented and updated.
    Otherwise the new bind is appended before the closing } of the binds block in 70-binds.kdl.
    The replacement is always written as single-line: KEY [options] { action; }
    """
    if len(args) < 2:
        print(
            json.dumps(
                {
                    "error": "Usage: set-bind KEY_COMBO ACTION [--options OPTIONS] [--replace OLD_KEY_COMBO]"
                }
            )
        )
        return 1

    key_combo = args[0]
    action = _normalize_kdl_bind_action(args[1])
    options = ""
    replace_combo = ""
    idx = 2
    while idx < len(args):
        if args[idx] == "--options" and idx + 1 < len(args):
            options = args[idx + 1]
            idx += 2
        elif args[idx] == "--replace" and idx + 1 < len(args):
            replace_combo = args[idx + 1]
            idx += 2
        else:
            idx += 1

    target_combo = replace_combo if replace_combo else key_combo

    # 1. If the target bind lives in config.d/90-user-extra.kdl, update it in place there
    extra_file = get_niri_config_dir() / "config.d/90-user-extra.kdl"
    if extra_file.is_file():
        extra_content = extra_file.read_text()
        extra_bounds = _find_block_bounds(extra_content, "binds", top_level=True)
        if extra_bounds:
            _, ex_start, ex_end, _ = extra_bounds
            ex_lines = extra_content[ex_start:ex_end].split("\n")
            ex_span = _kb_find_any_span(ex_lines, target_combo, check_commented=False)
            if ex_span is None and target_combo != key_combo:
                ex_span = _kb_find_any_span(ex_lines, key_combo, check_commented=False)
            if ex_span is None:
                ex_span = _kb_find_any_span(ex_lines, target_combo, check_commented=True)
            if ex_span is not None:
                s_idx, e_idx = ex_span
                orig_indent = re.match(r"^([ \t]*)", ex_lines[s_idx]).group(1)
                rep = _kb_format_bind_line(orig_indent, key_combo, options, action)
                new_ex_lines = ex_lines[:s_idx] + [rep] + ex_lines[e_idx:]
                # If key_combo already had another entry in 90-user-extra.kdl, remove the duplicate
                if target_combo != key_combo:
                    dup_span = _kb_find_in_block(
                        new_ex_lines, key_combo, check_commented=False
                    )
                    if dup_span and dup_span[0] != s_idx:
                        new_ex_lines = _kb_comment_out_span(
                            new_ex_lines, dup_span[0], dup_span[1]
                        )
                new_ex_content = (
                    extra_content[:ex_start]
                    + "\n".join(new_ex_lines)
                    + extra_content[ex_end:]
                )
                # Also if 70-binds.kdl had an exact active bind for target_combo (when rebinding to a new key),
                # comment it out in 70-binds.kdl so the old key combo does not stay active.
                if target_combo != key_combo:
                    binds_file = resolve_niri_section_file("config.d/70-binds.kdl")
                    if binds_file.exists() and binds_file != extra_file:
                        b_content = binds_file.read_text()
                        b_bounds = _find_block_bounds(b_content, "binds", top_level=True)
                        if b_bounds:
                            _, b_start, b_end, _ = b_bounds
                            b_lines = b_content[b_start:b_end].split("\n")
                            b_span = _kb_find_in_block(
                                b_lines, target_combo, check_commented=False
                            )
                            if b_span is not None:
                                new_b_lines = _kb_comment_out_span(
                                    b_lines, b_span[0], b_span[1]
                                )
                                new_b_content = (
                                    b_content[:b_start]
                                    + "\n".join(new_b_lines)
                                    + b_content[b_end:]
                                )
                                _write_validated(binds_file, new_b_content, silent=True)
                return _write_validated(extra_file, new_ex_content)

    binds_file = resolve_niri_section_file("config.d/70-binds.kdl")
    binds_file.parent.mkdir(parents=True, exist_ok=True)
    if not binds_file.exists():
        print(json.dumps({"error": f"Binds file not found: {binds_file}"}))
        return 1

    content = binds_file.read_text()
    bounds = _find_block_bounds(content, "binds", top_level=True)
    if not bounds:
        print(json.dumps({"error": "No binds { } block found in file"}))
        return 1

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    block_lines = block_content.split("\n")

    # Prefer active bind match; fall back to commented
    span = _kb_find_any_span(block_lines, target_combo, check_commented=False)
    if span is None and target_combo != key_combo:
        span = _kb_find_any_span(block_lines, key_combo, check_commented=False)
    if span is None:
        span = _kb_find_any_span(block_lines, target_combo, check_commented=True)
    if span is None and target_combo != key_combo:
        span = _kb_find_any_span(block_lines, key_combo, check_commented=True)

    if span is not None:
        start_idx, end_idx = span
        # Preserve the indentation of the original first line
        original_indent = re.match(r"^([ \t]*)", block_lines[start_idx]).group(1)
        replacement = _kb_format_bind_line(original_indent, key_combo, options, action)
        new_block_lines = (
            block_lines[:start_idx] + [replacement] + block_lines[end_idx:]
        )
    else:
        # Append before trailing blank lines (which sit just before the closing })
        new_entry = _kb_format_bind_line("    ", key_combo, options, action)
        insert_at = len(block_lines)
        while insert_at > 0 and not block_lines[insert_at - 1].strip():
            insert_at -= 1
        new_block_lines = (
            block_lines[:insert_at] + [new_entry, ""] + block_lines[insert_at:]
        )

    new_block_content = "\n".join(new_block_lines)
    new_content = content[:inner_start] + new_block_content + content[inner_end:]
    return _write_validated(binds_file, new_content)


def cmd_remove_bind(args):
    """Comment out a keybind in 90-user-extra.kdl and/or 70-binds.kdl (surgical edit).

    Usage: remove-bind KEY_COMBO

    Each line of the bind is commented out by prepending // (preserving
    indentation).  Returns {"success": true} on success or an error object.
    """
    if len(args) < 1:
        print(json.dumps({"error": "Usage: remove-bind KEY_COMBO"}))
        return 1

    key_combo = args[0]

    binds_file = resolve_niri_section_file("config.d/70-binds.kdl")
    if not binds_file.exists():
        print(json.dumps({"error": f"Binds file not found: {binds_file}"}))
        return 1

    extra_file = get_niri_config_dir() / "config.d/90-user-extra.kdl"
    removed_in_extra = False
    if extra_file.is_file() and extra_file != binds_file:
        ex_content = extra_file.read_text()
        ex_bounds = _find_block_bounds(ex_content, "binds", top_level=True)
        if ex_bounds:
            _, ex_start, ex_end, _ = ex_bounds
            ex_lines = ex_content[ex_start:ex_end].split("\n")
            ex_span = _kb_find_any_span(ex_lines, key_combo, check_commented=False)
            if ex_span is not None:
                new_ex_lines = _kb_comment_out_span(ex_lines, ex_span[0], ex_span[1])
                new_ex_content = (
                    ex_content[:ex_start]
                    + "\n".join(new_ex_lines)
                    + ex_content[ex_end:]
                )
                rc = _write_validated(extra_file, new_ex_content, silent=True)
                if rc != 0:
                    print(
                        json.dumps(
                            {
                                "success": False,
                                "error": f"Validation failed updating {extra_file}",
                            }
                        )
                    )
                    return 1
                removed_in_extra = True

    content = binds_file.read_text()
    bounds = _find_block_bounds(content, "binds", top_level=True)
    if not bounds:
        if removed_in_extra:
            print(json.dumps({"success": True, "file": str(extra_file)}))
            return 0
        print(json.dumps({"error": "No binds { } block found in file"}))
        return 1

    _, inner_start, inner_end, _ = bounds
    block_content = content[inner_start:inner_end]
    block_lines = block_content.split("\n")

    span = _kb_find_in_block(block_lines, key_combo, check_commented=False)
    if span is None and not removed_in_extra:
        span = _kb_find_any_span(block_lines, key_combo, check_commented=False)
    if span is None:
        if removed_in_extra:
            print(json.dumps({"success": True, "file": str(extra_file)}))
            return 0
        print(json.dumps({"error": f"Active bind not found: {key_combo}"}))
        return 1

    start_idx, end_idx = span
    new_block_lines = _kb_comment_out_span(block_lines, start_idx, end_idx)
    new_block_content = "\n".join(new_block_lines)
    new_content = content[:inner_start] + new_block_content + content[inner_end:]
    return _write_validated(binds_file, new_content)


# ─── Main ─────────────────────────────────────────────────────────────


def _load_studio_module():
    from importlib.util import module_from_spec, spec_from_file_location
    studio_path = Path(__file__).resolve().parent / "lib" / "niri_studio.py"
    spec = spec_from_file_location("_alis_niri_studio", studio_path)
    mod = module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def cmd_get_studio():
    studio = _load_studio_module()
    print(json.dumps(studio.get_studio_data(sys.modules[__name__])))
    return 0


def cmd_set_studio(args):
    return _load_studio_module().cmd_set_studio(sys.modules[__name__], args)


def cmd_save_workspace(args):
    return _load_studio_module().cmd_save_workspace(sys.modules[__name__], args)


def cmd_delete_workspace(args):
    return _load_studio_module().cmd_delete_workspace(sys.modules[__name__], args)


def cmd_move_workspace(args):
    return _load_studio_module().cmd_move_workspace(sys.modules[__name__], args)


def cmd_save_window_rule(args):
    return _load_studio_module().cmd_save_window_rule(sys.modules[__name__], args)


def cmd_toggle_window_rule(args):
    return _load_studio_module().cmd_toggle_window_rule(sys.modules[__name__], args)


def cmd_delete_window_rule(args):
    return _load_studio_module().cmd_delete_window_rule(sys.modules[__name__], args)


def cmd_save_layer_rule(args):
    return _load_studio_module().cmd_save_layer_rule(sys.modules[__name__], args)


def cmd_toggle_layer_rule(args):
    return _load_studio_module().cmd_toggle_layer_rule(sys.modules[__name__], args)


def cmd_delete_layer_rule(args):
    return _load_studio_module().cmd_delete_layer_rule(sys.modules[__name__], args)


def cmd_save_env(args):
    return _load_studio_module().cmd_save_env(sys.modules[__name__], args)


def cmd_toggle_env(args):
    return _load_studio_module().cmd_toggle_env(sys.modules[__name__], args)


def cmd_delete_env(args):
    return _load_studio_module().cmd_delete_env(sys.modules[__name__], args)


def cmd_running_windows():
    return _load_studio_module().cmd_running_windows(sys.modules[__name__])


def main():
    if len(sys.argv) < 2:
        print(
            json.dumps(
                {
                    "error": "No command. Use: outputs, apply-output, persist-output, persist-layout, get-input, get-hot-corners, get-layout, get-animations, get-window-rules, list-cursor-themes, sync-cursor, validate, detect-customizations, set, get-binds, set-bind, remove-bind, get-studio, set-studio, save-workspace, delete-workspace, move-workspace, save-window-rule, toggle-window-rule, delete-window-rule, save-layer-rule, toggle-layer-rule, delete-layer-rule, save-env, toggle-env, delete-env, running-windows"
                }
            )
        )
        return 1

    cmd = sys.argv[1]
    args = sys.argv[2:]

    commands = {
        "outputs": lambda: cmd_outputs(),
        "apply-output": lambda: cmd_apply_output(args),
        "persist-output": lambda: cmd_persist_output(args),
        "persist-layout": lambda: cmd_persist_layout(args),
        "ensure-mirror-rule": lambda: cmd_ensure_mirror_rule(),
        "get-input": lambda: cmd_get_input(),
        "get-hot-corners": lambda: cmd_get_hot_corners(),
        "get-layout": lambda: cmd_get_layout(),
        "get-animations": lambda: cmd_get_animations(),
        "get-window-rules": lambda: cmd_get_window_rules(),
        "list-cursor-themes": lambda: cmd_list_cursor_themes(),
        "sync-cursor": lambda: cmd_sync_cursor(),
        "validate": lambda: cmd_validate(),
        "detect-customizations": lambda: cmd_detect_customizations(),
        "sync-backdrop-overview-shadow": lambda: cmd_sync_backdrop_overview_shadow(args),
        "set": lambda: cmd_set(args),
        "get-binds": lambda: cmd_get_binds(),
        "set-bind": lambda: cmd_set_bind(args),
        "remove-bind": lambda: cmd_remove_bind(args),
        "get-studio": lambda: cmd_get_studio(),
        "set-studio": lambda: cmd_set_studio(args),
        "save-workspace": lambda: cmd_save_workspace(args),
        "delete-workspace": lambda: cmd_delete_workspace(args),
        "move-workspace": lambda: cmd_move_workspace(args),
        "save-window-rule": lambda: cmd_save_window_rule(args),
        "toggle-window-rule": lambda: cmd_toggle_window_rule(args),
        "delete-window-rule": lambda: cmd_delete_window_rule(args),
        "save-layer-rule": lambda: cmd_save_layer_rule(args),
        "toggle-layer-rule": lambda: cmd_toggle_layer_rule(args),
        "delete-layer-rule": lambda: cmd_delete_layer_rule(args),
        "save-env": lambda: cmd_save_env(args),
        "toggle-env": lambda: cmd_toggle_env(args),
        "delete-env": lambda: cmd_delete_env(args),
        "running-windows": lambda: cmd_running_windows(),
    }

    fn = commands.get(cmd)
    if not fn:
        print(json.dumps({"error": f"Unknown command: {cmd}"}))
        return 1

    return fn()


if __name__ == "__main__":
    sys.exit(main() or 0)
