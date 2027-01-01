#!/usr/bin/env python3
"""Deep silent regression test for:
1. Tools Settings split into Screen Recording & Screen Snipping sub-tabs.
2. Removal of duplicate Bar capture shortcuts & Clipboard, Keyboard & Quick Tools.
3. Always-enabled quick-tools defaults & idempotent migration for pre-existing configs.
4. OSK layout selector integrated inside the OSK popup (including legacy qwerty_full).
5. Repaired & cleaned legacy Settings audit (OSD timeout visible, Niri surfaces fixed,
   retired/duplicate legacy controls removed while Config schema stays compatible).
"""
from __future__ import annotations

import json
import os
import subprocess
import tempfile
from pathlib import Path

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def check_migration_js() -> None:
    policy_src = (ROOT / "modules/common/PanelFamilyPolicy.js").read_text(encoding="utf-8")
    # Strip QtQuick `.pragma library` directive for Node execution.
    js_body = policy_src.replace(".pragma library", "")
    driver = js_body + r"""
const assert = require("assert");

function applyPatch(target, patch) {
    for (const [k, v] of Object.entries(patch)) {
        const parts = k.split(".");
        let cur = target;
        for (let i = 0; i < parts.length - 1; ++i) {
            if (!cur[parts[i]] || typeof cur[parts[i]] !== "object") cur[parts[i]] = {};
            cur = cur[parts[i]];
        }
        cur[parts[parts.length - 1]] = v;
    }
}

// 1. Legacy user config with quick tools explicitly turned off & missing panels
const legacy = {
    panelFamily: "abyss",
    enabledPanels: ["abyssPerimeter", "iiNotificationPopupList"],
    modules: { clipboard: false, onScreenKeyboard: false },
    osk: { layout: "German", pinnedOnStartup: false, keepOnTop: false }
};
const patch1 = migrateAlwaysEnabledQuickTools(legacy);
assert.strictEqual(patch1["osk.defaultsMigratedVersion"], 1);
assert.strictEqual(patch1["osk.pinnedOnStartup"], true);
assert.strictEqual(patch1["osk.keepOnTop"], true);
assert.strictEqual(patch1["modules.clipboard"], true);
assert.strictEqual(patch1["modules.onScreenKeyboard"], true);
assert(patch1.enabledPanels.includes("abyssClipboard"), "abyssClipboard must be enabled");
assert(patch1.enabledPanels.includes("iiOnScreenKeyboard"), "iiOnScreenKeyboard must be enabled");
assert(!("osk.layout" in patch1), "existing OSK layout must not be overwritten");
applyPatch(legacy, patch1);
assert.strictEqual(legacy.osk.layout, "German");

// 2. Repeated migration is strictly idempotent
const patch2 = migrateAlwaysEnabledQuickTools(legacy);
assert.deepStrictEqual(patch2, {}, "second migration pass must be a no-op");

// 3. Explicit post-migration user override (e.g., right-click toggle keepOnTop=false) is preserved
legacy.osk.keepOnTop = false;
const patch3 = migrateAlwaysEnabledQuickTools(legacy);
assert.deepStrictEqual(patch3, {}, "post-migration user override must not be clobbered");
assert.strictEqual(legacy.osk.keepOnTop, false, "keepOnTop override lost");

// 4. Minimal single-panel test fixture without abyssPerimeter does not get unrelated panels injected
const minimal = {
    panelFamily: "abyss",
    enabledPanels: ["iiOnScreenKeyboard"],
    osk: { layout: "qwerty_full" }
};
const patch4 = migrateAlwaysEnabledQuickTools(minimal);
assert.strictEqual(patch4["osk.defaultsMigratedVersion"], 1);
assert(!("enabledPanels" in patch4), "minimal fixture without abyssPerimeter must not inject panels");
assert.strictEqual(patch4["osk.pinnedOnStartup"], true);
assert.strictEqual(patch4["osk.keepOnTop"], true);

// 5. Empty / null object handles gracefully
const patchNull = migrateAlwaysEnabledQuickTools(null);
assert.strictEqual(patchNull["osk.defaultsMigratedVersion"], 1);
assert.strictEqual(patchNull["modules.clipboard"], true);
assert.strictEqual(patchNull["modules.onScreenKeyboard"], true);

// 6. Chained migration from legacy ii config (no abyssPerimeter in raw enabledPanels yet)
const legacyIi = {
    panelFamily: "ii",
    panelStyleVersion: 0,
    enabledPanels: ["iiBar", "iiBackground"],
    knownPanels: ["iiBar", "iiBackground", "iiClipboard", "iiOnScreenKeyboard"],
    modules: { clipboard: false, onScreenKeyboard: false },
    osk: { pinnedOnStartup: false, keepOnTop: false }
};
const matPatchIi = migrateMaterial(legacyIi);
const combinedIi = Object.assign({}, matPatchIi, migrateAlwaysEnabledQuickTools(legacyIi, matPatchIi.enabledPanels));
assert(combinedIi.enabledPanels.includes("abyssPerimeter"), "legacy ii cutover must include abyssPerimeter");
assert(combinedIi.enabledPanels.includes("abyssClipboard"), "legacy ii cutover must enable abyssClipboard");
assert(combinedIi.enabledPanels.includes("iiOnScreenKeyboard"), "legacy ii cutover must enable iiOnScreenKeyboard");

// 7. Chained migration from mixed waffle config (abyssPerimeter + retired wBar) must NOT resurrect wBar
const mixedWaffle = {
    panelFamily: "waffle",
    panelStyleVersion: 1,
    enabledPanels: ["abyssPerimeter", "wBar"],
    knownPanels: ["abyssPerimeter", "wBar"],
    osk: { pinnedOnStartup: false, keepOnTop: false }
};
const matPatchWaffle = migrateMaterial(mixedWaffle);
const combinedWaffle = Object.assign({}, matPatchWaffle, migrateAlwaysEnabledQuickTools(mixedWaffle, matPatchWaffle.enabledPanels));
assert(!combinedWaffle.enabledPanels.includes("wBar"), "chained migration must not resurrect retired Waffle panel wBar");
assert(combinedWaffle.enabledPanels.includes("abyssClipboard"), "mixed waffle cutover must enable abyssClipboard");
assert(combinedWaffle.enabledPanels.includes("iiOnScreenKeyboard"), "mixed waffle cutover must enable iiOnScreenKeyboard");

console.log("MIGRATION_JS_PASS");
"""
    out = subprocess.check_output(["node", "-e", driver], text=True)
    assert "MIGRATION_JS_PASS" in out, out


