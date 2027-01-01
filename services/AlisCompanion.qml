pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.modules.common
import "CompanionContextPolicy.js" as ContextPolicy

// Host API v1. The external package is never imported by the core shell.
Singleton {
    id: root
    property bool available: false
    property string version: ""
    property string diagnostic: "not-installed"
    property string packageRoot: ""
    property string sourceSha: ""
    property bool loadFailed: false
    property var outputs: []
    readonly property bool enabled: available && !loadFailed && Config.ready
        && Config.options?.panelFamily === "abyss"
        && Config.options?.abyss?.companion?.enabled === true
    readonly property var session: sessionLoader.status === Loader.Ready ? sessionLoader.item : null
    readonly property int contextApiVersion:1
    readonly property bool contextAvailable: root.enabled && root.session?.companionSessionVisible===true
        && Config.options?.abyss?.companion?.contextEnabled===true
        && (Config.options?.abyss?.companion?.contextFocusEnabled===true
            || Config.options?.abyss?.companion?.contextAiEnabled===true)
        && !GlobalStates.screenLocked && !Appearance.gameModeMinimal
        && !GameMode.hasFullscreenOnOutput(root.session?.companionTargetOutput ?? "")
        && !Notifications.gameModeSuppressionActive
    readonly property var contextSource: contextAvailable ? contextFeed : null
    readonly property string sessionSource: packageRoot + "/AlisSession.qml"
    readonly property string outputSource: packageRoot + "/AlisOutput.qml"
    readonly property string settingsSource: available ? packageRoot + "/modules/settings/CompanionConfig.qml" : ""
    readonly property string chatViewSource: available && packageRoot.length > 0 ? (packageRoot + "/modules/abyss/companion/AquaCompanionChatView.qml") : ""
    readonly property var mind: session?.mind ?? null

    function registerOutput(output): void {
        if (!outputs.includes(output)) outputs=outputs.concat([output])
    }
    function unregisterOutput(output): void { outputs=outputs.filter(item=>item!==output) }
    function refresh(): void {
        if (probe.running) return
        available=false
        loadFailed=false
        probe.running=true
    }
    function failLoad(): void {loadFailed=true;diagnostic="load-failed"}
    property string lastFocusedAppId: ""
    readonly property var activeDesktopAppId: {
        try {
            const topApp=ToplevelManager?.activeToplevel?.appId ?? ""
            const niriApp=CompositorService?.isNiri ? (NiriService?.activeWindow?.app_id ?? "") : ""
            const raw=String(topApp || niriApp || "").trim()
            return raw.length>0 ? raw : (GlobalStates?.settingsOverlayOpen ? String(lastFocusedAppId || "") : "")
        } catch (e) {
            return ""
        }
    }
    onActiveDesktopAppIdChanged: if(activeDesktopAppId && activeDesktopAppId.length>0 && !GlobalStates?.settingsOverlayOpen) lastFocusedAppId=String(activeDesktopAppId)
    CompanionContext {
        id:contextFeed
        owner:root.session
        permitted:root.contextAvailable
        shareFocus:permitted && Config.options?.abyss?.companion?.contextFocusEnabled===true
        shareAi:permitted && Config.options?.abyss?.companion?.contextAiEnabled===true
        category:shareFocus ? ContextPolicy.category(String(root.activeDesktopAppId || "")) : "none"
        aiBusy:shareAi && Ai.busy
        aiWaiting:shareAi && Ai.waitingForApproval
    }
    Connections {
        target:contextFeed.shareAi ? Ai : null
        function onResponseFinished(): void {if(!Ai.waitingForApproval)contextFeed.finished()}
    }
    function chat(): void { if (session) session.chat() }
    function voice(): void { if (session?.voice) session.voice() }
    function toggleVoice(): void { if (session?.toggleVoice) session.toggleVoice() }
    function stopSpeaking(): void { if (session?.stopSpeaking) session.stopSpeaking() }
    function panicStop(): void { if (session?.panicStop) session.panicStop() }
    function pocket(): void { if (session?.pocket) session.pocket() }
    function sendFiles(pathsJson, openFloating = true): void { if (session?.sendFiles) session.sendFiles(pathsJson, openFloating) }
    function attachFiles(pathsJson, openFloating = true): void { if (session?.attachFiles) session.attachFiles(pathsJson, openFloating) }
    function askWithFiles(pathsJson, promptText, openFloating = true): void { if (session?.askWithFiles) session.askWithFiles(pathsJson, promptText, openFloating) }
    function prop(kind): void { if (session?.previewProp) session.previewProp(kind) }
    function previewTurn(): bool { return Boolean(session?.previewTurn && session.previewTurn()) }
    function trick(kind = ""): bool { return Boolean(session?.trick && session.trick(kind)) }
    function celebrate(kind = "confetti"): void { if (session?.celebrate) session.celebrate(kind) }
    function status(): string {
        if (session) return JSON.stringify(Object.assign(
            {available:available,version:version,sourceSha:sourceSha,diagnostic:diagnostic},
            JSON.parse(session.status())))
        return JSON.stringify({available:available,version:version,enabled:enabled,
            sourceSha:sourceSha,sessionVisible:false,diagnostic:diagnostic,backend:{ready:false},outputs:[]})
    }
    Loader {
        id: sessionLoader
        active: root.enabled && !GlobalStates.abyssColdPerimeterRecreatePending
        asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        onStatusChanged: if(status===Loader.Error) root.failLoad()
        onActiveChanged: {
            if (active) setSource(root.sessionSource,{host:root})
            else source=""
        }
    }
    Process {
        id: probe
        command: ["/usr/bin/python3",Quickshell.shellPath("scripts/alis-companion-status.py"),Quickshell.shellPath("")]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const result=JSON.parse(text)
                    root.packageRoot=String(result.root ?? "")
                    root.sourceSha=String(result.sourceSha ?? "")
                    root.available=result.available===true
                    root.version=String(result.version ?? "")
                    root.diagnostic=String(result.diagnostic ?? "not-installed")
                } catch (_error) {root.available=false;root.diagnostic="invalid-package"}
            }
        }
    }
    // Preserve the existing keybind and command without requiring the package.
    IpcHandler {
        target: "aqua"
        function chat(): void {root.chat()}
        function voice(): void {root.voice()}
        function toggleVoice(): void {root.toggleVoice()}
        function stopSpeaking(): void {root.stopSpeaking()}
        function panicStop(): void {root.panicStop()}
        function pocket(): void {root.pocket()}
        function sendFiles(pathsJson: string): void {root.sendFiles(pathsJson)}
        function attachFiles(pathsJson: string): void {root.attachFiles(pathsJson)}
        function askWithFiles(pathsJson: string, promptText: string): void {root.askWithFiles(pathsJson, promptText)}
        function prop(kind: string): void {root.prop(kind)}
        function previewProp(kind: string): void {root.prop(kind)}
        function previewTurn(): bool {return root.previewTurn()}
        function trick(kind: string): bool {return root.trick(kind)}
        function celebrate(kind: string): void {root.celebrate(kind)}
        function status(): string {return root.status()}
    }
    IpcHandler {
        target: "alisCompanion"
        function refresh(): void {root.refresh()}
        function chat(): void {root.chat()}
        function voice(): void {root.voice()}
        function toggleVoice(): void {root.toggleVoice()}
        function stopSpeaking(): void {root.stopSpeaking()}
        function panicStop(): void {root.panicStop()}
        function pocket(): void {root.pocket()}
        function sendFiles(pathsJson: string): void {root.sendFiles(pathsJson)}
        function attachFiles(pathsJson: string): void {root.attachFiles(pathsJson)}
        function askWithFiles(pathsJson: string, promptText: string): void {root.askWithFiles(pathsJson, promptText)}
        function prop(kind: string): void {root.prop(kind)}
        function previewProp(kind: string): void {root.prop(kind)}
        function previewTurn(): bool {return root.previewTurn()}
        function trick(kind: string): bool {return root.trick(kind)}
        function celebrate(kind: string): void {root.celebrate(kind)}
        function status(): string {return root.status()}
    }
    Component.onCompleted: root.refresh()
}
