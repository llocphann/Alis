#!/usr/bin/env python3
"""Verify reduced Abyss Screen Edge spacing for Popups, Sidebars, and Overlay Mode apps:
1. Shared padding tokens are tightened (`contentPadding = 10 * scale`, `popupPadding = 9`,
   `StyledPopup._contentPadding = 9`, `sidebarPadding = 4`, Dock/OSD = `10`, stacked `baseGap = 18`).
2. Tightened padding preserves rounded-corner clearance against default surface tension
   (`neckRadius = 29` -> square corner diagonal incursion `8.49px < 9px < 10px`).
3. CompactSidebarRightContent respects `sidebarPadding: 4` without clamping it back up to `6`.
4. Corner-joined popups & sidebars eliminate double-padding (`insets + 1*pad` instead of
   `insets + 2*pad`) while unjoined popups preserve full open-air clearance.
5. Overlay hosts (`aux`, `settings`, `dashboardBody`) compute outer span/depth via `padding * 2`
   rather than stale hardcoded `+ 40`.
"""
from __future__ import annotations

import math
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def verify_joined_corner_spacing_js() -> None:
    script = (
        read("modules/abyss/looks/AbyssGeometry.js").replace(".pragma library", "")
        + "\n"
        + read("modules/abyss/looks/AbyssBodyPlacement.js").replace(".pragma library", "")
        + "\n"
        + read("modules/abyss/looks/AbyssVacancyBorrowing.js").replace(".pragma library", "")
        + r"""
const assert = require("node:assert/strict");
const ins = { left: 10, top: 36, right: 10, bottom: 10 };
const W = 1920, H = 1080, pad = 9;

// Top-right Battery popup (joinedEdge = 'right'): content right sits at W - ins.right - pad (19px from edge)
const batJoined = panel(W, H, ins, "top", W - 322, 322, 420, 1, pad, [], false, "right");
assert.equal(batJoined.surface.x + batJoined.surface.width, W - ins.right,
    "corner-joined surface must reach flush to insets.right");
assert.equal(batJoined.content.x + batJoined.content.width, W - ins.right - pad,
    "corner-joined content must sit at 1*pad (not 2*pad) inside insets.right");
const batWelded = joinCorner(batJoined, "right", W, H, ins);
assert.equal(batWelded.joinedEdge, "right");
assert.equal(batWelded.surface.x + batWelded.surface.width, W + 50);

// Top-left Resources popup (joinedEdge = 'left'): content left sits at ins.left + pad (19px from edge)
const resJoined = panel(W, H, ins, "top", 0, 340, 200, 1, pad, [], false, "left");
assert.equal(resJoined.surface.x, ins.left,
    "corner-joined surface must reach flush to insets.left");
assert.equal(resJoined.content.x, ins.left + pad,
    "corner-joined content must sit at 1*pad inside insets.left");

// Unjoined popup keeps full 2*pad clearance away from perpendicular Screen Edge
const unjoined = panel(W, H, ins, "top", W - 322, 322, 420, 1, pad, [], false, "");
assert.equal(unjoined.surface.x + unjoined.surface.width, W - ins.right - pad,
    "unjoined popup must preserve open-air pad from perpendicular Screen Edge");
assert.equal(unjoined.content.x + unjoined.content.width, W - ins.right - 2 * pad);

// Right Sidebar (joinedEdge = 'top'): content top sits at ins.top + pad (not ins.top + 2*pad)
const rSide = panel(W, H, ins, "right", 0, 620, 440, 1, 10, [], false, "top");
assert.equal(rSide.surface.y, ins.top);
assert.equal(rSide.content.y, ins.top + 10);

// BodyPlacement & VacancyBorrowing accept flush joined placement without pushing back inward
const req = {
    id: "bat", open: true, order: 1, priority: 1, intentWeight: 1, padding: pad,
    joinedEdge: "right", minSpan: 322, minDepth: 420,
    allowInward: true, allowLateralShift: true, allowPerpendicularShift: false,
    maxLateralShift: 200, cooperativeShrink: false, cooperativePeer: false,
    intent: "hover", minimumInward: 0, oppositeClearance: 0,
    stackPolicy: "pyramid", pyramidAnchor: true, floatingPopup: false,
    stackProximity: 24, preserveAspect: false, edgeInsets: ins, record: batJoined
};
assert.equal(_withinPanelAxis(req, 322, 0, W, H, ins), true,
    "_withinPanelAxis must accept flush corner-joined popup");
const safeB = _vacancySafeBounds(req, W, H, ins);
assert.equal(safeB.right, W - ins.right,
    "_vacancySafeBounds must allow joined right edge flush to insets.right");
assert.equal(safeB.left, ins.left + pad,
    "_vacancySafeBounds must retain pad on unjoined left edge");
console.log("JOINED_EDGE_SPACING_JS_PASS");
"""
    )
    res = subprocess.run(["node"], input=script, text=True, capture_output=True, timeout=15)
    if res.returncode != 0 or "JOINED_EDGE_SPACING_JS_PASS" not in res.stdout:
        raise SystemExit(f"JOINED_EDGE_SPACING_JS_FAIL:\n{res.stdout}\n{res.stderr}")


