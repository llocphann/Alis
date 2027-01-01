import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Notifications

/**
 * A group of notifications from the same app.
 * Similar to Android's notifications.
 *
 * Popup vs Sidebar behavior:
 * - Sidebar: Smooth height animations for expand/collapse (panel doesn't resize)
 * - Popup: Instant height changes to avoid Wayland window resize stair-stepping,
 *   with fast opacity/displacement transitions for polish
 */
MouseArea { // Notification group area
    id: root
    property var notificationGroup
    property var notifications: notificationGroup?.notifications ?? []
    property int notificationCount: notifications.length
    property bool multipleNotifications: notificationCount > 1
    property bool expandedByDefault: false
    property bool hoverExpand: false
    property bool animateHeight: !popup
    property bool modernLayout: false
    property bool compactLayout: false
    property bool compactActions: false
    property bool expanded: expandedByDefault
    property bool popup: false
    property bool clearingAll: false
    property int clearAllDelayMs: 0
    property bool _hoverExpanded: false
    readonly property bool cardHovered: root.containsMouse || dragManager.containsMouse || cardHoverHandler.hovered
    readonly property bool detailsShown: root.expanded || (root.hoverExpand && root._hoverExpanded)
    readonly property bool headerActionsVisible: root.modernLayout && !root.clearingAll
        && (root.cardHovered || root.detailsShown)
    readonly property color _tonalBase: Appearance.colors.colLayer1Base
    readonly property real _tonalDir: _tonalBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _cardSurface: ColorUtils.tonalStep(_tonalBase, _tonalDir * 0.022, 1.04)
    readonly property color _cardSurfaceHover: ColorUtils.tonalStep(_tonalBase, _tonalDir * 0.044, 1.07)
    signal externalLinkOpened()
    signal notificationActionInvoked()
    property real padding: modernLayout
        ? (compactLayout ? 10 : 12) : 10
    property bool _expandAnimating: false
    implicitHeight: background.implicitHeight

    property real dragConfirmThreshold: 40 // Drag to discard notification
    property real dismissOvershoot: 20 // Account for gaps and bouncy animations
    property var qmlParent: root?.parent?.parent // There's something between this and the parent ListView
    property var parentDragIndex: qmlParent?.dragIndex
    property var parentDragDistance: qmlParent?.dragDistance
    property var dragIndexDiff: Math.abs(parentDragIndex - index)
    property real xOffset: dragIndexDiff == 0 ? parentDragDistance : 0

    // Animation tokens — use fast timing for dismiss in all modes
    readonly property QtObject _contentAnim: Appearance.animation.elementMoveFast

    function _triggerHeightAnim(): void {
        if (root.animateHeight && Appearance.animationsEnabled) {
            root._expandAnimating = true
            _expandAnimateEndTimer.restart()
        }
    }

    onDetailsShownChanged: root._triggerHeightAnim()
    onHoverExpandChanged: {
        if (!root.hoverExpand) {
            hoverEnterTimer.stop()
            hoverExitTimer.stop()
            root._hoverExpanded = false
        }
    }
    onCardHoveredChanged: {
        if (!root.hoverExpand)
            return
        if (root.cardHovered && !root.clearingAll) {
            hoverExitTimer.stop()
            if (!root._hoverExpanded)
                hoverEnterTimer.restart()
        } else {
            hoverEnterTimer.stop()
            if (root._hoverExpanded)
                hoverExitTimer.restart()
        }
    }
    onClearingAllChanged: {
        if (root.clearingAll) {
            hoverEnterTimer.stop()
            hoverExitTimer.stop()
            root._hoverExpanded = false
            if (Appearance.animationsEnabled) {
                clearSweepTranslate.x = 0
                background.opacity = 1
                background.scale = 1
                clearAllAnimation.restart()
            }
        } else {
            clearAllAnimation.stop()
            clearSweepTranslate.x = 0
            background.opacity = 1
            background.scale = 1
        }
    }
    onNotificationGroupChanged: {
        if (!root.clearingAll) {
            clearAllAnimation.stop()
            clearSweepTranslate.x = 0
            background.opacity = 1
            background.scale = 1
        }
    }

    function destroyWithAnimation(left = false) {
        // Freeze the *identities* at gesture time, not the live group model.
        // Otherwise a notification arriving during the slide could be
        // discarded in place of one the user actually swiped.
        if (destroyAnimation.running) return
        const ids = (root.notifications ?? [])
            .map(notif => notif?.notificationId)
            .filter(id => Number.isInteger(id) && id >= 0)
        if (ids.length === 0) return
        destroyAnimation.dismissIds = Array.from(new Set(ids))
        background.anchors.leftMargin = root.xOffset; // Break binding, capture current position
        background.implicitHeight = background.implicitHeight; // Freeze height during dismiss
        root.implicitHeight = root.implicitHeight; // Freeze delegate height in ListView
        root.qmlParent.resetDrag()
        destroyAnimation.left = left;
        destroyAnimation.running = true;
    }

    hoverEnabled: true
    HoverHandler { id: cardHoverHandler }
    NotificationTimeoutHold {
        notifications: root.notifications
        active: root.popup && root.cardHovered
    }
    Timer {
        id: hoverEnterTimer
        interval: 90
        repeat: false
        onTriggered: {
            if (root.hoverExpand && root.cardHovered && !root.clearingAll)
                root._hoverExpanded = true
        }
    }
    Timer {
        id: hoverExitTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!root.cardHovered)
                root._hoverExpanded = false
        }
    }
    SequentialAnimation {
        id: clearAllAnimation
        PauseAnimation { duration: Math.max(0, root.clearAllDelayMs) }
        ParallelAnimation {
            NumberAnimation {
                target: clearSweepTranslate
                property: "x"
                to: Math.max(240, root.width) + root.dismissOvershoot
                duration: 210
                easing.type: Easing.InCubic
            }
            NumberAnimation {
                target: background
                property: "opacity"
                to: 0
                duration: 190
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                target: background
                property: "scale"
                to: 0.96
                duration: 190
                easing.type: Easing.OutQuad
            }
        }
    }

    SequentialAnimation { // Drag finish animation
        id: destroyAnimation
        property bool left: true
        property var dismissIds: []
        running: false

        NumberAnimation {
            target: background.anchors
            property: "leftMargin"
            to: (root.width + root.dismissOvershoot) * (destroyAnimation.left ? -1 : 1)
            duration: Number(Appearance.animation?.elementMoveFast?.duration ?? 200)
            easing.type: Number(Appearance.animation?.elementMoveFast?.type ?? Easing.OutCubic)
            easing.bezierCurve: Appearance.animation?.elementMoveFast?.bezierCurve ?? [0.2, 0, 0, 1, 1, 1]
        }
        onFinished: () => {
            const ids = destroyAnimation.dismissIds
            destroyAnimation.dismissIds = []
            for (const id of ids) {
                // Only primitive numeric IDs cross the queued callback.
                // The original QML wrapper can be destroyed while waiting.
                Qt.callLater(() => {
                    if (Notifications.list.some(notif => notif?.notificationId === id))
                        Notifications.discardNotification(id)
                })
            }
        }
    }

    function toggleExpanded() {
        // Sidebar / history popup: animate height smoothly
        // Transient Wayland banner: skip height animation to avoid stair-stepping
        root._triggerHeightAnim();
        root.expanded = !root.expanded;
    }

    Timer {
        id: _expandAnimateEndTimer
        interval: Appearance.calcEffectiveDuration(Appearance.animation.elementMoveFast.duration + 50)
        onTriggered: root._expandAnimating = false
    }

    DragManager { // Drag manager
        id: dragManager
        anchors.fill: parent
        interactive: !expanded
        automaticallyReset: false
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

        onPressed: (mouse) => {
            if (mouse.button === Qt.RightButton)
                root.toggleExpanded();
        }

        onClicked: (mouse) => {
            if (mouse.button === Qt.LeftButton && !dragging) {
                root.toggleExpanded();
            } else if (mouse.button === Qt.MiddleButton) {
                root.destroyWithAnimation();
            }
        }

        onDraggingChanged: () => {
            if (dragging) {
                root.qmlParent.dragIndex = root.index ?? root.parent.children.indexOf(root);
            }
        }

        onDragDiffXChanged: () => {
            root.qmlParent.dragDistance = dragDiffX;
        }

        onDragReleased: (diffX, diffY) => {
            if (Math.abs(diffX) > root.dragConfirmThreshold)
                root.destroyWithAnimation(diffX < 0);
            else
                dragManager.resetDrag();
        }
    }

    Rectangle { // Background of the notification
        id: background
        anchors.left: parent.left
        width: parent.width
        transform: Translate { id: clearSweepTranslate; x: 0 }

        color: root.modernLayout
            ? (root.notificationGroup?.hasCritical
                ? ColorUtils.mix(
                    Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer,
                    root.cardHovered ? root._cardSurfaceHover : root._cardSurface,
                    root.cardHovered ? 0.34 : 0.24)
                : (root.cardHovered ? root._cardSurfaceHover : root._cardSurface))
            : (root.popup
                ? ColorUtils.applyAlpha(Appearance.colors.colLayer2, 1 - Appearance.backgroundTransparency)
                : Appearance.colors.colLayer2)
        radius: root.modernLayout
            ? (root.compactLayout ? 14 : Appearance.rounding.normal)
            : Appearance.rounding.normal
        border.width: 0
        border.color: "transparent"

        // Preserve smooth Material surface transitions.
        Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }
        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
        Behavior on border.width { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
        Behavior on border.color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
        anchors.leftMargin: root.xOffset

        Behavior on anchors.leftMargin {
            enabled: !dragManager.dragging
            NumberAnimation {
                duration: root._contentAnim.duration
                easing.type: root._contentAnim.type
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }

        clip: true

        implicitHeight: root.detailsShown ?
            row.implicitHeight + padding * 2 :
            Math.min(root.modernLayout
                ? (root.compactLayout ? 68 : 78)
                : 80,
                row.implicitHeight + padding * 2)

        Behavior on implicitHeight {
            id: implicitHeightAnim
            // Animate height only for scrollable/fixed-window surfaces, not transient Wayland banners.
            enabled: root._expandAnimating && root.animateHeight && Appearance.animationsEnabled
            NumberAnimation {
                duration: root._contentAnim.duration
                easing.type: root._contentAnim.type
                easing.bezierCurve: root._contentAnim.bezierCurve
            }
        }

        // Subtle left accent pill for critical alerts (borderless tonal indicator)
        Rectangle {
            visible: root.modernLayout && Boolean(root.notificationGroup?.hasCritical)
            anchors.left: parent.left
            anchors.leftMargin: 3
            anchors.verticalCenter: parent.verticalCenter
            width: 3
            height: Math.max(16, parent.height - 18)
            radius: 1.5
            color: Appearance.colors.colError
        }

        RowLayout { // Left column for icon, right column for content
            id: row
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: root.padding
            spacing: root.modernLayout ? 0 : 10

            NotificationAppIcon { // Legacy leading icon
                visible: !root.modernLayout
                Layout.alignment: Qt.AlignTop
                Layout.fillWidth: false
                image: root?.multipleNotifications ? "" : notificationGroup?.notifications[0]?.image ?? ""
                appIcon: root.notificationGroup?.appIcon
                summary: root.notificationGroup?.notifications[root.notificationCount - 1]?.summary
                // Use pre-calculated hasCritical from service
                urgency: root.notificationGroup?.hasCritical ? NotificationUrgency.Critical : NotificationUrgency.Normal
            }

            ColumnLayout { // Content
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: root.modernLayout
                    ? (root.compactLayout
                        ? (root.detailsShown ? 6 : 3)
                        : (root.detailsShown ? 8 : 4))
                    : (expanded ? (root.multipleNotifications
                        ? (notificationGroup?.notifications[root.notificationCount - 1].image != "" ? 35 : 5)
                        : 0) : 0)

                Behavior on spacing {
                    // Scrollable/fixed surfaces: smooth spacing transition; Transient banner: instant
                    enabled: root.animateHeight && Appearance.animationsEnabled
                    animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }

                Item { // App name (or summary when there's only 1 notif), time & reworked actions
                    id: topRow
                    Layout.fillWidth: true
                    property real fontSize: Appearance.font.pixelSize.smaller
                    property bool showAppName: root.multipleNotifications
                    implicitHeight: Math.max(
                        topTextRow.implicitHeight,
                        headerControlsRow.implicitHeight,
                        modernHeaderIcon.visible ? modernHeaderIcon.implicitHeight : 0)

                    NotificationAppIcon {
                        id: modernHeaderIcon
                        visible: root.modernLayout
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        implicitSize: root.compactLayout ? 24 : 28
                        image: root.multipleNotifications ? ""
                            : notificationGroup?.notifications[0]?.image ?? ""
                        appIcon: root.notificationGroup?.appIcon
                        summary: root.notificationGroup
                            ?.notifications[root.notificationCount - 1]?.summary
                        urgency: root.notificationGroup?.hasCritical
                            ? NotificationUrgency.Critical : NotificationUrgency.Normal
                    }

                    RowLayout {
                        id: topTextRow
                        anchors.left: root.modernLayout
                            ? modernHeaderIcon.right : parent.left
                        anchors.leftMargin: root.modernLayout ? 8 : 0
                        anchors.right: headerControlsRow.left
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        StyledText {
                            id: appName
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: (topRow.showAppName ?
                                notificationGroup?.appName :
                                notificationGroup?.notifications[0]?.summary) || ""
                            font.pixelSize: topRow.showAppName ?
                                topRow.fontSize :
                                Appearance.font.pixelSize.small
                            font.weight: root.modernLayout ? Font.DemiBold : Font.Normal
                            color: root.modernLayout
                                ? Appearance.colors.colOnLayer2
                                : (topRow.showAppName
                                    ? Appearance.colors.colSubtext
                                    : Appearance.colors.colOnLayer2)
                        }
                        Rectangle {
                            visible: root.modernLayout && root.multipleNotifications
                            implicitWidth: Math.max(18, groupCountLabel.implicitWidth + 10)
                            implicitHeight: 18
                            radius: 9
                            color: root.notificationGroup?.hasCritical
                                ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                                : Appearance.colors.colSecondaryContainer
                            StyledText {
                                id: groupCountLabel
                                anchors.centerIn: parent
                                text: String(root.notificationCount)
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                font.family: Appearance.font.family.numbers
                                color: root.notificationGroup?.hasCritical
                                    ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                    : Appearance.colors.colOnSecondaryContainer
                            }
                        }
                        StyledText {
                            id: timeText
                            visible: !root.modernLayout || !root.headerActionsVisible
                            horizontalAlignment: Text.AlignLeft
                            text: NotificationUtils.getFriendlyNotifTimeString(notificationGroup?.time)
                            font.pixelSize: topRow.fontSize
                            color: Appearance.colors.colSubtext
                            Behavior on color {
                                enabled: Appearance.animationsEnabled
                                ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                        }
                    }

                    RowLayout {
                        id: headerControlsRow
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        // Modern single-notification quick Copy button (revealed on hover / details)
                        RippleButton {
                            id: singleCopyButton
                            visible: root.headerActionsVisible && !root.multipleNotifications
                            implicitWidth: 26
                            implicitHeight: 26
                            buttonRadius: 13
                            colBackground: Appearance.colors.colLayer3
                            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                            colRipple: Appearance.colors.colSecondaryContainerActive
                            onClicked: {
                                const first = root.notifications?.[0]
                                const copyText = String(first?.body ?? "").length > 0
                                    ? String(first?.body ?? "")
                                    : String(first?.summary ?? "")
                                Quickshell.execDetached([Quickshell.shellPath("scripts/native-dispatch"), "clipboard", "copy", "--", copyText])
                                singleCopyIcon.text = "check"
                                singleCopyResetTimer.restart()
                            }
                            Timer {
                                id: singleCopyResetTimer
                                interval: 1500
                                repeat: false
                                onTriggered: singleCopyIcon.text = "content_copy"
                            }
                            contentItem: Item {
                                MaterialSymbol {
                                    id: singleCopyIcon
                                    anchors.centerIn: parent
                                    text: "content_copy"
                                    iconSize: 14
                                    color: Appearance.colors.colOnLayer3
                                }
                            }
                            StyledToolTip { text: Translation.tr("Copy") }
                        }

                        // Modern group pin/expand toggle OR legacy expand button
                        NotificationGroupExpandButton {
                            id: expandButton
                            visible: !root.modernLayout || root.multipleNotifications
                            count: root.notificationCount
                            expanded: root.expanded
                            compactModern: root.modernLayout
                            fontSize: topRow.fontSize
                            onClicked: { root.toggleExpanded() }
                            altAction: () => { root.toggleExpanded() }
                        }

                        // Modern inline Dismiss / Dismiss group circular icon button
                        RippleButton {
                            id: groupDismissButton
                            objectName: "notificationGroupDismissButton"
                            visible: root.headerActionsVisible
                            implicitWidth: 26
                            implicitHeight: 26
                            buttonRadius: 13
                            colBackground: Appearance.colors.colLayer3
                            colBackgroundHover: Appearance.colors.colErrorContainer
                                ?? Appearance.colors.colSecondaryContainerHover
                            colRipple: Appearance.colors.colErrorContainerActive
                                ?? Appearance.colors.colSecondaryContainerActive
                            onClicked: root.destroyWithAnimation()
                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "close"
                                    iconSize: 15
                                    color: groupDismissButton.hovered
                                        ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnLayer3)
                                        : Appearance.colors.colOnLayer3
                                }
                            }
                            StyledToolTip {
                                text: root.multipleNotifications
                                    ? Translation.tr("Dismiss group")
                                    : Translation.tr("Dismiss")
                            }
                        }
                    }
                }

                StyledListView { // Notification body (expanded)
                    id: notificationsColumn
                    implicitHeight: contentHeight
                    Layout.fillWidth: true
                    spacing: root.modernLayout
                        ? (root.compactLayout ? 4 : 6)
                        : (expanded ? 5 : 3)
                    interactive: false

                    // Disable built-in transitions — we provide custom ones below
                    // to use faster timing for popup and standard for sidebar
                    animateAppearance: false
                    popin: false

                    Behavior on spacing {
                        enabled: root.animateHeight && Appearance.animationsEnabled
                        animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }

                    // Custom removeDisplaced: smooth gap-filling when a notification is dismissed.
                    // Uses fast timing so remaining items slide up promptly after dismiss animation.
                    removeDisplaced: Transition {
                        NumberAnimation {
                            property: "y"
                            duration: root._contentAnim.duration
                            easing.type: root._contentAnim.type
                            easing.bezierCurve: root._contentAnim.bezierCurve
                        }
                        NumberAnimation {
                            property: "opacity"
                            to: 1
                            duration: root._contentAnim.duration
                            easing.type: root._contentAnim.type
                            easing.bezierCurve: root._contentAnim.bezierCurve
                        }
                    }

                    model: ScriptModel {
                        // Preserve delegate identity when the transient host
                        // swaps live Qt wrappers for closing value snapshots.
                        // IDs are unique within a notification group; the card
                        // updates its data instead of being recreated mid-slide.
                        objectProp: "notificationId"
                        values: root.expanded ? root.notifications.slice().reverse() :
                            (root.detailsShown ? root.notifications.slice().reverse()
                                : root.notifications.slice().reverse().slice(0, root.modernLayout ? 1 : 2))
                    }
                    delegate: NotificationItem {
                        required property int index
                        required property var modelData
                        notificationObject: modelData
                        expanded: root.detailsShown
                        popup: root.popup
                        animateHeight: root.animateHeight
                        modernLayout: root.modernLayout
                        compactActions: root.compactActions
                        compactUnexpanded: root.modernLayout && !root.detailsShown
                        inlineHeaderControls: root.modernLayout
                        onlyNotification: (root.notificationCount === 1)
                        opacity: (!root.detailsShown && !root.modernLayout && index == 1 && root.notificationCount > 2) ? 0.55 : 1
                        visible: root.detailsShown || (root.modernLayout ? (index === 0) : (index < 2))
                        anchors.left: parent?.left
                        anchors.right: parent?.right
                        onExternalLinkOpened: root.externalLinkOpened()
                        onNotificationActionInvoked:
                            root.notificationActionInvoked()
                    }
                }

            }
        }
    }
}
