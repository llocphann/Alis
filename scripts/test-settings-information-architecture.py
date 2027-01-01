#!/usr/bin/env python3
"""Regression contract for v11 intent-based Settings navigation and ownership."""

import re, json, subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def require(source: str, token: str, name: str) -> None:
    if token not in source:
        raise SystemExit(f"{name}: missing {token!r}")


def forbid(source: str, token: str, name: str) -> None:
    if token in source:
        raise SystemExit(f"{name}: duplicate/retired {token!r}")


def main() -> None:
    data = read("modules/settings/SettingsPageRegistryData.qml")
    registry = read("modules/settings/SettingsPageRegistry.qml")
    arrangement = read("modules/settings/SettingsArrangement.qml")
    group_block = data.split("readonly property var defaultCategories: [", 1)[1].split(
        "readonly property var _arrangement:", 1
    )[0]
    expression = "[" + group_block.strip()
    program = "const Config={options:{panelFamily:'abyss'}};const Translation={tr:v=>v};console.log(JSON.stringify(" + expression + "))"
    groups = json.loads(subprocess.check_output(["node", "-e", program], text=True))
    groups = [group for group in groups if group["pages"]]
    labels = [group["label"] for group in groups]
    assert labels == [
        "Edges", "Companion & AI", "Appearance", "Panels", "Display & Input", "System & Power", "Integrations", "Applications", "Capture"
    ], labels
    page_indices = [index for group in groups for index in group["pages"]]
    assert len(page_indices) == len(set(page_indices)), "duplicate default page"
    excluded = {0, 5, 8, 9, 10, 11, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 26, 27, 28, 30, 31, 32, 34, 35, 36}
    expected = set(range(42)) - excluded
    assert set(page_indices) == expected
    assert next(group for group in groups if group["label"] == "Edges")["pages"] == [2, 33]
    assert next(group for group in groups if group["label"] == "Companion & AI")["pages"] == [37, 24]
    assert next(group for group in groups if group["label"] == "Panels")["pages"] == [23, 41, 29]
    assert next(group for group in groups if group["label"] == "Display & Input")["pages"] == [12]
    assert next(group for group in groups if group["label"] == "System & Power")["pages"] == [1, 7, 40]
    assert next(group for group in groups if group["label"] == "Capture")["pages"] == [6]
    for retired_companion_tok in ("Finn", "Moby", "Raya", "Chomp", "wardrobe", "Check-ins"):
        forbid(data, retired_companion_tok, "streamlined Companion registry copy")
    require(data, '{ id: "shell", label: Translation.tr("EDGES"), pages: [2, 33] }', "irisClusters edges split")
    require(data, '{ id: "companion-ai", label: Translation.tr("COMPANION & AI"), pages: [37, 24] }', "irisClusters companion-ai")
    require(data, '{ id: "tools", label: Translation.tr("APPS & CAPTURE"), pages: [39, 38, 6] }', "irisClusters apps & capture")

    nav_js = read("modules/settings/SettingsNavigation.js")
    nav_driver = nav_js + r"""
const assert = require("assert");
assert.strictEqual(SCHEMA_VERSION, 22);
const defaults = [
    { label: "Edges", pages: [2, 33] },
    { label: "Companion & AI", pages: [37, 24] },
    { label: "Appearance", pages: [4, 3, 25] },
    { label: "Panels", pages: [23, 41, 29] },
    { label: "Display & Input", pages: [12] },
    { label: "System & Power", pages: [1, 7, 40] },
    { label: "Integrations", pages: [38] },
    { label: "Applications", pages: [39] },
    { label: "Capture", pages: [6] }
];
const retired = [0, 5, 8, 9, 10, 11, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 26, 27, 28, 30, 31, 32, 34, 35, 36];
const groupByLabel = (res, lbl) => res.groups.find(g => g.label === lbl);

// Fresh state includes Edges [2, 33], Companion & AI [37, 24], Edgebars & Corners (41) and Overview (29) in Panels
const resFresh = arrange("", defaults, 42, retired);
assert.strictEqual(resFresh.version, 22);
assert.deepStrictEqual(groupByLabel(resFresh, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resFresh, "Companion & AI").pages, [37, 24]);
assert.deepStrictEqual(groupByLabel(resFresh, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(groupByLabel(resFresh, "Display & Input").pages, [12]);
assert.deepStrictEqual(groupByLabel(resFresh, "System & Power").pages, [1, 7, 40]);
assert.deepStrictEqual(groupByLabel(resFresh, "Capture").pages, [6]);
assert(!resFresh.groups.flatMap(g => g.pages).includes(22), "Retired Dock slot 22 must stay out");
assert(!resFresh.groups.flatMap(g => g.pages).includes(10), "Retired Shell & Interface slot 10 must stay out");
assert(!resFresh.groups.flatMap(g => g.pages).includes(11), "Retired Waffle slot 11 must stay out");
assert(!resFresh.groups.flatMap(g => g.pages).includes(16), "Retired Dashboard Settings slot 16 must stay out");

// Pre-v14 saved state with "Abyss" label, retired 9/10/11/14/15, old hidden 16, 33 in Display & Windows
const rawV13 = JSON.stringify({
    version: 13,
    groups: [
        { label: "Abyss", pages: [2, 37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23, 16] },
        { label: "Display & Windows", pages: [15, 33, 12, 14, 10, 11] },
        { label: "System & Power", pages: [1, 7] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools & Shortcuts", pages: [6, 9] }
    ],
    hidden: [7, 9, 11, 14, 15, 16],
    names: { "12": "My Displays" }
});
const resV13 = arrange(rawV13, defaults, 42, [0, 5, 8, 13, 16, 17, 18, 19, 20, 21, 26, 27, 28, 30, 31, 32, 34, 35, 36]);
assert.strictEqual(resV13.version, 22);
assert.deepStrictEqual(groupByLabel(resV13, "Display & Input").pages, [12]);
assert.deepStrictEqual(groupByLabel(resV13, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV13, "Companion & AI").pages, [37, 24]);
assert.strictEqual(resV13.groups.findIndex(g => g.label === "Companion & AI"), resV13.groups.findIndex(g => g.label === "Edges") + 1);
assert.deepStrictEqual(groupByLabel(resV13, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(groupByLabel(resV13, "System & Power").pages, [1, 40]);
assert.deepStrictEqual(groupByLabel(resV13, "Capture").pages, [6]);
assert(!groupByLabel(resV13, "Tools & Shortcuts"), "Pre-v15 Tools & Shortcuts label should migrate to Capture");
const allV13Pages = resV13.groups.flatMap(g => g.pages);
for (const r of [9, 10, 11, 14, 15, 16]) {
    assert(!allV13Pages.includes(r), "Retired page " + r + " leaked into groups");
    assert(!resV13.hidden.includes(r), "Retired page " + r + " leaked into hidden");
}
assert.deepStrictEqual(resV13.hidden, [7]);
assert.deepStrictEqual(resV13.names, { "12": "My Displays" });

// v14 saved state with custom group + legacy Tools & Shortcuts + slots 10/11 migrates cleanly to v22
const rawV14Custom = JSON.stringify({
    version: 14,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33, 37, 24] },
        { label: "Appearance", pages: [4, 25] },
        { label: "Panels & Dock", pages: [22, 23, 11] },
        { label: "Display & Windows", pages: [12] },
        { label: "Custom Shell", pages: [3, 10] },
        { label: "System & Power", pages: [1, 7] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools & Shortcuts", pages: [6, 9] }
    ],
    hidden: []
});
const resV14 = arrange(rawV14Custom, defaults, 42, retired);
assert.strictEqual(resV14.version, 22);
assert.deepStrictEqual(groupByLabel(resV14, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV14, "Companion & AI").pages, [37, 24]);
assert.deepStrictEqual(groupByLabel(resV14, "Custom Shell").pages, [3]);
assert.deepStrictEqual(groupByLabel(resV14, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(groupByLabel(resV14, "System & Power").pages, [1, 7, 40]);
assert.deepStrictEqual(groupByLabel(resV14, "Capture").pages, [6]);
assert(!resV14.groups.flatMap(g => g.pages).includes(9), "Retired page 9 leaked from v14");
assert(!resV14.groups.flatMap(g => g.pages).includes(10), "Retired page 10 leaked from v14");
assert(!resV14.groups.flatMap(g => g.pages).includes(11), "Retired Waffle slot 11 leaked from v14");

// v17/v18 saved arrangement with slot 16 and hidden 29/41 migrates idempotently to v22
const rawV17Custom = JSON.stringify({
    version: 17,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33, 37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23, 10] },
        { label: "Display & Windows", pages: [12] },
        { label: "My System", pages: [7, 1, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "My Utilities", pages: [6] }
    ],
    hidden: [16, 29],
    names: { "1": "Core" }
});
const resV17 = arrange(rawV17Custom, defaults, 42, retired);
assert.strictEqual(resV17.version, 22);
assert.deepStrictEqual(groupByLabel(resV17, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV17, "Companion & AI").pages, [37, 24]);
assert.deepStrictEqual(groupByLabel(resV17, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(groupByLabel(resV17, "My System").pages, [7, 1, 40]);
assert.deepStrictEqual(groupByLabel(resV17, "My Utilities").pages, [6]);
assert.deepStrictEqual(resV17.hidden, []);
assert.deepStrictEqual(resV17.names, { "1": "Core" });
assert(!resV17.groups.flatMap(g => g.pages).includes(10), "Retired Shell & Interface slot 10 leaked from v17");
assert(!resV17.groups.flatMap(g => g.pages).includes(16), "Retired Dashboard slot 16 leaked from v17");

// v18 saved arrangement with Panels & Dock [22, 16, 23, 29] migrates cleanly to v22
const rawV18State = JSON.stringify({
    version: 18,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33, 37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 16, 23, 29] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: [41],
    names: { "23": "Custom Sidebars" }
});
const resV18Migrated = arrange(rawV18State, defaults, 42, retired);
assert.strictEqual(resV18Migrated.version, 22);
assert.deepStrictEqual(groupByLabel(resV18Migrated, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV18Migrated, "Companion & AI").pages, [37, 24]);
assert.deepStrictEqual(groupByLabel(resV18Migrated, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(resV18Migrated.hidden, []);
assert.deepStrictEqual(resV18Migrated.names, { "23": "Custom Sidebars" });
assert(!resV18Migrated.groups.flatMap(g => g.pages).includes(16));

// v19 saved state with Abyss & Bar [2, 33, 37, 24] splits cleanly to Companion & AI [37, 24] after Edges
const rawV19State = JSON.stringify({
    version: 19,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33, 37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23, 41, 29] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: []
});
const resV19Migrated = arrange(rawV19State, defaults, 42, retired);
assert.strictEqual(resV19Migrated.version, 22);
assert.deepStrictEqual(groupByLabel(resV19Migrated, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV19Migrated, "Companion & AI").pages, [37, 24]);
assert.strictEqual(resV19Migrated.groups.findIndex(g => g.label === "Companion & AI"), resV19Migrated.groups.findIndex(g => g.label === "Edges") + 1);

// v19 saved state with hidden Companion page (37) preserves hidden state in v22 migration
const rawV19HiddenComp = JSON.stringify({
    version: 19,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23, 41, 29] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: [37]
});
const resV19HiddenComp = arrange(rawV19HiddenComp, defaults, 42, retired);
assert.deepStrictEqual(groupByLabel(resV19HiddenComp, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV19HiddenComp, "Companion & AI").pages, [24]);
assert.deepStrictEqual(resV19HiddenComp.hidden, [37]);

// Repeated migration is strictly idempotent
const resV17Again = arrange(JSON.stringify(resV17), defaults, 42, retired);
assert.deepStrictEqual(resV17Again, resV17);
const resV19Again = arrange(JSON.stringify(resV19Migrated), defaults, 42, retired);
assert.deepStrictEqual(resV19Again, resV19Migrated);

// v21 saved state renames legacy titles to Edges / Display & Input / Capture while keeping user customization
const rawV21Custom = JSON.stringify({
    version: 21,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33] },
        { label: "My AI Hub", pages: [24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels", pages: [23] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: [41, 29, 40, 37]
});
const resV21Custom = arrange(rawV21Custom, defaults, 42, retired);
assert.strictEqual(resV21Custom.version, 22);
assert.deepStrictEqual(groupByLabel(resV21Custom, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV21Custom, "Display & Input").pages, [12]);
assert.deepStrictEqual(groupByLabel(resV21Custom, "Capture").pages, [6]);
assert.deepStrictEqual(resV21Custom.hidden, [41, 29, 40, 37]);
assert.deepStrictEqual(groupByLabel(resV21Custom, "My AI Hub").pages, [24]);
assert(!groupByLabel(resV21Custom, "Companion & AI"), "v21 user group layout must stay preserved");
for (const h of [41, 29, 40, 37]) {
    assert(!resV21Custom.groups.flatMap(g => g.pages).includes(h));
}
// Legacy v20 saved state with Panels & Dock [22, 23, 41, 29] migrates to Panels [23, 41, 29] and strips 22
const rawV20State = JSON.stringify({
    version: 20,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33] },
        { label: "Companion & AI", pages: [37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23, 41, 29] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: []
});
const resV20Migrated = arrange(rawV20State, defaults, 42, retired);
assert.strictEqual(resV20Migrated.version, 22);
assert.deepStrictEqual(groupByLabel(resV20Migrated, "Edges").pages, [2, 33]);
assert.deepStrictEqual(groupByLabel(resV20Migrated, "Panels").pages, [23, 41, 29]);
assert.deepStrictEqual(groupByLabel(resV20Migrated, "Display & Input").pages, [12]);
assert.deepStrictEqual(groupByLabel(resV20Migrated, "Capture").pages, [6]);
assert.deepStrictEqual(resV20Migrated.hidden, []);
assert(!resV20Migrated.groups.flatMap(g => g.pages).includes(22));
// Legacy v20 saved state with explicit user-hidden 41, 29 preserves hidden pages in v21
const rawV20HiddenState = JSON.stringify({
    version: 20,
    groups: [
        { label: "Abyss & Bar", pages: [2, 33] },
        { label: "Companion & AI", pages: [37, 24] },
        { label: "Appearance", pages: [4, 3, 25] },
        { label: "Panels & Dock", pages: [22, 23] },
        { label: "Display & Windows", pages: [12] },
        { label: "System & Power", pages: [1, 7, 40] },
        { label: "Integrations", pages: [38] },
        { label: "Applications", pages: [39] },
        { label: "Tools", pages: [6] }
    ],
    hidden: [41, 29]
});
const resV20HiddenMigrated = arrange(rawV20HiddenState, defaults, 42, retired);
assert.strictEqual(resV20HiddenMigrated.version, 22);
assert.deepStrictEqual(groupByLabel(resV20HiddenMigrated, "Panels").pages, [23]);
assert.deepStrictEqual(resV20HiddenMigrated.hidden, [41, 29]);
assert(!resV20HiddenMigrated.groups.flatMap(g => g.pages).includes(22));
console.log("NAV_V20_OK");
"""
    nav_out = subprocess.check_output(["node", "-e", nav_driver], text=True)
    assert "NAV_V20_OK" in nav_out, nav_out

    require(arrangement, "layoutSchemaVersion: 13", "navigation migration")
    require(arrangement, "const untouchedStock =", "navigation migration")
    require(arrangement, "const defaults = SettingsPageRegistry.defaultCategories", "navigation migration")
    require(arrangement, "sourceVersion < 8 && untouchedStock", "legacy customized navigation migration")
    require(arrangement, "grouped[owner.get(page)].pages.push(page)", "legacy relative order")
    require(arrangement, "root.save({ groups: migratedGroups, hidden: migratedHidden })",
            "custom navigation preservation")
    for token in ("function pageIndexForKey(", "function navigateToKey(",
                  "signal navigateRequested("):
        require(registry, token, "stable navigation")
    for path, slot in (
        ("settings.qml", "root.openSearchResult("),
        ("modules/settings/SettingsOverlay.qml", "root.openOverlaySearchResult("),
        ("modules/settings/SettingsFocus.qml", "root.openSearchResult("),
    ):
        source = read(path)
        require(source, "function onNavigateRequested(pageIndex, section)",
                path)
        require(source, slot, path)
        if path != "modules/settings/SettingsFocus.qml":
            require(source, "SettingsPageRegistry.navigationPageIndexes(", path)
            forbid(source, 'type: "header"', path)
            forbid(source, "toggleNavGroup(", path)
        else:
            require(source, "readonly property var visibleGroups:", path)
            require(source, "readonly property var currentGroup:", path)

    assert not (ROOT / "waffleSettings.qml").exists(), "Retired waffleSettings.qml must stay absent"
    assert not (ROOT / "modules/settings/WaffleConfig.qml").exists(), "Retired WaffleConfig.qml must stay absent"

    quick = read("modules/settings/QuickConfig.qml")
    modules = read("modules/settings/ModulesConfig.qml")
    system = read("modules/settings/GeneralConfigCore.qml")
    sidebars = read("modules/settings/SidebarsConfig.qml")
    services = read("modules/settings/ServicesConfig.qml")
    niri = read("modules/settings/NiriConfig.qml")
    tools = read("modules/settings/ToolsConfig.qml")
    for token in ('settingsTaskSection: "screen"',
                  'Config.setNestedValue("bar.bottom"',
                  'Config.setNestedValue("bar.vertical"'):
        forbid(quick, token, "Quick ownership")
    forbid(registry, "QuickConfigHugOnly", "retired Quick compatibility")
    forbid(tools, 'Config.setNestedValue("osd.', "moved OSD ownership to Popups")
    forbid(tools, "On-screen display (OSD)", "moved OSD card to Popups")
    assert not (ROOT / "modules/settings/DashboardConfig.qml").exists(), "Retired DashboardConfig.qml must stay absent"
    edgebars = read("modules/settings/EdgebarsConfig.qml")
    require(edgebars, "settingsPageIndex: 41", "Edgebars & Corners dedicated settings page")
    require(data, "legacyHiddenIndexes: [0, 5, 8, 9, 10, 11, 13, 14, 15, 16,", "retired Shortcuts/Shell/Waffle/Monitors/Dashboard indices")
    forbid(data, "WaffleConfig.qml", "retired Waffle Settings component")
    forbid(data, "CheatsheetConfig.qml", "retired Shortcuts Settings component")
    require(niri, 'Translation.tr("Displays & Monitors")', "merged Displays & Monitors tab")
    require(niri, 'Translation.tr("Windows & Tiling")', "Niri Windows & Tiling tab")
    require(niri, "embeddedArrangementOnly: true", "embedded Monitor Arrangement in NiriConfig")
    require(niri, 'Config.setNestedValue("display.primaryMonitor"', "primary monitor selector in NiriConfig")
    for retired_key in ("_retired-18", "_retired-19", "_retired-21",
                        "_retired-27", "_retired-28", "_retired-30",
                        "_retired-31", "_retired-35", "_retired-36"):
        forbid(data, retired_key, "retired registry page")
    forbid(data, 'key: "automation"', "retired Automation route")
    forbid(data, 'key: "arrange"', "duplicate Arrange route")
    forbid(data, "ArrangeConfig.qml", "duplicate Arrange component")
    forbid(data, "DesktopWidgetsConfig.qml", "retired Desktop Widgets component")
    for path, source, token in (
        ("Modules", modules, 'Config.setNestedValue("appearance.typography.sizeScale"'),
        ("System", system, 'Config.setNestedValue("policies.ai"'),
        ("Sidebars", sidebars, 'Config.setNestedValue("policies.ai"'),
        ("Sidebars", sidebars, 'Config.setNestedValue("policies.weeb"'),
        ("Services", services, 'Config.setNestedValue("bar.modules.weather"'),
    ):
        forbid(source, token, path)
    # SET-R01 retires visible pure redirects; canonical route/search APIs stay.
    for path, source in (("Quick", quick), ("Modules", modules),
                         ("Sidebars", sidebars)):
        forbid(source, "SettingsPageRegistry.navigateToKey(", path)
    require(services, 'SettingsPageRegistry.navigateToKey("integrations",section)',
            "legacy Services search delegation")
    require(data, "pageIndex: 4, pageName: root.pages[4].name,\n"
                  '            section: Translation.tr("Typography"),',
            "scale search destination")
    require(data, "pageIndex: 2, pageName: root.pages[2].name,\n"
                  '            section: Translation.tr("Appearance & Layout"),',
            "Bar search destination")
    print("Settings v11 information architecture, routing and ownership: OK")


if __name__ == "__main__":
    main()
