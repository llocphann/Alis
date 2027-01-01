import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import Quickshell

AndroidQuickToggleButton {
    id: root

    name: Translation.tr("Power Profile")
    accessibilityCheckable: false
    toggled: PowerProfileBridge.profile !== PowerProfileBridge.balanced
    buttonIcon: switch(PowerProfileBridge.profile) {
        case PowerProfileBridge.powerSaver: return "energy_savings_leaf"
        case PowerProfileBridge.balanced: return "settings_slow_motion"
        case PowerProfileBridge.performance: return "local_fire_department"
    }
    statusText: switch(PowerProfileBridge.profile) {
        case PowerProfileBridge.powerSaver: return Translation.tr("Power Saver")
        case PowerProfileBridge.balanced: return Translation.tr("Balanced")
        case PowerProfileBridge.performance: return Translation.tr("Performance")
    }
    
    mainAction: () => {
        PowerProfileBridge.cycleProfile()
    }
    StyledToolTip {
        text: Translation.tr("Click to cycle through power profiles")
    }
}
