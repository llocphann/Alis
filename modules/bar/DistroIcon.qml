import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks

Item {
    id: root
    readonly property bool abyssMode:
        (Config.options?.panelFamily ?? "ii") === "abyss"
    property bool showAbyssMark: false
    property real contentRotation: 0
    signal abyssControlsHoverChanged(bool hovered)
    readonly property real markSize:
        19.5 * Appearance.sizes.barModuleScale

    implicitWidth: markSize + 10 * Appearance.sizes.barModuleScale
    implicitHeight: markSize + 10 * Appearance.sizes.barModuleScale

    Item {
        id: markViewport
        anchors.centerIn: parent
        width: root.markSize
        height: root.markSize
        rotation: -root.contentRotation
        clip: true

        Item {
            id: distroHolder
            width: markViewport.width
            height: markViewport.height
            x: root.abyssMode && root.showAbyssMark ? -width : 0

            CustomIcon {
                anchors.fill: parent
                source: (Config.options?.bar?.topLeftIcon ?? "distro") === "distro"
                    ? SystemInfo.distroIcon
                    : `${Config.options?.bar?.topLeftIcon ?? "distro"}-symbolic`
                colorize: true
                color: Appearance.colors.colOnLayer0
            }

            Behavior on x {
                enabled: root.abyssMode && AbyssStyle.motionEnabled
                NumberAnimation {
                    duration: AbyssStyle.motionNormal
                    easing.type: Easing.InOutCubic
                }
            }
        }

        Item {
            id: abyssHolder
            width: markViewport.width
            height: markViewport.height
            x: root.abyssMode
                ? (root.showAbyssMark ? 0 : width)
                : width

            MaterialSymbol {
                anchors.centerIn: parent
                text: "waves"
                iconSize: root.markSize
                color: AbyssStyle.accent
            }

            Behavior on x {
                enabled: root.abyssMode && AbyssStyle.motionEnabled
                NumberAnimation {
                    duration: AbyssStyle.motionNormal
                    easing.type: Easing.InOutCubic
                }
            }
        }
    }

    readonly property bool _waylandIdleSupported: Quickshell.env("QT_QPA_PLATFORM") !== "offscreen"
        && String(Quickshell.env("WAYLAND_DISPLAY") ?? "").length > 0

    Loader {
        id: distroIdleMonitorLoader
        active: root.abyssMode && root.visible && AbyssStyle.motionEnabled
            && !AbyssRenderPolicy.powerSaver
            && !GlobalStates.screenLocked && (root.QsWindow.window?.visible ?? true)
            && root._waylandIdleSupported
        sourceComponent: Component {
            IdleMonitor {
                enabled: true
                timeout: 45
                respectInhibitors: false
            }
        }
    }
    readonly property bool _machineIdle: Boolean(distroIdleMonitorLoader.item?.enabled && distroIdleMonitorLoader.item?.isIdle)

    Timer {
        id: logoSwapTimer
        interval: 18000
        repeat: true
        running: root.abyssMode && root.visible && AbyssStyle.motionEnabled
            && !AbyssRenderPolicy.powerSaver
            && !root._machineIdle
            && !GlobalStates.screenLocked && (root.QsWindow.window?.visible ?? true)
        onTriggered: root.showAbyssMark = !root.showAbyssMark
    }

    HoverHandler {
        id: statusHover
        onHoveredChanged: {
            if (root.abyssMode) {
                root.abyssControlsHoverChanged(hovered)
                if (hovered && root.visible && AbyssStyle.motionEnabled)
                    root.showAbyssMark = !root.showAbyssMark
            }
        }
    }
    Component.onDestruction: root.abyssControlsHoverChanged(false)
}
