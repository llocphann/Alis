import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import Qt5Compat.GraphicalEffects

MouseArea {
    id: root
    required property var item
    property var trayParent: null  // Reference to SysTray for closing other menus
    // The overflow popup shares this component, but keeps its own native size.
    property real sizeScale: Appearance.sizes.barModuleScale
    property real contentRotation: 0
    property var monochromeOverride: undefined
    readonly property bool useMonochromeIcon: typeof root.monochromeOverride === "boolean"
        ? root.monochromeOverride
        : (Config.options?.bar?.tray?.monochromeIcons ?? false)
    property bool targetMenuOpen: false
    property bool keyboardMenuMode: false
    property bool openedByHover: false
    property bool forceListMenu: false
    property bool _openingOwnMenu: false

    readonly property string resolvedCustomPopupUrl: {
        if (!root.item || root.item.isInternalApp !== true)
            return ""
        if (typeof root.item.getCustomPopupUrl === "function")
            return String(root.item.getCustomPopupUrl() ?? "")
        return String(root.item.customPopupUrl ?? "")
    }

    signal menuOpened(qsWindow: var)
    signal menuClosed(qsWindow: var)

    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
    activeFocusOnTab: true
    implicitWidth: 18 * root.sizeScale
    implicitHeight: 18 * root.sizeScale

    Accessible.role: Accessible.Button
    Accessible.name: root.item?.tooltipTitle || root.item?.title || Translation.tr("System tray item")
    Accessible.focusable: true

    function activatePrimary(): void {
        if (root.item?.preferCustomPopupOnClick === true && root.resolvedCustomPopupUrl.length > 0) {
            if (menu.active && menu.item && menu.item.menuRequestedOpen)
                menu.item.close()
            else
                root.openContextMenu(false, false, false)
            return
        }
        if (!TrayService.smartToggle(root.item))
            root.item.activate()
    }

    function openContextMenu(fromKeyboard: bool, fromHover = false, forceList = false): void {
        if (!root.item.hasMenu)
            return
        const nextForceList = Boolean(forceList)
        const nextCustomUrl = nextForceList ? "" : root.resolvedCustomPopupUrl
        const modeChanged = menu.active && menu.item
            && (String(menu.item.customPopupUrl ?? "") !== nextCustomUrl)
        root._openingOwnMenu = true
        if (root.trayParent)
            root.trayParent.closeAllTrayMenus()
        root._openingOwnMenu = false
        root.keyboardMenuMode = fromKeyboard
        root.openedByHover = Boolean(fromHover) && !fromKeyboard
        root.forceListMenu = nextForceList
        if (modeChanged)
            menu.active = false
        menu.open()
    }

    Keys.onPressed: event => {
        if (event.isAutoRepeat)
            return
        if (event.key === Qt.Key_Return
                || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Space) {
            root.activatePrimary()
            event.accepted = true
            return
        }
        if (event.key === Qt.Key_Menu
                || (event.key === Qt.Key_F10
                    && (event.modifiers & Qt.ShiftModifier))) {
            root.openContextMenu(true)
            event.accepted = true
        }
    }

    onPressed: (event) => {
        switch (event.button) {
        case Qt.LeftButton: {
            // Smart toggle: click to show, click again to minimize
            // Falls back to normal activate() if not handled
            root.activatePrimary();
            break;
        }
        case Qt.MiddleButton:
            // Middle click: try secondary activate (useful for some apps)
            if (typeof item?.secondaryActivate === "function")
                item.secondaryActivate();
            break;
        case Qt.RightButton:
            root.openContextMenu(false, false, true);
            break;
        }
        event.accepted = true;
    }
    onEntered: {
        if (Config.options?.panelFamily === "abyss") { hoverMenu.restart();return }
        if (!item) return;
        const tooltipTitle = item.tooltipTitle ?? "";
        const title = item.title ?? "";
        const tooltipDescription = (typeof item.getTooltipDescription === "function")
            ? String(item.getTooltipDescription() ?? "")
            : (item.tooltipDescription ?? "");
        
        tooltip.text = tooltipTitle.length > 0 ? tooltipTitle
                : (title.length > 0 ? title : "");
        if (tooltip.text.length === 0) return;
        if (tooltipDescription.length > 0) tooltip.text += " • " + tooltipDescription;
    }

    onExited: hoverMenu.stop()
    Timer {
        id: hoverMenu
        interval: 350
        onTriggered: if(root.containsMouse && !root.pressed
                && Config.options?.panelFamily === "abyss")
            root.openContextMenu(false, true)
    }

    // Listen for close signal from parent tray
    Connections {
        target: root.trayParent
        enabled: root.trayParent !== null
        function onCloseAllTrayMenus() {
            if (root._openingOwnMenu)
                return
            if (menu.active && menu.item) {
                menu.item.close();
            }
        }
    }

    Loader {
        id: menu
        function open() {
            if (menu.active && menu.item)
                menu.item.open();
            else
                menu.active = true;
        }
        active: false
        sourceComponent: SysTrayMenu {
            Component.onCompleted: this.open();
            trayItemMenuHandle: root.item?.isInternalApp ? null : (root.item?.menu ?? null)
            customPopupUrl: root.forceListMenu ? "" : root.resolvedCustomPopupUrl
            internalMenuItems: root.item?.isInternalApp
                ? (typeof root.item?.buildMenuItems === "function" ? root.item.buildMenuItems() : (root.item?.internalMenuItems ?? []))
                : []
            anchorItem: root
            anchorHovered: root.containsMouse
            keyboardMode: root.keyboardMenuMode
            openedByHover: root.openedByHover
            onMenuOpened: (window) => root.menuOpened(window);
            onMenuClosed: {
                root.keyboardMenuMode = false;
                root.openedByHover = false;
                root.forceListMenu = false;
                // Preserve the closing window identity until after the parent has
                // reconciled focus state. A delayed close from an older menu must
                // never release the focus grab held by a newer menu.
                const window = menu.item;
                root.menuClosed(window);
                menu.active = false;
            }
        }
    }

    KeyboardFocusRing {
        anchors.fill: parent
        focusVisible: root.activeFocus
    }

    property bool _iconLoadFailed: false
    readonly property string rawIcon: String(root.item?.icon ?? "")
    onRawIconChanged: root._iconLoadFailed = false
    readonly property string resolvedIconSource: {
        if (!root._iconLoadFailed) {
            const safe = TrayService.getSafeIcon(root.item)
            if (safe.length > 0)
                return safe
        }
        const fallbackKey = String(root.item?.id || root.item?.title || root.item?.tooltipTitle || "")
        if (fallbackKey.length > 0)
            return AppSearch.getIconSource(fallbackKey, "application-x-executable")
        return Quickshell.iconPath("application-x-executable", true)
    }

    readonly property real baseIconSize: Math.max(1, Math.round(18 * root.sizeScale))
    readonly property real iconExtent: Math.max(
        1,
        Math.min(
            root.width > 0 ? root.width : root.baseIconSize,
            root.height > 0 ? root.height : root.baseIconSize,
            root.baseIconSize
        )
    )

    IconImage {
        id: trayIcon
        objectName: "sysTraySquareIcon"
        visible: !root.useMonochromeIcon && root.resolvedIconSource.length > 0
        source: root.resolvedIconSource
        implicitSize: Math.max(1, Math.min(128, Math.round(root.baseIconSize)))
        anchors.centerIn: parent
        width: root.iconExtent
        height: width
        rotation: -root.contentRotation
        onStatusChanged: {
            if (status === Image.Error && !root._iconLoadFailed)
                Qt.callLater(() => { root._iconLoadFailed = true })
        }
    }

    Loader {
        id: monochromeIconLoader
        objectName: "sysTrayMonochromeLoader"
        active: root.useMonochromeIcon && root.resolvedIconSource.length > 0
        anchors.centerIn: parent
        width: root.iconExtent
        height: width
        rotation: -root.contentRotation
        sourceComponent: Item {
            IconImage {
                id: tintedIcon
                visible: false
                anchors.fill: parent
                implicitSize: Math.max(1, Math.min(128, Math.round(root.baseIconSize)))
                source: root.resolvedIconSource
                onStatusChanged: {
                    if (status === Image.Error && !root._iconLoadFailed)
                        Qt.callLater(() => { root._iconLoadFailed = true })
                }
            }
            Desaturate {
                id: desaturatedIcon
                visible: false
                anchors.fill: parent
                source: tintedIcon
                desaturation: 0.8
            }
            ColorOverlay {
                anchors.fill: desaturatedIcon
                source: desaturatedIcon
                color: ColorUtils.transparentize(Appearance.colors.colOnLayer0, 0.9)
            }
        }
    }

    MaterialSymbol {
        id: trayFallbackGlyph
        objectName: "sysTrayFallbackGlyph"
        visible: root.resolvedIconSource.length === 0
        anchors.centerIn: parent
        width: root.iconExtent
        height: width
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: "apps"
        iconSize: Math.max(12, Math.round(root.iconExtent * 0.85))
        rotation: -root.contentRotation
        color: Appearance.colors.colOnLayer0
    }

    PopupToolTip {
        id: tooltip
        extraVisibleCondition: root.containsMouse && Config.options?.panelFamily !== "abyss"
        alternativeVisibleCondition: extraVisibleCondition
        anchorEdges: (Config.options?.bar?.vertical ?? false)
            ? ((Config.options?.bar?.bottom ?? false) ? Edges.Left : Edges.Right)
            : ((Config.options?.bar?.bottom ?? false) ? Edges.Top : Edges.Bottom)
    }

}
