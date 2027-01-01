#!/usr/bin/env python3
"""Silent runtime regression test for:
1. Workstream 1: Systematic Light Theme WCAG contrast across Appearance, AbyssStyle, AdaptedMaterialScheme, NotificationAppIcon, EqualizerPanel (and Dark Mode preservation).
2. Workstream 3: Smooth Fullscreen Mode transitions (AbyssPerimeter/AbyssBar slide + GameMode auto-fullscreen animation preservation + Niri window-resize smooth-expand shader).
3. Workstream 4a/4b/4c/4d: Edit Desktop Widget Settings header stability, Island exit while recording, Widget Options tonal cards, and Pyramid Popup Wi-Fi + SysTray hover close ordering.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ALIS_ROOT = Path(__file__).resolve().parents[1]


def test_source_and_niri_contracts() -> None:
    # Workstream 1: EqualizerPanel, ToolsView, Workspaces, NotificationAppIcon, DesktopWidgetEditToolbar Light-Mode contracts
    eq_txt = (ALIS_ROOT / "modules/mediaControls/EqualizerPanel.qml").read_text(encoding="utf-8")
    assert 'Appearance.m3colors.darkmode ? "#ffffff" : Appearance.colors.colOnLayer1' in eq_txt, (
        "EqualizerPanel must adapt core lightning stroke in Light Mode"
    )
    tv_txt = (ALIS_ROOT / "modules/sidebarLeft/ToolsView.qml").read_text(encoding="utf-8")
    assert "_useSolidActivePill" in tv_txt and "ColorUtils.ensureReadable(" in tv_txt and "Appearance.colors.colOnPrimary" in tv_txt, (
        "ToolsView PowerProfileButton must enforce readable solid active pill in Light Mode"
    )
    ws_txt = (ALIS_ROOT / "modules/bar/Workspaces.qml").read_text(encoding="utf-8")
    assert "Appearance.m3colors.m3primary" not in ws_txt, (
        "Workspaces.qml must use Appearance.colors.colPrimary instead of unclamped m3primary"
    )
    nai_txt = (ALIS_ROOT / "modules/common/widgets/NotificationAppIcon.qml").read_text(encoding="utf-8")
    assert "source: parent.isSymbolic ? appIconImage : null" in nai_txt, (
        "NotificationAppIcon ColorOverlay must stay lazy when icon is not symbolic"
    )
    assert "source: parent.isSymbolic ? smallAppIconImage : null" in nai_txt, (
        "NotificationAppIcon must tint -symbolic icons in notifImageAppIconLoader too"
    )
    assert "color: isUrgent ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer1" in nai_txt, (
        "NotificationAppIcon non-urgent MaterialSymbol on transparent circle must use colOnLayer1 (not colOnSecondaryContainer)"
    )
    app_txt = (ALIS_ROOT / "modules/common/Appearance.qml").read_text(encoding="utf-8")
    assert "readonly property color _lightContrastSurface:" in app_txt, (
        "Appearance.qml must compute darkest opaque Light Mode tier via _lightContrastSurface"
    )

    # Workstream 3: Niri window-resize smooth-expand shader + synchronized window-movement spring validate cleanly with `niri validate`
    anim_kdl = (ALIS_ROOT / "defaults/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
    assert "alis:window-resize=smooth-expand" in anim_kdl, "60-animations.kdl missing smooth-expand window-resize shader"
    assert "vec4 resize_color" in anim_kdl, "60-animations.kdl missing resize_color GLSL entry"
    mv_m = re.search(r"window-movement\s*\{([^}]*)\}", anim_kdl)
    rs_m = re.search(r"window-resize\s*\{([\s\S]*?)custom-shader", anim_kdl)
    assert mv_m and "spring damping-ratio=1.0 stiffness=300 epsilon=0.0001" in mv_m.group(1), (
        "60-animations.kdl window-movement must match 4-edge fullscreen spring (stiffness=300, damping=1.0)"
    )
    assert rs_m and "spring damping-ratio=1.0 stiffness=300 epsilon=0.0001" in rs_m.group(1), (
        "60-animations.kdl window-resize must match 4-edge fullscreen spring (stiffness=300, damping=1.0)"
    )
    assert "if (p >= 0.32)" in anim_kdl and "smoothstep(0.0, 0.32, p)" in anim_kdl, (
        "60-animations.kdl resize_color must use 0.32 cross-blend window"
    )
    if shutil.which("niri"):
        res = subprocess.run(
            ["niri", "validate", "-c", str(ALIS_ROOT / "defaults/niri/config.kdl")],
            capture_output=True,
            text=True,
        )
        assert res.returncode == 0, f"niri validate failed:\n{res.stdout}\n{res.stderr}"

    # Workstream 3: NiriService immediate fullscreen transition flush + GameMode animation preservation
    niri_svc_txt = (ALIS_ROOT / "services/NiriService.qml").read_text(encoding="utf-8")
    assert "function _flushWindowsUpdateNow()" in niri_svc_txt
    assert "function _fullscreenCoverageSignature(" in niri_svc_txt
    assert "if (prevCoverage !== nextCoverage)" in niri_svc_txt and "root._flushWindowsUpdateNow()" in niri_svc_txt
    gm_txt = (ALIS_ROOT / "services/GameMode.qml").read_text(encoding="utf-8")
    assert gm_txt.count("const shouldEnable = !root._manualActive") >= 2, (
        "GameMode startup and debounce Niri animation sync must scope to _manualActive (never auto-fullscreen)"
    )

    # Workstream 3: AbyssPerimeter & AbyssBar fullscreen slide hooks, layer retention & Niri reservation stability
    perim_txt = (ALIS_ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    assert "(CompositorService.isNiri || !GameMode.hasFullscreenOnOutput(outputName))" in perim_txt, (
        "AbyssPerimeter Reservation must remain mapped on Niri across fullscreen so unfullscreen does not snap without animation"
    )
    assert "property real fullscreenRevealProgress:" in perim_txt
    assert "readonly property bool fullscreenChromeSliding:" in perim_txt
    assert "(CompositorService.isNiri && window.chromePresented)" in perim_txt, (
        "AbyssPerimeter WlrLayershell.layer must keep Top layer during window.chromePresented so Niri fullscreen windows do not occlude the slide-out animation on frame 0"
    )
    assert "(window.fullscreenCovered && window.chromePresented)" in perim_txt, (
        "AbyssPerimeter fullscreenCovered layer check must track window.chromePresented"
    )
    bar_txt = (ALIS_ROOT / "modules/abyss/bar/AbyssBar.qml").read_text(encoding="utf-8")
    assert "property real fullscreenRevealProgress:" in bar_txt

    # Workstream 1 Round 2: HourglassVisual, Translator, CustomThemeEditor, WidgetManagerPanel Light-Mode contracts
    hg_txt = (ALIS_ROOT / "modules/sidebarRight/pomodoro/HourglassVisual.qml").read_text(encoding="utf-8")
    assert "Qt.rgba(1, 1, 1, 0.52)" not in hg_txt and "Qt.alpha(root.frameColor, 0.34)" in hg_txt, (
        "HourglassVisual must not paint translucent white glass sheen in Light Mode"
    )
    tr_txt = (ALIS_ROOT / "modules/sidebarLeft/Translator.qml").read_text(encoding="utf-8")
    assert "Qt.alpha(AbyssStyle.textColorMuted, 0.45)" not in tr_txt, (
        "Translator.qml must not double-dim AbyssStyle.textColorMuted at 0.45 in Light Mode"
    )
    cte_txt = (ALIS_ROOT / "modules/settings/CustomThemeEditor.qml").read_text(encoding="utf-8")
    assert "color: Appearance.m3colors.m3error" not in cte_txt, (
        "CustomThemeEditor warning icon must use Appearance.colors.colError"
    )
    assert "color: Appearance.m3colors.m3onPrimary" not in cte_txt, (
        "CustomThemeEditor miniUiPreview must use contrast-clamped Appearance.colors tokens"
    )

    # Workstream 4a: Widget Settings header stability, lazy expanded bodies & zero double-load/scroll-jump
    bg_txt = (ALIS_ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    assert "compactEmbeddedHeader: GlobalStates.desktopEditMode" in bg_txt, (
        "Background.qml must pass compactEmbeddedHeader in widgetManagerPanel.setSource"
    )
    assert "!widgetManagerPanel.item && widgetManagerPanel.status !== Loader.Loading" in bg_txt, (
        "Background.qml must guard widgetManagerPanel.setSource against Loader.Loading double-load"
    )
    assert "_editToolbarExitHold" in bg_txt and "_widgetManagerExitHold" in bg_txt, (
        "Background.qml must stagger post-exit unload of editToolbarLoader and widgetManagerPanel to avoid exit freeze"
    )
    assert "_editorExitHold" in perim_txt and "editorPostExitUnloadTimer" in perim_txt, (
        "AbyssPerimeter.qml must stagger post-exit unload of editorLoader to avoid exit freeze while recording"
    )
    wmp_txt = (ALIS_ROOT / "modules/background/widgets/WidgetManagerPanel.qml").read_text(encoding="utf-8")
    assert "!root.focusedInspectorMode" in wmp_txt, (
        "WidgetManagerPanel must disable accordion height animation in focusedInspectorMode"
    )
    assert 'objectName: "widgetCardExpandLoader_" + card._layoutKey' in wmp_txt and "active: card._expanded" in wmp_txt, (
        "WidgetManagerPanel must lazily load DesktopWidgetSettingsBody only for expanded WidgetCard"
    )
    assert "function _snapScrollToTop()" in wmp_txt and "_scrollView._clampingScroll = true" in wmp_txt and "_scrollView.scrollTargetY = 0" in wmp_txt, (
        "WidgetManagerPanel must snap _scrollView immediately via _clampingScroll and reset scrollTargetY when switching effectiveLayoutKey"
    )
    assert "!bgRoot._hasSelectedWidgetOnOutput" in bg_txt, (
        "Background.qml must load widgetManagerPanel synchronously when a widget is already selected on output"
    )
    assert "ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.4" not in wmp_txt and "ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.5" not in wmp_txt, (
        "WidgetManagerPanel must use Appearance.colors.colSubtext/colOnLayer1Inactive instead of low-alpha colOnLayer1"
    )

    # Workstream 4b: Island exit snap while recording (must preserve declarative autoHideProgress binding)
    assert "property bool _exitingEditSnap:" in bar_txt, "AbyssBar missing _exitingEditSnap guard"
    assert "property bool _suppressAutoHideSnap:" in bar_txt and "property bool _wasEditingForAutoHide:" in bar_txt, (
        "AbyssBar must suppress transient autoHideSlideAnim start on edit exit regardless of signal order"
    )
    assert "function snapAutoHideFromEditExit()" in bar_txt and "autoHideSlideAnim.complete()" in bar_txt, (
        "AbyssBar must snap in-flight autoHideSlideAnim via complete() on Edit Desktop exit"
    )
    assert "hasAlwaysVisible" in perim_txt, "AbyssPerimeter missing hasAlwaysVisible island guard"
    edge_ed_txt = (ALIS_ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    assert "visible: root.visible && root.filteredGalleryEntries.length === 0" in edge_ed_txt, (
        "AbyssEdgeEditor must not flash 'No modules match' overlay during exit slide when root.visible becomes false"
    )

    # Workstream 4c: DesktopWidgetEditToolbar must NOT pass integer 1/2 to tonalStep or raw m3error
    dwt_txt = (ALIS_ROOT / "modules/background/widgets/DesktopWidgetEditToolbar.qml").read_text(encoding="utf-8")
    assert not re.search(r"tonalStep\([^,]+,\s*[12]\s*\)", dwt_txt), (
        "DesktopWidgetEditToolbar still passes integer 1 or 2 to tonalStep (washes out to #FFFFFF)"
    )
    assert "Appearance.m3colors.m3error" not in dwt_txt, (
        "DesktopWidgetEditToolbar must use Light-Mode-clamped Appearance.colors.colError"
    )

    # Workstream 4d & 2a: SysTrayItem / SysTrayMenu / AbyssPerimeter Pyramid hover FIFO & custom popup focus wiring
    sti_txt = (ALIS_ROOT / "modules/bar/SysTrayItem.qml").read_text(encoding="utf-8")
    stm_txt = (ALIS_ROOT / "modules/bar/SysTrayMenu.qml").read_text(encoding="utf-8")
    assert "property bool openedByHover:" in sti_txt and "openedByHover: root.openedByHover" in sti_txt
    assert "_openingOwnMenu" in sti_txt and "menu.item.open()" in sti_txt, (
        "SysTrayItem must guard closeAllTrayMenus with _openingOwnMenu and reuse active menu via menu.item.open()"
    )
    assert "readonly property bool _fifoAutoCloseManaged: !root._interactiveHold" in stm_txt
    assert "fifoAutoClosable: root._fifoAutoCloseManaged" in stm_txt
    assert "customPopupEditorFocused" in stm_txt and "connectedPopup._sharedEdgeSessionHeld" in stm_txt
    assert "readonly property bool _edgeSessionHeld:" in stm_txt, (
        "SysTrayMenu must track immediate _edgeSessionHeld without waiting for deferred _sharedHoldEligible"
    )
    assert "requestHoverSurfaceClose" in stm_txt and "connectedPopup._isFloatingIslandPopup ? 600" in stm_txt
    st_txt = (ALIS_ROOT / "modules/bar/SysTray.qml").read_text(encoding="utf-8")
    assert "fifoAutoClosable: root.trayOverflowOpen && root.activeMenu === null" in st_txt and "requestHoverSurfaceClose" in st_txt, (
        "SysTray overflowPopup must participate in Pyramid FIFO auto-close"
    )
    assert "(hostedPopup?.fifoAutoClosable ?? false)" in perim_txt, (
        "AbyssPerimeter styledPopupHost.open must keep fifoAutoClosable hover popups open through _lingerVisible retract"
    )
    print("LIGHT_FULLSCREEN_POLISH_CONTRACTS_PASS")


def test_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-light-polish-rt-") as tmp:
        priv = Path(tmp)
        shell = priv / "shell"
        shell.mkdir()
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (shell / entry).symlink_to(ALIS_ROOT / entry)

        cfg_dir = priv / "config/alis"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((ALIS_ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        (cfg_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        (shell / "shell.qml").write_text(
            r'''//@ pragma ShellId alis-light-fullscreen-polish-test
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.models
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import qs.modules.bar
import "modules/abyss/looks/AbyssLayout.js" as Layout
import qs.modules.background.widgets

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int checks: 0

    AdaptedMaterialScheme {
        id: adaptedBright
        color: "#F5F7FA"
    }
    AdaptedMaterialScheme {
        id: adaptedCyan
        color: "#7CE0D8"
    }
    AdaptedMaterialScheme {
        id: adaptedDark
        color: "#12161E"
    }

    Window {
        id: win
        visible: true
        width: 800
        height: 600
        color: "#12161e"

        NotificationAppIcon {
            id: symNotifIcon
            appIcon: "alarm-symbolic"
            summary: "Timer finished"
        }

        NotificationAppIcon {
            id: fallbackNotifIcon
            appIcon: ""
            summary: "Software Update"
        }

        QtObject {
            id: mockWindowCtx
            property string screenName: "TEST-1"
            property real width: 1280
            property real height: 720
        }
        QtObject {
            id: mockSafeBounds
            property real safeLeft: 0
            property real safeTop: 0
            property real safeRight: 1280
            property real safeBottom: 720
        }
        QtObject {
            id: mockManager
            property var externalDockParent: null
            property bool visible: false
            property string activeWidgetKey: ""
        }

        DesktopWidgetEditToolbar {
            id: editToolbar
            windowContext: mockWindowCtx
            safeBounds: mockSafeBounds
            manager: mockManager
            fallbackParent: win.contentItem
            width: 320
            height: 520
        }

        WidgetManagerPanel {
            id: widgetMgr
            outputName: "TEST-1"
            embeddedSurface: true
            compactEmbeddedHeader: true
            width: 280
            height: 520
        }

        Item {
            id: trayAnchorStub
            width: 20
            height: 20
        }
        SysTrayMenu {
            id: rightClickTrayMenu
            anchorItem: trayAnchorStub
            openedByHover: false
            keyboardMode: false
            customPopupUrl: ""
            internalMenuItems: [{ label: "Settings", action: () => {} }]
        }

        AbyssBar {
            id: exitSnapBar
            width: 1280
            height: 720
            outputName: "TEST-1"
            liquidController: ctrl
            edge: "top"
            editing: false
            draftState: ({
                placements: [
                    { id: "ws_live", kind: "workspaces", edge: "top", along: 0.45, enabled: true, detached: true, autoHide: false },
                    { id: "util_ah", kind: "utilButtons", edge: "top", along: 0.55, enabled: true, detached: true, autoHide: true }
                ],
                options: ({ edgeJoinModules: { top: true }, gap: 8 })
            })
        }
    }

    // Real AbyssSurfaceController for Workstream 4d Pyramid Wi-Fi + SysTray close ordering test
    AbyssSurfaceController {
        id: ctrl
        outputName: "TEST-1"
        fifoCloseStepMs: 60
        fifoWaitCapMs: 850
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(cond, msg): void {
            root.checks++
            if (!cond)
                throw new Error(msg)
        }

        function srgbLum(c): real {
            function lin(v) { return v <= 0.03928 ? (v / 12.92) : Math.pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        }

        function contrast(fg, bg): real {
            const a = ColorUtils.applyAlpha(fg, 1.0)
            const b = ColorUtils.applyAlpha(bg, 1.0)
            const l1 = srgbLum(a)
            const l2 = srgbLum(b)
            return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
        }

        function applyLightPalette(bg0, bg1, bg2): void {
            Appearance.m3colors.darkmode = false
            Appearance.m3colors.m3background = bg0
            Appearance.m3colors.m3surface = bg0
            Appearance.m3colors.m3surfaceContainerLowest = bg0
            Appearance.m3colors.m3surfaceContainerLow = bg1
            Appearance.m3colors.m3surfaceContainer = bg2
            Appearance.m3colors.m3surfaceContainerHigh = bg2
            Appearance.m3colors.m3surfaceContainerHighest = bg2
            Appearance.m3colors.m3onBackground = "#141D1C"
            Appearance.m3colors.m3onSurface = "#141D1C"
            Appearance.m3colors.m3onSurfaceVariant = "#3F4948"
            Appearance.m3colors.m3primary = "#006B64"
            Appearance.m3colors.m3onPrimary = "#FFFFFF"
            Appearance.m3colors.m3primaryContainer = "#76F7EC"
            Appearance.m3colors.m3onPrimaryContainer = "#00201E"
            Appearance.m3colors.m3secondary = "#556260"
            Appearance.m3colors.m3onSecondary = "#FFFFFF"
            Appearance.m3colors.m3secondaryContainer = "#D7E6E4"
            Appearance.m3colors.m3onSecondaryContainer = "#131F1E"
            Appearance.m3colors.m3tertiary = "#4C626E"
            Appearance.m3colors.m3error = "#904B47"
            Appearance.m3colors.m3success = "#4F6354"
            Appearance.m3colors.m3outline = "#6F7978"
            wait(30)
        }

        function verifyLightContrast(label): void {
            const l0 = Appearance.colors.colLayer0Base
            const l1 = Appearance.colors.colLayer1Base
            const l2 = Appearance.colors.colLayer2Base
            for (const tier of [["L0", l0], ["L1", l1], ["L2", l2]]) {
                const tName = label + "/" + tier[0]
                const bg = tier[1]
                check(contrast(Appearance.colors.colPrimary, bg) >= 4.95, tName + " colPrimary low: " + contrast(Appearance.colors.colPrimary, bg).toFixed(2))
                check(contrast(Appearance.colors.colSecondary, bg) >= 4.45, tName + " colSecondary low: " + contrast(Appearance.colors.colSecondary, bg).toFixed(2))
                check(contrast(Appearance.colors.colTertiary, bg) >= 4.45, tName + " colTertiary low: " + contrast(Appearance.colors.colTertiary, bg).toFixed(2))
                check(contrast(Appearance.colors.colError, bg) >= 4.45, tName + " colError low: " + contrast(Appearance.colors.colError, bg).toFixed(2))
                check(contrast(Appearance.colors.colSuccess, bg) >= 4.45, tName + " colSuccess low: " + contrast(Appearance.colors.colSuccess, bg).toFixed(2))
                check(contrast(Appearance.colors.colWarning, bg) >= 4.45, tName + " colWarning low: " + contrast(Appearance.colors.colWarning, bg).toFixed(2))
                check(contrast(Appearance.colors.colOutline, bg) >= 2.95, tName + " colOutline low: " + contrast(Appearance.colors.colOutline, bg).toFixed(2))
                check(contrast(Appearance.colors.colSubtext, bg) >= 4.45, tName + " colSubtext low: " + contrast(Appearance.colors.colSubtext, bg).toFixed(2))
                check(contrast(AbyssStyle.accent, bg) >= 5.45, tName + " AbyssStyle.accent low: " + contrast(AbyssStyle.accent, bg).toFixed(2))
                check(contrast(AbyssStyle.specular, bg) >= 4.45, tName + " AbyssStyle.specular low: " + contrast(AbyssStyle.specular, bg).toFixed(2))
            }
            check(contrast(Appearance.colors.colOnLayer0, l0) >= 5.45, label + " colOnLayer0 vs L0 low")
            check(contrast(Appearance.colors.colOnLayer1, l1) >= 5.45, label + " colOnLayer1 vs L1 low")
            check(contrast(Appearance.colors.colOnPrimary, Appearance.colors.colPrimary) >= 4.5, label + " colOnPrimary vs colPrimary low")

            // AbyssStyle systematic Light Mode contrast against both L1 and L2 (darker in tinted Light Mode)
            check(contrast(AbyssStyle.textColor, l1) >= 5.45, label + " AbyssStyle.textColor vs L1 low: " + contrast(AbyssStyle.textColor, l1).toFixed(2))
            check(contrast(AbyssStyle.textColor, l2) >= 5.0, label + " AbyssStyle.textColor vs L2 low: " + contrast(AbyssStyle.textColor, l2).toFixed(2))
            check(contrast(AbyssStyle.textColorMuted, l1) >= 4.45, label + " AbyssStyle.textColorMuted low: " + contrast(AbyssStyle.textColorMuted, l1).toFixed(2))

            // AdaptedMaterialScheme over bright white, cyan, and dark album art
            for (const pair of [["bright", adaptedBright], ["cyan", adaptedCyan], ["dark", adaptedDark]]) {
                const name = label + "/adapted-" + pair[0]
                const s = pair[1]
                check(contrast(s.colOnLayer0, s._solidLayer0) >= 5.4, name + " colOnLayer0 low: " + contrast(s.colOnLayer0, s._solidLayer0).toFixed(2))
                check(contrast(s.colOnLayer1, s._solidLayer1) >= 5.4, name + " colOnLayer1 low: " + contrast(s.colOnLayer1, s._solidLayer1).toFixed(2))
                check(contrast(s.colSubtext, s._solidLayer0) >= 4.4, name + " colSubtext low: " + contrast(s.colSubtext, s._solidLayer0).toFixed(2))
                check(contrast(s.colPrimary, s._solidLayer0) >= 4.4, name + " colPrimary low: " + contrast(s.colPrimary, s._solidLayer0).toFixed(2))
                check(contrast(s.colSecondary, s._solidLayer0) >= 4.4, name + " colSecondary low: " + contrast(s.colSecondary, s._solidLayer0).toFixed(2))
                check(contrast(s.colOnPrimary, s.colPrimary) >= 4.4, name + " colOnPrimary low")
                check(contrast(s.colOnSecondaryContainer, ColorUtils.applyAlpha(s.colSecondaryContainer, 1.0)) >= 4.4, name + " colOnSecondaryContainer low")
            }
        }

        function testPyramidWifiThenTrayCloseOrder(): void {
            // Case A (smaller Tray stacked above larger Wi-Fi, inward=180 vs 0):
            // Wi-Fi (popup, order 1) opens first, then Tray (styledPopup0, order 2) stacks above it.
            // Even if Wi-Fi's close fires first, Tray (deeper inward tip) MUST close first and finish
            // sliding (progress <= 0.015) before Wi-Fi closes.
            const wifiA = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 360, depth: 180, along: 1500, surface: { x: 1500, y: 40, width: 360, height: 180 } },
                visualPlacement: { inward: 0, span: 360, along: 1500, content: { x: 1500, y: 40, width: 360, height: 180 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 360, targetDepth: 180, along: 1500, content: { x: 1500, y: 40, width: 360, height: 180 } } }
            }
            const trayA = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 260, depth: 160, along: 1560, surface: { x: 1560, y: 220, width: 260, height: 160 } },
                visualPlacement: { inward: 180, span: 260, along: 1560, content: { x: 1560, y: 220, width: 260, height: 160 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 260, targetDepth: 160, along: 1560, content: { x: 1560, y: 220, width: 260, height: 160 } } }
            }
            ctrl.participants = { popup: wifiA, styledPopup0: trayA }
            ctrl.noteHoverSurfaceActive("popup", true)
            ctrl.noteHoverSurfaceActive("styledPopup0", true)
            ctrl.noteHoverSurfaceLeave("popup", true)
            ctrl.noteHoverSurfaceLeave("styledPopup0", true)

            const closedA = []
            ctrl.requestHoverSurfaceClose("popup", () => {
                closedA.push("wifi")
                wifiA.placementRequest.open = false
                wifiA.geometry.progress = 0.0
                ctrl.clearHoverSurface("popup")
            })
            wait(60)
            check(closedA.length === 0, "Case A: Wi-Fi closed before stacked SysTrayMenu! closed=" + JSON.stringify(closedA))

            ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                closedA.push("tray")
                trayA.placementRequest.open = false
                trayA.geometry.progress = 0.5 // still sliding closed
            })
            tryVerify(() => closedA.length >= 1, 1000)
            check(closedA[0] === "tray", "Case A: Expected tray to close first in Pyramid order, got " + JSON.stringify(closedA))
            wait(70)
            check(closedA.length === 1, "Case A: Wi-Fi started closing while Tray was still mid-slide (progress=0.5)!")

            trayA.geometry.progress = 0.0
            ctrl._onClosingSurfaceSettled("styledPopup0")
            ctrl.clearHoverSurface("styledPopup0")
            tryVerify(() => closedA.length === 2, 1000)
            check(closedA[0] === "tray" && closedA[1] === "wifi", "Case A Pyramid close order mismatch: " + JSON.stringify(closedA))

            // Case B (Video 2 clip 1: larger Tray Fcitx at inward=0 under smaller Wi-Fi popup at inward=340):
            // SysTrayMenu's 220ms timer fires BEFORE Wi-Fi's 650ms idleDismissDelay -> Fcitx MUST wait
            // until Wi-Fi (the pyramid tip at inward=340) closes and finishes sliding!
            const wifiB = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 300, depth: 200, along: 1540, surface: { x: 1540, y: 380, width: 300, height: 200 } },
                visualPlacement: { inward: 340, span: 300, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 300, targetDepth: 200, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } } }
            }
            const trayB = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 380, depth: 340, along: 1480, surface: { x: 1480, y: 40, width: 380, height: 340 } },
                visualPlacement: { inward: 0, span: 380, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 380, targetDepth: 340, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } } }
            }
            ctrl.participants = { popup: wifiB, styledPopup0: trayB }
            ctrl.noteHoverSurfaceActive("popup", true)
            ctrl.noteHoverSurfaceActive("styledPopup0", true)
            ctrl.noteHoverSurfaceLeave("popup", true)
            ctrl.noteHoverSurfaceLeave("styledPopup0", true)

            const closedB = []
            // Larger Tray menu's 220ms close timer fires FIRST
            ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                closedB.push("tray")
                trayB.placementRequest.open = false
                trayB.geometry.progress = 0.0
                ctrl.clearHoverSurface("styledPopup0")
            })
            wait(60)
            check(closedB.length === 0, "Case B: Larger base Tray closed before stacked Wi-Fi tip! closed=" + JSON.stringify(closedB))

            // Smaller Wi-Fi tip closes first -> Tray must still wait until Wi-Fi finishes retracting
            ctrl.requestHoverSurfaceClose("popup", () => {
                closedB.push("wifi")
                wifiB.placementRequest.open = false
                wifiB.geometry.progress = 0.5
            })
            tryVerify(() => closedB.length >= 1, 1000)
            check(closedB[0] === "wifi", "Case B: Expected Wi-Fi tip to close before larger Tray base, got " + JSON.stringify(closedB))
            wait(70)
            check(closedB.length === 1, "Case B: Tray base pulled out while Wi-Fi tip was still mid-slide (progress=0.5)!")

            wifiB.geometry.progress = 0.0
            ctrl._onClosingSurfaceSettled("popup")
            ctrl.clearHoverSurface("popup")
            tryVerify(() => closedB.length === 2, 1000)
            check(closedB[0] === "wifi" && closedB[1] === "tray", "Case B Pyramid close order mismatch: " + JSON.stringify(closedB))

            // Case C (Hovered outer tip protects Pyramid base from closing underneath it):
            // Wi-Fi tip is still hovered=true at inward=340; SysTrayMenu base at inward=0
            // requests close -> MUST NOT close while outer tip is hovered.
            const wifiC = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 300, depth: 200, along: 1540, surface: { x: 1540, y: 380, width: 300, height: 200 } },
                visualPlacement: { inward: 340, span: 300, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 300, targetDepth: 200, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } } }
            }
            const trayC = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 380, depth: 340, along: 1480, surface: { x: 1480, y: 40, width: 380, height: 340 } },
                visualPlacement: { inward: 0, span: 380, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 380, targetDepth: 340, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } } }
            }
            ctrl.participants = { popup: wifiC, styledPopup0: trayC }
            ctrl.noteHoverSurfaceActive("popup", true)
            ctrl.noteHoverSurfaceActive("styledPopup0", true)
            ctrl.noteHoverSurfaceLeave("styledPopup0", true)
            const closedC = []
            ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                closedC.push("tray")
                trayC.placementRequest.open = false
                trayC.geometry.progress = 0.0
                ctrl.clearHoverSurface("styledPopup0")
            })
            wait(120)
            check(closedC.length === 0, "Case C: Base Tray closed underneath still-hovered Wi-Fi outer tip!")
            // Now Wi-Fi un-hovers and closes -> Wi-Fi must close first, then Tray.
            ctrl.noteHoverSurfaceLeave("popup", true)
            ctrl.requestHoverSurfaceClose("popup", () => {
                closedC.push("wifi")
                wifiC.placementRequest.open = false
                wifiC.geometry.progress = 0.0
                ctrl._onClosingSurfaceSettled("popup")
                ctrl.clearHoverSurface("popup")
            })
            tryVerify(() => closedC.length === 2, 1000)
            check(closedC[0] === "wifi" && closedC[1] === "tray", "Case C Pyramid close order mismatch: " + JSON.stringify(closedC))

            // Case D (Stacked unhovered tip exceeds short fifoWaitCapMs):
            // Even when fifoWaitCapMs is short (100ms), base Tray must wait for stacked
            // unhovered Wi-Fi tip past 100ms (up to stacked tip wait floor 1500ms).
            const origCap = ctrl.fifoWaitCapMs
            ctrl.fifoWaitCapMs = 100
            const wifiD = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 300, depth: 200, along: 1540, surface: { x: 1540, y: 380, width: 300, height: 200 } },
                visualPlacement: { inward: 340, span: 300, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 300, targetDepth: 200, along: 1540, content: { x: 1540, y: 380, width: 300, height: 200 } } }
            }
            const trayD = {
                edge: "top",
                geometry: { edge: "top", progress: 1.0, span: 380, depth: 340, along: 1480, surface: { x: 1480, y: 40, width: 380, height: 340 } },
                visualPlacement: { inward: 0, span: 380, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } },
                placementRequest: { open: true, stackProximity: 24, screen: { width: 1920, height: 1080 }, record: { edge: "top", span: 380, targetDepth: 340, along: 1480, content: { x: 1480, y: 40, width: 380, height: 340 } } }
            }
            ctrl.participants = { popup: wifiD, styledPopup0: trayD }
            ctrl.noteHoverSurfaceActive("popup", true)
            ctrl.noteHoverSurfaceActive("styledPopup0", true)
            ctrl.noteHoverSurfaceLeave("popup", true)
            ctrl.noteHoverSurfaceLeave("styledPopup0", true)
            const closedD = []
            ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                closedD.push("tray")
                trayD.placementRequest.open = false
                trayD.geometry.progress = 0.0
                ctrl.clearHoverSurface("styledPopup0")
            })
            wait(180)
            check(closedD.length === 0, "Case D: Base Tray timed out before stacked Wi-Fi tip! closed=" + JSON.stringify(closedD))
            ctrl.requestHoverSurfaceClose("popup", () => {
                closedD.push("wifi")
                wifiD.placementRequest.open = false
                wifiD.geometry.progress = 0.0
                ctrl._onClosingSurfaceSettled("popup")
                ctrl.clearHoverSurface("popup")
            })
            tryVerify(() => closedD.length === 2, 1000)
            ctrl.fifoWaitCapMs = origCap
            check(closedD[0] === "wifi" && closedD[1] === "tray", "Case D Pyramid close order mismatch: " + JSON.stringify(closedD))

            // ── Workstream 4d (right-click SysTrayMenu FIFO & direct close cleanup) ──
            check(rightClickTrayMenu._fifoAutoCloseManaged === true,
                "Right-click auto-closing SysTrayMenu must set _fifoAutoCloseManaged=true")
            rightClickTrayMenu.open()
            wait(20)
            check(rightClickTrayMenu.menuRequestedOpen === true, "rightClickTrayMenu failed to open")
            // Switch to keyboardMode -> becomes interactiveHold, disables _fifoAutoCloseManaged
            rightClickTrayMenu.keyboardMode = true
            check(rightClickTrayMenu._fifoAutoCloseManaged === false,
                "Keyboard-mode SysTrayMenu must pause _fifoAutoCloseManaged")
            rightClickTrayMenu.keyboardMode = false
            check(rightClickTrayMenu._fifoAutoCloseManaged === true,
                "Releasing keyboardMode must re-enable _fifoAutoCloseManaged")
            rightClickTrayMenu.close()
            wait(20)
            check(rightClickTrayMenu.menuRequestedOpen === false, "rightClickTrayMenu failed to close")

            // ── Workstream 4b (AbyssBar edit enter/exit smoothly animates auto-hide modules instead of snapping/fading) ──
            exitSnapBar.editing = true
            const ahItem = exitSnapBar.itemForId("util_ah")
            check(ahItem !== null && ahItem !== undefined, "AbyssBar did not instantiate util_ah delegate")
            tryVerify(() => ahItem.effectiveRevealProgress >= 0.999 && !ahItem.autoHideAnimating, 1200)
            check(ahItem.effectiveRevealProgress >= 0.999 && !ahItem.autoHideAnimating,
                "Auto-hide module should be fully revealed and settled while editing")
            let sawExitAnim = false
            const onAnimChanged = () => { if (ahItem.autoHideAnimating) sawExitAnim = true }
            ahItem.autoHideAnimatingChanged.connect(onAnimChanged)
            const t0 = Date.now()
            exitSnapBar.editing = false
            const exitMs = Date.now() - t0
            if (ahItem.autoHideAnimating) sawExitAnim = true
            check(!ahItem.autoHideRevealed, "Auto-hide module must immediately clear autoHideRevealed on edit exit")
            check(exitMs < 250, "AbyssBar edit exit sync handler took too long: " + exitMs + "ms")
            if (Appearance.animationsEnabled)
                check(ahItem.effectiveRevealProgress > 0.05, "Edit exit must not instant-snap progress to 0")
            tryVerify(() => ahItem.effectiveRevealProgress <= 0.001, 1200)
            check(sawExitAnim || !Appearance.animationsEnabled,
                "Edit exit must smoothly animate auto-hide module instead of instant-snapping")
            check(ahItem.effectiveRevealProgress <= 0.001,
                "Auto-hide module did not settle to 0 after edit exit animation: " + ahItem.effectiveRevealProgress)
            ahItem.autoHideAnimatingChanged.disconnect(onAnimChanged)
        }

        function testWidgetManagerLazyAndScrollReset(): void {
            function findActiveExpandLoaders(item, out) {
                if (!item) return
                if (item.objectName && item.objectName.indexOf("widgetCardExpandLoader_") === 0 && item.active)
                    out.push(item.objectName)
                const ch = item.children || []
                for (let i = 0; i < ch.length; ++i)
                    findActiveExpandLoaders(ch[i], out)
            }
            function findScrollView(item) {
                if (!item) return null
                if (item.hasOwnProperty("contentY") && item.hasOwnProperty("contentHeight"))
                    return item
                const ch = item.children || []
                for (let i = 0; i < ch.length; ++i) {
                    const hit = findScrollView(ch[i])
                    if (hit) return hit
                }
                return null
            }

            GlobalStates.widgetEditMode = true
            GlobalStates.clearDesktopWidgetSelection()
            wait(20)
            const activeInitial = []
            findActiveExpandLoaders(widgetMgr, activeInitial)
            check(activeInitial.length === 0, "Expected 0 active expand loaders before selection, got " + JSON.stringify(activeInitial))

            // Select enabled clock -> ONLY 1 expand loader activates synchronously!
            GlobalStates.selectDesktopWidget("TEST-1::clock")
            wait(30)
            const activeClock = []
            findActiveExpandLoaders(widgetMgr, activeClock)
            check(activeClock.length === 1 && activeClock[0] === "widgetCardExpandLoader_clock",
                "Expected exactly 1 lazy expand loader for clock, got " + JSON.stringify(activeClock))

            // Simulate genuine user scroll down in clock settings (bypassing Behavior on contentY),
            // then switch to weather (disabled) -> must snap IMMEDIATELY to 0 without animated lag!
            const sv = findScrollView(widgetMgr)
            check(sv !== null, "WidgetManagerPanel missing scroll view")
            sv._clampingScroll = true
            sv.contentY = 140
            if (sv.hasOwnProperty("scrollTargetY"))
                sv.scrollTargetY = 140
            sv._clampingScroll = false
            check(sv.contentY >= 139, "Precondition failed: scrollView did not stay at 140 before switch: " + sv.contentY)
            GlobalStates.selectDesktopWidget("TEST-1::weather")
            check(Math.abs(sv.contentY) < 0.5, "Switching widget did not IMMEDIATELY snap scrollView.contentY to 0: " + sv.contentY)
            if (sv.hasOwnProperty("scrollTargetY"))
                check(Math.abs(sv.scrollTargetY) < 0.5, "Switching widget left stale scrollTargetY: " + sv.scrollTargetY)
            wait(20)
            const activeWeather = []
            findActiveExpandLoaders(widgetMgr, activeWeather)
            check(activeWeather.length === 0, "Disabled weather widget should not keep clock expand loader active: " + JSON.stringify(activeWeather))
            GlobalStates.clearDesktopWidgetSelection()
            GlobalStates.widgetEditMode = false
        }

        function runAll(): void {
            try {
                tryCompare(Config, "ready", true, 5000)

                // 1a. Tinted Light Mode (real generate_colors_material.py palette)
                applyLightPalette("#8FC9C2", "#84BEB7", "#76B4AD")
                verifyLightContrast("tinted-teal-light")

                // 1a-ii. Inverted-lightness Tinted Light Mode (L0 darker than L2) + dark secondaryContainer
                applyLightPalette("#84BEB7", "#8FC9C2", "#9CD0C7")
                Appearance.m3colors.m3secondaryContainer = "#1d3330"
                Appearance.m3colors.m3onSecondaryContainer = "#d8f0ec"
                wait(30)
                verifyLightContrast("inverted-tinted-mint-light")
                // Non-urgent NotificationAppIcon MaterialSymbol sits on transparent circle over L1 (must be dark ink, NOT pale onSecondaryContainer!)
                const fallbackMat = fallbackNotifIcon.children.find(c => c && c.item && c.item.hasOwnProperty("iconSize"))
                check(fallbackMat && fallbackMat.item, "NotificationAppIcon did not instantiate fallback MaterialSymbol")
                check(contrast(fallbackMat.item.color, Appearance.colors.colLayer1Base) >= 5.0,
                    "Non-urgent NotificationAppIcon MaterialSymbol unreadable on Light Mode L1: "
                    + fallbackMat.item.color + " contrast=" + contrast(fallbackMat.item.color, Appearance.colors.colLayer1Base).toFixed(2))

                // 1b. Crisp Bright Light Mode
                applyLightPalette("#F8FAFA", "#EFF4F4", "#E4ECEC")
                verifyLightContrast("crisp-bright-light")

                // 1c. NotificationAppIcon detects -symbolic icon & activates ColorOverlay tint
                const loader = symNotifIcon.children.find(c => c && c.item && c.item.hasOwnProperty("isSymbolic"))
                check(loader && loader.item && loader.item.isSymbolic === true, "NotificationAppIcon did not mark alarm-symbolic as isSymbolic")

                // 1d. Dark Mode preservation
                Appearance.m3colors.darkmode = true
                Appearance.m3colors.m3background = "#101414"
                Appearance.m3colors.m3surface = "#101414"
                Appearance.m3colors.m3surfaceContainerLow = "#171C1C"
                Appearance.m3colors.m3surfaceContainer = "#1C2222"
                Appearance.m3colors.m3onBackground = "#E0E6E5"
                Appearance.m3colors.m3onSurface = "#E0E6E5"
                Appearance.m3colors.m3onSurfaceVariant = "#BAC6C5"
                wait(30)
                check(AbyssStyle.textColor.hslLightness > 0.85, "Dark Mode AbyssStyle.textColor should remain bright")
                check(AbyssStyle.surfaceRaised.hslLightness < 0.20, "Dark Mode AbyssStyle.surfaceRaised should remain dark")

                // ── Workstream 4c: DesktopWidgetEditToolbar Options cards are subtle stepped tonal, NOT #FFFFFF ──
                editToolbar.activeTab = "options"
                editToolbar.trayExpanded = true
                wait(40)
                const tonal1 = ColorUtils.tonalStep(Appearance.colors.colLayer1Base, 0.022)
                const tonal2 = ColorUtils.tonalStep(Appearance.colors.colLayer1Base, 0.044)
                check(tonal1.hslLightness < 0.25 && tonal2.hslLightness < 0.30,
                    "Dark Mode tonalStep(0.022/0.044) washed out: " + tonal1 + " / " + tonal2)
                // Also verify DesktopWidgetEditToolbar actually instantiated cleanly without white-washed cards
                function findBrightWhiteRect(item) {
                    if (!item) return false
                    if (item.hasOwnProperty("color") && item.visible && item.width > 40 && item.height > 20) {
                        const c = Qt.color(item.color)
                        if (c.a > 0.5 && c.r > 0.95 && c.g > 0.95 && c.b > 0.95)
                            return true
                    }
                    const ch = item.children || []
                    for (let i = 0; i < ch.length; ++i) {
                        if (findBrightWhiteRect(ch[i])) return true
                    }
                    return false
                }
                check(!findBrightWhiteRect(editToolbar), "DesktopWidgetEditToolbar rendered a bright #FFFFFF card in Dark Mode!")

                // ── Workstream 4b: AbyssLayout.detachedIslandOverlapRect reports hasAlwaysVisible accurately ──
                const mixedIslandRecords = [
                    { id: "workspaces", kind: "workspaces", edge: "top", detached: true, autoHide: false, along: 880, span: 140, content: { x: 880, y: 12, width: 140, height: 34 } },
                    { id: "utilButtons", kind: "utilButtons", edge: "top", detached: true, autoHide: true, along: 1028, span: 120, content: { x: 1028, y: 12, width: 120, height: 34 } }
                ]
                const mixedOpts = {
                    edgeJoinModules: { top: true },
                    gap: 8,
                    revealProgressById: { workspaces: 1.0, utilButtons: 1.0 }
                }
                const rectMixed = Layout.detachedIslandOverlapRect(mixedIslandRecords, "top", 870, 290, 1920, 1080, mixedOpts)
                check(rectMixed !== null, "detachedIslandOverlapRect returned null for mixed joined island")
                check(rectMixed.isGroup === true, "mixed joined island should resolve as a group")
                check(rectMixed.hasAlwaysVisible === true, "detachedIslandOverlapRect must report hasAlwaysVisible=true when paired with always-visible workspaces")

                const autoHideOnlyRecords = [
                    { id: "clock", kind: "clock", edge: "top", detached: true, autoHide: true, along: 880, span: 140, content: { x: 880, y: 12, width: 140, height: 34 } },
                    { id: "utilButtons", kind: "utilButtons", edge: "top", detached: true, autoHide: true, along: 1028, span: 120, content: { x: 1028, y: 12, width: 120, height: 34 } }
                ]
                const autoOnlyOpts = {
                    edgeJoinModules: { top: true },
                    gap: 8,
                    revealProgressById: { clock: 1.0, utilButtons: 1.0 }
                }
                const rectAutoOnly = Layout.detachedIslandOverlapRect(autoHideOnlyRecords, "top", 870, 290, 1920, 1080, autoOnlyOpts)
                check(rectAutoOnly !== null, "detachedIslandOverlapRect returned null for all-auto-hide joined island")
                check(rectAutoOnly.hasAlwaysVisible === false, "detachedIslandOverlapRect must report hasAlwaysVisible=false when every member is auto-hide")

                // ── Workstream 4a: WidgetManagerPanel lazy DesktopWidgetSettingsBody & scroll reset ──
                testWidgetManagerLazyAndScrollReset()

                // ── Workstream 3: NiriService flushes fullscreen coverage changes synchronously (0ms) ──
                const prevOutputs = NiriService.outputs
                const prevWorkspaces = NiriService.workspaces
                const prevWindows = NiriService.windows
                NiriService.outputs = { "OUT-FS": { logical: { width: 1920, height: 1200 } } }
                NiriService.workspaces = { 1: { id: 1, output: "OUT-FS", is_active: true, active_window_id: 101 } }
                NiriService.scheduleWindowsUpdate([
                    { id: 101, workspace_id: 1, is_focused: true, layout: { window_size: [900, 1000] } }
                ])
                NiriService._flushWindowsUpdateNow()
                check(NiriService._fullscreenCoverageSignature(NiriService.windows) === "", "Non-fullscreen initial state signature should be empty")

                // Entering fullscreen must flush synchronously without waiting on 100ms/500ms windowsUpdateTimer
                NiriService.scheduleWindowsUpdate([
                    { id: 101, workspace_id: 1, is_focused: true, layout: { window_size: [1920, 1200] } }
                ])
                check(NiriService._windowsDirty === false, "Fullscreen entry must flush synchronously")
                check(NiriService.windows.length === 1 && NiriService.windows[0].layout.window_size[0] === 1920, "Fullscreen dimensions must apply immediately")
                check(NiriService._fullscreenCoverageSignature(NiriService.windows) === "101:1", "Fullscreen coverage signature must update immediately")

                // Exiting fullscreen must also flush synchronously
                NiriService.scheduleWindowsUpdate([
                    { id: 101, workspace_id: 1, is_focused: true, layout: { window_size: [900, 1000] } }
                ])
                check(NiriService._windowsDirty === false, "Fullscreen exit must flush synchronously")
                check(NiriService.windows.length === 1 && NiriService.windows[0].layout.window_size[0] === 900, "Restored dimensions must apply immediately")
                NiriService.windows = prevWindows
                NiriService.workspaces = prevWorkspaces
                NiriService.outputs = prevOutputs

                // ── Workstream 4d: Pyramid Wi-Fi + SysTray hover close ordering ──
                testPyramidWifiThenTrayCloseOrder()

                console.info("LIGHT_FULLSCREEN_POLISH_RUNTIME_PASS checks=" + root.checks)
            } catch (err) {
                console.error("LIGHT_FULLSCREEN_POLISH_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 80; running: true; onTriggered: tc.runAll() }
}
''',
            encoding="utf-8",
        )

        runtime = priv / "runtime"
        runtime.mkdir(mode=0o700)
        sys.path.insert(0, str(ALIS_ROOT / "scripts"))
        from native_test_session import private_wayland, run_qs

        env = dict(
            os.environ,
            QT_QPA_PLATFORM="offscreen",
            QT_QUICK_BACKEND="software",
            XDG_RUNTIME_DIR=str(runtime),
            XDG_CONFIG_HOME=str(priv / "config"),
            XDG_STATE_HOME=str(priv / "state"),
            XDG_CACHE_HOME=str(priv / "cache"),
            XDG_DATA_HOME=str(priv / "data"),
        )
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env.pop("NIRI_SOCKET", None)

        with private_wayland(priv) as wayland_env:
            if wayland_env is None:
                raise SystemExit("Private headless Wayland session required for DesktopWidgetEditToolbar runtime test")
            env.update({k: v for k, v in wayland_env.items() if k in ("WAYLAND_DISPLAY", "NIRI_SOCKET", "DISPLAY", "XDG_RUNTIME_DIR")})
            env["QT_QPA_PLATFORM"] = "wayland"
            proc = run_qs(shell, env, timeout=35)
        combined = proc.stdout + "\n" + (proc.stderr or "")
        bad_tokens = (
            "LIGHT_FULLSCREEN_POLISH_RUNTIME_FAIL",
            "TypeError:",
            "ReferenceError:",
            "Binding loop",
            "Unable to assign",
            "Invalid property assignment",
        )
        if proc.returncode != 0 or "LIGHT_FULLSCREEN_POLISH_RUNTIME_PASS" not in combined or any(t in combined for t in bad_tokens):
            print(combined)
            raise SystemExit(1)
        for line in combined.splitlines():
            if "LIGHT_FULLSCREEN_POLISH_RUNTIME_PASS" in line:
                print(line.strip())


if __name__ == "__main__":
    test_source_and_niri_contracts()
    test_qml_runtime()
