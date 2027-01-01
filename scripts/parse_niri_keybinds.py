#!/usr/bin/env python3
"""
Parse niri config.kdl to extract keybinds for ii cheatsheet.
Outputs JSON with categorized keybinds.
"""

import json
import os
import re
import sys
from pathlib import Path


def get_niri_config_path():
    """Get the path to niri config, checking XDG and fallback."""
    xdg_config = os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config"))
    return Path(xdg_config) / "niri" / "config.kdl"


def _raw_string_start(text: str, idx: int) -> tuple[int, int] | None:
    if text[idx] != "r":
        return None
    if idx > 0 and (text[idx - 1].isalnum() or text[idx - 1] in ("_", "-")):
        return None
    j = idx + 1
    while j < len(text) and text[j] == "#":
        j += 1
    if j < len(text) and text[j] == '"':
        return j - (idx + 1), j + 1
    return None


def _kdl_structural_view(content: str) -> str:
    """Mask strings, raw strings, and // or /* */ comments while keeping braces and newlines aligned."""
    out: list[str] = []
    in_string = False
    escaped = False
    raw_hashes = -1
    in_comment = False
    block_depth = 0
    i = 0
    n = len(content)
    while i < n:
        ch = content[i]
        nxt = content[i + 1] if i + 1 < n else ""
        if in_comment:
            if ch == "\n":
                in_comment = False
                out.append("\n")
            else:
                out.append(" ")
            i += 1
        elif block_depth > 0:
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
        elif raw_hashes >= 0:
            if ch == '"' and content[i + 1 : i + 1 + raw_hashes] == "#" * raw_hashes:
                out.extend(" " * (1 + raw_hashes))
                i += 1 + raw_hashes
                raw_hashes = -1
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
        elif in_string:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_string = False
            out.append("\n" if ch == "\n" else " ")
            i += 1
        else:
            raw = _raw_string_start(content, i)
            if raw is not None:
                raw_hashes, next_i = raw
                out.extend(" " * (next_i - i))
                i = next_i
            elif ch == '"':
                in_string = True
                out.append(" ")
                i += 1
            elif ch == "/" and nxt == "/":
                in_comment = True
                out.append("  ")
                i += 2
            elif ch == "/" and nxt == "*":
                block_depth = 1
                out.append("  ")
                i += 2
            else:
                out.append(ch)
                i += 1
    return "".join(out)


def _strip_line_comments_kdl(content: str) -> str:
    """Strip // and /* */ comments outside quoted/raw strings."""
    out: list[str] = []
    in_string = False
    escaped = False
    raw_hashes = -1
    in_comment = False
    block_depth = 0
    i = 0
    n = len(content)
    while i < n:
        ch = content[i]
        nxt = content[i + 1] if i + 1 < n else ""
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


def _extract_child_block_body(text: str, keyword: str) -> str | None:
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


def _normalize_bind_body(raw_body: str) -> tuple[str, str]:
    """Return (action, description_action) from a balanced bind block interior."""
    clean = _strip_line_comments_kdl(raw_body)
    clean_lines = [ln.strip() for ln in clean.splitlines() if ln.strip()]
    joined = " ".join(clean_lines)
    struct = _kdl_structural_view(joined)
    if "{" in struct:
        action = joined
        for kw in ("press", "release"):
            sub = _extract_child_block_body(joined, kw)
            if sub is not None:
                cleaned_sub = sub.rstrip(";").strip()
                if cleaned_sub:
                    return action, cleaned_sub
        return action, action
    action = " ".join(ln.rstrip(";") for ln in clean_lines)
    return action, action