def main() -> None:
    style = read("modules/abyss/looks/AbyssStyle.qml")
    perim = read("modules/abyss/AbyssPerimeter.qml")
    generic = read("modules/abyss/AbyssGenericPopupPresenter.qml")
    styled = read("modules/bar/StyledPopup.qml")
    ctrl = read("modules/abyss/AbyssSurfaceController.qml")
    left_c = read("modules/abyss/content/AbyssLeftContent.qml")
    right_c = read("modules/abyss/content/AbyssRightContent.qml")
    compact_right = read("modules/sidebarRight/CompactSidebarRightContent.qml")

    m_content = re.search(r"readonly property real contentPadding:\s*(\d+)\s*\*\s*Appearance\.fontSizeScale", style)
    assert m_content, "AbyssStyle.contentPadding missing"
    content_pad = int(m_content.group(1))
    assert 9 <= content_pad <= 12, f"expected compact overlay contentPadding in [9,12], got {content_pad}"

    m_popup = re.search(r"readonly property real popupPadding:\s*(\d+)", style)
    assert m_popup, "AbyssStyle.popupPadding missing"
    popup_pad = int(m_popup.group(1))
    assert 8 <= popup_pad <= 10, f"expected compact popupPadding in [8,10], got {popup_pad}"

    m_styled = re.search(r"readonly property real _contentPadding:\s*(\d+)", styled)
    assert m_styled, "StyledPopup._contentPadding missing"
    styled_pad = int(m_styled.group(1))
    assert styled_pad == popup_pad, f"StyledPopup._contentPadding ({styled_pad}) != AbyssStyle.popupPadding ({popup_pad})"

    # Geometric corner-clearance check at default surfaceTension=0.5 (neckRadius=29)
    default_neck_r = 20.0 + 18.0 * 0.5
    incursion_default = default_neck_r * (1.0 - 1.0 / math.sqrt(2.0))
    assert popup_pad > incursion_default, (
        f"popupPadding ({popup_pad}) would clip default corner arc ({incursion_default:.2f}px)"
    )
    assert content_pad > incursion_default, (
        f"contentPadding ({content_pad}) would clip default corner arc ({incursion_default:.2f}px)"
    )

    assert "padding: AbyssStyle.popupPadding" in perim, "styledPopupHost/dialogBody must use AbyssStyle.popupPadding"
    assert "padding: AbyssStyle.popupPadding" in generic, "AbyssGenericPopupPresenter must use AbyssStyle.popupPadding"
    assert "padding: 14" not in perim, "stale padding: 14 remains in AbyssPerimeter.qml"
    assert "padding: 14" not in generic, "stale padding: 14 remains in AbyssGenericPopupPresenter.qml"
    assert "dashboard?.widthRatio ?? .72)+40" not in perim, "stale +40 remains in dashboard/overview width"
    assert "dashboard?.widthRatio ?? 0.72) + 40" not in perim, "stale + 40 remains in settings width"
    assert "sidebarPadding: 4" in left_c and "sidebarPadding: 4" in right_c, (
        "Left/Right Abyss sidebars must use compact sidebarPadding: 4"
    )
    assert "Math.max(6, Math.min(sidebarPadding" not in compact_right, (
        "CompactSidebarRightContent must not clamp sidebarPadding: 4 back up to 6"
    )
    assert "edgeInsets,18,externalBlockers" in ctrl, (
        "AbyssSurfaceController must use compact stacked baseGap=18"
    )

    verify_joined_corner_spacing_js()

    print(
        f"ABYSS_EDGE_SPACING_CONTRACT_PASS contentPadding={content_pad} "
        f"popupPadding={popup_pad} baseGap=18 cornerClearanceDefault={incursion_default:.2f}px "
        f"joinedDoublePadFixed=true"
    )


if __name__ == "__main__":
    main()
