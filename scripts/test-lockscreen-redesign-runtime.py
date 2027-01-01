#!/usr/bin/env python3
"""Comprehensive silent runtime & geometry test for the Abyss Horizon Lockscreen redesign.

Runs inside an isolated private virtual Wayland / offscreen Quickshell harness
(via native_test_session.py) — never touches the live user session, PAM daemon,
or desktop focus.

Covers:
- Lock.qml clean compilation & zero Waffle references
- Multi-resolution geometry (1024x600 .. 2560x1440 + portrait 768x1024) in BOTH dark
  and full generated Light Mode Material palettes, plus high fontSizeScale (1.35 & 1.5)
- Live D-Bus MPRIS LockMediaWidget rendering, playback controls, and width stability
  across center <-> topLeft <-> bottomLeft clock/notification position switches
- Live D-Bus grouped Notifications expansion, zero latestNotif duplication, Flickable
  scrollability, and left/topLeft/bottomLeft collision avoidance
- Spacebar wake without inserting leading space, rapid first-key capture with animations
  enabled, PasswordChars cursorDelegate hiding caret after focusInEvent, Escape unwind,
  password peek auto-reset, Caps Lock, Ctrl keep-awake, power actions, and OSK input
"""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs


MPRIS_MOCK = r'''
import sys, dbus, dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus()
bus_name = dbus.service.BusName("org.mpris.MediaPlayer2.testplayer", bus)
art_url = sys.argv[1]

class MprisObj(dbus.service.Object):
    def __init__(self):
        super().__init__(bus_name, "/org/mpris/MediaPlayer2")
        self.status = "Playing"
        self.pos = dbus.Int64(65_000_000)
        self.title = "Midnight Horizon (Abyss Mix)"
        self.artist = "Lunar Acoustics"

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, iface, prop):
        return self.GetAll(iface)[prop]

    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        if iface == "org.mpris.MediaPlayer2":
            return {
                "CanQuit": False, "CanRaise": False, "HasTrackList": False,
                "Identity": "TestPlayer", "DesktopEntry": "testplayer",
                "SupportedUriSchemes": dbus.Array([], signature="s"),
                "SupportedMimeTypes": dbus.Array([], signature="s"),
            }
        if iface == "org.mpris.MediaPlayer2.Player":
            return {
                "PlaybackStatus": self.status, "LoopStatus": "None", "Rate": 1.0, "Shuffle": False,
                "Metadata": dbus.Dictionary({
                    "mpris:trackid": dbus.ObjectPath("/org/mpris/MediaPlayer2/Track/1"),
                    "mpris:length": dbus.Int64(214_000_000),
                    "mpris:artUrl": art_url,
                    "xesam:title": self.title,
                    "xesam:artist": dbus.Array([self.artist], signature="s"),
                    "xesam:album": "Abyss Sessions",
                }, signature="sv"),
                "Volume": 0.8, "Position": self.pos, "MinimumRate": 1.0, "MaximumRate": 1.0,
                "CanGoNext": True, "CanGoPrevious": True, "CanPlay": True, "CanPause": True,
                "CanSeek": True, "CanControl": True,
            }
        return {}

    @dbus.service.method("org.mpris.MediaPlayer2.Player")
    def Pause(self):
        self.status = "Paused"
        self.PropertiesChanged("org.mpris.MediaPlayer2.Player", {"PlaybackStatus": self.status}, [])

    @dbus.service.method("org.mpris.MediaPlayer2.Player")
    def Play(self):
        self.status = "Playing"
        self.PropertiesChanged("org.mpris.MediaPlayer2.Player", {"PlaybackStatus": self.status}, [])

    @dbus.service.method("org.mpris.MediaPlayer2.Player")
    def PlayPause(self):
        self.status = "Paused" if self.status == "Playing" else "Playing"
        self.PropertiesChanged("org.mpris.MediaPlayer2.Player", {"PlaybackStatus": self.status}, [])

    @dbus.service.method("org.mpris.MediaPlayer2.Player")
    def Next(self):
        self.title = "Next Track Title"
        self.PropertiesChanged("org.mpris.MediaPlayer2.Player", self.GetAll("org.mpris.MediaPlayer2.Player"), [])

    @dbus.service.method("org.mpris.MediaPlayer2.Player")
    def Previous(self):
        self.title = "Previous Track Title"
        self.PropertiesChanged("org.mpris.MediaPlayer2.Player", self.GetAll("org.mpris.MediaPlayer2.Player"), [])

    @dbus.service.method("org.mpris.MediaPlayer2.Player", in_signature="ox")
    def SetPosition(self, track_id, position):
        self.pos = dbus.Int64(position)

    @dbus.service.signal("org.freedesktop.DBus.Properties", signature="sa{sv}as")
    def PropertiesChanged(self, iface, changed, invalidated):
        pass

obj = MprisObj()
GLib.MainLoop().run()
'''


SEND_NOTIFS = r'''
import sys, time, dbus
bus = dbus.SessionBus()
for _ in range(50):
    try:
        proxy = bus.get_object("org.freedesktop.Notifications", "/org/freedesktop/Notifications")
        iface = dbus.Interface(proxy, "org.freedesktop.Notifications")
        break
    except Exception:
        time.sleep(0.1)
else:
    sys.exit(0)

msgs = [
    ("Notes", "accessories-text-editor", "Fourth app", "Should be in +1 more", 1),
    ("Calendar", "x-office-calendar", "Standup in 10m", "Room B", 1),
    ("Mail", "mail-unread", "Build status", "All checks running", 2),
    ("Discord", "discord", "Old msg 1", "First message body", 1),
    ("Discord", "discord", "Old msg 2", "Second message body", 1),
    ("Discord", "discord", "Latest Discord ping", "Lockscreen review ready", 1),
]
for app, icon, summary, body, urg in msgs:
    iface.Notify(app, dbus.UInt32(0), icon, summary, body, dbus.Array([], signature="s"),
                 dbus.Dictionary({"urgency": dbus.Byte(urg)}, signature="sv"), dbus.Int32(0))
    time.sleep(0.04)
'''


