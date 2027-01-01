#!/usr/bin/env python3
"""Contract guard for concise Settings copy and shared base surface color."""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ARCH = (ROOT / "ARCHITECTURE.md").read_text(encoding="utf-8")
INTEGRATIONS = (ROOT / "modules" / "settings" / "IntegrationsConfig.qml").read_text(encoding="utf-8")
NEXUS = (ROOT / "modules" / "settings" / "NexusThemeSettings.qml").read_text(encoding="utf-8")
SERVICES = (ROOT / "modules" / "settings" / "ServicesConfig.qml").read_text(encoding="utf-8")
OVERLAY = (ROOT / "modules" / "settings" / "SettingsOverlay.qml").read_text(encoding="utf-8")
FOCUS = (ROOT / "modules" / "settings" / "SettingsFocus.qml").read_text(encoding="utf-8")
MODULES = (ROOT / "modules" / "settings" / "ModulesConfig.qml").read_text(encoding="utf-8")
WINDOW = (ROOT / "settings.qml").read_text(encoding="utf-8")
SCREEN_EDGE = (ROOT / "modules" / "screenCorners" / "ScreenEdges.qml").read_text(encoding="utf-8")
BAR = (ROOT / "modules" / "bar" / "BarContent.qml").read_text(encoding="utf-8")

assert "Settings copy stays terse." in ARCH
assert "only a few words or one short clause" in ARCH
assert "paragraph-length explanation" in ARCH

# Alis-Intergration tests its owned vault labels/help and native field behavior. Core
# must retain the disabled-by-default wrapper instead of a duplicate editor.
assert 'active: AlisIntergration.nexusEnabled' in NEXUS
assert 'source: AlisIntergration.settingsSource("nexus")' in NEXUS

def _container_head(text: str, container_id: str) -> str:
    start = text.index(f"id: {container_id}")
    clip_pos = text.find("clip: true", start)
    end = (clip_pos + len("clip: true")) if clip_pos != -1 and clip_pos - start < 600 else (start + 320)
    return text[start:end]


overlay_content = _container_head(OVERLAY, "overlayContentContainer")
assert 'color: "transparent"' in overlay_content
assert "Appearance.colors.colLayer0" not in overlay_content
assert "colSurfaceContainerLow" not in overlay_content

assert 'color: "transparent"' in WINDOW
window_surface_start = WINDOW.index("id: windowBaseSurface")
window_surface_end = WINDOW.index("Shortcut {", window_surface_start)
window_surface = WINDOW[window_surface_start:window_surface_end]
assert 'color: root.uiReady ? Appearance.colors.colLayer0 : "transparent"' in window_surface

window_content = _container_head(WINDOW, "contentContainer")
assert 'color: "transparent"' in window_content
assert "Appearance.colors.colLayer0" not in window_content
assert "colSurfaceContainerLow" not in window_content

# Source-of-truth comparison: physical Screen Edge and normal ii Bar use the
# same Material base token that Settings now uses.
assert ": Appearance.colors.colLayer0" in SCREEN_EDGE
assert "return Appearance.colors.colLayer0" in BAR

# The connected surface owns colLayer0 exactly once; inner content must not
# repaint it because colLayer0 may carry global transparency.
overlay_surface_start = OVERLAY.index("id: settingsCard")
overlay_surface_end = OVERLAY.index("anchors.horizontalCenter", overlay_surface_start)
overlay_surface = OVERLAY[overlay_surface_start:overlay_surface_end]
assert "readonly property color surfaceFillColor: Appearance.colors.colLayer0" in overlay_surface
assert "panelBgOpacity" not in overlay_surface
assert "CF.ColorUtils.applyAlpha(" not in overlay_surface

focus_surface_start = FOCUS.index("id: card")
focus_surface_end = FOCUS.index("anchors.horizontalCenter", focus_surface_start)
focus_surface = FOCUS[focus_surface_start:focus_surface_end]
assert "readonly property color surfaceFillColor: Appearance.colors.colLayer0" in focus_surface
assert "CF.ColorUtils.applyAlpha(" not in focus_surface

assert 'Translation.tr("Panel background opacity (%)")' not in MODULES
assert "Settings base surface has one owner." in ARCH