def parse_keybinds_from_block(binds_content: str) -> list[dict]:
    """Parse keybinds handling single-line, multi-line, nested press/release, and bare modifier triggers."""
    keybinds = []
    lines = binds_content.split('\n')
    struct_lines = _kdl_structural_view(binds_content).split('\n')
    i = 0

    while i < len(lines):
        raw_line = lines[i]
        line = raw_line.strip()

        # Skip empty lines and comments
        if not line or line.startswith('//'):
            i += 1
            continue

        # Match keybind start against structural view so `{` inside quoted titles is ignored.
        lead_ws = len(raw_line) - len(raw_line.lstrip())
        st_line = struct_lines[i][lead_ws:]
        match = re.match(r'^([A-Za-z0-9_][A-Za-z0-9+_-]*)\s*(.*?)\{', st_line)
        if not match:
            i += 1
            continue

        key_combo = line[match.start(1) : match.end(1)]
        if key_combo in ('press', 'release'):
            i += 1
            continue
        brace_in_line = match.end(0) - 1
        options = line[match.end(1) : brace_in_line].strip()
        brace_col = lead_ws + brace_in_line
        if brace_col >= len(struct_lines[i]) or struct_lines[i][brace_col] != '{':
            i += 1
            continue

        # Extract hotkey-overlay-title if present
        title_match = re.search(r'hotkey-overlay-title="([^"]+)"', options)
        overlay_title = title_match.group(1) if title_match else None

        # Walk balanced braces across single or multiple lines using structural view
        depth = 0
        body_chunks: list[str] = []
        li = i
        col = brace_col
        closed = False
        while li < len(lines):
            st_ln = struct_lines[li]
            raw_ln = lines[li]
            seg_start = col + 1 if li == i else 0
            pos = seg_start
            while pos < len(st_ln):
                ch = st_ln[pos]
                if ch == '{':
                    depth += 1
                elif ch == '}':
                    if depth == 0:
                        body_chunks.append(raw_ln[seg_start:pos])
                        closed = True
                        break
                    depth -= 1
                pos += 1
            if closed:
                break
            body_chunks.append(raw_ln[seg_start:])
            li += 1
            col = 0

        if not closed:
            i += 1
            continue

        raw_body = '\n'.join(body_chunks)
        action, desc_action = _normalize_bind_body(raw_body)
        i = li + 1

        # Parse key combo
        parts = key_combo.split('+')
        mods = []
        key = parts[-1]

        for part in parts[:-1]:
            if part in ('Mod', 'Super'):
                mods.append('Super')
            elif part in ('Alt', 'Shift', 'Ctrl'):
                mods.append(part)
            else:
                mods.append(part)

        # Handle XF86 keys
        if key.startswith('XF86Audio'):
            key = key.replace('XF86Audio', '').replace('RaiseVolume', 'Vol+').replace('LowerVolume', 'Vol-')
        elif key.startswith('XF86MonBrightness'):
            key = key.replace('XF86MonBrightness', 'Brightness').replace('Up', '+').replace('Down', '-')
        elif key.startswith('XF86'):
            key = key.replace('XF86', '')

        # Generate comment - prefer overlay title
        comment = overlay_title if overlay_title else generate_comment(desc_action)

        keybinds.append({
            'mods': mods,
            'key': key,
            'action': action,
            'desc_action': desc_action,
            'comment': comment
        })

    return keybinds