def check_static_audit() -> None:
    def read(rel: str) -> str:
        return (ROOT / rel).read_text(encoding="utf-8")

    tools = read("modules/settings/ToolsConfig.qml")
    for forbidden in (
        "captureToolsQuickSection",
        "Clipboard, Keyboard & Quick Tools",
        "Bar capture shortcuts",
        "bar.utilButtons.",
        "osk.pinnedOnStartup",
        "osk.keepOnTop",
        "osk.layout",
        "modules.clipboard",
        "modules.onScreenKeyboard",
    ):
        assert forbidden not in tools, f"ToolsConfig.qml still contains {forbidden!r}"

    registry = read("modules/settingsRegistry/SettingsPageRegistryData.qml")
    assert 'Translation.tr("Screen Recording")' in registry
    assert 'Translation.tr("Screen Snipping")' in registry
    assert 'Translation.tr("Notifications, OSD and popup monitor visibility")' in registry
    assert "Notifications, popup monitor visibility and corner triggers" not in registry
    assert "Bottom-right hover history popup" not in registry
    assert "and ripple triggers" not in registry
    assert 'Translation.tr("Notification history, read state and alert badges")' in registry
    assert 'Translation.tr("Wallpaper transition duration, style and direction")' in registry
    assert 'Translation.tr("Search surface style")' not in registry
    assert 'Translation.tr("Terminal color adjustments")' not in registry
    assert '"hyprlock"' not in registry

    general = read("modules/settings/GeneralConfigCore.qml")
    assert "lock.clock.position" not in general
    assert "lock.useHyprlock" not in general

    lock_surface = read("modules/lock/LockSurface.qml")
    assert "readonly property string clockPosition" not in lock_surface

    effects = read("modules/settings/EffectsConfig.qml")
    assert "appearance.desaturation.enable" not in effects
    assert "appearance.extraBackgroundTint" not in effects
    assert 'key: "bar"' not in effects
    assert 'key: "dock"' not in effects

    assert not (ROOT / "modules/settings/DockConfig.qml").exists(), "DockConfig.qml must stay retired"
    edge_editor = read("modules/abyss/AbyssEdgeEditor.qml")
    assert "media.popupMode" not in edge_editor
    assert "osd.mediaEnabled" not in edge_editor
    assert "dock.showBackground" not in edge_editor
    assert "dock.hoverRegionHeight" not in edge_editor
    assert "background.widgets.mediaControls.enable" not in edge_editor

    overview = read("modules/settings/OverviewConfig.qml")
    assert "overview.activeScreenOnly" not in overview
    assert "overview.respectBar" not in overview

    background = read("modules/settings/BackgroundConfig.qml")
    assert "Ripple event triggers" not in background
    assert "background.effects.ripple." not in background

    niri = read("modules/settings/NiriConfig.qml")
    assert 'path: "notifications.screenList"' in niri
    assert 'path: "osd.screenList"' in niri
    assert 'path: "notificationCenter.screenList"' not in niri
    assert 'path: "media.screenList"' not in niri
    assert 'title: Translation.tr("Desktop Widgets & Wallpapers")' not in niri
    assert "interactions.deadPixelWorkaround.enable" not in niri
    assert "closeConfirm.enabled" not in niri
    assert "overview.rows" not in niri
    assert "overview.showPreviews" not in niri
    assert "altSwitcher.compactStyle" not in niri
    assert "altSwitcher.enableAnimation" not in niri

    services = read("modules/settings/ServicesConfig.qml")
    assert "performance.compositorBlur" not in services
    assert "search.style" not in services

    edgebars = read("modules/settings/EdgebarsConfig.qml")
    assert "sidebar.edgeOpen.enable" not in edgebars

    abyss_style = read("modules/abyss/settings/AbyssStyleSettings.qml")
    assert "abyss.sidebars.hoverEnabled" not in abyss_style

    interface = read("modules/settings/InterfaceConfig.qml")
    assert "background.hideUpscaleNotification" not in interface
    assert "notifications.edgeMargin" not in interface
    assert "Alt-Tab Behavior & Animation" not in interface
    assert "Alt-Tab Appearance & Layout" not in interface
    assert "altSwitcher.useMostRecentFirst" not in interface
    assert "altSwitcher.preset" not in interface
    assert 'title: Translation.tr("On-screen display (OSD)")' in interface
    osd_idx = interface.index('title: Translation.tr("On-screen display (OSD)")')
    osd_window = interface[max(0, osd_idx - 120):osd_idx]
    assert 'visible: Config.options?.panelFamily !== "abyss"' not in osd_window, (
        "OSD section in InterfaceConfig.qml must stay visible in Abyss"
    )

    # Config.qml must preserve legacy schema keys so persisted user configs load cleanly
    config_qml = read("modules/common/Config.qml")
    for schema_key in (
        'property string layout: "English (US)"',
        "property bool pinnedOnStartup: true",
        "property bool keepOnTop: true",
        "property int defaultsMigratedVersion: 0",
        "migrateAlwaysEnabledQuickTools",
    ):
        assert schema_key in config_qml, f"Config.qml missing {schema_key!r}"

    defaults = json.loads(read("defaults/config.json"))
    assert defaults["osk"]["layout"] == "English (US)"
    assert defaults["osk"]["pinnedOnStartup"] is True
    assert defaults["osk"]["keepOnTop"] is True
    assert defaults["osk"]["defaultsMigratedVersion"] == 1
    assert defaults["modules"]["clipboard"] is True
    assert defaults["modules"]["onScreenKeyboard"] is True
    assert "abyssClipboard" in defaults["enabledPanels"]
    assert "iiOnScreenKeyboard" in defaults["enabledPanels"]


