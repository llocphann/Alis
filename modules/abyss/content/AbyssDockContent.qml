pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.dock
import "../looks/AbyssWave.js" as Wave
import "../looks/AbyssGeometry.js" as Geometry

// Keep the existing app model, menus and launch behavior.
// Only the surrounding shell is supplied by the output's field.
Item {
    id: root
    property string outputName: ""
    property string edge: "bottom"
    property var participant: null
    property bool vertical: edge === "left" || edge === "right"
    property real contentRotation: 0
    property string modulePlacementId: ""
    property var moduleSettings: null
    property bool editing: false
    property var onCommitPinnedApps: null
    property var menuAnchorRoot: null
    readonly property bool showEmptyPlaceholder: root.editing && apps.dockItems.length === 0 && !apps.effectiveShowDashboardButton
    readonly property real desiredSpan: root.showEmptyPlaceholder
        ? 96
        : Math.max(40, (vertical ? content.implicitHeight : content.implicitWidth) + 24)
    readonly property bool requestDockShow: apps.requestDockShow
        || (GlobalStates.abyssPopupKind === "dockAppMenu"
            && GlobalStates.abyssPopupTargetOutput === root.outputName
            && (!GlobalStates.abyssDockMenuModuleId || !root.modulePlacementId
                || GlobalStates.abyssDockMenuModuleId === root.modulePlacementId))
    readonly property bool menuBlocked: Boolean(root.participant?.overlaySuppressed)
    readonly property var appContent: apps
    function openAppMenu(model, localX, localY, ownerId, fromHover = false): void {
        const rawAnchor = root.menuAnchorRoot ?? root.participant ?? root.QsWindow.window?.contentItem ?? null
        const anchor = (rawAnchor instanceof Item)
            ? rawAnchor
            : ((rawAnchor?.contentItem instanceof Item)
                ? rawAnchor.contentItem
                : (root.QsWindow.window?.contentItem instanceof Item ? root.QsWindow.window.contentItem : null))
        if (!(anchor instanceof Item) || root.menuBlocked)
            return
        const point = apps.mapToItem(anchor, localX, localY)
        GlobalStates.abyssDockMenuModel = model ?? []
        GlobalStates.abyssDockMenuOwnerId = String(ownerId ?? "")
        GlobalStates.abyssDockMenuModuleId = String(root.modulePlacementId ?? "")
        GlobalStates.abyssDockMenuTriggerHovered = Boolean(apps.buttonHovered || fromHover === true)
        GlobalStates.abyssPopupTargetOutput = root.outputName
        GlobalStates.abyssPopupEdge = root.edge
        GlobalStates.abyssPopupAlong = Geometry.horizontal(root.edge) ? point.x : point.y
        GlobalStates.abyssPopupTransient = (fromHover === true)
        GlobalStates.mediaControlsOpen = false
        GlobalStates.abyssPopupKind = "dockAppMenu"
    }
    function closeAppMenu(): void {
        if (GlobalStates.abyssPopupKind !== "dockAppMenu"
                || GlobalStates.abyssPopupTargetOutput !== root.outputName)
            return
        if (GlobalStates.abyssDockMenuModuleId.length > 0 && root.modulePlacementId.length > 0
                && GlobalStates.abyssDockMenuModuleId !== root.modulePlacementId)
            return
        GlobalStates.abyssDockMenuOwnerId = ""
        GlobalStates.abyssDockMenuModuleId = ""
        GlobalStates.abyssDockMenuTriggerHovered = false
        GlobalStates.abyssPopupKind = ""
        GlobalStates.abyssPopupTransient = false
    }
    function updateAppMenuHover(ownerId, hovered): void {
        if (GlobalStates.abyssPopupKind !== "dockAppMenu"
                || GlobalStates.abyssPopupTargetOutput !== root.outputName)
            return
        if (GlobalStates.abyssDockMenuModuleId.length > 0 && root.modulePlacementId.length > 0
                && GlobalStates.abyssDockMenuModuleId !== root.modulePlacementId)
            return
        GlobalStates.abyssDockMenuTriggerHovered = Boolean(hovered || apps.buttonHovered)
    }
    onEdgeChanged: root.closeAppMenu()
    onMenuBlockedChanged: if (root.menuBlocked) root.closeAppMenu()
    Component.onDestruction: root.closeAppMenu()
    function react(position, strength): void {
        if (!participant?.controller) return
        const point = root.mapToItem(participant, position.x, position.y)
        participant.controller.impulse(edge, vertical ? point.y : point.x, 50,
            strength * Wave.bodyStrength(Config.options?.abyss?.waves), 1, "module")
    }
    HoverHandler {
        onHoveredChanged: root.react(point.position, hovered ? .4 : -.15)
    }
    PointHandler {
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onActiveChanged: root.react(point.position, active ? 1 : -.3)
    }
    GridLayout {
        id: content
        anchors.centerIn: parent
        columns: root.vertical ? 1 : 2
        rowSpacing: 2; columnSpacing: 2
        DockApps {
            id: apps
            residentDelegates: true
            vertical: root.vertical
            contentRotation: root.contentRotation
            outputName: root.outputName
            modulePlacementId: root.modulePlacementId
            moduleSettings: root.moduleSettings
            onCommitPinnedApps: root.onCommitPinnedApps
            visible: !root.showEmptyPlaceholder
            abyssMenuPresenter: (model, x, y, ownerId, fromHover) =>
                root.openAppMenu(model, x, y, ownerId, fromHover)
            abyssMenuHoverPresenter: (ownerId, hovered) =>
                root.updateAppMenuHover(ownerId, hovered)
            abyssMenuClosePresenter: () =>
                root.closeAppMenu()
            onButtonHoveredChanged: {
                if (GlobalStates.abyssPopupKind === "dockAppMenu"
                        && GlobalStates.abyssPopupTargetOutput === root.outputName
                        && (!GlobalStates.abyssDockMenuModuleId || !root.modulePlacementId
                            || GlobalStates.abyssDockMenuModuleId === root.modulePlacementId))
                    GlobalStates.abyssDockMenuTriggerHovered = apps.buttonHovered
            }
            dockPosition: root.edge
            parentWindow: root.QsWindow.window
            Layout.preferredHeight: root.vertical ? implicitHeight : apps.effectiveSlotSize
            Layout.preferredWidth: root.vertical ? apps.effectiveSlotSize : implicitWidth
        }
        DockButton {
            visible: apps.effectiveShowDashboardButton
            vertical: root.vertical
            slotSize: apps.effectiveSlotSize
            contentRotation: root.contentRotation
            onClicked: {
                root.closeAppMenu()
                GlobalStates.toggleOverview(root.outputName)
            }
            contentItem: MaterialSymbol {
                anchors.centerIn: parent
                rotation: -root.contentRotation
                text: "apps"
                iconSize: Math.max(18, Math.round(apps.effectiveSlotSize * 0.5))
                color: Appearance.colors.colOnLayer0
            }
        }
    }
    RowLayout {
        anchors.centerIn: parent
        visible: root.showEmptyPlaceholder
        spacing: 6
        MaterialSymbol {
            rotation: -root.contentRotation
            text: "call_to_action"
            iconSize: 18
            color: Appearance.colors.colSubtext
        }
        StyledText {
            rotation: -root.contentRotation
            text: Translation.tr("Dock")
            font.pixelSize: Appearance.font.pixelSize.small
            color: Appearance.colors.colSubtext
        }
    }
}
