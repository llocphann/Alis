#!/usr/bin/env python3
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
canvas = (root / "modules/dashboard/DashboardCanvas.qml").read_text(encoding="utf-8")
smart_fit = (root / "modules/dashboard/DashboardSmartFit.js").read_text(encoding="utf-8")

assert "preferredWidth:520, maxWidth:640" not in canvas
assert "preferredWidth:520, maxWidth:640" not in smart_fit
assert "root._applySmartFit(root._allIds, true)" in canvas
assert "SmartFit.computeLayout(" in canvas

node_check = r"""
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const root = process.argv[1];
const SF = new Function(fs.readFileSync(path.join(root, "modules/dashboard/DashboardSmartFit.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "") + "\nreturn { computeLayout, _buildProfiles };")();
const ALL = ["welcome","clock","system","github","notifications","todo","media","weather","calendar","notes"];

// 1. Profile priority: notes & planning (todo, notifications) have stronger growth priority than compact glance cards,
//    and media maxW stays well below legacy 520..640 over-allocation.
const prof = SF._buildProfiles({ welcomeGreetingWidth: 252, githubSubtitleWidth: 240 });
assert(prof.notes.wGrow > prof.media.wGrow, "notes must prioritize width growth over media");
assert(prof.notifications.wGrow > prof.media.wGrow, "notifications must prioritize width growth over media");
assert(prof.notes.hGrow > prof.clock.hGrow && prof.notes.hGrow > prof.welcome.hGrow && prof.notes.hGrow > prof.github.hGrow,
    "notes must prioritize height growth over compact glance cards");
assert(prof.todo.hGrow > prof.system.hGrow && prof.notifications.hGrow > prof.system.hGrow,
    "planning/inbox cards must prioritize height growth over fixed-height system card");
assert(prof.media.maxW < 520, `media maxW regressed toward legacy 520..640 bloat: ${prof.media.maxW}`);

// 2. Real Add All layout priority across standard, roomy, and wide canvases.
for (const [cw, ch] of [[1320, 730], [1440, 900], [1800, 1050]]) {
    const entries = SF.computeLayout(ALL, cw, ch, 8, {
        welcomeGreetingWidth: 252,
        githubSubtitleWidth: 240
    });
    assert(Array.isArray(entries) && entries.length === ALL.length, `Missing entries at ${cw}x${ch}`);
    const m = Object.fromEntries(entries.map(e => [e.id, {
        w: e.w * cw, h: e.h * ch, area: (e.w * cw) * (e.h * ch)
    }]));

    // Notes and planning/inbox get priority space over compact glance widgets
    for (const compactId of ["clock", "welcome", "github"]) {
        assert(m.notes.area > m[compactId].area,
            `@${cw}x${ch}: notes area (${Math.round(m.notes.area)}) must exceed ${compactId} (${Math.round(m[compactId].area)})`);
        assert(m.notifications.area > m[compactId].area,
            `@${cw}x${ch}: notifications area (${Math.round(m.notifications.area)}) must exceed ${compactId} (${Math.round(m[compactId].area)})`);
        assert(m.todo.area > m[compactId].area,
            `@${cw}x${ch}: todo area (${Math.round(m.todo.area)}) must exceed ${compactId} (${Math.round(m[compactId].area)})`);
    }
    assert(m.notes.h >= 340, `@${cw}x${ch}: notes reading/writing height too cramped (${Math.round(m.notes.h)})`);
    assert(m.calendar.h >= 270, `@${cw}x${ch}: calendar planning grid height too cramped (${Math.round(m.calendar.h)})`);
    assert(m.media.w < 520, `@${cw}x${ch}: media width bloated to legacy 520+ (${Math.round(m.media.w)})`);
}
"""
proc = subprocess.run(["node", "-e", node_check, str(root)], capture_output=True, text=True)
assert proc.returncode == 0, proc.stdout + proc.stderr

print("dashboard prioritized content-aware add-all contract: ok")
