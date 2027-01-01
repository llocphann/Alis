#!/usr/bin/env python3
"""Silent contract + virtual Wayland Quickshell runtime test for Alis Welcome Wizard."""
from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def check_static_contracts() -> None:
    src = (ROOT / "welcome.qml").read_text(encoding="utf-8")

    # Retired concepts must stay absent
    for forbidden in (
        'Translation.tr("Minimum")',
        'Translation.tr("Full")',
        '"Bar Position"',
        '"bar.bottom"',
        '"Color appearance"',
        '"Abyss Perimeter"',
        "miniDesktopBox",
        "profileComposition",
        "applyProfile(",
        "LightDarkPreferenceButton {",
        "MaterialShape {",
        "SoftBurst",
        "Cookie9Sided",
        "Config.options?.appearance?.globalStyle",
        "Close preview",
        "pinnedPillar",
        "togglePin(",
        "bar.weather.enable",
        "background.widgets.clock.enable",
        'Translation.tr("Desktop clock")',
        'Translation.tr("Weather")',
        "Open Overlay",
        "Open Window",
        "Close & Free RAM",
    ):
        assert forbidden not in src, f"welcome.qml still contains retired token: {forbidden}"

    # Required fixes and contracts
    required = [
        'Translation.tr("Welcome to Alis")',
        'objectName: "headlineRow"',
        'objectName: "welcomeHeadline"',
        'objectName: "welcomeEmblem"',
        'Translation.tr("Desktop")',
        'Translation.tr("Integrations")',
        'Translation.tr("Built-in")',
        'Translation.tr("Optional")',
        "bar.workspaces.style",
        'Translation.tr("Pacman")',
        "AlisIntergration.setPluginEnabled(",
        'Translation.tr("Abyss Style")',
        'Translation.tr("Adaptive Theme")',
        'Translation.tr("Power Aware")',
        'Translation.tr("Pyramid Popup")',
        'Translation.tr("LiquidMorph")',
        "component MiniDesktopScreen: Rectangle",
        'objectName: "welcomePillarsStage"',
        'objectName: "welcomeAdaptiveDesktop"',
        'objectName: "welcomeAdaptiveWindow"',
        'objectName: "welcomePowerDesktop_" + powerCol.index',
        'Config.setNestedValue("welcomeWizard.completed", !skipped)',
        "MaterialThemeLoader.setDarkMode(dark)",
        'import "modules/abyss/looks/AbyssLayout.js" as Placement',
        'import "modules/abyss/looks/AbyssLayoutPresets.js" as LayoutPresets',
        "WlrLayershell.layer: WlrLayer.Top",
        "WallpaperCrossfader {",
        'objectName: "welcomeWallpaperGroup"',
        'objectName: "welcomeThemeBar"',
        "Placement.optionsForOutput(",
        "Placement.resolve(",
        "function applyDesktopPreset(preset)",
        "function handleNavKey(key: int, modifiers: int): bool",
        "Qt.Key_H",
        "Qt.Key_J",
        "Qt.Key_K",
        "Qt.Key_L",
        "anchors.centerIn: parent",
        'Translation.tr("Dashboard & App Launcher")',
        '"overview", "toggle"',
        '"abyss", "editLayout"',
        '"ipc", "colorpicker", "start"',
        '"cheatsheet", "toggle"',
    ]
    for token in required:
        assert token in src, f"welcome.qml missing required token: {token}"

    for stale_overlay_token in ("WlrLayershell.layer: WlrLayer.Overlay", "MultiEffect {", "useBackdropBlur"):
        assert stale_overlay_token not in src, (
            f"welcome.qml must not block desktop modules or use heavy scrim blur: {stale_overlay_token}"
        )

    defaults_cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    assert defaults_cfg["background"]["transition"]["type"] == "alisMelt", (
        f"Expected default background.transition.type == 'alisMelt', got "
        f"{defaults_cfg['background']['transition']['type']!r}"
    )


