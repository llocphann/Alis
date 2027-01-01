pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick
import Quickshell

Singleton {
    id: root
    readonly property var implementation: AlisIntergration.session?.zettelkasten ?? (null)
    property string missingOperationError: ""
    readonly property string configuredVaultPath: root.implementation?.configuredVaultPath ?? ("")
    readonly property string folder: root.implementation?.folder ?? ("")
    readonly property string defaultType: root.implementation?.defaultType ?? ("")
    readonly property bool ready: root.implementation?.ready ?? (false)
    readonly property bool busy: root.implementation?.busy ?? (false)
    readonly property string errorCode: root.missingOperationError ? "integration-unavailable" : (root.implementation?.errorCode ?? "")
    readonly property string errorMessage: root.missingOperationError || (root.implementation?.errorMessage ?? "")
    readonly property string lastCreatedPath: root.implementation?.lastCreatedPath ?? ("")
    readonly property string lastCreatedFullPath: root.implementation?.lastCreatedFullPath ?? ("")
    readonly property string helperPath: root.implementation?.helperPath ?? ("")
    property var _pendingCall: null
    Component.onCompleted: {
        AlisIntergration.demandZettelkasten()
    }
    onImplementationChanged: {
        if (root.implementation && root._pendingCall) {
            const call = root._pendingCall
            root._pendingCall = null
            root.missingOperationError = ""
            if (call.kind === "capture")
                root.implementation.capture(call.title, call.body)
            else if (call.kind === "captureWithAttachments" && root.implementation.captureWithAttachments)
                root.implementation.captureWithAttachments(call.title, call.body, call.attachmentRoot)
            else if (call.kind === "openLast")
                root.implementation.openLast()
        }
    }
    signal captured(var payload)
    function capture(title, body): bool {
        AlisIntergration.demandZettelkasten()
        if (root.implementation) {
            root.missingOperationError = ""
            return root.implementation.capture(title, body)
        }
        if (AlisIntergration.nexusEnabled && !AlisIntergration.loadFailed) {
            root.missingOperationError = ""
            root._pendingCall = { kind: "capture", title: title, body: body }
            return true
        }
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function captureWithAttachments(title, body, attachmentRoot): bool {
        AlisIntergration.demandZettelkasten()
        if (root.implementation?.captureWithAttachments) {
            root.missingOperationError = ""
            return root.implementation.captureWithAttachments(title, body, attachmentRoot)
        }
        if (AlisIntergration.nexusEnabled && !AlisIntergration.loadFailed) {
            root.missingOperationError = ""
            root._pendingCall = { kind: "captureWithAttachments", title: title, body: body, attachmentRoot: attachmentRoot }
            return true
        }
        root.missingOperationError = "Update and enable Alis-Intergration to export note images"
        return false
    }
    function openLast(): bool {
        AlisIntergration.demandZettelkasten()
        if (root.implementation) return root.implementation.openLast()
        if (AlisIntergration.nexusEnabled && !AlisIntergration.loadFailed) {
            root._pendingCall = { kind: "openLast" }
            return true
        }
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    Connections {
        target: root.implementation
        function onCaptured(payload): void {root.captured(payload)}
    }
}
