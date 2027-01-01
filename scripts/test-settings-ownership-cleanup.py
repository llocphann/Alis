#!/usr/bin/env python3
"""Canonical ownership for Settings controls: one user-facing owner per option."""
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def read(p): return (ROOT/p).read_text(encoding="utf-8")
quick=read("modules/settings/QuickConfig.qml")
themes=read("modules/settings/ThemesConfig.qml")
wallpaper=read("modules/settings/BackgroundConfig.qml")
advanced=read("modules/settings/AdvancedConfig.qml")
interface=read("modules/settings/InterfaceConfig.qml")
modules=read("modules/settings/ModulesConfig.qml")
system=read("modules/settings/GeneralConfigCore.qml")
niri=read("modules/settings/NiriConfig.qml")
widget_toolbar=read("modules/background/widgets/DesktopWidgetEditToolbar.qml")
data=read("modules/settings/SettingsPageRegistryData.qml")

for token in (
    'Config.setNestedValue("appearance.palette.type"',
    'Config.setNestedValue("background.multiMonitor.enable"',
    'Config.setNestedValue("appearance.wallpaperTheming.useBackdropForColors"',
    'Config.setNestedValue("closeConfirm.enabled"',
):
    assert token not in quick, token

assert 'Config.setNestedValue("appearance.palette.type"' in themes
assert 'Config.setNestedValue("background.multiMonitor.enable"' in wallpaper
assert 'Config.setNestedValue("appearance.wallpaperTheming.useBackdropForColors"' in wallpaper
assert 'Config.setNestedValue("closeConfirm.enabled"' in system

for token in (
    "background.widgets.powerSaving",
    "background.widgets.adaptColorsToWallpaperPosition",
):
    assert token not in wallpaper, f"{token} must not remain in BackgroundConfig.qml"
    assert token not in niri, f"{token} must not remain in NiriConfig.qml"
    assert token in widget_toolbar, f"{token} must live in DesktopWidgetEditToolbar.qml"

for token in (
    'Config.setNestedValue("appearance.wallpaperTheming.enableTerminal"',
    'Config.setNestedValue("appearance.wallpaperTheming.terminalColorAdjustments.harmony"',
):
    assert token not in advanced, token
    assert token in themes, token

assert 'Config.setNestedValue("enabledPanels"' not in interface
assert 'Config.setNestedValue("enabledPanels"' in modules
assert "SettingsPageRegistry.navigateToKey(" not in interface

abyss_style=read("modules/abyss/settings/AbyssStyleSettings.qml")
abyss_edge_editor=read("modules/abyss/AbyssEdgeEditor.qml")
assert 'Config.setNestedValue("altSwitcher.useMostRecentFirst"' in niri
assert "cavaSpectrumCard" not in advanced
assert "appearance.wallpaperTheming.enableCava" in advanced
for token in (
    "appearance.cava.sensitivity",
    "appearance.cava.framerate",
    "appearance.cava.stereo",
):
    assert token not in abyss_style, f"{token} must not remain in AbyssStyleSettings.qml"
    assert token not in advanced, f"{token} must not remain in AdvancedConfig.qml"

assert 'Config.setNestedValue("appearance.cava.sensitivity"' in abyss_edge_editor
assert 'Config.setNestedValue("appearance.cava.framerate"' in abyss_edge_editor
assert 'Config.setNestedValue("appearance.cava.stereo"' in abyss_edge_editor
assert 'root.effectiveModuleSetting("cava", "stereo"' in abyss_edge_editor
assert 'root.setModuleSetting("cava", "stereo"' in abyss_edge_editor
assert "Config.options?.appearance?.cava?.[key]" in abyss_edge_editor

palette_search='''pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Color Themes"),
            label: Translation.tr("Palette type")'''
assert palette_search in data
print("PASS: duplicate Settings controls have one canonical owner")