# Comprehensive action mappings
ACTION_MAP = {
    # System
    'toggle-overview': 'Niri Overview',
    'quit': 'Quit Niri',
    'toggle-keyboard-shortcuts-inhibit': 'Toggle shortcuts inhibit',
    'power-off-monitors': 'Power off monitors',
    'show-hotkey-overlay': 'Niri hotkey overlay',

    # Window management
    'close-window': 'Close window',
    'maximize-column': 'Maximize column',
    'maximize-window-to-edges': 'Maximize to edges',
    'fullscreen-window': 'Fullscreen',
    'toggle-window-floating': 'Toggle floating',
    'switch-focus-between-floating-and-tiling': 'Switch float/tile focus',
    'center-column': 'Center column',
    'center-visible-columns': 'Center visible columns',
    'expand-column-to-available-width': 'Expand to available width',
    'consume-or-expel-window-left': 'Consume/expel left',
    'consume-or-expel-window-right': 'Consume/expel right',
    'expel-window-from-column': 'Expel from column',
    'consume-window-into-column': 'Consume into column',

    # Column layout
    'switch-preset-column-width': 'Cycle column width',
    'switch-preset-window-height': 'Cycle window height',
    'reset-window-height': 'Reset window height',
    'toggle-column-tabbed-display': 'Toggle tabbed display',

    # Focus
    'focus-column-left': 'Focus left',
    'focus-column-right': 'Focus right',
    'focus-window-up': 'Focus up',
    'focus-window-down': 'Focus down',
    'focus-column-first': 'Focus first column',
    'focus-column-last': 'Focus last column',
    'focus-monitor-left': 'Focus monitor left',
    'focus-monitor-right': 'Focus monitor right',
    'focus-monitor-up': 'Focus monitor up',
    'focus-monitor-down': 'Focus monitor down',

    # Move
    'move-column-left': 'Move left',
    'move-column-right': 'Move right',
    'move-window-up': 'Move up',
    'move-window-down': 'Move down',
    'move-column-to-first': 'Move to first',
    'move-column-to-last': 'Move to last',
    'move-column-to-monitor-left': 'Move to monitor left',
    'move-column-to-monitor-right': 'Move to monitor right',
    'move-column-to-monitor-up': 'Move to monitor up',
    'move-column-to-monitor-down': 'Move to monitor down',

    # Workspaces
    'focus-workspace-up': 'Previous workspace',
    'focus-workspace-down': 'Next workspace',
    'move-column-to-workspace-up': 'Move to prev workspace',
    'move-column-to-workspace-down': 'Move to next workspace',
    'move-workspace-up': 'Move workspace up',
    'move-workspace-down': 'Move workspace down',

    # Screenshots
    'screenshot': 'Screenshot',
    'screenshot-screen': 'Screenshot screen',
    'screenshot-window': 'Screenshot window',
}