# Standalone Settings must handle Config already being ready before
# Connections.onReadyChanged can observe the transition, just like shell.qml.
assert "if (Config.ready) {" in WINDOW
assert "Qt.callLater(() => ThemeService.applyCurrentTheme())" in WINDOW


# Overlay dimming must never tint the physical Screen Edge or the connected
# colLayer0 body. Both presentation modes share the same curved workspace mask.
SCRIM = (ROOT / "modules" / "settings" / "SettingsWorkspaceScrim.qml").read_text(encoding="utf-8")
for host, card_id in ((OVERLAY, "settingsCard"), (FOCUS, "card")):
    assert "SettingsWorkspaceScrim {" in host
    assert 'outputName: String(settingsPanel.screen?.name ?? "")' in host
    assert f"cardRect: Qt.rect({card_id}.x, {card_id}.y," in host
    assert f"cardRadius: {card_id}.radius" in host
    assert "Appearance.colors.colScrim" not in host
assert "ShapePath {" in SCRIM
assert "PerimeterTokens.frameRadius" in SCRIM
assert "Appearance.sizes.verticalBarWidth" in SCRIM
assert "Appearance.sizes.barHeight" in SCRIM
assert "layer.effect: OpacityMask {" in SCRIM
assert "invert: true" in SCRIM
assert "bottomLeftRadius: 0" in SCRIM and "bottomRightRadius: 0" in SCRIM
assert "fillColor: Appearance.colors.colScrim" in SCRIM

# SET-R03: sidebar & edgebars help stays short in both source and English catalog.
SIDEBARS = (ROOT / "modules" / "settings" / "SidebarsConfig.qml").read_text(encoding="utf-8")
EDGEBARS = (ROOT / "modules" / "settings" / "EdgebarsConfig.qml").read_text(encoding="utf-8")
EN_US = json.loads((ROOT / "translations" / "en_US.json").read_text(encoding="utf-8"))
assert "Why this is cool:" not in SIDEBARS
assert "Why this is cool:" not in EDGEBARS
for src_txt, hint in (
    (SIDEBARS, "Left and right sidebar layout, widgets, default tab, and sliders."),
    (EDGEBARS, "Left & right edgebars, screen edge modules and corner triggers."),
):
    assert hint in src_txt, hint
    assert EN_US.get(hint) == hint, hint


# SET-R03 continued: standalone/Overlay Settings copy has concise, translated
# labels. This contract checks the rendered lookup string, not a comment or a
# loose substring; controls, handlers and config keys remain separately owned.
SHARED_SETTINGS_HELP = {
    "ModulesConfig.qml": (
        "Manage modules, terminals and interface behavior.",
        "Overlay opens Settings above the shell for live previews.",
        "Overlay replaces the separate Settings window. Restart required.",
        "Blur wallpaper behind Settings; 0 disables the effect.",
    ),
    "AdvancedConfig.qml": (
        "Color-generation controls and runtime diagnostics.",
        "Generate Neovim/LazyVim theme at ~/.config/nvim/lua/plugins/neovim.lua.",
        "Manage ~/.config/cava/config; internal visualizers stay independent.",
        "On hybrid laptops, GPU polling can wake the dGPU; disabling pins Qt to iGPU after restart.",
    ),
    "SidebarsConfig.qml": (
        "Left and right sidebar layout, widgets, default tab, and sliders.",
    ),
    "EdgebarsConfig.qml": (
        "Left & right edgebars, screen edge modules and corner triggers.",
    ),
    "BackgroundConfig.qml": (
        "Choose wallpaper reveal direction.",
        "Wallpaper source, rotation, motion and effects.",
        "Blur video/GIF wallpapers; may increase GPU load.",
        "Regenerate theme colors on shuffle",
        "Derive theme colors from backdrop",
    ),
}
for page, hints in SHARED_SETTINGS_HELP.items():
    source = (ROOT / "modules" / "settings" / page).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (page, hint)
        assert EN_US.get(hint) == hint, (page, hint)


