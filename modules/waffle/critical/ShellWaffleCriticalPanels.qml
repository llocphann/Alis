pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services
import qs.modules.common

Item {
    id: root

    // LazyLoader.active and LazyLoader.activeAsync share the same underlying
    // activation state; never bind both on the same loader or a false binding
    // cancels the true one (which previously prevented wBar from ever loading).
    component CriticalPanelLoader: LazyLoader {
        id: criticalPanelLoader
        required property string identifier
        property bool extraCondition: true
        readonly property bool enabledPanel: Config.ready
            && (Config.options?.enabledPanels ?? []).includes(identifier)
            && extraCondition
        active: enabledPanel
    }

    component AsyncCriticalPanelLoader: LazyLoader {
        id: asyncCriticalPanelLoader
        required property string identifier
        property bool extraCondition: true
        readonly property bool enabledPanel: Config.ready
            && (Config.options?.enabledPanels ?? []).includes(identifier)
            && extraCondition
        activeAsync: enabledPanel
    }

    CriticalPanelLoader {
        identifier: "wBar"
        source: Qt.resolvedUrl("../bar/WaffleBar.qml")
    }

    AsyncCriticalPanelLoader {
        identifier: "wBackground"
        source: Qt.resolvedUrl("../background/WaffleBackground.qml")
    }

    AsyncCriticalPanelLoader {
        identifier: "wBackdrop"
        extraCondition: Config.options?.waffles?.background?.backdrop?.enable ?? true
        source: Qt.resolvedUrl("../backdrop/WaffleBackdrop.qml")
    }
}