# IPC target/function mappings
IPC_MAP = {
    ('altSwitcher', 'next'): 'Next window',
    ('altSwitcher', 'previous'): 'Previous window',
    ('overview', 'toggle'): 'Alis Overview',
    ('dashboard', 'toggle'): 'Dashboard',
    ('clipboard', 'toggle'): 'Clipboard',
    ('lock', 'activate'): 'Lock screen',
    ('lock', 'focus'): 'Focus lock screen',
    ('region', 'screenshot'): 'Screenshot region',
    ('region', 'ocr'): 'OCR region',
    ('region', 'search'): 'Reverse image search',
    ('region', 'menu'): 'Snip menu',
    ('region', 'recordWithSound'): 'Record region (with audio)',
    ('region', 'record'): 'Record region',
    ('colorpicker', 'start'): 'Color picker',
    ('wallpaperSelector', 'toggle'): 'Wallpaper selector',
    ('settings', 'open'): 'Settings',
    ('cheatsheet', 'toggle'): 'Cheatsheet',
    ('panelFamily', 'cycle'): 'Cycle panel style',
    ('session', 'toggle'): 'Session dialog',
    ('sidebarLeft', 'toggle'): 'Left sidebar',
    ('sidebarRight', 'toggle'): 'Right sidebar',
    ('ipc', 'aqua'): 'Companion Chatbox',
    ('aqua', 'chat'): 'Companion Chatbox',
    ('aqua', 'toggleVoice'): 'Companion Voice',
    ('aqua', 'panicStop'): 'Companion Panic Stop',
    ('ipc', 'companion'): 'Companion Chatbox',
    ('companion', 'chat'): 'Companion Chatbox',
    ('touchpad', 'toggle'): 'Toggle touchpad',
    ('browser', 'open'): 'Browser',
    ('browser', 'new'): 'Browser (new window)',
    ('audio', 'volumeUp'): 'Volume up',
    ('audio', 'volumeDown'): 'Volume down',
    ('audio', 'mute'): 'Mute audio',
    ('audio', 'micMute'): 'Mute microphone',
    ('brightness', 'increment'): 'Brightness up',
    ('brightness', 'decrement'): 'Brightness down',
    ('mpris', 'playPause'): 'Play/Pause',
    ('mpris', 'next'): 'Next track',
    ('mpris', 'previous'): 'Previous track',
    ('notifications', 'clearAll'): 'Clear notifications',
    ('gamemode', 'toggle'): 'Toggle game mode',
    ('launcher', 'terminal'): 'Terminal',
    ('launcher', 'terminal-new'): 'Terminal (new window)',
    ('launcher', 'terminal-yazi'): 'Terminal (yazi)',
    ('launcher', 'files'): 'File manager',
    ('launcher', 'files-new'): 'File manager (new window)',
    ('launcher', 'editor'): 'Text editor',
    ('launcher', 'editor-new'): 'Text editor (new window)',
    ('launcher', 'close-window'): 'Close window',
    ('nexus', 'toggle'): 'Nexus',
    ('nexus', 'open'): 'Nexus',
    ('nexus', 'openOverlay'): 'Nexus (overlay)',
    ('nexus', 'openWindow'): 'Nexus (window)',
    ('nexus', 'close'): 'Nexus (close)',
    ('nexus', 'quit'): 'Nexus (quit)',
    ('nexus', 'daily'): 'Nexus (daily note)',
    ('local-music', 'toggle'): 'Local Music',
    ('local-music', 'open'): 'Local Music',
    ('local-music', 'openOverlay'): 'Local Music (overlay)',
    ('local-music', 'openWindow'): 'Local Music (window)',
    ('local-music', 'close'): 'Local Music (close)',
    ('local-music', 'quit'): 'Local Music (quit)',
    ('exercises-tracker', 'toggle'): 'Exercises Tracker',
    ('exercises-tracker', 'open'): 'Exercises Tracker',
    ('exercises-tracker', 'openOverlay'): 'Exercises Tracker (overlay)',
    ('exercises-tracker', 'openWindow'): 'Exercises Tracker (window)',
    ('exercises-tracker', 'close'): 'Exercises Tracker (close)',
    ('exercises-tracker', 'quit'): 'Exercises Tracker (quit)',
    ('spaced-repetition', 'toggle'): 'Spaced Repetition',
    ('spaced-repetition', 'open'): 'Spaced Repetition',
    ('spaced-repetition', 'openOverlay'): 'Spaced Repetition (overlay)',
    ('spaced-repetition', 'openWindow'): 'Spaced Repetition (window)',
    ('spaced-repetition', 'close'): 'Spaced Repetition (close)',
    ('spaced-repetition', 'quit'): 'Spaced Repetition (quit)',
    ('planner', 'toggle'): 'Planner',
    ('planner', 'open'): 'Planner',
    ('planner', 'openOverlay'): 'Planner (overlay)',
    ('planner', 'openWindow'): 'Planner (window)',
    ('planner', 'openWeek'): 'Planner (weekly)',
    ('planner', 'openYear'): 'Planner (yearly)',
    ('planner', 'openDate'): 'Planner (date)',
    ('planner', 'close'): 'Planner (close)',
    ('planner', 'quit'): 'Planner (quit)',
}

# App detection
TERMINALS = ['foot', 'kitty', 'alacritty', 'wezterm', 'ghostty', 'konsole', 'gnome-terminal']
FILE_MANAGERS = ['alis-files', 'dolphin', 'nautilus', 'thunar', 'nemo', 'pcmanfm', 'ranger', 'yazi']
BROWSERS = ['firefox', 'zen-browser', 'chromium', 'brave', 'vivaldi']


