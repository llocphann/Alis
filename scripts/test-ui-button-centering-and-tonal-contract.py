#!/usr/bin/env python3
"""Contract + headless runtime guard for button centering, background-derived HSL
tonal gradients, active pill colBackgroundToggled/WCAG ink, auto-themed QML text
input selection/placeholder colors, Hourglass-only Timers, and Edgebar/module
Wayland window reservation parity.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from native_test_session import run_qs

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))).resolve()
COMPANION_ROOT = Path(os.environ.get("ALIS_COMPANION_ROOT", str(ROOT.parent / "Alis-Companion"))).resolve()
HAS_INTERGRATION = (INTERGRATION_ROOT / "plugins").is_dir()
HAS_COMPANION = (COMPANION_ROOT / "modules").is_dir()

QML_TARGETS = [
    ROOT / "modules/sidebarRight/pomodoro/PomodoroTimer.qml",
    ROOT / "modules/sidebarRight/pomodoro/CountdownTimer.qml",
]
if HAS_INTERGRATION:
    QML_TARGETS.extend([
        INTERGRATION_ROOT / "plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml",
        INTERGRATION_ROOT / "plugins/exercises_tracker/modules/dashboard/DashboardExercisesTracker.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerWorkspace.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/YearlyPlannerBoard.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerEventSidebar.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerStandaloneWorkspace.qml",
    ])


def _extract_brace_block(src: str, open_brace_idx: int) -> str:
    """Return the QML block from `{` at open_brace_idx to its matching `}`."""
    depth = 0
    i = open_brace_idx
    n = len(src)
    in_str: str | None = None
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if in_str is not None:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == in_str:
                in_str = None
        else:
            if ch == "/" and nxt == "/":
                nl = src.find("\n", i)
                i = n if nl < 0 else nl + 1
                continue
            if ch == "/" and nxt == "*":
                end = src.find("*/", i + 2)
                i = n if end < 0 else end + 2
                continue
            if ch in ('"', "'", "`"):
                in_str = ch
            elif ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    return src[open_brace_idx : i + 1]
        i += 1
    raise AssertionError(f"Unclosed QML block starting at offset {open_brace_idx}")


def check_static_contracts() -> None:
    toggled_pattern = re.compile(r"\btoggled\s*:")
    col_toggled_pattern = re.compile(r"\bcolBackgroundToggled\s*:")

    for path in QML_TARGETS:
        src = path.read_text(encoding="utf-8")
        # 1. Discover inline custom RippleButton subclasses that provide colBackgroundToggled
        custom_toggled_types: set[str] = set()
        for m in re.finditer(r"component\s+([A-Za-z_]\w*)\s*:\s*RippleButton\s*\{", src):
            comp_name = m.group(1)
            block = _extract_brace_block(src, m.end() - 1)
            if col_toggled_pattern.search(block):
                custom_toggled_types.add(comp_name)

        type_names = ["RippleButton"] + sorted(custom_toggled_types)
        btn_re = re.compile(r"\b(" + "|".join(re.escape(t) for t in type_names) + r")\s*\{")
        for m in btn_re.finditer(src):
            kind = m.group(1)
            block = _extract_brace_block(src, m.end() - 1)
            if toggled_pattern.search(block):
                has_explicit = bool(col_toggled_pattern.search(block)) or (kind in custom_toggled_types)
                assert has_explicit, (
                    f"{path.name}: toggled {kind} at line {src[:m.start()].count(chr(10)) + 1} "
                    f"must explicitly declare colBackgroundToggled"
                )

        # 2. Direct StyledText button contentItems must explicitly center horizontally
        for m in re.finditer(r"contentItem\s*:\s*StyledText\s*\{", src):
            block = _extract_brace_block(src, m.end() - 1)
            assert "Text.AlignHCenter" in block, (
                f"{path.name}: direct contentItem StyledText at line {src[:m.start()].count(chr(10)) + 1} "
                f"must set horizontalAlignment: Text.AlignHCenter"
            )

    # 3. Stepped solid tonal elevation invariant (Layer 1 matches Home Dashboard colLayer1Base, gentle steps, zero neutral washes / flat-card Gradients)
    tonal_synced_files = [
        ROOT / "modules/dashboard/DashboardHeader.qml",
        ROOT / "modules/dashboard/DashboardEditToolbar.qml",
    ]
    if HAS_INTERGRATION:
        tonal_synced_files.extend([
            INTERGRATION_ROOT / "plugins/local_music/modules/dashboard/DashboardMusic.qml",
            INTERGRATION_ROOT / "plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml",
            INTERGRATION_ROOT / "plugins/exercises_tracker/modules/dashboard/DashboardExercisesTracker.qml",
            INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerWorkspace.qml",
            INTERGRATION_ROOT / "plugins/planner/modules/planner/YearlyPlannerBoard.qml",
            INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerEventSidebar.qml",
        ])
    if HAS_COMPANION:
        tonal_synced_files.extend([
            COMPANION_ROOT / "modules/abyss/companion/AquaTalkCloud.qml",
            COMPANION_ROOT / "modules/abyss/companion/AquaPocketPane.qml",
        ])
    no_gradient_files = {
        INTERGRATION_ROOT / "plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml",
        INTERGRATION_ROOT / "plugins/exercises_tracker/modules/dashboard/DashboardExercisesTracker.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/YearlyPlannerBoard.qml",
        INTERGRATION_ROOT / "plugins/planner/modules/planner/PlannerEventSidebar.qml",
        COMPANION_ROOT / "modules/abyss/companion/AquaPocketPane.qml",
    }
    abyss_card_files = {
        INTERGRATION_ROOT / "plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml",
        INTERGRATION_ROOT / "plugins/exercises_tracker/modules/dashboard/DashboardExercisesTracker.qml",
        COMPANION_ROOT / "modules/abyss/companion/AquaPocketPane.qml",
    }
    abyss_surface_re = re.compile(
        r"(?:^|[\s,{])(?:color|colBackground|colBackgroundHover)\s*:[^\n]*Qt\.alpha\(AbyssStyle\.textColor\b",
        re.M,
    )
    companion_btn_surface_re = re.compile(
        r"(?:^|[\s,{])(?:colBackground|colBackgroundHover)\s*:[^\n]*Qt\.alpha\(AbyssStyle\.textColor\b",
        re.M,
    )
    companion_low_alpha_fill_re = re.compile(
        r"(?:^|[\s,{])color\s*:[^\n]*Qt\.alpha\(AbyssStyle\.textColor,\s*0?\.0\d",
        re.M,
    )
    ink_alpha_re = re.compile(r"Qt\.alpha\((?:root\.)?ink\b")

    for tonal_path in tonal_synced_files:
        assert tonal_path.exists(), f"Missing synced QML target: {tonal_path}"
        tsrc = tonal_path.read_text(encoding="utf-8")
        assert "Appearance.colors.colLayer1Base" in tsrc, (
            f"{tonal_path.name} must anchor Layer 1 stepped surfaces on Home Dashboard Appearance.colors.colLayer1Base"
        )
        assert "ColorUtils.tonalStep(" in tsrc, f"{tonal_path.name} must derive elevation via ColorUtils.tonalStep"
        if tonal_path in no_gradient_files:
            assert "Gradient" not in tsrc and "gradient:" not in tsrc, (
                f"{tonal_path.name} must use stacked stepped solid layers, never internal per-box Gradient blocks"
            )
        if tonal_path.name == "DashboardMusic.qml":
            assert "Qt.rgba(1, 1, 1, 0.04)" not in tsrc and "Qt.rgba(1, 1, 1, 0.08)" not in tsrc, (
                "DashboardMusic.qml must not use neutral Qt.rgba(1, 1, 1, ...) surface washes"
            )
        if tonal_path.name == "YearlyPlannerBoard.qml":
            assert not ink_alpha_re.search(tsrc), (
                "YearlyPlannerBoard.qml must not use Qt.alpha(ink/root.ink, ...) washes"
            )
        if tonal_path.name == "DashboardHeader.qml":
            assert "Qt.alpha(root.colText, .08)" not in tsrc and "Qt.alpha(root.colText, 0.08)" not in tsrc, (
                "DashboardHeader.qml must not use Qt.alpha(root.colText, 0.08) neutral hover fills"
            )
        if tonal_path.name == "DashboardEditToolbar.qml":
            assert (
                "Qt.alpha(Appearance.colors.colOnLayer1, 0.10)" not in tsrc
                and "Qt.alpha(Appearance.colors.colOnLayer1, 0.08)" not in tsrc
            ), "DashboardEditToolbar.qml must not use Qt.alpha(colOnLayer1, ...) hover fills"
        if tonal_path in abyss_card_files:
            assert not abyss_surface_re.search(tsrc), (
                f"{tonal_path.name} must not use gray AbyssStyle.textColor alpha surface fills"
            )
            if tonal_path.name in ("DashboardSpacedRepetition.qml", "DashboardExercisesTracker.qml"):
                assert 'root.isDarkSurface ? "#ffffff" : "#000000"' not in tsrc, (
                    f"{tonal_path.name} must not wash elevated boxes with neutral #ffffff/#000000 mixes"
                )
        if tonal_path.name == "AquaTalkCloud.qml":
            assert not companion_btn_surface_re.search(tsrc), (
                "AquaTalkCloud.qml must not use Qt.alpha(AbyssStyle.textColor, ...) button fills"
            )
            assert not companion_low_alpha_fill_re.search(tsrc), (
                "AquaTalkCloud.qml must not use low-alpha Qt.alpha(AbyssStyle.textColor, 0.0x) box fills"
            )

    assert not (ROOT / "modules/dashboard/DashboardSpacedRepetition.qml").exists(), (
        "Core Alis must not ship fallback DashboardSpacedRepetition.qml outside the plugin"
    )
    if HAS_INTERGRATION:
        integ_sr_src = (INTERGRATION_ROOT / "plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml").read_text(encoding="utf-8")
        assert "property bool _captureLoaded: false" in integ_sr_src, (
            "Plugin DashboardSpacedRepetition.qml must define _captureLoaded marker"
        )

    # 4. Hourglass-only Timers (no classic arc style or Key_T shortcut)
    for timer_file in (
        ROOT / "services/TimerService.qml",
        ROOT / "modules/sidebarRight/pomodoro/PomodoroWidget.qml",
        ROOT / "modules/sidebarRight/pomodoro/PomodoroTimer.qml",
        ROOT / "modules/sidebarRight/pomodoro/CountdownTimer.qml",
    ):
        text = timer_file.read_text(encoding="utf-8")
        assert "Qt.Key_T" not in text, f"{timer_file.name} must not bind Qt.Key_T outside Customize"
        assert "PathAngleArc" not in text, f"{timer_file.name} must not include Classic PathAngleArc"
        assert 'styleKey === "classic"' not in text and "classicMode" not in text, (
            f"{timer_file.name} must not keep Classic visual style branches"
        )

    # 5. Cross-repo toggled button contrast & calm colPrimaryContainer guard
    def _iter_top_level_blocks(src: str):
        stack: list[tuple[str, int, list[str]]] = []
        out: list[tuple[str, int, str]] = []
        i = 0
        n = len(src)
        line = 1
        in_str: str | None = None
        while i < n:
            ch = src[i]
            nxt = src[i + 1] if i + 1 < n else ""
            if in_str is not None:
                if stack:
                    stack[-1][2].append(ch)
                if ch == "\n":
                    line += 1
                if ch == "\\" and i + 1 < n:
                    if stack:
                        stack[-1][2].append(nxt)
                    if nxt == "\n":
                        line += 1
                    i += 2
                    continue
                if ch == in_str:
                    in_str = None
            else:
                if ch == "/" and nxt == "/":
                    nl = src.find("\n", i)
                    i = n if nl < 0 else nl
                    continue
                if ch == "/" and nxt == "*":
                    end = src.find("*/", i + 2)
                    if end < 0:
                        break
                    line += src[i : end + 2].count("\n")
                    i = end + 2
                    continue
                if ch in ('"', "'", "`"):
                    in_str = ch
                    if stack:
                        stack[-1][2].append(ch)
                elif ch == "{":
                    ls = src.rfind("\n", 0, i)
                    hdr = src[ls + 1 : i].strip()
                    stack.append((hdr, line, []))
                elif ch == "}":
                    if stack:
                        hdr, sl, buf = stack.pop()
                        out.append((hdr, sl, "".join(buf)))
                else:
                    if ch == "\n":
                        line += 1
                    if stack:
                        stack[-1][2].append(ch)
            i += 1
        return out

    failing_mix_re = re.compile(
        r"ColorUtils\.mix\(\s*Appearance\.colors\.colPrimaryContainer\s*,\s*Appearance\.colors\.colPrimary\b"
    )
    prop_toggled_re = re.compile(r"(?:^|\n)\s*toggled\s*:")
    prop_bg_re = re.compile(r"(?:^|\n)\s*colBackground\s*:")
    prop_bg_hov_re = re.compile(r"(?:^|\n)\s*colBackgroundHover\s*:")
    prop_tog_re = re.compile(r"(?:^|\n)\s*(?:property\s+color\s+)?colBackgroundToggled\s*:")
    prop_tog_hov_re = re.compile(r"(?:^|\n)\s*(?:property\s+color\s+)?colBackgroundToggledHover\s*:")
    raw_primary_tog_re = re.compile(
        r"(?:^|\n)\s*(?:property\s+color\s+)?colBackgroundToggled\s*:[^\n]*(?:\n\s*[?:][^\n]*)*"
    )
    raw_primary_token_re = re.compile(r"Appearance\.colors\.colPrimary\b(?!Container)")

    scan_roots = [
        ROOT / "modules",
        COMPANION_ROOT / "modules",
        INTERGRATION_ROOT / "plugins",
    ]
    for scan_root in scan_roots:
        if not scan_root.exists():
            continue
        for qml_path in sorted(scan_root.rglob("*.qml")):
            src = qml_path.read_text(encoding="utf-8", errors="replace")
            if qml_path.name != "LiquidOrbitalField.qml":
                m_mix = failing_mix_re.search(src)
                assert m_mix is None, (
                    f"{qml_path}:{src[:m_mix.start()].count(chr(10)) + 1}: "
                    "must not use bright ColorUtils.mix(colPrimaryContainer, colPrimary, ...) button fill"
                )
            if "toggled" not in src and "colBackgroundToggled" not in src:
                continue
            for hdr, sl, top in _iter_top_level_blocks(src):
                has_toggled = bool(prop_toggled_re.search(top))
                has_bg = bool(prop_bg_re.search(top))
                has_bg_hov = bool(prop_bg_hov_re.search(top))
                has_tog = bool(prop_tog_re.search(top))
                has_tog_hov = bool(prop_tog_hov_re.search(top))
                if has_toggled and (has_bg or has_bg_hov or has_tog or has_tog_hov):
                    assert has_tog and has_tog_hov, (
                        f"{qml_path}:{sl} [{hdr[:40]}]: toggled button with explicit background "
                        "must declare BOTH colBackgroundToggled and colBackgroundToggledHover"
                    )
                if has_tog:
                    assert has_tog_hov, (
                        f"{qml_path}:{sl} [{hdr[:40]}]: colBackgroundToggled must be paired with colBackgroundToggledHover"
                    )
                if qml_path.name != "AiChat.qml":
                    for m_tog in raw_primary_tog_re.finditer(top):
                        expr = m_tog.group(0)
                        if raw_primary_token_re.search(expr) and not any(
                            fn in expr for fn in ("Qt.alpha", "applyAlpha", "transparentize", "mix(")
                        ):
                            raise AssertionError(
                                f"{qml_path}:{sl} [{hdr[:40]}]: colBackgroundToggled must use calm colPrimaryContainer, not raw Tone-80 colPrimary"
                            )

    for shared_widget in (
        ROOT / "modules/common/widgets/SelectionGroupButton.qml",
        ROOT / "modules/common/widgets/RippleButton.qml",
        ROOT / "modules/common/widgets/GroupButton.qml",
        ROOT / "modules/common/widgets/RippleButtonWithIcon.qml",
    ):
        wsrc = shared_widget.read_text(encoding="utf-8")
        assert "ColorUtils.ensureReadable(" in wsrc, (
            f"{shared_widget.name} must enforce WCAG readable toggled foreground via ColorUtils.ensureReadable"
        )
        assert "ColorUtils.compositeOver(" in wsrc, (
            f"{shared_widget.name} must composite translucent surfaces via ColorUtils.compositeOver before contrast checks"
        )
        if shared_widget.name != "RippleButtonWithIcon.qml":
            assert "Appearance.colors.colPrimaryContainer" in wsrc, (
                f"{shared_widget.name} must default toggled fills to calm Appearance.colors.colPrimaryContainer"
            )

    # 6. Auto-themed text inputs & selection highlights guard across Alis and Alis-Intergration
    check_text_input_selection_scanner_self_tests()
    text_input_files: list[Path] = (
        sorted((ROOT / "modules").rglob("*.qml"))
        + sorted((ROOT / "services").rglob("*.qml"))
        + sorted(ROOT.glob("*.qml"))
    )
    if HAS_INTERGRATION:
        text_input_files.extend(
            sorted((INTERGRATION_ROOT / "plugins").rglob("*.qml"))
            + sorted(INTERGRATION_ROOT.glob("*.qml"))
        )
    check_text_input_selection_contracts(text_input_files, min_expected=50)


def _strip_qml_comments_and_mask_literals(src: str) -> tuple[str, str]:
    """Return (no_comments, masked_literals) preserving exact offsets and newlines.

    `no_comments` replaces // and /* */ comments with spaces (preserving newlines).
    `masked_literals` additionally replaces the interiors of string and JS regex
    literals with spaces so object-type regexes never match inside strings.
    """
    clean: list[str] = []
    masked: list[str] = []
    i = 0
    n = len(src)
    in_str: str | None = None
    prev_non_ws = ""
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if in_str is not None:
            clean.append(ch)
            if ch == "\\" and i + 1 < n:
                clean.append(nxt)
                masked.append(" ")
                masked.append("\n" if nxt == "\n" else " ")
                i += 2
                continue
            if ch == in_str:
                in_str = None
                masked.append(ch)
            else:
                masked.append("\n" if ch == "\n" else " ")
            i += 1
            continue
        if ch == "/" and nxt == "/":
            nl = src.find("\n", i)
            end = n if nl < 0 else nl
            pad = " " * (end - i)
            clean.append(pad)
            masked.append(pad)
            i = end
            continue
        if ch == "/" and nxt == "*":
            end = src.find("*/", i + 2)
            stop = n if end < 0 else end + 2
            for c in src[i:stop]:
                rep = "\n" if c == "\n" else " "
                clean.append(rep)
                masked.append(rep)
            i = stop
            continue
        if ch == "/" and prev_non_ws in ("(", "=", ":", ",", "[", "!", "&", "|", "?", ";", "{", "}", "\n", ""):
            j = i + 1
            in_cls = False
            closed = False
            while j < n and src[j] != "\n":
                c = src[j]
                if c == "\\" and j + 1 < n:
                    j += 2
                    continue
                if c == "[":
                    in_cls = True
                elif c == "]":
                    in_cls = False
                elif c == "/" and not in_cls:
                    closed = True
                    break
                j += 1
            if closed:
                lit = src[i : j + 1]
                clean.append(lit)
                masked.append("/" + (" " * (len(lit) - 2)) + "/")
                i = j + 1
                prev_non_ws = "/"
                continue
        if ch in ('"', "'", "`"):
            in_str = ch
            clean.append(ch)
            masked.append(ch)
            prev_non_ws = ch
            i += 1
            continue
        clean.append(ch)
        masked.append(ch)
        if not ch.isspace():
            prev_non_ws = ch
        i += 1
    return "".join(clean), "".join(masked)


def _find_matching_brace(masked: str, open_brace_idx: int) -> int:
    depth = 0
    i = open_brace_idx
    n = len(masked)
    while i < n:
        ch = masked[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    raise AssertionError(f"Unclosed QML block starting at offset {open_brace_idx}")


def _extract_top_level_properties(clean: str, masked: str, open_brace_idx: int) -> dict[str, str]:
    """Extract top-level `prop: expr` bindings inside a QML `{ ... }` block.

    Preserves full multi-line ternaries, multi-line calls, and `{ ... }` block
    bindings while ignoring properties inside child QML objects.
    """
    close_idx = _find_matching_brace(masked, open_brace_idx)
    props: dict[str, str] = {}
    i = open_brace_idx + 1
    # Continuation operators that allow a binding expression to wrap onto the next line
    trailing_cont_re = re.compile(r"(?:\?|&&|\|\||\?\?|[+\-*/,:=([])$")
    leading_cont_re = re.compile(r"^(?:\?|:|&&|\|\||\?\?|\.|[)\]+\-])")
    prop_decl_re = re.compile(
        r"^(?:(?:default|readonly|required)\s+)*property\s+[A-Za-z_]\w*(?:<[^>]+>)?\s+([A-Za-z_]\w*)\s*:\s*"
    )
    simple_prop_re = re.compile(r"^([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)\s*:\s*")
    skip_kw_re = re.compile(r"^(?:function|signal|enum|component)\b")

    while i < close_idx:
        # Skip whitespace and semicolons
        while i < close_idx and masked[i] in " \t\r\n;":
            i += 1
        if i >= close_idx:
            break

        # Skip `function ... { ... }`, `component ... { ... }`, `enum ... { ... }`, `signal ...`
        if skip_kw_re.match(masked[i:close_idx]):
            # Advance to end of declaration (brace block or newline/semicolon)
            j = i
            while j < close_idx and masked[j] not in "{\n;":
                j += 1
            if j < close_idx and masked[j] == "{":
                i = _find_matching_brace(masked, j) + 1
            else:
                i = j + 1
            continue

        # Check for property declaration or property binding `name: value`
        m = prop_decl_re.match(masked[i:close_idx]) or simple_prop_re.match(masked[i:close_idx])
        if not m:
            # Not a property binding — likely a child QML object (e.g. `Rectangle { ... }` or `Behavior on x { ... }`)
            j = i
            while j < close_idx and masked[j] not in "{\n;":
                j += 1
            if j < close_idx and masked[j] == "{":
                i = _find_matching_brace(masked, j) + 1
            else:
                i = j + 1
            continue

        prop_name = m.group(1)
        val_start = i + m.end()
        j = val_start
        # Block binding (`prop: { ... }`) or child-object property (`background: Rectangle { ... }`)
        if j < close_idx and masked[j] == "{":
            end_brace = _find_matching_brace(masked, j)
            props[prop_name] = clean[val_start : end_brace + 1].strip()
            i = end_brace + 1
            continue

        paren = 0
        bracket = 0
        brace = 0
        while j < close_idx:
            ch = masked[j]
            if ch == "(":
                paren += 1
            elif ch == ")":
                paren = max(0, paren - 1)
            elif ch == "[":
                bracket += 1
            elif ch == "]":
                bracket = max(0, bracket - 1)
            elif ch == "{":
                brace += 1
            elif ch == "}":
                if brace > 0:
                    brace -= 1
                    if brace == 0 and paren == 0 and bracket == 0:
                        # End of nested object literal like `background: Rectangle { ... }`
                        j += 1
                        break
                else:
                    break
            elif ch == ";" and paren == 0 and bracket == 0 and brace == 0:
                break
            elif ch == "\n" and paren == 0 and bracket == 0 and brace == 0:
                so_far = masked[val_start:j].rstrip()
                # Peek next non-whitespace token
                k = j + 1
                while k < close_idx and masked[k] in " \t\r\n":
                    k += 1
                rest = masked[k:close_idx]
                if (so_far and trailing_cont_re.search(so_far)) or (rest and leading_cont_re.match(rest)):
                    j += 1
                    continue
                break
            j += 1
        props[prop_name] = clean[val_start:j].strip()
        i = j + (1 if j < close_idx and masked[j] in ";\n" else 0)
    return props


_HARDCODED_QT_COLOR_FN_RE = re.compile(
    r"\bQt\.(?:rgba|hsla|hsva)\s*\(|\bQt\.color\s*\(\s*[\"']"
)
_STRING_LITERAL_RE = re.compile(r"""(["'])(?:\\.|(?!\1).)*\1""")
_COLOR_VALUE_STR_RE = re.compile(
    r"^(?:#[0-9a-fA-F]{3,8}|(?:rgba?|hsla?|hsva?)\s*\(|[a-zA-Z]{3,24})$"
)
_COMPARISON_BEFORE_RE = re.compile(r"(?:===?|!==?|\bcase)\s*$")
_COMPARISON_AFTER_RE = re.compile(r"^\s*(?:===?|!==?)")
_PROP_OR_CALL_CONTEXT_RE = re.compile(r"(?:\[|\.(?:indexOf|includes|startsWith|endsWith|match|split)\s*\()\s*$")


def _find_hardcoded_color_literal(expr: str) -> str | None:
    """Return offending hardcoded color snippet if `expr` contains a non-token color literal."""
    m_fn = _HARDCODED_QT_COLOR_FN_RE.search(expr)
    if m_fn:
        return m_fn.group(0)
    for m_str in _STRING_LITERAL_RE.finditer(expr):
        inner = m_str.group(0)[1:-1].strip()
        if not _COLOR_VALUE_STR_RE.match(inner):
            continue
        before = expr[: m_str.start()]
        after = expr[m_str.end() :]
        if _COMPARISON_BEFORE_RE.search(before) or _COMPARISON_AFTER_RE.match(after):
            continue
        if _PROP_OR_CALL_CONTEXT_RE.search(before):
            continue
        return m_str.group(0)
    return None


def check_text_input_selection_contracts(text_input_files: list[Path], *, min_expected: int = 0) -> int:
    raw_text_input_re = re.compile(r"\b(?:[A-Za-z_]\w*\.)?(TextField|TextInput|TextArea|TextEdit)\s*\{")
    checked_text_inputs = 0
    for qml_path in text_input_files:
        raw_src = qml_path.read_text(encoding="utf-8", errors="replace")
        has_raw_tok = any(tok in raw_src for tok in ("TextField", "TextInput", "TextArea", "TextEdit"))
        has_sel_tok = any(tok in raw_src for tok in ("selectionColor", "selectedTextColor", "placeholderTextColor"))
        if not has_raw_tok and not has_sel_tok:
            continue
        clean, masked = _strip_qml_comments_and_mask_literals(raw_src)

        # 1. Every raw TextField/TextInput/TextArea/TextEdit must declare auto-themed selection tokens
        #    (plus placeholderTextColor when placeholderText is declared, and explicit background on TextField).
        for m in raw_text_input_re.finditer(masked):
            checked_text_inputs += 1
            kind = m.group(1)
            line_no = masked[: m.start()].count("\n") + 1
            props = _extract_top_level_properties(clean, masked, m.end() - 1)
            sel_color = props.get("selectionColor")
            sel_text_color = props.get("selectedTextColor")
            assert sel_color is not None and sel_text_color is not None, (
                f"{qml_path}:{line_no} ({kind}): must explicitly declare BOTH selectionColor "
                "and selectedTextColor bound to Alis auto-theming tokens"
            )
            bad_sel = _find_hardcoded_color_literal(sel_color)
            assert bad_sel is None, (
                f"{qml_path}:{line_no} ({kind}): selectionColor must bind to Alis theme tokens, "
                f"not hardcoded literal {bad_sel!r} in ({sel_color!r})"
            )
            bad_sel_text = _find_hardcoded_color_literal(sel_text_color)
            assert bad_sel_text is None, (
                f"{qml_path}:{line_no} ({kind}): selectedTextColor must bind to Alis theme tokens, "
                f"not hardcoded literal {bad_sel_text!r} in ({sel_text_color!r})"
            )
            if "placeholderText" in props:
                ph_color = props.get("placeholderTextColor")
                assert ph_color is not None, (
                    f"{qml_path}:{line_no} ({kind}): declares placeholderText without themed placeholderTextColor"
                )
                bad_ph = _find_hardcoded_color_literal(ph_color)
                assert bad_ph is None, (
                    f"{qml_path}:{line_no} ({kind}): placeholderTextColor must bind to Alis theme tokens, "
                    f"not hardcoded literal {bad_ph!r} in ({ph_color!r})"
                )
            if kind == "TextField":
                assert "background" in props, (
                    f"{qml_path}:{line_no} (TextField): must explicitly declare themed `background:` "
                    "(or `background: null` inside a themed container) so Qt Basic never paints an unstyled #ffffff box"
                )

        # 2. Catch hardcoded selectionColor/selectedTextColor/placeholderTextColor overrides on
        #    custom wrappers too (e.g. MaterialTextField, ToolbarTextField, StyledTextArea, etc.).
        if has_sel_tok:
            for brace_m in re.finditer(r"\{", masked):
                blk_props = _extract_top_level_properties(clean, masked, brace_m.start())
                for prop_name in ("selectionColor", "selectedTextColor", "placeholderTextColor"):
                    expr = blk_props.get(prop_name)
                    if expr is None:
                        continue
                    bad = _find_hardcoded_color_literal(expr)
                    if bad is not None:
                        line_no = masked[: brace_m.start()].count("\n") + 1
                        raise AssertionError(
                            f"{qml_path}:{line_no}: {prop_name} must bind to Alis theme tokens, "
                            f"not hardcoded literal {bad!r} in ({expr!r})"
                        )

    assert checked_text_inputs >= min_expected, (
        f"Expected >= {min_expected} QML text inputs scanned, got {checked_text_inputs}"
    )
    return checked_text_inputs


def check_text_input_selection_scanner_self_tests() -> None:
    """Adversarial self-tests proving the static text-input contract scanner catches bypasses."""
    cases: list[tuple[str, str, bool]] = [
        (
            "missing-selection",
            'TextInput { color: Appearance.colors.colOnSurface }',
            True,
        ),
        (
            "hex-hardcoded",
            'TextInput { selectionColor: "#0066ff"; selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "named-color-royalblue",
            'TextInput { selectionColor: "royalblue"; selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "named-color-dodgerblue",
            'TextInput { selectionColor: "dodgerblue"; selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "qt-hsva-hardcoded",
            'TextInput { selectionColor: Qt.hsva(0.6, 1, 1, 1); selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "multiline-ternary-eol-qmark",
            'TextInput {\n  selectionColor: active ?\n    "#0066ff" :\n    Appearance.colors.colPrimaryContainer\n  selectedTextColor: Appearance.colors.colOnPrimaryContainer\n}',
            True,
        ),
        (
            "multiline-call-hardcoded",
            'TextInput {\n  selectionColor: Qt.alpha(\n    "#0066ff",\n    0.5\n  )\n  selectedTextColor: Appearance.colors.colOnPrimaryContainer\n}',
            True,
        ),
        (
            "block-binding-hardcoded",
            'TextInput {\n  selectionColor: { return "#0066ff" }\n  selectedTextColor: Appearance.colors.colOnPrimaryContainer\n}',
            True,
        ),
        (
            "wrapper-hardcoded-override",
            'MaterialTextField { selectionColor: "#0066ff" }',
            True,
        ),
        (
            "missing-placeholder-color",
            'TextField { background: null; placeholderText: "Find"; selectionColor: Appearance.colors.colPrimaryContainer; selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "textfield-missing-background",
            'TextField { selectionColor: Appearance.colors.colPrimaryContainer; selectedTextColor: Appearance.colors.colOnPrimaryContainer }',
            True,
        ),
        (
            "string-literal-contains-textfield",
            'Item { property string demo: "TextField { broken" }',
            False,
        ),
        (
            "valid-ternary-with-color-name-comparison",
            'TextInput {\n  selectionColor: mode === "blue" ? Appearance.colors.colPrimaryContainer : Appearance.colors.colSecondaryContainer\n  selectedTextColor: Appearance.colors.colOnPrimaryContainer\n}',
            False,
        ),
        (
            "valid-textfield-with-bg-and-placeholder",
            'TextField {\n  placeholderText: "Name"\n  placeholderTextColor: Appearance.colors.colSubtext\n  selectionColor: Appearance.colors.colPrimaryContainer\n  selectedTextColor: Appearance.colors.colOnPrimaryContainer\n  background: Rectangle { color: Appearance.colors.colLayer2 }\n}',
            False,
        ),
    ]
    with tempfile.TemporaryDirectory(prefix="alis-text-scanner-selftest-") as tmp:
        td = Path(tmp)
        for name, code, should_fail in cases:
            p = td / f"{name}.qml"
            p.write_text(code, encoding="utf-8")
            failed = False
            try:
                check_text_input_selection_contracts([p], min_expected=0)
            except AssertionError:
                failed = True
            assert failed == should_fail, (
                f"Text-input scanner self-test {name!r}: expected_fail={should_fail}, actual_fail={failed}"
            )


OFFSCREEN_CONTEXT_MENU_STUB = """import QtQuick
Loader {
    id: root
    active: false
    property var model: []
    property Item anchorItem: parent
    property real padding: 4
    property bool noSmoothClosing: false
    property bool closeOnFocusLost: true
    property bool keyboardGrab: true
    property bool closeOnHoverLost: true
    property bool closeOnHoverLostAfterEntered: false
    property int closeOnHoverLostDelay: 500
    property bool anchorHovered: false
    property bool closeOnOutsideClick: false
    property var anchorRect: null
    property var popupAdjustment: null
    property bool scaleContent: false
    property bool cursorSlide: false
    property var cursorAnchorWindow: null
    property real cursorAnchorX: 0
    property real cursorAnchorY: 0
    property real visualMargin: 8
    property bool popupAbove: true
    property int popupSide: 0
    property real ambientShadowWidth: 1
    property color panelFallbackColor: "transparent"
    property real panelRadius: 8
    property real panelBorderWidth: 0
    property color panelBorderColor: "transparent"
    signal focusCleared()
    function grabFocus() {}
    function close() { root.active = false }
    function requestOpen() { root.active = true }
    function requestOpenAt(x, y, newModel) { if (newModel !== undefined) root.model = newModel; root.active = true }
}
"""


def _install_offscreen_modules_overlay(folder: Path, host_root: Path) -> None:
    mod_link = folder / "modules"
    if mod_link.is_symlink():
        mod_link.unlink()
    mod_link.mkdir(parents=True, exist_ok=True)
    for child in (host_root / "modules").iterdir():
        if child.name == "common":
            common_dir = mod_link / "common"
            common_dir.mkdir(parents=True, exist_ok=True)
            for cchild in child.iterdir():
                if cchild.name == "widgets":
                    w_dir = common_dir / "widgets"
                    w_dir.mkdir(parents=True, exist_ok=True)
                    for wchild in cchild.iterdir():
                        if wchild.name == "ContextMenu.qml":
                            (w_dir / "ContextMenu.qml").write_text(OFFSCREEN_CONTEXT_MENU_STUB, encoding="utf-8")
                        else:
                            (w_dir / wchild.name).symlink_to(wchild)
                else:
                    (common_dir / cchild.name).symlink_to(cchild)
        else:
            (mod_link / child.name).symlink_to(child)


def check_tonal_step_runtime() -> None:
    modules_to_compile = [
        "modules/dashboard/DashboardHeader.qml",
        "modules/dashboard/DashboardEditToolbar.qml",
        "modules/dashboard/DashboardCustomTabDialog.qml",
        "modules/common/widgets/AlisRouteMap.qml",
        "modules/common/widgets/SelectionGroupButton.qml",
        "modules/common/widgets/RippleButton.qml",
        "modules/common/widgets/GroupButton.qml",
        "modules/common/widgets/RippleButtonWithIcon.qml",
        "modules/settings/ThemesConfig.qml",
        "modules/settings/CustomThemeEditor.qml",
        "modules/settings/GowallWallpaperEditor.qml",
        "modules/settings/SettingsNavEditPane.qml",
        "modules/settings/AudioConfig.qml",
        "modules/settings/NiriConfig.qml",
        "modules/polkit/PolkitContent.qml",
        "modules/sidebarLeft/aiChat/MessageCodeBlock.qml",
        "modules/sidebarRight/notifications/NotificationStatusButton.qml",
        "modules/sidebarRight/calendar/CalendarDayButton.qml",
        "modules/sidebarRight/quickToggles/androidStyle/AndroidQuickToggleButton.qml",
        "modules/onScreenKeyboard/AbyssKeyboardContent.qml",
        "modules/onScreenKeyboard/OskKey.qml",
    ]
    if HAS_INTERGRATION:
        modules_to_compile.extend([
            "optional/alis-intergration/plugins/local_music/modules/dashboard/DashboardMusic.qml",
            "optional/alis-intergration/plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml",
            "optional/alis-intergration/plugins/planner/modules/planner/PlannerWorkspace.qml",
            "optional/alis-intergration/plugins/planner/modules/planner/YearlyPlannerBoard.qml",
            "optional/alis-intergration/plugins/planner/modules/planner/PlannerEventSidebar.qml",
            "optional/alis-intergration/plugins/planner/modules/planner/PlannerStandaloneWorkspace.qml",
            "optional/alis-intergration/plugins/planner/modules/settings/PlannerSettings.qml",
            "optional/alis-intergration/plugins/alis_files/modules/files/components/AlisFilesInspectorPane.qml",
            "optional/alis-intergration/plugins/alis_files/modules/files/components/AlisFilesQuickLook.qml",
            "optional/alis-intergration/plugins/alis_files/modules/files/components/AlisFilesBulkRenameModal.qml",
            "optional/alis-intergration/plugins/alis_files/modules/files/components/AlisFilesConflictModal.qml",
            "optional/alis-intergration/plugins/alis_files/modules/files/components/AlisFilesPromptModal.qml",
        ])
    if HAS_COMPANION:
        modules_to_compile.extend([
            "optional/alis-companion/modules/abyss/companion/AquaPocketPane.qml",
            "optional/alis-companion/modules/abyss/companion/AquaTalkCloud.qml",
        ])
    modules_json = json.dumps(modules_to_compile)
    has_intergration_js = "true" if HAS_INTERGRATION else "false"
    shell_qml = """
import QtQuick
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.functions

ShellRoot {
    Component.onCompleted: Quickshell.watchFiles = false
    QtObject {
        id: canvasStub
        property bool editMode: false
        property string gridStyle: "dots"
        property int gridSize: 24
        property bool snapToGrid: true
        property bool autoAdjustSize: false
        property string selectedId: ""
    }
    Window {
        id: probeWin
        visible: false
        width: 1200
        height: 800
        Item {
            id: probeHost
            anchors.fill: parent
        }
    }
    Timer {
        interval: 30
        running: true
        repeat: false
        onTriggered: {
            const base = Qt.color("#150e0e")
            const lifted = ColorUtils.tonalStep(base, 0.06, 1.12)
            const hueDiff = Math.abs(lifted.hslHue - base.hslHue)
            if (hueDiff >= 0.01) {
                console.error("TONAL_STEP_FAIL hue drift", base.hslHue, lifted.hslHue)
                Qt.exit(2)
                return
            }
            if (lifted.hslSaturation < base.hslSaturation * 0.95) {
                console.error("TONAL_STEP_FAIL sat drop", base.hslSaturation, lifted.hslSaturation)
                Qt.exit(3)
                return
            }
            if (lifted.hslLightness <= base.hslLightness + 0.04) {
                console.error("TONAL_STEP_FAIL lightness did not rise", base.hslLightness, lifted.hslLightness)
                Qt.exit(4)
                return
            }

            const lightBase = Qt.color("#e4eaf4")
            const lightStep = ColorUtils.tonalStep(lightBase, -0.06, 1.12)
            const lightHueDiff = Math.min(
                Math.abs(lightStep.hslHue - lightBase.hslHue),
                1 - Math.abs(lightStep.hslHue - lightBase.hslHue)
            )
            if (lightHueDiff >= 0.01 || lightStep.hslSaturation < lightBase.hslSaturation * 0.95 || lightStep.hslLightness >= lightBase.hslLightness) {
                console.error("TONAL_STEP_FAIL light shift invalid")
                Qt.exit(5)
                return
            }

            const modulesToCompile = __MODULES_TO_COMPILE__
            const compiled = {}
            for (const rel of modulesToCompile) {
                const comp = Qt.createComponent(Qt.resolvedUrl(rel))
                if (comp.status !== Component.Ready) {
                    console.error("QML_COMPILE_FAIL", rel, comp.errorString())
                    Qt.exit(6)
                    return
                }
                compiled[rel] = comp
            }

            // Runtime WCAG >= 5.0 contrast verification for shared buttons (toggled AND untoggled,
            // Abyss translucent AND Classic ii surfaces) across palettes & widgets
            const contrastScenarios = [
                {
                    name: "dark-tonal-spot",
                    darkmode: true,
                    m3background: "#111318",
                    m3surface: "#111318",
                    m3surfaceContainerLow: "#191c20",
                    m3surfaceContainer: "#1d2024",
                    m3surfaceContainerHigh: "#262a31",
                    m3onSurface: "#e2e2e9",
                    m3onSurfaceVariant: "#c4c6d0",
                    m3primary: "#a7c8ff",
                    m3onPrimary: "#06305f",
                    m3primaryContainer: "#244777",
                    m3onPrimaryContainer: "#d5e3ff",
                    m3secondaryContainer: "#3d4758",
                    m3onSecondaryContainer: "#d9e3f8"
                },
                {
                    name: "dark-nord-like-low-contrast-container",
                    darkmode: true,
                    m3background: "#2e3440",
                    m3surface: "#2e3440",
                    m3surfaceContainerLow: "#323946",
                    m3surfaceContainer: "#353c4a",
                    m3surfaceContainerHigh: "#3b4252",
                    m3onSurface: "#eceff4",
                    m3onSurfaceVariant: "#d8dee9",
                    m3primary: "#88c0d0",
                    m3onPrimary: "#2e3440",
                    m3primaryContainer: "#4c566a",
                    m3onPrimaryContainer: "#88c0d0",
                    m3secondaryContainer: "#434c5e",
                    m3onSecondaryContainer: "#d8dee9"
                },
                {
                    name: "light-sky-blue",
                    darkmode: false,
                    m3background: "#f8f9ff",
                    m3surface: "#f8f9ff",
                    m3surfaceContainerLow: "#f0f2f9",
                    m3surfaceContainer: "#ecedf4",
                    m3surfaceContainerHigh: "#e4e7ee",
                    m3onSurface: "#191c20",
                    m3onSurfaceVariant: "#44474e",
                    m3primary: "#2a5ea7",
                    m3onPrimary: "#ffffff",
                    m3primaryContainer: "#d6e3ff",
                    m3onPrimaryContainer: "#001b3d",
                    m3secondaryContainer: "#dae2f9",
                    m3onSecondaryContainer: "#131c2b"
                }
            ]
            let contrastChecks = 0
            for (const fam of ["abyss", "ii"]) {
                Config.setNestedValue("panelFamily", fam)
                for (const sc of contrastScenarios) {
                    Appearance.m3colors.darkmode = sc.darkmode
                    Appearance.m3colors.m3background = sc.m3background
                    Appearance.m3colors.m3surface = sc.m3surface
                    Appearance.m3colors.m3surfaceContainerLow = sc.m3surfaceContainerLow
                    Appearance.m3colors.m3surfaceContainer = sc.m3surfaceContainer
                    Appearance.m3colors.m3surfaceContainerHigh = sc.m3surfaceContainerHigh
                    Appearance.m3colors.m3onSurface = sc.m3onSurface
                    Appearance.m3colors.m3onSurfaceVariant = sc.m3onSurfaceVariant
                    Appearance.m3colors.m3primary = sc.m3primary
                    Appearance.m3colors.m3onPrimary = sc.m3onPrimary
                    Appearance.m3colors.m3primaryContainer = sc.m3primaryContainer
                    Appearance.m3colors.m3onPrimaryContainer = sc.m3onPrimaryContainer
                    Appearance.m3colors.m3secondaryContainer = sc.m3secondaryContainer
                    Appearance.m3colors.m3onSecondaryContainer = sc.m3onSecondaryContainer

                    for (const selPair of [
                        { tag: "PrimarySelection", bg: Appearance.colors.colPrimaryContainer, fg: Appearance.colors.colOnPrimaryContainer },
                        { tag: "SecondarySelection", bg: Appearance.colors.colSecondaryContainer, fg: Appearance.colors.colOnSecondaryContainer }
                    ]) {
                        const selRatio = ColorUtils.contrastRatio(selPair.fg, selPair.bg)
                        if (selRatio < 4.5) {
                            console.error("SELECTION_CONTRAST_FAIL", fam, sc.name, selPair.tag, selPair.bg, selPair.fg, selRatio)
                            Qt.exit(11)
                            return
                        }
                    }

                    // Verify real instantiated TextField (Basic style) renders readable text on its themed
                    // background AND auto-themed selection highlight (never Qt default #0066ff or #ffffff bg in Dark mode)
                    const tabDlg = compiled["modules/dashboard/DashboardCustomTabDialog.qml"].createObject(
                        probeHost, { visible: true, mode: "create", tabName: "Sample" }
                    )
                    if (tabDlg) {
                        function findObjName(item, target) {
                            if (!item) return null
                            if (item.objectName === target) return item
                            const kids = item.children || []
                            for (let i = 0; i < kids.length; ++i) {
                                const hit = findObjName(kids[i], target)
                                if (hit) return hit
                            }
                            return null
                        }
                        const tf = findObjName(tabDlg, "dashboardCustomTabName")
                        if (!tf || !tf.background || tf.background.color === undefined) {
                            console.error("TEXTFIELD_BG_MISSING", fam, sc.name)
                            tabDlg.destroy()
                            Qt.exit(12)
                            return
                        }
                        const tfSel = String(tf.selectionColor).toLowerCase()
                        if (tfSel === "#0066ff" || tfSel === "#308cc6" || tfSel === "#000080") {
                            console.error("TEXTFIELD_QT_DEFAULT_SELECTION", fam, sc.name, tfSel)
                            tabDlg.destroy()
                            Qt.exit(13)
                            return
                        }
                        const tfBg = ColorUtils.compositeOver(tf.background.color, Appearance.colors.colLayer1Base)
                        const tfTextRatio = ColorUtils.contrastRatio(tf.color, tfBg)
                        const tfSelRatio = ColorUtils.contrastRatio(tf.selectedTextColor, tf.selectionColor)
                        if (tfTextRatio < 4.5 || tfSelRatio < 4.5) {
                            console.error("TEXTFIELD_CONTRAST_FAIL", fam, sc.name, tf.color, tfBg, tfTextRatio, tfSelRatio)
                            tabDlg.destroy()
                            Qt.exit(14)
                            return
                        }
                        tabDlg.destroy()
                    }

                    const backdrop = Appearance.colors.colLayer1Base
                    for (const tog of [true, false]) {
                        const sgb = compiled["modules/common/widgets/SelectionGroupButton.qml"].createObject(
                            probeHost, { toggled: tog, buttonText: "Tonal Spot" }
                        )
                        const rb = compiled["modules/common/widgets/RippleButton.qml"].createObject(
                            probeHost, { toggled: tog, buttonText: "Kitty" }
                        )
                        const gb = compiled["modules/common/widgets/GroupButton.qml"].createObject(
                            probeHost, { toggled: tog, buttonText: "Balanced" }
                        )
                        const rbi = compiled["modules/common/widgets/RippleButtonWithIcon.qml"].createObject(
                            probeHost, { toggled: tog, mainText: "Apply", materialIcon: "check" }
                        )
                        const nsb = compiled["modules/sidebarRight/notifications/NotificationStatusButton.qml"].createObject(
                            probeHost, { toggled: tog, buttonText: "Silent", buttonIcon: "notifications_off" }
                        )
                        const cdb = compiled["modules/sidebarRight/calendar/CalendarDayButton.qml"].createObject(
                            probeHost, { day: "12", isToday: tog ? 1 : 0, bold: tog }
                        )
                        for (const entry of [
                            { tag: "SelectionGroupButton", obj: sgb, bg: ColorUtils.compositeOver(sgb.color, backdrop), fg: sgb._foregroundInk },
                            { tag: "RippleButton", obj: rb, bg: ColorUtils.compositeOver(rb.buttonColor, backdrop), fg: rb.contentItem.color },
                            { tag: "GroupButton", obj: gb, bg: ColorUtils.compositeOver(gb.color, backdrop), fg: gb.contentItem.color },
                            { tag: "RippleButtonWithIcon", obj: rbi, bg: ColorUtils.compositeOver(rbi._resolvedSurface, backdrop), fg: rbi.contentColor },
                            { tag: "NotificationStatusButton", obj: nsb, bg: ColorUtils.compositeOver(nsb.color, backdrop), fg: nsb.colText },
                            { tag: "CalendarDayButton", obj: cdb, bg: ColorUtils.compositeOver(cdb.buttonColor, backdrop), fg: cdb.contentItem.children[0].color }
                        ]) {
                            const ratio = ColorUtils.contrastRatio(entry.fg, entry.bg)
                            if (ratio < 5.0) {
                                console.error("BUTTON_CONTRAST_FAIL", fam, sc.name, entry.tag, "tog=" + tog, entry.bg, entry.fg, ratio)
                                Qt.exit(9)
                                return
                            }
                            if (tog && Qt.colorEqual(entry.bg, Qt.color(sc.m3primary))) {
                                console.error("BUTTON_TOO_BRIGHT_PRIMARY", fam, sc.name, entry.tag, entry.bg)
                                Qt.exit(10)
                                return
                            }
                            contrastChecks += 1
                            entry.obj.destroy()
                        }
                    }
                }
            }

            const instChecks = [
                { rel: "modules/dashboard/DashboardHeader.qml", props: ["colCardBase", "colHoverTonal"], args: {} },
                { rel: "modules/dashboard/DashboardEditToolbar.qml", props: ["colCardBase", "colHoverTonal"], args: { canvasController: canvasStub } }
            ]
            if (__HAS_INTERGRATION__) {
                instChecks.push({ rel: "optional/alis-intergration/plugins/local_music/modules/dashboard/DashboardMusic.qml", props: ["colCardBase", "colSurface", "colSurfaceHover"], args: { backend: LocalMusic } })
            }
            for (const spec of instChecks) {
                const comp = compiled[spec.rel]
                const obj = comp.createObject(probeHost, spec.args)
                if (!obj) {
                    console.error("QML_INSTANTIATE_FAIL", spec.rel, comp.errorString())
                    Qt.exit(7)
                    return
                }
                for (const propName of spec.props) {
                    const c = Qt.color(obj[propName])
                    if (!c.valid) {
                        console.error("TONAL_PROP_INVALID", spec.rel, propName, obj[propName])
                        obj.destroy()
                        Qt.exit(8)
                        return
                    }
                }
                obj.destroy()
            }

            console.info("TONAL_STEP_RUNTIME_PASS", JSON.stringify({
                darkHue: Number(lifted.hslHue.toFixed(4)),
                darkSat: Number(lifted.hslSaturation.toFixed(4)),
                darkLight: Number(lifted.hslLightness.toFixed(4)),
                lightSat: Number(lightStep.hslSaturation.toFixed(4)),
                lightLight: Number(lightStep.hslLightness.toFixed(4)),
                compiledCount: modulesToCompile.length,
                instantiatedCount: instChecks.length
            }))
            Qt.quit()
        }
    }
}
"""
    with tempfile.TemporaryDirectory(prefix="alis-tonal-contract-") as tmp:
        folder = Path(tmp)
        for entry in ["services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        _install_offscreen_modules_overlay(folder, ROOT)
        (folder / "optional").mkdir(exist_ok=True)
        if HAS_COMPANION:
            (folder / "optional" / "alis-companion").symlink_to(COMPANION_ROOT)
        if HAS_INTERGRATION:
            (folder / "optional" / "alis-intergration").symlink_to(INTERGRATION_ROOT)
        shell_qml = shell_qml.replace("__MODULES_TO_COMPILE__", modules_json).replace("__HAS_INTERGRATION__", has_intergration_js)
        (folder / "shell.qml").write_text(shell_qml, encoding="utf-8")
        config = folder / "config" / "alis"
        config.mkdir(parents=True, exist_ok=True)
        (config / "config.json").write_text((ROOT / "defaults/config.json").read_text(encoding="utf-8"), encoding="utf-8")
        env = {
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "QT_QUICK_CONTROLS_STYLE": "Basic",
            "XDG_CONFIG_HOME": str(folder / "config"),
            "XDG_STATE_HOME": str(folder / "state"),
            "XDG_CACHE_HOME": str(folder / "cache"),
            "XDG_DATA_HOME": str(folder / "data"),
        }
        res = run_qs(folder, env, timeout=20)
        if res.returncode != 0 or "TONAL_STEP_RUNTIME_PASS" not in res.stdout:
            print(res.stdout)
            raise SystemExit("Headless Quickshell ColorUtils.tonalStep verification failed")


def check_abyss_reservation_parity() -> None:
    layout_path = json.dumps(str(ROOT / "modules/abyss/looks/AbyssLayout.js"))
    node_script = f"""
import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';

const layout = vm.createContext({{ Math, JSON, Number, Array, Set, Object, String, Boolean }});
const source = fs.readFileSync({layout_path}, 'utf8').replace(/^\\.pragma\\s+library\\s*$/m, '');
vm.runInContext(source, layout);

const edges = ['top', 'right', 'bottom', 'left'];
for (const edge of edges) {{
    const unified = layout.normalize([
        {{ id: 'nt', kind: 'notesTimers', edge, position: 0.22, showIcon: true }},
        {{ id: 'na', kind: 'notificationActivity', edge, position: 0.78, showIcon: true }},
    ], edge);
    const opts = {{
        edgeThickness: 10,
        edgeThicknesses: {{ top: 10, right: 10, bottom: 10, left: 10 }},
        edgeWidthAffectsModules: {{ top: true, right: true, bottom: true, left: true }},
    }};
    const paint = layout.edgeInsetsForModules(unified, opts, 1, 10, 48, false);
    const reserved = layout.edgeInsetsForModules(unified, opts, 1, 10, 48, true);
    const surfaces = layout.localSurfaces(layout.geometry(unified, 1920, 1080, opts, 1), 1920, 1080, opts, 1, 48);
    const edgeDepth = Math.max(...surfaces.filter(s => s.edge === edge).map(s => s.depth));
    for (const side of edges) {{
        assert.equal(paint[side], 10, `paint thickness stayed 10 on ${{side}}`);
        if (side === edge) {{
            assert.ok(reserved[side] >= Math.ceil(edgeDepth),
                `Module-Icon Edgebar on ${{edge}} reserved ${{reserved[side]}} < bump depth ${{edgeDepth}}`);
        }} else {{
            assert.equal(reserved[side], 10, `unrelated side ${{side}} remained 10`);
        }}
    }}

    const hoverReserved = layout.edgeInsetsForModules(unified, {{ ...opts, launcherMode: 'edgebar' }}, 1, 10, 48, true);
    for (const side of edges) {{
        assert.equal(hoverReserved[side], 10, `edgebar hover kept ${{side}} at 10`);
    }}

    const scaled = layout.normalize([
        {{ id: 'clk', kind: 'clock', edge, position: 0.5, size: 1.5 }},
    ], edge);
    const regOpts = {{
        edgeThickness: 0,
        edgeThicknesses: {{ top: 0, right: 0, bottom: 0, left: 0 }},
        edgeWidthAffectsModules: {{ top: false, right: false, bottom: false, left: false }},
    }};
    const regSurf = layout.localSurfaces(layout.geometry(scaled, 1920, 1080, regOpts, 1), 1920, 1080, regOpts, 1, 48);
    const regRes = layout.edgeInsetsForModules(scaled, regOpts, 1, 0, 48, true);
    const regDepth = Math.max(...regSurf.map(s => s.depth));
    assert.ok(regRes[edge] >= Math.ceil(regDepth),
        `scaled regular module on ${{edge}} reserved ${{regRes[edge]}} < ${{regDepth}}`);
}}
console.log('ABYSS_RESERVATION_PARITY_PASS');
"""
    res = subprocess.run(
        ["node", "--input-type=module", "-e", node_script],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0 or "ABYSS_RESERVATION_PARITY_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr)
        raise SystemExit("AbyssLayout reservation parity Node check failed")


def main() -> None:
    check_static_contracts()
    check_tonal_step_runtime()
    check_abyss_reservation_parity()
    print("UI_BUTTON_CENTERING_AND_TONAL_CONTRACT_PASS")


if __name__ == "__main__":
    main()
