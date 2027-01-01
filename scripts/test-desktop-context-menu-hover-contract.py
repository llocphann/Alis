#!/usr/bin/env python3
"""Desktop context menus are click-driven, not auto-dismissing hover previews.

Bare desktop gaps exposed by Abyss "Width affects modules = OFF" can
intersect an animated popup. Do not close the menu when the pointer leaves
its transient animated bounds. Other per-module ContextMenu users retain
their own hover-close behavior.
"""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
menu = (root / "modules/common/widgets/ContextMenu.qml").read_text()
desktop = (root / "modules/background/Background.qml").read_text()

# The shared hover timer still exists for hover-triggered menus, but the
# desktop and desktop-item context menus must explicitly opt out.
bare = desktop.split("id: desktopContextMenu", 1)[1].split("model:", 1)[0]
managed = desktop.split("id: desktopItemContextMenu", 1)[1].split("WidgetCanvas {", 1)[0]
for label, block in (("bare desktop", bare), ("desktop item", managed)):
    assert "closeOnHoverLost: false" in block, label
    assert "closeOnFocusLost: false" in block, label
    assert "closeOnHoverLost: true" not in block, label

assert "running: root.closeOnHoverLost" in menu
assert "property bool closeOnHoverLost: true" in menu
assert "property bool entranceSettled: false" in menu
assert "if (hovered && popupWindow.entranceSettled)" in menu
assert "acceptedButtons: Qt.RightButton | Qt.LeftButton" in desktop
assert "if (desktopContextMenu.active) desktopContextMenu.close()" in desktop
assert "if (desktopItemContextMenu.active) desktopItemContextMenu.close()" in desktop
assert "Keys.onPressed: event => {" in menu
assert "event.key === Qt.Key_Escape" in menu
assert "root.close();" in menu

# Wallpaper Hero Banner & adapted bare-desktop menu layout/order contracts
assert "wallpaperHero:" in bare
for token in (
    'Translation.tr("Wallpaper")',
    'Translation.tr("Change")',
    "WallpaperListener.wallpaperUrlForScreen(bgRoot.screen)",
    "wallpaperSelector",
    "Wallpapers.randomWallpaper",
):
    assert token in bare, f"missing wallpaperHero token: {token}"

bare_full = desktop.split("id: desktopContextMenu", 1)[1].split("id: desktopItemContextMenu", 1)[0]
assert 'Translation.tr("Edit Abyss Layout")' not in bare_full
assert 'Translation.tr("Change wallpaper")' not in bare_full

normal_model = bare_full.split("] : [", 1)[1].split("\n                ]", 1)[0]
assert 'Translation.tr("Edit widgets")' not in normal_model
assert 'Translation.tr("Edit layout")' not in normal_model
assert "GlobalStates.startDesktopEditing" in normal_model
order_tokens = (
    'Translation.tr("Edit Desktop")',
    'Translation.tr("Settings")',
    'Translation.tr("Reload shell")',
)
positions = [normal_model.index(tok) for tok in order_tokens]
assert positions == sorted(positions), f"unexpected desktop menu order: {positions}"

placement_fn = menu.split("function _resolveSmartCursorPlacement", 1)[1].split("onFocusCleared:", 1)[0]
assert "hasWallpaperHero" in placement_fn
assert "heroH" in placement_fn
assert 'objectName: "desktopContextMenuWallpaperHero"' in menu
assert 'objectName: "desktopContextMenuWallpaperShuffleBtn"' in menu
assert "ClippingRectangle {" in menu

print("PASS: desktop context menus persist until explicit dismissal")