def parse_alis_action(action: str) -> tuple[str, str] | None:
    ipc_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"ipc"\s+"call"\s+"([\w-]+)"\s+"([\w-]+)"', action)
    if ipc_match:
        return ipc_match.group(1), ipc_match.group(2)

    ipc_short_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"ipc"\s+"([\w-]+)"\s+"([\w-]+)"', action)
    if ipc_short_match:
        return ipc_short_match.group(1), ipc_short_match.group(2)

    settings_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"settings"(?:\s|;|$)', action)
    if settings_match:
        return 'settings', 'open'

    terminal_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"terminal"(?:\s|;|$)', action)
    if terminal_match:
        if '"yazi"' in action:
            return 'launcher', 'terminal-yazi'
        if '"--new"' in action:
            return 'launcher', 'terminal-new'
        return 'launcher', 'terminal'

    close_window_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"close-window"(?:\s|;|$)', action)
    if close_window_match:
        return 'launcher', 'close-window'

    browser_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"browser"(?:\s|;|$)', action)
    if browser_match:
        if '"--new"' in action:
            return 'browser', 'new'
        return 'browser', 'open'

    files_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"(?:files|file-manager)"(?:\s|;|$)', action)
    if files_match:
        if '"--new"' in action:
            return 'launcher', 'files-new'
        return 'launcher', 'files'

    editor_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"editor"(?:\s|;|$)', action)
    if editor_match:
        if '"--new"' in action:
            return 'launcher', 'editor-new'
        return 'launcher', 'editor'

    direct_match = re.search(r'spawn\s+"(?:[^"]*/)?alis"\s+"([\w-]+)"\s+"([\w-]+)"', action)
    if direct_match:
        return direct_match.group(1), direct_match.group(2)

    return None


def generate_comment(action: str) -> str:
    """Generate a human-readable comment from the action."""
    action = action.strip()

    # Direct niri actions
    if action in ACTION_MAP:
        return ACTION_MAP[action]

    # Focus/move workspace N
    ws_match = re.match(r'(focus-workspace|move-column-to-workspace)\s+(\d+)', action)
    if ws_match:
        ws_action = 'Focus' if 'focus' in ws_match.group(1) else 'Move to'
        return f'{ws_action} workspace {ws_match.group(2)}'

    # Parameterized resize actions: set-column-width "-10%", set-window-height "+10%"
    resize_match = re.match(r'set-(column-width|window-height)\s+"([+-]\d+%?)"', action)
    if resize_match:
        target = 'column' if 'column' in resize_match.group(1) else 'window'
        val = resize_match.group(2)
        direction = 'Shrink' if val.startswith('-') else 'Grow'
        return f'{direction} {target} {val.lstrip("+-")}'

    # Spawn commands
    if action.startswith('spawn'):
        alis_action = parse_alis_action(action)
        if alis_action:
            target, func = alis_action
            return IPC_MAP.get((target, func), f'{target} {func}')

        ipc_match = re.search(r'ipc.*call.*"(\w+)".*"(\w+)"', action)
        if ipc_match:
            target, func = ipc_match.groups()
            return IPC_MAP.get((target, func), f'{target} {func}')

        # Terminal
        if 'launch-terminal.sh' in action:
            return 'Terminal'
        if any(term in action for term in TERMINALS):
            return 'Terminal'

        # File manager
        if any(fm in action for fm in FILE_MANAGERS):
            return 'File manager'

        # Browser
        if any(br in action for br in BROWSERS):
            return 'Browser'

        # Volume (wpctl)
        if 'wpctl' in action:
            if 'set-volume' in action:
                return 'Volume up' if '+' in action else 'Volume down'
            if 'set-mute' in action:
                return 'Mute toggle'

        # Brightness
        if 'brightnessctl' in action or 'light' in action:
            return 'Brightness up' if '+' in action or 'inc' in action else 'Brightness down'

        # Close window script
        if 'close-window' in action:
            return 'Close window'

        # Generic spawn - extract app name
        spawn_match = re.search(r'spawn\s+"([^"]+)"', action)
        if spawn_match:
            app = spawn_match.group(1)
            if '/' in app:
                app = app.split('/')[-1]
            if app.count('.') >= 2:
                app = app.split('.')[-1]
            return app

    return action[:30] + '...' if len(action) > 30 else action


