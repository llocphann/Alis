import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

QuickToggleModel {
    name: Translation.tr("Screen snip")
    hasStatusText: false
    toggled: false
    icon: "screenshot_region"

    mainAction: () => {
        GlobalStates.regionSelectorPreparing = true;
        GlobalStates.sidebarRightOpen = false;
        delayedActionTimer.start();
    }
    Timer {
        id: delayedActionTimer
        interval: 300
        repeat: false
        onTriggered: {
            Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "region", "screenshot"]);
            Qt.callLater(() => { GlobalStates.regionSelectorPreparing = false; });
        }
    }

    tooltipText: Translation.tr("Screen snip")
}
