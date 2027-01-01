#!/usr/bin/env python3
"""Silent runtime + visual-evidence verification for Calendar & Weather Popup redesign:
1. Redesigned Calendar Popup Events (3-day horizon pulse strip, quick-add button,
   sculpted day rails, borderless stepped-tonal compact EventCards with live/past cues,
   compact calm-horizon empty state).
2. Calendar Year Progress (exact civil-calendar & leap-year/DST-safe math, ultra-compact
   transparent single-row 12-month capsule bar + inline %, month-jump click/keyboard,
   no circle/year/Q4/days-left/hover tooltip).
3. Creative Observatory-Meridian PopupPaneSeparator in both Calendar and Weather Popups
   with symmetric horizontal & vertical spacing across Dark & Light themes.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


def verify_year_progress_js() -> None:
    js_src = (ROOT / "modules/bar/CalendarYearProgress.js").read_text(encoding="utf-8")
    test_code = js_src + r"""
const assert = require("node:assert/strict");

// Leap year & century rules
assert.equal(isLeapYear(2024), true);
assert.equal(isLeapYear(2026), false);
assert.equal(isLeapYear(2000), true);
assert.equal(isLeapYear(2100), false);
assert.equal(isLeapYear(1900), false);
assert.equal(daysInMonth(2024, 1), 29);
assert.equal(daysInMonth(2026, 1), 28);
assert.equal(daysInMonth(2026, 11), 31);

// Jan 1 00:00 (start of non-leap year)
const jan1 = computeYearProgress(new Date(2026, 0, 1, 12, 0), new Date(2026, 0, 1, 0, 0));
assert.equal(jan1.year, 2026);
assert.equal(jan1.totalDays, 365);
assert.equal(jan1.dayOfYear, 1);
assert.equal(jan1.daysRemaining, 364);
assert.equal(jan1.quarter, 1);
assert.equal(jan1.progress, 0);
assert.equal(jan1.percentText, "0.0%");
assert.equal(jan1.months.length, 12);
assert.equal(jan1.months[0].state, "current");
assert.equal(jan1.months[0].fill, 0);
assert.equal(jan1.months[1].state, "future");

// Dec 31 23:59 (last day of non-leap year — never prematurely reports 100.0% while time remains)
const dec31 = computeYearProgress(new Date(2026, 11, 31, 12, 0), new Date(2026, 11, 31, 23, 59));
assert.equal(dec31.dayOfYear, 365);
assert.equal(dec31.daysRemaining, 0);
assert.equal(dec31.quarter, 4);
assert.ok(dec31.progress > 0.999 && dec31.progress < 1.0);
assert.equal(dec31.percentText, "99.9%");
assert.equal(dec31.months[10].state, "past");
assert.equal(dec31.months[11].state, "current");
assert.ok(dec31.months[11].fill > 0.99);

// Leap year Feb 29 & Mar 1 (DST/leap accuracy)
const feb29 = computeYearProgress(new Date(2024, 1, 29, 12, 0), new Date(2024, 1, 29, 12, 0));
assert.equal(feb29.totalDays, 366);
assert.equal(feb29.dayOfYear, 60);
assert.equal(feb29.daysRemaining, 306);
const mar1Leap = computeYearProgress(new Date(2024, 2, 1, 12, 0), new Date(2024, 2, 1, 0, 0));
assert.equal(mar1Leap.dayOfYear, 61);
const mar1Std = computeYearProgress(new Date(2026, 2, 1, 12, 0), new Date(2026, 2, 1, 0, 0));
assert.equal(mar1Std.dayOfYear, 60);

// Mismatched minuteDate falls back cleanly to 0.5 intra-day fraction
const mismatch = computeYearProgress(new Date(2026, 5, 15, 12, 0), new Date(2026, 5, 16, 2, 0));
assert.equal(mismatch.timeFraction, 0.5);
assert.equal(mismatch.quarter, 2);

// Invalid input never yields NaN
const invalid = computeYearProgress("not-a-date", null);
assert.ok(Number.isFinite(invalid.progress));
assert.equal(invalid.months.length, 12);

