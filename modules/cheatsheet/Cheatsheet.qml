import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell.Io
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property Item embeddedHost: null
    readonly property Item presentationContent: cheatsheetBackground
    readonly property real desiredWidth: 1100
    readonly property real desiredHeight: 750
    property bool _presentedOpen: false
    property bool _focusLossArmed: false
    property int _niriFocusBaseline: -1
    readonly property var focusWindow: cheatsheetBackground.QsWindow.window
    property var pages: [
        {
            "icon": "keyboard",
            "name": Translation.tr("Keybinds"),
            "component": "CheatsheetKeybinds.qml"
        },
        {
            "icon": "experiment",
            "name": Translation.tr("Elements"),
            "component": "CheatsheetPeriodicTable.qml"
        },
    ]

    readonly property bool cheatsheetOpen: GlobalStates.cheatsheetOpen
    property int currentPage: Persistent.states?.cheatsheet?.tabIndex ?? 0
    onCurrentPageChanged: {
        if (Persistent.states?.cheatsheet && Persistent.states.cheatsheet.tabIndex !== currentPage)
            Persistent.states.cheatsheet.tabIndex = currentPage
    }

    property int _repeaterRev: 0
    readonly property var activePageLoader: {
        void root._repeaterRev
        return (pageRepeater.count > root.currentPage && root.currentPage >= 0)
            ? pageRepeater.itemAt(root.currentPage) : null
    }
    readonly property var activePage: {
        void root._repeaterRev
        return activePageLoader?.item ?? null
    }
    readonly property bool activePageReady: {
        void root._repeaterRev
        return activePageLoader ? activePageLoader.status === Loader.Ready : false
    }
    readonly property bool contentReady: !root.cheatsheetOpen || activePageReady

    Connections {
        target: Persistent.states?.cheatsheet ?? null
        ignoreUnknownSignals: true
        function onTabIndexChanged(): void {
            const idx = Number(Persistent.states?.cheatsheet?.tabIndex ?? 0)
            if (idx >= 0 && idx < root.pages.length && idx !== root.currentPage)
                root.currentPage = idx
        }
    }

    Connections {
        target: AppLauncher
        function onPendingShortcutActionChanged(): void {
            if (String(AppLauncher.pendingShortcutAction ?? "").trim().length > 0 && root.currentPage !== 0)
                root.currentPage = 0
        }
        function on_ShortcutRequestNonceChanged(): void {
            if (String(AppLauncher.pendingShortcutAction ?? "").trim().length > 0 && root.currentPage !== 0)
                root.currentPage = 0
        }
    }

    function open() { GlobalStates.cheatsheetOpen = true; }
    function close() { GlobalStates.cheatsheetOpen = false; }
    function toggle() { GlobalStates.cheatsheetOpen = !GlobalStates.cheatsheetOpen; }

    function handleEscape(): bool {
        if (root.activePage && typeof root.activePage.handleEscape === "function")
            return root.activePage.handleEscape()
        return false
    }

    function focusPrimarySurface(): void {
        if (root.activePage && typeof root.activePage.focusPrimarySurface === "function")
            root.activePage.focusPrimarySurface()
        else
            cheatsheetBackground.forceActiveFocus()
    }

    function armFocusLoss(): void {
        root._focusLossArmed = false
        if (root.embeddedHost) {
            focusArmTimer.stop()
            return
        }
        focusArmTimer.restart()
    }

    Timer {
        id: focusArmTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!root.cheatsheetOpen || root.embeddedHost)
                return
            root._niriFocusBaseline = Number(NiriService.activeWindow?.id ?? -1)
            root._focusLossArmed = true
        }
    }

    Connections {
        target: NiriService
        function onActiveWindowChanged(): void {
            if (root.embeddedHost || !CompositorService.isNiri || !root.cheatsheetOpen
                    || !root._focusLossArmed)
                return
            const focusedId = Number(NiriService.activeWindow?.id ?? -1)
            if (focusedId >= 0 && focusedId !== root._niriFocusBaseline)
                root.close()
        }
    }

    CompositorFocusGrab {
        windows: root.focusWindow ? [root.focusWindow] : []
        active: CompositorService.isHyprland && root.cheatsheetOpen
            && root.focusWindow !== null && !root.embeddedHost
        onCleared: if (root.cheatsheetOpen) root.close()
    }

    PanelWindow {
        id: window

        Component.onCompleted: {
            visible = !root.embeddedHost && root.cheatsheetOpen
            if (root.cheatsheetOpen) {
                root.armFocusLoss()
                Qt.callLater(() => { root._presentedOpen = root.cheatsheetOpen })
            }
        }

        Connections {
            target: root
            function onCheatsheetOpenChanged() {
                if (root.cheatsheetOpen) {
                    _closeTimer.stop()
                    window.visible = !root.embeddedHost
                    root.armFocusLoss()
                    Qt.callLater(() => { root._presentedOpen = root.cheatsheetOpen })
                } else {
                    root._focusLossArmed = false
                    focusArmTimer.stop()
                    root._presentedOpen = false
                    _closeTimer.restart()
                }
            }
        }

        Timer {
            id: _closeTimer
            interval: 250
            onTriggered: window.visible = false
        }

        exclusionMode: ExclusionMode.Ignore
        color: "transparent"
        WlrLayershell.namespace: "quickshell:cheatsheet"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: !root.embeddedHost && root.cheatsheetOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        // Scrim backdrop (matches Overview pattern)
        Rectangle {
            anchors.fill: parent
            z: -1
            color: ColorUtils.transparentize(Appearance.colors.colLayer0, 1 - 0.85)
            opacity: root.embeddedHost ? 1 : root._presentedOpen ? 1 : 0

            Behavior on color {
                enabled: Appearance.animationsEnabled
                animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }

            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: root._presentedOpen
                        ? (Appearance.animation.elementMoveEnter.duration)
                        : (Appearance.animation.elementMoveExit.duration)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root._presentedOpen
                        ? Appearance.animationCurves.emphasizedDecel
                        : Appearance.animationCurves.emphasizedAccel
                }
            }
        }

        // Click outside to close
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            onClicked: mouse => {
                const localPos = mapToItem(cheatsheetBackground, mouse.x, mouse.y)
                const outside = (localPos.x < 0 || localPos.x > cheatsheetBackground.width
                        || localPos.y < 0 || localPos.y > cheatsheetBackground.height)
                if (outside) {
                    root.close()
                } else {
                    mouse.accepted = false
                }
            }
        }

        StyledRectangularShadow {
            parent: cheatsheetBackground.parent
            target: cheatsheetBackground
            radius: cheatsheetBackground.radius
            visible: !root.embeddedHost && !Appearance.zzzEverywhere
        }

        Rectangle {
            id: cheatsheetBackground
            parent: root.embeddedHost ?? window.contentItem
            anchors.centerIn: parent
            color: root.embeddedHost ? "transparent" : Appearance.zzzEverywhere ? Appearance.zzz.bg0
                 : Appearance.angelEverywhere ? Appearance.angel.colGlassCard
                 : Appearance.alisEverywhere ? Appearance.alis.colLayer0
                 : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurface
                 : Appearance.colors.colLayer0
            border.width: root.embeddedHost ? 0 : Appearance.zzzEverywhere ? 1
                        : Appearance.angelEverywhere ? Appearance.angel.cardBorderWidth
                        : Appearance.alisEverywhere ? 1 : 1
            Behavior on border.width {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }
            border.color: Appearance.zzzEverywhere ? Appearance.zzz.borderColor
                        : Appearance.angelEverywhere ? Appearance.angel.colCardBorder
                        : Appearance.alisEverywhere ? Appearance.alis.colBorder
                        : Appearance.colors.colLayer0Border
            radius: Appearance.zzzEverywhere ? Appearance.zzz.panelRadius
                  : Appearance.angelEverywhere ? Appearance.angel.roundingNormal
                  : Appearance.alisEverywhere ? Appearance.alis.roundingNormal
                  : Appearance.rounding.windowRounding
            Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }

            Behavior on color {
                enabled: Appearance.animationsEnabled
                animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }
            Behavior on border.color {
                enabled: Appearance.animationsEnabled
                animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }

            property real padding: 8
            width: root.embeddedHost ? parent.width : Math.min(parent.width - 80, 1100)
            height: root.embeddedHost ? parent.height : Math.min(parent.height - 80, 750)

            // Key handler on the content ancestor so events from any
            // focused child (search field, nav buttons) propagate here.
            function _isEditableTextInput(item): bool {
                if (!item || item.readOnly === true)
                    return false
                return item.cursorPosition !== undefined && typeof item.select === "function"
            }

            Keys.onPressed: event => {
                if (!root.cheatsheetOpen) return

                if (event.key === Qt.Key_Escape) {
                    if (!root.handleEscape())
                        root.close()
                    event.accepted = true
                } else if (Boolean(root.activePage?.capturingKey)) {
                    event.accepted = false
                } else if (event.modifiers === Qt.ControlModifier) {
                    if (event.key === Qt.Key_PageDown || event.key === Qt.Key_Tab) {
                        root.currentPage = (root.currentPage + 1) % root.pages.length
                        event.accepted = true
                    } else if (event.key === Qt.Key_PageUp || event.key === Qt.Key_Backtab) {
                        root.currentPage = (root.currentPage - 1 + root.pages.length) % root.pages.length
                        event.accepted = true
                    }
                } else if (event.modifiers === Qt.AltModifier) {
                    if (event.key === Qt.Key_Q) {
                        navRail.expanded = !navRail.expanded
                        event.accepted = true
                    } else if (event.key === Qt.Key_H) {
                        root.currentPage = (root.currentPage - 1 + root.pages.length) % root.pages.length
                        event.accepted = true
                    } else if (event.key === Qt.Key_L) {
                        root.currentPage = (root.currentPage + 1) % root.pages.length
                        event.accepted = true
                    }
                } else if (event.modifiers === Qt.NoModifier
                        && !cheatsheetBackground._isEditableTextInput(cheatsheetBackground.Window?.activeFocusItem)) {
                    if (event.key === Qt.Key_H) {
                        root.currentPage = (root.currentPage - 1 + root.pages.length) % root.pages.length
                        event.accepted = true
                    } else if (event.key === Qt.Key_L) {
                        root.currentPage = (root.currentPage + 1) % root.pages.length
                        event.accepted = true
                    } else if (event.key === Qt.Key_J || event.key === Qt.Key_K) {
                        const pg = root.activePage
                        if (pg && pg.contentY !== undefined && pg.contentHeight !== undefined && pg.height !== undefined) {
                            const maxY = Math.max(0, Number(pg.contentHeight) - Number(pg.height))
                            pg.contentY = Math.max(0, Math.min(maxY, Number(pg.contentY) + (event.key === Qt.Key_J ? 140 : -140)))
                            event.accepted = true
                        }
                    }
                }
            }

            // Pure vertical slide at native size (zero horizontal expand/scale)
            scale: 1
            opacity: root.embeddedHost ? 1 : root._presentedOpen ? 1 : 0

            transform: Translate {
                y: root.embeddedHost ? 0 : (root._presentedOpen ? 0 : 28)
                Behavior on y {
                    enabled: Appearance.animationsEnabled && !root.embeddedHost
                    NumberAnimation {
                        duration: root.cheatsheetOpen ?
                            (Appearance.animation?.elementMoveEnter?.duration ?? 320) :
                            (Appearance.animation?.elementMoveExit?.duration ?? 200)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: root.cheatsheetOpen ?
                            (Appearance.animationCurves?.emphasizedDecel ?? [0.05, 0.7, 0.1, 1, 1, 1]) :
                            (Appearance.animationCurves?.emphasizedAccel ?? [0.3, 0, 0.8, 0.15, 1, 1])
                    }
                }
            }

            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.cheatsheetOpen ?
                        (Appearance.animation?.elementMoveEnter?.duration ?? 400) :
                        (Appearance.animation?.elementMoveExit?.duration ?? 200)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.cheatsheetOpen ?
                        (Appearance.animationCurves?.emphasizedDecel ?? [0.05, 0.7, 0.1, 1, 1, 1]) :
                        (Appearance.animationCurves?.emphasizedAccel ?? [0.3, 0, 0.8, 0.15, 1, 1])
                }
            }

            RowLayout {
                id: cheatsheetLayout
                anchors.fill: parent
                anchors.margins: cheatsheetBackground.padding
                spacing: 8

                Item {
                    id: navRailWrapper
                    Layout.fillHeight: true
                    implicitWidth: navRail.expanded ? 150 : 60
                    Behavior on implicitWidth {
                        enabled: Appearance.animationsEnabled
                        animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }

                    MascotImage {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: active && navRail.expanded
                        width: navRail.expanded ? 130 : 54
                        height: width
                        surface: "cheatsheet"
                        pose: "cheatsheet-sensei"
                        Behavior on width {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }

                    NavigationRail {
                        id: navRail
                        anchors {
                            left: parent.left
                            top: parent.top
                            bottom: parent.bottom
                        }
                        spacing: 10
                        expanded: cheatsheetBackground.width > 900

                        NavigationRailExpandButton {
                            focus: root.cheatsheetOpen
                        }

                        NavigationRailTabArray {
                            currentIndex: root.currentPage
                            expanded: navRail.expanded
                            Repeater {
                                model: root.pages
                                NavigationRailButton {
                                    required property var index
                                    required property var modelData
                                    toggled: root.currentPage === index
                                    onPressed: root.currentPage = index
                                    expanded: navRail.expanded
                                    buttonIcon: modelData.icon
                                    buttonText: modelData.name
                                    showToggledHighlight: false
                                }
                            }
                        }

                        Item {
                            Layout.fillHeight: true
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: Appearance.zzzEverywhere ? Appearance.zzz.bg1 : Appearance.colors.colSurfaceContainerLow
                    radius: Appearance.zzzEverywhere ? Appearance.zzz.controlRadius : Appearance.rounding.small
                    Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }
                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

                    Item {
                        anchors.fill: parent

                        Repeater {
                            id: pageRepeater
                            model: root.pages.length
                            Component.onCompleted: root._repeaterRev++
                            onItemAdded: root._repeaterRev++
                            onItemRemoved: root._repeaterRev++
                            delegate: Loader {
                                anchors.fill: parent
                                active: root.cheatsheetOpen && (index === root.currentPage || status === Loader.Ready)
                                asynchronous: status !== Loader.Ready
                                source: root.pages[index].component
                                onStatusChanged: root._repeaterRev++
                                onLoaded: root._repeaterRev++
                                visible: index === root.currentPage && status === Loader.Ready
                                opacity: visible ? 1 : 0

                                Behavior on opacity {
                                    enabled: Appearance.animationsEnabled
                                    NumberAnimation {
                                        duration: 180
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
