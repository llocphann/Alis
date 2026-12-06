import qs
import qs.services
import qs.modules.common
import qs.modules.waffle.looks as Waffle
import qs.modules.common.widgets
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    readonly property alias dashboardWindow: panelRoot
    property bool _presentedOpen: false
    property bool _contentPresented: GlobalStates.dashboardOpen
    property bool _renderUpdatesNeeded: GlobalStates.dashboardOpen

    function beginPresentation(): void {
        _hideContentTimer.stop()
        _renderSuspendTimer.stop()
        root._renderUpdatesNeeded = true
        root._contentPresented = true
        root._presentedOpen = false

        if (!Appearance.animationsEnabled) {
            root._presentedOpen = true
            return
        }

        // The Dashboard window itself stays mapped after first use. Paint one
        // real closed frame at dashboardOffset before entering the open state,
        // so the only visible entrance is the immutable slide transition.
        _presentationTimer.restart()
    }

    function beginDismissal(): void {
        _presentationTimer.stop()
        root._presentedOpen = false

        if (!Appearance.animationsEnabled) {
            root._contentPresented = false
            root._renderUpdatesNeeded = false
            return
        }

        _hideContentTimer.restart()
        _renderSuspendTimer.restart()
    }

    readonly property real screenWidth: panelRoot.screen?.width ?? 1920
    readonly property real screenHeight: panelRoot.screen?.height ?? 1080
    readonly property real safePadding: Math.max(
        Appearance.sizes.hyprlandGapsOut * 2,
        Math.round(Math.min(screenWidth, screenHeight) * 0.02)
    )
    readonly property bool isWaffle: Config.options?.panelFamily === "waffle"
    readonly property bool barAtBottom: isWaffle
        ? (Config.options?.waffles?.bar?.bottom ?? true)
        : (Config.options?.bar?.bottom ?? false)
    readonly property real barReservedSpace: (isWaffle ? 48 : Appearance.sizes.baseBarHeight) + Appearance.sizes.hyprlandGapsOut * 2
    readonly property real topReservedSpace: safePadding
        + (!barAtBottom ? barReservedSpace : 0)
    readonly property real bottomReservedSpace: safePadding
        + (barAtBottom ? barReservedSpace : 0)
    readonly property real availablePanelHeight: Math.max(360, screenHeight - topReservedSpace - bottomReservedSpace)
    readonly property real availablePanelWidth: Math.max(480, screenWidth - safePadding * 2)
    readonly property real widthRatio: Math.min(0.9, Math.max(0.4, Config.options?.dashboard?.widthRatio ?? 0.72))
    readonly property real heightRatio: Math.min(0.9, Math.max(0.45, Config.options?.dashboard?.heightRatio ?? 0.72))
    readonly property real menuMargin: Waffle.Looks.dp(12)
    readonly property real waffleBarClearance: (isWaffle && (GlobalStates.barOpen ?? true)) ? 48 : 0
    readonly property real panelWidth: isWaffle
        ? Math.min(Waffle.Looks.startMenuPaneWidth, Math.max(1, panelRoot.width - 2 * menuMargin))
        : Math.round(Math.min(availablePanelWidth, screenWidth * widthRatio))
    readonly property real panelHeight: isWaffle
        ? Math.min(Waffle.Looks.startMenuPaneHeight, Math.max(1, panelRoot.height - waffleBarClearance - 2 * menuMargin))
        : Math.round(Math.min(availablePanelHeight, screenHeight * heightRatio))

    PanelWindow {
        id: panelRoot

        Component.onCompleted: {
            if (GlobalStates.dashboardOpen)
                root.beginPresentation()
        }

        Connections {
            target: GlobalStates
            function onDashboardOpenChanged() {
                if (GlobalStates.dashboardOpen)
                    root.beginPresentation()
                else
                    root.beginDismissal()
            }
        }

        Timer {
            id: _presentationTimer
            interval: 16
            repeat: false
            onTriggered: {
                if (GlobalStates.dashboardOpen)
                    root._presentedOpen = true
            }
        }

        Timer {
            id: _hideContentTimer
            interval: SurfaceMotion.dashboardExitDuration + 16
            repeat: false
            onTriggered: {
                if (!GlobalStates.dashboardOpen)
                    root._contentPresented = false
            }
        }

        Timer {
            id: _renderSuspendTimer
            interval: SurfaceMotion.dashboardExitDuration + 16
            repeat: false
            onTriggered: {
                if (!GlobalStates.dashboardOpen)
                    root._renderUpdatesNeeded = false
            }
        }

        function hide() {
            GlobalStates.dashboardOpen = false
        }

        exclusiveZone: 0
        implicitWidth: screen?.width ?? 1920
        implicitHeight: screen?.height ?? 1080
        WlrLayershell.namespace: "quickshell:dashboard"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: GlobalStates.dashboardOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        color: "transparent"
        // Keep the native layer-shell surface mapped after first use. Mapping
        // and unmapping a fullscreen Overlay lets the compositor substitute its
        // own map effect, which visually masked the Dashboard slide.
        visible: true
        updatesEnabled: root._renderUpdatesNeeded

        anchors {
            top: true
            right: true
            bottom: true
            left: true
        }

        CompositorFocusGrab {
            id: grab
            windows: [ panelRoot ]
            active: CompositorService.isHyprland
                && GlobalStates.dashboardOpen && panelRoot.visible
            onCleared: () => {
                if (!active) panelRoot.hide()
            }
        }

        Item {
            id: dashboardInputArea
            anchors.fill: parent
        }

        Item {
            id: emptyDashboardInputArea
            width: 0
            height: 0
        }

        Region {
            id: dashboardInputRegion
            item: GlobalStates.dashboardOpen
                ? dashboardInputArea : emptyDashboardInputArea
        }

        mask: dashboardInputRegion

        // The window itself owns one Edit-mode Escape shortcut. Controls and
        // cards may steal QQuickItem activeFocus from the content Loader.
        Shortcut {
            sequences: ["Escape"]
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: GlobalStates.dashboardOpen
                && (contentLoader.item?.editMode ?? false)
            onActivated: {
                if (contentLoader.item?.handleEscape()) {
                    contentLoader.forceActiveFocus()
                    console.info("[DashboardEscape] edit canceled; surface=standalone")
                }
            }
            onActivatedAmbiguously: console.warn(
                "[DashboardEscape] ambiguous Escape shortcut in standalone window")
        }

        // Backdrop click to close
        MouseArea {
            anchors.fill: parent
            enabled: GlobalStates.dashboardOpen
            onClicked: mouse => {
                const localPos = mapToItem(contentLoader, mouse.x, mouse.y)
                if (localPos.x < 0 || localPos.x > contentLoader.width
                        || localPos.y < 0 || localPos.y > contentLoader.height) {
                    panelRoot.hide()
                }
            }
        }

        Loader {
            id: contentLoader
            // The outer iiDashboard loader is retained after first use. Keep
            // the widget tree mounted and hide only its paint after the exit
            // slide so long-idle reopens reuse the same live component state.
            active: true
            asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready
            visible: root._contentPresented

            // Keep the top-level Dashboard out of an extra FBO during motion.
            // Media artwork already owns nested mask/effect layers; wrapping the
            // whole Dashboard in another transient layer can snapshot partially
            // resolved artwork and produce a cyan/blank flash during the slide.
            layer.enabled: Appearance.shouldDesaturate("overlays")
                && contentLoader.visible
            layer.effect: ShellDesaturationEffect {}

            property real panelTranslateY: SurfaceMotion.dashboardOffset
            states: [
                State {
                    name: "open"
                    when: root._presentedOpen
                    PropertyChanges {
                        target: contentLoader
                        panelTranslateY: 0
                    }
                },
                State {
                    name: "closed"
                    when: !root._presentedOpen
                    PropertyChanges {
                        target: contentLoader
                        panelTranslateY: SurfaceMotion.dashboardOffset
                    }
                }
            ]
            transitions: [
                Transition {
                    to: "open"
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        target: contentLoader
                        property: "panelTranslateY"
                        duration: SurfaceMotion.dashboardEnterDuration
                        easing.type: SurfaceMotion.dashboardEnterEasingType
                    }
                },
                Transition {
                    to: "closed"
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        target: contentLoader
                        property: "panelTranslateY"
                        duration: SurfaceMotion.dashboardExitDuration
                        easing.type: SurfaceMotion.dashboardExitEasingType
                    }
                }
            ]

            x: root.isWaffle && (Config.options?.waffles?.bar?.leftAlignApps ?? false)
                ? root.menuMargin : Math.round((parent.width - width) / 2)
            y: root.isWaffle
                ? (root.barAtBottom ? parent.height - root.waffleBarClearance - height - root.menuMargin : root.waffleBarClearance + root.menuMargin)
                : Math.round((parent.height - height + root.topReservedSpace - root.bottomReservedSpace) / 2)

            width: root.panelWidth
            readonly property real editToolbarReserve:
                ((item?.editMode ?? false) || (item?.tabNamingActive ?? false))
                    ? Math.max(0, Number(item?.editToolbarHeight ?? 0) - 1)
                    : 0
            height: root.isWaffle ? root.panelHeight : Math.min(root.availablePanelHeight,
                root.panelHeight + contentLoader.editToolbarReserve)

            opacity: 1
            scale: 1
            transform: Translate { y: contentLoader.panelTranslateY }

            focus: GlobalStates.dashboardOpen
            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Escape) {
                    if (!contentLoader.item?.handleEscape())
                        panelRoot.hide()
                    event.accepted = true
                }
            }

            sourceComponent: Item {
                id: standaloneDashboardHost
                visible: contentLoader.status === Loader.Ready

                property alias editMode: standaloneContent.editMode
                readonly property bool tabNamingActive: standaloneContent.tabNamingActive
                function handleEscape(): bool {
                    return standaloneContent.handleEscape()
                }
                readonly property real editToolbarHeight:
                    standaloneEditToolbarLoader.item?.implicitHeight ?? 0

                DashboardContent {
                    id: standaloneContent
                    waffleMenu: root.isWaffle
                    // Keep media/equalizer presentation alive through the full
                    // exit slide; _contentPresented drops only after the card is
                    // no longer visible.
                    presentationActive: root._contentPresented && contentLoader.status === Loader.Ready
                    x: 0
                    y: (standaloneEditToolbarLoader.item?.visible ?? false)
                        ? Math.max(0, (standaloneEditToolbarLoader.item?.height ?? 0) - 1)
                        : 0
                    width: parent.width
                    height: Math.max(0, parent.height - y)
                    screenWidth: panelRoot.screen?.width ?? 1920
                    screenHeight: panelRoot.screen?.height ?? 1080
                }

                Loader {
                    id: standaloneEditToolbarLoader
                    z: 8
                    active: standaloneContent.editMode
                    function _syncToolbar(): void {
                        if (active && standaloneContent.canvasController) {
                            if (!item) {
                                setSource(Qt.resolvedUrl("DashboardEditToolbar.qml"), {
                                    canvasController: standaloneContent.canvasController,
                                    tabController: standaloneContent,
                                    width: standaloneEditToolbarLoader.width
                                })
                            }
                        } else if (source.toString().length > 0) {
                            source = ""
                        }
                    }
                    Component.onCompleted: _syncToolbar()
                    onActiveChanged: _syncToolbar()
                    Connections {
                        target: standaloneContent
                        function onCanvasControllerChanged(): void { standaloneEditToolbarLoader._syncToolbar() }
                    }
                    width: Math.min(
                        item?.implicitWidth ?? 620,
                        Math.max(1, standaloneContent.width - 32))
                    x: Math.round((parent.width - width) / 2)
                    y: 0
                    Binding {
                        target: standaloneEditToolbarLoader.item
                        property: "canvasController"
                        when: standaloneEditToolbarLoader.status === Loader.Ready && standaloneEditToolbarLoader.item !== null
                        value: standaloneContent.canvasController
                    }
                    Binding {
                        target: standaloneEditToolbarLoader.item
                        property: "tabController"
                        when: standaloneEditToolbarLoader.status === Loader.Ready && standaloneEditToolbarLoader.item !== null
                        value: standaloneContent
                    }
                    Binding {
                        target: standaloneEditToolbarLoader.item
                        property: "width"
                        when: standaloneEditToolbarLoader.status === Loader.Ready && standaloneEditToolbarLoader.item !== null
                        value: standaloneEditToolbarLoader.width
                    }
                }
            }
        }

        // Immediate cold-open loading shell for standalone / Waffle Dashboard
        // while contentLoader is asynchronously incubating.
        Rectangle {
            id: dashboardLoadingShell
            objectName: "standaloneDashboardLoadingShell"
            readonly property bool activeLoading: root._contentPresented && contentLoader.status !== Loader.Ready
            visible: activeLoading
            z: 2
            x: contentLoader.x
            y: contentLoader.y
            width: contentLoader.width
            height: contentLoader.height
            clip: true
            color: root.isWaffle ? Waffle.Looks.colors.bgPanelBody : Appearance.colors.colLayer0
            radius: root.isWaffle ? Waffle.Looks.radius.large : Appearance.rounding.large
            border.width: root.isWaffle ? 1 : 0
            border.color: root.isWaffle ? Waffle.Looks.colors.bg2Border : "transparent"
            transform: Translate { y: contentLoader.panelTranslateY }

            AlisLoadingScreen {
                id: standaloneLoadingScreen
                objectName: "standaloneDashboardLoadingScreen"
                anchors.fill: parent
                loading: dashboardLoadingShell.activeLoading
                fillSurface: !root.isWaffle
                surfaceRadius: dashboardLoadingShell.radius
                readonly property string _loadingPageId: {
                    if (!GlobalStates.dashboardSelectionRestored && Config.ready) {
                        const configured = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
                        if (configured.length > 0)
                            return configured
                    }
                    return String(GlobalStates.dashboardPageId ?? "dashboard")
                }
                title: {
                    const pid = standaloneLoadingScreen._loadingPageId
                    if (pid === "music") return Translation.tr("Local Music")
                    if (pid === "weeklyPlanner") return Translation.tr("Planner")
                    if (pid === "spacedRepetition") return Translation.tr("Spaced Repetition")
                    if (pid === "exercisesTracker") return Translation.tr("Exercises")
                    return Translation.tr("Dashboard")
                }
                icon: {
                    const pid = standaloneLoadingScreen._loadingPageId
                    if (pid === "music") return "music_note"
                    if (pid === "weeklyPlanner") return "calendar_month"
                    if (pid === "spacedRepetition") return "school"
                    if (pid === "exercisesTracker") return "fitness_center"
                    return "dashboard"
                }
            }
        }

        Shortcut {
            id: loadingEscapeShortcut
            sequences: ["Escape"]
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: GlobalStates.dashboardOpen && contentLoader.status !== Loader.Ready
            onActivated: panelRoot.hide()
        }
    }

}
