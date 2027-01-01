pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root
    readonly property var implementation: AlisIntergration.session?.nexusTheme ?? (null)
    property string missingOperationError: ""
    readonly property var options: root.implementation?.options ?? (null)
    readonly property bool enabled: root.implementation?.enabled ?? (false)
    readonly property string vaultPath: root.implementation?.vaultPath ?? ("")
    readonly property string configPath: root.implementation?.configPath ?? ("")
    readonly property string applicationConfigPath: root.implementation?.applicationConfigPath ?? ("")
    readonly property var palette: root.implementation?.palette ?? (({}))
    readonly property string signature: root.implementation?.signature ?? ("")
    readonly property bool busy: root.implementation?.busy ?? (false)
    readonly property var info: root.implementation?.info ?? (({}))
    readonly property string error: root.implementation?.error ?? (root.missingOperationError)
    readonly property var queued: root.implementation?.queued ?? (null)
    readonly property var current: root.implementation?.current ?? (null)
    property var _pendingAction: null
    onImplementationChanged: {
        if (root.implementation && root._pendingAction !== null) {
            const act = root._pendingAction
            root._pendingAction = null
            root.missingOperationError = ""
            if (act === "runNext") root.implementation.runNext()
            else if (act === "inspect") root.implementation.inspect()
            else if (act === "apply") root.implementation.apply()
            else if (act === "restore") root.implementation.restore()
            else root.implementation.request(act)
        }
    }
    function _dispatchOrQueue(action): void {
        AlisIntergration.demandNexusTheme()
        if (root.implementation) {
            root.missingOperationError = ""
            if (action === "runNext") root.implementation.runNext()
            else if (action === "inspect") root.implementation.inspect()
            else if (action === "apply") root.implementation.apply()
            else if (action === "restore") root.implementation.restore()
            else root.implementation.request(action)
            return
        }
        if (AlisIntergration.nexusEnabled && !AlisIntergration.loadFailed) {
            root.missingOperationError = ""
            root._pendingAction = action
            return
        }
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
    }
    function request(action): void { root._dispatchOrQueue(action) }
    function runNext(): void { root._dispatchOrQueue("runNext") }
    function inspect(): void { root._dispatchOrQueue("inspect") }
    function apply(): void { root._dispatchOrQueue("apply") }
    function restore(): void { root._dispatchOrQueue("restore") }
}
