import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Hyprland

Scope {
    id: root
    property Item embeddedHost: null
    readonly property Item presentationContent: sessionLoader.item?.presentationContent ?? null
    readonly property real desiredWidth: 660
    readonly property real desiredHeight: (root.packageManagerRunning || root.downloadRunning) ? 492 : 448
    property bool _presentedOpen: false
    Component.onCompleted: if (GlobalStates.sessionOpen)
        Qt.callLater(() => { root._presentedOpen = GlobalStates.sessionOpen })
    property var focusedScreen: {
        if (CompositorService.isNiri && typeof NiriService !== "undefined" && NiriService.currentOutput) {
            const name = NiriService.currentOutput;
            const matchNiri = Quickshell.screens.find(s => s && s.name === name);
            if (matchNiri)
                return matchNiri;
        }
        if (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name) {
            const name = Hyprland.focusedMonitor.name;
            const matchHypr = Quickshell.screens.find(s => s && s.name === name);
            if (matchHypr)
                return matchHypr;
        }
        return GlobalStates.primaryScreen;
    }
    readonly property bool packageManagerRunning: SessionWarnings.packageManagerRunning
    readonly property bool downloadRunning: SessionWarnings.downloadRunning

    function handleEscape(): bool {
        if (GlobalStates.sessionOpen) {
            GlobalStates.sessionOpen = false
            return true
        }
        return false
    }

    function focusPrimarySurface(): void {
        if (sessionLoader.item && typeof sessionLoader.item.focusDefaultAction === "function")
            sessionLoader.item.focusDefaultAction()
    }

    Loader {
        id: sessionLoader
        active: Boolean(root.embeddedHost) || GlobalStates.sessionOpen || sessionLoader._sessionClosing || root._presentedOpen

        property bool _sessionClosing: false

        Connections {
            target: GlobalStates
            function onSessionOpenChanged() {
                if (GlobalStates.sessionOpen) {
                    Qt.callLater(() => { root._presentedOpen = GlobalStates.sessionOpen })
                    _sessionCloseTimer.stop()
                    sessionLoader._sessionClosing = false
                    SessionWarnings.refresh()
                } else {
                    sessionLoader._sessionClosing = true
                    root._presentedOpen = false
                    _sessionCloseTimer.restart()
                }
            }
        }

        Timer {
            id: _sessionCloseTimer
            interval: 250
            onTriggered: sessionLoader._sessionClosing = false
        }
        Connections {
            target: GlobalStates
            function onScreenLockedChanged() {
                if (GlobalStates.screenLocked) {
                    GlobalStates.sessionOpen = false;
                }
            }
        }

        sourceComponent: PanelWindow {
            id: sessionRoot
            readonly property Item presentationContent: deckSurface
            visible: !root.embeddedHost && (GlobalStates.sessionOpen || sessionLoader._sessionClosing)
            property string activeActionId: "lock"
            property real _orbitAngle: 0

            function hide(): void {
                GlobalStates.sessionOpen = false;
            }

            function _buttonForAction(actionId: string): Item {
                switch (actionId) {
                case "lock": return sessionLock
                case "sleep": return sessionSleep
                case "logout": return sessionLogout
                case "taskManager": return sessionTaskManager
                case "hibernate": return sessionHibernate
                case "shutdown": return sessionShutdown
                case "reboot": return sessionReboot
                case "uefi": return sessionFirmwareReboot
                default: return sessionLock
                }
            }

            function focusDefaultAction(): void {
                sessionRoot.activeActionId = "lock"
                sessionLock.forceActiveFocus()
            }

            function selectAction(actionId: string, syncFocus = false): void {
                if (actionId === "hibernate" && !Session.showHibernateAction)
                    actionId = "lock"
                if (sessionRoot.activeActionId !== actionId) {
                    sessionRoot.activeActionId = actionId
                    sessionRoot._orbitAngle += 45
                }
                if (syncFocus) {
                    const targetBtn = sessionRoot._buttonForAction(actionId)
                    if (targetBtn && targetBtn.visible && !targetBtn.activeFocus)
                        targetBtn.forceActiveFocus()
                }
            }

            function executeAction(actionId: string): void {
                switch (actionId) {
                case "lock": Session.lock(); break
                case "sleep": Session.suspend(); break
                case "logout": Session.logout(); break
                case "taskManager": Session.launchTaskManager(); break
                case "hibernate": Session.hibernate(); break
                case "shutdown": Session.poweroff(); break
                case "reboot": Session.reboot(); break
                case "uefi": Session.rebootToFirmware(); break
                default: return
                }
                sessionRoot.hide()
            }

            readonly property var _actionMeta: ({
                lock:        { icon: "lock",                  title: Translation.tr("Lock"),         tag: Translation.tr("Secure screen"),     hotkey: "L", tone: "primary" },
                sleep:       { icon: "bedtime",               title: Translation.tr("Sleep"),        tag: Translation.tr("Suspend to RAM"),    hotkey: "S", tone: "primary" },
                logout:      { icon: "logout",                title: Translation.tr("Logout"),       tag: Translation.tr("End session"),       hotkey: "O", tone: "neutral" },
                taskManager: { icon: "monitoring",            title: Translation.tr("Task Manager"), tag: Translation.tr("System activity"),   hotkey: "T", tone: "neutral" },
                hibernate:   { icon: "downloading",           title: Translation.tr("Hibernate"),    tag: Translation.tr("Suspend to disk"),   hotkey: "H", tone: "neutral" },
                shutdown:    { icon: "power_settings_new",    title: Translation.tr("Shutdown"),     tag: Translation.tr("Power off system"),  hotkey: "P", tone: "danger"  },
                reboot:      { icon: "restart_alt",           title: Translation.tr("Reboot"),       tag: Translation.tr("Restart system"),    hotkey: "R", tone: "danger"  },
                uefi:        { icon: "settings_applications", title: Translation.tr("UEFI"),         tag: Translation.tr("Firmware setup"),    hotkey: "U", tone: "neutral" }
            })
            readonly property var activeMeta: _actionMeta[activeActionId] ?? _actionMeta.lock

            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "quickshell:session"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            color: "transparent"

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            readonly property string _monitorName: root.focusedScreen?.name ?? ""
            readonly property real _screenScale: root.focusedScreen?.scale ?? 1
            readonly property string _wallpaperSource: Wallpapers.currentThemingWallpaperPath(_monitorName)
            readonly property string _wallpaperPath: {
                const path = FileUtils.trimFileProtocol(String(_wallpaperSource ?? ""));
                if (!path) return "";
                const isVideo = WallpaperListener.isVideoPath(path);
                const isGif = WallpaperListener.isGifPath(path);
                if (isVideo || isGif) {
                    const thumbnail = Wallpapers.getExpectedThumbnailPath(path, "x-large");
                    return thumbnail || path;
                }
                return path;
            }

            function ensureWallpaperThumbnail(): void {
                if (root.embeddedHost) return
                const path = FileUtils.trimFileProtocol(String(sessionRoot._wallpaperSource ?? ""))
                if (!path) return
                if (WallpaperListener.isVideoPath(path) || WallpaperListener.isGifPath(path))
                    Wallpapers.ensureThumbnailForPath(path, "x-large")
            }

            Component.onCompleted: {
                ensureWallpaperThumbnail()
                if (GlobalStates.sessionOpen)
                    Qt.callLater(sessionRoot.focusDefaultAction)
            }

            Connections {
                target: GlobalStates
                function onSessionOpenChanged(): void {
                    if (GlobalStates.sessionOpen)
                        Qt.callLater(sessionRoot.focusDefaultAction)
                }
            }

            Connections {
                target: Session
                function onShowHibernateActionChanged(): void {
                    if (!Session.showHibernateAction && sessionRoot.activeActionId === "hibernate")
                        sessionRoot.selectAction("lock", true)
                }
            }

            Connections {
                target: Wallpapers
                function onChanged() {
                    sessionRoot.ensureWallpaperThumbnail()
                }
            }

            // Standalone wallpaper backdrop (skipped when embedded in AbyssPerimeter)
            SyncedWallpaperView {
                id: backgroundWallpaper
                anchors.fill: parent
                wallpaperPath: sessionRoot._wallpaperSource
                source: (!root.embeddedHost && sessionRoot.visible) ? sessionRoot._wallpaperPath : ""
                asynchronous: true
                cache: false
                smooth: true
                mipmap: true
                sourceSize: Qt.size(
                    Math.round((root.focusedScreen?.width ?? 1920) * sessionRoot._screenScale),
                    Math.round((root.focusedScreen?.height ?? 1080) * sessionRoot._screenScale)
                )

                readonly property real blurRadius: 64
                readonly property real blurZoom: 1.1

                extraScale: backgroundWallpaper.blurZoom

                layer.enabled: sessionRoot.visible && visible && !root.embeddedHost
                    && status === Image.Ready
                    && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                    && GraphicsInfo.api !== GraphicsInfo.Software
                layer.effect: FastBlur {
                    radius: backgroundWallpaper.blurRadius
                }
            }

            Rectangle {
                anchors.fill: parent
                visible: !root.embeddedHost
                color: Qt.rgba(0, 0, 0, 0.45)
            }

            implicitWidth: root.focusedScreen?.width ?? 0
            implicitHeight: root.focusedScreen?.height ?? 0

            MouseArea {
                id: sessionMouseArea
                anchors.fill: parent
                visible: !root.embeddedHost
                onClicked: sessionRoot.hide()
            }

            // ─── Redesigned Abyss Orbital Session Deck ───
            Rectangle {
                id: deckSurface
                objectName: "sessionDeckSurface"
                parent: root.embeddedHost ?? sessionRoot.contentItem
                anchors.fill: root.embeddedHost ? parent : undefined
                anchors.centerIn: root.embeddedHost ? undefined : parent
                width: root.embeddedHost ? parent.width : Math.min(parent.width - 48, root.desiredWidth)
                height: root.embeddedHost ? parent.height : Math.min(parent.height - 48, root.desiredHeight)
                radius: root.embeddedHost ? 0 : 22
                color: root.embeddedHost ? "transparent" : Appearance.colors.colLayer0Base

                readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
                    ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
                    : false
                readonly property color _baseLayer1: Qt.color(Appearance.colors.colLayer1Base).valid
                    ? Appearance.colors.colLayer1Base : Appearance.colors.colLayer0Base
                readonly property bool _isLight: _baseLayer1.hslLightness > 0.55
                readonly property real _tonalDir: _isLight ? -1.0 : 1.0
                readonly property color _colCard: _baseLayer1
                readonly property color _colCardNested: ColorUtils.tonalStep(_colCard, _tonalDir * 0.022, 1.04)
                readonly property color _colPill: ColorUtils.tonalStep(_colCard, _tonalDir * 0.036, 1.05)
                readonly property color _colText: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, _colCard, 5.0)
                readonly property color _colMuted: ColorUtils.ensureReadable(Appearance.colors.colSubtext, _colCard, 4.2)

                readonly property color _focalAccent: sessionRoot.activeMeta.tone === "danger"
                    ? Appearance.colors.colError
                    : (sessionRoot.activeMeta.tone === "neutral"
                        ? Appearance.colors.colSecondary
                        : Appearance.colors.colPrimary)
                readonly property color _focalAccentFg: sessionRoot.activeMeta.tone === "danger"
                    ? ColorUtils.ensureReadable(Appearance.colors.colOnError, _focalAccent, 5.0)
                    : (sessionRoot.activeMeta.tone === "neutral"
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnSecondary, _focalAccent, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, _focalAccent, 5.0))
                readonly property color _focalHaloBg: ColorUtils.mix(_focalAccent, _colCard, _isLight ? 0.14 : 0.18)
                readonly property color _focalCtaBg: ColorUtils.mix(_focalAccent, _colCard, _isLight ? 0.15 : 0.20)
                readonly property color _focalCtaHoverBg: ColorUtils.mix(_focalAccent, _colCard, _isLight ? 0.24 : 0.30)
                readonly property color _focalCtaText: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, _focalCtaBg, 5.0)

                transformOrigin: Item.Center
                scale: (root.embeddedHost || _fadeOnlyPowerProfile) ? 1 : (root._presentedOpen ? 1.0 : 0.97)
                opacity: root.embeddedHost ? 1 : (root._presentedOpen ? 1.0 : 0.0)
                Behavior on scale {
                    enabled: Appearance.animationsEnabled && !deckSurface._fadeOnlyPowerProfile
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveEnter.duration
                        easing.type: Appearance.animation.elementMoveEnter.type
                        easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve
                    }
                }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: deckSurface._fadeOnlyPowerProfile ? 150 : Appearance.animation.elementMoveFast.duration
                        easing.type: deckSurface._fadeOnlyPowerProfile ? Easing.OutCubic : Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) {
                        sessionRoot.hide()
                        event.accepted = true
                        return
                    }
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        sessionRoot.executeAction(sessionRoot.activeActionId)
                        event.accepted = true
                        return
                    }
                    if (event.modifiers === Qt.NoModifier) {
                        if (event.key === Qt.Key_L) { sessionRoot.executeAction("lock"); event.accepted = true; return }
                        if (event.key === Qt.Key_S) { sessionRoot.executeAction("sleep"); event.accepted = true; return }
                        if (event.key === Qt.Key_O) { sessionRoot.executeAction("logout"); event.accepted = true; return }
                        if (event.key === Qt.Key_T) { sessionRoot.executeAction("taskManager"); event.accepted = true; return }
                        if (event.key === Qt.Key_H && Session.showHibernateAction) { sessionRoot.executeAction("hibernate"); event.accepted = true; return }
                        if (event.key === Qt.Key_P) { sessionRoot.executeAction("shutdown"); event.accepted = true; return }
                        if (event.key === Qt.Key_R) { sessionRoot.executeAction("reboot"); event.accepted = true; return }
                        if (event.key === Qt.Key_U) { sessionRoot.executeAction("uefi"); event.accepted = true; return }
                    }
                }

                ColumnLayout {
                    id: mainColumn
                    anchors.fill: parent
                    anchors.margins: root.embeddedHost ? 4 : 16
                    spacing: 12

                    // ── 1. Top Identity & Live Telemetry Ribbon ──
                    Rectangle {
                        id: telemetryRibbon
                        Layout.fillWidth: true
                        Layout.preferredHeight: 68
                        radius: 18
                        color: deckSurface._colCard

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 16
                            spacing: 12

                            // Avatar with subtle accent ring
                            Item {
                                implicitWidth: 44
                                implicitHeight: 44
                                Layout.alignment: Qt.AlignVCenter

                                Rectangle {
                                    anchors.fill: parent
                                    radius: 22
                                    color: Qt.alpha(Appearance.colors.colPrimary, deckSurface._isLight ? 0.14 : 0.20)
                                }

                                ClippingRectangle {
                                    anchors.centerIn: parent
                                    width: 38
                                    height: 38
                                    radius: 19
                                    color: deckSurface._colPill

                                    Image {
                                        id: avatarImg
                                        anchors.fill: parent
                                        source: Directories.userAvatarSourcePrimary ?? ""
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        smooth: true
                                        mipmap: true
                                        sourceSize.width: 76
                                        sourceSize.height: 76
                                        visible: status === Image.Ready
                                    }

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        visible: avatarImg.status !== Image.Ready
                                        text: "person"
                                        iconSize: 20
                                        color: deckSurface._colText
                                        horizontalAlignment: Text.AlignHCenter
                                    }
                                }
                            }

                            // User + Distro + Uptime
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 4

                                StyledText {
                                    Layout.fillWidth: true
                                    text: SystemInfo.username || Translation.tr("Session")
                                    font.pixelSize: Appearance.font.pixelSize.normal + 1
                                    font.weight: Font.DemiBold
                                    color: deckSurface._colText
                                    elide: Text.ElideRight
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Rectangle {
                                        implicitHeight: 20
                                        implicitWidth: uptimeRow.implicitWidth + 14
                                        radius: 10
                                        color: deckSurface._colPill

                                        Row {
                                            id: uptimeRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "schedule"
                                                iconSize: 12
                                                color: deckSurface._colMuted
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: DateTime.uptime
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                font.weight: Font.Medium
                                                color: deckSurface._colMuted
                                            }
                                        }
                                    }

                                    Rectangle {
                                        visible: Battery.available
                                        implicitHeight: 20
                                        implicitWidth: battRow.implicitWidth + 14
                                        radius: 10
                                        color: deckSurface._colPill

                                        Row {
                                            id: battRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: Battery.isCharging ? "battery_charging_full" : "battery_std"
                                                iconSize: 12
                                                color: Battery.isLow
                                                    ? Appearance.colors.colError
                                                    : ColorUtils.ensureReadable(Appearance.colors.colPrimary, deckSurface._colPill, 4.5)
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: `${Math.round((Battery.percentage ?? 0) * 100)}%`
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                font.weight: Font.Medium
                                                color: deckSurface._colMuted
                                            }
                                        }
                                    }

                                    Item { Layout.fillWidth: true }
                                }
                            }

                            // Crisp Right Clock + Date
                            Column {
                                Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                                spacing: 1

                                StyledText {
                                    anchors.right: parent.right
                                    text: DateTime.time
                                    font.family: Appearance.font.family.title
                                    font.pixelSize: 22
                                    font.weight: Font.DemiBold
                                    color: deckSurface._colText
                                }

                                StyledText {
                                    anchors.right: parent.right
                                    text: DateTime.date
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: deckSurface._colMuted
                                }
                            }
                        }
                    }

                    // ── 2. Asymmetric Interactive Split Console ──
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 12

                        // Left: Orbital Focal Action Stage
                        Rectangle {
                            id: focalStage
                            objectName: "sessionFocalOrbit"
                            Layout.fillHeight: true
                            Layout.preferredWidth: Math.round(Math.max(196, Math.min(232, deckSurface.width * 0.35)))
                            Layout.minimumWidth: 184
                            radius: 18
                            color: deckSurface._colCard
                            clip: true

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 16
                                spacing: 12

                                Item { Layout.fillHeight: true }

                                // Concentric Orbital Medallion
                                Item {
                                    id: orbitDial
                                    Layout.alignment: Qt.AlignHCenter
                                    implicitWidth: 128
                                    implicitHeight: 128

                                    // Outer orbital ring + satellite dot
                                    Item {
                                        anchors.fill: parent
                                        rotation: deckSurface._fadeOnlyPowerProfile ? 0 : sessionRoot._orbitAngle
                                        Behavior on rotation {
                                            enabled: Appearance.animationsEnabled && !deckSurface._fadeOnlyPowerProfile
                                            NumberAnimation { duration: 360; easing.type: Easing.OutCubic }
                                        }

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: width * 0.5
                                            color: "transparent"
                                            border.width: 1.5
                                            border.color: Qt.alpha(deckSurface._focalAccent, deckSurface._isLight ? 0.24 : 0.28)
                                            Behavior on border.color {
                                                enabled: Appearance.animationsEnabled
                                                ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                                            }
                                        }

                                        Rectangle {
                                            width: 8
                                            height: 8
                                            radius: 4
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            y: -3.5
                                            color: deckSurface._focalAccent
                                            Behavior on color {
                                                enabled: Appearance.animationsEnabled
                                                ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                                            }
                                        }

                                        Rectangle {
                                            width: 5
                                            height: 5
                                            radius: 2.5
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            y: parent.height - 2
                                            color: Qt.alpha(deckSurface._focalAccent, deckSurface._isLight ? 0.45 : 0.55)
                                            Behavior on color {
                                                enabled: Appearance.animationsEnabled
                                                ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                                            }
                                        }
                                    }

                                    // Middle tonal halo
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: 96
                                        height: 96
                                        radius: 48
                                        color: deckSurface._focalHaloBg
                                        Behavior on color {
                                            enabled: Appearance.animationsEnabled
                                            ColorAnimation { duration: 180; easing.type: Easing.OutCubic }
                                        }
                                    }

                                    // Center medallion button (clickable to execute focused action)
                                    RippleButton {
                                        anchors.centerIn: parent
                                        implicitWidth: 68
                                        implicitHeight: 68
                                        buttonRadius: 34
                                        colBackground: deckSurface._focalAccent
                                        colBackgroundHover: ColorUtils.tonalStep(deckSurface._focalAccent, deckSurface._isLight ? -0.05 : 0.05, 1.05)
                                        colRipple: Qt.alpha(deckSurface._focalAccentFg, 0.22)
                                        onClicked: sessionRoot.executeAction(sessionRoot.activeActionId)

                                        contentItem: MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: sessionRoot.activeMeta.icon
                                            iconSize: 30
                                            color: deckSurface._focalAccentFg
                                            horizontalAlignment: Text.AlignHCenter
                                        }

                                        StyledToolTip {
                                            text: `${sessionRoot.activeMeta.title} (${sessionRoot.activeMeta.hotkey})`
                                        }
                                    }
                                }

                                // Action Title + Tagline
                                Column {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    StyledText {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        text: sessionRoot.activeMeta.title
                                        font.family: Appearance.font.family.title
                                        font.pixelSize: Appearance.font.pixelSize.large
                                        font.weight: Font.DemiBold
                                        color: deckSurface._colText
                                        elide: Text.ElideRight
                                    }

                                    StyledText {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        text: sessionRoot.activeMeta.tag
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: deckSurface._colMuted
                                        elide: Text.ElideRight
                                    }
                                }

                                Item { Layout.fillHeight: true }

                                // Interactive Execute Pill
                                RippleButton {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.fillWidth: true
                                    implicitHeight: 34
                                    buttonRadius: 17
                                    colBackground: deckSurface._focalCtaBg
                                    colBackgroundHover: deckSurface._focalCtaHoverBg
                                    colRipple: Qt.alpha(deckSurface._focalAccent, 0.22)
                                    onClicked: sessionRoot.executeAction(sessionRoot.activeActionId)

                                    contentItem: Item {
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 7

                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 20
                                                height: 18
                                                radius: 6
                                                color: deckSurface._focalAccent
                                                StyledText {
                                                    anchors.centerIn: parent
                                                    text: sessionRoot.activeMeta.hotkey
                                                    font.pixelSize: 10
                                                    font.weight: Font.Bold
                                                    color: deckSurface._focalAccentFg
                                                }
                                            }

                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: Translation.tr("Confirm")
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                                font.weight: Font.DemiBold
                                                color: deckSurface._focalCtaText
                                            }

                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: "keyboard_return"
                                                iconSize: 14
                                                color: deckSurface._focalCtaText
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Right: Tiered Action Matrix
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumWidth: 0
                            spacing: 10

                            // Tier 1: Quick Session 2x2 Bento Grid
                            GridLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                columns: 2
                                columnSpacing: 10
                                rowSpacing: 10

                                SessionActionButton {
                                    id: sessionLock
                                    buttonIcon: "lock"
                                    buttonText: Translation.tr("Lock")
                                    buttonSubtext: Translation.tr("Secure screen")
                                    hotkey: "L"
                                    tone: "primary"
                                    selected: sessionRoot.activeActionId === "lock"
                                    onClicked: sessionRoot.executeAction("lock")
                                    onHoveredChanged: if (hovered) sessionRoot.selectAction("lock", true)
                                    onFocusChanged: if (focus) sessionRoot.selectAction("lock", false)
                                    KeyNavigation.right: sessionSleep
                                    KeyNavigation.down: sessionLogout
                                }
                                SessionActionButton {
                                    id: sessionSleep
                                    buttonIcon: "bedtime"
                                    buttonText: Translation.tr("Sleep")
                                    buttonSubtext: Translation.tr("Suspend to RAM")
                                    hotkey: "S"
                                    tone: "primary"
                                    selected: sessionRoot.activeActionId === "sleep"
                                    onClicked: sessionRoot.executeAction("sleep")
                                    onHoveredChanged: if (hovered) sessionRoot.selectAction("sleep", true)
                                    onFocusChanged: if (focus) sessionRoot.selectAction("sleep", false)
                                    KeyNavigation.left: sessionLock
                                    KeyNavigation.down: sessionTaskManager
                                }
                                SessionActionButton {
                                    id: sessionLogout
                                    buttonIcon: "logout"
                                    buttonText: Translation.tr("Logout")
                                    buttonSubtext: Translation.tr("End session")
                                    hotkey: "O"
                                    tone: "neutral"
                                    selected: sessionRoot.activeActionId === "logout"
                                    onClicked: sessionRoot.executeAction("logout")
                                    onHoveredChanged: if (hovered) sessionRoot.selectAction("logout", true)
                                    onFocusChanged: if (focus) sessionRoot.selectAction("logout", false)
                                    KeyNavigation.up: sessionLock
                                    KeyNavigation.right: sessionTaskManager
                                    KeyNavigation.down: sessionShutdown
                                }
                                SessionActionButton {
                                    id: sessionTaskManager
                                    buttonIcon: "monitoring"
                                    buttonText: Translation.tr("Task Manager")
                                    buttonSubtext: Translation.tr("System activity")
                                    hotkey: "T"
                                    tone: "neutral"
                                    selected: sessionRoot.activeActionId === "taskManager"
                                    onClicked: sessionRoot.executeAction("taskManager")
                                    onHoveredChanged: if (hovered) sessionRoot.selectAction("taskManager", true)
                                    onFocusChanged: if (focus) sessionRoot.selectAction("taskManager", false)
                                    KeyNavigation.up: sessionSleep
                                    KeyNavigation.left: sessionLogout
                                    KeyNavigation.down: Session.showHibernateAction ? sessionHibernate : sessionFirmwareReboot
                                }
                            }

                            // Tier 2: Sculptural Power Dock
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 96
                                radius: 18
                                color: deckSurface._colCard

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8

                                    SessionActionButton {
                                        id: sessionShutdown
                                        compact: true
                                        buttonIcon: "power_settings_new"
                                        buttonText: Translation.tr("Shutdown")
                                        hotkey: "P"
                                        tone: "danger"
                                        selected: sessionRoot.activeActionId === "shutdown"
                                        onClicked: sessionRoot.executeAction("shutdown")
                                        onHoveredChanged: if (hovered) sessionRoot.selectAction("shutdown", true)
                                        onFocusChanged: if (focus) sessionRoot.selectAction("shutdown", false)
                                        KeyNavigation.up: sessionLogout
                                        KeyNavigation.right: sessionReboot
                                    }
                                    SessionActionButton {
                                        id: sessionReboot
                                        compact: true
                                        buttonIcon: "restart_alt"
                                        buttonText: Translation.tr("Reboot")
                                        hotkey: "R"
                                        tone: "danger"
                                        selected: sessionRoot.activeActionId === "reboot"
                                        onClicked: sessionRoot.executeAction("reboot")
                                        onHoveredChanged: if (hovered) sessionRoot.selectAction("reboot", true)
                                        onFocusChanged: if (focus) sessionRoot.selectAction("reboot", false)
                                        KeyNavigation.up: sessionLogout
                                        KeyNavigation.left: sessionShutdown
                                        KeyNavigation.right: Session.showHibernateAction ? sessionHibernate : sessionFirmwareReboot
                                    }
                                    SessionActionButton {
                                        id: sessionHibernate
                                        visible: Session.showHibernateAction
                                        compact: true
                                        buttonIcon: "downloading"
                                        buttonText: Translation.tr("Hibernate")
                                        hotkey: "H"
                                        tone: "neutral"
                                        selected: sessionRoot.activeActionId === "hibernate"
                                        onClicked: sessionRoot.executeAction("hibernate")
                                        onHoveredChanged: if (hovered) sessionRoot.selectAction("hibernate", true)
                                        onFocusChanged: if (focus) sessionRoot.selectAction("hibernate", false)
                                        KeyNavigation.up: sessionTaskManager
                                        KeyNavigation.left: sessionReboot
                                        KeyNavigation.right: sessionFirmwareReboot
                                    }
                                    SessionActionButton {
                                        id: sessionFirmwareReboot
                                        compact: true
                                        buttonIcon: "settings_applications"
                                        buttonText: Translation.tr("UEFI")
                                        hotkey: "U"
                                        tone: "neutral"
                                        selected: sessionRoot.activeActionId === "uefi"
                                        onClicked: sessionRoot.executeAction("uefi")
                                        onHoveredChanged: if (hovered) sessionRoot.selectAction("uefi", true)
                                        onFocusChanged: if (focus) sessionRoot.selectAction("uefi", false)
                                        KeyNavigation.up: sessionTaskManager
                                        KeyNavigation.left: Session.showHibernateAction ? sessionHibernate : sessionReboot
                                    }
                                }
                            }
                        }
                    }

                    // ── 3. Conditional Safety Warnings (zero space when idle) ──
                    RowLayout {
                        visible: root.packageManagerRunning || root.downloadRunning
                        Layout.fillWidth: true
                        Layout.preferredHeight: visible ? 32 : 0
                        spacing: 8

                        Rectangle {
                            visible: root.packageManagerRunning
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 12
                            color: Appearance.colors.colErrorContainer

                            Row {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "deployed_code_alert"
                                    iconSize: 15
                                    color: ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, Appearance.colors.colErrorContainer, 5.0)
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Package manager running")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, Appearance.colors.colErrorContainer, 5.0)
                                }
                            }
                        }

                        Rectangle {
                            visible: root.downloadRunning
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 12
                            color: Appearance.colors.colErrorContainer

                            Row {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "downloading"
                                    iconSize: 15
                                    color: ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, Appearance.colors.colErrorContainer, 5.0)
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Download in progress")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, Appearance.colors.colErrorContainer, 5.0)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
