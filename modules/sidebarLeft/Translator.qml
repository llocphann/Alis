pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.sidebarLeft.translator
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "translator/TranslatorLanguages.js" as LangCatalog

/**
 * In-sidebar Translator with full-tab Language Picker and Recent History views.
 */
Item {
    id: root

    // Sizes & surface palette
    property real padding: 4
    readonly property bool abyssMode: Config.options?.panelFamily === "abyss"
    readonly property real edgeOpacity: AbyssStyle.contentOpacity
    readonly property real edgeHighlight: AbyssStyle.highlightStrength
    readonly property real edgeLift: AbyssStyle.blurRadius > 0 ? 0.024 : 0
    readonly property color cloudColor: Qt.rgba(
        Math.min(1, AbyssStyle.surfaceDeep.r + edgeLift),
        Math.min(1, AbyssStyle.surfaceDeep.g + edgeLift),
        Math.min(1, AbyssStyle.surfaceDeep.b + edgeLift),
        edgeOpacity
    )
    readonly property color cloudBorderColor: edgeHighlight > 0.01
        ? Qt.alpha(AbyssStyle.specular, Math.max(0.08, 0.55 * edgeHighlight))
        : Qt.alpha(AbyssStyle.textColor, 0.06)

    function edgeSurfaceColor(depthWeight): color {
        const k = Math.max(0, Math.min(1, depthWeight * 0.38 * root.edgeHighlight));
        return Qt.rgba(
            root.cloudColor.r + (AbyssStyle.surfaceRaised.r - root.cloudColor.r) * k,
            root.cloudColor.g + (AbyssStyle.surfaceRaised.g - root.cloudColor.g) * k,
            root.cloudColor.b + (AbyssStyle.surfaceRaised.b - root.cloudColor.b) * k,
            root.edgeOpacity
        );
    }
    readonly property color colTonalBase: ColorUtils.applyAlpha(
        Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base,
        1.0
    )
    readonly property real tonalDir: Qt.color(root.colTonalBase).hslLightness > 0.86 ? -1 : 1
    readonly property color colButtonSurface: root.abyssMode
        ? Qt.alpha(AbyssStyle.textColor, 0.055)
        : ColorUtils.tonalStep(root.colTonalBase, root.tonalDir * 0.045, 1.05)
    readonly property color colButtonHover: root.abyssMode
        ? Qt.alpha(AbyssStyle.accent, 0.14)
        : Appearance.colors.colLayer1Hover
    readonly property color colButtonActive: root.abyssMode
        ? Qt.alpha(AbyssStyle.accent, 0.22)
        : Appearance.colors.colLayer1Active

    // Public widget references & state (preserving external bindings/tests)
    property var inputField: inputCanvas.inputTextArea
    property bool translationFor: false
    property string translatedText: ""
    property string detectedSourceLanguage: ""
    property var languages: ["auto"]
    property var translationHistory: []
    property var recentLanguages: LangCatalog.DEFAULT_QUICK_CODES.slice()
    property bool translating: false
    property bool speaking: false
    property bool outputCopiedRecently: false
    property bool historyUndoAvailable: false
    property string errorMessage: ""
    property int _requestGen: 0
    property int _inFlightGen: 0
    property string _inFlightSourceText: ""
    property string _inFlightSourceLang: "auto"
    property string _inFlightTargetLang: "en"
    property bool _inFlightGotOutput: false
    property var _historyUndoBackup: []
    property string _pendingSpeakText: ""
    property bool _historyLoaded: false
    property string activeView: "main" // "main" | "language" | "history"
    property bool showLanguageSelector: false
    property bool showHistory: false
    property bool _syncingViewFlags: false
    property bool languageSelectorTarget: false

    // Persisted language preferences (normalize legacy saved "auto" targetLanguage to "en")
    property string targetLanguage: {
        const norm = LangCatalog.normalizeCode(Config.options?.language?.translator?.targetLanguage ?? "en");
        return (!norm || norm === "auto") ? "en" : norm;
    }
    property string sourceLanguage: LangCatalog.normalizeCode(Config.options?.language?.translator?.sourceLanguage ?? "auto") || "auto"
    property string hostLanguage: targetLanguage

    readonly property bool canSwapLanguages: root.sourceLanguage !== "auto" || root.detectedSourceLanguage.length > 0
    readonly property string effectiveSourceDisplayName: {
        if (root.sourceLanguage === "auto") {
            if (root.detectedSourceLanguage.length > 0)
                return Translation.tr("Auto · %1").arg(LangCatalog.labelFor(root.detectedSourceLanguage));
            return LangCatalog.labelFor("auto");
        }
        return LangCatalog.labelFor(root.sourceLanguage);
    }

    function _setActiveView(viewName: string): void {
        const nextView = (viewName === "language" || viewName === "history") ? viewName : "main";
        root._syncingViewFlags = true;
        root.activeView = nextView;
        root.showLanguageSelector = (nextView === "language");
        root.showHistory = (nextView === "history");
        root._syncingViewFlags = false;
        if (nextView === "language")
            languagePicker.activate();
        else if (nextView === "history")
            historyView.activate();
        else if (root.inputField)
            Qt.callLater(() => {
                if (typeof root !== "undefined" && root && root.inputField && root.activeView === "main")
                    root.inputField.forceActiveFocus();
            });
    }

    onShowLanguageSelectorChanged: {
        if (root._syncingViewFlags) return;
        if (root.showLanguageSelector)
            root._setActiveView("language");
        else if (root.activeView === "language")
            root._setActiveView("main");
    }

    onShowHistoryChanged: {
        if (root._syncingViewFlags) return;
        if (root.showHistory)
            root._setActiveView("history");
        else if (root.activeView === "history")
            root._setActiveView("main");
    }

    function showLanguageSelectorDialog(isTargetLang: bool): void {
        root.languageSelectorTarget = Boolean(isTargetLang);
        root._setActiveView("language");
    }

    function handleEscape(): bool {
        if (root.activeView === "language")
            return languagePicker.handleEscape();
        if (root.activeView === "history")
            return historyView.handleEscape();
        return false;
    }

    function stopSpeaking(): void {
        root._pendingSpeakText = "";
        if (ttsProc.running) {
            try { ttsProc.signal(15); } catch (_e) { ttsProc.running = false; }
        }
        root.speaking = false;
    }

    function _launchSpeak(cleaned: string): void {
        const script = [
            "set -u",
            "text=\"$1\"",
            "tts_bin=\"\"",
            "if command -v edge-tts >/dev/null 2>&1; then tts_bin=\"$(command -v edge-tts)\"",
            "elif [ -x \"$HOME/.local/bin/edge-tts\" ]; then tts_bin=\"$HOME/.local/bin/edge-tts\"",
            "elif [ -x \"${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/alis/.venv/bin/edge-tts\" ]; then tts_bin=\"${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/alis/.venv/bin/edge-tts\"",
            "elif [ -x \"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/.venv/bin/edge-tts\" ]; then tts_bin=\"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/.venv/bin/edge-tts\"",
            "fi",
            "tmp=\"$(mktemp \"${TMPDIR:-/tmp}/alis-tr-tts.XXXXXX.mp3\" 2>/dev/null || true)\"",
            "[ -n \"$tmp\" ] || exit 0",
            "child=\"\"",
            "cleanup() { if [ -n \"$child\" ]; then kill -TERM \"$child\" 2>/dev/null || true; child=\"\"; fi; rm -f -- \"$tmp\"; }",
            "trap cleanup EXIT",
            "trap 'cleanup; exit 0' TERM INT HUP",
            "if [ -n \"$tts_bin\" ]; then \"$tts_bin\" --voice en-US-AvaMultilingualNeural --text=\"$text\" --write-media \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || exit 0; child=\"\"",
            "elif command -v python3 >/dev/null 2>&1 && python3 -c 'import edge_tts' >/dev/null 2>&1; then python3 -m edge_tts --voice en-US-AvaMultilingualNeural --text=\"$text\" --write-media \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || exit 0; child=\"\"",
            "else exit 0; fi",
            "[ -s \"$tmp\" ] || exit 0",
            "if command -v mpv >/dev/null 2>&1; then mpv --no-video --really-quiet \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || true",
            "elif command -v ffplay >/dev/null 2>&1; then ffplay -nodisp -autoexit -loglevel quiet \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || true",
            "elif command -v pw-play >/dev/null 2>&1; then pw-play \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || true",
            "elif command -v paplay >/dev/null 2>&1; then paplay \"$tmp\" >/dev/null 2>&1 & child=$!; wait \"$child\" 2>/dev/null || true",
            "fi"
        ].join("\n");
        ttsProc.command = ["/usr/bin/bash", "-c", script, "alis-tr-tts", cleaned];
        root.speaking = true;
        ttsProc.running = true;
    }

    function speakText(rawText): void {
        const cleaned = String(rawText ?? "").replace(/\s+/g, " ").trim().slice(0, 600);
        if (!cleaned.length)
            return;
        if (ttsProc.running) {
            root._pendingSpeakText = cleaned;
            try { ttsProc.signal(15); } catch (_e) { ttsProc.running = false; }
            return;
        }
        root._launchSpeak(cleaned);
    }

    function _loadPersistedState(): void {
        if (!Persistent.ready || !Persistent.states?.translator)
            return;
        root._historyLoaded = true;
        const savedRecents = Array.from(Persistent.states.translator.recentLanguages ?? [])
            .map(c => LangCatalog.normalizeCode(c))
            .filter(c => c.length > 0 && c !== "auto");
        if (savedRecents.length > 0)
            root.recentLanguages = savedRecents.slice(0, 8);
        try {
            const parsed = JSON.parse(String(Persistent.states.translator.historyJson ?? "[]"));
            if (Array.isArray(parsed)) {
                root.translationHistory = parsed
                    .filter(it => it && typeof it === "object" && String(it.source ?? "").trim().length > 0 && String(it.target ?? "").trim().length > 0)
                    .map((it, idx) => ({
                        id: String(it.id ?? "").trim() || ("legacy-" + idx + "-" + String(it.timestampMs ?? it.timestamp ?? 0)),
                        source: String(it.source).trim(),
                        target: String(it.target).trim(),
                        from: LangCatalog.normalizeCode(it.from ?? "auto") || "auto",
                        detectedFrom: LangCatalog.normalizeCode(it.detectedFrom ?? ""),
                        to: LangCatalog.normalizeCode(it.to ?? root.targetLanguage) || root.targetLanguage,
                        timestampMs: Number(it.timestampMs ?? it.timestamp ?? 0) || 0,
                        pinned: Boolean(it.pinned ?? false)
                    }))
                    .slice(0, 30);
            }
        } catch (_e) {}
    }

    function _persistHistory(list): void {
        const safe = (Array.isArray(list) ? list : []).slice(0, 30);
        root.translationHistory = safe;
        if (Persistent.ready && Persistent.states?.translator)
            Persistent.states.translator.historyJson = JSON.stringify(safe);
    }

    function _recordRecentLanguage(code: string): void {
        const norm = LangCatalog.normalizeCode(code);
        if (!norm || norm === "auto")
            return;
        const next = [norm].concat((root.recentLanguages ?? []).filter(c => LangCatalog.normalizeCode(c) !== norm)).slice(0, 8);
        root.recentLanguages = next;
        if (Persistent.ready && Persistent.states?.translator)
            Persistent.states.translator.recentLanguages = next;
    }

    function _recordHistory(srcText, outText, detectedCode = ""): void {
        const s = String(srcText ?? "").trim();
        const o = String(outText ?? "").trim();
        if (!s || !o) return;
        const existing = (root.translationHistory ?? []).find(it => it && it.source === s && it.to === root.targetLanguage);
        const nowMs = Date.now();
        const entry = {
            id: existing?.id || `${nowMs}-${s.length}-${root.targetLanguage}`,
            source: s,
            target: o,
            from: root.sourceLanguage,
            detectedFrom: String(detectedCode ?? ""),
            to: root.targetLanguage,
            timestampMs: nowMs,
            pinned: Boolean(existing?.pinned ?? false)
        };
        const rest = (root.translationHistory ?? []).filter(it => it && !(it.source === s && it.to === root.targetLanguage));
        const merged = [entry].concat(rest);
        const pinned = merged.filter(it => Boolean(it?.pinned));
        const unpinned = merged.filter(it => !it?.pinned);
        const maxUnpinned = Math.max(0, 30 - pinned.length);
        root._persistHistory(pinned.concat(unpinned.slice(0, maxUnpinned)));
    }

    function applyLanguageSelection(isTargetLang: bool, rawCode: string): void {
        const code = LangCatalog.normalizeCode(rawCode);
        if (!code) return;
        if (isTargetLang) {
            if (code === "auto") return;
            if (code === root.sourceLanguage && root.sourceLanguage !== "auto") {
                const prevTarget = root.targetLanguage;
                root.sourceLanguage = prevTarget;
                Config.setNestedValue("language.translator.sourceLanguage", prevTarget);
            }
            root.targetLanguage = code;
            Config.setNestedValue("language.translator.targetLanguage", code);
            root._recordRecentLanguage(code);
        } else {
            if (code !== "auto" && code === root.targetLanguage) {
                const prevSource = root.sourceLanguage !== "auto"
                    ? root.sourceLanguage
                    : (root.detectedSourceLanguage || "en");
                root.targetLanguage = prevSource;
                Config.setNestedValue("language.translator.targetLanguage", prevSource);
            }
            root.sourceLanguage = code;
            if (code !== "auto")
                root.detectedSourceLanguage = "";
            Config.setNestedValue("language.translator.sourceLanguage", code);
            root._recordRecentLanguage(code);
        }
        root._setActiveView("main");
        translateTimer.restart();
    }

    function swapLanguages(): void {
        const effectiveSource = root.sourceLanguage === "auto"
            ? LangCatalog.normalizeCode(root.detectedSourceLanguage)
            : root.sourceLanguage;
        if (!effectiveSource || effectiveSource === "auto" || effectiveSource === root.targetLanguage)
            return;
        const oldTarget = root.targetLanguage;
        const prevOutput = root.translatedText.trim();
        root.sourceLanguage = oldTarget;
        root.targetLanguage = effectiveSource;
        root.detectedSourceLanguage = "";
        Config.setNestedValue("language.translator.sourceLanguage", root.sourceLanguage);
        Config.setNestedValue("language.translator.targetLanguage", root.targetLanguage);
        if (prevOutput.length > 0 && root.inputField) {
            root.inputField.text = prevOutput;
            translateTimer.restart();
        }
    }

    function deleteHistoryEntry(entryId: string): void {
        const next = (root.translationHistory ?? []).filter(it => String(it?.id ?? "") !== entryId);
        root._persistHistory(next);
    }

    function togglePinHistoryEntry(entryId: string): void {
        const next = (root.translationHistory ?? []).map(it => {
            if (!it || String(it.id ?? "") !== entryId)
                return it;
            return Object.assign({}, it, { pinned: !Boolean(it.pinned) });
        });
        root._persistHistory(next);
    }

    function clearAllHistory(): void {
        if ((root.translationHistory ?? []).length === 0)
            return;
        root._historyUndoBackup = (root.translationHistory ?? []).slice();
        root.historyUndoAvailable = true;
        historyUndoTimer.restart();
        root._persistHistory([]);
    }

    function undoClearHistory(): void {
        if (!root.historyUndoAvailable || root._historyUndoBackup.length === 0)
            return;
        const backup = root._historyUndoBackup.slice();
        root._historyUndoBackup = [];
        root.historyUndoAvailable = false;
        historyUndoTimer.stop();
        root._persistHistory(backup);
    }

    function triggerImmediateTranslate(): void {
        translateTimer.stop();
        root._requestGen += 1;
        root.errorMessage = "";
        const snapText = root.inputField ? root.inputField.text.trim() : "";
        if (snapText.length > 0) {
            const gen = root._requestGen;
            root._inFlightGen = gen;
            root._inFlightSourceText = snapText;
            root._inFlightSourceLang = root.sourceLanguage;
            root._inFlightTargetLang = root.targetLanguage;
            root._inFlightGotOutput = false;
            root.translating = true;
            translateProc.running = false;
            translateProc.command = [
                root._nativeDispatch,
                "translate",
                "--json",
                "--source",
                root._inFlightSourceLang,
                "--target",
                root._inFlightTargetLang,
                "--",
                snapText
            ];
            translateProc.running = true;
        } else {
            root._inFlightGen = root._requestGen;
            root._inFlightSourceText = "";
            root._inFlightGotOutput = false;
            translateProc.running = false;
            root.translating = false;
            root.translatedText = "";
            root.detectedSourceLanguage = "";
        }
    }

    Process {
        id: ttsProc
        onExited: {
            const queued = root._pendingSpeakText;
            root._pendingSpeakText = "";
            if (queued.length > 0) {
                Qt.callLater(() => {
                    if (typeof root !== "undefined" && root)
                        root._launchSpeak(queued);
                });
                return;
            }
            if (typeof root !== "undefined" && root)
                root.speaking = false;
        }
        onRunningChanged: {
            if (!running && root._pendingSpeakText.length === 0)
                root.speaking = false;
        }
    }

    Component.onCompleted: root._loadPersistedState()
    Component.onDestruction: root.stopSpeaking()

    Connections {
        target: Persistent
        function onReadyChanged(): void {
            if (Persistent.ready && !root._historyLoaded)
                root._loadPersistedState();
        }
    }

    onFocusChanged: focus => {
        if (focus && root.activeView === "main" && root.inputField) {
            Qt.callLater(() => {
                if (typeof root !== "undefined" && root && root.activeView === "main" && root.inputField)
                    root.inputField.forceActiveFocus();
            });
        }
    }

    Timer {
        id: translateTimer
        interval: Config.options?.sidebar?.translator?.delay ?? 500
        repeat: false
        onTriggered: root.triggerImmediateTranslate()
    }

    Timer {
        id: copyFeedbackTimer
        interval: 1500
        repeat: false
        onTriggered: root.outputCopiedRecently = false
    }

    Timer {
        id: historyUndoTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root.historyUndoAvailable = false;
            root._historyUndoBackup = [];
        }
    }

    readonly property string _nativeDispatch: FileUtils.trimFileProtocol(`${Directories.scriptPath}/native-dispatch`)

    Process {
        id: translateProc
        command: [
            root._nativeDispatch,
            "translate",
            "--json",
            "--source",
            root.sourceLanguage,
            "--target",
            root.targetLanguage,
            "--",
            ""
        ]
        onExited: (exitCode, _exitStatus) => {
            if (root._inFlightGen !== root._requestGen)
                return;
            root.translating = false;
            if (exitCode !== 0 && !root._inFlightGotOutput) {
                root.errorMessage = Translation.tr("Translation failed — check network or retry");
            }
        }
        stdout: StdioCollector {
            id: translateCollector
            onStreamFinished: {
                if (root._inFlightGen !== root._requestGen)
                    return;
                root.translating = false;
                const raw = String(translateCollector.text || "").trim();
                let outText = raw;
                let detected = "";
                if (raw.startsWith("{")) {
                    try {
                        const obj = JSON.parse(raw);
                        if (obj && typeof obj === "object") {
                            outText = String(obj.text ?? "").trim();
                            detected = LangCatalog.normalizeCode(obj.detectedSource ?? "");
                        }
                    } catch (_e) {}
                }
                if (outText.length > 0) {
                    root._inFlightGotOutput = true;
                    root.errorMessage = "";
                    root.translatedText = outText;
                    root.detectedSourceLanguage = (root._inFlightSourceLang === "auto" && detected && detected !== "auto")
                        ? detected
                        : "";
                    if (root._inFlightSourceText.length > 0)
                        root._recordHistory(root._inFlightSourceText, outText, root.detectedSourceLanguage);
                } else if (root._inFlightSourceText.length > 0) {
                    root.errorMessage = Translation.tr("Translation unavailable — rate-limited or offline");
                }
            }
        }
    }

    Process {
        id: getLanguagesProc
        command: [root._nativeDispatch, "translate", "--list-languages"]
        stdout: StdioCollector {
            id: langsCollector
            onStreamFinished: {
                const text = String(langsCollector.text || "");
                if (!text || !text.trim()) {
                    root.languages = LangCatalog.LANGUAGES.map(e => e.code);
                    return;
                }
                const parsed = text.split("\n");
                const result = ["auto"];
                for (let i = 0; i < parsed.length; ++i) {
                    const lang = String(parsed[i]).trim();
                    if (!lang || lang === "auto")
                        continue;
                    if (result.indexOf(lang) === -1)
                        result.push(lang);
                }
                root.languages = result;
            }
        }
        Component.onCompleted: running = true
    }

    Rectangle {
        id: translatorCloudBackground
        objectName: "translatorCloudBackground"
        visible: root.abyssMode
        anchors.fill: parent
        anchors.margins: 0
        radius: Appearance.rounding.normal
        color: root.cloudColor
        border.width: 1
        border.color: root.cloudBorderColor
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: root.edgeSurfaceColor(1.0) }
            GradientStop { position: 1.0; color: root.edgeSurfaceColor(0.25) }
        }
    }

    Item {
        anchors {
            fill: parent
            margins: root.abyssMode ? 10 : root.padding
        }

        // View 1: Main Translator Workspace
        ColumnLayout {
            id: mainView
            objectName: "translatorMainView"
            anchors.fill: parent
            visible: root.activeView === "main"
            spacing: 8

            // Top Bar: Source Language -> Swap -> Target Language -> History
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 6

                LanguageSelectorButton {
                    id: sourceLanguageButton
                    objectName: "translatorSourceLanguageButton"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    displayText: root.effectiveSourceDisplayName
                    badgeText: root.sourceLanguage === "auto"
                        ? (root.detectedSourceLanguage ? LangCatalog.shortBadgeFor(root.detectedSourceLanguage) : "")
                        : LangCatalog.shortBadgeFor(root.sourceLanguage)
                    tooltipText: Translation.tr("Source language: %1").arg(root.effectiveSourceDisplayName)
                    onClicked: root.showLanguageSelectorDialog(false)
                }

                GroupButton {
                    id: swapLangButton
                    objectName: "translatorSwapButton"
                    baseWidth: 32
                    baseHeight: 32
                    buttonRadius: Appearance.rounding.small
                    enabled: root.canSwapLanguages
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Swap languages")
                    contentItem: Item {
                        implicitWidth: 18
                        implicitHeight: 18
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.normal
                            text: "swap_horiz"
                            color: swapLangButton.enabled
                                ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext)
                        }
                    }
                    StyledToolTip {
                        text: root.canSwapLanguages
                            ? Translation.tr("Swap source and target languages")
                            : Translation.tr("Translate text or pick a source language to swap")
                    }
                    onClicked: root.swapLanguages()
                }

                LanguageSelectorButton {
                    id: targetLanguageButton
                    objectName: "translatorTargetLanguageButton"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    displayText: LangCatalog.labelFor(root.targetLanguage)
                    badgeText: LangCatalog.shortBadgeFor(root.targetLanguage)
                    tooltipText: Translation.tr("Target language: %1").arg(LangCatalog.labelFor(root.targetLanguage))
                    onClicked: root.showLanguageSelectorDialog(true)
                }

                GroupButton {
                    id: historyToggleButton
                    objectName: "translatorHistoryButton"
                    baseWidth: 32
                    baseHeight: 32
                    buttonRadius: Appearance.rounding.small
                    toggled: root.activeView === "history"
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    colBackgroundToggledActive: Appearance.colors.colPrimaryContainerActive
                    Accessible.name: Translation.tr("Recent history")
                    contentItem: Item {
                        implicitWidth: 18
                        implicitHeight: 18
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.normal
                            text: "history"
                            color: historyToggleButton.toggled
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnPrimaryContainer,
                                    Appearance.colors.colPrimaryContainer,
                                    5.0
                                )
                                : (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                        }
                        Rectangle {
                            visible: root.translationHistory.length > 0 && !historyToggleButton.toggled
                            width: 6
                            height: 6
                            radius: 3
                            anchors {
                                top: parent.top
                                right: parent.right
                                topMargin: -1
                                rightMargin: -1
                            }
                            color: root.abyssMode ? AbyssStyle.accent : Appearance.colors.colPrimary
                        }
                    }
                    StyledToolTip {
                        text: root.translationHistory.length > 0
                            ? Translation.tr("Recent history (%1)").arg(root.translationHistory.length)
                            : Translation.tr("Recent history")
                    }
                    onClicked: root._setActiveView("history")
                }
            }

            // Input Card (Top: write / paste cleanly)
            TextCanvas {
                id: inputCanvas
                objectName: "translatorInputCanvas"
                isInput: true
                Layout.fillWidth: true
                Layout.preferredHeight: Math.max(132, Math.min(220, Math.round(root.height * 0.36)))
                Layout.minimumHeight: 120
                headerLabel: root.effectiveSourceDisplayName
                placeholderText: Translation.tr("Enter or paste text to translate...")
                onInputTextChanged: {
                    if (!root.inputField || root.inputField.text.trim().length === 0) {
                        translateTimer.stop();
                        root._requestGen += 1;
                        root._inFlightGen = root._requestGen;
                        root._inFlightSourceText = "";
                        translateProc.running = false;
                        root.translating = false;
                        root.errorMessage = "";
                        root.translatedText = "";
                        root.detectedSourceLanguage = "";
                    } else {
                        root.errorMessage = "";
                        translateTimer.restart();
                    }
                }
                onSubmitRequested: root.triggerImmediateTranslate()

                GroupButton {
                    id: pasteButton
                    objectName: "translatorPasteButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Paste and translate")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: "content_paste"
                            color: root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1
                        }
                    }
                    StyledToolTip { text: Translation.tr("Paste") }
                    onClicked: {
                        const clip = String(Quickshell.clipboardText ?? "");
                        if (root.inputField && clip.length > 0) {
                            root.inputField.text = clip;
                            root.triggerImmediateTranslate();
                        }
                    }
                }

                GroupButton {
                    id: deleteButton
                    objectName: "translatorClearInputButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    enabled: (inputCanvas.inputTextArea?.text?.length ?? 0) > 0
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Clear text")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: "close"
                            color: deleteButton.enabled
                                ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext)
                        }
                    }
                    StyledToolTip { text: Translation.tr("Clear") }
                    onClicked: {
                        if (root.inputField)
                            root.inputField.text = "";
                        root._requestGen += 1;
                        root._inFlightGen = root._requestGen;
                        root._inFlightSourceText = "";
                        translateProc.running = false;
                        root.translating = false;
                        root.errorMessage = "";
                        root.translatedText = "";
                        root.detectedSourceLanguage = "";
                    }
                }
            }

            // Network / rate-limit error banner with one-click Retry
            Rectangle {
                id: errorBanner
                objectName: "translatorErrorBanner"
                visible: root.errorMessage.length > 0 && !root.translating
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: Math.max(36, errorRow.implicitHeight + 12)
                radius: root.abyssMode ? 10 : Appearance.rounding.small
                color: Appearance.colors.colErrorContainer

                RowLayout {
                    id: errorRow
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 8
                        topMargin: 6
                        bottomMargin: 6
                    }
                    spacing: 8

                    MaterialSymbol {
                        text: "wifi_off"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnErrorContainer
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.errorMessage
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colOnErrorContainer
                    }

                    GroupButton {
                        id: retryButton
                        objectName: "translatorRetryButton"
                        baseHeight: 28
                        baseWidth: retryRow.implicitWidth + 16
                        buttonRadius: Appearance.rounding.small
                        colBackground: Appearance.colors.colError
                        colBackgroundHover: Qt.darker(Appearance.colors.colError, 1.08)
                        colBackgroundActive: Qt.darker(Appearance.colors.colError, 1.15)
                        Accessible.name: Translation.tr("Retry translation")
                        contentItem: Item {
                            implicitWidth: retryRow.implicitWidth
                            implicitHeight: retryRow.implicitHeight
                            Row {
                                id: retryRow
                                anchors.centerIn: parent
                                spacing: 4
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    iconSize: Appearance.font.pixelSize.smaller
                                    text: "refresh"
                                    color: Appearance.colors.colOnError
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("Retry")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnError
                                }
                            }
                        }
                        onClicked: root.triggerImmediateTranslate()
                    }
                }
            }

            // Output Card (Expands seamlessly to fill remaining height with crisp left alignment)
            TextCanvas {
                id: outputCanvas
                objectName: "translatorOutputCanvas"
                isInput: false
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 152
                busy: root.translating
                headerLabel: LangCatalog.labelFor(root.targetLanguage)
                headerBadge: (root.sourceLanguage === "auto" && root.detectedSourceLanguage.length > 0)
                    ? Translation.tr("Detected: %1").arg(LangCatalog.labelFor(root.detectedSourceLanguage))
                    : ""
                placeholderText: Translation.tr("Translation goes here...")
                text: root.translatedText.trim().length > 0 ? root.translatedText : ""

                GroupButton {
                    id: listenButton
                    objectName: "translatorListenButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    enabled: outputCanvas.displayedText.trim().length > 0
                    toggled: root.speaking
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    colBackgroundToggledActive: Appearance.colors.colPrimaryContainerActive
                    Accessible.name: root.speaking ? Translation.tr("Stop reading") : Translation.tr("Listen")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: root.speaking ? "stop_circle" : "volume_up"
                            color: root.speaking
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnPrimaryContainer,
                                    Appearance.colors.colPrimaryContainer,
                                    5.0
                                )
                                : (listenButton.enabled
                                    ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                    : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext))
                        }
                    }
                    StyledToolTip {
                        text: root.speaking ? Translation.tr("Stop") : Translation.tr("Listen")
                    }
                    onClicked: {
                        if (root.speaking)
                            root.stopSpeaking();
                        else
                            root.speakText(outputCanvas.displayedText);
                    }
                }

                GroupButton {
                    id: copyButton
                    objectName: "translatorCopyOutputButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    enabled: outputCanvas.displayedText.trim().length > 0
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Copy translation")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: root.outputCopiedRecently ? "check" : "content_copy"
                            color: root.outputCopiedRecently
                                ? (root.abyssMode ? AbyssStyle.accent : Appearance.colors.colPrimary)
                                : (copyButton.enabled
                                    ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                    : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext))
                        }
                    }
                    StyledToolTip {
                        text: root.outputCopiedRecently ? Translation.tr("Copied") : Translation.tr("Copy")
                    }
                    onClicked: {
                        Quickshell.clipboardText = outputCanvas.displayedText;
                        root.outputCopiedRecently = true;
                        copyFeedbackTimer.restart();
                    }
                }

                GroupButton {
                    id: useAsInputButton
                    objectName: "translatorPromoteOutputButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    enabled: outputCanvas.displayedText.trim().length > 0 && root.canSwapLanguages
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Use translation as input")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: "north"
                            color: useAsInputButton.enabled
                                ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext)
                        }
                    }
                    StyledToolTip { text: Translation.tr("Translate back") }
                    onClicked: root.swapLanguages()
                }

                GroupButton {
                    id: searchButton
                    objectName: "translatorSearchOutputButton"
                    baseWidth: 34
                    baseHeight: 34
                    buttonRadius: Appearance.rounding.small
                    enabled: outputCanvas.displayedText.trim().length > 0
                    colBackground: root.colButtonSurface
                    colBackgroundHover: root.colButtonHover
                    colBackgroundActive: root.colButtonActive
                    Accessible.name: Translation.tr("Search web")
                    contentItem: Item {
                        implicitWidth: 20
                        implicitHeight: 20
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.larger
                            text: "travel_explore"
                            color: searchButton.enabled
                                ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                                : (root.abyssMode ? (Appearance.m3colors.darkmode ? Qt.alpha(AbyssStyle.textColorMuted, 0.55) : Appearance.colors.colOnLayer1Inactive) : Appearance.colors.colSubtext)
                        }
                    }
                    StyledToolTip { text: Translation.tr("Search web") }
                    onClicked: {
                        let query = outputCanvas.displayedText;
                        for (let site of (Config.options?.search?.excludedSites ?? [])) {
                            query += ` -site:${site}`;
                        }
                        const base = Config.options?.search?.engineBaseUrl ?? "https://www.google.com/search?q=";
                        Qt.openUrlExternally(base + encodeURIComponent(query));
                    }
                }
            }
        }

        // View 2: Full-Tab In-Place Language Picker (zero popup)
        TranslatorLanguagePicker {
            id: languagePicker
            objectName: "translatorLanguagePicker"
            anchors.fill: parent
            visible: root.activeView === "language"
            abyssMode: root.abyssMode
            isTarget: root.languageSelectorTarget
            languages: root.languages
            currentCode: root.languageSelectorTarget ? root.targetLanguage : root.sourceLanguage
            oppositeCode: root.languageSelectorTarget ? root.sourceLanguage : root.targetLanguage
            recentCodes: root.recentLanguages
            onLanguageSelected: code => root.applyLanguageSelection(root.languageSelectorTarget, code)
            onCloseRequested: root._setActiveView("main")
        }

        // View 3: Full-Tab In-Place Recent History
        TranslatorHistoryView {
            id: historyView
            objectName: "translatorHistoryView"
            anchors.fill: parent
            visible: root.activeView === "history"
            abyssMode: root.abyssMode
            entries: root.translationHistory
            undoAvailable: root.historyUndoAvailable
            onEntrySelected: entry => {
                if (!entry) return;
                if (entry.from && entry.from !== "auto") {
                    root.sourceLanguage = LangCatalog.normalizeCode(entry.from);
                    Config.setNestedValue("language.translator.sourceLanguage", root.sourceLanguage);
                } else {
                    root.sourceLanguage = "auto";
                    Config.setNestedValue("language.translator.sourceLanguage", "auto");
                }
                if (entry.to) {
                    root.targetLanguage = LangCatalog.normalizeCode(entry.to);
                    Config.setNestedValue("language.translator.targetLanguage", root.targetLanguage);
                }
                root.detectedSourceLanguage = entry.detectedFrom ? LangCatalog.normalizeCode(entry.detectedFrom) : "";
                if (root.inputField)
                    root.inputField.text = String(entry.source ?? "");
                translateTimer.stop();
                root.translatedText = String(entry.target ?? "");
                root._setActiveView("main");
            }
            onEntryDeleteRequested: entryId => root.deleteHistoryEntry(entryId)
            onEntryPinToggled: entryId => root.togglePinHistoryEntry(entryId)
            onClearAllRequested: root.clearAllHistory()
            onUndoClearRequested: root.undoClearHistory()
            onCloseRequested: root._setActiveView("main")
        }
    }
}
