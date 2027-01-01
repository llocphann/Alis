#!/usr/bin/env python3
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
canvas = (root / "modules/dashboard/DashboardCanvas.qml").read_text(encoding="utf-8")
smart_fit = (root / "modules/dashboard/DashboardSmartFit.js").read_text(encoding="utf-8")

# Content-aware Add All architecture: DashboardCanvas delegates to DashboardSmartFit,
# which sizes cards by content profile rather than blindly stretching all cards proportionally.
assert 'import "DashboardSmartFit.js" as SmartFit' in canvas
assert "SmartFit.computeLayout(" in canvas
assert "extraHeight * (weights[index] / weightTotal)" not in canvas
assert "extraHeight * (weights[index] / weightTotal)" not in smart_fit
for needle in [
    "scrollableH: false",
    "scrollableH: true",
    "function _idealHeightForWidth(",
    "pass2Stretch",
]:
    assert needle in smart_fit, needle

node_check = r"""
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const root = process.argv[1];
const SF = new Function(fs.readFileSync(path.join(root, "modules/dashboard/DashboardSmartFit.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "") + "\nreturn { computeLayout };")();
const WL = new Function(fs.readFileSync(path.join(root, "modules/dashboard/DashboardLayout.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "") + "\nreturn { overlaps };")();
const ALL = ["welcome","clock","system","github","notifications","todo","media","weather","calendar","notes"];

function layoutMap(cw, ch) {
    const entries = SF.computeLayout(ALL, cw, ch, 8, {
        welcomeGreetingWidth: 252,
        githubSubtitleWidth: 240
    });
    assert(Array.isArray(entries) && entries.length === ALL.length, `Expected ${ALL.length} entries at ${cw}x${ch}`);
    const rects = entries.map(e => ({ id: e.id, x: e.x * cw, y: e.y * ch, w: e.w * cw, h: e.h * ch }));
    for (let i = 0; i < rects.length; i++) {
        const a = rects[i];
        assert(a.x >= -0.1 && a.y >= -0.1 && a.x + a.w <= cw + 0.1 && a.y + a.h <= ch + 0.1, `OOB ${a.id} at ${cw}x${ch}`);
        for (let j = i + 1; j < rects.length; j++) {
            const b = rects[j];
            assert(!WL.overlaps(
                { x: a.x, y: a.y, width: a.w, height: a.h },
                { x: b.x, y: b.y, width: b.w, height: b.h },
                8
            ), `Overlap ${a.id} & ${b.id} at ${cw}x${ch}`);
        }
    }
    return Object.fromEntries(rects.map(r => [r.id, r]));
}

// Standard 1320x730: compact cards stay compact; media/weather keep visual proportions; notes/todo/notifications have room.
const std = layoutMap(1320, 730);
assert(std.clock.h <= 145 && std.clock.w <= 315, `clock bloated on 1320x730: ${std.clock.w}x${std.clock.h}`);
assert(std.welcome.h >= 148 && std.welcome.h <= 185, `welcome height out of content range: ${std.welcome.h}`);
assert(std.system.h >= 244 && std.system.h <= 285, `system height out of content range: ${std.system.h}`);
assert(std.media.h >= 355 && std.media.h <= 400, `media height out of Player+EQ range: ${std.media.h}`);
assert(std.media.h > std.weather.h - 20, `media should not be crushed below weather: ${std.media.h} vs ${std.weather.h}`);
assert(std.notes.h > std.clock.h * 2.2, `notes should be meaningfully taller than compact clock: ${std.notes.h} vs ${std.clock.h}`);

// Tall 1400x1100: preserve breathing room — compact/fixed cards MUST NOT inflate proportionally with canvas height,
// while scrollable cards (todo/notifications/notes) absorb vertical room.
const tall = layoutMap(1400, 1100);
assert(tall.clock.h <= 145, `clock stretched on tall canvas: ${tall.clock.h}`);
assert(tall.welcome.h <= 185, `welcome stretched on tall canvas: ${tall.welcome.h}`);
assert(tall.system.h <= 285, `system stretched on tall canvas: ${tall.system.h}`);
assert(tall.media.h <= 400, `media stretched on tall canvas: ${tall.media.h}`);
const scrollableGain = (tall.todo.h - std.todo.h) + (tall.notifications.h - std.notifications.h) + (tall.notes.h - std.notes.h);
const compactGain = (tall.clock.h - std.clock.h) + (tall.welcome.h - std.welcome.h);
assert(scrollableGain > compactGain + 120, `Expected scrollable cards to absorb tall-canvas room (scrollGain=${scrollableGain}, compactGain=${compactGain})`);

// Wide 1800x1050: narrow glance cards stay narrow while media stays below legacy over-wide 520-640 bloat.
const wide = layoutMap(1800, 1050);
assert(wide.clock.w <= 315 && wide.welcome.w <= 330, `compact cards stretched horizontally on wide canvas: clock=${wide.clock.w} welcome=${wide.welcome.w}`);
assert(wide.media.w < 520, `media regressed to legacy 520..640 bloated width: ${wide.media.w}`);
"""
proc = subprocess.run(["node", "-e", node_check, str(root)], capture_output=True, text=True)
assert proc.returncode == 0, proc.stdout + proc.stderr

print("dashboard content-aware add-all contract: ok")
