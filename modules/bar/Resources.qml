import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

MouseArea {
    id: root

    property bool alwaysShowAllResources: false
    property real contentRotation: 0
    property var moduleSettings: null
    readonly property bool verticalContent: Math.abs(root.contentRotation) === 90
    readonly property bool rtlLayout: root.contentRotation < 0
    readonly property real metricGap: (root.verticalContent ? 8 : 6) * Appearance.sizes.barModuleScale
    implicitWidth: rowLayout.implicitWidth + rowLayout.anchors.leftMargin + rowLayout.anchors.rightMargin
    implicitHeight: Appearance.sizes.barHeight
    hoverEnabled: true
    acceptedButtons: Qt.NoButton
    activeFocusOnTab: true

    Accessible.role: Accessible.StaticText
    Accessible.name: Translation.tr("System resources")
    Accessible.focusable: true

    property QtObject resourceMonitor: ResourceUsageMonitor {
        network: false
        histories: false
        target: root
        active: !GameMode.active
    }

    RowLayout {
        id: rowLayout

        spacing: 0
        layoutDirection: root.rtlLayout ? Qt.RightToLeft : Qt.LeftToRight
        anchors.fill: parent
        anchors.leftMargin: 3 * Appearance.sizes.barModuleScale
        anchors.rightMargin: 3 * Appearance.sizes.barModuleScale

        Resource {
            id: memoryResource
            objectName: "resourceItemMemory"
            iconName: "storage"
            percentage: ResourceUsage.memoryUsedPercentage
            contentRotation: root.contentRotation
            shown: typeof root.moduleSettings?.showMemoryIndicator === "boolean"
                ? root.moduleSettings.showMemoryIndicator
                : (Config.options?.bar?.resources?.showMemoryIndicator ?? true)
            warningThreshold: Config.options?.bar?.resources?.memoryWarningThreshold ?? 90
        }

        Resource {
            id: tempResource
            objectName: "resourceItemTemp"
            iconName: "thermostat"
            percentage: ResourceUsage.tempPercentage
            contentRotation: root.contentRotation
            shown: (Config.options?.bar?.resources?.showTempIndicator ?? true) &&
                ((Config.options?.bar?.resources?.alwaysShowTemp ?? true) ||
                    !(MprisController.activePlayer?.trackTitle?.length > 0) ||
                    root.alwaysShowAllResources)
            readonly property bool hasPrevShown: memoryResource.shown
            Layout.leftMargin: (!root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            Layout.rightMargin: (root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            cautionThreshold: Config.options?.bar?.resources?.tempCautionThreshold ?? 65
            warningThreshold: Config.options?.bar?.resources?.tempWarningThreshold ?? 80
        }

        Resource {
            id: cpuResource
            objectName: "resourceItemCpu"
            iconName: "memory"
            percentage: ResourceUsage.cpuUsage
            contentRotation: root.contentRotation
            shown: (typeof root.moduleSettings?.showCpuIndicator === "boolean"
                    ? root.moduleSettings.showCpuIndicator
                    : (Config.options?.bar?.resources?.showCpuIndicator ?? true)) &&
                ((Config.options?.bar?.resources?.alwaysShowCpu ?? true) ||
                    !(MprisController.activePlayer?.trackTitle?.length > 0) ||
                    root.alwaysShowAllResources)
            readonly property bool hasPrevShown: memoryResource.shown || tempResource.shown
            Layout.leftMargin: (!root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            Layout.rightMargin: (root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            warningThreshold: Config.options?.bar?.resources?.cpuWarningThreshold ?? 90
        }

        Resource {
            id: gpuResource
            objectName: "resourceItemGpu"
            iconName: "developer_board"
            percentage: ResourceUsage.gpuUsage
            contentRotation: root.contentRotation
            shown: (typeof root.moduleSettings?.showGpuIndicator === "boolean"
                    ? root.moduleSettings.showGpuIndicator
                    : (Config.options?.bar?.resources?.showGpuIndicator ?? true)) &&
                ((Config.options?.bar?.resources?.alwaysShowGpu ?? true) ||
                    !(MprisController.activePlayer?.trackTitle?.length > 0) ||
                    root.alwaysShowAllResources)
            readonly property bool hasPrevShown: memoryResource.shown || tempResource.shown || cpuResource.shown
            Layout.leftMargin: (!root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            Layout.rightMargin: (root.rtlLayout && shown && hasPrevShown) ? root.metricGap : 0
            warningThreshold: Config.options?.bar?.resources?.gpuWarningThreshold ?? 90
        }

    }

    KeyboardFocusRing {
        anchors.fill: parent
        focusVisible: root.activeFocus
    }

    ResourcesPopup {
        hoverTarget: root
        alternativeVisibleCondition: root.activeFocus
    }
}
