#!/usr/bin/env python3
"""Silent JS + offscreen QML runtime test for the Abyss Dock module conversion."""
from __future__ import annotations

from pathlib import Path
import json
import re
import shutil
import subprocess
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]

JS_CHECKS = r"""
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");
const path = require("path");

const rootDir = process.cwd();
const loadJs = (rel) => {
    const src = fs.readFileSync(path.join(rootDir, rel), "utf8")
        .replace(/^\.pragma\s+library\s*$/m, "")
        .replace(/^\.import\s+.*$/gm, "");
    const ctx = vm.createContext({ Math, JSON, Number, Array, Set, Map, Object, String, Boolean, RegExp, parseInt, parseFloat, isNaN, isFinite });
    vm.runInContext(src, ctx);
    return ctx;
};

const L = loadJs("modules/abyss/looks/AbyssLayout.js");
const P = loadJs("modules/abyss/looks/AbyssLayoutPresets.js");

let checks = 0;
function check(cond, msg) {
    checks++;
    assert.ok(cond, msg);
}

// 1. Catalog, presets & Config default alignment
check(L.catalog.includes("dock"), "catalog must include dock");
check(L.CONFIGURABLE_MODULE_KINDS.includes("dock"), "CONFIGURABLE_MODULE_KINDS must include dock");
check(L.isCircleDetachedKind("dock") === false, "dock must detach as pill rather than circle");

const defDock = P.DEFAULT_MODULE_SETTINGS.dock;
check(defDock && defDock.height === 60 && defDock.iconSize === 35, "DEFAULT_MODULE_SETTINGS.dock dimensions mismatch");
for (const key of ["showDashboardButton", "showRunningApps", "monochromeIcons", "separatePinnedFromRunning", "notificationBadge", "smartIndicator", "showAllWindowDots", "showOnDesktop"]) {
    check(defDock[key] === true, `DEFAULT_MODULE_SETTINGS.dock.${key} must default to true`);
}
check(Array.isArray(defDock.pinnedApps) && defDock.pinnedApps.length === 0, "new Dock default pinnedApps must start empty []");
check(Array.isArray(P.BUILT_IN_PRESETS) && P.BUILT_IN_PRESETS.length === 3, "all 3 built-in presets present");
for (const preset of P.BUILT_IN_PRESETS) {
    const dockP = (preset.modules?.placements ?? []).find(it => it && it.kind === "dock");
    check(Boolean(dockP), `built-in preset ${preset.id} must include dock placement`);
    check(dockP.autoHidePushWindows === false, `built-in preset ${preset.id} dock must keep autoHidePushWindows=false`);
    if (preset.id === "builtin-island")
        check(dockP.detached === true, "builtin-island dock must be detached");
}

// 2. Legacy Dock -> Dock Module migration & opt-out & idempotency
const legacyCfg = L.legacyDockSnapshot({
    enabledPanels: ["abyssPerimeter", "abyssBar", "abyssDock"],
    dock: {
        enable: true,
        position: "left",
        height: 76,
        iconSize: 44,
        hoverToReveal: true,
        pinnedOnStartup: false,
        showOnDesktop: false,
        showDashboardButton: false,
        monochromeIcons: false,
        separatePinnedFromRunning: false,
        notificationBadge: false,
        smartIndicator: false,
        showAllWindowDots: false,
        maxIndicatorDots: 3,
        pinnedApps: ["firefox", "org.alis.Files"],
        hiddenPinnedApps: ["kitty"]
    }
});
const seed = L.normalize([{ id: "clock", kind: "clock", edge: "top", position: 0.5 }], "top");
const migrated = L.resolve({ autoDockModule: true, legacyDock: legacyCfg }, "eDP-1", seed);
const mDock = migrated.find(p => p.kind === "dock");
check(Boolean(mDock), "legacyDock migration must add dock placement");
check(mDock.edge === "left", "legacyDock migration must preserve edge position");
check(mDock.autoHide === true && mDock.autoHidePushWindows === false, "legacyDock autoHide must reflect hoverToReveal/!pinnedOnStartup");
check(mDock.settings.height === 76 && mDock.settings.iconSize === 44, "legacyDock height/iconSize preserved");
check(mDock.settings.showDashboardButton === false && mDock.settings.monochromeIcons === false && mDock.settings.showOnDesktop === false, "legacyDock visual toggles preserved");
check(mDock.settings.maxIndicatorDots === 3, "legacyDock maxIndicatorDots preserved");
check(JSON.stringify(mDock.settings.pinnedApps) === JSON.stringify(["firefox", "org.alis.Files"]), "legacyDock pinnedApps preserved");
check(JSON.stringify(mDock.settings.hiddenPinnedApps) === JSON.stringify(["kitty"]), "legacyDock hiddenPinnedApps preserved");

const disabledLegacy = L.resolve({ autoDockModule: true, legacyDock: Object.assign({}, legacyCfg, { enabled: false }) }, "eDP-1", seed);
check(!disabledLegacy.some(p => p.kind === "dock"), "legacyDock.enabled === false must opt out of auto-migration");

const alreadyMigrated = L.resolve({ autoDockModule: true, dockModuleMigrated: true, configured: true, placements: seed, legacyDock: legacyCfg }, "eDP-1", seed);
check(!alreadyMigrated.some(p => p.kind === "dock"), "migrated config with removed dock must not resurrect legacy dock");

// 3. Two independent Docks: isolated pinnedApps, resetModuleSettings preserves pins, min/default/max geometry
const dock1 = {
    id: "dock-1", kind: "dock", edge: "bottom", position: 0.5, alignment: "center", enabled: true,
    settings: L.normalizeModuleSettingsForKind("dock", { height: 40, iconSize: 20, showRunningApps: true, pinnedApps: ["firefox"], hiddenPinnedApps: ["steam"] })
};
const dock2 = {
    id: "dock-2", kind: "dock", edge: "right", position: 0.5, alignment: "center", enabled: true,
    settings: L.normalizeModuleSettingsForKind("dock", { height: 100, iconSize: 60, showRunningApps: false, pinnedApps: [] })
};
const baseOpts = { configured: true, dockModuleMigrated: true, placements: [dock1, dock2] };
const patch2 = L.updatePlacementSettings(baseOpts, "eDP-1", "dock-2", { pinnedApps: ["kitty", "code"], height: 84 }, []);
check(Boolean(patch2) && Array.isArray(patch2["abyss.modules.placements"]), "updatePlacementSettings must produce patch");
const p1After = patch2["abyss.modules.placements"].find(p => p.id === "dock-1");
const p2After = patch2["abyss.modules.placements"].find(p => p.id === "dock-2");
check(JSON.stringify(p1After.settings.pinnedApps) === JSON.stringify(["firefox"]), "updating dock-2 must not mutate dock-1 pinnedApps");
check(JSON.stringify(p2After.settings.pinnedApps) === JSON.stringify(["kitty", "code"]) && p2After.settings.height === 84, "dock-2 pinnedApps/height updated");

const resetRes = L.checkedBatch(patch2["abyss.modules.placements"], ["dock-1"], "resetModuleSettings", null, 1920, 1080, { editing: true }, 1);
check(!resetRes.rejected, "resetModuleSettings on dock-1 must succeed");
const p1Reset = resetRes.placements.find(p => p.id === "dock-1");
check(p1Reset.settings.height === undefined && JSON.stringify(p1Reset.settings.pinnedApps) === JSON.stringify(["firefox"]) && JSON.stringify(p1Reset.settings.hiddenPinnedApps) === JSON.stringify(["steam"]), "resetModuleSettings preserves pinnedApps and hiddenPinnedApps");

check(L.dockSlotSize(dock1, {}) === 34, "min clamp dockSlotSize(40, 20) === 34");
check(L.dockSlotSize({ settings: { height: 60, iconSize: 35 } }, {}) === 50, "default dockSlotSize(60, 35) === 50");
check(L.dockSlotSize(dock2, {}) === 90, "max clamp dockSlotSize(100, 60) === 90");

for (const edge of ["top", "bottom", "left", "right"]) {
    const g = L.geometry([Object.assign({}, dock2, { edge })], 1920, 1080, { editing: true }, 1);
    check(g.length === 1 && !g[0].capacityConflict, `dock geometry succeeds on ${edge}`);
    const horiz = edge === "top" || edge === "bottom";
    check((horiz ? g[0].content.height : g[0].content.width) === 90, `dock cross dimension follows dockSlotSize=90 on ${edge}`);
}

const gIsland = L.geometry([Object.assign({}, dock1, { detached: true })], 1920, 1080, { editing: true }, 1);
check(gIsland.length === 1 && gIsland[0].detached === true && !gIsland[0].capacityConflict, "dock detached Island geometry valid");

const gCw = L.geometry([Object.assign({}, dock1, { cornerWrap: true, wrapCorner: "bottomLeft" })], 1920, 1080, { editing: true }, 1);
check(gCw.length === 1 && gCw[0].cornerWrap === true && !gCw[0].capacityConflict, "dock cornerWrap geometry valid");

// 4. outputLayouts legacy profile migration via 6th legacyDock arg + hiddenPinnedApps preservation
const unmigratedOutOpts = {
    configured: true,
    autoDockModule: true,
    outputLayouts: [
        {
            outputName: "eDP-1",
            placements: [{ id: "clock", kind: "clock", edge: "top", position: 0.5, alignment: "center", enabled: true }]
        }
    ]
};
const outPatch1 = L.updatePlacementSettings(
    unmigratedOutOpts,
    "eDP-1",
    "dock",
    { pinnedApps: ["firefox", "org.alis.Files", "chromium"] },
    [],
    legacyCfg
);
check(Boolean(outPatch1) && Array.isArray(outPatch1["abyss.modules.outputLayouts"]),
    "updatePlacementSettings must return outputLayouts patch for migrated output profile");
const edpProfile1 = outPatch1["abyss.modules.outputLayouts"].find(p => p && p.outputName === "eDP-1");
check(Boolean(edpProfile1) && edpProfile1.dockModuleMigrated === true,
    "outputLayouts patch must record dockModuleMigrated=true");
const edpDock1 = edpProfile1.placements.find(p => p && p.id === "dock");
check(Boolean(edpDock1) && JSON.stringify(edpDock1.settings.pinnedApps) === JSON.stringify(["firefox", "org.alis.Files", "chromium"]),
    "outputLayouts patch must persist pinnedApps including newly pinned app");
check(JSON.stringify(edpDock1.settings.hiddenPinnedApps) === JSON.stringify(["kitty"]),
    "omitting hiddenPinnedApps in settingsPatch must preserve existing hiddenPinnedApps");

// 5. Qt-sequence-like (non-Array) list proxies in normalizeModuleSettingsForKind & legacyDockSnapshot
const qtSeqSettings = L.normalizeModuleSettingsForKind("dock", {
    height: 60,
    pinnedApps: { 0: "firefox", 1: "kitty", length: 2 },
    hiddenPinnedApps: { 0: "steam", length: 1 }
});
check(Array.isArray(qtSeqSettings?.pinnedApps) && JSON.stringify(qtSeqSettings.pinnedApps) === JSON.stringify(["firefox", "kitty"]),
    "normalizeModuleSettingsForKind must preserve Qt-sequence-like pinnedApps");
check(Array.isArray(qtSeqSettings?.hiddenPinnedApps) && JSON.stringify(qtSeqSettings.hiddenPinnedApps) === JSON.stringify(["steam"]),
    "normalizeModuleSettingsForKind must preserve Qt-sequence-like hiddenPinnedApps");
const qtSeqLegacy = L.legacyDockSnapshot({
    enabledPanels: { 0: "abyssDock", length: 1 },
    dock: {
        enable: true,
        pinnedApps: { 0: "firefox", 1: "kitty", length: 2 },
        hiddenPinnedApps: { 0: "steam", length: 1 },
        screenList: { 0: "eDP-1", length: 1 }
    }
});
check(qtSeqLegacy.enabled === true
    && JSON.stringify(qtSeqLegacy.pinnedApps) === JSON.stringify(["firefox", "kitty"])
    && JSON.stringify(qtSeqLegacy.hiddenPinnedApps) === JSON.stringify(["steam"])
    && JSON.stringify(qtSeqLegacy.screenList) === JSON.stringify(["eDP-1"]),
    "legacyDockSnapshot must preserve Qt-sequence-like arrays");

console.log("ABYSS_DOCK_MODULE_JS_PASS", checks);
"""

