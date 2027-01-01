import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

Item {
    id: root

    property var trayItemMenuHandle: null
    property var internalMenuItems: []
    property string customPopupUrl: ""
    required property Item anchorItem
    property bool anchorHovered: false
    property bool keyboardMode: false
    property bool openedByHover: false
    property bool closing: false
    property bool menuRequestedOpen: false
    property bool _openedSignaled: false
    property bool customPopupEditorFocused: false
    readonly property bool _interactiveHold: root.keyboardMode
        || root.customPopupEditorFocused
        || (!root.openedByHover && root.customPopupUrl.length > 0)
    // Both hover-opened tray menus AND auto-closing right-click list menus must
    // participate in Pyramid FIFO close ordering so a Pyramid base never closes
    // out from underneath an outer stacked Wi-Fi/Bluetooth popup.
    readonly property bool _fifoAutoCloseManaged: !root._interactiveHold
    // Immediate shared edge-hover hold without waiting for StyledPopup's deferred
    // _sharedHoldEligible latch (prevents 1-frame closeTimer race when leaving quickly).
    readonly property bool _edgeSessionHeld: Boolean(
        root._fifoAutoCloseManaged
        && !connectedPopup._isFloatingIslandPopup
        && (connectedPopup._sharedEdgeSessionHeld
            || (connectedPopup._liquidController?.sharedEdgeHoverEnabled
                && connectedPopup._liquidController?.sharedEdgeHoverActive)))

    signal menuClosed
    signal menuOpened(qsWindow: var)

    function open() {
        closeAnimTimer.stop()
        root.closing = false
        root.menuRequestedOpen = true
        root._openedSignaled = false
    }

    function finalizeClose() {
        root.menuRequestedOpen = false
        root.closing = false
        if (connectedPopup._liquidController) {
            const fid = connectedPopup._liquidFifoId()
            if (fid.length > 0 && connectedPopup._liquidController.clearHoverSurface)
                connectedPopup._liquidController.clearHoverSurface(fid)
        }
        while (stackView.depth > 1)
            stackView.pop()
        root._openedSignaled = false
        root.menuClosed()
    }

    function close() {
        if (root.closing || !root.menuRequestedOpen)
            return
        root.closing = true
        root.menuRequestedOpen = false
        if (connectedPopup._liquidController) {
            const fid = connectedPopup._liquidFifoId()
            const entry = fid.length > 0 ? connectedPopup._liquidController._fifoHoverState?.[fid] : null
            // Preserve closing=true when closed via FIFO drain so stacked peers wait for retract;
            // on direct closes (item click, Escape, tray switch), clear immediately so no ghost
            // unhovered FIFO entry stalls sibling popups during the retract animation.
            if (fid.length > 0 && !(entry && entry.closing)) {
                if (connectedPopup._liquidController.cancelHoverSurfaceClose)
                    connectedPopup._liquidController.cancelHoverSurfaceClose(fid)
                if (connectedPopup._liquidController.clearHoverSurface)
                    connectedPopup._liquidController.clearHoverSurface(fid)
            }
        }
        if (!Appearance.animationsEnabled) {
            root.finalizeClose()
            return
        }
        closeAnimTimer.restart()
    }

    function _syncHoverFifoState(): void {
        if (!root._fifoAutoCloseManaged || root.closing || !connectedPopup._liquidController)
            return
        const fid = connectedPopup._liquidFifoId()
        if (!fid)
            return
        const autoClosable = root._fifoAutoCloseManaged
        if (root.anchorHovered || connectedPopup.popupHovered || root._edgeSessionHeld || connectedPopup._sharedEdgeSessionHeld || root.customPopupEditorFocused) {
            if (connectedPopup._liquidController.cancelHoverSurfaceClose)
                connectedPopup._liquidController.cancelHoverSurfaceClose(fid)
            if (connectedPopup._liquidController.noteHoverSurfaceActive)
                connectedPopup._liquidController.noteHoverSurfaceActive(fid, autoClosable)
        } else if (root.menuRequestedOpen) {
            if (connectedPopup._liquidController.noteHoverSurfaceLeave)
                connectedPopup._liquidController.noteHoverSurfaceLeave(fid, autoClosable, true)
        }
    }

    function _requestHoverOrDirectClose(): void {
        if (!root.menuRequestedOpen || root.closing || root._interactiveHold)
            return
        if (root._fifoAutoCloseManaged
                && connectedPopup._liquidController
                && connectedPopup._liquidController.requestHoverSurfaceClose) {
            const fid = connectedPopup._liquidFifoId()
            if (fid.length > 0 && connectedPopup._liquidController.requestHoverSurfaceClose(fid, () => {
                if (!root || !root.menuRequestedOpen || root.closing || root._interactiveHold)
                    return
                if (!root.anchorHovered && !connectedPopup.popupHovered
                        && !root._edgeSessionHeld && !connectedPopup._sharedEdgeSessionHeld)
                    root.close()
            })) {
                return
            }
        }
        root.close()
    }

    onAnchorHoveredChanged: root._syncHoverFifoState()
    onMenuRequestedOpenChanged: root._syncHoverFifoState()
    onCustomPopupEditorFocusedChanged: root._syncHoverFifoState()
    on_EdgeSessionHeldChanged: root._syncHoverFifoState()

    Timer {
        id: closeTimer
        interval: root.openedByHover ? 220 : 450
        running: root.menuRequestedOpen && !root._interactiveHold
            && !connectedPopup.popupHovered && !root.anchorHovered
            && !(root._fifoAutoCloseManaged && (root._edgeSessionHeld || connectedPopup._sharedEdgeSessionHeld))
        onTriggered: root._requestHoverOrDirectClose()
    }

    Timer {
        id: closeAnimTimer
        interval: Math.max(
            (connectedPopup._isFloatingIslandPopup ? 600 : SurfaceMotion.duration) + 32,
            Appearance.animation.elementMoveEnter.duration + 16,
            Appearance.animation.elementMoveExit.duration)
        onTriggered: root.finalizeClose()
    }

    StyledPopup {
        id: connectedPopup

        hoverTarget: root.anchorItem
        liquidPresentationKind: "tray"
        hoverActivates: false
        strictSourceHover: true
        property bool editorFocused: root.customPopupEditorFocused
        fifoAutoClosable: root._fifoAutoCloseManaged
        alternativeVisibleCondition: root.menuRequestedOpen
        closeOnOutsideClick: true
        keyboardFocus: root.keyboardMode
        keyboardFocusOnDemand: root.customPopupUrl.length > 0
        popupBackgroundMargin: 0
        onPopupHoveredChanged: root._syncHoverFifoState()
        on_SharedEdgeSessionHeldChanged: root._syncHoverFifoState()
        on_LiquidControllerChanged: Qt.callLater(root._syncHoverFifoState)
        onRequestClose: root.close()

        onPresentationWindowChanged: {
            if (presentationWindow !== null
                    && root.menuRequestedOpen
                    && !root._openedSignaled) {
                root._openedSignaled = true
                root.menuOpened(presentationWindow)
            }
        }

        Item {
            id: menuContent

            readonly property real padding: 3
            implicitWidth: stackView.implicitWidth > 0 ? (stackView.implicitWidth + padding * 2) : 1
            implicitHeight: stackView.implicitHeight > 0 ? (stackView.implicitHeight + padding * 2) : 1

            StackView {
                id: stackView
                anchors.fill: parent
                anchors.margins: menuContent.padding
                focus: root.keyboardMode
                pushEnter: NoAnim {}
                pushExit: NoAnim {}
                popEnter: NoAnim {}
                popExit: NoAnim {}

                implicitWidth: currentItem?.implicitWidth ?? 0
                implicitHeight: currentItem?.implicitHeight ?? 0

                Keys.onPressed: event => {
                    if (event.key !== Qt.Key_Escape)
                        return
                    event.accepted = true
                    if (stackView.depth > 1)
                        stackView.pop()
                    else
                        root.close()
                }

                initialItem: root.customPopupUrl.length > 0
                    ? customPopupComponent
                    : ((root.internalMenuItems && root.internalMenuItems.length > 0)
                        ? internalMenuComponent
                        : externalSubMenuComponent)
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.BackButton | Qt.RightButton
                onPressed: event => {
                    if ((event.button === Qt.BackButton
                            || event.button === Qt.RightButton)
                            && stackView.depth > 1) {
                        stackView.pop()
                        event.accepted = true
                    } else {
                        event.accepted = false
                    }
                }
            }
        }
    }

    component NoAnim: Transition {
        NumberAnimation {
            duration: 0
        }
    }

    component SubMenu: ColumnLayout {
        id: submenu

        required property QsMenuHandle handle
        property bool isSubMenu: false
        property bool shown: false

        opacity: submenu.isSubMenu ? (shown ? 1 : 0) : 1
        spacing: 0

        Behavior on opacity {
            enabled: Appearance.animationsEnabled && submenu.isSubMenu
            animation: NumberAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }

        Component.onCompleted: shown = true
        StackView.onActivating: shown = true
        StackView.onDeactivating: shown = false
        StackView.onRemoved: destroy()

        QsMenuOpener {
            id: menuOpener
            menu: submenu.handle
        }

        Loader {
            Layout.fillWidth: true
            visible: submenu.isSubMenu
            active: visible

            sourceComponent: RippleButton {
                id: backButton

                buttonRadius: Math.max(0,
                    Appearance.rounding.large - menuContent.padding)
                horizontalPadding: 12
                implicitWidth: contentItem.implicitWidth + horizontalPadding * 2
                implicitHeight: 36
                Accessible.name: Translation.tr("Back")

                onClicked: stackView.pop()

                contentItem: RowLayout {
                    anchors {
                        verticalCenter: parent.verticalCenter
                        left: parent.left
                        right: parent.right
                        leftMargin: backButton.horizontalPadding
                        rightMargin: backButton.horizontalPadding
                    }
                    spacing: 8

                    MaterialSymbol {
                        iconSize: 20
                        text: "chevron_left"
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: Translation.tr("Back")
                    }
                }
            }
        }

        Repeater {
            id: menuEntriesRepeater

            property bool iconColumnNeeded: {
                for (let i = 0; i < menuOpener.children.values.length; i++) {
                    if (menuOpener.children.values[i].icon.length > 0)
                        return true
                }
                return false
            }
            property bool specialInteractionColumnNeeded: {
                for (let i = 0; i < menuOpener.children.values.length; i++) {
                    if (menuOpener.children.values[i].buttonType !== QsMenuButtonType.None)
                        return true
                }
                return false
            }

            model: menuOpener.children

            delegate: SysTrayMenuEntry {
                required property QsMenuEntry modelData

                forceIconColumn: menuEntriesRepeater.iconColumnNeeded
                forceSpecialInteractionColumn:
                    menuEntriesRepeater.specialInteractionColumnNeeded
                menuEntry: modelData
                buttonRadius: Math.max(0,
                    Appearance.rounding.large - menuContent.padding)

                onDismiss: root.close()
                onOpenSubmenu: handle => {
                    stackView.push(subMenuComponent, {
                        handle: handle,
                        isSubMenu: true
                    })
                }
            }
        }
    }

    Component {
        id: externalSubMenuComponent
        SubMenu {
            handle: root.trayItemMenuHandle
        }
    }

    Component {
        id: customPopupComponent
        Item {
            implicitWidth: Math.max(200, customLoader.item?.implicitWidth ?? 360)
            implicitHeight: Math.max(80, customLoader.item?.implicitHeight ?? 200)
            readonly property bool childEditorFocused: Boolean(customLoader.item?.editorFocused ?? false)
            onChildEditorFocusedChanged: root.customPopupEditorFocused = childEditorFocused
            Component.onCompleted: root.customPopupEditorFocused = childEditorFocused
            Component.onDestruction: root.customPopupEditorFocused = false
            Loader {
                id: customLoader
                anchors.fill: parent
                source: root.customPopupUrl
                asynchronous: false
            }
            Connections {
                target: customLoader.item
                ignoreUnknownSignals: true
                function onRequestClose(): void { root.close() }
            }
        }
    }

    Component {
        id: internalMenuComponent
        ColumnLayout {
            id: internalMenuCol
            spacing: 0

            Repeater {
                model: root.internalMenuItems ?? []
                delegate: Loader {
                    required property var modelData
                    Layout.fillWidth: true
                    sourceComponent: Boolean(modelData?.isSeparator) ? internalSepComp : internalEntryComp

                    Component {
                        id: internalSepComp
                        Rectangle {
                            height: 1
                            color: Appearance.colors.colOutlineVariant
                            Layout.fillWidth: true
                            Layout.topMargin: 3
                            Layout.bottomMargin: 3
                        }
                    }

                    Component {
                        id: internalEntryComp
                        RippleButton {
                            id: entryBtn
                            readonly property var entry: modelData
                            buttonRadius: Math.max(0, Appearance.rounding.large - menuContent.padding)
                            colBackground: "transparent"
                            colBackgroundHover: Boolean(entry?.destructive)
                                ? ColorUtils.transparentize(Appearance.colors.colError, 0.82)
                                : ColorUtils.transparentize(Appearance.colors.colPrimary, 0.85)
                            colRipple: Boolean(entry?.destructive)
                                ? ColorUtils.transparentize(Appearance.colors.colError, 0.65)
                                : ColorUtils.transparentize(Appearance.colors.colPrimary, 0.7)
                            horizontalPadding: 10
                            implicitWidth: Math.max(168, entryRow.implicitWidth + horizontalPadding * 2)
                            implicitHeight: 32
                            Layout.fillWidth: true
                            Accessible.name: String(entry?.label ?? "")
                            Accessible.focusable: true

                            function runEntry(): void {
                                const fn = typeof entry?.action === "function" ? entry.action : null
                                if (typeof root !== "undefined" && root && typeof root.close === "function")
                                    root.close()
                                if (fn)
                                    fn()
                            }

                            releaseAction: () => entryBtn.runEntry()
                            Keys.onPressed: event => {
                                if (event.isAutoRepeat) return
                                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                    entryBtn.runEntry()
                                    event.accepted = true
                                }
                            }

                            contentItem: RowLayout {
                                id: entryRow
                                anchors {
                                    verticalCenter: parent.verticalCenter
                                    left: parent.left
                                    right: parent.right
                                    leftMargin: entryBtn.horizontalPadding
                                    rightMargin: entryBtn.horizontalPadding
                                }
                                spacing: 8

                                MaterialSymbol {
                                    text: String(entryBtn.entry?.icon ?? "circle")
                                    iconSize: 16
                                    color: Boolean(entryBtn.entry?.destructive)
                                        ? Appearance.colors.colError
                                        : (Boolean(entryBtn.entry?.checked)
                                            ? Appearance.colors.colPrimary
                                            : Appearance.colors.colOnLayer1)
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: String(entryBtn.entry?.label ?? "")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Boolean(entryBtn.entry?.checked) ? Font.DemiBold : Font.Normal
                                    color: Boolean(entryBtn.entry?.destructive)
                                        ? Appearance.colors.colError
                                        : Appearance.colors.colOnLayer1
                                }

                                MaterialSymbol {
                                    visible: Boolean(entryBtn.entry?.checked)
                                    text: "check"
                                    iconSize: 15
                                    color: Appearance.colors.colPrimary
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: subMenuComponent
        SubMenu {}
    }
}