# Explicit privacy/tooling caveats survive the concise-copy rework.
AI_AND_INTEGRATION_HELP = {
    "modules/settings/AiConfig.qml": (
        "Choose a provider and opt in to voice or privacy-sensitive features.",
        "Choose local, free online or connected models; availability is discovered automatically.",
        "Models and API protocol are discovered from the selected provider.",
        "Add a custom endpoint only if the provider is unsupported.",
        "OpenAI-compatible: OpenAI, Mistral, Ollama, OpenRouter, vLLM.",
        "Local only: use on-device models (Ollama, LM Studio).",
    ),
    "modules/settings/GeneralConfigCore.qml": (
        "Audio, battery, time, window behavior and lock screen security.",
    ),
    "modules/settings/BackgroundConfig.qml": (
        "Change the backdrop wallpaper (used for overview/blur)",
    ),
}
for path, hints in AI_AND_INTEGRATION_HELP.items():
    source = (ROOT / path).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (path, hint)
        assert EN_US.get(hint) == hint, (path, hint)

# Never simplify away the API-key storage disclosure to chase word counts.
for path in ("modules/settings/AiConfig.qml",):
    source = (ROOT / path).read_text(encoding="utf-8")
    assert "process environment" in source, path
    assert "commands or config files" in source, path


# SET-R03: additional core Settings groups preserve semantics when copy is brief:
# Niri's 15-second revert, manual notification counters, owned/external
# autostarts, compositor scope and reduced-motion/theme caveats.
RUNTIME_SETTINGS_HELP = {
    "ServicesConfig.qml": (
        "Idle, weather, search and update services.",
        "Run setup in a terminal for full output; off updates silently with bar status.",
        "Turn off display after this many seconds of inactivity (0 = never)",
        "Check for shell updates and notify on the bar.",
        "Show warning color when available updates exceed this number",
    ),
    "InterfaceConfig.qml": (
        "Panels, notifications and window switcher.",
        "Sync badges with live popup count, including externally cleared alerts; off uses manual count.",
        "Hover bottom-right for history; assigned compositor hot corners take priority.",
        "Mark history read and retract matching toasts (shared read flag).",
        "No timezones yet; add or reorder regional suggestions.",
        "Silence daily popups; notifications remain in history.",
        "On-screen display (OSD)",
        "Media OSD",
    ),
    "AutostartConfig.qml": (
        "Manage startup apps and commands written to niri.",
        "Niri launches these at login; they keep running after shell restarts.",
        "App autostart works only while niri is the active compositor.",
        "Toggle niri login apps. External entries must be edited in the startup file below.",
        "Niri shell commands support pipes, environment variables and &&.",
    ),
    "NiriConfig.qml": (
        "Tune displays, input, layout and rules; unconfirmed display previews revert.",
        "Displays & Monitors",
        "Windows & Tiling",
        "Display previews revert after 15 seconds unless confirmed.",
        "Fallback output for single-screen surfaces.",
        "Choose an app preset or custom command.",
        "Rounding applied to window corners (0 = square)",
        "1.0 is normal speed. Higher values make every animation slower.",
    ),
    "ThemesConfig.qml": (
        "Material colors, typography, motion and custom theme editor.",
        "Use complementary shell colors; external apps retain their colors.",
    ),
    "BarConfig.qml": (
        "Shared shadow for Edge, popups, Dock, Sidebar and Dashboard; hidden in fullscreen/lock.",
        "Horizontal and vertical module layouts are separate; visibility is shared.",
    ),
}
for page, hints in RUNTIME_SETTINGS_HELP.items():
    source = (ROOT / "modules" / "settings" / page).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (page, hint)
        assert EN_US.get(hint) == hint, (page, hint)


# Preserve explanatory safety/behavior constraints while shortening copy:
# capture never remembers recording mode, image bounds require no AI,
# H.264 preserves source recordings and failures remain visible.
TOOLS_WIDGET_HELP = {
    "ToolsConfig.qml": (
        "Capture, selection and overlay settings by tool.",
        "Screen Snipping, OCR & Lens",
        "Upload compression",
        "Compress recordings for upload",
        "Compressed filename format",
        "Clips already under target are skipped. A safety margin is applied automatically.",
        "Two-pass H.264 makes a smaller copy; original stays intact. Higher CPU load.",
        "Creates a separate compressed copy after recording",
        "Use {name} for the original filename and date tokens. Defaults to {name}.compressed.",
    ),
    "QuickConfig.qml": (
        "Choose separate capture folders; detailed paths in Tools.",
        "Wallpaper accent saturation: 100% default; higher is more vivid.",
        "Load grid on demand; full selector remains available.",
        "Show reload notices; errors always appear.",
    ),
    "MonitorVisibilityConfig.qml": (
        "Primary monitor sets the fallback output; display controls are in Compositor.",
    ),
}
for page, hints in TOOLS_WIDGET_HELP.items():
    source = (ROOT / "modules" / "settings" / page).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (page, hint)
        assert EN_US.get(hint) == hint, (page, hint)

