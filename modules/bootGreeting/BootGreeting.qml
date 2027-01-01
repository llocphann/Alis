pragma ComponentBehavior: Bound
import qs
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

Scope {
    id: root

    // Config shortcuts
    readonly property int autoDismissDelay: Config.options?.bootGreeting?.autoDismissDelay ?? 5000
    readonly property string _weatherTemp: String(Weather.data?.temp ?? "").trim()
    readonly property bool showWeather: (Config.options?.bootGreeting?.showWeather ?? true)
        && Weather.enabled
        && root._weatherTemp.length > 0
        && !root._weatherTemp.includes("--")
        && /\d/.test(root._weatherTemp)
    readonly property bool showDate: Config.options?.bootGreeting?.showDate ?? true

    // 3-tier Power Profile compliance
    readonly property bool powerSaver: AbyssRenderPolicy.powerSaver
    readonly property bool useBackdropBlur: Appearance.effectsEnabled && !root.powerSaver
    readonly property var panelWindow: greetingPanel
    readonly property Item backdropItem: backdropImage

    // Theme-aware frosted scrim + guaranteed WCAG readable foreground tokens (Dark & Light safe)
    readonly property bool isDarkSurface: Qt.color(Appearance.colors.colLayer0Base).hslLightness < 0.52
    readonly property color scrimTint: Appearance.colors.colLayer0Base
    readonly property real scrimOpacity: root.isDarkSurface
        ? (root.useBackdropBlur ? 0.58 : 0.74)
        : (root.useBackdropBlur ? 0.72 : 0.84)
    readonly property color fgInk: ColorUtils.ensureReadable(
        Appearance.colors.colOnLayer0, root.scrimTint, 7.0)
    readonly property color fgAccent: ColorUtils.adaptAccent(
        Appearance.colors.colPrimary, root.scrimTint, 4.5)
    readonly property color fgMuted: ColorUtils.readableSubtext(
        root.fgInk, root.scrimTint, 0.74)
    readonly property color capsuleSurface: ColorUtils.applyAlpha(
        Appearance.colors.colLayer1Base, root.isDarkSurface ? 0.78 : 0.88)
    readonly property color capsuleInk: ColorUtils.ensureReadable(
        Appearance.colors.colOnLayer1, Appearance.colors.colLayer1Base, 6.0)
    readonly property color capsuleMuted: ColorUtils.readableSubtext(
        root.capsuleInk, Appearance.colors.colLayer1Base, 0.74)
    readonly property color capsuleAccent: ColorUtils.adaptAccent(
        Appearance.colors.colPrimary, Appearance.colors.colLayer1Base, 4.5)

    readonly property string userDisplayName: {
        const name = String(SystemInfo.displayName || SystemInfo.username || "").trim()
        return name.length > 0 ? name : ""
    }

    // Personalized greeting based on time of day (reacts to clock hours & reopen)
    readonly property string greeting: {
        void DateTime.clock?.hours
        void GlobalStates.bootGreetingOpen
        const hour = new Date().getHours()
        let base = Translation.tr("Good evening")
        if (hour < 6) base = Translation.tr("Good night")
        else if (hour < 12) base = Translation.tr("Good morning")
        else if (hour < 18) base = Translation.tr("Good afternoon")
        return root.userDisplayName.length > 0 ? (base + ", " + root.userDisplayName) : base
    }

    function _toFileUrl(rawPath: string): string {
        const s = String(rawPath ?? "").trim()
        if (s.length === 0) return ""
        if (s.startsWith("file://") || s.startsWith("qrc:") || s.startsWith("http://") || s.startsWith("https://"))
            return s
        return "file://" + s.replace(/%/g, "%25").replace(/#/g, "%23").replace(/\?/g, "%3F")
    }

    // Wallpaper (with video first-frame preview support, multi-monitor aware)
    readonly property string wallpaperPath: WallpaperListener.wallpaperPathForScreen(greetingPanel.screen)
    readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(wallpaperPath)
    readonly property string wallpaperPreviewPath: {
        void Wallpapers.videoFirstFrames
        if (!wallpaperIsVideo)
            return root._toFileUrl(wallpaperPath)
        const cachedFrame = Wallpapers.getVideoFirstFramePath(wallpaperPath)
        if (cachedFrame.length > 0)
            return root._toFileUrl(cachedFrame)
        return root._toFileUrl(Config.options?.background?.thumbnailPath ?? "")
    }

    Component.onCompleted: {
        if (wallpaperIsVideo)
            Wallpapers.ensureVideoFirstFrame(wallpaperPath)
        if (GlobalStates.bootGreetingOpen)
            root.beginEntrance()
    }
    onWallpaperPathChanged: {
        if (wallpaperIsVideo)
            Wallpapers.ensureVideoFirstFrame(wallpaperPath)
    }

    // Entrance cascade state
    property int _cascade: 0
    property bool _visible: false
    property bool _panelVisible: false
    property bool _dismissing: false
    property real _dismissProgress: 0

    Timer {
        id: cascadeTimer
        interval: root.powerSaver ? 40 : 75
        repeat: true
        onTriggered: {
            if (root._dismissing || !root._visible) {
                cascadeTimer.stop()
                return
            }
            if (root._cascade < 5)
                root._cascade++
            else
                cascadeTimer.stop()
        }
    }

    Timer {
        id: autoDismissTimer
        interval: root.autoDismissDelay
        repeat: false
        onTriggered: root.dismiss()
    }

    NumberAnimation {
        id: dismissBarAnim
        target: root
        property: "_dismissProgress"
        from: 0
        to: 1
        duration: root.autoDismissDelay
    }

    Timer {
        id: _backdropReadyTimeout
        interval: 180
        repeat: false
        onTriggered: {
            if (root._visible && !root._dismissing && !cascadeTimer.running)
                cascadeTimer.start()
        }
    }

    function beginEntrance(): void {
        if (root._panelVisible && root._visible)
            return
        _exitTimer.stop()
        _cleanupTimer.stop()
        autoDismissTimer.stop()
        dismissBarAnim.stop()
        _backdropReadyTimeout.stop()
        root._panelVisible = true
        root._visible = true
        root._cascade = 0
        root._dismissing = false
        root._dismissProgress = 0
        const waitForBackdrop = root.useBackdropBlur && !root.powerSaver && backdropImage.status === Image.Loading
        if (waitForBackdrop) {
            _backdropReadyTimeout.restart()
        } else {
            Qt.callLater(() => {
                if (root._visible && !root._dismissing)
                    cascadeTimer.start()
            })
        }
        if (root.autoDismissDelay > 0) {
            autoDismissTimer.start()
            if (Appearance.animationsEnabled && !root.powerSaver)
                dismissBarAnim.restart()
        }
    }

    Connections {
        target: GlobalStates
        function onBootGreetingOpenChanged() {
            if (GlobalStates.bootGreetingOpen) {
                root.beginEntrance()
            } else if (root._panelVisible) {
                cascadeTimer.stop()
                autoDismissTimer.stop()
                dismissBarAnim.stop()
                _exitTimer.stop()
                _cleanupTimer.stop()
                root._visible = false
                root._panelVisible = false
                root._dismissing = false
                root._cascade = 0
            }
        }
    }

    function dismiss(): void {
        if (root._dismissing) return
        root._dismissing = true
        cascadeTimer.stop()
        autoDismissTimer.stop()
        dismissBarAnim.stop()
        root._cascade = 0
        _exitTimer.start()
    }

    Timer {
        id: _exitTimer
        interval: Appearance.animationsEnabled ? (root.powerSaver ? 160 : 380) : 0
        repeat: false
        onTriggered: {
            root._visible = false
            _cleanupTimer.start()
        }
    }

    Timer {
        id: _cleanupTimer
        interval: Appearance.animationsEnabled ? (root.powerSaver ? 150 : 280) : 0
        repeat: false
        onTriggered: {
            root._panelVisible = false
            GlobalStates.bootGreetingOpen = false
            GlobalStates.bootGreetingDone = true
        }
    }

    PanelWindow {
        id: greetingPanel
        objectName: "bootGreetingPanel"
        visible: root._panelVisible
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "quickshell:boot-greeting"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root._visible && !root._dismissing ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        anchors { top: true; bottom: true; left: true; right: true }
        screen: GlobalStates.primaryScreen
        implicitWidth: screen?.width ?? 1920
        implicitHeight: screen?.height ?? 1080

        // ── Backdrop Scrim (Power Saver skips 64px MultiEffect blur FBO) ──
        Item {
            id: scrim
            anchors.fill: parent
            opacity: root._visible ? 1.0 : 0.0
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.powerSaver ? 150 : Appearance.animation.elementMoveEnter.duration
                    easing.type: Easing.OutCubic
                }
            }

            readonly property real displayScale: {
                const sName = String(greetingPanel.screen?.name ?? "")
                const niriScale = Number(NiriService.displayScales?.[sName] ?? NiriService.outputs?.[sName]?.logical?.scale ?? 0)
                if (Number.isFinite(niriScale) && niriScale > 0)
                    return niriScale
                const winDpr = Number(greetingPanel.devicePixelRatio ?? 0)
                if (Number.isFinite(winDpr) && winDpr > 0)
                    return winDpr
                const scrDpr = Number(greetingPanel.screen?.devicePixelRatio ?? 0)
                return (Number.isFinite(scrDpr) && scrDpr > 0) ? scrDpr : 1.0
            }
            readonly property real logicalW: (greetingPanel.visible && greetingPanel.width > 0)
                ? greetingPanel.width
                : (greetingPanel.screen?.width ?? greetingPanel.implicitWidth)
            readonly property real logicalH: (greetingPanel.visible && greetingPanel.height > 0)
                ? greetingPanel.height
                : (greetingPanel.screen?.height ?? greetingPanel.implicitHeight)
            readonly property size blurTexSize: DisplayMetrics.clampTextureSize(
                scrim.logicalW, scrim.logicalH, scrim.displayScale, 960, 0.25)
            readonly property size sharpTexSize: DisplayMetrics.clampTextureSize(
                scrim.logicalW, scrim.logicalH, scrim.displayScale, 4096, 1.0)
            readonly property int blurOverflow: 16

            Item {
                anchors.fill: parent
                clip: true

                Item {
                    id: backdropBlurHost
                    anchors.fill: parent
                    anchors.margins: root.useBackdropBlur ? -scrim.blurOverflow : 0
                    layer.enabled: root.useBackdropBlur && width > 0 && height > 0
                        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                        && GraphicsInfo.api !== GraphicsInfo.Software
                        && GraphicsInfo.api !== GraphicsInfo.Null
                    layer.smooth: true
                    layer.textureSize: root.useBackdropBlur
                        ? scrim.blurTexSize
                        : Qt.size(0, 0)
                    layer.effect: MultiEffect {
                        autoPaddingEnabled: false
                        blurEnabled: true
                        blurMax: 16
                        blur: 1.0
                        saturation: 0.12
                    }

                    SyncedWallpaperView {
                        id: backdropImage
                        objectName: "bootGreetingBackdrop"
                        anchors.fill: parent
                        wallpaperPath: root.wallpaperPath
                        source: root.wallpaperPreviewPath
                        asynchronous: true
                        cache: true
                        sourceSize: root.useBackdropBlur
                            ? scrim.blurTexSize
                            : scrim.sharpTexSize
                        onStatusChanged: {
                            if (status !== Image.Loading && root._visible && !root._dismissing && !cascadeTimer.running && _backdropReadyTimeout.running) {
                                _backdropReadyTimeout.stop()
                                cascadeTimer.start()
                            }
                        }
                    }
                }
            }

            Rectangle {
                anchors.fill: parent
                color: root.scrimTint
                opacity: root.scrimOpacity
            }
        }

        // Click or key press to dismiss
        MouseArea {
            anchors.fill: parent
            onClicked: root.dismiss()
        }
        Item {
            focus: root._visible && !root._dismissing
            Keys.onPressed: event => {
                event.accepted = true
                root.dismiss()
            }
        }

        // ── Centered Greeting Composition ──
        ColumnLayout {
            anchors.centerIn: parent
            spacing: 10
            width: Math.min(680, parent.width * 0.86)

            // Tabular Hero Clock
            StyledText {
                id: clockText
                Layout.alignment: Qt.AlignHCenter
                text: DateTime.time
                font {
                    family: Appearance.font.family.numbers
                    features: ({ "tnum": 1 })
                    pixelSize: 96
                    weight: Font.Light
                }
                color: root.fgInk

                opacity: root._cascade >= 1 ? 1.0 : 0.0
                scale: (root._cascade >= 1 || root.powerSaver) ? 1.0 : 0.90
                transformOrigin: Item.Center
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: root.powerSaver ? 140 : Appearance.animation.elementMoveEnter.duration
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on scale {
                    enabled: Appearance.animationsEnabled && !root.powerSaver
                    NumberAnimation {
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Easing.OutCubic
                    }
                }
            }

            // Personalized Greeting Headline
            StyledText {
                id: greetingText
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                text: root.greeting
                elide: Text.ElideRight
                font {
                    family: Appearance.font.family.title
                    pixelSize: Appearance.font.pixelSize.hugeass
                    weight: Font.Medium
                }
                color: root.fgAccent

                opacity: root._cascade >= 2 ? 1.0 : 0.0
                transform: Translate {
                    y: (root._cascade >= 2 || root.powerSaver) ? 0 : 12
                    Behavior on y {
                        enabled: Appearance.animationsEnabled && !root.powerSaver
                        NumberAnimation {
                            duration: Appearance.animation.elementMoveEnter.duration
                            easing.type: Easing.OutCubic
                        }
                    }
                }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: root.powerSaver ? 140 : Appearance.animation.elementMoveEnter.duration
                        easing.type: Easing.OutCubic
                    }
                }
            }

            // Unified Date + Live Weather Tonal Capsule
            Rectangle {
                id: contextCapsule
                visible: root.showDate || root.showWeather
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 8
                Layout.maximumWidth: parent.width
                implicitHeight: capsuleRow.implicitHeight + 16
                implicitWidth: Math.min(parent.width, capsuleRow.implicitWidth + 32)
                radius: height / 2
                color: root.capsuleSurface
                border.width: 1
                border.color: ColorUtils.applyAlpha(root.capsuleInk, 0.14)
                clip: true

                opacity: root._cascade >= 3 ? 1.0 : 0.0
                transform: Translate {
                    y: (root._cascade >= 3 || root.powerSaver) ? 0 : 10
                    Behavior on y {
                        enabled: Appearance.animationsEnabled && !root.powerSaver
                        NumberAnimation {
                            duration: Appearance.animation.elementMoveEnter.duration
                            easing.type: Easing.OutCubic
                        }
                    }
                }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: root.powerSaver ? 140 : Appearance.animation.elementMoveEnter.duration
                        easing.type: Easing.OutCubic
                    }
                }

                RowLayout {
                    id: capsuleRow
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, Math.max(0, contextCapsule.width - 28))
                    spacing: 12

                    StyledText {
                        visible: root.showDate
                        text: DateTime.date
                        font {
                            family: Appearance.font.family.main
                            pixelSize: Appearance.font.pixelSize.normal
                            weight: Font.Medium
                            capitalization: Font.Capitalize
                        }
                        color: root.capsuleInk
                    }

                    Rectangle {
                        visible: root.showDate && root.showWeather
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 14
                        color: ColorUtils.applyAlpha(root.capsuleInk, 0.24)
                    }

                    RowLayout {
                        visible: root.showWeather
                        Layout.minimumWidth: 0
                        spacing: 6

                        MaterialSymbol {
                            text: Icons.getWeatherIcon(Weather.data?.wCode, Weather.sunState === "night") ?? "thermostat"
                            iconSize: 19
                            color: root.capsuleAccent
                        }
                        StyledText {
                            text: root._weatherTemp
                            font {
                                family: Appearance.font.family.numbers
                                features: ({ "tnum": 1 })
                                pixelSize: Appearance.font.pixelSize.normal
                                weight: Font.DemiBold
                            }
                            color: root.capsuleInk
                        }
                        StyledText {
                            visible: (Weather.data?.description ?? "").length > 0
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Weather.data?.description ?? ""
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: root.capsuleMuted
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Calm dismiss hint + subtle auto-dismiss hairline
            ColumnLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 32
                spacing: 8
                opacity: root._cascade >= 4 ? 0.82 : 0.0
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: root.powerSaver ? 140 : Appearance.animation.elementMoveEnter.duration
                        easing.type: Easing.OutCubic
                    }
                }

                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: Translation.tr("Click or press any key to continue")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: root.fgMuted
                }

                Rectangle {
                    visible: !root.powerSaver && root.autoDismissDelay > 0
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 120
                    implicitHeight: 2
                    radius: 1
                    color: ColorUtils.applyAlpha(root.fgInk, 0.18)

                    Rectangle {
                        anchors.fill: parent
                        radius: 1
                        color: root.fgAccent
                        transform: Scale {
                            origin.x: 0
                            xScale: Math.max(0, Math.min(1, 1 - root._dismissProgress))
                        }
                    }
                }
            }
        }
    }
}