QML_HARNESS = r'''//@ pragma ShellId alis-dock-module-runtime-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dock
import qs.modules.abyss.bar
import qs.modules.abyss.content
import "modules/abyss/looks/AbyssLayout.js" as ModuleLayout
import "modules/settings"

ShellRoot {
    id: root
    property int checks: 0
    property var committed1: null
    property var committed2: null
    property bool hidePopupCalledOn2: false

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.shellEntryReady = true
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1200
        implicitHeight: 700
        color: "#11161c"

        Item {
            id: anchorHost
            anchors.fill: parent

            AbyssDockContent {
                id: dock1
                x: 20; y: 20
                outputName: "TEST-1"
                edge: "bottom"
                vertical: false
                contentRotation: 0
                modulePlacementId: "dock-1"
                editing: false
                menuAnchorRoot: anchorHost
                moduleSettings: ({
                    height: 40,
                    iconSize: 20,
                    showRunningApps: true,
                    showDashboardButton: true,
                    monochromeIcons: true,
                    separatePinnedFromRunning: false,
                    notificationBadge: true,
                    smartIndicator: true,
                    showAllWindowDots: true,
                    maxIndicatorDots: 5,
                    showOnDesktop: true,
                    pinnedApps: ["firefox"],
                    hiddenPinnedApps: []
                })
                onCommitPinnedApps: function(nextP, nextH) {
                    root.committed1 = { p: nextP, h: nextH }
                    const copy = Object.assign({}, dock1.moduleSettings, { pinnedApps: nextP })
                    if (nextH !== undefined) copy.hiddenPinnedApps = nextH
                    dock1.moduleSettings = copy
                }
            }

            AbyssDockContent {
                id: dock2
                x: 20; y: 120
                outputName: "TEST-1"
                edge: "left"
                vertical: false
                contentRotation: -90
                modulePlacementId: "dock-2"
                editing: false
                menuAnchorRoot: anchorHost
                moduleSettings: ({
                    height: 100,
                    iconSize: 60,
                    showRunningApps: false,
                    showDashboardButton: false,
                    monochromeIcons: false,
                    separatePinnedFromRunning: true,
                    notificationBadge: false,
                    smartIndicator: false,
                    showAllWindowDots: false,
                    maxIndicatorDots: 2,
                    showOnDesktop: false,
                    pinnedApps: ["org.alis.Files"],
                    hiddenPinnedApps: []
                })
                onCommitPinnedApps: function(nextP, nextH) {
                    root.committed2 = { p: nextP, h: nextH }
                    const copy = Object.assign({}, dock2.moduleSettings, { pinnedApps: nextP })
                    if (nextH !== undefined) copy.hiddenPinnedApps = nextH
                    dock2.moduleSettings = copy
                }
            }

            AbyssBarModule {
                id: realDockModule
                x: 20; y: 260
                width: 480; height: 60
                kind: "dock"
                outputName: "TEST-1"
                attachedEdge: "bottom"
                placementId: "dock"
                dockMenuAnchorRoot: win
                readonly property var _resolvedPlacements: {
                    void Config.revision
                    return ModuleLayout.resolve(
                        Config.options?.abyss?.modules,
                        "TEST-1",
                        [],
                        ModuleLayout.legacyDockSnapshot(Config.options))
                }
                moduleSettings: {
                    const entry = _resolvedPlacements.find(p => p && p.id === "dock")
                    return entry?.settings ?? null
                }
                onCommitDockPinnedApps: (placementId, nextPinned, nextHidden) => {
                    const settingsPatch = { pinnedApps: nextPinned }
                    if (nextHidden !== undefined)
                        settingsPatch.hiddenPinnedApps = nextHidden
                    const patch = ModuleLayout.updatePlacementSettings(
                        Config.options?.abyss?.modules,
                        "TEST-1",
                        placementId,
                        settingsPatch,
                        realDockModule._resolvedPlacements,
                        ModuleLayout.legacyDockSnapshot(Config.options))
                    if (patch)
                        Config.setNestedValues(patch)
                }
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function makeToplevel(winId, appId, title, activated) {
            return {
                appId: appId,
                title: title || appId,
                activated: Boolean(activated),
                niriWindowId: winId,
                _sourceKey: "niri:" + winId,
                activate: function() {},
                close: function() {}
            }
        }

        function installFakeApps() {
            const fakeApps = [
                { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "firefox", command: ["firefox"] },
                { id: "kitty", name: "Kitty", icon: "kitty", startupClass: "kitty", command: ["kitty"] },
                { id: "org.alis.Files", name: "Alis Files", icon: "folder", startupClass: "org.alis.Files", command: ["alis-files"] },
                { id: "chromium", name: "Chromium", icon: "chromium", startupClass: "chromium", command: ["chromium"] }
            ]
            AppSearch._cachedList = fakeApps
            const scMap = {}, ebMap = {}, idMap = {}
            for (const entry of fakeApps) {
                scMap[entry.startupClass.toLowerCase()] = entry
                ebMap[entry.command[0].toLowerCase()] = entry
                idMap[entry.id.toLowerCase()] = entry
            }
            AppSearch._startupClassMap = scMap
            AppSearch._execBasenameMap = ebMap
            AppSearch._desktopIdStemMap = idMap
        }

        function findListView(item) {
            if (!item) return null
            if (item.orientation !== undefined && item.layoutDirection !== undefined && item.model !== undefined)
                return item
            for (const c of (item.children ?? [])) {
                const r = findListView(c)
                if (r) return r
            }
            return null
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 4000)
                installFakeApps()
                CompositorService.isNiri = true
                CompositorService.sortedToplevels = [
                    makeToplevel(101, "org.alis.Files", "Files 1", true),
                    makeToplevel(102, "org.alis.Files", "Files 2", false),
                    makeToplevel(103, "org.alis.Files", "Files 3", false),
                    makeToplevel(201, "chromium", "Chromium", false)
                ]
                dock1.appContent._doRebuildDockItems()
                dock2.appContent._doRebuildDockItems()
                wait(40)

                // Check min/max independent sizing
                root.check(dock1.appContent.effectiveSlotSize === 34, "dock1 min slotSize expected 34, got " + dock1.appContent.effectiveSlotSize)
                root.check(dock2.appContent.effectiveSlotSize === 90, "dock2 max slotSize expected 90, got " + dock2.appContent.effectiveSlotSize)
                root.check(dock1.appContent.effectiveShowDashboardButton === true, "dock1 dashboard toggle mismatch")
                root.check(dock2.appContent.effectiveShowDashboardButton === false, "dock2 dashboard toggle mismatch")
                root.check(dock1.appContent.effectiveMonochromeIcons === true && dock2.appContent.effectiveMonochromeIcons === false, "monochromeIcons per-dock mismatch")
                root.check(dock1.appContent.effectiveMaxIndicatorDots === 5 && dock2.appContent.effectiveMaxIndicatorDots === 2, "maxIndicatorDots per-dock mismatch")

                // Check showRunningApps: dock1 shows firefox + SEPARATOR + org.alis.Files + chromium; dock2 shows ONLY org.alis.Files with live toplevels & zero SEPARATOR
                const ids1 = dock1.appContent.dockItems.map(i => i.appId)
                const ids2 = dock2.appContent.dockItems.map(i => i.appId)
                root.check(ids1.includes("firefox") && ids1.includes("SEPARATOR") && ids1.includes("org.alis.files") && ids1.includes("chromium"),
                    "dock1 expected pinned + separator + running apps, got " + JSON.stringify(ids1))
                root.check(ids2.length === 1 && ids2[0] === "org.alis.files",
                    "dock2 with showRunningApps=false must show ONLY pinned running app without unpinned chromium or separator, got " + JSON.stringify(ids2))
                root.check((dock2.appContent.dockItems[0].toplevels?.length ?? 0) === 3,
                    "dock2 pinned app must keep live window toplevels when showRunningApps=false")

                // Check per-dock pin commit isolation
                dock2.appContent.setPinnedApps(["org.alis.Files", "kitty"], [])
                root.check(root.committed2 !== null && root.committed1 === null, "mutating dock2 pins must only invoke dock2 callback")
                tryVerify(() => dock2.appContent.dockItems.some(i => i.appId === "kitty"), 2000)
                const ids2After = dock2.appContent.dockItems.map(i => i.appId)
                root.check(ids2After.includes("kitty") && ids2After.includes("org.alis.files") && !ids2After.includes("chromium"),
                    "dock2 pinned kitty cleanly without leaking unpinned chromium: " + JSON.stringify(ids2After))
                root.check(!dock1.appContent.dockItems.some(i => i.appId === "kitty"), "dock1 must not receive dock2 pin changes")

                // Check empty 2nd dock in edit mode renders compact placeholder instead of 0px
                dock2.moduleSettings = Object.assign({}, dock2.moduleSettings, { pinnedApps: [] })
                dock2.editing = true
                dock2.appContent._doRebuildDockItems()
                wait(20)
                root.check(dock2.appContent.dockItems.length === 0 && dock2.showEmptyPlaceholder === true && dock2.desiredSpan === 96,
                    "empty Dock in Edit Mode must render 96px placeholder, got desiredSpan=" + dock2.desiredSpan)

                // Check Left-edge RTL reversal on ListView
                const lv1 = findListView(dock1.appContent)
                const lv2 = findListView(dock2.appContent)
                root.check(lv1 !== null && lv2 !== null, "DockApps must own ListView")
                root.check(dock1.appContent.rtl === false && lv1.layoutDirection === Qt.LeftToRight, "bottom dock keeps LeftToRight")
                root.check(dock2.appContent.rtl === true && lv2.layoutDirection === Qt.RightToLeft, "left-rotated dock uses RightToLeft")

                // Check dockAppMenu module ID isolation
                dock1.openAppMenu([{ text: "Launch", action: () => {} }], 10, 10, "app-firefox", false)
                root.check(GlobalStates.abyssPopupKind === "dockAppMenu" && GlobalStates.abyssDockMenuModuleId === "dock-1",
                    "openAppMenu must record abyssDockMenuModuleId=dock-1")
                dock2.closeAppMenu()
                root.check(GlobalStates.abyssPopupKind === "dockAppMenu" && GlobalStates.abyssDockMenuModuleId === "dock-1",
                    "dock2.closeAppMenu must NOT dismiss dock1 menu")
                dock1.closeAppMenu()
                root.check(GlobalStates.abyssPopupKind === "" && GlobalStates.abyssDockMenuModuleId === "",
                    "dock1.closeAppMenu must clear dockAppMenu state cleanly")

                // Check Settings page 22 retirement via SettingsPageRegistry
                root.check(SettingsPageRegistry.panelsPageIndex === 23, "panelsPageIndex must be 23")
                root.check(SettingsPageRegistryData.legacyHiddenIndexes.includes(22), "legacyHiddenIndexes must include 22")
                root.check(SettingsPageRegistry.safePageIndex(22) === 23, "safePageIndex(22) must redirect to 23")
                root.check(SettingsPageRegistry.pages[22] === null, "SettingsPageRegistry.pages[22] must be null")

                // End-to-end AbyssBarModule -> Config.setNestedValues -> disk persistence & Window/Item anchor unwrap
                tryVerify(() => Boolean(realDockModule.feature?.appContent), 3000)
                const realDockContent = realDockModule.feature
                const realApps = realDockContent.appContent
                realApps._doRebuildDockItems()
                wait(40)
                const realInitialIds = realApps.dockItems.filter(i => i.pinned).map(i => i.appId)
                root.check(realInitialIds.includes("firefox") && realInitialIds.includes("org.alis.files"),
                    "realDockModule must migrate legacy dock pins initially, got " + JSON.stringify(realInitialIds))

                // Verify Window anchor unwrap (dockMenuAnchorRoot: win) & QQuickItem anchor (anchorHost)
                realDockContent.openAppMenu([{ text: "Pin", action: () => {} }], 12, 12, "app-chromium", false)
                root.check(GlobalStates.abyssPopupKind === "dockAppMenu" && GlobalStates.abyssDockMenuModuleId === "dock",
                    "openAppMenu with FloatingWindow anchor must succeed cleanly")
                realDockContent.closeAppMenu()
                realDockModule.dockMenuAnchorRoot = anchorHost
                realDockContent.openAppMenu([{ text: "Pin", action: () => {} }], 12, 12, "app-chromium", false)
                root.check(GlobalStates.abyssPopupKind === "dockAppMenu" && GlobalStates.abyssDockMenuModuleId === "dock",
                    "openAppMenu with Item anchor must succeed cleanly")
                realDockContent.closeAppMenu()

                // Pin chromium through 2-arg DockApps -> 3-arg AbyssBarModule bridge
                realApps.setPinnedApps(["firefox", "org.alis.Files", "chromium"], undefined)
                wait(220)
                realApps._doRebuildDockItems()
                wait(40)
                const realPinnedAfter = realApps.dockItems.filter(i => i.pinned).map(i => i.appId)
                root.check(realPinnedAfter.includes("chromium"),
                    "chromium must persist as pinned without auto-revert, got " + JSON.stringify(realPinnedAfter))
                const liveProf1 = Array.from(Config.options?.abyss?.modules?.outputLayouts ?? []).find(p => p && p.outputName === "TEST-1")
                const liveDock1 = Array.from(liveProf1?.placements ?? []).find(p => p && p.id === "dock")
                const liveHidden1 = ModuleLayout.toListArray(liveDock1?.settings?.hiddenPinnedApps)
                root.check(liveProf1?.dockModuleMigrated === true && Array.isArray(liveHidden1)
                    && JSON.stringify(liveHidden1) === JSON.stringify(["steam"]),
                    "pinning must set dockModuleMigrated=true and preserve hiddenPinnedApps=[\"steam\"]")

                // Unpin chromium, confirm unpin works & preserves hiddenPinnedApps, then re-pin for disk check
                realApps.setPinnedApps(["firefox", "org.alis.Files"], undefined)
                wait(220)
                realApps._doRebuildDockItems()
                wait(40)
                const realUnpinnedAfter = realApps.dockItems.filter(i => i.pinned).map(i => i.appId)
                root.check(!realUnpinnedAfter.includes("chromium"),
                    "unpinning chromium must persist, got " + JSON.stringify(realUnpinnedAfter))

                realApps.setPinnedApps(["firefox", "org.alis.Files", "chromium"], undefined)
                Config.flushWrites()
                wait(220)
                console.info("DOCK_CFG_PATH=" + Config.filePath)

                console.info("ABYSS_DOCK_MODULE_RUNTIME_PASS", "checks=" + root.checks)
            } catch (err) {
                console.error("ABYSS_DOCK_MODULE_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 60
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def test_static_contracts() -> None:
    assert not (ROOT / "modules/settings/DockConfig.qml").exists(), "DockConfig.qml must stay removed"
    qmldir = (ROOT / "modules/settings/qmldir").read_text(encoding="utf-8")
    assert "DockConfig" not in qmldir

    editor = (ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    dock_col = editor.split("id: dockModuleSettingsCol", 1)[1].split("// ── P", 1)[0]
    for label in (
        "Height",
        "Icon size",
        "Max window dots",
        "Show running apps",
        "Show on desktop",
        "Show Dashboard icon",
        "Tint app icons",
        "Separate pinned & running",
        "Notification badges",
        "Highlight focused window",
        "Dots for inactive apps",
    ):
        assert f'Translation.tr("{label}")' in dock_col, f"Missing {label!r} in Dock module settings"
    for forbidden in ("dock.position", "Pinned apps", "Add applications", 'Translation.tr("Position")'):
        assert forbidden not in dock_col, f"Retired control {forbidden!r} must not appear in Dock module settings"

    media_col = editor.split("// ── Media ──", 1)[1].split("// ── Workspaces ──", 1)[0]
    assert 'Config.options?.media?.filterDuplicatePlayers' in media_col
    assert 'Config.setNestedValue("media.filterDuplicatePlayers"' in media_col
    assert 'kind === "dock"' in editor.split("function add(kind)", 1)[1].split("if (draft.length >= 24)", 1)[0] or "if (kind === \"dock\")" in editor
    assert "preservedPins" in editor.split("function applyPreset(preset)", 1)[1].split("function saveCurrentPreset(", 1)[0]

    registry = (ROOT / "modules/settings/SettingsPageRegistry.qml").read_text(encoding="utf-8")
    assert 'normalizedKey === "dock"' in registry and "openAbyssLayoutEditor()" in registry
    print("ABYSS_DOCK_MODULE_STATIC_PASS")


def test_js() -> None:
    res = subprocess.run(["node", "-e", JS_CHECKS], cwd=ROOT, capture_output=True, text=True)
    if res.returncode != 0 or "ABYSS_DOCK_MODULE_JS_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr)
        raise SystemExit(1)
    print(res.stdout.strip())


def test_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return
    with tempfile.TemporaryDirectory(prefix="alis-dock-module-rt-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["shellUpdates"]["enabled"] = False
        cfg["dock"]["pinnedApps"] = ["firefox", "org.alis.Files"]
        cfg["dock"]["hiddenPinnedApps"] = ["steam"]
        cfg["abyss"]["modules"]["outputLayouts"] = [
            {
                "outputName": "TEST-1",
                "placements": [
                    {"id": "clock", "kind": "clock", "edge": "top", "position": 0.5, "alignment": "center", "enabled": True}
                ],
            }
        ]
        apps_dir = folder / "data/applications"
        apps_dir.mkdir(parents=True, exist_ok=True)
        for app_id, app_name, exec_cmd in (
            ("firefox", "Firefox", "firefox"),
            ("kitty", "Kitty", "kitty"),
            ("org.alis.Files", "Alis Files", "alis-files"),
            ("chromium", "Chromium", "chromium"),
        ):
            (apps_dir / f"{app_id}.desktop").write_text(
                f"[Desktop Entry]\nType=Application\nName={app_name}\nExec={exec_cmd}\nStartupWMClass={app_id}\nIcon=folder\n",
                encoding="utf-8",
            )
        for rel_cfg in ("config/alis/config.json", "config/alis-framework/alis/config.json"):
            cfg_path = folder / rel_cfg
            cfg_path.parent.mkdir(parents=True, exist_ok=True)
            cfg_path.write_text(json.dumps(cfg), encoding="utf-8")

        with private_wayland(folder) as wl_env:
            if not wl_env or wl_env.get("QT_QPA_PLATFORM") == "offscreen":
                print("SKIP: virtual Wayland compositor unavailable")
                return
            env = dict(wl_env, HOME=str(folder), QS_CONFIG_PATH=str(folder))
            res = run_qs(folder, env, timeout=25)
        out = (res.stdout or "") + "\n" + (res.stderr or "")
        if (
            res.returncode != 0
            or "ABYSS_DOCK_MODULE_RUNTIME_PASS" not in out
            or re.search(r"ABYSS_DOCK_MODULE_RUNTIME_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type", out)
        ):
            print(out)
            raise SystemExit(1)
        m_cfg = re.search(r"DOCK_CFG_PATH=(.+)", out)
        assert m_cfg, "DOCK_CFG_PATH not printed"
        saved_cfg = json.loads(Path(m_cfg.group(1).strip()).read_text(encoding="utf-8"))
        saved_prof = next(
            (p for p in saved_cfg.get("abyss", {}).get("modules", {}).get("outputLayouts", []) if isinstance(p, dict) and p.get("outputName") == "TEST-1"),
            None,
        )
        assert saved_prof and saved_prof.get("dockModuleMigrated") is True, f"disk profile not migrated: {saved_prof}"
        saved_dock = next((p for p in saved_prof.get("placements", []) if isinstance(p, dict) and p.get("id") == "dock"), None)
        assert saved_dock and saved_dock.get("settings", {}).get("pinnedApps") == ["firefox", "org.alis.Files", "chromium"], f"disk pinnedApps mismatch: {saved_dock}"
        assert saved_dock.get("settings", {}).get("hiddenPinnedApps") == ["steam"], f"disk hiddenPinnedApps mismatch: {saved_dock}"
        for line in out.splitlines():
            if "ABYSS_DOCK_MODULE_RUNTIME_PASS" in line:
                print(line.strip())
                break


def main() -> None:
    test_static_contracts()
    test_js()
    test_runtime()


if __name__ == "__main__":
    main()