def check_virtual_wayland_runtime() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-welcome-runtime-") as tmp:
        folder = Path(tmp)
        for entry in (
            "modules",
            "services",
            "GlobalStates.qml",
            "qmldir",
            "assets",
            "scripts",
            "defaults",
            "translations",
            "welcome.qml",
        ):
            (folder / entry).symlink_to(ROOT / entry)

        wp_dir = folder / "wallpapers"
        wp_dir.mkdir(parents=True)
        # Minimal valid 1x1 PNG so Image + wallpaper scanner work cleanly without real user files
        tiny_png = (
            b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
            b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc```\x00\x00"
            b"\x00\x04\x00\x01\xf6\x178U\x00\x00\x00\x00IEND\xaeB`\x82"
        )
        (wp_dir / "sample-one.png").write_bytes(tiny_png)
        (wp_dir / "sample-two.png").write_bytes(tiny_png)

        (folder / "shell.qml").write_text(
            r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.services

Scope {
    id: host
    Component.onCompleted: Quickshell.watchFiles = false

    function findNode(obj, predicate, seen) {
        if (!obj) return null
        if (!seen) seen = []
        if (seen.indexOf(obj) >= 0) return null
        seen.push(obj)
        try {
            if (predicate(obj)) return obj
        } catch (e) {}
        try {
            if (obj.item) {
                const found = findNode(obj.item, predicate, seen)
                if (found) return found
            }
        } catch (e) {}
        try {
            const kids = obj.children
            if (kids && typeof kids.length === "number") {
                for (let i = 0; i < kids.length; i++) {
                    const found = findNode(kids[i], predicate, seen)
                    if (found) return found
                }
            }
        } catch (e) {}
        return null
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)

                const comp = Qt.createComponent("welcome.qml")
                tryVerify(() => comp.status !== Component.Loading, 5000)
                check(comp.status === Component.Ready, "welcome.qml failed to compile: " + comp.errorString())

                for (const sz of [{ w: 1920, h: 1080 }, { w: 1366, h: 768 }]) {
                    const wiz = comp.createObject(null, {
                        focusedScreen: ({ width: sz.w, height: sz.h })
                    })
                    check(wiz !== null, "failed to instantiate welcome.qml for " + sz.w + "x" + sz.h)
                    wait(120)

                    check(wiz.builtInDesktopPresets.length === 3,
                        "expected 3 built-in presets, got " + wiz.builtInDesktopPresets.length)

                    // Verify footer hint is dead-centered even on Step 0 (no Back button)
                    const fBar = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomeFooterBar", [])
                    const fHint = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomeFooterHint", [])
                    check(fBar !== null && fHint !== null, "footer elements not found")
                    const barCenter = fBar.width / 2
                    const hintCenter = fHint.x + fHint.width / 2
                    check(Math.abs(hintCenter - barCenter) <= 1.5,
                        "footer hint not centered on Step 0 at " + sz.w + "x" + sz.h
                        + ": hintCenter=" + hintCenter + " barCenter=" + barCenter)

                    // Verify Step 0 (Welcome): header water-drop emblem sits inline to the right of headline & intro cards fit cleanly
                    const headlineRow = host.findNode(wiz.wizardContentItem, o => o.objectName === "headlineRow", [])
                    const headline = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomeHeadline", [])
                    const emblem = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomeEmblem", [])
                    check(headlineRow !== null && headline !== null && emblem !== null && emblem.visible === true,
                        "welcomeHeadline or welcomeEmblem missing/hidden on Step 0")
                    check(emblem.x >= headline.x + headline.width,
                        "welcomeEmblem must sit immediately to the right of welcomeHeadline (headline.x="
                        + headline.x + ", width=" + headline.width + ", emblem.x=" + emblem.x + ")")
                    const headlineCenterY = headline.y + headline.height / 2
                    const emblemCenterY = emblem.y + emblem.height / 2
                    check(Math.abs(headlineCenterY - emblemCenterY) <= 2.0,
                        "welcomeEmblem not vertically centered with welcomeHeadline: "
                        + headlineCenterY + " vs " + emblemCenterY)
                    const rowCenterX = headlineRow.x + headlineRow.width / 2
                    const containerCenterX = headlineRow.parent.width / 2
                    check(Math.abs(rowCenterX - containerCenterX) <= 2.0,
                        "headlineRow not horizontally centered at " + sz.w + "x" + sz.h
                        + ": rowCenter=" + rowCenterX + " containerCenter=" + containerCenterX)
                    const wc = host.findNode(wiz.wizardContentItem, o => o.hasOwnProperty("activePillar"), [])
                    const stage = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomePillarsStage", [])
                    const card0 = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomePillarCard_0", [])
                    const card1 = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomePillarCard_1", [])
                    const card2 = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomePillarCard_2", [])
                    check(wc !== null && stage !== null && card0 !== null && card1 !== null && card2 !== null,
                        "Step 0 intro pillar cards missing")
                    check(wc.height > 0 && wc.contentHeight <= wc.height,
                        "WelcomeContent overflows vertically at " + sz.w + "x" + sz.h
                        + ": contentHeight=" + wc.contentHeight + " height=" + wc.height)
                    check(wc.activePillar === -1 && card0.opacity > 0.95 && card1.opacity > 0.95 && card2.opacity > 0.95,
                        "Step 0 cards should all be collapsed/visible initially")

                    // Down/J immediately opens Preview 0 via keyboard focus (no click/pin required)
                    check(wiz.handleNavKey(Qt.Key_Down, 0), "Down into Step 0 pillars failed")
                    check(wiz.focusZone === "content" && wiz.focusRow === 0 && wiz.focusCol === 0,
                        "expected pillar (content,0,0), got " + wiz.focusZone + "," + wiz.focusRow + "," + wiz.focusCol)
                    wait(260)
                    const prev0 = host.findNode(card0, o => o.objectName === "welcomePillarPreview_0", [])
                    check(prev0 !== null && prev0.visible === true, "Pillar 0 preview did not auto-open on keyboard focus")
                    check(card1.opacity < 0.05 && card2.opacity < 0.05,
                        "Other 2 intro cards stayed visible when pillar 0 expanded: " + card1.opacity + ", " + card2.opacity)
                    const tier0 = host.findNode(prev0, o => o.objectName === "welcomePyramidTier0", [])
                    const tier1 = host.findNode(prev0, o => o.objectName === "welcomePyramidTier1", [])
                    check(tier0 !== null && tier1 !== null, "Pyramid popup tiers missing")
                    check(tier0.children[0].border.width === 0 && tier1.children[0].border.width === 0,
                        "Pyramid popup tiers must have zero border")

                    check(wiz.handleNavKey(Qt.Key_L, 0), "L to switch to pillar 1 preview failed")
                    wait(260)
                    const prev1 = host.findNode(card1, o => o.objectName === "welcomePillarPreview_1", [])
                    check(wiz.focusCol === 1 && prev1 !== null && prev1.visible === true
                        && host.findNode(card0, o => o.objectName === "welcomePillarPreview_0", []) === null,
                        "Expected pillar 1 preview active after L")
                    const adDesktop = host.findNode(prev1, o => o.objectName === "welcomeAdaptiveDesktop", [])
                    const adWin = host.findNode(prev1, o => o.objectName === "welcomeAdaptiveWindow", [])
                    check(adDesktop !== null && adWin !== null && adDesktop.width >= 300 && adWin.width >= 140,
                        "Adaptive Theme desktop/window preview missing or squished")

                    check(wiz.handleNavKey(Qt.Key_L, 0), "L to switch to pillar 2 preview failed")
                    wait(260)
                    const prev2 = host.findNode(card2, o => o.objectName === "welcomePillarPreview_2", [])
                    check(wiz.focusCol === 2 && prev2 !== null && prev2.visible === true
                        && host.findNode(card1, o => o.objectName === "welcomePillarPreview_1", []) === null,
                        "Expected pillar 2 preview active after L")
                    for (let pi = 0; pi < 3; pi++) {
                        const pd = host.findNode(prev2, o => o.objectName === ("welcomePowerDesktop_" + pi), [])
                        check(pd !== null && pd.width >= 120,
                            "Power Aware desktop preview " + pi + " missing or squished: " + (pd ? pd.width : "null"))
                    }

                    // Down/J into footer collapses back to all 3 intro cards; K re-opens, K again returns to tabs & collapses
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusZone === "footer",
                        "J from Step 0 pillars to footer failed")
                    wait(260)
                    check(wc.activePillar === -1 && card0.opacity > 0.95 && card1.opacity > 0.95 && card2.opacity > 0.95,
                        "Pillar cards did not restore cleanly when moving to footer")

                    check(wiz.handleNavKey(Qt.Key_K, 0) && wiz.focusZone === "content",
                        "K back into Step 0 pillars failed")
                    wait(220)
                    check(wc.activePillar === 2, "Expected pillar 2 preview re-expanded on K from footer")

                    check(wiz.handleNavKey(Qt.Key_K, 0) && wiz.focusZone === "tabs",
                        "K back to Step 0 tabs failed")
                    wait(240)
                    check(wc.activePillar === -1 && card0.opacity > 0.95 && card1.opacity > 0.95 && card2.opacity > 0.95,
                        "Pillar cards did not collapse when returning to tabs")

                    // Verify step sliding via Tab / l / Right arrow -> Step 1 (Appearance)
                    check(wiz.currentStep === 0, "initial step should be 0")
                    check(wiz.handleNavKey(Qt.Key_Right, 0), "Right arrow on tabs failed")
                    check(wiz.currentStep === 1, "expected step 1 (Appearance) after Right arrow, got " + wiz.currentStep)
                    check(wiz._outgoingStep === 0 || !Appearance.animationsEnabled,
                        "expected outgoing step 0 during slide")
                    wait(340)
                    check(wiz._slideProgress === 1.0, "slide animation did not complete")
                    check(!emblem.visible, "welcomeEmblem should hide after leaving Step 0")

                    // Step 1 (Appearance): Wallpaper card is ABOVE Theme bar, Liquid transition, zero overflow
                    const tc = host.findNode(wiz.wizardContentItem, o => o.hasOwnProperty("wallpapersList"), [])
                    check(tc !== null, "ThemeContent did not mount on Step 1")
                    tryVerify(() => tc.wallpapersList.length >= 2, 3000)
                    wait(60)
                    check(tc.height > 0 && tc.implicitHeight <= tc.height,
                        "ThemeContent overflows vertically at " + sz.w + "x" + sz.h
                        + ": implicitHeight=" + tc.implicitHeight + " height=" + tc.height)
                    const wpGroup = host.findNode(tc, o => o.objectName === "welcomeWallpaperGroup", [])
                    const themeBar = host.findNode(tc, o => o.objectName === "welcomeThemeBar", [])
                    const heroWall = host.findNode(tc, o => o.objectName === "welcomeHeroWallpaper", [])
                    check(wpGroup !== null && themeBar !== null && heroWall !== null,
                        "Step 1 wallpaper/theme widgets missing")
                    check(wpGroup.y < themeBar.y,
                        "Wallpaper card must be above Theme bar (wpGroup.y=" + wpGroup.y + ", themeBar.y=" + themeBar.y + ")")
                    check(heroWall.transitionType === "alisMelt",
                        "Expected hero wallpaper transitionType alisMelt, got " + heroWall.transitionType)

                    // Keyboard nav on Step 1: row 0 = wallpapers strip, row 1 = theme bar
                    check(wiz.handleNavKey(Qt.Key_Down, 0), "Down into Step 1 wallpapers failed")
                    check(wiz.focusZone === "content" && wiz.focusRow === 0 && wiz.focusCol === 0,
                        "expected wallpaper row 0 focus, got " + wiz.focusZone + "," + wiz.focusRow + "," + wiz.focusCol)
                    check(wiz.handleNavKey(Qt.Key_L, 0), "L across wallpapers failed")
                    check(wiz.focusCol === 1, "expected focusCol 1 on wallpaper strip")
                    check(wiz.handleNavKey(Qt.Key_J, 0), "J down to Theme bar failed")
                    check(wiz.focusRow === 1, "expected Theme bar row 1, got " + wiz.focusRow)
                    check(wiz.handleNavKey(Qt.Key_K, 0) && wiz.focusRow === 0, "K back to wallpapers failed")
                    check(wiz.handleNavKey(Qt.Key_K, 0) && wiz.focusZone === "tabs", "K back to tabs failed")

                    // Step 2 (Desktop): Presets + Workspaces (Default / Pacman) + Dock + Essentials
                    check(wiz.handleNavKey(Qt.Key_Tab, 0), "Tab to Step 2 failed")
                    check(wiz.currentStep === 2, "expected Step 2 (Desktop), got " + wiz.currentStep)
                    wait(340)
                    const outName = String(wiz.activeOutputName || "VIRTUAL-1")
                    Config.setNestedValue("abyss.modules.outputLayouts", [
                        { outputName: outName, placements: [] },
                        { outputName: "HDMI-A-99", placements: [] }
                    ])
                    wait(40)
                    check(wiz.handleNavKey(Qt.Key_Down, 0), "Down into Desktop presets failed")
                    check(wiz.handleNavKey(Qt.Key_L, 0), "L to second preset failed")
                    check(wiz.focusRow === 0 && wiz.focusCol === 1, "expected preset (0,1)")
                    check(wiz.handleNavKey(Qt.Key_Space, 0), "Space to apply preset failed")
                    check(wiz.selectedDesktopPresetId === wiz.builtInDesktopPresets[1].id,
                        "preset selection did not update to " + wiz.builtInDesktopPresets[1].id)
                    check(wiz._detectCurrentDesktopPresetId() === wiz.builtInDesktopPresets[1].id,
                        "preset re-detect failed after outputLayouts override cleanup: " + wiz._detectCurrentDesktopPresetId())
                    const remainingLayouts = Config.options?.abyss?.modules?.outputLayouts ?? []
                    check(!remainingLayouts.some(p => p && p.outputName === outName),
                        "stale outputLayouts override still present for " + outName)
                    check(remainingLayouts.some(p => p && p.outputName === "HDMI-A-99"),
                        "unrelated output override HDMI-A-99 should remain preserved")

                    // Verify Main vs Island are uniquely distinguished by full signature
                    wiz.applyDesktopPreset(wiz.builtInDesktopPresets[0])
                    check(wiz._detectCurrentDesktopPresetId() === "builtin-main",
                        "expected builtin-main after apply, got " + wiz._detectCurrentDesktopPresetId())
                    wiz.applyDesktopPreset(wiz.builtInDesktopPresets[2])
                    check(wiz._detectCurrentDesktopPresetId() === "builtin-island",
                        "expected builtin-island after apply, got " + wiz._detectCurrentDesktopPresetId())

                    // Row 1: Workspaces Style (Default <-> Pacman)
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 1, "J to Workspaces row failed")
                    check(wiz.handleNavKey(Qt.Key_L, 0) && wiz.focusCol === 1, "L to Pacman pill failed")
                    check(wiz.handleNavKey(Qt.Key_Return, 0), "Return to enable Pacman failed")
                    tryVerify(() => (Config.options?.bar?.workspaces?.style ?? "default") === "pacman", 2000)
                    check(wiz.handleNavKey(Qt.Key_H, 0) && wiz.handleNavKey(Qt.Key_Return, 0), "Switch back to Default failed")
                    tryVerify(() => (Config.options?.bar?.workspaces?.style ?? "default") === "default", 2000)

                    // Row 2 Dock Pos, Row 3 Dock Toggles, Row 4 Essentials (Notification sounds)
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 2, "J to Dock Position failed")
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 3, "J to Dock toggles failed")
                    const prevNotif = Config.options?.sounds?.notifications ?? false
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 4, "J to Essentials row 4 failed")
                    check(wiz.handleNavKey(Qt.Key_Return, 0), "Return to toggle notification sounds failed")
                    tryVerify(() => (Config.options?.sounds?.notifications ?? false) === !prevNotif, 2000)
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 5, "J to Essentials row 5 failed")
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusZone === "footer" && wiz.footerFocusIndex === 1,
                        "J to footer Continue failed")
                    check(wiz.handleNavKey(Qt.Key_H, 0) && wiz.footerFocusIndex === 0, "H to footer Back failed")

                    // Step 3 (Integrations): Built-in (6) and Optional (3) plugins
                    check(wiz.handleNavKey(Qt.Key_Tab, 0), "Tab to Step 3 (Integrations) failed")
                    check(wiz.currentStep === 3 && wiz.focusZone === "tabs", "expected Step 3 tabs focus")
                    wait(340)
                    const ic = host.findNode(wiz.wizardContentItem, o => o.objectName === "welcomeIntegrationsContent", [])
                    check(ic !== null, "IntegrationsContent did not mount on Step 3")
                    check(ic.builtInPlugins.length === 6, "expected 6 built-in plugins, got " + ic.builtInPlugins.length)
                    check(ic.optionalPlugins.length === 3, "expected 3 optional plugins, got " + ic.optionalPlugins.length)
                    check(host.findNode(ic, o => o.objectName === "welcomePluginCard_nexus", []) !== null,
                        "built-in nexus card missing")
                    check(wiz.handleNavKey(Qt.Key_Down, 0) && wiz.focusRow === 0, "Down to Integrations sub-tabs failed")
                    check(wiz.handleNavKey(Qt.Key_L, 0) && wiz.focusCol === 1, "L to Optional sub-tab failed")
                    check(wiz.handleNavKey(Qt.Key_Space, 0), "Space to open Optional sub-tab failed")
                    check(wiz.integrationsSection === "optional" && wiz.integrationsItemCount === 3,
                        "expected Optional plugins section (3 items)")
                    check(host.findNode(ic, o => o.objectName === "welcomePluginCard_tailscale", []) !== null,
                        "optional tailscale card missing")
                    check(wiz.handleNavKey(Qt.Key_J, 0) && wiz.focusRow === 1, "J into Optional plugin cards failed")

                    // Step 4 (Ready) keyboard navigation check (Tab advances to Step 4 and sets tabs focus)
                    check(wiz.handleNavKey(Qt.Key_Tab, 0), "Tab to Step 4 failed")
                    check(wiz.currentStep === 4 && wiz.focusZone === "tabs", "expected Step 4 tabs focus")
                    wait(320)
                    check(wiz.handleNavKey(Qt.Key_Down, 0), "Down into Ready actions failed")
                    check(wiz.focusZone === "content" && wiz.focusRow === 0, "expected Ready action 0")
                    for (let r = 0; r < 4; r++)
                        check(wiz.handleNavKey(Qt.Key_J, 0), "J down Ready rows failed at " + r)
                    check(wiz.focusRow === 4, "expected Ready Quick links row 4, got " + wiz.focusRow)
                    check(wiz.handleNavKey(Qt.Key_L, 0), "L across Quick links failed")
                    check(wiz.focusCol === 1, "expected Quick links col 1")

                    wiz.destroy()
                    wait(80)
                }

                console.info("WELCOME_WIZARD_RUNTIME_PASS")
            } catch (e) {
                console.error("WELCOME_WIZARD_RUNTIME_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        onTriggered: test.runAll()
    }
}
""",
            encoding="utf-8",
        )

        with private_wayland(folder) as env:
            if env is None or env.get("QT_QPA_PLATFORM") == "offscreen":
                print("SKIP: welcome.qml runtime test requires virtual Wayland (kwin_wayland)")
                return
            conf_dir = folder / "config" / "alis-framework" / "alis"
            conf_dir.mkdir(parents=True, exist_ok=True)
            cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            cfg["panelFamily"] = "abyss"
            cfg["background"]["wallpaperPath"] = str(wp_dir / "sample-one.png")
            cfg.setdefault("wallpapers", {})["directory"] = str(wp_dir)
            (conf_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

            env.update(QT_QUICK_BACKEND="software", ALIS_WALLPAPER_DIR=str(wp_dir))
            result = run_qs(folder, env, timeout=45)
            output = result.stdout
            bad = (
                "WELCOME_WIZARD_RUNTIME_FAIL",
                "ReferenceError:",
                "TypeError:",
                "Unable to assign",
                "Binding loop",
                "Failed to load configuration",
            )
            if result.returncode != 0 or "WELCOME_WIZARD_RUNTIME_PASS" not in output or any(b in output for b in bad):
                print(output)
                raise SystemExit(1)
            print("WELCOME_WIZARD_RUNTIME_PASS")


def main() -> None:
    check_static_contracts()
    check_virtual_wayland_runtime()


if __name__ == "__main__":
    main()