tools_src = (ROOT / "modules" / "settings" / "ToolsConfig.qml").read_text(encoding="utf-8")
assert "On-screen display (OSD)" not in tools_src, "OSD moved out of ToolsConfig"
abyss_style_src = (ROOT / "modules" / "abyss" / "settings" / "AbyssStyleSettings.qml").read_text(encoding="utf-8")
assert 'title: "Popups & OSD"' not in abyss_style_src and "id: popupsCard" not in abyss_style_src, (
    "Popups & OSD removed from Notifications & Popups Settings (configured in Edit Desktop mode)"
)
modules_cfg_src = (ROOT / "modules" / "settings" / "ModulesConfig.qml").read_text(encoding="utf-8")
assert 'title: Translation.tr("Panel Style")' not in modules_cfg_src and "id: panelStyleCard" not in modules_cfg_src, (
    "Panel Style card removed from ModulesConfig.qml (Abyss is the sole style)"
)


# Optional plugin wrappers retain loader/retry behavior while help is localized.
OPTIONAL_SETTINGS_HELP = {
    "CompanionConfig.qml": ("Companion unavailable. Run ./setup update, then Recheck Companion.", "Recheck Companion",),
    "NexusThemeSettings.qml": ("Install Alis-Intergration; enable this integration in Settings → Integrations.",),
    "NexusTodoSettings.qml": ("Install Alis-Intergration; enable Nexus in Settings → Integrations.",),
    "ThinkfanSettings.qml": ("Install Alis-Intergration; enable Thinkfan in Settings → Integrations.",),
}
for page, hints in OPTIONAL_SETTINGS_HELP.items():
    source = (ROOT / "modules" / "settings" / page).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (page, hint)
        assert EN_US.get(hint) == hint, (page, hint)
companion_source = (ROOT / "modules/settings/CompanionConfig.qml").read_text(encoding="utf-8")
assert "active: AlisCompanion.available" in companion_source
assert "AlisCompanion.settingsSource" in companion_source
assert "onClicked: AlisCompanion.refresh()" in companion_source
for name, dynamic_source in (
    ("ThinkfanSettings.qml", 'AlisIntergration.settingsSource("thinkfan")'),
    ("NexusThemeSettings.qml", 'AlisIntergration.settingsSource("nexus")'),
    ("NexusTodoSettings.qml", 'AlisIntergration.settingsSource("nexusTodo")'),
):
    source = (ROOT / "modules/settings" / name).read_text(encoding="utf-8")
    assert dynamic_source in source, name


# Shared Themes/Effects must retain concise and safe help.
OTHER_SETTINGS_HELP = {
    "EffectsConfig.qml": ("Set rendering policy, then adjust specific effects.",),
    "CustomThemeEditor.qml": ("Light mode is experimental; start with a light preset (Angel Light, Latte or Sakura).", "Changes preview live; adjust individual colors as needed.",),
    "ShellLayoutConfig.qml": ("Arrange persistent surfaces here or on the desktop; both use live layout.",),
}
for page, hints in OTHER_SETTINGS_HELP.items():
    source = (ROOT / "modules" / "settings" / page).read_text(encoding="utf-8")
    for hint in hints:
        assert f"Translation.tr({json.dumps(hint, ensure_ascii=False)})" in source, (page, hint)
        assert EN_US.get(hint) == hint, (page, hint)

# Anti-stretch / iRiS single-column plate contract: SettingsGroup defaults to Layout.fillHeight: false,
# standardBentoHeight is retired, and adapted pages never inject bentoColumn, standardBentoHeight,
# _equalizedTargetHeight, or Item { Layout.fillHeight: true } spacers.
import re
SETTINGS_GROUP = (ROOT / "modules" / "common" / "widgets" / "SettingsGroup.qml").read_text(encoding="utf-8")
assert "Layout.fillHeight: false" in SETTINGS_GROUP, "SettingsGroup.qml must default to Layout.fillHeight: false"