def categorize_keybind(kb: dict) -> str:
    """Determine category for a keybind based on its action/comment."""
    comment = kb['comment'].lower()
    action = kb.get('desc_action', kb.get('action', '')).lower()

    # System
    if any(x in comment for x in ['niri overview', 'quit niri', 'inhibit', 'power off', 'hotkey overlay']):
        return 'System'

    # Alis Shell
    if any(x in comment for x in ['alis ', 'dashboard', 'clipboard', 'lock screen', 'wallpaper', 'settings', 'cheatsheet', 'panel style', 'left sidebar', 'right sidebar', 'companion chat', 'companion chatbox', 'companion voice', 'companion panic']):
        return 'Alis Shell'
    alis_action = parse_alis_action(action)
    if alis_action:
        target, func = alis_action
        if target in ('overview', 'dashboard', 'clipboard', 'lock', 'wallpaperSelector', 'settings', 'cheatsheet', 'panelFamily', 'session', 'sidebarLeft', 'sidebarRight', 'aqua', 'companion', 'ipc'):
            return 'Alis Shell'
        if target == 'touchpad':
            return 'System'
        if target in ('region', 'colorpicker'):
            return 'Screenshots'
        if target in ('launcher', 'browser', 'nexus', 'local-music', 'exercises-tracker', 'spaced-repetition', 'planner') and func != 'close-window':
            return 'Applications'
        if target == 'altSwitcher':
            return 'Window Switcher'
        if target in ('audio', 'mpris'):
            return 'Media'
        if target == 'brightness':
            return 'Brightness'
    if re.search(r'ipc.*call.*(overview|dashboard|clipboard|lock|wallpaper|settings|cheatsheet|panelfamily)', action):
        return 'Alis Shell'

    # Window Switcher
    if 'window' in comment and ('next' in comment or 'previous' in comment):
        return 'Window Switcher'
    if 'altswitcher' in action:
        return 'Window Switcher'

    # Screenshots
    if any(x in comment for x in ['screenshot', 'ocr', 'image search', 'snip menu', 'record region', 'color picker']):
        return 'Screenshots'

    # Applications
    if any(x in comment for x in ['terminal', 'file manager', 'browser', 'text editor', 'nexus', 'local music', 'exercises tracker', 'spaced repetition']):
        return 'Applications'
    if any(x in action for x in TERMINALS + FILE_MANAGERS + BROWSERS):
        return 'Applications'

    # Window Management
    if any(x in comment for x in ['close', 'maximize', 'fullscreen', 'floating', 'consume', 'expel', 'float/tile']):
        return 'Window Management'
    if 'close-window' in action:
        return 'Window Management'

    # Layout (column/window sizing, presets, tabbed)
    if any(x in comment for x in ['cycle column', 'cycle window', 'reset window', 'center column', 'center visible', 'expand to available', 'tabbed']):
        return 'Layout'
    if any(x in action for x in ['switch-preset-column', 'switch-preset-window', 'reset-window-height', 'center-column', 'center-visible', 'expand-column', 'toggle-column-tabbed']):
        return 'Layout'

    # Resize (fine-grained column/window sizing)
    if any(x in comment for x in ['shrink column', 'grow column', 'shrink window', 'grow window']):
        return 'Resize'
    if any(x in action for x in ['set-column-width', 'set-window-height']):
        return 'Resize'

    # Monitors (must come before Focus/Move to avoid misclassification)
    if 'monitor' in comment:
        return 'Monitors'
    if any(x in action for x in ['focus-monitor', 'move-column-to-monitor', 'move-window-to-monitor', 'move-workspace-to-monitor']):
        return 'Monitors'

    # Focus
    if 'focus' in comment and 'workspace' not in comment:
        return 'Focus'

    # Move Windows
    if 'move' in comment and 'workspace' not in comment and 'track' not in comment:
        return 'Move Windows'

    # Workspaces
    if 'workspace' in comment:
        return 'Workspaces'

    # Media
    if any(x in comment for x in ['volume', 'mute', 'play', 'pause', 'track', 'audio', 'microphone']):
        return 'Media'
    if 'mpris' in action or 'audio' in action:
        return 'Media'

    # Brightness
    if 'brightness' in comment:
        return 'Brightness'

    if action.startswith('spawn '):
        return 'Applications'

    return 'Other'