QML_HARNESS = r'''//@ pragma ShellId alis-lockscreen-redesign-test
import QtQuick
import QtTest
import Quickshell
import Quickshell.Services.Mpris
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.functions
import qs.modules.background.widgets.clock as BackgroundClock
import qs.modules.lock

ShellRoot {
    id: harness
    property int checks: 0
    property var lastUnlockedAction: null
    property int unlockedCount: 0
    property int bubbledKeysCount: 0
    property bool expectLiveDbus: __EXPECT_LIVE_DBUS__

    Component.onCompleted: Quickshell.watchFiles = false

    // Compile-check Lock.qml itself (ensure no Waffle refs / broken imports)
    Component {
        id: lockCompCheck
        Lock {}
    }

    LockContext {
        id: lockCtx
        onUnlocked: targetAction => {
            harness.unlockedCount++
            harness.lastUnlockedAction = targetAction
        }
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1920
        implicitHeight: 1080
        color: "#0b0e14"

        Item {
            id: surfaceParent
            width: surface.width
            height: surface.height
            Keys.onPressed: event => {
                harness.bubbledKeysCount++
                event.accepted = false
            }

            LockSurface {
                id: surface
                width: 1920
                height: 1080
                context: lockCtx
            }
        }

        LockMediaWidget {
            id: standaloneMedia
            objectName: "standaloneLockMedia"
            visible: false
            width: 392
            player: null
        }

        BackgroundClock.CookieClock {
            id: desktopCookieCheck
            objectName: "desktopCookieCheck"
            visible: false
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(cond, msg) {
            harness.checks++
            if (!cond)
                throw new Error(msg)
        }

        function settle(ms) {
            wait(ms !== undefined ? ms : 60)
        }

        function applyPalette(dark) {
            Appearance.m3colors.darkmode = dark
            if (dark) {
                Appearance.m3colors.m3background = "#06070b"
                Appearance.m3colors.m3onBackground = "#e3e6f0"
                Appearance.m3colors.m3surface = "#06070b"
                Appearance.m3colors.m3surfaceContainerLow = "#12141a"
                Appearance.m3colors.m3surfaceContainer = "#191c22"
                Appearance.m3colors.m3surfaceContainerHigh = "#23262d"
                Appearance.m3colors.m3surfaceContainerHighest = "#2e3138"
                Appearance.m3colors.m3onSurface = "#e3e6f0"
                Appearance.m3colors.m3onSurfaceVariant = "#c3cad9"
                Appearance.m3colors.m3outlineVariant = "#43474e"
                Appearance.m3colors.m3primary = "#adc6ff"
                Appearance.m3colors.m3onPrimary = "#002e69"
                Appearance.m3colors.m3primaryContainer = "#2b4678"
                Appearance.m3colors.m3onPrimaryContainer = "#d8e2ff"
                Appearance.m3colors.m3secondary = "#bfc6dc"
                Appearance.m3colors.m3onSecondary = "#293041"
                Appearance.m3colors.m3secondaryContainer = "#3f4759"
                Appearance.m3colors.m3onSecondaryContainer = "#dbe2f9"
                Appearance.m3colors.m3tertiary = "#debcd8"
                Appearance.m3colors.m3onTertiary = "#402843"
                Appearance.m3colors.m3error = "#ffb4ab"
                Appearance.m3colors.m3onError = "#690005"
                Appearance.m3colors.m3errorContainer = "#93000a"
                Appearance.m3colors.m3onErrorContainer = "#ffdad6"
                Appearance.m3colors.m3tertiaryContainer = "#573e5c"
                Appearance.m3colors.m3onTertiaryContainer = "#fad8fd"
            } else {
                Appearance.m3colors.m3background = "#f8f9ff"
                Appearance.m3colors.m3onBackground = "#191c20"
                Appearance.m3colors.m3surface = "#f8f9ff"
                Appearance.m3colors.m3surfaceContainerLow = "#f2f3fa"
                Appearance.m3colors.m3surfaceContainer = "#ecedf4"
                Appearance.m3colors.m3surfaceContainerHigh = "#e6e7ee"
                Appearance.m3colors.m3surfaceContainerHighest = "#e1e2e9"
                Appearance.m3colors.m3onSurface = "#191c20"
                Appearance.m3colors.m3onSurfaceVariant = "#43474e"
                Appearance.m3colors.m3outlineVariant = "#c3c6cf"
                Appearance.m3colors.m3primary = "#3b5ba9"
                Appearance.m3colors.m3onPrimary = "#ffffff"
                Appearance.m3colors.m3primaryContainer = "#d8e2ff"
                Appearance.m3colors.m3onPrimaryContainer = "#001a41"
                Appearance.m3colors.m3secondary = "#575e71"
                Appearance.m3colors.m3onSecondary = "#ffffff"
                Appearance.m3colors.m3secondaryContainer = "#dbe2f9"
                Appearance.m3colors.m3onSecondaryContainer = "#141b2c"
                Appearance.m3colors.m3tertiary = "#715573"
                Appearance.m3colors.m3onTertiary = "#ffffff"
                Appearance.m3colors.m3error = "#ba1a1a"
                Appearance.m3colors.m3onError = "#ffffff"
                Appearance.m3colors.m3errorContainer = "#ffdad6"
                Appearance.m3colors.m3onErrorContainer = "#410002"
                Appearance.m3colors.m3tertiaryContainer = "#fad8fd"
                Appearance.m3colors.m3onTertiaryContainer = "#29132e"
            }
        }

        function verifyViewportGeometry(label, w, h) {
            surface.width = w
            surface.height = h
            settle(80)
            check(Math.abs(surface.width - w) < 2 && Math.abs(surface.height - h) < 2,
                label + ": surface size mismatch " + surface.width + "x" + surface.height + " vs " + w + "x" + h)

            const artwork = findChild(surface, "lockArtworkFrame")
            const island = findChild(surface, "lockStatusIsland")
            const stateSeg = findChild(surface, "lockStateSegment")
            const telemetryRow = findChild(surface, "lockTelemetryRow")
            const clockStage = findChild(surface, "lockClockStage")
            const authCard = findChild(surface, "lockAuthCard")
            const statusRibbon = findChild(surface, "lockAuthStatusRibbon")
            const keyboard = findChild(surface, "lockVirtualKeyboard")
            const bottomDock = findChild(surface, "lockBottomDock")
            const weatherCap = findChild(surface, "lockWeatherCapsule")
            const hintPill = findChild(surface, "lockHintPill")
            const powerDock = findChild(surface, "lockPowerDock")
            const mediaPill = findChild(surface, "lockTopMediaPill")
            const mediaDrawer = findChild(surface, "lockMediaDrawer")
            const notifTrigger = findChild(surface, "lockNotifTrigger")
            const notifDrawer = findChild(surface, "lockNotificationsDrawer")
            const mediaLoader = findChild(surface, "lockMediaLoader")
            check(artwork && island && stateSeg && telemetryRow && clockStage && authCard && statusRibbon && keyboard && bottomDock && powerDock && mediaPill && mediaDrawer && notifDrawer,
                label + ": missing core lockscreen landmarks")
            check(hintPill === null, label + ": lockHintPill must be removed from inside wallpaper")
            check(findChild(surface, "lockAmbientDeck") === null,
                label + ": old lockAmbientDeck must be removed so wallpaper size never shrinks")
            for (let ci = 0; ci < artwork.children.length; ci++) {
                const ac = artwork.children[ci]
                if (ac && ac.border !== undefined) {
                    check(ac.border.width === 0, label + ": wallpaper artworkFrame must have zero border, got " + ac.border.width)
                }
            }

            // 1. Ambient framed-artwork view (Abyss Atelier sculpted passepartout + centered bottom plaque)
            surface.closeTopDrawers()
            surface.returnToClock()
            settle(60)
            check(surface.currentView === "clock", label + ": expected clock view")
            check(artwork.x === surface.matSide && Math.abs(artwork.width - surface.innerMatSpanW) < 0.5 && Math.abs(artwork.height - surface.innerMatSpanH) < 0.5,
                label + ": wallpaper artworkFrame shrank (art=" + artwork.width + "x" + artwork.height + " vs mat=" + surface.innerMatSpanW + "x" + surface.innerMatSpanH + ")")
            check(artwork.x > 0 && artwork.y > 0 && artwork.x + artwork.width < w && artwork.y + artwork.height <= bottomDock.y + 1,
                label + ": framed artwork viewport out of passepartout mat bounds")
            check(island.y >= 0 && island.y + island.height <= artwork.y + 1 && island.x >= 0 && island.x + island.width <= w + 1,
                label + ": status rail must sit strictly outside (above) wallpaper artworkFrame")
            check(bottomDock.y + bottomDock.height <= h + 1,
                label + ": bottom plaque out of bounds")
            const clockPos = clockStage.mapToItem(surface, 0, 0)
            const authPos = authCard.mapToItem(surface, 0, 0)
            const powerPos = powerDock.mapToItem(surface, 0, 0)
            check(clockPos.x >= 0 && clockPos.x + clockStage.width <= w + 2,
                label + ": plaque clock horizontal overflow")
            check(authPos.x >= 0 && authPos.x + authCard.width <= w + 2,
                label + ": plaque auth pill horizontal overflow")
            check(Math.abs((authPos.x + authCard.width / 2) - w / 2) <= 2,
                label + ": password bar not horizontally centered on screen (center=" + (authPos.x + authCard.width / 2) + " vs " + (w / 2) + ")")
            check(powerPos.x >= 0 && powerPos.x + powerDock.width <= w + 2,
                label + ": plaque power dock horizontal overflow")
            if (!surface.narrowPlaque) {
                check(clockPos.x + clockStage.width <= authPos.x + 2,
                    label + ": plaque clock overlaps auth pill (" + (clockPos.x + clockStage.width) + " > " + authPos.x + ")")
                check(authPos.x + authCard.width <= powerPos.x + 2,
                    label + ": plaque auth pill overlaps power dock (" + (authPos.x + authCard.width) + " > " + powerPos.x + ")")
            }
            const notifLoader = findChild(surface, "lockNotificationsLoader")
            function overlapsRect(ax, ay, aw, ah, bx, by, bw, bh) {
                return (ax + aw > bx + 1) && (ax < bx + bw - 1) && (ay + ah > by + 1) && (ay < by + bh - 1)
            }
            // At rest, dropdown drawers stay collapsed so nothing covers the wallpaper
            check(!mediaDrawer.visible && !notifDrawer.visible,
                label + ": top dropdown drawers must stay collapsed at rest")
            if (mediaPill.visible) {
                const mpPos = mediaPill.mapToItem(surface, 0, 0)
                const stPos = stateSeg.mapToItem(surface, 0, 0)
                check(mpPos.y >= 0 && mpPos.y + mediaPill.height <= artwork.y + 1,
                    label + ": lockTopMediaPill extends into wallpaper (" + (mpPos.y + mediaPill.height) + " > " + artwork.y + ")")
                check(Math.abs((mpPos.x + mediaPill.width / 2) - w / 2) <= 2,
                    label + ": lockTopMediaPill not centered on screen")
                if (stateSeg.visible) {
                    check(stPos.x + stateSeg.width <= mpPos.x + 2,
                        label + ": lockTopMediaPill overlaps lockStateSegment (" + (stPos.x + stateSeg.width) + " > " + mpPos.x + ")")
                }
                if (telemetryRow.opacity > 0.1 && telemetryRow.visible) {
                    const trPos = telemetryRow.mapToItem(surface, 0, 0)
                    check(mpPos.x + mediaPill.width <= trPos.x + 2,
                        label + ": lockTopMediaPill overlaps telemetryRow (" + (mpPos.x + mediaPill.width) + " > " + trPos.x + ")")
                }
                if (notifTrigger && notifTrigger.visible) {
                    const ntPos = notifTrigger.mapToItem(surface, 0, 0)
                    check(mpPos.x + mediaPill.width <= ntPos.x + 2,
                        label + ": lockTopMediaPill overlaps lockNotifTrigger (" + (mpPos.x + mediaPill.width) + " > " + ntPos.x + ")")
                }
                const fallbackFilament = findChild(surface, "lockHorizonFilamentFallback")
                if (fallbackFilament && fallbackFilament.visible) {
                    const fPos = fallbackFilament.mapToItem(surface, 0, 0)
                    check(fPos.y + fallbackFilament.height <= authPos.y + 1 && fPos.y >= bottomDock.y - 1,
                        label + ": fallback horizon filament misplaced relative to authCard (filY=" + fPos.y + " authY=" + authPos.y + " dockY=" + bottomDock.y + ")")
                }
            }

            // 2. Authenticate view (without OSK)
            surface.switchToLogin()
            settle(80)
            const islandBottom = island.y + island.height
            const authPosLogin = authCard.mapToItem(surface, 0, 0)
            check(authPosLogin.x >= 0 && authPosLogin.x + authCard.width <= w + 1,
                label + ": authCard horizontal overflow")
            check(Math.abs((authPosLogin.x + authCard.width / 2) - w / 2) <= 2,
                label + ": login authCard not horizontally centered on screen (center=" + (authPosLogin.x + authCard.width / 2) + " vs " + (w / 2) + ")")
            check(authPosLogin.y >= bottomDock.y - 1 && authPosLogin.y + authCard.height <= h + 1,
                label + ": authCard outside bottom plaque")

            // 3. Authenticate view WITH Virtual Keyboard + Error + Armed Power Action (worst-case vertical stack!)
            const errFeedback = findChild(surface, "lockErrorFeedback")
            const cancelPowerBtn = findChild(surface, "lockCancelPowerButton")
            surface.oskVisible = true
            surface.hasAttemptedUnlock = true
            GlobalStates.screenUnlockFailed = true
            lockCtx.targetAction = LockContext.ActionEnum.Poweroff
            settle(80)
            check(keyboard.visible, label + ": OSK not visible")
            check(errFeedback && errFeedback.visible, label + ": expected lockErrorFeedback visible in OSK worst-case")
            check(cancelPowerBtn && cancelPowerBtn.visible, label + ": expected lockCancelPowerButton visible in OSK worst-case")
            check(statusRibbon.y >= 0 && statusRibbon.y + statusRibbon.height <= artwork.y + 1,
                label + ": [OSK worst-case] statusRibbon must sit outside (above) wallpaper (" + (statusRibbon.y + statusRibbon.height) + " > " + artwork.y + ")")
            const statePos = stateSeg.mapToItem(surface, 0, 0)
            const ribbonPos = statusRibbon.mapToItem(surface, 0, 0)
            check(ribbonPos.x >= statePos.x + stateSeg.width - 1,
                label + ": [OSK worst-case] statusRibbon overlaps lockStateSegment (" + ribbonPos.x + " < " + (statePos.x + stateSeg.width) + ")")
            if (telemetryRow.opacity > 0.1) {
                const telePos = telemetryRow.mapToItem(surface, 0, 0)
                check(ribbonPos.x + statusRibbon.width <= telePos.x + 1,
                    label + ": [OSK worst-case] statusRibbon overlaps right telemetry (" + (ribbonPos.x + statusRibbon.width) + " > " + telePos.x + ")")
            }
            check(keyboard.y >= islandBottom - 1 && keyboard.y >= statusRibbon.y + statusRibbon.height - 1,
                label + ": [OSK worst-case] OSK overlaps top mat rail (" + keyboard.y + " < " + islandBottom + ")")
            check(keyboard.y + keyboard.height <= bottomDock.y + 1,
                label + ": [OSK worst-case] OSK overlaps bottomDock (" + (keyboard.y + keyboard.height) + " > " + bottomDock.y + ")")
            // Failed-unlock authCard fill must stay a subtle 24% error tint, keeping strong readability
            const errCardTextRatio = ColorUtils.contrastRatio(surface.surfaceText, authCard.color)
            check(errCardTextRatio >= 5.0,
                label + ": failed-unlock authCard fill has poor text contrast (" + errCardTextRatio.toFixed(2) + ", bg=" + authCard.color + ")")

            // Reset worst-case state
            GlobalStates.screenUnlockFailed = false
            surface.hasAttemptedUnlock = false
            lockCtx.resetTargetAction()
            surface.oskVisible = false
            surface.returnToClock()
            settle(40)
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                GlobalStates.screenLocked = true
                // Disable animations so geometry measurements settle deterministically in headless tests
                Config.setNestedValue("performance.reduceAnimations", true)
                Config.setNestedValue("lock.status.enable", true)
                Config.setNestedValue("lock.showLockedText", true)
                Config.setNestedValue("lock.clock.style", "default")
                Config.setNestedValue("lock.clock.position", "center")
                Config.setNestedValue("lock.widgets.weather", true)
                Config.setNestedValue("lock.widgets.media", true)
                Config.setNestedValue("lock.widgets.hintText", true)
                Config.setNestedValue("lock.widgets.powerButtons", true)
                Config.setNestedValue("lock.security.requirePasswordToPower", true)
                Config.setNestedValue("lock.notifications.enable", true)
                Config.setNestedValue("lock.notifications.maxCount", 3)
                Config.setNestedValue("lock.notifications.showBody", true)
                Config.setNestedValue("appearance.typography.sizeScale", 1.0)
                Weather.data = { temp: "26°C", city: "Saigon", wCode: "113", uv: 2, humidity: "60%", sunrise: "06:00", sunset: "18:00", wind: "5 km/h", feelsLike: "28°C", visability: "10 km" }
                settle(80)

                // 0. Lock.qml compiles cleanly with zero errors
                check(lockCompCheck.status === Component.Ready,
                    "Lock.qml failed to compile: " + lockCompCheck.errorString())

                // 1. Live D-Bus MPRIS Top Pill + Abyss Top-Edge Drawers + Exact 0px Wallpaper Size Invariance
                if (harness.expectLiveDbus) {
                    tryVerify(() => MprisController.activePlayer !== null && MprisController.activePlayer.trackTitle.length > 0, 5000)
                    tryVerify(() => Notifications.list.length >= 6 && Notifications.appNameList.length >= 4, 6000)
                    settle(120)

                    const artwork = findChild(surface, "lockArtworkFrame")
                    const bottomDock = findChild(surface, "lockBottomDock")
                    const mediaPill = findChild(surface, "lockTopMediaPill")
                    const mediaTitle = findChild(surface, "lockTopMediaTitle")
                    const topPlayBtn = findChild(surface, "lockTopMediaPlayBtn")
                    const mediaDrawer = findChild(surface, "lockMediaDrawer")
                    const mediaLoader = findChild(surface, "lockMediaLoader")
                    const notifTrigger = findChild(surface, "lockNotifTrigger")
                    const notifDrawer = findChild(surface, "lockNotificationsDrawer")
                    const notifLoader = findChild(surface, "lockNotificationsLoader")
                    check(artwork && bottomDock && mediaPill && mediaTitle && topPlayBtn && mediaDrawer && mediaLoader && notifTrigger && notifDrawer && notifLoader,
                        "missing top-mat media pill or drawer controls")

                    // Verify exact 0px Wallpaper invariance across media/notifications off vs on vs drawer open
                    for (const [vw, vh] of [[1920, 1200], [1280, 720], [800, 600], [768, 1024]]) {
                        surface.width = vw
                        surface.height = vh
                        surface.closeTopDrawers()
                        Config.setNestedValue("lock.widgets.media", false)
                        Config.setNestedValue("lock.notifications.enable", false)
                        settle(40)
                        const baseX = artwork.x
                        const baseY = artwork.y
                        const baseW = artwork.width
                        const baseH = artwork.height

                        Config.setNestedValue("lock.widgets.media", true)
                        Config.setNestedValue("lock.notifications.enable", true)
                        settle(40)
                        check(Math.abs(artwork.x - baseX) < 0.5 && Math.abs(artwork.y - baseY) < 0.5
                            && Math.abs(artwork.width - baseW) < 0.5 && Math.abs(artwork.height - baseH) < 0.5,
                            "wallpaper geometry shifted on " + vw + "x" + vh + " when media+notif turned ON ("
                            + baseX + "," + baseY + " " + baseW + "x" + baseH + " -> "
                            + artwork.x + "," + artwork.y + " " + artwork.width + "x" + artwork.height + ")")

                        surface.toggleMediaDrawer()
                        settle(40)
                        check(Math.abs(artwork.x - baseX) < 0.5 && Math.abs(artwork.y - baseY) < 0.5
                            && Math.abs(artwork.width - baseW) < 0.5 && Math.abs(artwork.height - baseH) < 0.5,
                            "wallpaper geometry shifted on " + vw + "x" + vh + " when media drawer opened")
                        surface.closeTopDrawers()
                    }
                    surface.width = 1920
                    surface.height = 1080
                    settle(40)

                    // Top pill shows live track & collapsed drawer stays hidden + idle
                    check(mediaPill.visible && mediaTitle.text === "Midnight Horizon (Abyss Mix)",
                        "lockTopMediaPill title mismatch: " + mediaTitle.text)
                    check(!mediaDrawer.visible && !notifDrawer.visible,
                        "drawers must be closed at rest")
                    check(mediaLoader.item === null || !mediaLoader.item.presentationActive,
                        "LockMediaWidget timers must stay inactive while drawer is closed")

                    // Exercise live MPRIS pause/resume directly from the Top Media Pill button
                    topPlayBtn.clicked()
                    tryVerify(() => MprisController.activePlayer.isPlaying === false, 2000)
                    topPlayBtn.clicked()
                    tryVerify(() => MprisController.activePlayer.isPlaying === true, 2000)
                    check(MprisController.activePlayer.isPlaying === true, "live MPRIS playback toggle from top pill failed")

                    // Toggle/pin Media Drawer open -> fits cleanly below matTop, loads full widget, Escape & wallpaper-click close it
                    surface.toggleMediaDrawer()
                    tryVerify(() => mediaDrawer.visible && mediaLoader.item !== null, 3000)
                    settle(60)
                    check(mediaDrawer.y === artwork.y && mediaDrawer.y + mediaDrawer.height <= bottomDock.y + 1,
                        "lockMediaDrawer out of vertical bounds: y=" + mediaDrawer.y + " h=" + mediaDrawer.height + " dockY=" + bottomDock.y)
                    check(mediaLoader.item.drawerVisible === true && mediaLoader.item.presentationActive === true,
                        "LockMediaWidget presentationActive did not activate when drawer opened")
                    check(mediaLoader.width <= 372, "mediaLoader width out of bounds: " + mediaLoader.width)

                    // Escape closes open Media Drawer FIRST without leaving clock view
                    surface.forceActiveFocus()
                    settle(20)
                    keyClick(Qt.Key_Escape)
                    settle(40)
                    check(!surface.mediaDrawerOpen && !mediaDrawer.visible && surface.currentView === "clock",
                        "Escape should close open media drawer without disrupting view")

                    // Yield check: Caps Lock / auth error suppresses top media pill & closes drawer
                    surface.toggleMediaDrawer()
                    tryVerify(() => mediaDrawer.visible, 2000)
                    KeyboardIndicators.capsLock = true
                    settle(40)
                    check(!mediaPill.visible && !surface.mediaDrawerOpen && !mediaDrawer.visible,
                        "top media pill/drawer must yield to authStatusRibbon when Caps Lock turns on")
                    KeyboardIndicators.capsLock = false
                    settle(40)

                    // Notification Top Trigger & Drawer verification
                    check(notifTrigger.visible, "lockNotifTrigger must be visible when lock notifications enabled")
                    surface.toggleNotifDrawer()
                    tryVerify(() => notifDrawer.visible && notifLoader.item !== null, 3000)
                    settle(100)
                    check(notifDrawer.y === artwork.y && notifDrawer.y + notifDrawer.height <= bottomDock.y + 1,
                        "lockNotificationsDrawer out of vertical bounds")
                    check(notifLoader.width <= 372, "notifLoader width out of bounds: " + notifLoader.width)

                    // Exercise multi-notification group de-duplication & Flickable scrolling inside dropdown
                    const notifCol = findChild(notifLoader.item, "lockNotificationsColumn")
                    check(notifCol !== null, "lockNotificationsColumn missing inside Flickable")
                    let discordGroup = null
                    for (let i = 0; i < notifCol.children.length; i++) {
                        const c = notifCol.children[i]
                        if (c && c.groupCount && c.groupCount > 1) { discordGroup = c; break }
                    }
                    check(discordGroup !== null && discordGroup.groupCount === 3,
                        "expected Discord group with 3 notifications")
                    check(discordGroup.latestNotif.summary === "Latest Discord ping",
                        "latestNotif mismatch: " + discordGroup.latestNotif.summary)
                    check(discordGroup.olderNotifs.length === 2
                        && discordGroup.olderNotifs[0].summary === "Old msg 2"
                        && discordGroup.olderNotifs[1].summary === "Old msg 1",
                        "grouped notification de-duplication / ordering wrong")
                    discordGroup.expanded = true
                    settle(60)
                    check(notifLoader.item.contentHeight === notifCol.implicitHeight,
                        "Flickable contentHeight did not track expanded notification column")

                    // Verify notification icon badges guarantee simultaneous contrast against BOTH dark
                    // symbolic icons (#000000 / #232629) AND light symbolic icons (#dedede / #fcfcfc)
                    // in BOTH Dark and Light modes, AND verify string urgency ("critical") activates critical styling!
                    for (const darkMode of [true, false]) {
                        applyPalette(darkMode)
                        settle(40)
                        let checkedBadges = 0
                        let sawCriticalBadge = false
                        let sawNormalBadge = false
                        for (let i = 0; i < notifCol.children.length; i++) {
                            const grp = notifCol.children[i]
                            if (!grp || !grp.latestNotif) continue
                            const badge = findChild(grp, "lockNotifIconBadge")
                            check(badge !== null, "missing lockNotifIconBadge for notification app " + grp.modelData)
                            if (String(grp.modelData) === "Mail") {
                                check(badge.isCritical === true,
                                    "critical notification 'Mail' failed to normalize urgency='critical' into isCritical=true")
                                sawCriticalBadge = true
                            } else {
                                check(badge.isCritical === false,
                                    "normal notification '" + grp.modelData + "' unexpectedly marked isCritical=true")
                                sawNormalBadge = true
                            }
                            if (badge.rendersThemeIcon) {
                                const modeLbl = darkMode ? "Dark" : "Light"
                                const blackRatio = ColorUtils.contrastRatio("#000000", badge.color)
                                const darkSvgRatio = ColorUtils.contrastRatio("#232629", badge.color)
                                const lightSvgRatio = ColorUtils.contrastRatio("#dedede", badge.color)
                                const whiteSvgRatio = ColorUtils.contrastRatio("#fcfcfc", badge.color)
                                check(blackRatio >= 4.0 && darkSvgRatio >= 3.1,
                                    modeLbl + " Mode theme-icon badge contrast too low for dark symbolic icons ("
                                    + grp.modelData + "): black=" + blackRatio.toFixed(2) + " #232629=" + darkSvgRatio.toFixed(2) + " bg=" + badge.color)
                                check(lightSvgRatio >= 3.1 && whiteSvgRatio >= 4.0,
                                    modeLbl + " Mode theme-icon badge contrast too low for light symbolic icons ("
                                    + grp.modelData + "): #dedede=" + lightSvgRatio.toFixed(2) + " #fcfcfc=" + whiteSvgRatio.toFixed(2) + " bg=" + badge.color)
                                checkedBadges++
                            }
                        }
                        check(checkedBadges >= 2, "expected at least 2 theme-icon notification badges checked in " + (darkMode ? "Dark" : "Light") + " Mode")
                        check(sawCriticalBadge && sawNormalBadge,
                            "expected both critical (Mail) and normal badges verified: crit=" + sawCriticalBadge + " norm=" + sawNormalBadge)
                    }
                    applyPalette(true)
                    settle(30)

                    // Escape closes open notification drawer
                    keyClick(Qt.Key_Escape)
                    settle(40)
                    check(!surface.notifDrawerOpen && !notifDrawer.visible,
                        "Escape did not close open notification drawer")

                    // Drawer geometry stability across clock & notification position switches
                    surface.width = 1366; surface.height = 768
                    for (const [cPos, nPos] of [["topLeft", "left"], ["bottomLeft", "left"], ["topLeft", "auto"], ["center", "auto"]]) {
                        Config.setNestedValue("lock.clock.position", cPos)
                        Config.setNestedValue("lock.notifications.position", nPos)
                        settle(60)
                        check(mediaLoader.width <= 372,
                            "mediaLoader width broke after switching to " + cPos + "/" + nPos + ": " + mediaLoader.width)
                        check(notifLoader.width <= 372,
                            "notifLoader width broke after switching to " + cPos + "/" + nPos + ": " + notifLoader.width)
                    }
                    Config.setNestedValue("lock.clock.position", "center")
                    Config.setNestedValue("lock.notifications.position", "auto")
                    settle(40)
                }

                // 2. Boundary viewport geometry checks in BOTH real Dark and real Light Material palettes
                for (const dark of [true, false]) {
                    applyPalette(dark)
                    settle(40)
                    const mode = dark ? "dark" : "light"
                    verifyViewportGeometry(mode + "@768x600", 768, 600)
                    verifyViewportGeometry(mode + "@800x600", 800, 600)
                    verifyViewportGeometry(mode + "@1024x600", 1024, 600)
                    verifyViewportGeometry(mode + "@1280x720", 1280, 720)
                    verifyViewportGeometry(mode + "@1366x768", 1366, 768)
                    verifyViewportGeometry(mode + "@1920x1080", 1920, 1080)
                    verifyViewportGeometry(mode + "@2560x1440", 2560, 1440)
                    verifyViewportGeometry(mode + "@768x1024", 768, 1024)
                    // Media-only shelf on short narrow viewport (notifications disabled)
                    Config.setNestedValue("lock.notifications.enable", false)
                    settle(40)
                    verifyViewportGeometry(mode + "-mediaOnly@800x600", 800, 600)
                    Config.setNestedValue("lock.notifications.enable", true)
                    settle(40)
                }

                // 2b. High fontSizeScale (1.35 and 1.5) stress verification!
                applyPalette(true)
                for (const scale of [1.35, 1.5]) {
                    Config.setNestedValue("appearance.typography.sizeScale", scale)
                    settle(60)
                    verifyViewportGeometry("scale" + scale + "@1024x600", 1024, 600)
                    verifyViewportGeometry("scale" + scale + "@1366x768", 1366, 768)
                    verifyViewportGeometry("scale" + scale + "@768x1024", 768, 1024)
                }
                Config.setNestedValue("appearance.typography.sizeScale", 1.0)
                surface.width = 1920
                surface.height = 1080
                settle(60)

                // 3. Clock styles (default, minimal, analog) & positions (center, topLeft, bottomLeft)
                const clockText = findChild(surface, "lockClockText")
                const dateText = findChild(surface, "lockDateText")
                const clockStage = findChild(surface, "lockClockStage")
                check(clockText && dateText && clockStage, "missing clock children")
                check(clockText.text.length > 0, "lockClockText is empty")
                check(dateText.text.length > 0, "lockDateText is empty")
                Config.setNestedValue("lock.clock.style", "default")
                settle(40)
                check(clockText.font.variableAxes && clockText.font.variableAxes.wght >= 600,
                    "default clock must set variableAxes.wght >= 600, got " + JSON.stringify(clockText.font.variableAxes))
                Config.setNestedValue("lock.clock.style", "minimal")
                settle(40)
                check(clockText.font.variableAxes && clockText.font.variableAxes.wght <= 350,
                    "minimal clock must set variableAxes.wght <= 350, got " + JSON.stringify(clockText.font.variableAxes))

                // Analog CookieClock: must always show non-hide hour & minute hands and suppress redundant date bubbles
                // Meanwhile standalone desktop CookieClock must keep its exact default Config bindings unchanged!
                Config.setNestedValue("background.widgets.clock.cookie.hourHandStyle", "hollow")
                Config.setNestedValue("background.widgets.clock.cookie.minuteHandStyle", "hide")
                Config.setNestedValue("background.widgets.clock.cookie.secondHandStyle", "hide")
                Config.setNestedValue("background.widgets.clock.cookie.dateStyle", "bubble")
                settle(30)
                check(desktopCookieCheck.hourHandStyle === "hollow"
                    && desktopCookieCheck.minuteHandStyle === "hide"
                    && desktopCookieCheck.secondHandStyle === "hide"
                    && desktopCookieCheck.dateStyle === "bubble",
                    "desktop CookieClock defaults changed unexpectedly: " + desktopCookieCheck.diagnosticReport)

                Config.setNestedValue("background.widgets.clock.cookie.hourHandStyle", "hide")
                Config.setNestedValue("background.widgets.clock.cookie.minuteHandStyle", "hide")
                Config.setNestedValue("background.widgets.clock.cookie.dateStyle", "bubble")
                Config.setNestedValue("lock.clock.style", "analog")
                tryVerify(() => findChild(surface, "lockAnalogCookieClock") !== null, 3000)
                settle(50)
                const analogCookie = findChild(surface, "lockAnalogCookieClock")
                check(analogCookie !== null, "lockAnalogCookieClock missing in analog mode")
                check(analogCookie.hourHandStyle !== "hide" && analogCookie.hourHandStyle !== "none",
                    "analog lockscreen clock must fall back from hidden hour hand, got: " + analogCookie.hourHandStyle)
                check(analogCookie.minuteHandStyle !== "hide" && analogCookie.minuteHandStyle !== "none",
                    "analog lockscreen clock must fall back from hidden minute hand, got: " + analogCookie.minuteHandStyle)
                check(analogCookie.dateStyle === "hide",
                    "analog lockscreen CookieClock must suppress duplicate date bubbles, got: " + analogCookie.dateStyle)
                // Analog CookieClock must scale proportionally around its 230px native dial so hands never protrude on 1024x600 or shrink on 1.5x
                check(analogCookie.implicitSize === 230,
                    "analog lockscreen CookieClock must keep 230px native hand geometry and scale proportionally, got implicitSize=" + analogCookie.implicitSize)
                surface.width = 1024; surface.height = 600
                settle(40)
                check(analogCookie.scale < 0.85 && analogCookie.scale > 0.65,
                    "analog CookieClock did not proportionally downscale on 1024x600: scale=" + analogCookie.scale)
                surface.width = 1920; surface.height = 1080
                Config.setNestedValue("appearance.typography.sizeScale", 1.5)
                settle(40)
                check(analogCookie.scale > 1.15,
                    "analog CookieClock did not proportionally upscale on 1920x1080@1.5: scale=" + analogCookie.scale)
                Config.setNestedValue("appearance.typography.sizeScale", 1.0)
                settle(40)
                Config.setNestedValue("background.widgets.clock.cookie.hourHandStyle", "classic")
                Config.setNestedValue("background.widgets.clock.cookie.minuteHandStyle", "classic")
                settle(40)
                check(analogCookie.hourHandStyle === "classic" && analogCookie.minuteHandStyle === "classic",
                    "analog lockscreen clock must honor explicit visible user hand styles")
                Config.setNestedValue("background.widgets.clock.cookie.hourHandStyle", "hollow")
                Config.setNestedValue("background.widgets.clock.cookie.minuteHandStyle", "hide")

                for (const style of ["default", "minimal", "analog"]) {
                    Config.setNestedValue("lock.clock.style", style)
                    for (const pos of ["center", "topLeft", "bottomLeft"]) {
                        Config.setNestedValue("lock.clock.position", pos)
                        settle(50)
                        check(clockStage.x >= 0 && clockStage.y >= 0,
                            "clock stage negative coord for " + style + "/" + pos)
                        check(clockStage.x + clockStage.width <= surface.width + 2,
                            "clock stage overflows right for " + style + "/" + pos)
                    }
                }
                Config.setNestedValue("lock.clock.style", "default")
                Config.setNestedValue("lock.clock.position", "center")
                settle(40)

                // 4. Ambient -> Authenticate transitions, Space wake, bare modifier ignore, rapid first-key capture
                const pwdInput = findChild(surface, "lockPasswordInput")
                const loginView = findChild(surface, "lockLoginView")
                const peekBtn = findChild(surface, "lockPasswordPeekButton")
                const submitBtn = findChild(surface, "lockSubmitButton")
                const backBtn = findChild(surface, "lockBackButton")
                check(pwdInput && loginView && peekBtn && submitBtn && backBtn, "missing auth card controls")

                surface.returnToClock()
                settle(40)
                surface.forceActiveFocus()
                settle(30)
                check(surface.currentView === "clock" && loginView.visible, "should start in clock view with inline plaque auth pill visible")

                // Bare Shift must NOT transition to login
                keyPress(Qt.Key_Shift)
                keyRelease(Qt.Key_Shift)
                settle(20)
                check(surface.currentView === "clock", "bare Shift must not switch to login")

                // Hardware media, volume, brightness, system & function keys must NOT wake login or swallow events
                const nonWakeKeys = [
                    Qt.Key_VolumeUp, Qt.Key_VolumeDown, Qt.Key_VolumeMute,
                    Qt.Key_MediaPlay, Qt.Key_MediaPause, Qt.Key_MediaTogglePlayPause,
                    Qt.Key_MediaNext, Qt.Key_MediaPrevious, Qt.Key_MediaStop,
                    Qt.Key_MonBrightnessUp, Qt.Key_MonBrightnessDown,
                    Qt.Key_KeyboardBrightnessUp, Qt.Key_KeyboardBrightnessDown,
                    Qt.Key_Print, Qt.Key_ScrollLock, Qt.Key_Pause,
                    Qt.Key_Sleep, Qt.Key_PowerOff, Qt.Key_Help, Qt.Key_MediaLast,
                    Qt.Key_F1, Qt.Key_F5, Qt.Key_F12
                ]
                for (const keyCode of nonWakeKeys) {
                    const beforeBubble = harness.bubbledKeysCount
                    keyClick(keyCode)
                    settle(15)
                    check(surface.currentView === "clock",
                        "non-wake key " + keyCode + " must NOT switch from clock to login")
                    check(harness.bubbledKeysCount > beforeBubble,
                        "non-wake key " + keyCode + " was swallowed (event.accepted must remain false)")
                }

                // Ctrl/Alt/Meta compositor shortcuts on ambient view must NOT wake login or swallow events
                for (const [label, key, mod] of [
                    ["Alt+P", Qt.Key_P, Qt.AltModifier],
                    ["Ctrl+P", Qt.Key_P, Qt.ControlModifier],
                    ["Ctrl+Space", Qt.Key_Space, Qt.ControlModifier]
                ]) {
                    const beforeModBubble = harness.bubbledKeysCount
                    keyClick(key, mod)
                    settle(20)
                    check(surface.currentView === "clock",
                        label + " shortcut on ambient view must not wake login")
                    check(harness.bubbledKeysCount > beforeModBubble,
                        label + " shortcut on ambient view was swallowed")
                }

                // Shifted uppercase first key wakes login and captures uppercase char
                keyClick("P")
                settle(30)
                check(surface.currentView === "login" && pwdInput.text === "P",
                    "Shift+P on ambient view must wake login and capture 'P', got '" + pwdInput.text + "'")
                surface.returnToClock()
                settle(30)
                surface.forceActiveFocus()
                settle(20)

                // Space from clock view wakes login cleanly WITHOUT inserting a leading space
                keyClick(Qt.Key_Space)
                settle(40)
                check(surface.currentView === "login" && pwdInput.text === "" && lockCtx.currentText === "",
                    "Space on clock view must wake login with empty password, got '" + pwdInput.text + "'")

                // Return to clock and test rapid typing with animations enabled
                surface.returnToClock()
                settle(40)
                surface.forceActiveFocus()
                settle(30)
                Config.setNestedValue("performance.reduceAnimations", false)
                settle(20)
                keyClick(Qt.Key_P)
                keyClick(Qt.Key_A)
                keyClick(Qt.Key_S)
                keyClick(Qt.Key_S)
                settle(80)
                check(surface.currentView === "login" && loginView.visible, "typing did not switch to login")
                check(pwdInput.text.toLowerCase() === "pass" && lockCtx.currentText.toLowerCase() === "pass",
                    "first-key / rapid typing dropped chars: got '" + pwdInput.text + "'")
                // Verify PasswordChars cursorDelegate stays hidden even when pwdInput has activeFocus
                Config.setNestedValue("lock.materialShapeChars", true)
                pwdInput.forceActiveFocus()
                settle(30)
                check(pwdInput.useMaterialShapes === true, "expected materialShapeChars active")
                check(pwdInput.cursorDelegate !== null, "explicit cursorDelegate required so focusInEvent cannot paint caret over shapes")

                // Long password (36 chars) clipping, scroll safety & live Dark -> Light color reactivity
                const savedPwd = pwdInput.text
                const authCard = findChild(surface, "lockAuthCard")
                applyPalette(true)
                settle(30)
                pwdInput.text = "a1b2c3d4e5f6g7h8i9j0k1l2m3n4o5p6q7r8"
                settle(60)
                const pwdChars = findChild(surface, "lockPasswordChars")
                check(pwdChars !== null && pwdChars.visible, "lockPasswordChars missing for long password")
                check(pwdChars.clip === true, "PasswordChars must explicitly set clip: true")
                check(pwdChars.width <= pwdInput.width + 1, "PasswordChars width overflowed input: " + pwdChars.width + " > " + pwdInput.width)
                check(pwdChars.contentWidth > pwdChars.width, "expected 36-char PasswordChars to exceed viewport width")
                check(pwdChars.contentX > 0, "expected 36-char PasswordChars to scroll contentX > 0, got " + pwdChars.contentX)
                check(authCard && authCard.width <= 442, "long password stretched authCard width to " + (authCard ? authCard.width : -1))
                // Flip Dark -> Light while password already typed; shapes must stay high-contrast against light input!
                applyPalette(false)
                settle(40)
                check(ColorUtils.contrastRatio(pwdChars.charColor, surface.surfaceControl) >= 5.0,
                    "PasswordChars charColor lost contrast after Dark->Light flip: ratio="
                    + ColorUtils.contrastRatio(pwdChars.charColor, surface.surfaceControl).toFixed(2))
                applyPalette(true)
                settle(30)
                // Non-wake hardware keys must also pass through (accepted=false) while loginPasswordField has focus
                pwdInput.forceActiveFocus()
                settle(20)
                const textBeforeMediaKey = pwdInput.text
                for (const keyCode of [Qt.Key_VolumeUp, Qt.Key_MediaPlay, Qt.Key_MonBrightnessUp, Qt.Key_F5]) {
                    const beforeLoginBubble = harness.bubbledKeysCount
                    keyClick(keyCode)
                    settle(15)
                    check(harness.bubbledKeysCount > beforeLoginBubble,
                        "non-wake key " + keyCode + " was swallowed in login view")
                    check(pwdInput.text === textBeforeMediaKey,
                        "non-wake key " + keyCode + " modified password text in login view")
                }
                pwdInput.text = savedPwd
                settle(30)

                Config.setNestedValue("performance.reduceAnimations", true)
                settle(20)

                // 5. Password Peek button & auto-reset security behavior
                check(peekBtn.visible, "peek button must be visible when password non-empty")
                check(pwdInput.echoMode === TextInput.Password, "password must start masked")
                peekBtn.clicked()
                settle(20)
                check(surface.passwordRevealed && pwdInput.echoMode === TextInput.Normal,
                    "peek toggle did not reveal password")
                peekBtn.clicked()
                settle(20)
                check(!surface.passwordRevealed && pwdInput.echoMode === TextInput.Password,
                    "second peek toggle did not re-mask password")
                // Auto-reset when text cleared via Escape
                peekBtn.clicked()
                settle(20)
                check(surface.passwordRevealed, "expected revealed before Escape")

                // 6. Escape unwind ladder: text -> targetAction -> OSK -> clock
                keyClick(Qt.Key_Escape)
                settle(30)
                check(lockCtx.currentText === "" && pwdInput.text === "", "1st Escape did not clear text")
                check(!surface.passwordRevealed, "clearing text via Escape did not reset passwordRevealed")
                check(!peekBtn.visible, "peek button must hide when password empty")
                check(surface.currentView === "login", "1st Escape should remain in login view")

                // Arm Reboot + open OSK, then unwind with Escape
                lockCtx.targetAction = LockContext.ActionEnum.Reboot
                surface.oskVisible = true
                settle(30)
                keyClick(Qt.Key_Escape)
                settle(30)
                check(lockCtx.targetAction === LockContext.ActionEnum.Unlock, "Escape did not reset targetAction")
                check(surface.oskVisible === true && surface.currentView === "login",
                    "Escape clearing targetAction should not simultaneously close OSK/login")
                keyClick(Qt.Key_Escape)
                settle(30)
                check(surface.oskVisible === false && surface.currentView === "login",
                    "Escape did not close OSK first")
                keyClick(Qt.Key_Escape)
                settle(30)
                check(surface.currentView === "clock", "final Escape did not return to clock view")

                // 7. Caps Lock warning chip + Ctrl keep-awake pill
                surface.switchToLogin()
                settle(30)
                const capsPill = findChild(surface, "lockCapsLockPill")
                const keepAwakePill = findChild(surface, "lockKeepAwakePill")
                check(capsPill && keepAwakePill, "missing CapsLock / KeepAwake pills")
                KeyboardIndicators.capsLock = false
                settle(20)
                check(!capsPill.visible, "CapsLock pill must hide when capsLock=false")
                KeyboardIndicators.capsLock = true
                settle(20)
                check(capsPill.visible, "CapsLock pill must show when capsLock=true")
                KeyboardIndicators.capsLock = false

                keyPress(Qt.Key_Control)
                settle(20)
                check(surface.ctrlHeld && keepAwakePill.visible, "Ctrl hold did not activate keep-awake pill")
                keyRelease(Qt.Key_Control)
                settle(20)
                check(!surface.ctrlHeld && !keepAwakePill.visible, "Ctrl release did not clear keep-awake pill")

                // 8. showLockedText preference + verifying + failure state
                const stateLabel = findChild(surface, "lockStateLabel")
                const errorFeedback = findChild(surface, "lockErrorFeedback")
                check(stateLabel && errorFeedback, "missing lockStateLabel / lockErrorFeedback")
                Config.setNestedValue("lock.showLockedText", false)
                settle(30)
                check(!stateLabel.visible, "lockStateLabel must hide idle 'Locked' when showLockedText=false")
                Config.setNestedValue("lock.showLockedText", true)
                settle(30)
                check(stateLabel.visible && stateLabel.text === "Locked",
                    "lockStateLabel should show 'Locked' when showLockedText=true, got: " + stateLabel.text)

                // Empty submit must NOT start PAM / set unlockInProgress
                surface.submitUnlock()
                settle(20)
                check(!lockCtx.unlockInProgress && !surface.hasAttemptedUnlock,
                    "empty submit must be ignored")

                // Double-submit guard & verifying UI state
                lockCtx.unlockInProgress = true
                settle(20)
                check(stateLabel.text === "Verifying", "unlockInProgress state label mismatch: " + stateLabel.text)
                check(!pwdInput.enabled && !submitBtn.enabled, "inputs must disable during unlockInProgress")
                surface.submitUnlock() // must no-op cleanly
                lockCtx.unlockInProgress = false
                settle(20)

                // Error feedback + label
                Config.setNestedValue("lock.showLockedText", false)
                surface.hasAttemptedUnlock = true
                GlobalStates.screenUnlockFailed = true
                settle(30)
                check(errorFeedback.visible, "error feedback must show on screenUnlockFailed")
                check(stateLabel.visible && stateLabel.text === "Try again",
                    "stateLabel must stay visible with 'Try again' on failure even if showLockedText=false")
                GlobalStates.screenUnlockFailed = false
                surface.hasAttemptedUnlock = false
                Config.setNestedValue("lock.showLockedText", true)
                settle(20)

                // 9. Power dock actions (with & without requirePasswordToPower)
                const poweroffBtn = findChild(surface, "lockPoweroffButton")
                const restartBtn = findChild(surface, "lockRestartButton")
                const cancelPowerBtn = findChild(surface, "lockCancelPowerButton")
                check(poweroffBtn && restartBtn && cancelPowerBtn, "missing power controls")

                surface.returnToClock()
                settle(30)
                Config.setNestedValue("lock.security.requirePasswordToPower", true)
                settle(20)
                poweroffBtn.clicked()
                settle(40)
                check(surface.currentView === "login", "poweroff with requirePasswordToPower must open login")
                check(lockCtx.targetAction === LockContext.ActionEnum.Poweroff, "poweroff did not arm Poweroff action")
                check(cancelPowerBtn.visible, "Cancel power action button must show when armed")
                cancelPowerBtn.clicked()
                settle(30)
                check(lockCtx.targetAction === LockContext.ActionEnum.Unlock, "Cancel button did not reset targetAction")

                // Without password requirement, power action emits unlocked(action) directly
                const beforeUnlocked = harness.unlockedCount
                Config.setNestedValue("lock.security.requirePasswordToPower", false)
                settle(20)
                restartBtn.clicked()
                settle(30)
                check(harness.unlockedCount === beforeUnlocked + 1 && harness.lastUnlockedAction === LockContext.ActionEnum.Reboot,
                    "power action without password requirement did not emit unlocked(Reboot)")
                Config.setNestedValue("lock.security.requirePasswordToPower", true)
                settle(20)

                // 10. Virtual keyboard integration (shared Abyss On-screen Keyboard design in directInput mode)
                const oskBtn = findChild(surface, "lockOskButton")
                const keyboard = findChild(surface, "lockVirtualKeyboard")
                const oskContent = findChild(surface, "lockOskContent")
                const oskLayoutBtn = findChild(surface, "lockOskLayoutButton")
                const oskCloseBtn = findChild(surface, "lockOskCloseButton")
                check(oskBtn && keyboard && oskContent && oskLayoutBtn && oskCloseBtn,
                    "missing OSK button or LockKeyboard controls")
                check(oskContent.directInput === true, "LockKeyboard OskContent must run in directInput mode")

                function findOskKeyByCode(item, code) {
                    if (!item) return null
                    if (item.keyData !== undefined && Number(item.keycode) === code)
                        return item
                    const children = item.children || []
                    for (let i = 0; i < children.length; i++) {
                        const found = findOskKeyByCode(children[i], code)
                        if (found) return found
                    }
                    return null
                }
                function tapOskKey(code) {
                    const keyItem = findOskKeyByCode(oskContent, code)
                    check(keyItem !== null, "missing OskKey for keycode " + code)
                    mousePress(keyItem)
                    wait(20)
                    mouseRelease(keyItem)
                    settle(20)
                }

                surface.returnToClock()
                settle(30)
                oskBtn.clicked()
                settle(60)
                check(surface.currentView === "login" && surface.oskVisible && keyboard.visible,
                    "clicking OSK from clock did not open login + keyboard")
                check(pwdInput.text === "", "expected empty password before OSK typing")

                // Real OskKey taps: 'a', Shift + 'a' -> 'A' (auto-reset shift), Shift + '1' -> '!', Space, Backspace, Esc
                tapOskKey(30) // a
                check(pwdInput.text === "a" && lockCtx.currentText === "a",
                    "OSK 'a' tap failed: got '" + pwdInput.text + "'")
                tapOskKey(42) // Left Shift -> shiftMode=1
                check(oskContent.directShiftMode === 1, "Shift tap did not activate directShiftMode=1")
                tapOskKey(30) // A
                check(pwdInput.text === "aA" && oskContent.directShiftMode === 0,
                    "Shifted 'A' failed or shift did not auto-reset: text='" + pwdInput.text + "' shift=" + oskContent.directShiftMode)
                tapOskKey(42) // Left Shift -> shiftMode=1
                tapOskKey(2)  // '1' shifted -> '!'
                check(pwdInput.text === "aA!", "Shifted symbol '!' failed: got '" + pwdInput.text + "'")
                tapOskKey(57) // Space
                check(pwdInput.text === "aA! ", "OSK Space failed: got '" + pwdInput.text + "'")
                tapOskKey(14) // Backspace
                tapOskKey(14) // Backspace
                check(pwdInput.text === "aA", "OSK Backspace failed: got '" + pwdInput.text + "'")
                tapOskKey(1)  // Esc clears password
                check(pwdInput.text === "" && lockCtx.currentText === "", "OSK Esc did not clear text")
                tapOskKey(1)  // Esc hides OSK when text empty and no pending power action
                check(!surface.oskVisible, "OSK Esc did not hide keyboard")

                // Reopen OSK, test layout cycling + close rail button + Enter signal
                oskBtn.clicked()
                settle(40)
                check(surface.oskVisible && oskContent.activeLayoutName === "English (US)", "OSK reopen/default layout mismatch")
                oskLayoutBtn.clicked()
                settle(30)
                const cycledLayout = oskContent.activeLayoutName
                check(cycledLayout !== "English (US)", "Layout button did not cycle layout")
                // Cycle back to English (US)
                for (let tries = 0; tries < oskContent.layoutNames.length && oskContent.activeLayoutName !== "English (US)"; tries++) {
                    oskLayoutBtn.clicked()
                    settle(20)
                }
                check(oskContent.activeLayoutName === "English (US)", "Could not cycle back to English (US)")
                check(!Ydotool._sessionStarted && Ydotool._pendingLines.length === 0,
                    "LockKeyboard directInput must never touch Ydotool")

                oskCloseBtn.clicked()
                settle(20)
                check(!surface.oskVisible, "OSK close button did not hide keyboard")
                backBtn.clicked()
                settle(30)
                check(surface.currentView === "clock" && lockCtx.currentText === "",
                    "Back button did not return to clock & clear password")

                // 11. safeLockNotificationImage & Weather hideLocation integration
                check(surface.safeLockNotificationImage("image://qsimage/abc123") === "",
                    "qsimage:// URI must be stripped on lockscreen")
                check(surface.safeLockNotificationImage("/usr/share/pixmaps/test.png") === "/usr/share/pixmaps/test.png",
                    "safe file path should pass through safeLockNotificationImage")

                Config.setNestedValue("bar.weather.hideLocation", false)
                settle(40)
                const weatherCap = findChild(surface, "lockWeatherCapsule")
                const weatherCity = findChild(surface, "lockWeatherCity")
                check(weatherCap && weatherCap.visible, "weather capsule not visible with valid temp")
                check(weatherCity && weatherCity.visible && weatherCity.text === "Saigon",
                    "weather city should show when bar.weather.hideLocation=false")
                Config.setNestedValue("bar.weather.hideLocation", true)
                settle(40)
                check(!weatherCity.visible, "weather city must hide when bar.weather.hideLocation=true")

                // 11b. Placeholder "--°C" weather must stay hidden, and long city names must elide without overlapping authCard
                const prevWeather = Weather.data
                Weather.data = ({ temp: "--°C", wCode: "113", city: "Saigon" })
                settle(30)
                check(!weatherCap.visible, "placeholder '--°C' weather must not be shown on lockscreen")
                Weather.data = ({ temp: "29°C", wCode: "113", city: "San Francisco Metropolitan Area Downtown" })
                Config.setNestedValue("bar.weather.hideLocation", false)
                surface.width = 1400
                surface.height = 900
                Appearance.fontSizeScale = 1.0
                settle(50)
                const longClk = findChild(surface, "lockClockStage")
                const longAuth = findChild(surface, "lockAuthCard")
                const longClkPos = longClk.mapToItem(surface, 0, 0)
                const longAuthPos = longAuth.mapToItem(surface, 0, 0)
                check(longClkPos.x + longClk.width <= longAuthPos.x, "long weather city overlapped centered auth card: clk.r=" + (longClkPos.x + longClk.width) + " auth.x=" + longAuthPos.x)
                Weather.data = prevWeather

                // 11c. Narrow portrait 768x1024 @ 1.5x scale with ALL auth status chips active must not overlap lockStateSegment
                surface.width = 768
                surface.height = 1024
                Appearance.fontSizeScale = 1.5
                surface.switchToLogin()
                GlobalStates.screenUnlockFailed = true
                KeyboardIndicators.capsLock = true
                surface.ctrlHeld = true
                lockCtx.targetAction = LockContext.ActionEnum.Poweroff
                settle(60)
                const stressSeg = findChild(surface, "lockStateSegment")
                const stressRib = findChild(surface, "lockAuthStatusRibbon")
                const stressSegPos = stressSeg.mapToItem(surface, 0, 0)
                const stressRibPos = stressRib.mapToItem(surface, 0, 0)
                check(stressSegPos.x + stressSeg.width <= stressRibPos.x, "narrow 1.5x authStatusRibbon overlapped lockStateSegment: seg.r=" + (stressSegPos.x + stressSeg.width) + " rib.x=" + stressRibPos.x)
                GlobalStates.screenUnlockFailed = false
                KeyboardIndicators.capsLock = false
                surface.ctrlHeld = false
                lockCtx.resetTargetAction()
                Appearance.fontSizeScale = 1.0
                surface.width = 1440
                surface.height = 900
                settle(40)

                // 12. Standalone LockMediaWidget clean compilation & empty-player guard
                check(!standaloneMedia.hasPlayer && standaloneMedia.implicitHeight === 0,
                    "LockMediaWidget null-player guard failed")

                console.info("LOCKSCREEN_REDESIGN_RUNTIME_PASS checks=" + harness.checks + " liveDbus=" + harness.expectLiveDbus)
                Qt.quit()
            } catch (e) {
                console.error("LOCKSCREEN_REDESIGN_RUNTIME_FAIL", e.message, e.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: tc.run()
    }
}
'''


