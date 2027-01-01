#!/usr/bin/env python3
"""Static lifecycle guard for tooltip hover-source adapters.

This is deliberately not presented as Qt/Wayland interaction acceptance.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
tooltip = (ROOT / "modules/common/widgets/PopupToolTip.qml").read_text(
    encoding="utf-8"
)
styled = (ROOT / "modules/common/widgets/StyledToolTip.qml").read_text(
    encoding="utf-8"
)


def require(source: str, clause: str, message: str) -> None:
    if clause not in source:
        raise SystemExit("FAIL: " + message)


for clause in (
    "parent.visualFocus",
    "parent.focusReason === Qt.TabFocusReason",
    "parent.focusReason === Qt.BacktabFocusReason",
    "parent.focusReason === Qt.ShortcutFocusReason",
    "return false",
    "property bool externalHoverState: root.extraVisibleCondition",
    "property bool externalPressedState: false",
    "return root.externalHoverState",
    "if (root.externalPressedState)",
    "root.suppressUntilHoverExit = root.parentHoverState",
    "onParentHoverStateChanged:",
    "root.suppressUntilHoverExit = false",
    "&& !root.suppressUntilHoverExit && !root.parentPressedState",
    "parent ? parent.visible : false",
    "onInternalVisibleConditionChanged:",
    "onVisibleChanged:",
    "onParentChanged:",
    "_showDelayTimer.stop()",
    "if (root.visible && root.internalVisibleCondition)",
):
    require(tooltip, clause, "shared tooltip lifecycle guard missing: " + clause)

require(
    tooltip,
    "return false\n    }\n    readonly property bool parentPressedState:",
    "unknown parent hover must be false, not implicitly true",
)
require(styled, "PopupToolTip {", "StyledToolTip must share tooltip lifecycle")
assert not (ROOT / "modules/waffle").exists(), "retired modules/waffle must stay absent"

print("ok - shared tooltip hover, click, and deferred-show lifecycle contract")
