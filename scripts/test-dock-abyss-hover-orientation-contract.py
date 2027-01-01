#!/usr/bin/env python3
from pathlib import Path
r=Path(__file__).resolve().parents[1]
apps=(r/"modules/dock/DockApps.qml").read_text()
btn=(r/"modules/dock/DockAppButton.qml").read_text()
ctx=(r/"modules/common/widgets/ContextMenu.qml").read_text()
menu=(r/"modules/dock/DockContextMenu.qml").read_text()
abyss=(r/"modules/abyss/content/AbyssDockContent.qml").read_text()
dock=(r/"modules/dock/Dock.qml").read_text()
assert not (r/"modules/settings/DockConfig.qml").exists(), "Retired DockConfig.qml must remain deleted"
editor=(r/"modules/abyss/AbyssEdgeEditor.qml").read_text()
ripple=(r/"modules/common/widgets/RippleButton.qml").read_text()
qmldir=(r/"modules/dock/qmldir").read_text()
assert "signal closeAllContextMenus(var exceptOwner)" in apps
assert "function refreshAxisLayout(): void" in apps
assert "listView.forceLayout()" in apps
assert "root.appListRoot.closeAllContextMenus(root)" in btn
assert "if (exceptOwner !== root)" in btn
assert "property color panelFallbackColor" in ctx
assert "AbyssStyle.surfaceDeep" in menu and "AbyssStyle.accent" in menu
assert "effectiveShowDashboardButton" in abyss
assert dock.count("showDashboardButton") >= 2
for label in (
    "Show Dashboard icon",
    "Show running apps",
    "Show on desktop",
    "Tint app icons",
    "Separate pinned & running",
    "Notification badges",
    "Highlight focused window",
    "Dots for inactive apps",
    "Max window dots",
    "Filter duplicate players",
):
    assert label in editor, f"Missing migrated Dock/Media control in AbyssEdgeEditor.qml: {label}"

dock_col = editor.split("id: dockModuleSettingsCol", 1)[1].split("id: dockModuleSettingsCol" if False else "LayoutPresets", 1)[0] if False else editor.split("id: dockModuleSettingsCol", 1)[1].split("// ── P", 1)[0]
assert 'title: Translation.tr("Pinned apps")' not in editor
assert 'Config.setNestedValue("dock.position"' not in editor
assert "enableDragReorder" not in apps
assert "enableDragReorder" not in editor
assert "effectiveHiddenPinnedApps" in apps
assert "hiddenPinnedIds" in apps
assert "visiblePinnedApps" in apps
assert "function _pinnedEntryMatches(" in apps
assert "const pinnedOrder = new Map()" in apps
assert "if (aPinned && bPinned)" in apps
assert "return aPinned ? -1 : 1" in apps

# Dock hover is now one app-popup interaction. Legacy Dock window-preview
# surfaces and their Settings controls must stay retired.
assert "root.showContextMenu(true)" in btn
assert "hoverPreviewRequested" not in btn
assert "hoverPreviewDismissed" not in btn
assert "Config.options?.dock?.hoverPreview" not in btn
assert "DockPreview {" not in apps
assert "showPreviewPopup" not in apps
assert "dockPreviewPopup" not in apps
assert 'Translation.tr("Window preview")' not in editor
assert 'Translation.tr("Show preview on hover")' not in editor
assert 'Config.setNestedValue("dock.hoverPreview"' not in editor
assert 'Config.setNestedValue("dock.hoverPreviewDelay"' not in editor
assert "DockPreview 1.0" not in qmldir
assert "DockWindowPreview 1.0" not in qmldir
print("dock popup/orientation/dashboard-toggle/editor-settings contract: ok")
