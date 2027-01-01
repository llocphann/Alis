#!/usr/bin/env python3
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENTER = (ROOT / "modules/notificationCenter/NotificationCenterContent.qml").read_text(encoding="utf-8")
LIST = (ROOT / "modules/common/widgets/NotificationListView.qml").read_text(encoding="utf-8")
GROUP = (ROOT / "modules/common/widgets/NotificationGroup.qml").read_text(encoding="utf-8")
ITEM = (ROOT / "modules/common/widgets/NotificationItem.qml").read_text(encoding="utf-8")


def require(source: str, token: str, message: str) -> None:
    if token not in source:
        raise SystemExit(f"FAIL: {message}: {token}")


def forbid(source: str, token: str, message: str) -> None:
    if token in source:
        raise SystemExit(f"FAIL: {message}: {token}")


# The full standalone center stays expanded while the corner popup is sleek at
# rest and reveals full details on hover; clear-all triggers a sweep animation.
require(CENTER, "preferExpanded: !root.popupPresentation", "history center must keep full cards while popup stays compact")
require(CENTER, "hoverExpand: root.popupPresentation", "popup center must reveal details on hover")
require(CENTER, "modernCards: true", "history center must opt into modern cards")
require(CENTER, "listview.clearAllWithAnimation()", "clear all button must trigger sweep animation")
require(CENTER, "id: clearSweepIconAnim", "clear all button must animate sweep icon")
require(LIST, "property bool preferExpanded: false", "shared list expansion knob missing")
require(LIST, "property bool hoverExpand: false", "shared list hover-expand knob missing")
require(LIST, "function clearAllWithAnimation(): void", "shared list clear-all sweep method missing")
require(LIST, "expandedByDefault: root.preferExpanded", "list must forward expansion policy")
require(LIST, "hoverExpand: root.hoverExpand", "list must forward hover-expand policy")
require(GROUP, "property bool expanded: expandedByDefault", "group must honor expansion policy")
require(GROUP, "readonly property bool detailsShown:", "group must combine pinned expand and hover details")
require(GROUP, "id: clearAllAnimation", "group must implement staggered clear-all sweep")
require(GROUP, "id: singleCopyButton", "modern single notification must expose reworked inline Copy button")
require(GROUP, "id: groupDismissButton", "modern group must expose reworked inline Dismiss button")

# Modern center cards use the whole group width: the old 38px leading icon is
# hidden and a compact icon moves into the header, so nested notification cards
# no longer inherit a permanent empty left gutter.
require(GROUP, "visible: !root.modernLayout", "legacy leading icon must leave modern layout")
require(GROUP, "id: modernHeaderIcon", "modern header icon missing")
require(LIST, "modernLayout: root.modernCards", "modern card mode must reach group delegates")
require(GROUP, "modernLayout: root.modernLayout", "modern card mode must reach notification items")

# Body text should use the foreground token in modern history cards rather than
# the deliberately faint generic subtext token, and inline header buttons keep
# action strips clean by showing action chips only when actions exist.
require(ITEM, "? Appearance.colors.colOnLayer3", "modern notification body contrast is too weak")
require(ITEM, "visible: !root.inlineHeaderControls || root.hasNotificationActions", "modern items must hide redundant empty action bar")
require(ITEM, "id: itemInlineControls", "multi-notification expanded items need inline header controls")

# Legacy fallback keeps compact sizing metadata while action buttons support
# redesigned pill styling cleanly.
require(ITEM, "implicitWidth: root.modernLayout", "modern action width routing missing")
require(ITEM, "? (root.compactActions ? 28 : 34)", "compact action geometry missing")
require(ITEM, "visible: root.modernLayout", "modern action spacer/alignment missing")

# Footer controls are icon-only. Their labels remain available to accessibility
# and appear on hover through tooltips; high-contrast on-container colors avoid
# the washed-out icon/text treatment of the old full-width buttons.
for token in (
    "id: notificationModeButton",
    "id: clearAllButton",
    "implicitWidth: root.popupPresentation ? 30 : 36",
    "StyledToolTip { text: notificationModeButton.buttonText }",
    "StyledToolTip { text: clearAllButton.buttonText }",
    "Appearance.colors.colOnPrimaryContainer",
    "Appearance.colors.colOnLayer2",
):
    require(CENTER, token, "compact footer action contract missing")
forbid(CENTER, "RippleButtonWithIcon {",
       "notification center footer must not restore persistent text buttons")

print("PASS: notification center history cards use expanded, readable modern layout")