def check_qml_runtime() -> None:
    qml = r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: win
        width: 1120
        height: 820
        visible: true

        Loader {
            id: toolsLoader
            anchors.fill: parent
            source: "modules/settings/ToolsConfig.qml"
        }

        Loader {
            id: notifLoader
            anchors.fill: parent
            source: "modules/settings/InterfaceConfig.qml"
            visible: false
            onLoaded: {
                item.embedded = true
                item.activeSection = "notifications"
            }
        }

        Loader {
            id: oskLoader
            width: 820
            height: 300
            source: "modules/onScreenKeyboard/AbyssKeyboardContent.qml"
            onLoaded: {
                item.open = true
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function findByPredicate(item, pred) {
            if (!item) return null
            if (pred(item)) return item
            for (const c of item.children ?? []) {
                const hit = findByPredicate(c, pred)
                if (hit) return hit
            }
            return null
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(toolsLoader, "status", Loader.Ready, 5000)
                tryCompare(notifLoader, "status", Loader.Ready, 5000)
                tryCompare(oskLoader, "status", Loader.Ready, 5000)
                wait(120)
                const toolsPage = toolsLoader.item
                const notifPage = notifLoader.item
                const oskPopup = oskLoader.item

                // 1. Legacy persisted config was migrated automatically on load
                check(Config.options.osk.defaultsMigratedVersion === 1, "defaultsMigratedVersion not migrated")
                check(Config.options.osk.pinnedOnStartup === true, "pinnedOnStartup not migrated to true")
                check(Config.options.osk.keepOnTop === true, "keepOnTop not migrated to true")
                check(Config.options.modules.clipboard === true, "modules.clipboard not migrated to true")
                check(Config.options.modules.onScreenKeyboard === true, "modules.onScreenKeyboard not migrated to true")
                const panels = Array.from(Config.options.enabledPanels ?? [])
                check(panels.includes("abyssClipboard"), "abyssClipboard missing after migration")
                check(panels.includes("iiOnScreenKeyboard"), "iiOnScreenKeyboard missing after migration")

                // 2. ToolsConfig sub-tabs: Screen Recording vs Screen Snipping
                check(toolsPage.activeSection === "recording", "ToolsConfig should default to recording")
                const recCard = findByPredicate(toolsPage, i => i.title === "Screen recording")
                const fileCard = findByPredicate(toolsPage, i => i.title === "Recording File & Compression")
                const snipCard = findByPredicate(toolsPage, i => i.title === "Screen Snipping, OCR & Lens")
                check(recCard && recCard.visible, "Screen recording card must be visible on recording tab")
                check(fileCard && fileCard.visible, "Recording File & Compression card must be visible on recording tab")
                check(snipCard && !snipCard.visible, "Screen Snipping card must be hidden on recording tab")
                check(findByPredicate(toolsPage, i => i.title === "Clipboard, Keyboard & Quick Tools") === null,
                    "Clipboard, Keyboard & Quick Tools card must not exist")
                check(findByPredicate(toolsPage, i => i.title === "Bar capture shortcuts") === null,
                    "Bar capture shortcuts must not exist")

                toolsPage.activeSection = "snipping"
                wait(80)
                check(!recCard.visible && !fileCard.visible && snipCard.visible,
                    "Snipping sub-tab did not isolate Screen Snipping card")

                // Search routing and invalid section fallback
                toolsPage.activateSettingsSearchSection("Recording folder")
                check(toolsPage.activeSection === "recording", "Recording search did not route to recording")
                toolsPage.activateSettingsSearchSection("Screen Snipping, OCR & Lens")
                check(toolsPage.activeSection === "snipping", "Snipping search did not route to snipping")
                toolsPage.activeSection = "nonexistent"
                check(toolsPage.activeSection === "recording", "Invalid section did not normalize to recording")

                // 3. InterfaceConfig OSD section visible in Abyss
                notifLoader.visible = true
                wait(80)
                const osdSub = findByPredicate(notifPage, i => i.title === "On-screen display (OSD)")
                check(osdSub !== null && osdSub.visible, "OSD subsection must be visible in Abyss Notifications & Popups")
                const osdTimeout = findByPredicate(osdSub, i => i.text === "Timeout (ms)")
                check(osdTimeout !== null && osdTimeout.visible, "OSD Timeout (ms) control missing or hidden")
                osdTimeout.moved(2400)
                check(Config.options.osd.timeout === 2400, "OSD Timeout control did not update Config.options.osd.timeout")

                // 4. OSK Popup Layout integration (starting from legacy qwerty_full)
                check(oskPopup.pinned === true, "AbyssKeyboardContent must start pinned by default")
                const keys = findChild(oskPopup, "abyssKeyboardKeys")
                const layoutBtn = findChild(oskPopup, "oskLayout")
                const picker = findChild(oskPopup, "oskLayoutPicker")
                check(keys && layoutBtn && picker, "OSK popup layout controls missing")
                check(keys.activeLayoutName === "English (US)", "Legacy qwerty_full should resolve to English (US)")
                check(!picker.visible, "OSK layout picker should start closed")

                layoutBtn.clicked()
                wait(60)
                check(picker.visible, "Clicking oskLayout should open oskLayoutPicker")
                const ruBtn = findChild(oskPopup, "oskLayoutOption_RU")
                check(ruBtn !== null, "Russian layout option missing")
                ruBtn.clicked()
                wait(60)
                check(!picker.visible, "Selecting a layout should close oskLayoutPicker")
                check(keys.activeLayoutName === "Russian", "Active layout did not switch to Russian")
                check(Config.options.osk.layout === "Russian", "Selected layout did not persist to osk.layout")

                // Right-click altAction cycles to next layout without opening picker
                layoutBtn.altAction()
                wait(60)
                check(!picker.visible, "Cycling layout via altAction must keep picker closed")
                check(keys.activeLayoutName === "English (US)" && Config.options.osk.layout === "English (US)",
                    "altAction cycle did not wrap back to English (US)")

                // Boundary-size & HiDPI font-scale check (1.5x) on OSK layout picker
                Config.setNestedValue("appearance.typography.sizeScale", 1.5)
                layoutBtn.clicked()
                wait(80)
                check(picker.visible, "Picker failed to reopen at 1.5x font scale")
                const pickerRect15 = picker.mapToItem(oskPopup, 0, 0, picker.width, picker.height)
                check(pickerRect15.x >= 0 && pickerRect15.y >= 0
                    && pickerRect15.x + pickerRect15.width <= oskPopup.width + 1
                    && pickerRect15.y + pickerRect15.height <= oskPopup.height + 1,
                    "OSK layout picker overflowed bounds at 1.5x font scale")
                for (const optName of ["oskLayoutOption_US", "oskLayoutOption_DE", "oskLayoutOption_RU"]) {
                    const btn = findChild(oskPopup, optName)
                    check(btn !== null, "Missing picker option at 1.5x: " + optName)
                    const br = btn.mapToItem(picker, 0, 0, btn.width, btn.height)
                    check(br.x >= 0 && br.y >= 0 && br.x + br.width <= picker.width + 1 && br.y + br.height <= picker.height + 1,
                        "Picker option clipped inside oskLayoutPicker at 1.5x: " + optName)
                }
                // Clicking pin button must dismiss open layout picker
                const pinBtn = findChild(oskPopup, "oskPin")
                check(pinBtn !== null, "oskPin missing")
                pinBtn.clicked()
                wait(40)
                check(!picker.visible, "Clicking oskPin must dismiss open layout picker")
                Config.setNestedValue("appearance.typography.sizeScale", 1.0)

                // Closing OSK closes an open layout picker
                layoutBtn.clicked()
                wait(40)
                check(picker.visible, "Picker failed to reopen")
                oskPopup.open = false
                wait(40)
                check(!picker.visible, "Closing OSK must dismiss open layout picker")

                console.info("TOOLS_OSK_LEGACY_AUDIT_PASS")
            } catch (e) {
                console.error("TOOLS_OSK_LEGACY_AUDIT_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 100; running: true; onTriggered: test.runChecks() }
}
"""
    with tempfile.TemporaryDirectory(prefix="alis-tools-osk-audit-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(qml, encoding="utf-8")

        # Seed a legacy pre-patch config.json where quick tools were disabled and layout is legacy qwerty_full
        legacy_cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        legacy_cfg["panelFamily"] = "abyss"
        legacy_cfg["enabledPanels"] = ["abyssPerimeter", "iiNotificationPopupList"]
        legacy_cfg["modules"]["clipboard"] = False
        legacy_cfg["modules"]["onScreenKeyboard"] = False
        legacy_cfg["osk"] = {
            "layout": "qwerty_full",
            "pinnedOnStartup": False,
            "keepOnTop": False,
            "defaultsMigratedVersion": 0,
        }
        for sub in ("alis-framework/alis", "alis"):
            cfg_dir = folder / "config" / sub
            cfg_dir.mkdir(parents=True, exist_ok=True)
            (cfg_dir / "config.json").write_text(json.dumps(legacy_cfg), encoding="utf-8")

        with private_wayland(folder, isolate_xdg=False) as wl_env:
            if wl_env is None:
                print("SKIP: QML runtime audit requires private Wayland")
                return
            wl_env.update(
                QT_QUICK_BACKEND="software",
                XDG_CONFIG_HOME=str(folder / "config"),
                XDG_STATE_HOME=str(folder / "state"),
                XDG_CACHE_HOME=str(folder / "cache"),
            )
            res = run_qs(folder, wl_env, timeout=45)
        log = res.stdout + res.stderr
        if res.returncode or "TOOLS_OSK_LEGACY_AUDIT_PASS" not in log or any(
            err in log
            for err in (
                "TOOLS_OSK_LEGACY_AUDIT_FAIL",
                "ReferenceError:",
                "TypeError:",
                "Unable to assign",
                "Binding loop",
                "Failed to load configuration",
            )
        ):
            print(log[-6000:])
            raise SystemExit(1)


def main() -> None:
    check_migration_js()
    check_static_audit()
    check_qml_runtime()
    print("PASS: Tools sub-tabs, always-on quick tools migration, OSK popup layout, and legacy settings audit")


if __name__ == "__main__":
    main()