def main() -> int:
    # Static hygiene checks across Alis/modules/lock/
    lock_dir = ROOT / "modules" / "lock"
    for qml_file in sorted(lock_dir.glob("*.qml")):
        src = qml_file.read_text(encoding="utf-8")
        assert "waffle" not in src.lower(), f"Waffle reference left in {qml_file.name}"
        assert "WLock" not in src, f"WLock reference left in {qml_file.name}"

    surface_src = (lock_dir / "LockSurface.qml").read_text(encoding="utf-8")
    assert "allNotifs.slice(0, -1).reverse()" in surface_src, "Missing grouped notification de-duplication fix"
    assert "Qt.formatDate(DateTime.clock.date," in surface_src, "LockSurface must use Qt.formatDate directly"
    assert "cursorDelegate:" in surface_src, "LockSurface must use explicit cursorDelegate to suppress caret over PasswordChars"
    assert "lockNotificationsFlickable" in surface_src, "LockSurface notifications must be scrollable via Flickable"
    assert "lockTopMediaPill" in surface_src, "LockSurface must expose compact top-mat media pill"
    assert "lockMediaDrawer" in surface_src, "LockSurface must expose top-edge media dropdown drawer"
    assert "artworkWidth: root.innerMatSpanW" in surface_src, "LockSurface wallpaper width must stay invariant"
    assert "requirePasswordToPower ?? false" in surface_src, "LockSurface fallback for requirePasswordToPower must match Config.qml (false)"
    assert "blur?.radius ?? 100" in surface_src, "LockSurface fallback for blur.radius must match Config.qml (100)"
    assert "materialShapeChars ?? true" in surface_src, "LockSurface fallback for materialShapeChars must match Config.qml (true)"

    pwd_chars_src = (lock_dir / "PasswordChars.qml").read_text(encoding="utf-8")
    assert "clip: true" in pwd_chars_src, "PasswordChars.qml must explicitly set clip: true"

    lock_kbd_src = (lock_dir / "LockKeyboard.qml").read_text(encoding="utf-8")
    assert "OskContent" in lock_kbd_src, "LockKeyboard.qml must reuse shared OskContent design"
    assert "directInput: true" in lock_kbd_src, "LockKeyboard.qml must configure OskContent in directInput mode"

    has_dbus_mocks = bool(importlib.util.find_spec("dbus") and importlib.util.find_spec("gi"))

    with tempfile.TemporaryDirectory(prefix="alis-lockscreen-redesign-") as tmp:
        root_tmp = Path(tmp)
        shell = root_tmp / "shell"
        shell.mkdir()
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (shell / entry).symlink_to(ROOT / entry)
        (shell / "shell.qml").write_text(
            QML_HARNESS.replace("__EXPECT_LIVE_DBUS__", "true" if has_dbus_mocks else "false"),
            encoding="utf-8",
        )

        config_dir = root_tmp / "config" / "alis"
        config_dir.mkdir(parents=True)
        cfg = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg["bar"]["weather"]["enable"] = False
        cfg["background"]["wallpaperPath"] = ""
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        with private_wayland(root_tmp, need_niri=False) as env:
            if env is None:
                print("FAIL: private_wayland unavailable", file=sys.stderr)
                return 1
            env["XDG_CONFIG_HOME"] = str(root_tmp / "config")
            if has_dbus_mocks:
                (root_tmp / "mpris_mock.py").write_text(MPRIS_MOCK, encoding="utf-8")
                (root_tmp / "send_notifs.py").write_text(SEND_NOTIFS, encoding="utf-8")
                art_png = root_tmp / "test-album-art.png"
                def _png_chunk(tag: bytes, payload: bytes) -> bytes:
                    return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
                w, h = 64, 64
                raw_rows = b"".join(b"\x00" + bytes([40, 120, 210, 255]) * w for _ in range(h))
                art_png.write_bytes(
                    b"\x89PNG\r\n\x1a\n"
                    + _png_chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                    + _png_chunk(b"IDAT", zlib.compress(raw_rows))
                    + _png_chunk(b"IEND", b"")
                )
                art_url = "file://" + str(art_png)
                cmd = [
                    "dbus-run-session", "--", "bash", "-c",
                    f'python3 "{root_tmp}/mpris_mock.py" "{art_url}" & mp=$!; '
                    f'(sleep 1.0; python3 "{root_tmp}/send_notifs.py") & np=$!; '
                    f'sleep 0.4; timeout 45 qs --path "{shell}/shell.qml" --no-color --no-duplicate; rc=$?; '
                    f'kill $mp $np 2>/dev/null || true; exit $rc',
                ]
                result = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=55)
                out = result.stdout + "\n" + result.stderr
            else:
                result = run_qs(shell, env, timeout=45)
                out = result.stdout

        forbidden = (
            "LOCKSCREEN_REDESIGN_RUNTIME_FAIL",
            "Cannot anchor to an item",
            "Cannot override FINAL property",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "Invalid property assignment",
            "Failed to load",
        )
        bad_lines = [line for line in out.splitlines() if any(tok in line for tok in forbidden)]
        if result.returncode != 0 or "LOCKSCREEN_REDESIGN_RUNTIME_PASS" not in out or bad_lines:
            print(out, file=sys.stderr)
            if bad_lines:
                print("FORBIDDEN QML DIAGNOSTICS:", *bad_lines, sep="\n", file=sys.stderr)
            return 1

        for line in out.splitlines():
            if "LOCKSCREEN_REDESIGN_RUNTIME_PASS" in line:
                print(line.strip())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