PRESET_SRC = (ROOT / "modules" / "common" / "widgets" / "SettingsMaterialPreset.qml").read_text(encoding="utf-8")
assert "readonly property real standardBentoHeight: 0" in PRESET_SRC, "standardBentoHeight clamp must be retired"

SPACER_RE = re.compile(r"\bItem\s*\{\s*Layout\.fillHeight\s*:\s*true\s*\}")
for rel_page in (
    "modules/settings/EdgebarsConfig.qml",
    "modules/settings/SidebarsConfig.qml",
    "modules/settings/OverviewConfig.qml",
    "modules/settings/ModulesConfig.qml",
    "modules/settings/AbyssConfig.qml",
    "modules/abyss/settings/AbyssStyleSettings.qml",
    "modules/settings/InterfaceConfig.qml",
    "modules/settings/BackgroundConfig.qml",
    "modules/settings/EffectsConfig.qml",
    "modules/settings/AdvancedConfig.qml",
    "modules/settings/NiriConfig.qml",
    "modules/settings/MonitorVisibilityConfig.qml",
    "modules/settings/GeneralConfig.qml",
    "modules/settings/GeneralConfigCore.qml",
    "modules/settings/ServicesConfig.qml",
    "modules/settings/IntegrationsConfig.qml",
    "modules/settings/DefaultAppsConfig.qml",
    "modules/settings/AutostartConfig.qml",
    "modules/settings/ToolsConfig.qml",
    "modules/settings/AboutConfig.qml",
    "modules/settings/AudioConfig.qml",
    "modules/settings/BluetoothConfig.qml",
):
    page_src = (ROOT / rel_page).read_text(encoding="utf-8")
    assert "_equalizedTargetHeight" not in page_src, f"{rel_page} must not use _equalizedTargetHeight stretch hack"
    assert "bentoColumn:" not in page_src, f"{rel_page} must use iRiS single-column plates without bentoColumn"
    assert "standardBentoHeight" not in page_src, f"{rel_page} must not clamp height via standardBentoHeight"
    assert not SPACER_RE.search(page_src), f"{rel_page} must not inject Item {{ Layout.fillHeight: true }} stretch spacers"

assert not (ROOT / "modules" / "settings" / "DockConfig.qml").exists(), "Retired DockConfig.qml must remain deleted"
edge_editor_src = (ROOT / "modules" / "abyss" / "AbyssEdgeEditor.qml").read_text(encoding="utf-8")
for dock_label in ("Filter duplicate players", "Show running apps", "Highlight focused window", "Dots for inactive apps"):
    assert f"Translation.tr({json.dumps(dock_label, ensure_ascii=False)})" in edge_editor_src, dock_label
    assert EN_US.get(dock_label) == dock_label, dock_label

for osd_key in ("Keyboard OSD popup", "Caps Lock OSD", "Num Lock OSD", "Layout switch OSD"):
    assert f"Translation.tr({json.dumps(osd_key, ensure_ascii=False)})" not in abyss_style_src, osd_key

interface_src = (ROOT / "modules" / "settings" / "InterfaceConfig.qml").read_text(encoding="utf-8")
for notif_key in ("Notification center", "Notification chime"):
    assert f"Translation.tr({json.dumps(notif_key, ensure_ascii=False)})" in interface_src, notif_key
    assert EN_US.get(notif_key) == notif_key, notif_key
assert "sidebar.collapseEmptyNotifications" not in interface_src, "Retired collapseEmptyNotifications should stay removed"

for new_page, concise_keys in (
    ("AboutConfig.qml", ("Alis Desktop Shell", "System & Session", "Quick Links")),
    ("AudioConfig.qml", ("Output", "Input", "App Volume Mixer", "Volume Protection & Event Sounds")),
    ("BluetoothConfig.qml", ("Bluetooth Adapter", "Paired Devices", "Available Devices")),
):
    src = (ROOT / "modules" / "settings" / new_page).read_text(encoding="utf-8")
    for k in concise_keys:
        assert f"Translation.tr({json.dumps(k, ensure_ascii=False)})" in src, (new_page, k)
        assert EN_US.get(k) == k, (new_page, k)

print("Settings concise-copy/shared-surface contract: PASS")
