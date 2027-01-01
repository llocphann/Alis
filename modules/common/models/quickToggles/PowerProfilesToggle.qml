import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

QuickToggleModel {
    name: Translation.tr("Power Profile")
    toggled: PowerProfileBridge.profile !== PowerProfileBridge.balanced
    icon: switch(PowerProfileBridge.profile) {
        case PowerProfileBridge.powerSaver: return "energy_savings_leaf"
        case PowerProfileBridge.balanced: return "airwave"
        case PowerProfileBridge.performance: return "local_fire_department"
    }
    statusText: switch(PowerProfileBridge.profile) {
        case PowerProfileBridge.powerSaver: return "Power Saver"
        case PowerProfileBridge.balanced: return "Balanced"
        case PowerProfileBridge.performance: return "Performance"
    }
    
    mainAction: () => {
        PowerProfileBridge.cycleProfile()
    }
    tooltipText: Translation.tr("Click to cycle through power profiles")
}
