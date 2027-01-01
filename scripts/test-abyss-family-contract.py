#!/usr/bin/env python3
"""Exercise the actual family policy, including disabled-panel persistence."""
from pathlib import Path
import json
import subprocess

root = Path(__file__).resolve().parents[1]
policy = (root / "modules/common/PanelFamilyPolicy.js").read_text().replace(".pragma library", "")
program = policy + r"""
const assert = require('node:assert/strict');
assert.equal(normalize('garbage'), 'abyss');
assert.equal(normalize('abyss'), 'abyss');
assert.equal(normalize('ii'), 'abyss');
assert.equal(normalize('waffle'), 'abyss');
assert.equal(next('abyss'), 'abyss');
assert.equal(next('waffle'), 'abyss');
assert.equal(new Set(abyssPanels).size, abyssPanels.length);
for (const index of [17,22,23,29,41]) {
    assert.deepEqual(settingsRoute('abyss',index,''),{pageIndex:index,section:''},'mature stable page indices keep their meaning');
}
assert.deepEqual(settingsRoute('abyss',11,''),{pageIndex:22,section:''},'retired waffle slot 11 redirects to Dock');
assert.deepEqual(settingsRoute('abyss',16,''),{pageIndex:22,section:''},'retired Dashboard Settings slot 16 redirects to Dock');
for (const [section,pageIndex] of [['waves',2],['spectrum',2],['popups',33],['bar',34],['dock',22],['dashboard',22],['sidebars',23],['edgebars',41],['corners',41],['overview',29]]) {
    assert.deepEqual(settingsRoute('abyss',2,section),{pageIndex,section});
    assert.deepEqual(settingsRoute('waffle',2,section),{pageIndex,section});
}
assert.deepEqual(settingsRoute('abyss',10,'panels'),{pageIndex:22,section:''});
assert.deepEqual(settingsRoute('abyss',10,'abyss'),{pageIndex:2,section:'surface'});
assert.deepEqual(settingsRoute('abyss',10,'Alt-Tab'),{pageIndex:12,section:'windows'});
for (const section of ['modules','Modules','bar modules',' Bar modules ']) {
    assert.deepEqual(settingsRoute('abyss',10,section),{pageIndex:34,section:'modules'});
}
for (const section of ['panels','terminal','interface','Shell Modules','unknown'])
    assert.deepEqual(settingsRoute('abyss',10,section),{pageIndex:22,section:''});
let result = ensure('abyss', abyssPanels, ['iiLock'], ['iiCheatsheet'], ['ii']);
assert(result.enabled.includes('abyssPerimeter'));
assert(!result.enabled.includes('iiCheatsheet')); // shared disabled preference
result.enabled = result.enabled.filter(id => id !== 'abyssDock');
result = ensure('abyss', abyssPanels, result.enabled, result.known, result.visited);
assert(!result.enabled.includes('abyssDock')); // survives repeat family visit
result = ensure('abyss', abyssPanels.concat(['abyssNew']), result.enabled, result.known, result.visited);
assert(result.enabled.includes('abyssNew')); // update migration
"""
subprocess.run(["node", "-e", program], check=True)

screen_time = (root / "services/ScreenTime.qml").read_text()
tracking = screen_time.split("readonly property bool enabled:", 1)[1].split("\n    property", 1)[0].strip()
subprocess.run(["node", "-e", """
const assert = require('node:assert/strict');
const Config = {options:{panelFamily:'abyss',sidebar:{screenTime:{enable:false}},enabledPanels:['iiScreenCorners','abyssNotificationCenter']}};
function tracks() { return """ + tracking + """; }
assert.equal(tracks(), true);
Config.options.sidebar.screenTime.enable = true; assert(tracks());
Config.options.sidebar.screenTime.enable = false;
Config.options.enabledPanels = []; assert(!tracks());
"""], check=True)

# Execute the real settings applicability function rather than mirroring it.
registry = (root / "modules/settings/SettingsPageRegistry.qml").read_text()
applicability = registry.split("function isPageApplicable(index: int): bool {", 1)[1].split("\n    }", 1)[0]
subprocess.run(["node", "-e", """
const assert = require('node:assert/strict');
const pages = Array(42).fill({});
for (const i of [9,10,11,13,14,16,18,19,20,21,27,28,30,31,32,35,36]) pages[i] = null;
const root = {pages, barPageIndex: 2, abyssFamily: true,
    isHiddenLegacyIndex: i => [0,5,8,9,10,11,13,14,15,16,17,18,19,20,21,26,27,28,30,31,32,34,35,36].includes(i)};
function applicable(index) {""" + applicability + """}
assert(applicable(1)); assert(applicable(2)); assert(!applicable(16)); assert(applicable(22)); assert(applicable(23)); assert(applicable(29)); assert(applicable(33)); assert(applicable(40)); assert(applicable(41));
assert(!applicable(-1)); assert(!applicable(10)); assert(!applicable(11)); assert(!applicable(20)); assert(!applicable(26)); assert(!applicable(35)); assert(!applicable(36)); assert(!applicable(18));
"""], check=True)

# Exercise the production output-selection expression with hotplug/stale names.
selector = (root / "modules/abyss/settings/AbyssOutputSelector.qml").read_text()
effective = selector.split("readonly property var effective: ", 1)[1].split("\n", 1)[0]
subprocess.run(["node", "-e", """
const assert = require('node:assert/strict');
function resolve(selected, connected) { return """ + effective + """; }
assert.deepEqual(resolve([], ['A','B']), ['A','B']);
assert.deepEqual(resolve(['gone'], ['A','B']), ['A','B']);
assert.deepEqual(resolve(['B','gone'], ['A','B']), ['B']);
assert.deepEqual(resolve(['B'], ['A']), ['A']);
assert.deepEqual(resolve([], []), []);
"""], check=True)
shell = (root / "shell.qml").read_text()
for name in ("ii", "abyss"):
    assert f'{name}CriticalHostLoader' in shell
    assert f'{name}DeferredHostLoader' in shell
assert 'waffleCriticalHostLoader' not in shell
assert 'waffleDeferredHostLoader' not in shell
assert not (root / "modules/waffle").exists()
assert not (root / "ShellWafflePanels.qml").exists()
assert not (root / "waffleSettings.qml").exists()
assert 'root.activePanelFamily === "abyss"' in shell
assert json.loads((root / "defaults/config.json").read_text())["panelFamily"] == "abyss"
for file in (root / "modules/abyss").rglob("*.qml"):
    assert 'target: "panelFamily"' not in file.read_text()
for target in ("osd", "osdVolume", "osdInput"):
    assert shell.count(f'target: "{target}"') == 1
    for family_dir in ("abyss", "onScreenDisplay"):
        for file in (root / "modules" / family_dir).rglob("*.qml"):
            assert f'target: "{target}"' not in file.read_text(), file
transition = (root / "modules/abyss/AbyssFamilyTransition.qml").read_text()
assert 'mask: Region {}' in transition
assert 'WlrKeyboardFocus.None' in transition
assert 'repeat: false' in transition
print("ok - family cycle/migration/isolation, shared IPC, settings routes and output selection")