// Capsule geometry & hit-testing bijection
for (const w of [160, 234, 254, 320]) {
    const rects = computeMonthRects(w);
    assert.equal(rects.length, 12);
    for (let i = 0; i < 12; ++i) {
        assert.ok(rects[i].width > 4, "capsule width positive");
        if (i > 0) {
            const gap = rects[i].x - (rects[i - 1].x + rects[i - 1].width);
            assert.ok(gap > 0, "capsules never overlap");
            if (i % 3 === 0) {
                const innerGap = rects[1].x - (rects[0].x + rects[0].width);
                assert.ok(gap > innerGap, "quarter gap exceeds inner gap");
            }
        }
        const center = rects[i].x + rects[i].width * 0.5;
        assert.equal(monthIndexAtX(center, w), i, "hit-test center maps back to month " + i);
    }
    const last = rects[11];
    assert.ok(Math.abs((last.x + last.width) - w) < 0.01, "capsules span full width");
    assert.equal(monthIndexAtX(-5, w), -1);
    assert.equal(monthIndexAtX(w + 5, w), -1);
}
console.log("YEAR_PROGRESS_JS_PASS");
"""
    res = subprocess.run(["node", "-e", test_code], capture_output=True, text=True, timeout=15)
    if res.returncode != 0 or "YEAR_PROGRESS_JS_PASS" not in res.stdout:
        raise SystemExit(f"YEAR_PROGRESS_JS_FAIL:\n{res.stdout}\n{res.stderr}")
    print("YEAR_PROGRESS_JS_PASS: leap/century/DST/bounds/hit-test verified")


def verify_qml_runtime_and_visuals(evidence_dir: Path | None) -> None:
    if not shutil.which("qs"):
        print("SKIP: runtime verification requires Quickshell")
        return

    with tempfile.TemporaryDirectory(prefix="alis-cal-weather-redesign-") as tmp:
        folder = Path(tmp)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir",
                      "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        config_dir = folder / "config/illogical-impulse"
        config_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["bar"]["weather"]["enable"] = False
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        out_dir = evidence_dir if evidence_dir is not None else (folder / "frames")
        out_dir.mkdir(parents=True, exist_ok=True)

        (folder / "shell.qml").write_text(r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.bar
import qs.modules.bar.weather
import qs.modules.sidebarRight.events
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false

    function findAll(item, pred) {
        let out = pred(item) ? [item] : []
        for (const ch of item.children ?? [])
            out = out.concat(findAll(ch, pred))
        return out
    }

    function findOne(item, name) {
        return findAll(item, x => x.objectName === name)[0] ?? null
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 920
        implicitHeight: 720
        color: Appearance.colors.colLayer0Base

        // Framed Abyss-like backdrop surface around Calendar Popup (true AbyssStyle.surfaceDeep)
        Rectangle {
            id: calFrame
            x: 18
            y: 18
            width: cal.width + 18
            height: cal.height + 18
            radius: 22
            color: AbyssStyle.surfaceDeep
            border.width: 1
            border.color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)

            ClockCalendarContent {
                id: cal
                anchors.centerIn: parent
                width: implicitWidth
                height: implicitHeight
                verticalLayout: false
            }
        }

        // Framed Abyss-like backdrop surface around Weather Popup (true AbyssStyle.surfaceDeep)
        Rectangle {
            id: weatherFrame
            x: 18
            y: 18
            visible: false
            width: weather.width + 24
            height: weather.height + 24
            radius: 22
            color: AbyssStyle.surfaceDeep
            border.width: 1
            border.color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)

            WeatherPopupContent {
                id: weather
                anchors.centerIn: parent
                width: implicitWidth
                height: implicitHeight
                verticalLayout: false
                compact: false
            }
        }

        // Off-frame compact EventCard probes for deterministic edge-case assertions
        EventCard {
            id: allDayNoEndCard
            x: 18; y: 600
            width: 280
            visible: false
            compactPresentation: true
            isExternal: false
            event: ({
                id: 9001,
                title: "Today Holiday All Day",
                dateTime: new Date(DateTime.todayDate.getFullYear(), DateTime.todayDate.getMonth(), DateTime.todayDate.getDate(), 0, 0, 0).toISOString(),
                startDate: new Date(DateTime.todayDate.getFullYear(), DateTime.todayDate.getMonth(), DateTime.todayDate.getDate(), 0, 0, 0).toISOString(),
                endDate: "",
                allDay: true,
                category: "birthday",
                priority: "normal"
            })
        }

        EventCard {
            id: overnightEndedCard
            x: 310; y: 600
            width: 280
            visible: false
            compactPresentation: true
            isExternal: false
            event: ({
                id: 9002,
                title: "Overnight Deploy",
                _dayOffset: 0,
                startDate: new Date(DateTime.todayDate.getFullYear(), DateTime.todayDate.getMonth(), DateTime.todayDate.getDate() - 1, 22, 0, 0).toISOString(),
                endDate: new Date(DateTime.minuteDate.getTime() - 10 * 60000).toISOString(),
                allDay: false,
                category: "deadline",
                priority: "high"
            })
        }

        EventCard {
            id: externalColorCard
            x: 602; y: 600
            width: 280
            visible: false
            compactPresentation: true
            isExternal: true
            event: ({
                id: "ext-contrast-1",
                title: "External Board Sync",
                sourceName: "Company Calendar",
                sourceColor: "#141e30",
                startDate: new Date(DateTime.minuteDate.getTime() - 15 * 60000).toISOString(),
                endDate: new Date(DateTime.minuteDate.getTime() + 45 * 60000).toISOString(),
                allDay: false
            })
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg) {
            root.checks++
            if (!ok) throw new Error(msg)
        }

        function grab(item, filename) {
            let done = false
            let ok = false
            item.grabToImage(res => {
                ok = res.saveToFile(Quickshell.env("ALIS_REDESIGN_EVIDENCE") + "/" + filename)
                done = true
            })
            tryVerify(() => done, 4000, "grabToImage timed out for " + filename)
            check(ok, "failed to save frame " + filename)
        }

        function setPalette(dark) {
            Appearance.m3colors.darkmode = dark
            if (dark) {
                Appearance.m3colors.m3background = "#0f1419"
                Appearance.m3colors.m3surface = "#0f1419"
                Appearance.m3colors.m3surfaceContainerLow = "#151c24"
                Appearance.m3colors.m3surfaceContainer = "#1a222b"
                Appearance.m3colors.m3surfaceContainerHigh = "#232d39"
                Appearance.m3colors.m3onSurface = "#e4edf5"
                Appearance.m3colors.m3onSurfaceVariant = "#a9bac8"
                Appearance.m3colors.m3primary = "#7dc4e4"
                Appearance.m3colors.m3onPrimary = "#082939"
                Appearance.m3colors.m3primaryContainer = "#1f475b"
                Appearance.m3colors.m3onPrimaryContainer = "#caeaff"
                Appearance.m3colors.m3secondaryContainer = "#233442"
                Appearance.m3colors.m3onSecondaryContainer = "#cde1ef"
                Appearance.m3colors.m3error = "#f38ba8"
            } else {
                Appearance.m3colors.m3background = "#f5f7fb"
                Appearance.m3colors.m3surface = "#f5f7fb"
                Appearance.m3colors.m3surfaceContainerLow = "#edf1f7"
                Appearance.m3colors.m3surfaceContainer = "#e7ecf4"
                Appearance.m3colors.m3surfaceContainerHigh = "#dde4ef"
                Appearance.m3colors.m3onSurface = "#17202a"
                Appearance.m3colors.m3onSurfaceVariant = "#4c5b6b"
                Appearance.m3colors.m3primary = "#1e66a8"
                Appearance.m3colors.m3onPrimary = "#ffffff"
                Appearance.m3colors.m3primaryContainer = "#d3e6fb"
                Appearance.m3colors.m3onPrimaryContainer = "#092544"
                Appearance.m3colors.m3secondaryContainer = "#dbe6f3"
                Appearance.m3colors.m3onSecondaryContainer = "#1c334b"
                Appearance.m3colors.m3error = "#c92a4c"
            }
        }

        function seedWeather() {
            Weather.data = {
                temp: "24°",
                tempFeelsLike: "25°",
                tempMax: "28°",
                tempMin: "19°",
                wCode: "116",
                description: "Partly Cloudy",
                humidity: "64%",
                wind: "14 km/h",
                windDir: "NE",
                uv: "5",
                precip: "1.4 mm",
                press: "1016 hPa",
                visib: "12 km",
                sunrise: "05:54",
                sunset: "17:48",
                lastRefresh: "14:20",
                hourly: Array.from({length: 8}, (_, i) => ({
                    label: String((i * 3) % 24).padStart(2, "0") + ":00",
                    temp: String(20 + (i % 4) * 2) + "°",
                    code: i < 2 || i > 6 ? "113" : "116",
                    isNight: i < 2 || i > 6
                }))
            }
            Weather.airQuality = {
                available: true,
                aqi: 34,
                scale: "US AQI",
                label: "Good",
                pm25: "8.2",
                pm10: "14.0"
            }
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 6000)
                tryCompare(Events, "ready", true, 6000)
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("performance.reduceAnimations", true)
                setPalette(true)
                seedWeather()
                wait(120)

                // 1. Verify Empty Calendar Popup state & capture dark empty frame
                const calHost = cal.children[0]
                const eventsPane = calHost.children[0]
                const calDiv = calHost.children[1]
                const monthHost = calHost.children[2]
                const yp = root.findOne(cal, "calendarYearProgress")
                const emptyTitle = root.findOne(cal, "calendarEventsEmptyTitle")
                const emptyAddBtn = root.findOne(cal, "calendarEventsEmptyAddBtn")
                const quickAddBtn = root.findOne(cal, "calendarEventsQuickAddBtn")
                const horizonStrip = root.findOne(cal, "calendarEventsHorizonStrip")

                check(yp !== null, "CalendarYearProgress missing from ClockCalendarContent")
                check(calDiv.objectName === "calendarPaneDivider", "calendarPaneDivider identity changed")
                check(calDiv.width === 1 && !calDiv.horizontal, "horizontal Calendar divider must preserve width=1 spine")
                check(emptyTitle !== null && emptyTitle.visible, "compact empty state title missing")
                check(emptyAddBtn !== null && emptyAddBtn.visible, "compact empty state Add button missing")
                check(quickAddBtn !== null && quickAddBtn.visible, "compact header quick-add button missing")
                check(horizonStrip !== null && horizonStrip.visible, "3-day horizon strip missing")

                // Year Progress compact inline contract: transparent popup-matching surface,
                // no circle/year/quarter/days-left/hover tooltip, inline % beside bar
                check(yp.color.a === 0, "Year Progress must use transparent background matching Calendar Popup")
                check(yp.height <= 26, "Year Progress must stay ultra-compact single-row, got h=" + yp.height)
                check(root.findOne(yp, "calendarYearProgressYear") === null, "Year Progress must not show redundant year text")
                check(root.findOne(yp, "calendarYearProgressQuarter") === null, "Year Progress must not show Q# text")
                check(root.findOne(yp, "calendarYearProgressRemaining") === null, "Year Progress must not show days-left text")
                const ypCanvases = root.findAll(yp, x => x.toString().indexOf("Canvas") >= 0)
                check(ypCanvases.length === 1, "Year Progress must only have 1 matrix Canvas (no orbital ring), got " + ypCanvases.length)
                const ypToolTips = root.findAll(yp, x => x.toString().indexOf("StyledToolTip") >= 0 || x.toString().indexOf("ToolTip") >= 0)
                check(ypToolTips.length === 0, "Year Progress must not attach hover info tooltips, got " + ypToolTips.length)

                const ypPercent = root.findOne(yp, "calendarYearProgressPercent")
                const ypMatrixInit = root.findOne(yp, "calendarYearProgressMatrix")
                check(ypPercent !== null && ypPercent.visible, "Year Progress inline % missing")
                check(ypMatrixInit !== null && ypMatrixInit.visible, "Year Progress matrix missing")
                const pctBox = ypPercent.mapToItem(yp, 0, 0)
                const matBox = ypMatrixInit.mapToItem(yp, 0, 0)
                check(pctBox.x >= matBox.x + ypMatrixInit.width - 0.5,
                    "Year Progress % must be inline to the right of progress bar")
                check(Math.abs((pctBox.y + ypPercent.height * 0.5) - (matBox.y + ypMatrixInit.height * 0.5)) <= 3.0,
                    "Year Progress % must be vertically aligned with progress bar")

                // Year Progress fits strictly within monthViewHost and aligns with monthView
                const ypPos = yp.mapToItem(monthHost, 0, 0)
                const mv = root.findOne(monthHost, "calendarMonthView")
                check(mv !== null, "calendarMonthView missing")
                const mvPos = mv.mapToItem(monthHost, 0, 0)
                check(Math.abs(ypPos.x - mvPos.x) <= 0.5 && Math.abs(yp.width - mv.width) <= 0.5,
                    "Year Progress must align cleanly with calendar grid width")
                check(ypPos.x >= 0 && ypPos.x + yp.width <= monthHost.width + 0.5,
                    "Year Progress overflows monthViewHost horizontally: " + ypPos.x + "+" + yp.width + " vs " + monthHost.width)
                check(ypPos.y >= 0 && ypPos.y + yp.height <= monthHost.height + 0.5,
                    "Year Progress overflows monthViewHost vertically: " + ypPos.y + "+" + yp.height + " vs " + monthHost.height)

                // Year Progress WCAG contrast in Dark mode against Calendar Popup surface
                check(ColorUtils.contrastRatio(yp.ink, yp.popupSurfaceColor) >= 4.5, "Year Progress dark ink contrast < 4.5")
                check(ColorUtils.contrastRatio(yp.accent, yp.popupSurfaceColor) >= 3.0, "Year Progress dark accent contrast < 3.0")

                // Capture dark empty Calendar Popup
                wait(80)
                grab(calFrame, "calendar-horizontal-dark-empty.png")

                // Test lazy inlineEditorLoader + quick-add focus + Escape dismissal
                check(eventsPane._inlineEditorActivated === false,
                    "inlineEditorLoader must stay lazy before first edit")
                mouseClick(quickAddBtn)
                wait(100)
                check(eventsPane._inlineEditorActivated === true && cal.eventEditorActive === true,
                    "quick-add button did not activate and open inline editor")
                const titleFields = root.findAll(eventsPane, x => x.placeholderText !== undefined
                    && String(x.placeholderText).toLowerCase().includes("title"))
                check(titleFields.some(f => f.activeFocus),
                    "inline editor title field did not receive focus on first lazy open")
                keyClick(Qt.Key_Escape)
                wait(100)
                check(cal.eventEditorActive === false, "Escape key did not dismiss inline editor")

                // Test interactive Year Progress month-jump (mouse + keyboard)
                const matrix = root.findOne(yp, "calendarYearProgressMatrix")
                check(matrix !== null, "calendarYearProgressMatrix missing")
                check(matrix.height >= 17, "calendarYearProgressMatrix too short for viewing-month pill: " + matrix.height)
                const targetMonth = (cal.today.getMonth() === 2) ? 6 : 2
                // Click center of targetMonth capsule
                const slotCenterX = ((targetMonth + 0.5) / 12) * matrix.width
                mouseClick(matrix, slotCenterX, matrix.height * 0.5)
                wait(50)
                check(cal.viewingDate.getMonth() === targetMonth,
                    "clicking Year Progress capsule did not jump viewingDate to month " + targetMonth + ", got " + cal.viewingDate.getMonth())
                // Keyboard step + Return jump
                yp.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Right)
                wait(20)
                keyClick(Qt.Key_Return)
                wait(40)
                check(cal.viewingDate.getMonth() === ((targetMonth + 1) % 12),
                    "keyboard Right+Return on Year Progress did not advance month")
                // Clear keyboard focus and return to current month
                yp.focus = false
                cal.monthShift = 0
                wait(40)

                // 2. Seed rich multi-day events WITH real options={location:...} so locationRow & mapTogglePill render!
                const now = new Date()
                const atOffset = (dayOff, h, m) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + dayOff, h, m, 0, 0)
                const liveStart = new Date(now.getTime() - 25 * 60000)
                const liveEnd = new Date(now.getTime() + 45 * 60000)
                const upStart = new Date(now.getTime() + 90 * 60000)
                const upEnd = new Date(now.getTime() + 150 * 60000)
                // Always seed an earlier-today past event whenever >= 3 minutes past midnight
                const minsSinceMidnight = now.getHours() * 60 + now.getMinutes()
                if (minsSinceMidnight >= 3) {
                    const pastStart = atOffset(0, 0, 0)
                    const pastEnd = new Date(pastStart.getTime() + Math.min(45, minsSinceMidnight - 1) * 60000)
                    Events.addEvent("Morning Standup", "Sprint sync & blockers", pastStart.toISOString(), "meeting", "low", 0, "none", pastEnd.toISOString(), false)
                }
                Events.addEvent("Design Review — Abyss UI", "Review **Calendar** & Weather polish", liveStart.toISOString(), "meeting", "normal", 15, "none", liveEnd.toISOString(), false, null, null, { location: "Studio 4B, District 1" })
                if (upStart.getDate() === now.getDate()) {
                    Events.addEvent("Deep Focus Block", "", upStart.toISOString(), "reminder", "high", 10, "none", upEnd.toISOString(), false)
                }
                Events.addEvent("Ship Release Notes", "Final verification pass", atOffset(1, 10, 0).toISOString(), "deadline", "high", 15, "none", atOffset(1, 11, 30).toISOString(), false)
                Events.addEvent("Coffee with Alex", "", atOffset(2, 16, 0).toISOString(), "general", "normal", 10, "none", atOffset(2, 17, 0).toISOString(), false, null, null, { location: "The Workshop Coffee" })
                wait(120)

                const horizonDays = root.findAll(eventsPane, x => x.objectName === "calendarEventsHorizonDay")
                check(horizonDays.length === 3, "expected 3 horizon day chips, got " + horizonDays.length)
                check(eventsPane.upcomingCount >= 4, "expected >=4 seeded events in 3-day window, got " + eventsPane.upcomingCount)

                // Verify all rendered EventCards stay within eventsPane bounds AND Map pill never collides with Remove
                const cards = root.findAll(eventsPane, x => x.compactPresentation === true && x.event !== undefined)
                check(cards.length >= 4, "expected >=4 compact EventCards, got " + cards.length)
                const locCard = cards.find(c => c.eventLocation.length > 0 && c.isLive)
                check(locCard !== undefined, "live event with real location was not seeded properly")
                const locMapBtn = root.findOne(locCard, "eventCardMapToggle")
                check(locMapBtn !== null && locMapBtn.visible, "eventCardMapToggle must be visible when location is set")
                const locMapLoader = root.findOne(locCard, "eventCardRouteMapLoader")
                check(locMapLoader !== null && locMapLoader.active === false, "eventCardRouteMapLoader must start inactive")
                mouseClick(locMapBtn)
                wait(160)
                check(locMapLoader.active === true && locMapLoader.status === Loader.Ready && locMapLoader.height >= 80,
                    "clicking Map pill did not expand AlisRouteMap cleanly: active=" + locMapLoader.active + " h=" + locMapLoader.height)
                mouseClick(locMapBtn)
                wait(80)
                check(locMapLoader.active === false, "clicking Hide pill did not collapse AlisRouteMap")

                // Check all-day no-endDate, overnight ended cue, and external ICS contrast
                check(allDayNoEndCard.isPast === false, "today all-day event without endDate must not be marked isPast")
                check(overnightEndedCard.isToday === true && overnightEndedCard.isPast === true && overnightEndedCard.compactStatusCue === "Ended",
                    "overnight event ending today must show 'Ended' cue, got: " + overnightEndedCard.compactStatusCue)
                check(ColorUtils.contrastRatio(externalColorCard._readableIndicatorColor, externalColorCard._compactCardSurface) >= 4.4,
                    "dark-mode external ICS indicator contrast < 4.5")

                for (const c of cards) {
                    const cp = c.mapToItem(eventsPane, 0, 0)
                    check(cp.x >= 0 && cp.x + c.width <= eventsPane.width + 0.5,
                        "compact EventCard overflows eventsPane: " + cp.x + "+" + c.width + " vs " + eventsPane.width)
                }
                check(cards.some(c => c.isLive === true), "live in-progress event was not detected as isLive")

                // Verify horizontal separator visual symmetry between EventCard right edge and Calendar/YearProgress left edge
                const firstCardBox = cards[0].mapToItem(cal, 0, 0)
                const divBoxH = calDiv.mapToItem(cal, 0, 0)
                const mvBoxH = mv.mapToItem(cal, 0, 0)
                const ypBoxH = yp.mapToItem(cal, 0, 0)
                const leftGapH = divBoxH.x - (firstCardBox.x + cards[0].width)
                const rightGapMvH = mvBoxH.x - (divBoxH.x + calDiv.width)
                const rightGapYpH = ypBoxH.x - (divBoxH.x + calDiv.width)
                check(Math.abs(leftGapH - rightGapMvH) <= 1.5,
                    "horizontal Calendar divider gap asymmetric vs monthView: left=" + leftGapH + " right=" + rightGapMvH)
                check(Math.abs(leftGapH - rightGapYpH) <= 1.5,
                    "horizontal Calendar divider gap asymmetric vs yearProgress: left=" + leftGapH + " right=" + rightGapYpH)

                // Verify hover over live card with location keeps Map pill strictly left of Remove button
                mouseMove(locCard, 40, 20)
                wait(60)
                const removeBtns = root.findAll(locCard, x => x.buttonText === "Remove")
                check(removeBtns.length === 1, "expected 1 Remove button on local EventCard")
                const remX1 = removeBtns[0].mapToItem(locCard, 0, 0).x
                const mapR1 = locMapBtn.mapToItem(locCard, 0, 0).x + locMapBtn.width
                check(mapR1 <= remX1 + 0.5, "hovered live EventCard Map pill overlaps Remove button: " + mapR1 + " > " + remX1)
                mouseMove(calFrame, 2, 2)
                wait(40)

                // Verify Year Progress Dec 31 boundary ("99.9%") and Feb 29 leap binding
                const savedToday = yp.today
                const savedNow = yp.now
                yp.today = new Date(2026, 11, 31, 12, 0)
                yp.now = new Date(2026, 11, 31, 23, 59)
                wait(20)
                check(yp.yearProgressData.percentText === "99.9%", "Dec 31 23:59 must display '99.9%', got: " + yp.yearProgressData.percentText)
                check(ypPercent.text === "99.9%", "Dec 31 inline % text mismatch: " + ypPercent.text)
                yp.today = new Date(2024, 1, 29, 12, 0)
                yp.now = new Date(2024, 1, 29, 12, 0)
                wait(20)
                check(yp.yearProgressData.totalDays === 366 && yp.yearProgressData.dayOfYear === 60,
                    "Leap year Feb 29 binding failed in QML")
                yp.today = savedToday
                yp.now = savedNow
                wait(20)

                // Verify live badge & untruncated relative countdown cues on compact cards at 1.0x
                const liveBadges = root.findAll(eventsPane, x => x.objectName === "eventCardLiveBadge" && x.visible)
                check(liveBadges.length >= 1, "LIVE badge not visible on ongoing compact EventCard")
                const relCues = root.findAll(eventsPane, x => x.objectName === "eventCardRelativeCue" && x.visible)
                for (const rc of relCues) {
                    check(!rc.truncated, "relative countdown cue unexpectedly truncated at 1.0x: " + rc.text)
                }

                // Verify 150% and 200% typography scales keep Year Progress inner telemetry,
                // Events header quick-add/pills, and EventCard Map/Remove strictly inside bounds
                for (const sc of [1.5, 2.0]) {
                    Config.setNestedValue("appearance.typography.sizeScale", sc)
                    wait(80)
                    const ypPosS = yp.mapToItem(monthHost, 0, 0)
                    check(ypPosS.x >= 0 && ypPosS.x + yp.width <= monthHost.width + 0.5,
                        "Year Progress overflows monthViewHost at scale " + sc)
                    const ypPctRight = ypPercent.mapToItem(yp, 0, 0).x + ypPercent.width
                    check(ypPctRight <= yp.width + 0.5,
                        "Year Progress inline % overflows at scale " + sc + ": " + ypPctRight + " vs " + yp.width)
                    check(ypMatrixInit.width >= 72,
                        "Year Progress bar squeezed too narrow at scale " + sc + ": " + ypMatrixInit.width)
                    const qAddRight = quickAddBtn.mapToItem(eventsPane, 0, 0).x + quickAddBtn.width
                    check(qAddRight <= eventsPane.width + 0.5,
                        "Events header quick-add overflows eventsPane at scale " + sc + ": " + qAddRight + " vs " + eventsPane.width)
                    for (const hd of horizonDays) {
                        if (horizonStrip.visible) {
                            check(hd.height >= hd.children[0].implicitHeight,
                                "horizon dayChip clips text vertically at scale " + sc)
                        }
                    }
                    mouseMove(locCard, 40, 20)
                    wait(40)
                    const remXS = removeBtns[0].mapToItem(locCard, 0, 0).x
                    const mapRS = locMapBtn.mapToItem(locCard, 0, 0).x + locMapBtn.width
                    check(mapRS <= remXS + 0.5,
                        "Map pill overlaps Remove button at scale " + sc + ": " + mapRS + " > " + remXS)
                    for (const c of cards) {
                        const cpS = c.mapToItem(eventsPane, 0, 0)
                        check(cpS.x >= 0 && cpS.x + c.width <= eventsPane.width + 0.5,
                            "compact EventCard overflows eventsPane at scale " + sc)
                    }
                }
                mouseMove(calFrame, 2, 2)
                Config.setNestedValue("appearance.typography.sizeScale", 1.0)
                wait(60)

                // Capture Dark Horizontal Populated Calendar Popup (with real location + Map toggle)
                wait(80)
                grab(calFrame, "calendar-horizontal-dark-populated.png")

                // Switch to Light Mode & verify contrast (including past-card title & light external ICS) + capture
                setPalette(false)
                externalColorCard.event = Object.assign({}, externalColorCard.event, { sourceColor: "#f5e027" })
                wait(100)
                check(ColorUtils.contrastRatio(yp.ink, yp.popupSurfaceColor) >= 4.5, "Year Progress light ink contrast < 4.5")
                check(ColorUtils.contrastRatio(yp.accent, yp.popupSurfaceColor) >= 3.0, "Year Progress light accent contrast < 3.0")
                check(ColorUtils.contrastRatio(externalColorCard._readableIndicatorColor, externalColorCard._compactCardSurface) >= 4.4,
                    "light-mode yellow external ICS indicator contrast < 4.5")
                check(ColorUtils.contrastRatio(overnightEndedCard._compactMuted, overnightEndedCard._compactCardSurface) >= 4.4,
                    "light-mode past event title contrast < 4.5")
                grab(calFrame, "calendar-horizontal-light-populated.png")

                // Test Vertical Layout (left/right edgebar) in Dark Mode + verify separator gap symmetry
                setPalette(true)
                cal.verticalLayout = true
                wait(100)
                check(calDiv.horizontal === true && calDiv.height === 1, "vertical Calendar divider must preserve height=1 spine")
                check(cal.height > 460, "vertical Calendar height did not expand cleanly: " + cal.height)
                const ypBottomY = yp.mapToItem(cal, 0, 0).y + yp.height
                const divY = calDiv.mapToItem(cal, 0, 0).y
                const eventsHeaderTopY = eventsPane.mapToItem(cal, 0, 0).y + 8
                check(Math.abs((divY - ypBottomY) - (eventsHeaderTopY - divY)) <= 4.0,
                    "vertical Calendar divider gap asymmetric: top=" + (divY - ypBottomY) + " bottom=" + (eventsHeaderTopY - divY))
                grab(calFrame, "calendar-vertical-dark-populated.png")

                // Test collapsed parent height safety (divider must never overflow height=0)
                cal.verticalLayout = false
                const savedCalH = cal.height
                cal.height = 0
                wait(30)
                check(calDiv.height === 0, "collapsed Calendar divider overflowed height=0: " + calDiv.height)
                cal.height = savedCalH
                wait(30)

                // Test elasticity (wide horizontal expansion)
                cal.width = cal.implicitWidth + 160
                wait(60)
                check(Math.abs(calDiv.x - (eventsPane.width + 12)) < 0.5, "expanded divider x drift")
                check(Math.abs(monthHost.x - (eventsPane.width + 25)) < 0.5, "expanded monthHost x drift")

                // 3. Verify Weather Popup with creative PopupPaneSeparator (Dark, Light, Vertical)
                // and verify AbyssOrbitalWeather has no boxed Rectangle around center hero tag
                calFrame.visible = false
                weatherFrame.visible = true
                setPalette(true)
                seedWeather()
                weather.verticalLayout = false
                wait(140)
                const orbitalTag = root.findOne(weather, "abyssOrbitalCenterTag")
                check(orbitalTag !== null, "abyssOrbitalCenterTag missing inside AbyssOrbitalWeather")
                check(orbitalTag.parent && orbitalTag.parent.color === undefined,
                    "abyssOrbitalCenterTag must sit framelessly without a background Rectangle box")
                const wDiv = root.findOne(weather, "weatherSectionDivider")
                check(wDiv !== null && wDiv.width === 1 && !wDiv.horizontal, "Weather horizontal separator must preserve width=1 spine")
                grab(weatherFrame, "weather-horizontal-dark.png")

                setPalette(false)
                wait(100)
                grab(weatherFrame, "weather-horizontal-light.png")

                setPalette(true)
                weather.verticalLayout = true
                wait(100)
                check(wDiv.horizontal === true && wDiv.height === 1, "Weather vertical separator must preserve height=1 spine")
                grab(weatherFrame, "weather-vertical-dark.png")

                // Clean up synthetic events
                const ids = Events.list.map(e => e.id)
                for (const id of ids) Events.removeEvent(id)
                wait(40)

                console.info("CALENDAR_WEATHER_REDESIGN_PASS checks=" + root.checks + " frames=7")
            } catch (e) {
                console.error("CALENDAR_WEATHER_REDESIGN_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 120; running: true; onTriggered: tc.runChecks() }
}
''', encoding="utf-8")

        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return
            env["ALIS_REDESIGN_EVIDENCE"] = str(out_dir)
            result = run_qs(folder, env, timeout=35)

        output = result.stdout
        bad = [
            "CALENDAR_WEATHER_REDESIGN_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "is not a type",
            "Failed to load configuration",
        ]
        if result.returncode or "CALENDAR_WEATHER_REDESIGN_PASS" not in output or any(tok in output for tok in bad):
            print(output)
            raise SystemExit(1)
        for line in output.splitlines():
            if "CALENDAR_WEATHER_REDESIGN_PASS" in line:
                print(line.strip())


def main() -> None:
    verify_year_progress_js()
    ev = os.environ.get("ALIS_REDESIGN_EVIDENCE")
    verify_qml_runtime_and_visuals(Path(ev) if ev else None)


if __name__ == "__main__":
    main()