def find_binds_blocks(content: str) -> list[str]:
    """Find all top-level binds { } blocks in the config."""
    structure = _kdl_structural_view(content)
    blocks = []
    for match in re.finditer(r'(?m)^[ \t]*binds[ \t]*\{', structure):
        if structure[: match.start()].count('{') != structure[: match.start()].count('}'):
            continue
        start = match.end()
        depth = 1
        i = start
        while i < len(structure) and depth > 0:
            if structure[i] == '{':
                depth += 1
            elif structure[i] == '}':
                depth -= 1
            i += 1
        if depth == 0:
            blocks.append(content[start:i-1])
    return blocks


def _parse_include_path(line: str) -> str | None:
    """Parse `include [optional=true|false] "path"` directives (KDL v26.12+)."""
    cleaned = _strip_line_comments_kdl(line).strip().rstrip(';').strip()
    if not re.match(r'^include(?=[ \t])', cleaned):
        return None
    rest = cleaned[len('include'):].strip()
    # Strip trailing or leading KDL properties such as optional=true / optional=false
    rest = re.sub(r'\boptional\s*=\s*(?:true|false)\b', '', rest).strip()
    m = re.match(r'^"((?:\\.|[^"\\])*)"$', rest)
    if not m:
        return None
    return m.group(1)


def resolve_includes(content: str, config_dir: Path) -> str:
    """Resolve include directives by inlining included file contents (skipping 75-*-launcher-binds.kdl)."""
    out = []
    for line in content.splitlines(keepends=True):
        rel_path = _parse_include_path(line)
        if rel_path is None:
            out.append(line)
            continue
        if 'launcher-binds.kdl' in rel_path:
            continue
        include_path = config_dir / rel_path
        if include_path.exists():
            nested = include_path.read_text()
            out.append(nested)
            if nested and not nested.endswith('\n'):
                out.append('\n')
    return ''.join(out)


def parse_niri_config(config_path: Path) -> dict:
    """Parse the niri config and extract keybinds."""
    if not config_path.exists():
        return {'error': f'Config not found: {config_path}', 'children': []}

    content = config_path.read_text()
    content = resolve_includes(content, config_path.parent)
    blocks = find_binds_blocks(content)
    if not blocks:
        return {'error': 'No binds block found', 'children': []}

    keybinds = []
    for block in blocks:
        for kb in parse_keybinds_from_block(block):
            combo_key = ('+'.join(sorted(kb['mods'])), kb['key'])
            replaced = False
            for idx, existing in enumerate(keybinds):
                if ('+'.join(sorted(existing['mods'])), existing['key']) == combo_key:
                    keybinds[idx] = kb
                    replaced = True
                    break
            if not replaced:
                keybinds.append(kb)
    keybinds_by_category = {}

    for kb in keybinds:
        category = categorize_keybind(kb)
        if category not in keybinds_by_category:
            keybinds_by_category[category] = []
        keybinds_by_category[category].append({
            'mods': kb['mods'],
            'key': kb['key'],
            'comment': kb['comment']
        })

    category_order = [
        'System', 'Alis Shell', 'Window Switcher', 'Screenshots',
        'Applications', 'Window Management', 'Layout', 'Resize',
        'Focus', 'Move Windows', 'Monitors', 'Workspaces',
        'Media', 'Brightness', 'Other'
    ]

    children = []
    for cat in category_order:
        if cat in keybinds_by_category and keybinds_by_category[cat]:
            children.append({
                'name': cat,
                'children': [{'keybinds': keybinds_by_category[cat]}]
            })

    return {'children': children, 'configPath': str(config_path)}


def main():
    config_path = get_niri_config_path()
    if len(sys.argv) > 1:
        config_path = Path(sys.argv[1])

    result = parse_niri_config(config_path)
    print(json.dumps(result))


if __name__ == '__main__':
    main()
