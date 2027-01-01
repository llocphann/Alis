#!/usr/bin/env python3
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
canvas = (root / "modules/dashboard/DashboardCanvas.qml").read_text(encoding="utf-8")
smart_fit = (root / "modules/dashboard/DashboardSmartFit.js").read_text(encoding="utf-8")
toolbar = (root / "modules/dashboard/DashboardEditToolbar.qml").read_text(encoding="utf-8")

for needle in [
    'import "DashboardSmartFit.js" as SmartFit',
    "function _smartAllLayoutEntries(): var",
    "function _smartLayoutEntriesForIds(targetIds): var",
    "SmartFit.computeLayout(",
    "function smartFitWidgets()",
    "function fitAllWidgets()",
    "Added and smart-arranged all Dashboard modules",
]:
    assert needle in canvas, needle

for widget_id in [
    "welcome", "clock", "system", "github", "notes",
    "notifications", "todo", "calendar", "media", "weather",
]:
    assert f'"{widget_id}"' in smart_fit, widget_id
assert '"agenda"' not in canvas.split("_allIds", 1)[1].split("]", 1)[0], "Retired agenda widget must stay removed from DashboardCanvas._allIds"

for needle in [
    "import qs.modules.abyss.looks",
    "readonly property bool abyssMode:",
    "AbyssStyle.contentPadding",
    "AbyssStyle.surfaceDeep",
    "AbyssStyle.accent",
    "AbyssStyle.textColor",
    "smartFitWidgets()",
    "fitAllWidgets()",
]:
    assert needle in toolbar, needle

node_check = r"""
const fs = require("fs");
const path = require("path");
const assert = require("assert");
const root = process.argv[1];
const SF = new Function(fs.readFileSync(path.join(root, "modules/dashboard/DashboardSmartFit.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "") + "\nreturn { computeLayout };")();
const WL = new Function(fs.readFileSync(path.join(root, "modules/dashboard/DashboardLayout.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "") + "\nreturn { overlaps };")();
const allIds = ["welcome","clock","system","github","notes","notifications","todo","calendar","media","weather"];
const entries = SF.computeLayout(allIds, 1320, 730, 8, {});
assert(Array.isArray(entries) && entries.length === allIds.length, "Expected 10 entries");
const legacyWithAgenda = SF.computeLayout(allIds.concat(["agenda"]), 1320, 730, 8, {});
assert(Array.isArray(legacyWithAgenda) && legacyWithAgenda.length === allIds.length && !legacyWithAgenda.some(e => e.id === "agenda"), "Legacy agenda id must be stripped by SmartFit");
const seen = new Set(entries.map(e => e.id));
for (const id of allIds) assert(seen.has(id), "Missing widget " + id);
for (let i = 0; i < entries.length; i++) {
    const a = entries[i];
    assert(a.visible === true, "Widget must be visible: " + a.id);
    assert(a.x >= -1e-4 && a.y >= -1e-4 && a.x + a.w <= 1 + 1e-4 && a.y + a.h <= 1 + 1e-4, "OOB: " + a.id);
    for (let j = i + 1; j < entries.length; j++) {
        const b = entries[j];
        assert(!WL.overlaps(
            { x: a.x * 1320, y: a.y * 730, width: a.w * 1320, height: a.h * 730 },
            { x: b.x * 1320, y: b.y * 730, width: b.w * 1320, height: b.h * 730 },
            8
        ), `Overlap between ${a.id} and ${b.id}`);
    }
}
"""
proc = subprocess.run(["node", "-e", node_check, str(root)], capture_output=True, text=True)
assert proc.returncode == 0, proc.stdout + proc.stderr

print("dashboard smart layout + Abyss toolbar contract: ok")
