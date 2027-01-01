pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import Quickshell

StyledListView { // Scrollable window
    id: root
    // Compatibility flag for transient toast callers. New surfaces can choose
    // history/transient data independently from popup/embedded presentation.
    property bool popup: false
    property string dataMode: popup ? "transient" : "history"
    property bool popupPresentation: popup
    property bool animatePopupEntrance: true
    // Optional presentation-only closing snapshot. Normal popup, history and
    // Standalone callers leave both null and continue using live Notifications.
    property var transientAppNamesOverride: null
    property var transientGroupsOverride: null
    // History surfaces may prefer full notification content. Overflow belongs
    // to the ListView, so cards are not collapsed merely because they share a
    // group; the user can still collapse a group explicitly.
    property bool preferExpanded: false
    property bool hoverExpand: false
    property bool modernCards: false
    property bool compactCards: false
    property bool compactActions: false
    // History-only filter; popups are never filtered.
    property string filterQuery: ""
    property bool clearingAll: false
    property int _clearBaseIndex: 0
    property var _pendingClearIds: []
    signal externalLinkOpened()
    signal notificationActionInvoked()

    function _collectSnapshotClearIds(): var {
        const ids = []
        const src = Notifications.list ?? []
        for (let i = 0; i < src.length; ++i) {
            const nid = src[i]?.notificationId
            if (Number.isInteger(nid) && nid >= 0 && !ids.includes(nid))
                ids.push(nid)
        }
        return ids
    }

    function _commitPendingClear(): void {
        const snapIds = Array.isArray(root._pendingClearIds) ? root._pendingClearIds.slice() : []
        root._pendingClearIds = []
        if (snapIds.length === 0) {
            root.clearingAll = false
            return
        }
        const snapSet = new Set(snapIds)
        const current = Notifications.list ?? []
        const hasNewer = current.some(notif => {
            const nid = notif?.notificationId
            return Number.isInteger(nid) && !snapSet.has(nid)
        })
        if (!hasNewer) {
            Notifications.discardAllNotifications()
        } else {
            for (let i = 0; i < snapIds.length; ++i) {
                const nid = snapIds[i]
                if ((Notifications.list ?? []).some(notif => notif?.notificationId === nid))
                    Notifications.discardNotification(nid)
            }
        }
        root.clearingAll = false
    }

    function clearAllWithAnimation(): void {
        if (root.clearingAll)
            return
        const ids = root._collectSnapshotClearIds()
        if (ids.length === 0 || !Appearance.animationsEnabled || root.count === 0) {
            Notifications.discardAllNotifications()
            return
        }
        root._pendingClearIds = ids
        const topIdx = Math.max(0, root.indexAt(Math.max(1, root.width * 0.5), root.contentY + 4))
        root._clearBaseIndex = topIdx
        root.clearingAll = true
        const visibleSpan = Math.min(Math.max(0, root.count - 1 - topIdx), 6)
        clearAllCommitTimer.interval = visibleSpan * 32 + 230
        clearAllCommitTimer.restart()
    }

    Component.onDestruction: {
        if (root.clearingAll) {
            clearAllCommitTimer.stop()
            root._commitPendingClear()
        }
    }

    Timer {
        id: clearAllCommitTimer
        interval: 230
        repeat: false
        onTriggered: root._commitPendingClear()
    }

    spacing: modernCards ? (compactCards ? 6 : 8) : 3

    // Sidebar: full transitions with pop-in; Popup: lightweight entrance only
    popin: !popupPresentation
    animateAppearance: !popupPresentation

    // Popup entrance: opacity fade + horizontal slide (no height change to avoid Wayland stair-stepping)
    add: Transition {
        enabled: (root.popupPresentation && root.animatePopupEntrance) || root.animateAppearance
        NumberAnimation {
            property: "opacity"
            from: 0; to: 1
            duration: root.popupPresentation ? Appearance.animation.elementMoveFast.duration : Appearance.animation.elementMove.duration
            easing.type: root.popupPresentation ? Appearance.animation.elementMoveFast.type : Appearance.animation.elementMove.type
            easing.bezierCurve: root.popupPresentation ? Appearance.animation.elementMoveFast.bezierCurve : Appearance.animation.elementMove.bezierCurve
        }
        NumberAnimation {
            property: root.popupPresentation ? "x" : "scale"
            from: root.popupPresentation ? 24 : 0; to: root.popupPresentation ? 0 : 1
            duration: root.popupPresentation ? Appearance.animation.elementMoveFast.duration : Appearance.animation.elementMove.duration
            easing.type: root.popupPresentation ? Appearance.animation.elementMoveFast.type : Appearance.animation.elementMove.type
            easing.bezierCurve: root.popupPresentation ? Appearance.animation.elementMoveFast.bezierCurve : Appearance.animation.elementMove.bezierCurve
        }
    }

    // Custom removeDisplaced for popup mode: smooth gap-filling when a group is dismissed.
    // Uses elementMoveFast for snappy feel without Wayland stair-stepping.
    removeDisplaced: Transition {
        enabled: root.popupPresentation
        NumberAnimation {
            property: "y"
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
        NumberAnimation {
            property: "opacity"
            to: 1
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    model: ScriptModel {
        values: root.dataMode === "transient"
            ? (root.transientAppNamesOverride ?? Notifications.popupAppNameList)
            : Notifications.appNamesMatching(root.filterQuery)
    }
    delegate: NotificationGroup {
        required property int index
        required property var modelData
        popup: root.popupPresentation
        expandedByDefault: root.preferExpanded
        hoverExpand: root.hoverExpand
        animateHeight: root.dataMode === "history"
        modernLayout: root.modernCards
        compactLayout: root.compactCards
        compactActions: root.compactActions
        clearingAll: root.clearingAll
        clearAllDelayMs: Math.min(Math.max(0, index - root._clearBaseIndex), 6) * 32
        anchors.left: parent?.left
        anchors.right: parent?.right
        notificationGroup: root.dataMode === "transient"
            ? (root.transientGroupsOverride ?? Notifications.popupGroupsByAppName)[modelData]
            : Notifications.groupsByAppName[modelData]
        onExternalLinkOpened: root.externalLinkOpened()
        onNotificationActionInvoked: root.notificationActionInvoked()
    }
}
