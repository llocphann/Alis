import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Services.Notifications

Item { // Notification item area
    id: root
    property var notificationObject
    property bool expanded: false
    property bool popup: false
    property bool animateHeight: !popup
    property bool modernLayout: false
    property bool compactActions: false
    property bool compactUnexpanded: false
    property bool inlineHeaderControls: false
    signal externalLinkOpened()
    signal notificationActionInvoked()
    property bool onlyNotification: false
    property real fontSize: Appearance.font.pixelSize.small
    property real padding: modernLayout
        ? ((onlyNotification || compactUnexpanded) ? 0 : (compactActions ? 7 : 9))
        : (onlyNotification ? 0 : 8)
    property real summaryElideRatio: 0.85

    readonly property color _tonalBase: Appearance.colors.colLayer1Base
    readonly property real _tonalDir: _tonalBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _itemSurface: ColorUtils.tonalStep(_tonalBase, _tonalDir * 0.044, 1.07)
    readonly property color _itemSurfaceHover: ColorUtils.tonalStep(_tonalBase, _tonalDir * 0.064, 1.08)

    // Animation tokens — use fast timing for dismiss in all modes
    readonly property QtObject _contentAnim: Appearance.animation.elementMoveFast

    property real dragConfirmThreshold: 70 // Drag to discard notification
    property real dismissOvershoot: 58 // Account for gaps and bouncy animations (was notificationIcon.implicitWidth + 20)
    property var qmlParent: root?.parent?.parent // There's something between this and the parent ListView
    property var parentDragIndex: qmlParent?.dragIndex ?? -1
    property var parentDragDistance: qmlParent?.dragDistance ?? 0
    property var dragIndexDiff: Math.abs(parentDragIndex - index)
    property real xOffset: dragIndexDiff == 0 ? parentDragDistance : 0

    readonly property bool notificationCritical: {
        const value = root.notificationObject?.urgency
        if (value === undefined || value === null)
            return false
        return value === NotificationUrgency.Critical
            || String(value).toLowerCase() === "critical"
    }

    readonly property string notificationSummaryText: String(root.notificationObject?.summary ?? "")
    readonly property bool hasNotificationActions: (root.notificationObject?.actions?.length ?? 0) > 0
    readonly property string processedNotificationBodyText: {
        if (!root.notificationObject) return ""
        const body = String(root.notificationObject.body ?? "")
        const source = String(root.notificationObject.appName
            ?? root.notificationObject.summary ?? "")
        return String(NotificationUtils.processNotificationBody(body, source) ?? "")
            .replace(/\n/g, "<br/>")
    }
    readonly property string compactPreviewText: {
        if (!root.notificationObject) return ""
        return NotificationUtils.compactNotificationPreview(
            root.notificationObject.body ?? "",
            root.notificationSummaryText,
            root.notificationObject.appName ?? ""
        )
    }

    implicitHeight: background.implicitHeight

    function destroyWithAnimation(left = false) {
        // An updating ListView may recycle this delegate before its exit
        // animation completes. Preserve the swiped ID, not modelData's
        // mutable QML wrapper reference.
        if (destroyAnimation.running) return
        const id = root.notificationObject?.notificationId
        if (!Number.isInteger(id) || id < 0) return
        destroyAnimation.dismissId = id
        background.anchors.leftMargin = root.xOffset; // Break binding, capture current position
        background.implicitHeight = background.implicitHeight; // Freeze height so it doesn't resize during dismiss
        root.implicitHeight = root.implicitHeight; // Freeze delegate height in ListView
        root.qmlParent.resetDrag()
        destroyAnimation.left = left;
        destroyAnimation.running = true;
    }

    TextMetrics {
        id: summaryTextMetrics
        font.pixelSize: root.fontSize
        text: root.notificationSummaryText
    }

    SequentialAnimation { // Drag finish animation
        id: destroyAnimation
        property bool left: true
        property int dismissId: -1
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
            const id = destroyAnimation.dismissId
            destroyAnimation.dismissId = -1
            if (id >= 0 && Notifications.list.some(notif => notif?.notificationId === id))
                Notifications.discardNotification(id)
        }
    }

    DragManager { // Drag manager
        id: dragManager
        anchors.fill: root
        anchors.leftMargin: root.expanded ? -root.dismissOvershoot : 0
        interactive: expanded
        automaticallyReset: false
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton

        onClicked: (mouse) => {
            if (mouse.button === Qt.MiddleButton) {
                root.destroyWithAnimation();
            } else if (mouse.button === Qt.LeftButton) {
                const nid = root.notificationObject?.notificationId
                if (Number.isInteger(nid) && nid >= 0 && typeof Notifications.focusOrActivateNotification === "function") {
                    Notifications.focusOrActivateNotification(nid)
                    root.notificationActionInvoked()
                }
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

    // Note: App icon for expanded notifications with images is now handled by NotificationAppIcon
    // within the image itself (small corner icon) - no separate icon needed here to avoid duplication

    Rectangle { // Background of notification item
        id: background
        width: parent.width
        anchors.left: parent.left
        radius: root.modernLayout
            ? (root.onlyNotification ? 0 : Appearance.rounding.small)
            : Appearance.rounding.small
        anchors.leftMargin: root.xOffset

        Behavior on radius {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
        }

        Behavior on anchors.leftMargin {
            enabled: !dragManager.dragging && Appearance.animationsEnabled
            NumberAnimation {
                duration: root._contentAnim.duration
                easing.type: root._contentAnim.type
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }

        color: root.modernLayout
            ? ((root.onlyNotification || root.compactUnexpanded)
                ? "transparent"
                : (root.notificationCritical
                    ? ColorUtils.mix(
                        Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer,
                        root._itemSurface, 0.30)
                    : (itemHover.hovered ? root._itemSurfaceHover : root._itemSurface)))
            : ((expanded && !onlyNotification)
                ? (root.notificationCritical
                    ? ColorUtils.mix(Appearance.colors.colSecondaryContainer,
                        Appearance.colors.colLayer2, 0.35)
                    : Appearance.colors.colLayer3)
                : "transparent")
        border.width: 0
        border.color: Appearance.colors.colLayer0Border

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
        Behavior on border.width {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
        Behavior on border.color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        HoverHandler { id: itemHover }

        implicitHeight: (expanded || root.modernLayout)
            ? (contentColumn.implicitHeight + root.padding * 2)
            : summaryRow.implicitHeight
        Behavior on implicitHeight {
            // Scrollable / fixed window: smooth transition; Transient Wayland banner: instant
            enabled: root.animateHeight && Appearance.animationsEnabled
            NumberAnimation {
                duration: root._contentAnim.duration / 2
                easing.type: root._contentAnim.type
                easing.bezierCurve: root._contentAnim.bezierCurve
            }
        }

        ColumnLayout { // Content column
            id: contentColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: (root.modernLayout || expanded) ? root.padding : 0
            spacing: root.modernLayout ? (root.expanded ? 5 : 2) : 3

            Behavior on anchors.margins {
                // Scrollable / fixed window: smooth margin transition; Transient banner: instant
                enabled: root.animateHeight && Appearance.animationsEnabled
                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }

            RowLayout { // Summary row
                id: summaryRow
                visible: (!root.onlyNotification || !root.expanded)
                    && !(root.onlyNotification && root.modernLayout && !root.expanded
                        && (root.compactUnexpanded
                            ? root.compactPreviewText.length === 0
                            : root.processedNotificationBodyText.trim().length === 0))
                Layout.fillWidth: true
                spacing: root.compactUnexpanded ? 5 : 6
                implicitHeight: Math.max(summaryText.implicitHeight, bodyPreviewText.implicitHeight, itemInlineControls.visible ? itemInlineControls.implicitHeight : 0)
                StyledText {
                    id: summaryText
                    objectName: "notificationItemSummaryText"
                    Layout.fillWidth: root.expanded
                        || (root.compactUnexpanded && root.compactPreviewText.length === 0)
                        || (!root.compactUnexpanded && summaryTextMetrics.width >= contentColumn.width * root.summaryElideRatio)
                    Layout.maximumWidth: (root.compactUnexpanded && !root.onlyNotification && root.compactPreviewText.length > 0)
                        ? Math.max(96, Math.round(contentColumn.width * 0.48))
                        : Number.POSITIVE_INFINITY
                    Layout.minimumWidth: 0
                    visible: !root.onlyNotification
                    font.pixelSize: root.compactUnexpanded ? Appearance.font.pixelSize.smaller : root.fontSize
                    font.weight: root.modernLayout && (root.expanded || root.compactUnexpanded) ? Font.DemiBold : Font.Normal
                    color: Appearance.colors.colOnLayer3
                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                    elide: Text.ElideRight
                    text: root.notificationSummaryText
                }
                StyledText {
                    id: compactPreviewSep
                    visible: root.compactUnexpanded && !root.onlyNotification
                        && root.notificationSummaryText.length > 0
                        && root.compactPreviewText.length > 0
                    text: "·"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    opacity: 0.72
                }
                StyledText {
                    id: bodyPreviewText
                    objectName: "notificationItemBodyPreview"
                    opacity: !root.expanded ? (root.modernLayout ? 0.78 : 1) : 0
                    visible: opacity > 0 && (root.compactUnexpanded
                        ? root.compactPreviewText.length > 0
                        : root.processedNotificationBodyText.trim().length > 0)
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                    font.pixelSize: (root.modernLayout && (root.onlyNotification || root.compactUnexpanded))
                        ? Appearance.font.pixelSize.smaller : root.fontSize
                    color: root.modernLayout
                        ? Appearance.colors.colOnLayer3
                        : Appearance.colors.colSubtext
                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                    elide: Text.ElideRight
                    wrapMode: Text.Wrap // Needed for proper eliding????
                    maximumLineCount: 1
                    textFormat: Text.PlainText
                    text: root.compactPreviewText
                }

                // Inline per-item Copy + Dismiss buttons for multi-notification groups
                RowLayout {
                    id: itemInlineControls
                    visible: root.inlineHeaderControls && root.expanded && !root.onlyNotification
                        && (itemHover.hovered || !root.popup)
                    spacing: 4

                    RippleButton {
                        implicitWidth: 22
                        implicitHeight: 22
                        buttonRadius: 11
                        colBackground: Appearance.colors.colLayer4
                        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                        colRipple: Appearance.colors.colSecondaryContainerActive
                        onClicked: {
                            const copyText = String(notificationObject?.body ?? "").length > 0
                                ? String(notificationObject?.body ?? "")
                                : String(notificationObject?.summary ?? "")
                            Quickshell.execDetached([Quickshell.shellPath("scripts/native-dispatch"), "clipboard", "copy", "--", copyText])
                            inlineCopyIcon.text = "check"
                            inlineCopyResetTimer.restart()
                        }
                        Timer {
                            id: inlineCopyResetTimer
                            interval: 1500
                            repeat: false
                            onTriggered: inlineCopyIcon.text = "content_copy"
                        }
                        contentItem: Item {
                            MaterialSymbol {
                                id: inlineCopyIcon
                                anchors.centerIn: parent
                                iconSize: 13
                                color: Appearance.colors.colOnLayer3
                                text: "content_copy"
                            }
                        }
                        StyledToolTip { text: Translation.tr("Copy") }
                    }

                    RippleButton {
                        id: inlineDismissBtn
                        implicitWidth: 22
                        implicitHeight: 22
                        buttonRadius: 11
                        colBackground: Appearance.colors.colLayer4
                        colBackgroundHover: Appearance.colors.colErrorContainer
                            ?? Appearance.colors.colSecondaryContainerHover
                        colRipple: Appearance.colors.colErrorContainerActive
                            ?? Appearance.colors.colSecondaryContainerActive
                        onClicked: root.destroyWithAnimation()
                        contentItem: Item {
                            MaterialSymbol {
                                anchors.centerIn: parent
                                iconSize: 13
                                color: inlineDismissBtn.hovered
                                    ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnLayer3)
                                    : Appearance.colors.colOnLayer3
                                text: "close"
                            }
                        }
                        StyledToolTip { text: Translation.tr("Dismiss") }
                    }
                }
            }

            ColumnLayout { // Expanded content
                id: expandedContentColumn
                Layout.fillWidth: true
                spacing: 6
                opacity: root.expanded ? 1 : 0
                visible: root.expanded

                StyledText { // Notification body (expanded)
                    id: notificationBodyText
                    visible: root.processedNotificationBodyText.trim().length > 0
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                    Layout.fillWidth: true
                    font.pixelSize: root.fontSize
                    color: root.modernLayout
                        ? Appearance.colors.colOnLayer3
                        : Appearance.colors.colSubtext
                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                    wrapMode: Text.Wrap
                    elide: Text.ElideRight
                    lineHeight: 1.28
                    maximumLineCount: root.popup ? 6 : 14
                    textFormat: Text.RichText
                    text: root.notificationObject
                        ? `<style>img{max-width:100%;} code{font-family:monospace;}</style>${root.processedNotificationBodyText}`
                        : ""

                    onLinkActivated: (link) => {
                        Qt.openUrlExternally(link)
                        root.externalLinkOpened()
                    }

                    PointingHandLinkHover {}
                }

                Item {
                    visible: !root.inlineHeaderControls || root.hasNotificationActions
                    Layout.fillWidth: true
                    implicitWidth: actionsFlickable.implicitWidth
                    implicitHeight: visible ? actionsFlickable.implicitHeight : 0

                    layer.enabled: !root.modernLayout
                    layer.effect: OpacityMask {
                        maskSource: Rectangle {
                            width: actionsFlickable.width
                            height: actionsFlickable.height
                            radius: Appearance.rounding.small
                        }
                    }

                    ScrollEdgeFade {
                        target: actionsFlickable
                        vertical: false
                    }

                    StyledFlickable { // Notification actions
                        id: actionsFlickable
                        anchors.fill: parent
                        implicitHeight: actionRowLayout.implicitHeight
                        contentWidth: Math.max(width, actionRowLayout.implicitWidth)

                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                        Behavior on height {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                        Behavior on implicitHeight {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }

                        RowLayout {
                            id: actionRowLayout
                            width: Math.max(actionsFlickable.width, implicitWidth)
                            Layout.alignment: Qt.AlignBottom
                            spacing: root.modernLayout ? 6 : 4

                            Item {
                                visible: root.modernLayout
                                Layout.fillWidth: true
                                implicitWidth: 1
                            }

                            NotificationActionButton {
                                visible: !root.inlineHeaderControls
                                Layout.fillWidth: !root.modernLayout
                                pillStyle: root.modernLayout
                                buttonText: Translation.tr("Close")
                                urgency: root.notificationObject?.urgency ?? NotificationUrgency.Normal
                                implicitWidth: root.modernLayout
                                    ? (root.compactActions ? 28 : 34)
                                    : (!root.hasNotificationActions
                                        ? (Math.max(0, actionsFlickable.width - actionRowLayout.spacing) / 2)
                                        : ((contentItem?.implicitWidth ?? 0)
                                            + (leftPadding ?? 0) + (rightPadding ?? 0)))

                                implicitHeight: root.modernLayout
                                    && root.compactActions ? 28 : 34

                                onClicked: {
                                    root.destroyWithAnimation()
                                }

                                contentItem: MaterialSymbol {
                                    iconSize: root.compactActions
                                        ? 15 : Appearance.font.pixelSize.larger
                                    horizontalAlignment: Text.AlignHCenter
                                    color: root.notificationCritical
                                        ? Appearance.colors.colOnSecondaryContainer
                                        : Appearance.colors.colOnLayer3
                                    text: "close"
                                }

                                StyledToolTip { text: Translation.tr("Dismiss") }
                            }

                            Repeater {
                                id: actionRepeater
                                model: notificationObject?.actions ?? []
                                NotificationActionButton {
                                    required property var modelData
                                    Layout.fillWidth: !root.modernLayout
                                    pillStyle: root.modernLayout
                                    implicitHeight: root.modernLayout
                                        && root.compactActions ? 28 : 34
                                    buttonText: String(modelData?.text ?? "")
                                    urgency: root.notificationObject?.urgency ?? NotificationUrgency.Normal
                                    onClicked: {
                                        Notifications.attemptInvokeAction(
                                            notificationObject.notificationId,
                                            modelData.identifier)
                                        root.notificationActionInvoked()
                                    }
                                }
                            }

                            NotificationActionButton {
                                visible: !root.inlineHeaderControls
                                Layout.fillWidth: !root.modernLayout
                                pillStyle: root.modernLayout
                                buttonText: Translation.tr("Copy notification")
                                urgency: root.notificationObject?.urgency ?? NotificationUrgency.Normal
                                implicitWidth: root.modernLayout
                                    ? (root.compactActions ? 28 : 34)
                                    : (!root.hasNotificationActions
                                        ? (Math.max(0, actionsFlickable.width - actionRowLayout.spacing) / 2)
                                        : ((contentItem?.implicitWidth ?? 0)
                                            + (leftPadding ?? 0) + (rightPadding ?? 0)))
                                implicitHeight: root.modernLayout
                                    && root.compactActions ? 28 : 34

                                onClicked: {
                                    Quickshell.execDetached([Quickshell.shellPath("scripts/native-dispatch"), "clipboard", "copy", "--", notificationObject?.body ?? ""])
                                    copyIcon.text = "inventory"
                                    copyIconTimer.restart()
                                }

                                Timer {
                                    id: copyIconTimer
                                    interval: 1500
                                    repeat: false
                                    onTriggered: {
                                        copyIcon.text = "content_copy"
                                    }
                                }

                                contentItem: MaterialSymbol {
                                    id: copyIcon
                                    iconSize: root.compactActions
                                        ? 15 : Appearance.font.pixelSize.larger
                                    horizontalAlignment: Text.AlignHCenter
                                    color: root.notificationCritical
                                        ? Appearance.colors.colOnSecondaryContainer
                                        : Appearance.colors.colOnLayer3
                                    text: "content_copy"
                                }

                                StyledToolTip { text: Translation.tr("Copy") }
                            }

                        }
                    }
                }
            }
        }
    }
}
