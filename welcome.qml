//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env ALIS_STANDALONE_WINDOW=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Placement
import "modules/abyss/looks/AbyssLayoutPresets.js" as LayoutPresets

Scope {
    id: root
    readonly property Item wizardContentItem: wizardPanel.contentItem
    property string firstRunFilePath: FileUtils.trimFileProtocol(Directories.firstRunFilePath)
    property string firstRunFileContent: "This file is just here to confirm you've been greeted :>"
    property int currentStep: 0

    // ─── Responsive scale ───
    readonly property real screenWidth: focusedScreen?.width ?? 1920
    readonly property real screenHeight: focusedScreen?.height ?? 1080
    readonly property bool compact: screenHeight < 1000
    readonly property bool veryCompact: screenHeight < 720
    readonly property int screenPadding: compact ? 22 : 52
    readonly property int cardPadding: compact ? 22 : 34
    readonly property real stepWidth: Math.min(720, Math.max(320, screenWidth - 2 * screenPadding - 2 * cardPadding))
    readonly property int totalSteps: 5
    property var focusedScreen: GlobalStates.primaryScreen

    // 3-tier Power Profile adaptive motion & output targeting
    readonly property bool powerSaver: AbyssRenderPolicy.powerSaver
    readonly property string activeOutputName: {
        const screenName = String((wizardPanel.screen?.name ?? "") || (root.focusedScreen?.name ?? ""))
        if (screenName.length > 0)
            return screenName
        return String(Quickshell.screens?.[0]?.name ?? "")
    }
    onActiveOutputNameChanged: {
        if (Config.ready)
            root.selectedDesktopPresetId = root._detectCurrentDesktopPresetId()
    }

    // Stepped solid Abyss tonal surfaces anchored on colLayer1Base (zero per-box gradients)
    readonly property color colSurfaceL0: Appearance.colors.colLayer0Base
    readonly property color colSurfaceL1: Appearance.colors.colLayer1Base
    readonly property real tonalDir: Qt.color(colSurfaceL1).hslLightness > 0.86 ? -1 : 1
    readonly property color colSurfaceL2: ColorUtils.tonalStep(colSurfaceL1, tonalDir * 0.024, 1.05)
    readonly property color colSurfaceL3: ColorUtils.tonalStep(colSurfaceL1, tonalDir * 0.048, 1.08)
    readonly property color colSurfaceHover: ColorUtils.tonalStep(colSurfaceL1, tonalDir * 0.068, 1.10)
    readonly property color colToggledBg: Appearance.colors.colPrimaryContainer
    readonly property color colToggledBgHover: Appearance.colors.colPrimaryContainerHover
    readonly property color colOnToggled: ColorUtils.ensureReadable(
        Appearance.colors.colOnPrimaryContainer,
        colToggledBg,
        5.5
    )

    readonly property string userGreetingName: {
        const name = String(SystemInfo.displayName || SystemInfo.username || "").trim()
        return name.length > 0 ? name : ""
    }

    function _toFileUrl(rawPath: string): string {
        const s = String(rawPath ?? "").trim()
        if (s.length === 0) return ""
        if (s.startsWith("file://") || s.startsWith("qrc:") || s.startsWith("http://") || s.startsWith("https://"))
            return s
        return "file://" + s.replace(/%/g, "%25").replace(/#/g, "%23").replace(/\?/g, "%3F")
    }

    function _fileBaseName(rawPath: string): string {
        const s = FileUtils.trimFileProtocol(String(rawPath ?? "")).trim()
        if (s.length === 0) return ""
        const idx = s.lastIndexOf("/")
        return idx >= 0 ? s.slice(idx + 1) : s
    }

    readonly property string wallpaperPath: Config.options?.background?.wallpaperPath ?? ""
    readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(wallpaperPath)
    readonly property string wallpaperPreviewPath: {
        void Wallpapers.videoFirstFrames
        if (!wallpaperIsVideo)
            return root._toFileUrl(wallpaperPath)
        const cachedFrame = Wallpapers.getVideoFirstFramePath(wallpaperPath)
        if (cachedFrame.length > 0)
            return root._toFileUrl(cachedFrame)
        return root._toFileUrl(Config.options?.background?.thumbnailPath ?? "")
    }

    // Use MaterialThemeLoader directly so Light/Dark switches execute via bash
    // with proper Config persistence and forced colors.json reload.
    function setColorMode(dark: bool): void {
        if (Appearance.m3colors.darkmode === dark)
            return
        MaterialThemeLoader.setDarkMode(dark)
    }

    // Built-in desktop module presets shared with Edit Desktop
    readonly property var builtInDesktopPresets: LayoutPresets.builtInPresets(Placement)
    property string selectedDesktopPresetId: _detectCurrentDesktopPresetId()

    function _presetSignature(placements, mods, includeEdgeStyle: bool): string {
        const list = Placement.normalize(placements ?? [], "top").map(p => ({
            id: p.id,
            kind: p.kind,
            edge: p.edge,
            position: Math.round(Number(p.position ?? 0) * 1000),
            enabled: p.enabled !== false,
            detached: p.detached === true,
            cornerWrap: p.cornerWrap === true
        }))
        if (!includeEdgeStyle)
            return JSON.stringify(list)
        return JSON.stringify({
            placements: list,
            edgeSizes: Placement.edgeMap(mods?.edgeSizes),
            edgeThicknesses: Placement.edgeMap(mods?.edgeThicknesses),
            edgeJoinModules: Placement.edgeMap(mods?.edgeJoinModules)
        })
    }

    function _detectCurrentDesktopPresetId(): string {
        const rawMods = Config.options?.abyss?.modules
        const outName = root.activeOutputName
        const effMods = Placement.optionsForOutput(rawMods, outName)
        const effPlacements = Placement.resolve(rawMods, outName, [])
        const fullSig = _presetSignature(effPlacements, effMods, true)
        for (let i = 0; i < builtInDesktopPresets.length; ++i) {
            const p = builtInDesktopPresets[i]
            if (_presetSignature(p.modules?.placements ?? [], p.modules, true) === fullSig)
                return p.id
        }
        const posSig = _presetSignature(effPlacements, effMods, false)
        for (let i = 0; i < builtInDesktopPresets.length; ++i) {
            const p = builtInDesktopPresets[i]
            if (_presetSignature(p.modules?.placements ?? [], p.modules, false) === posSig)
                return p.id
        }
        return ""
    }

    function applyDesktopPreset(preset): void {
        if (!preset || typeof preset !== "object") return
        const normalized = LayoutPresets.normalizePreset(preset, Placement, true)
        if (!normalized) return
        const mods = normalized.modules
        const outName = root.activeOutputName
        const writes = Placement.saveProfile(
            Config.options?.abyss?.modules,
            outName,
            mods.placements,
            mods.gap,
            false,
            mods.edgeSizes,
            mods.singleModuleExpansion,
            mods.size,
            mods.edgeThicknesses,
            mods.edgeWidthAffectsModules,
            mods.edgeJoinModules,
            mods.edgeModuleRadii,
            mods.edgeRoundZeroCorners
        )
        if (outName.length === 0)
            writes["abyss.modules.outputLayouts"] = []
        writes["abyss.positions"] = normalized.positions
        writes["abyss.companion.edge"] = normalized.companion.edge
        writes["abyss.companion.along"] = normalized.companion.along
        Config.setNestedValues(writes)
        root.selectedDesktopPresetId = normalized.id
    }

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready)
                root.selectedDesktopPresetId = root._detectCurrentDesktopPresetId()
        }
    }

    Connections {
        target: Wallpapers
        function onChanged(): void {
            MaterialThemeLoader.scheduleReload()
        }
    }

    // ─── Step transition & 4-way keyboard navigation state ───
    property var _visitedSteps: ({ 0: true })
    property int _outgoingStep: -1
    property int _slideDir: 1
    property real _slideProgress: 1.0

    property string focusZone: "tabs" // "tabs" | "content" | "footer"
    property int focusRow: 0
    property int focusCol: 0
    property int footerFocusIndex: 1 // 0 = Back, 1 = Continue / Get Started
    property bool keyboardNavActive: false
    property int wallpaperCount: 0
    property string integrationsSection: "builtin"
    property int integrationsItemCount: 6

    signal activateFocusedOption(int stepIndex, int row, int col)
    signal ensureWallpaperVisible(int index)

    function goToStep(nextIndex: int): void {
        const clamped = Math.max(0, Math.min(root.totalSteps - 1, nextIndex))
        if (clamped === root.currentStep)
            return
        if (!root._visitedSteps[clamped]) {
            const nextVisited = Object.assign({}, root._visitedSteps)
            nextVisited[clamped] = true
            root._visitedSteps = nextVisited
        }
        root._slideDir = clamped > root.currentStep ? 1 : -1
        root._outgoingStep = root.currentStep
        root.currentStep = clamped
        root.focusRow = 0
        root.focusCol = 0
        if (root.focusZone === "footer" && clamped === 0)
            root.footerFocusIndex = 1
        if (Appearance.animationsEnabled) {
            stepSlideAnim.stop()
            root._slideProgress = 0.0
            stepSlideAnim.start()
        } else {
            root._outgoingStep = -1
            root._slideProgress = 1.0
        }
    }

    function stepRowWidths(stepIdx: int): var {
        if (stepIdx === 0)
            return [3]
        if (stepIdx === 1)
            return root.wallpaperCount > 0 ? [root.wallpaperCount, 3] : [3]
        if (stepIdx === 2) {
            const base = [Math.max(1, root.builtInDesktopPresets.length), 2, 3]
            return root.stepWidth >= 500
                ? base.concat([2, 2, 2])
                : base.concat([1, 1, 1, 1, 1, 1])
        }
        if (stepIdx === 3) {
            const cols = root.stepWidth >= 500 ? 2 : 1
            const out = [2]
            const count = Math.max(0, root.integrationsItemCount)
            for (let off = 0; off < count; off += cols)
                out.push(Math.min(cols, count - off))
            return out
        }
        if (stepIdx === 4)
            return [1, 1, 1, 1, 3]
        return [1]
    }

    function isOptionFocused(stepIdx: int, row: int, col: int): bool {
        return root.keyboardNavActive
            && root.currentStep === stepIdx
            && root.focusZone === "content"
            && root.focusRow === row
            && root.focusCol === col
    }

    function handleNavKey(key: int, modifiers: int): bool {
        if (key === Qt.Key_Escape) {
            root.finish(true)
            return true
        }
        const modMask = modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
        if (modMask === Qt.AltModifier) {
            if (key === Qt.Key_H) {
                root.keyboardNavActive = true
                root.focusZone = "tabs"
                root.goToStep(root.currentStep - 1)
                return true
            }
            if (key === Qt.Key_L) {
                root.keyboardNavActive = true
                root.focusZone = "tabs"
                root.goToStep(root.currentStep + 1)
                return true
            }
            return false
        }
        const isHjkl = key === Qt.Key_H || key === Qt.Key_J || key === Qt.Key_K || key === Qt.Key_L
        if (isHjkl && modMask !== 0)
            return false
        if (key === Qt.Key_BracketLeft || key === Qt.Key_PageUp || key === Qt.Key_Backtab) {
            root.keyboardNavActive = true
            root.focusZone = "tabs"
            root.goToStep(root.currentStep - 1)
            return true
        }
        if (key === Qt.Key_BracketRight || key === Qt.Key_PageDown || key === Qt.Key_Tab) {
            root.keyboardNavActive = true
            root.focusZone = "tabs"
            root.goToStep(root.currentStep + 1)
            return true
        }

        const rows = root.stepRowWidths(root.currentStep)
        if (key === Qt.Key_Left || key === Qt.Key_H) {
            root.keyboardNavActive = true
            if (root.focusZone === "tabs") {
                root.goToStep(root.currentStep - 1)
            } else if (root.focusZone === "content") {
                const w = rows[root.focusRow] ?? 1
                if (w <= 1) {
                    root.goToStep(root.currentStep - 1)
                } else {
                    root.focusCol = Math.max(0, root.focusCol - 1)
                    if (root.currentStep === 1 && root.wallpaperCount > 0 && root.focusRow === 0)
                        root.ensureWallpaperVisible(root.focusCol)
                }
            } else {
                if (root.currentStep > 0)
                    root.footerFocusIndex = 0
            }
            return true
        }
        if (key === Qt.Key_Right || key === Qt.Key_L) {
            root.keyboardNavActive = true
            if (root.focusZone === "tabs") {
                root.goToStep(root.currentStep + 1)
            } else if (root.focusZone === "content") {
                const w = rows[root.focusRow] ?? 1
                if (w <= 1) {
                    root.goToStep(root.currentStep + 1)
                } else {
                    root.focusCol = Math.min(w - 1, root.focusCol + 1)
                    if (root.currentStep === 1 && root.wallpaperCount > 0 && root.focusRow === 0)
                        root.ensureWallpaperVisible(root.focusCol)
                }
            } else {
                root.footerFocusIndex = 1
            }
            return true
        }
        if (key === Qt.Key_Down || key === Qt.Key_J) {
            root.keyboardNavActive = true
            if (root.focusZone === "tabs") {
                root.focusZone = "content"
                root.focusRow = 0
                root.focusCol = 0
                if (root.currentStep === 1 && root.wallpaperCount > 0)
                    root.ensureWallpaperVisible(0)
            } else if (root.focusZone === "content") {
                if (root.focusRow < rows.length - 1) {
                    root.focusRow++
                    root.focusCol = Math.min(root.focusCol, Math.max(0, (rows[root.focusRow] ?? 1) - 1))
                } else {
                    root.focusZone = "footer"
                    root.footerFocusIndex = 1
                }
            }
            return true
        }
        if (key === Qt.Key_Up || key === Qt.Key_K) {
            root.keyboardNavActive = true
            if (root.focusZone === "footer") {
                root.focusZone = "content"
                root.focusRow = Math.max(0, rows.length - 1)
                root.focusCol = Math.min(root.focusCol, Math.max(0, (rows[root.focusRow] ?? 1) - 1))
            } else if (root.focusZone === "content") {
                if (root.focusRow > 0) {
                    root.focusRow--
                    root.focusCol = Math.min(root.focusCol, Math.max(0, (rows[root.focusRow] ?? 1) - 1))
                    if (root.currentStep === 1 && root.wallpaperCount > 0 && root.focusRow === 0)
                        root.ensureWallpaperVisible(root.focusCol)
                } else {
                    root.focusZone = "tabs"
                }
            }
            return true
        }
        if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
            if (root.focusZone === "tabs") {
                if (key !== Qt.Key_Space) {
                    if (root.currentStep < root.totalSteps - 1)
                        root.goToStep(root.currentStep + 1)
                    else
                        root.finish(false)
                }
                return true
            }
            if (root.focusZone === "content") {
                root.activateFocusedOption(root.currentStep, root.focusRow, root.focusCol)
                return true
            }
            if (root.footerFocusIndex === 0 && root.currentStep > 0)
                root.goToStep(root.currentStep - 1)
            else if (root.currentStep < root.totalSteps - 1)
                root.goToStep(root.currentStep + 1)
            else
                root.finish(false)
            return true
        }
        return false
    }

    NumberAnimation {
        id: stepSlideAnim
        target: root
        property: "_slideProgress"
        from: 0.0
        to: 1.0
        duration: root.powerSaver ? 150 : Appearance.calcEffectiveDuration(260)
        easing.type: Easing.OutCubic
        onFinished: root._outgoingStep = -1
    }

    Timer {
        id: _stepPrewarmTimer
        property int nextStepToWarm: 1
        interval: 220
        repeat: true
        running: root._contentReady && !root.powerSaver && !root._closing
            && Quickshell.env("QT_QUICK_BACKEND") !== "software"
            && nextStepToWarm < root.totalSteps
        onTriggered: {
            if (stepSlideAnim.running)
                return
            const s = nextStepToWarm
            nextStepToWarm++
            if (s < root.totalSteps && !root._visitedSteps[s]) {
                const nextVisited = Object.assign({}, root._visitedSteps)
                nextVisited[s] = true
                root._visitedSteps = nextVisited
            }
        }
    }

    // ─── Entry/exit animation state ───
    property bool _entryReady: false
    property bool _contentReady: false
    property bool _closing: false
    property bool _wasSkipped: false

    readonly property var steps: [
        {
            icon: "waving_hand",
            title: Translation.tr("Welcome"),
            headline: Translation.tr("Welcome to Alis"),
            subtitle: root.userGreetingName.length > 0
                ? Translation.tr("Glad you're here, %1. Let's tune your workspace in a minute.").arg(root.userGreetingName)
                : Translation.tr("A calm, modular Wayland shell for Niri. Let's tune your workspace.")
        },
        {
            icon: "palette",
            title: Translation.tr("Appearance"),
            headline: Translation.tr("Appearance & wallpaper"),
            subtitle: Translation.tr("Your wallpaper drives the adaptive color palette.")
        },
        {
            icon: "dashboard_customize",
            title: Translation.tr("Desktop"),
            headline: Translation.tr("Desktop & modules"),
            subtitle: Translation.tr("Presets, workspaces, dock and everyday behavior.")
        },
        {
            icon: "extension",
            title: Translation.tr("Integrations"),
            headline: Translation.tr("Integrations"),
            subtitle: Translation.tr("Enable built-in and optional Alis plugins.")
        },
        {
            icon: "celebration",
            title: Translation.tr("Ready"),
            headline: Translation.tr("You're all set"),
            subtitle: Translation.tr("Core shortcuts and quick ways to explore.")
        }
    ]

    property var _postExitCommand: null

    function finish(skipped: bool): void {
        if (root._closing) return
        root._closing = true
        root._wasSkipped = skipped
        Config.setNestedValue("welcomeWizard.completed", !skipped)
        Config.setNestedValue("welcomeWizard.skipped", skipped)
        root._contentReady = false
        root._entryReady = false
        _exitTimer.start()
    }

    function launchAndFinish(cmd: var): void {
        if (root._closing) return
        root._postExitCommand = cmd
        root.finish(false)
    }

    Timer {
        id: _exitTimer
        interval: Appearance.animationsEnabled ? (root.powerSaver ? 140 : 220) : 0
        repeat: false
        onTriggered: {
            wizardPanel.visible = false
            _launchTimer.start()
        }
    }

    Timer {
        id: _launchTimer
        interval: 100
        repeat: false
        onTriggered: {
            if (Array.isArray(root._postExitCommand) && root._postExitCommand.length > 0) {
                Quickshell.execDetached(root._postExitCommand)
            } else if (!root._wasSkipped) {
                Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Welcome to Alis"), Translation.tr("Press Super+/ for all keyboard shortcuts."), "-a", "Alis"])
            }
            _quitTimer.start()
        }
    }

    Timer {
        id: _quitTimer
        interval: 60
        repeat: false
        onTriggered: Qt.quit()
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        Config.readWriteDelay = 0
        Qt.callLater(() => MaterialThemeLoader.reapplyTheme())
        if (root.wallpaperIsVideo)
            Wallpapers.ensureVideoFirstFrame(root.wallpaperPath)
        if (Appearance.animationsEnabled) {
            _entryTimer.start()
        } else {
            root._entryReady = true
            root._contentReady = true
        }
    }

    Timer {
        id: _entryTimer
        interval: 40
        repeat: false
        onTriggered: {
            root._entryReady = true
            _contentEntryTimer.start()
        }
    }
    Timer {
        id: _contentEntryTimer
        interval: root.powerSaver ? 30 : 70
        repeat: false
        onTriggered: root._contentReady = true
    }

    component FocusOutline: Rectangle {
        property bool focused: false
        property real outlineRadius: Appearance.rounding.normal
        anchors.fill: parent
        z: 10
        radius: outlineRadius
        color: "transparent"
        visible: focused
        border.width: 2
        border.color: Appearance.colors.colPrimary
    }

    PanelWindow {
        id: wizardPanel
        visible: true
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "quickshell:welcome"
        // Sit on Top layer below AbyssPerimeter so live Desktop Modules,
        // Dock, and wallpaper transitions stay visible around the wizard.
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: root._closing ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive
        anchors { top: true; bottom: true; left: true; right: true }
        implicitWidth: root.focusedScreen?.width ?? 1920
        implicitHeight: root.focusedScreen?.height ?? 1080

        // ─── Translucent scrim (keeps live wallpaper & screen-edge modules visible) ───
        Rectangle {
            id: scrim
            objectName: "welcomeScrim"
            anchors.fill: parent
            color: Appearance.colors.colScrim
            opacity: !root._entryReady ? 0.0
                : (root.currentStep === 2 ? 0.16
                : (root.currentStep === 1 ? 0.24 : 0.40))
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.powerSaver ? 150 : Appearance.calcEffectiveDuration(260)
                    easing.type: Easing.OutCubic
                }
            }
        }

        // Absorb background clicks
        MouseArea {
            anchors.fill: parent
            onClicked: wizardCard.forceActiveFocus()
        }

        // ─── Main Wizard Card (no unused OpacityMask FBO) ───
        Item {
            id: wizardCard
            anchors.centerIn: parent
            width: Math.max(420, Math.min(920, Math.min(parent.width, root.screenWidth) - 2 * root.screenPadding))
            height: Math.max(420, Math.min(Math.min(parent.height, root.screenHeight) - 2 * root.screenPadding, 660))
            focus: true
            activeFocusOnTab: true

            transformOrigin: Item.Center
            scale: (root._contentReady || root.powerSaver) ? 1.0 : 0.95
            opacity: root._contentReady ? 1.0 : 0.0
            Behavior on scale {
                enabled: Appearance.animationsEnabled && !root.powerSaver
                NumberAnimation {
                    duration: Appearance.calcEffectiveDuration(300)
                    easing.type: Appearance.animation.elementMoveEnter.type
                    easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve
                }
            }
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.powerSaver ? 150 : Appearance.calcEffectiveDuration(260)
                    easing.type: Easing.OutCubic
                }
            }

            Keys.onPressed: event => {
                event.accepted = root.handleNavKey(event.key, event.modifiers)
            }

            StyledRectangularShadow {
                target: cardBg
                visible: !root.powerSaver
            }

            Rectangle {
                id: cardBg
                anchors.fill: parent
                radius: Appearance.rounding.large
                color: root.colSurfaceL1
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
                clip: true

                Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }

                MouseArea {
                    anchors.fill: parent
                    onClicked: event => {
                        wizardCard.forceActiveFocus()
                        event.accepted = true
                    }
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.cardPadding
                spacing: root.compact ? 12 : 18

                // ── Top Stepper & Headline ──
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: stepperRow.implicitHeight

                        Row {
                            id: stepperRow
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: 0

                            Repeater {
                                model: root.steps
                                Row {
                                    required property int index
                                    required property var modelData

                                    ColumnLayout {
                                        spacing: 4

                                        Rectangle {
                                            id: stepCircle
                                            Layout.alignment: Qt.AlignHCenter
                                            implicitWidth: root.compact ? 30 : 36
                                            implicitHeight: implicitWidth
                                            radius: implicitWidth / 2

                                            color: index < root.currentStep ? root.colToggledBg
                                                 : index === root.currentStep ? Appearance.colors.colPrimary
                                                 : root.colSurfaceL2

                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                                            Behavior on scale {
                                                enabled: Appearance.animationsEnabled && !root.powerSaver
                                                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
                                            }
                                            scale: index === root.currentStep ? 1.08 : 1.0

                                            Rectangle {
                                                anchors.fill: parent
                                                anchors.margins: -3
                                                radius: width / 2
                                                color: "transparent"
                                                visible: root.keyboardNavActive && root.focusZone === "tabs" && index === root.currentStep
                                                border.width: 2
                                                border.color: Appearance.colors.colPrimary
                                            }

                                            MaterialSymbol {
                                                anchors.centerIn: parent
                                                text: index < root.currentStep ? "check" : modelData.icon
                                                iconSize: index === root.currentStep ? 18 : 16
                                                color: index < root.currentStep ? root.colOnToggled
                                                     : index === root.currentStep ? Appearance.colors.colOnPrimary
                                                     : Appearance.colors.colSubtext
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    root.keyboardNavActive = false
                                                    root.focusZone = "tabs"
                                                    root.goToStep(index)
                                                    wizardCard.forceActiveFocus()
                                                }
                                            }
                                        }

                                        StyledText {
                                            Layout.alignment: Qt.AlignHCenter
                                            Layout.preferredWidth: root.compact ? 58 : 72
                                            visible: !root.veryCompact
                                            text: modelData.title
                                            horizontalAlignment: Text.AlignHCenter
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            font.weight: index === root.currentStep ? Font.DemiBold : Font.Normal
                                            color: index === root.currentStep
                                                ? Appearance.colors.colOnLayer1
                                                : Appearance.colors.colSubtext
                                            elide: Text.ElideRight
                                        }
                                    }

                                    // Vertically aligned to stepCircle center across compact and normal heights
                                    Item {
                                        visible: index < root.steps.length - 1
                                        width: root.compact ? 28 : 40
                                        height: 3
                                        y: Math.round((stepCircle.implicitHeight - height) / 2)

                                        Rectangle {
                                            anchors.fill: parent
                                            radius: 1.5
                                            color: root.colSurfaceL3
                                        }

                                        Rectangle {
                                            height: parent.height
                                            radius: 1.5
                                            color: Appearance.colors.colPrimary
                                            width: index < root.currentStep ? parent.width : 0
                                            Behavior on width {
                                                enabled: Appearance.animationsEnabled
                                                NumberAnimation {
                                                    duration: Appearance.animation.elementMoveFast.duration
                                                    easing.type: Easing.OutCubic
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        id: headlineRowContainer
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        implicitHeight: headlineRow.implicitHeight

                        RowLayout {
                            id: headlineRow
                            objectName: "headlineRow"
                            anchors.horizontalCenter: parent.horizontalCenter
                            spacing: root.compact ? 8 : 10

                            StyledText {
                                id: welcomeHeadline
                                objectName: "welcomeHeadline"
                                Layout.maximumWidth: Math.max(0, headlineRowContainer.width - (welcomeEmblem.visible ? welcomeEmblem.implicitWidth + headlineRow.spacing : 0))
                                Layout.minimumWidth: 0
                                Layout.alignment: Qt.AlignVCenter
                                text: root.steps[root.currentStep].headline
                                horizontalAlignment: Text.AlignHCenter
                                font.family: Appearance.font.family.title
                                font.pixelSize: root.compact ? Appearance.font.pixelSize.huge : Appearance.font.pixelSize.hugeass
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                id: welcomeEmblem
                                objectName: "welcomeEmblem"
                                visible: root.currentStep === 0
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: root.compact ? 32 : 36
                                implicitHeight: implicitWidth
                                radius: root.compact ? 11 : 12
                                color: root.colToggledBg

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "water_drop"
                                    iconSize: root.compact ? 18 : 20
                                    color: root.colOnToggled
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 560
                        Layout.alignment: Qt.AlignHCenter
                        text: root.steps[root.currentStep].subtitle
                        horizontalAlignment: Text.AlignHCenter
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    height: 1
                    color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.20)
                }

                // ── Directional Sliding Step Viewport ──
                Item {
                    id: stepViewport
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // Step 0: Welcome (always instantiated)
                    Item {
                        id: stepPage0
                        readonly property int pageIndex: 0
                        readonly property bool isCurrent: root.currentStep === pageIndex
                        readonly property bool isOutgoing: root._outgoingStep === pageIndex && root._slideProgress < 1.0
                        readonly property real slideDist: root.powerSaver ? 0 : Math.round(Math.min(180, Math.max(72, stepViewport.width * 0.24)))
                        x: 0
                        y: 0
                        width: stepViewport.width
                        height: stepViewport.height
                        visible: isCurrent || isOutgoing
                        transform: Translate {
                            x: stepPage0.isCurrent
                                ? (1.0 - root._slideProgress) * root._slideDir * stepPage0.slideDist
                                : (stepPage0.isOutgoing ? -root._slideProgress * root._slideDir * stepPage0.slideDist : 0)
                        }
                        opacity: isCurrent
                            ? Math.min(1.0, root._slideProgress * 1.15)
                            : (isOutgoing ? Math.max(0.0, 1.0 - root._slideProgress * 1.25) : 0.0)

                        WelcomeContent {
                            id: welcomePage
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                        }
                        ScrollEdgeFade { target: welcomePage; color: root.colSurfaceL1 }
                    }

                    // Step 1: Appearance & Wallpaper (lazy instantiated on visit; zero vertical scroll)
                    Item {
                        id: stepPage1
                        readonly property int pageIndex: 1
                        readonly property bool isCurrent: root.currentStep === pageIndex
                        readonly property bool isOutgoing: root._outgoingStep === pageIndex && root._slideProgress < 1.0
                        readonly property real slideDist: root.powerSaver ? 0 : Math.round(Math.min(180, Math.max(72, stepViewport.width * 0.24)))
                        x: 0
                        y: 0
                        width: stepViewport.width
                        height: stepViewport.height
                        visible: isCurrent || isOutgoing
                        transform: Translate {
                            x: stepPage1.isCurrent
                                ? (1.0 - root._slideProgress) * root._slideDir * stepPage1.slideDist
                                : (stepPage1.isOutgoing ? -root._slideProgress * root._slideDir * stepPage1.slideDist : 0)
                        }
                        opacity: isCurrent
                            ? Math.min(1.0, root._slideProgress * 1.15)
                            : (isOutgoing ? Math.max(0.0, 1.0 - root._slideProgress * 1.25) : 0.0)

                        Loader {
                            id: themeLoader
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: root.stepWidth
                            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                            active: Boolean(root._visitedSteps[1])
                            sourceComponent: ThemeContent {
                                anchors.fill: parent
                            }
                        }
                    }

                    // Step 2: Desktop & Modules (lazy instantiated on visit)
                    Item {
                        id: stepPage2
                        readonly property int pageIndex: 2
                        readonly property bool isCurrent: root.currentStep === pageIndex
                        readonly property bool isOutgoing: root._outgoingStep === pageIndex && root._slideProgress < 1.0
                        readonly property real slideDist: root.powerSaver ? 0 : Math.round(Math.min(180, Math.max(72, stepViewport.width * 0.24)))
                        x: 0
                        y: 0
                        width: stepViewport.width
                        height: stepViewport.height
                        visible: isCurrent || isOutgoing
                        transform: Translate {
                            x: stepPage2.isCurrent
                                ? (1.0 - root._slideProgress) * root._slideDir * stepPage2.slideDist
                                : (stepPage2.isOutgoing ? -root._slideProgress * root._slideDir * stepPage2.slideDist : 0)
                        }
                        opacity: isCurrent
                            ? Math.min(1.0, root._slideProgress * 1.15)
                            : (isOutgoing ? Math.max(0.0, 1.0 - root._slideProgress * 1.25) : 0.0)

                        Loader {
                            id: desktopLoader
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: root.stepWidth
                            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                            active: Boolean(root._visitedSteps[2])
                            sourceComponent: Item {
                                DesktopContent { id: desktopStepFlick; anchors.fill: parent }
                                ScrollEdgeFade { target: desktopStepFlick; color: root.colSurfaceL1 }
                            }
                        }
                    }

                    // Step 3: Integrations (Built-in & Optional plugins, lazy instantiated on visit)
                    Item {
                        id: stepPage3
                        readonly property int pageIndex: 3
                        readonly property bool isCurrent: root.currentStep === pageIndex
                        readonly property bool isOutgoing: root._outgoingStep === pageIndex && root._slideProgress < 1.0
                        readonly property real slideDist: root.powerSaver ? 0 : Math.round(Math.min(180, Math.max(72, stepViewport.width * 0.24)))
                        x: 0
                        y: 0
                        width: stepViewport.width
                        height: stepViewport.height
                        visible: isCurrent || isOutgoing
                        transform: Translate {
                            x: stepPage3.isCurrent
                                ? (1.0 - root._slideProgress) * root._slideDir * stepPage3.slideDist
                                : (stepPage3.isOutgoing ? -root._slideProgress * root._slideDir * stepPage3.slideDist : 0)
                        }
                        opacity: isCurrent
                            ? Math.min(1.0, root._slideProgress * 1.15)
                            : (isOutgoing ? Math.max(0.0, 1.0 - root._slideProgress * 1.25) : 0.0)

                        Loader {
                            id: integrationsLoader
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: root.stepWidth
                            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                            active: Boolean(root._visitedSteps[3])
                            sourceComponent: Item {
                                IntegrationsContent { id: integrationsStepFlick; anchors.fill: parent }
                                ScrollEdgeFade { target: integrationsStepFlick; color: root.colSurfaceL1 }
                            }
                        }
                    }

                    // Step 4: Ready (lazy instantiated on visit)
                    Item {
                        id: stepPage4
                        readonly property int pageIndex: 4
                        readonly property bool isCurrent: root.currentStep === pageIndex
                        readonly property bool isOutgoing: root._outgoingStep === pageIndex && root._slideProgress < 1.0
                        readonly property real slideDist: root.powerSaver ? 0 : Math.round(Math.min(180, Math.max(72, stepViewport.width * 0.24)))
                        x: 0
                        y: 0
                        width: stepViewport.width
                        height: stepViewport.height
                        visible: isCurrent || isOutgoing
                        transform: Translate {
                            x: stepPage4.isCurrent
                                ? (1.0 - root._slideProgress) * root._slideDir * stepPage4.slideDist
                                : (stepPage4.isOutgoing ? -root._slideProgress * root._slideDir * stepPage4.slideDist : 0)
                        }
                        opacity: isCurrent
                            ? Math.min(1.0, root._slideProgress * 1.15)
                            : (isOutgoing ? Math.max(0.0, 1.0 - root._slideProgress * 1.25) : 0.0)

                        Loader {
                            id: readyLoader
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: root.stepWidth
                            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                            active: Boolean(root._visitedSteps[4])
                            sourceComponent: Item {
                                ReadyContent { id: readyStepFlick; anchors.fill: parent }
                                ScrollEdgeFade { target: readyStepFlick; color: root.colSurfaceL1 }
                            }
                        }
                    }
                }

                // ── Footer Navigation (keyboard hint always dead-center regardless of Back button visibility) ──
                Item {
                    id: footerBar
                    objectName: "welcomeFooterBar"
                    Layout.fillWidth: true
                    implicitHeight: 38

                    RippleButton {
                        id: backNavButton
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.currentStep > 0
                        focusPolicy: Qt.NoFocus
                        implicitHeight: 38
                        implicitWidth: backBtnRow.implicitWidth + 28
                        buttonRadius: Appearance.rounding.full
                        colBackground: root.colSurfaceL2
                        colBackgroundHover: root.colSurfaceHover
                        onClicked: {
                            root.keyboardNavActive = false
                            root.goToStep(root.currentStep - 1)
                            wizardCard.forceActiveFocus()
                        }
                        FocusOutline {
                            focused: root.keyboardNavActive && root.focusZone === "footer" && root.footerFocusIndex === 0
                            outlineRadius: Appearance.rounding.full
                        }
                        contentItem: Item {
                            implicitWidth: backBtnRow.implicitWidth
                            implicitHeight: backBtnRow.implicitHeight
                            Row {
                                id: backBtnRow
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "arrow_back"
                                    iconSize: 16
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Back")
                                    horizontalAlignment: Text.AlignHCenter
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                        }
                    }

                    Row {
                        id: footerHintRow
                        objectName: "welcomeFooterHint"
                        anchors.centerIn: parent
                        spacing: 6
                        opacity: 0.68
                        visible: wizardCard.width >= 480

                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            KeyboardKey { key: "←" }
                            KeyboardKey { key: "↑" }
                            KeyboardKey { key: "↓" }
                            KeyboardKey { key: "→" }
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: wizardCard.width >= 600
                            text: "· hjkl"
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Translation.tr("navigate")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: wizardCard.width >= 660
                            text: "·"
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                        }
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: wizardCard.width >= 660
                            spacing: 4
                            KeyboardKey { key: "Enter" }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("select")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }

                    RippleButton {
                        id: nextNavButton
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        focusPolicy: Qt.NoFocus
                        implicitHeight: 38
                        implicitWidth: nextBtnRow.implicitWidth + 32
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        onClicked: {
                            root.keyboardNavActive = false
                            if (root.currentStep < root.totalSteps - 1) {
                                root.goToStep(root.currentStep + 1)
                                wizardCard.forceActiveFocus()
                            } else {
                                root.finish(false)
                            }
                        }
                        FocusOutline {
                            focused: root.keyboardNavActive && root.focusZone === "footer" && root.footerFocusIndex === 1
                            outlineRadius: Appearance.rounding.full
                        }
                        contentItem: Item {
                            implicitWidth: nextBtnRow.implicitWidth
                            implicitHeight: nextBtnRow.implicitHeight
                            Row {
                                id: nextBtnRow
                                anchors.centerIn: parent
                                spacing: 6
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.currentStep === root.totalSteps - 1
                                        ? Translation.tr("Get Started")
                                        : Translation.tr("Continue")
                                    horizontalAlignment: Text.AlignHCenter
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnPrimary
                                }
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.currentStep === root.totalSteps - 1 ? "check" : "arrow_forward"
                                    iconSize: 16
                                    color: Appearance.colors.colOnPrimary
                                }
                            }
                        }
                    }
                }
            }

            // Top-right Skip button
            RippleButton {
                id: skipButton
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.topMargin: 14
                anchors.rightMargin: 14
                focusPolicy: Qt.NoFocus
                visible: root.currentStep < root.totalSteps - 1
                opacity: visible ? (hovered ? 1.0 : 0.72) : 0
                Behavior on opacity { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }

                implicitHeight: 30
                implicitWidth: skipRow.implicitWidth + 20
                buttonRadius: Appearance.rounding.full
                colBackground: "transparent"
                colBackgroundHover: root.colSurfaceHover
                onClicked: root.finish(true)

                contentItem: Item {
                    implicitWidth: skipRow.implicitWidth
                    implicitHeight: skipRow.implicitHeight
                    Row {
                        id: skipRow
                        anchors.centerIn: parent
                        spacing: 4
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Translation.tr("Skip")
                            horizontalAlignment: Text.AlignHCenter
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                        }
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "close"
                            iconSize: 14
                            color: Appearance.colors.colSubtext
                        }
                    }
                }

                StyledToolTip {
                    text: Translation.tr("Re-open anytime with: alis welcome")
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STEP 0 — WELCOME
    // ═══════════════════════════════════════════════════════════════════════
    component MiniDesktopScreen: Rectangle {
        id: rootScreen
        property color skyColor: root.colSurfaceL0
        property color sunColor: Appearance.colors.colPrimary
        property color hillBackColor: Appearance.colors.colSecondaryContainer
        property color hillFrontColor: Appearance.colors.colPrimaryContainer
        property color edgeColor: root.colSurfaceL3
        property color accentColor: Appearance.colors.colPrimary
        property color inkColor: Appearance.colors.colOnLayer1
        property real edgeBarHeight: 14
        property real sideEdgeWidth: 5
        property bool showDock: false
        property bool animateColors: false
        default property alias screenContent: viewportArea.data

        radius: 10
        color: edgeColor
        border.width: 1
        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
        clip: true
        Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

        // Top Screen Edge module strip
        Item {
            anchors { top: parent.top; left: parent.left; right: parent.right }
            height: rootScreen.edgeBarHeight

            Row {
                anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
                spacing: 4
                Rectangle {
                    width: 8; height: 5; radius: 2.5; color: rootScreen.accentColor
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
                Rectangle {
                    width: 16; height: 4; radius: 2; anchors.verticalCenter: parent.verticalCenter
                    color: Qt.alpha(rootScreen.inkColor, 0.28)
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
            }

            Row {
                anchors.centerIn: parent
                spacing: 4
                Rectangle {
                    width: 16; height: 5; radius: 2.5; color: rootScreen.accentColor
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
                Rectangle {
                    width: 6; height: 5; radius: 2.5
                    color: Qt.alpha(rootScreen.inkColor, 0.28)
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
                Rectangle {
                    width: 6; height: 5; radius: 2.5
                    color: Qt.alpha(rootScreen.inkColor, 0.28)
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
            }

            Row {
                anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                spacing: 4
                Rectangle {
                    width: 10; height: 4; radius: 2
                    color: Qt.alpha(rootScreen.inkColor, 0.28)
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
                Rectangle {
                    width: 10; height: 4; radius: 2
                    color: Qt.alpha(rootScreen.inkColor, 0.28)
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
            }
        }

        // Inner desktop viewport framed cleanly inside Abyss Screen Edges
        Item {
            id: viewportArea
            anchors {
                top: parent.top
                topMargin: rootScreen.edgeBarHeight
                left: parent.left
                leftMargin: rootScreen.sideEdgeWidth
                right: parent.right
                rightMargin: rootScreen.sideEdgeWidth
                bottom: parent.bottom
                bottomMargin: rootScreen.sideEdgeWidth
            }
            clip: true

            Rectangle {
                z: -2
                anchors.fill: parent
                radius: 7
                color: rootScreen.skyColor
                clip: true
                Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

                Rectangle {
                    width: Math.max(16, Math.round(parent.height * 0.17))
                    height: width
                    radius: width / 2
                    x: Math.round(parent.width * 0.74)
                    y: Math.round(parent.height * 0.13)
                    color: rootScreen.sunColor
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }

                Rectangle {
                    width: Math.round(parent.width * 0.88)
                    height: Math.round(parent.height * 0.72)
                    radius: height / 2
                    x: Math.round(parent.width * 0.26)
                    y: Math.round(parent.height * 0.62)
                    color: rootScreen.hillBackColor
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }

                Rectangle {
                    width: Math.round(parent.width * 0.96)
                    height: Math.round(parent.height * 0.74)
                    radius: height / 2
                    x: -Math.round(parent.width * 0.18)
                    y: Math.round(parent.height * 0.72)
                    color: rootScreen.hillFrontColor
                    Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                }
            }

            // Optional miniature Dock fused cleanly into bottom Screen Edge
            Rectangle {
                z: 2
                visible: rootScreen.showDock
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: -4
                width: 96
                height: 18
                radius: 7
                color: rootScreen.edgeColor
                Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.top: parent.top
                    anchors.topMargin: 4
                    spacing: 6
                    Rectangle {
                        width: 9; height: 7; radius: 3; color: rootScreen.accentColor
                        Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                    }
                    Rectangle {
                        width: 9; height: 7; radius: 3; color: Qt.alpha(rootScreen.inkColor, 0.35)
                        Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                    }
                    Rectangle {
                        width: 9; height: 7; radius: 3; color: Qt.alpha(rootScreen.inkColor, 0.35)
                        Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                    }
                    Rectangle {
                        width: 9; height: 7; radius: 3; color: Qt.alpha(rootScreen.inkColor, 0.35)
                        Behavior on color { enabled: rootScreen.animateColors && Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                    }
                }
            }
        }
    }

    component WelcomeContent: Flickable {
        id: welcomeFlickable
        width: root.stepWidth
        contentHeight: welcomeColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        bottomMargin: 12
        topMargin: Math.max(8, Math.min(24, (height - contentHeight - 12) / 2))

        property int hoveredPillar: -1
        property int _pendingHoverPillar: -1
        readonly property int keyboardPillar: (root.currentStep === 0
            && root.keyboardNavActive
            && root.focusZone === "content"
            && root.focusRow === 0
            && root.focusCol >= 0
            && root.focusCol <= 2) ? root.focusCol : -1
        readonly property int activePillar: keyboardPillar >= 0 ? keyboardPillar : hoveredPillar

        Timer {
            id: _hoverEnterTimer
            interval: 85
            repeat: false
            onTriggered: {
                if (welcomeFlickable.keyboardPillar < 0 && stageHover.hovered)
                    welcomeFlickable.hoveredPillar = welcomeFlickable._pendingHoverPillar
            }
        }

        Timer {
            id: _hoverExitTimer
            interval: 130
            repeat: false
            onTriggered: {
                if (welcomeFlickable.keyboardPillar < 0 && !stageHover.hovered) {
                    welcomeFlickable._pendingHoverPillar = -1
                    welcomeFlickable.hoveredPillar = -1
                }
            }
        }

        Connections {
            target: root
            function onCurrentStepChanged(): void {
                if (root.currentStep !== 0) {
                    _hoverEnterTimer.stop()
                    _hoverExitTimer.stop()
                    welcomeFlickable._pendingHoverPillar = -1
                    welcomeFlickable.hoveredPillar = -1
                }
            }
            function onKeyboardNavActiveChanged(): void {
                if (root.keyboardNavActive) {
                    _hoverEnterTimer.stop()
                    _hoverExitTimer.stop()
                    welcomeFlickable._pendingHoverPillar = -1
                    welcomeFlickable.hoveredPillar = -1
                }
            }
        }

        Component {
            id: preview0Comp
            // ── PREVIEW 0: ABYSS STYLE (Borderless Pyramid Popup + LiquidMorph Window) ──
            RowLayout {
                id: preview0
                objectName: "welcomePillarPreview_0"
                spacing: 12

                property real tier0Open: 0.0
                property real tier1Open: 0.0
                property real winOpen: 0.0
                readonly property bool animActive: root.currentStep === 0 && wizardPanel.visible && root._slideProgress >= 0.999 && welcomeFlickable.activePillar === 0

                Component.onCompleted: {
                    tier0Open = 0.0
                    tier1Open = 0.0
                    winOpen = 0.0
                    abyssPreviewLoop.restart()
                }

                SequentialAnimation {
                    id: abyssPreviewLoop
                    running: preview0.animActive
                    loops: Animation.Infinite
                    PauseAnimation { duration: 220 }
                    ParallelAnimation {
                        NumberAnimation { target: preview0; property: "tier0Open"; to: 1.0; duration: 300; easing.type: Easing.OutCubic }
                        NumberAnimation { target: preview0; property: "winOpen"; to: 1.0; duration: 640; easing.type: Easing.OutCubic }
                    }
                    NumberAnimation { target: preview0; property: "tier1Open"; to: 1.0; duration: 260; easing.type: Easing.OutCubic }
                    PauseAnimation { duration: 950 }
                    NumberAnimation { target: preview0; property: "tier1Open"; to: 0.0; duration: 220; easing.type: Easing.InCubic }
                    ParallelAnimation {
                        NumberAnimation { target: preview0; property: "tier0Open"; to: 0.0; duration: 260; easing.type: Easing.InCubic }
                        NumberAnimation { target: preview0; property: "winOpen"; to: 0.0; duration: 560; easing.type: Easing.InCubic }
                    }
                    PauseAnimation { duration: 280 }
                }

                // Left Desktop Screen: Borderless Pyramid Popup fused seamlessly to top edge
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    spacing: 5

                    MiniDesktopScreen {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        skyColor: root.colSurfaceL0
                        sunColor: Qt.alpha(Appearance.colors.colPrimary, 0.50)
                        hillBackColor: root.colSurfaceL1
                        hillFrontColor: root.colSurfaceL2
                        edgeColor: root.colSurfaceL3
                        accentColor: Appearance.colors.colPrimary
                        inkColor: Appearance.colors.colOnLayer1
                        edgeBarHeight: 14
                        sideEdgeWidth: 5
                        showDock: false

                        // Tier 0 Popup: zero border, fused flush with top Screen Edge
                        Item {
                            id: pyrTier0Wrap
                            objectName: "welcomePyramidTier0"
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 0
                            width: Math.min(168, Math.round(parent.width * 0.62))
                            height: Math.round(40 * preview0.tier0Open)
                            clip: true
                            opacity: Math.min(1, preview0.tier0Open * 1.6)

                            Rectangle {
                                width: parent.width
                                height: 48
                                y: -8
                                radius: 9
                                color: root.colSurfaceL3
                                border.width: 0

                                RowLayout {
                                    anchors { fill: parent; topMargin: 13; leftMargin: 10; rightMargin: 10; bottomMargin: 7 }
                                    spacing: 7
                                    Rectangle { width: 16; height: 16; radius: 5; color: root.colToggledBg }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3
                                        Rectangle { Layout.fillWidth: true; height: 5; radius: 2.5; color: Appearance.colors.colOnLayer1; opacity: 0.72 }
                                        Rectangle { width: 58; height: 4; radius: 2; color: Appearance.colors.colSubtext; opacity: 0.45 }
                                    }
                                }
                            }
                        }

                        // Tier 1 Nested Popup: zero border, fused seamlessly beneath Tier 0
                        Item {
                            id: pyrTier1Wrap
                            objectName: "welcomePyramidTier1"
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: pyrTier0Wrap.height
                            width: Math.round(pyrTier0Wrap.width * 0.62)
                            height: Math.round(28 * preview0.tier1Open)
                            clip: true
                            opacity: Math.min(1, preview0.tier1Open * 1.6)

                            Rectangle {
                                width: parent.width
                                height: 36
                                y: -8
                                radius: 8
                                color: root.colSurfaceL3
                                border.width: 0

                                Row {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: 3
                                    spacing: 5
                                    Rectangle { width: 8; height: 8; radius: 4; color: Appearance.colors.colPrimary }
                                    Rectangle { width: 42; height: 5; radius: 2.5; color: Appearance.colors.colOnLayer1; opacity: 0.76 }
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Translation.tr("Pyramid Popup")
                        horizontalAlignment: Text.AlignHCenter
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                    }
                }

                // Right Desktop Screen: LiquidMorph Window appear & disappear animation
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    spacing: 5

                    MiniDesktopScreen {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        skyColor: root.colSurfaceL0
                        sunColor: Qt.alpha(Appearance.colors.colPrimary, 0.50)
                        hillBackColor: root.colSurfaceL1
                        hillFrontColor: root.colSurfaceL2
                        edgeColor: root.colSurfaceL3
                        accentColor: Appearance.colors.colPrimary
                        inkColor: Appearance.colors.colOnLayer1
                        edgeBarHeight: 14
                        sideEdgeWidth: 5
                        showDock: false

                        Item {
                            id: liquidStage
                            anchors.fill: parent
                            readonly property real p: preview0.winOpen
                            readonly property real riseT: Math.min(1.0, p / 0.68)
                            readonly property real smoothRise: riseT * riseT * (3.0 - 2.0 * riseT)
                            readonly property real expandT: Math.max(0.0, Math.min(1.0, (p - 0.24) / 0.76))
                            readonly property real smoothExpand: expandT * expandT * (3.0 - 2.0 * expandT)
                            readonly property real dropPeak: Math.sin(Math.min(1.0, Math.max(0.0, (p - 0.04) / 0.64)) * Math.PI)
                            readonly property real neckFactor: Math.max(0.0, 1.0 - Math.abs(p - 0.16) / 0.22) * (p > 0.01 ? 1.0 : 0.0)
                            readonly property real targetW: Math.round(width * 0.68)
                            readonly property real targetH: Math.round(height * 0.68)
                            readonly property real curW: 22 + (targetW - 22) * smoothExpand
                            readonly property real curH: 18 + (targetH - 18) * smoothExpand + 8 * dropPeak

                            // Bottom Screen Edge liquid neck bulge matching abyss-liquid-open/close
                            Rectangle {
                                visible: liquidStage.neckFactor > 0.02
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: parent.height - height + 10
                                width: Math.round(44 * (0.65 + 0.35 * liquidStage.neckFactor))
                                height: Math.round(22 * liquidStage.neckFactor) + 10
                                radius: width / 2
                                color: root.colSurfaceL3
                                opacity: liquidStage.neckFactor
                            }

                            // Droplet morphing smoothly into Application Window
                            Rectangle {
                                id: liquidWinBody
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.max(12, Math.round(liquidStage.curW * (1.0 - 0.10 * liquidStage.dropPeak)))
                                height: Math.max(12, Math.round(liquidStage.curH))
                                y: Math.round((liquidStage.height - 6) + ((liquidStage.height - liquidStage.targetH) * 0.5 - (liquidStage.height - 6)) * liquidStage.smoothRise - height * (1.0 - liquidStage.smoothExpand) * 0.3)
                                radius: Math.max(7, Math.round(Math.min(width, height) * 0.5 * (1.0 - liquidStage.smoothExpand) + 7 * liquidStage.smoothExpand))
                                color: ColorUtils.mix(root.colSurfaceL3, root.colSurfaceL2, liquidStage.smoothExpand)
                                border.width: liquidStage.smoothExpand > 0.35 ? 1 : 0
                                border.color: Qt.alpha(Appearance.colors.colPrimary, 0.36 * liquidStage.smoothExpand)
                                opacity: Math.min(1.0, liquidStage.p * 4.5)
                                clip: true

                                ColumnLayout {
                                    anchors { fill: parent; margins: 7 }
                                    spacing: 5
                                    opacity: Math.max(0.0, (liquidStage.p - 0.56) / 0.36)
                                    visible: opacity > 0.01

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 4
                                        Rectangle { width: 6; height: 6; radius: 3; color: Appearance.colors.colPrimary }
                                        Rectangle { width: 6; height: 6; radius: 3; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.3) }
                                        Rectangle { width: 28; height: 4; radius: 2; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.45) }
                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        spacing: 6
                                        Rectangle {
                                            width: 24
                                            Layout.fillHeight: true
                                            radius: 5
                                            color: root.colSurfaceL1
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            spacing: 5
                                            Rectangle { Layout.fillWidth: true; Layout.fillHeight: true; radius: 5; color: root.colToggledBg }
                                            Rectangle { Layout.fillWidth: true; height: 14; radius: 4; color: root.colSurfaceL1 }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Translation.tr("LiquidMorph")
                        horizontalAlignment: Text.AlignHCenter
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                    }
                }
            }
        }

        Component {
            id: preview1Comp
            // ── PREVIEW 1: ADAPTIVE THEME (Full Desktop Screen + 1 Centered Window auto-morphing palette) ──
            Item {
                id: preview1
                objectName: "welcomePillarPreview_1"

                property int activeIdx: 0
                readonly property bool animActive: root.currentStep === 0 && wizardPanel.visible && root._slideProgress >= 0.999 && welcomeFlickable.activePillar === 1
                readonly property var palettes: [
                    {
                        name: Translation.tr("Current"),
                        sky: root.colSurfaceL0,
                        sun: Appearance.colors.colPrimary,
                        hillBack: Appearance.colors.colSecondaryContainer,
                        hillFront: Appearance.colors.colPrimaryContainer,
                        edge: root.colSurfaceL3,
                        winBg: root.colSurfaceL1,
                        winCard: root.colSurfaceL2,
                        accent: Appearance.colors.colPrimary,
                        onAccent: Appearance.colors.colOnPrimary,
                        secondary: Appearance.colors.colSecondary,
                        tertiary: Appearance.colors.colTertiary,
                        ink: Appearance.colors.colOnLayer1
                    },
                    {
                        name: "Forest",
                        sky: "#0f1c15",
                        sun: "#8fe0a8",
                        hillBack: "#224231",
                        hillFront: "#182e23",
                        edge: "#1b2e24",
                        winBg: "#15251d",
                        winCard: "#20382c",
                        accent: "#76d498",
                        onAccent: "#0d2416",
                        secondary: "#a9e0bc",
                        tertiary: "#d9c27a",
                        ink: "#e4f2e8"
                    },
                    {
                        name: "Sunset",
                        sky: "#211211",
                        sun: "#ffb48c",
                        hillBack: "#592b24",
                        hillFront: "#381c19",
                        edge: "#331b19",
                        winBg: "#281615",
                        winCard: "#3d2320",
                        accent: "#ff956e",
                        onAccent: "#2b1008",
                        secondary: "#ffd0ad",
                        tertiary: "#f28482",
                        ink: "#fbeae5"
                    },
                    {
                        name: "Ocean",
                        sky: "#0d1824",
                        sun: "#80caff",
                        hillBack: "#1c3a57",
                        hillFront: "#13283d",
                        edge: "#162738",
                        winBg: "#11202e",
                        winCard: "#1b3146",
                        accent: "#6ec1ff",
                        onAccent: "#091b2b",
                        secondary: "#a9dbff",
                        tertiary: "#8ce9d8",
                        ink: "#e6f2fc"
                    }
                ]
                readonly property var pal: palettes[Math.max(0, Math.min(palettes.length - 1, activeIdx))]

                Timer {
                    interval: 2000
                    repeat: true
                    running: preview1.animActive
                    onTriggered: preview1.activeIdx = (preview1.activeIdx + 1) % preview1.palettes.length
                }

                MiniDesktopScreen {
                    id: adaptiveDesktop
                    objectName: "welcomeAdaptiveDesktop"
                    anchors.fill: parent
                    animateColors: preview1.animActive && !root.powerSaver
                    showDock: true
                    edgeBarHeight: 15
                    sideEdgeWidth: 6
                    skyColor: preview1.pal.sky
                    sunColor: preview1.pal.sun
                    hillBackColor: preview1.pal.hillBack
                    hillFrontColor: preview1.pal.hillFront
                    edgeColor: preview1.pal.edge
                    accentColor: preview1.pal.accent
                    inkColor: preview1.pal.ink

                    // Centered live-themed application window
                    Rectangle {
                        id: adaptiveWin
                        objectName: "welcomeAdaptiveWindow"
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -4
                        width: Math.max(140, Math.round(parent.width * 0.56))
                        height: Math.max(76, Math.round(parent.height * 0.66))
                        radius: 9
                        color: preview1.pal.winBg
                        border.width: 1
                        border.color: Qt.alpha(preview1.pal.accent, 0.40)
                        clip: true
                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                        Behavior on border.color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

                        ColumnLayout {
                            anchors { fill: parent; margins: 9 }
                            spacing: 7

                            // Window titlebar
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                Rectangle {
                                    width: 7; height: 7; radius: 3.5; color: preview1.pal.accent
                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                }
                                Rectangle {
                                    width: 7; height: 7; radius: 3.5; color: preview1.pal.secondary
                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                }
                                Rectangle {
                                    width: 7; height: 7; radius: 3.5; color: preview1.pal.tertiary
                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                }
                                Item { Layout.fillWidth: true }
                                Rectangle {
                                    implicitWidth: palLabel.implicitWidth + 12
                                    implicitHeight: 16
                                    radius: 8
                                    color: preview1.pal.winCard
                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                    StyledText {
                                        id: palLabel
                                        anchors.centerIn: parent
                                        text: preview1.pal.name
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: preview1.pal.accent
                                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                    }
                                }
                            }

                            // Window split content: sidebar + cards + accent pill
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 8

                                Rectangle {
                                    width: 56
                                    Layout.fillHeight: true
                                    radius: 6
                                    color: preview1.pal.edge
                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

                                    ColumnLayout {
                                        anchors { fill: parent; margins: 5 }
                                        spacing: 4
                                        Rectangle {
                                            Layout.fillWidth: true; height: 11; radius: 4; color: preview1.pal.accent
                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true; height: 8; radius: 4; color: preview1.pal.ink; opacity: 0.20
                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true; height: 8; radius: 4; color: preview1.pal.ink; opacity: 0.20
                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                        }
                                        Item { Layout.fillHeight: true }
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    spacing: 6

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 6
                                        color: preview1.pal.winCard
                                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }

                                        RowLayout {
                                            anchors { fill: parent; margins: 8 }
                                            spacing: 8
                                            Rectangle {
                                                width: 24; height: 24; radius: 7; color: preview1.pal.accent
                                                Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                spacing: 4
                                                Rectangle {
                                                    Layout.fillWidth: true; height: 6; radius: 3; color: preview1.pal.ink; opacity: 0.78
                                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                                }
                                                Rectangle {
                                                    width: 84; height: 4; radius: 2; color: preview1.pal.secondary; opacity: 0.75
                                                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Rectangle {
                                            width: 44; height: 14; radius: 7; color: preview1.pal.accent
                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true; height: 6; radius: 3; color: preview1.pal.tertiary; opacity: 0.85
                                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 400 } }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        Component {
            id: preview2Comp
            // ── PREVIEW 2: POWER AWARE (3 Desktop Screens contrasting Performance vs Balanced vs Power Saver) ──
            RowLayout {
                id: preview2
                objectName: "welcomePillarPreview_2"
                spacing: 10

                property real phase: 0.0
                readonly property bool animActive: root.currentStep === 0 && wizardPanel.visible && root._slideProgress >= 0.999 && welcomeFlickable.activePillar === 2

                Component.onCompleted: {
                    phase = 0.0
                    powerPreviewLoop.restart()
                }

                SequentialAnimation {
                    id: powerPreviewLoop
                    running: preview2.animActive
                    loops: Animation.Infinite
                    PauseAnimation { duration: 220 }
                    NumberAnimation { target: preview2; property: "phase"; from: 0.0; to: 1.0; duration: 600; easing.type: Easing.OutCubic }
                    PauseAnimation { duration: 1000 }
                    NumberAnimation { target: preview2; property: "phase"; from: 1.0; to: 0.0; duration: 500; easing.type: Easing.InCubic }
                    PauseAnimation { duration: 280 }
                }

                Repeater {
                    model: [
                        { id: "perf", icon: "speed",         name: Translation.tr("Performance"), tag: Translation.tr("Liquid & Slide") },
                        { id: "bal",  icon: "balance",       name: Translation.tr("Balanced"),    tag: Translation.tr("Fade + Slide") },
                        { id: "save", icon: "battery_saver", name: Translation.tr("Power Saver"), tag: Translation.tr("Pure Fade") }
                    ]
                    ColumnLayout {
                        id: powerCol
                        required property int index
                        required property var modelData
                        readonly property real p: preview2.phase
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        Layout.fillHeight: true
                        spacing: 5

                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: powerCol.modelData.icon
                                iconSize: 15
                                color: Appearance.colors.colPrimary
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: powerCol.modelData.name
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                            }
                        }

                        MiniDesktopScreen {
                            id: powerDesktop
                            objectName: "welcomePowerDesktop_" + powerCol.index
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            skyColor: root.colSurfaceL0
                            sunColor: Qt.alpha(Appearance.colors.colPrimary, 0.45)
                            hillBackColor: root.colSurfaceL1
                            hillFrontColor: root.colSurfaceL2
                            edgeColor: root.colSurfaceL3
                            accentColor: Appearance.colors.colPrimary
                            inkColor: Appearance.colors.colOnLayer1
                            edgeBarHeight: 11
                            sideEdgeWidth: 4
                            showDock: false

                            // Top edge popup: Performance & Balanced slide down; Power Saver fades cleanly in place
                            Item {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 0
                                width: Math.round(parent.width * 0.52)
                                height: powerCol.index === 2 ? 18 : Math.round(18 * powerCol.p)
                                clip: true
                                opacity: powerCol.index === 2 ? powerCol.p : Math.min(1.0, powerCol.p * 1.6)

                                Rectangle {
                                    width: parent.width
                                    height: 24
                                    y: -6
                                    radius: 6
                                    color: root.colSurfaceL3
                                    border.width: 0
                                    Row {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: 2
                                        spacing: 4
                                        Rectangle { width: 8; height: 4; radius: 2; color: Appearance.colors.colPrimary }
                                        Rectangle { width: 28; height: 4; radius: 2; color: Appearance.colors.colOnLayer1; opacity: 0.55 }
                                    }
                                }
                            }

                            // Center Window:
                            // index 0 (Performance): LiquidMorph droplet rises from bottom edge to center
                            // index 1 (Balanced): Pure Fade at center (while edge popup slides above)
                            // index 2 (Power Saver): Pure Fade at center (both popup & window stationary)
                            Item {
                                id: powerWinStage
                                anchors.fill: parent
                                readonly property real riseT: powerCol.index === 0 ? Math.min(1.0, powerCol.p / 0.68) : 1.0
                                readonly property real smoothRise: riseT * riseT * (3.0 - 2.0 * riseT)
                                readonly property real expT: powerCol.index === 0 ? Math.max(0.0, Math.min(1.0, (powerCol.p - 0.22) / 0.78)) : 1.0
                                readonly property real smoothExp: expT * expT * (3.0 - 2.0 * expT)
                                readonly property real targetW: Math.round(width * 0.66)
                                readonly property real targetH: Math.round(height * 0.52)

                                Rectangle {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.max(12, Math.round(18 + (powerWinStage.targetW - 18) * powerWinStage.smoothExp))
                                    height: Math.max(12, Math.round(14 + (powerWinStage.targetH - 14) * powerWinStage.smoothExp))
                                    y: powerCol.index === 0
                                        ? Math.round((powerWinStage.height - 6) + (((powerWinStage.height - powerWinStage.targetH) * 0.64) - (powerWinStage.height - 6)) * powerWinStage.smoothRise)
                                        : Math.round((powerWinStage.height - powerWinStage.targetH) * 0.64)
                                    radius: Math.max(6, Math.round(Math.min(width, height) * 0.5 * (1.0 - powerWinStage.smoothExp) + 6 * powerWinStage.smoothExp))
                                    color: root.colSurfaceL2
                                    border.width: powerWinStage.smoothExp > 0.4 ? 1 : 0
                                    border.color: Qt.alpha(Appearance.colors.colPrimary, 0.42)
                                    opacity: powerCol.index === 0 ? Math.min(1.0, powerCol.p * 4.5) : powerCol.p
                                    clip: true

                                    ColumnLayout {
                                        anchors { fill: parent; margins: 6 }
                                        spacing: 4
                                        opacity: powerCol.index === 0 ? Math.max(0.0, (powerCol.p - 0.54) / 0.36) : 1.0

                                        Row {
                                            spacing: 3
                                            Rectangle { width: 5; height: 5; radius: 2.5; color: Appearance.colors.colPrimary }
                                            Rectangle { width: 22; height: 4; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: Appearance.colors.colOnLayer1; opacity: 0.6 }
                                        }
                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 4
                                            color: root.colToggledBg
                                        }
                                    }
                                }
                            }
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: modelData.tag
                            horizontalAlignment: Text.AlignHCenter
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }
        }

        ColumnLayout {
            id: welcomeColumn
            width: parent.width
            spacing: 0

            // 3 expressive feature cards — hover or navigate with hjkl/arrows to view live Desktop Screen previews
            Item {
                id: pillarsStage
                objectName: "welcomePillarsStage"
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                implicitHeight: Math.max(root.compact ? 248 : 280, Math.min(360, welcomeFlickable.height - 24))

                HoverHandler {
                    id: stageHover
                    onHoveredChanged: {
                        if (hovered) {
                            _hoverExitTimer.stop()
                        } else if (welcomeFlickable.keyboardPillar < 0) {
                            _hoverEnterTimer.stop()
                            _hoverExitTimer.restart()
                        }
                    }
                }

                readonly property int cardGap: 10
                readonly property real collapsedColWidth: Math.max(80, (width - 2 * cardGap) / 3)
                readonly property var pillarsModel: [
                    {
                        icon: "layers",
                        title: Translation.tr("Abyss Style"),
                        desc: Translation.tr("Pyramid Popups & LiquidMorph")
                    },
                    {
                        icon: "palette",
                        title: Translation.tr("Adaptive Theme"),
                        desc: Translation.tr("Palette pulled from your wallpaper")
                    },
                    {
                        icon: "bolt",
                        title: Translation.tr("Power Aware"),
                        desc: Translation.tr("Performance · Balanced · Power Saver")
                    }
                ]

                Repeater {
                    model: pillarsStage.pillarsModel
                    Rectangle {
                        id: pillarCard
                        required property int index
                        required property var modelData
                        objectName: "welcomePillarCard_" + index

                        readonly property bool isExpanded: welcomeFlickable.activePillar === index
                        readonly property bool isHidden: welcomeFlickable.activePillar >= 0 && !isExpanded
                        readonly property bool isKbFocused: root.isOptionFocused(0, 0, index)

                        x: isExpanded ? 0 : Math.round(index * (pillarsStage.collapsedColWidth + pillarsStage.cardGap))
                        y: 0
                        width: isExpanded ? pillarsStage.width : Math.round(pillarsStage.collapsedColWidth)
                        height: pillarsStage.height
                        z: isExpanded ? 5 : (isHidden ? 0 : 1)
                        opacity: isHidden ? 0.0 : 1.0
                        scale: isHidden && !root.powerSaver ? 0.94 : 1.0
                        visible: opacity > 0.01
                        enabled: !isHidden
                        radius: Appearance.rounding.normal
                        color: (isExpanded || cardHover.hovered) ? root.colSurfaceHover : root.colSurfaceL2
                        border.width: isExpanded ? 1.5 : 1
                        border.color: isExpanded
                            ? Qt.alpha(Appearance.colors.colPrimary, 0.55)
                            : Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)
                        clip: true

                        Behavior on x {
                            enabled: Appearance.animationsEnabled && !root.powerSaver
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                        Behavior on width {
                            enabled: Appearance.animationsEnabled && !root.powerSaver
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }
                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: root.powerSaver ? 140 : 180; easing.type: Easing.OutCubic }
                        }
                        Behavior on scale {
                            enabled: Appearance.animationsEnabled && !root.powerSaver
                            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                        }
                        Behavior on color {
                            enabled: Appearance.animationsEnabled
                            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                        }

                        FocusOutline {
                            focused: pillarCard.isKbFocused
                            outlineRadius: Appearance.rounding.normal
                        }

                        HoverHandler {
                            id: cardHover
                            enabled: !pillarCard.isHidden && welcomeFlickable.activePillar < 0
                            onHoveredChanged: {
                                if (hovered) {
                                    root.keyboardNavActive = false
                                    _hoverExitTimer.stop()
                                    welcomeFlickable._pendingHoverPillar = pillarCard.index
                                    _hoverEnterTimer.restart()
                                }
                            }
                        }

                        // ── Collapsed Vivid Summary Card ──
                        ColumnLayout {
                            anchors {
                                top: parent.top
                                bottom: parent.bottom
                                left: parent.left
                                margins: 12
                            }
                            width: Math.max(120, Math.round(pillarsStage.collapsedColWidth) - 24)
                            spacing: 9
                            visible: !pillarCard.isExpanded

                            // Expressive visual preview artwork visible before hover
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 82
                                radius: Appearance.rounding.small
                                color: root.colSurfaceL1
                                border.width: 1
                                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)
                                clip: true

                                // Card 0 artwork: Borderless Pyramid Popups + Liquid droplet rising from edge
                                Item {
                                    anchors.fill: parent
                                    visible: pillarCard.index === 0

                                    Rectangle {
                                        anchors { top: parent.top; left: parent.left; right: parent.right }
                                        height: 10
                                        color: root.colSurfaceL3
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Rectangle { width: 12; height: 4; radius: 2; color: Appearance.colors.colPrimary }
                                            Rectangle { width: 8; height: 4; radius: 2; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.30) }
                                            Rectangle { width: 8; height: 4; radius: 2; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.30) }
                                        }
                                    }

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        y: 10
                                        width: Math.round(parent.width * 0.54)
                                        height: 20
                                        radius: 6
                                        color: root.colSurfaceL3
                                        Rectangle {
                                            anchors { top: parent.top; left: parent.left; right: parent.right }
                                            height: 6
                                            color: root.colSurfaceL3
                                        }
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 5
                                            Rectangle { width: 10; height: 10; radius: 3; color: root.colToggledBg }
                                            Rectangle { width: 42; height: 4; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: Appearance.colors.colOnLayer1; opacity: 0.68 }
                                        }
                                    }

                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        y: 30
                                        width: Math.round(parent.width * 0.34)
                                        height: 14
                                        radius: 5
                                        color: root.colSurfaceL3
                                        Rectangle {
                                            anchors { top: parent.top; left: parent.left; right: parent.right }
                                            height: 5
                                            color: root.colSurfaceL3
                                        }
                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: 24
                                            height: 4
                                            radius: 2
                                            color: Appearance.colors.colPrimary
                                            opacity: 0.85
                                        }
                                    }

                                    Rectangle {
                                        anchors { bottom: parent.bottom; bottomMargin: 10; horizontalCenter: parent.horizontalCenter }
                                        width: 48
                                        height: 18
                                        radius: 9
                                        color: root.colToggledBg
                                        border.width: 1
                                        border.color: Qt.alpha(Appearance.colors.colPrimary, 0.55)
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Rectangle { width: 6; height: 6; radius: 3; color: Appearance.colors.colPrimary }
                                            Rectangle { width: 18; height: 4; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: root.colOnToggled; opacity: 0.9 }
                                        }
                                    }
                                }

                                // Card 1 artwork: Tinted Wallpaper hills + floating mini Window + extracted Material dots
                                Item {
                                    anchors.fill: parent
                                    visible: pillarCard.index === 1

                                    Rectangle {
                                        anchors.fill: parent
                                        color: root.colSurfaceL0
                                        Rectangle {
                                            width: 18; height: 18; radius: 9
                                            x: Math.round(parent.width * 0.72); y: 12
                                            color: Appearance.colors.colPrimary
                                        }
                                        Rectangle {
                                            width: Math.round(parent.width * 0.9); height: 54; radius: 27
                                            x: Math.round(parent.width * 0.25); y: parent.height - 32
                                            color: Appearance.colors.colSecondaryContainer
                                        }
                                        Rectangle {
                                            width: Math.round(parent.width * 0.95); height: 54; radius: 27
                                            x: -Math.round(parent.width * 0.15); y: parent.height - 24
                                            color: Appearance.colors.colPrimaryContainer
                                        }
                                    }

                                    Rectangle {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -6
                                        width: Math.round(parent.width * 0.58)
                                        height: Math.round(parent.height * 0.50)
                                        radius: 6
                                        color: root.colSurfaceL2
                                        border.width: 1
                                        border.color: Qt.alpha(Appearance.colors.colPrimary, 0.45)
                                        Row {
                                            anchors { top: parent.top; left: parent.left; margins: 6 }
                                            spacing: 4
                                            Rectangle { width: 10; height: 10; radius: 3; color: Appearance.colors.colPrimary }
                                            Rectangle { width: 32; height: 4; radius: 2; anchors.verticalCenter: parent.verticalCenter; color: Appearance.colors.colOnLayer1; opacity: 0.7 }
                                        }
                                    }

                                    Rectangle {
                                        anchors { bottom: parent.bottom; right: parent.right; margins: 7 }
                                        implicitWidth: prePaletteRow.implicitWidth + 10
                                        implicitHeight: 16
                                        radius: 8
                                        color: Qt.alpha(root.colSurfaceL0, 0.84)
                                        Row {
                                            id: prePaletteRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            Repeater {
                                                model: [
                                                    Appearance.colors.colPrimary,
                                                    Appearance.colors.colSecondary,
                                                    Appearance.colors.colTertiary,
                                                    Appearance.colors.colPrimaryContainer
                                                ]
                                                Rectangle {
                                                    required property color modelData
                                                    width: 8; height: 8; radius: 4; color: modelData
                                                }
                                            }
                                        }
                                    }
                                }

                                // Card 2 artwork: 3 stacked visual power-profile motion strips
                                ColumnLayout {
                                    anchors { fill: parent; margins: 10 }
                                    spacing: 6
                                    visible: pillarCard.index === 2

                                    Repeater {
                                        model: [
                                            { icon: "speed", fillRatio: 0.92, col: Appearance.colors.colPrimary },
                                            { icon: "balance", fillRatio: 0.66, col: Appearance.colors.colSecondary },
                                            { icon: "battery_saver", fillRatio: 0.42, col: root.colSurfaceL3 }
                                        ]
                                        Rectangle {
                                            required property int index
                                            required property var modelData
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: 6
                                            color: root.colSurfaceL2

                                            RowLayout {
                                                anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                                spacing: 7
                                                MaterialSymbol {
                                                    text: modelData.icon
                                                    iconSize: 13
                                                    color: index === 0 ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                                                }
                                                Item {
                                                    Layout.fillWidth: true
                                                    height: 6
                                                    Rectangle {
                                                        anchors.fill: parent
                                                        radius: 3
                                                        color: root.colSurfaceL1
                                                    }
                                                    Rectangle {
                                                        width: Math.max(12, Math.round(parent.width * modelData.fillRatio))
                                                        height: parent.height
                                                        radius: 3
                                                        color: modelData.col
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    implicitWidth: 28
                                    implicitHeight: 28
                                    radius: 9
                                    color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.14)

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: pillarCard.modelData.icon
                                        iconSize: 16
                                        color: Appearance.colors.colPrimary
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 1
                                    StyledText {
                                        Layout.fillWidth: true
                                        text: pillarCard.modelData.title
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnLayer1
                                        elide: Text.ElideRight
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        text: pillarCard.modelData.desc
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            Row {
                                spacing: 4
                                opacity: 0.78
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "play_circle"
                                    iconSize: 13
                                    color: Appearance.colors.colPrimary
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Preview")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colPrimary
                                }
                            }
                        }

                        // ── Expanded Live Visual Preview ──
                        ColumnLayout {
                            anchors {
                                top: parent.top
                                bottom: parent.bottom
                                left: parent.left
                                margins: 14
                            }
                            width: Math.max(240, pillarsStage.width - 28)
                            spacing: 10
                            visible: pillarCard.isExpanded

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    implicitWidth: 28
                                    implicitHeight: 28
                                    radius: 9
                                    color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.16)
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: pillarCard.modelData.icon
                                        iconSize: 16
                                        color: Appearance.colors.colPrimary
                                    }
                                }

                                StyledText {
                                    text: pillarCard.modelData.title
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer1
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: "·  " + pillarCard.modelData.desc
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }

                            Loader {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                active: pillarCard.isExpanded
                                sourceComponent: pillarCard.index === 0 ? preview0Comp
                                    : (pillarCard.index === 1 ? preview1Comp : preview2Comp)
                            }
                        }
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STEP 1 — APPEARANCE & WALLPAPER (HERO PREVIEW, ZERO VERTICAL SCROLL)
    // ═══════════════════════════════════════════════════════════════════════
    component ThemeContent: ColumnLayout {
        id: themeContentRoot
        spacing: 10

        property var wallpapersList: []
        readonly property string wallpapersPath: Directories.wallpapersPath
        readonly property real thumbWidth: root.compact ? 104 : 122
        readonly property real thumbHeight: root.compact ? 58 : 68
        readonly property int themeRowIndex: wallpapersList.length > 0 ? 1 : 0

        Component.onCompleted: wallpaperScanProc.running = true

        onWallpapersListChanged: {
            root.wallpaperCount = wallpapersList.length
            if (root.currentStep === 1 && root.focusRow === 0 && root.wallpaperCount > 0)
                root.focusCol = Math.min(root.focusCol, root.wallpaperCount - 1)
        }

        Process {
            id: wallpaperScanProc
            command: [
                "/bin/sh", "-c",
                "find -L \"$1\" -maxdepth 3 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' -o -iname '*.avif' \\) -printf '%C@\\t%p\\n' 2>/dev/null | sort -rn | head -n 36 | cut -f2-",
                "welcome-wp-scan",
                themeContentRoot.wallpapersPath
            ]
            stdout: StdioCollector {
                onStreamFinished: {
                    themeContentRoot.wallpapersList = text.trim().split("\n").filter(p => p.length > 0)
                }
            }
        }

        Connections {
            target: root
            function onActivateFocusedOption(stepIdx: int, row: int, col: int): void {
                if (stepIdx !== 1)
                    return
                if (themeContentRoot.wallpapersList.length > 0 && row === 0) {
                    if (col >= 0 && col < themeContentRoot.wallpapersList.length)
                        Wallpapers.select(themeContentRoot.wallpapersList[col], Appearance.m3colors.darkmode)
                } else if (row === themeContentRoot.themeRowIndex) {
                    if (col === 0)
                        root.setColorMode(false)
                    else if (col === 1)
                        root.setColorMode(true)
                    else if (col === 2)
                        Config.setNestedValue("appearance.softenColors", !(Config.options?.appearance?.softenColors ?? true))
                }
            }
            function onEnsureWallpaperVisible(idx: int): void {
                if (idx >= 0 && idx < themeContentRoot.wallpapersList.length)
                    wallpaperCarousel.positionViewAtIndex(idx, ListView.Contain)
            }
        }

        // Main Hero Wallpaper Card (above Theme controls)
        Rectangle {
            id: wallpaperGroup
            objectName: "welcomeWallpaperGroup"
            Layout.fillWidth: true
            Layout.maximumWidth: 660
            Layout.fillHeight: true
            Layout.alignment: Qt.AlignHCenter
            radius: Appearance.rounding.normal
            color: root.colSurfaceL2

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 10
                spacing: 8

                // Card header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    MaterialSymbol {
                        text: "wallpaper"
                        iconSize: 18
                        color: Appearance.colors.colPrimary
                    }
                    StyledText {
                        text: Translation.tr("Wallpaper & Palette")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                    }
                    Item { Layout.fillWidth: true }
                    StyledText {
                        text: themeContentRoot.wallpapersList.length > 0
                            ? Translation.tr("Recent %1").arg(themeContentRoot.wallpapersList.length)
                            : ""
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: Appearance.colors.colSubtext
                    }
                }

                // Hero current wallpaper preview with Liquid transition & live palette swatches
                Rectangle {
                    id: heroFrame
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 56
                    radius: Appearance.rounding.small
                    color: root.colSurfaceL3
                    clip: true

                    WallpaperCrossfader {
                        id: heroImage
                        objectName: "welcomeHeroWallpaper"
                        anchors.fill: parent
                        source: root.wallpaperPreviewPath
                        fillMode: Image.PreserveAspectCrop
                        wallfxAllowed: false
                        transitionType: {
                            const t = String(Config.options?.background?.transition?.type ?? "alisMelt")
                            if (t === "wallfx" || t.length === 0)
                                return "alisMelt"
                            return t
                        }
                        sourceSize: Qt.size(720, 320)
                    }

                    Rectangle {
                        anchors.fill: parent
                        radius: Appearance.rounding.small
                        color: "transparent"
                        border.width: 1
                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)
                    }

                    // Bottom metadata + live 4-swatch pill
                    Rectangle {
                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                            margins: 8
                        }
                        implicitHeight: heroOverlayRow.implicitHeight + 8
                        radius: Appearance.rounding.full
                        color: Qt.alpha(root.colSurfaceL0, 0.78)
                        border.width: 1
                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)

                        RowLayout {
                            id: heroOverlayRow
                            anchors {
                                fill: parent
                                leftMargin: 10
                                rightMargin: 8
                                topMargin: 4
                                bottomMargin: 4
                            }
                            spacing: 8

                            MaterialSymbol {
                                text: root.wallpaperIsVideo ? "movie" : "image"
                                iconSize: 14
                                color: Appearance.colors.colPrimary
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: root._fileBaseName(root.wallpaperPath) || Translation.tr("Wallpaper")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer1
                                elide: Text.ElideMiddle
                            }

                            Row {
                                spacing: 4
                                Repeater {
                                    model: [
                                        Appearance.colors.colPrimary,
                                        Appearance.colors.colSecondary,
                                        Appearance.colors.colTertiary,
                                        Appearance.colors.colPrimaryContainer
                                    ]
                                    Rectangle {
                                        required property color modelData
                                        width: 12
                                        height: 12
                                        radius: 6
                                        color: modelData
                                        border.width: 1
                                        border.color: Qt.alpha(Appearance.colors.colOnLayer1, 0.25)
                                    }
                                }
                            }
                        }
                    }
                }

                // Horizontal thumbnail strip
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: themeContentRoot.thumbHeight + 8
                    visible: themeContentRoot.wallpapersList.length > 0

                    Rectangle {
                        anchors.fill: parent
                        radius: Appearance.rounding.small
                        color: root.colSurfaceL3
                    }

                    ListView {
                        id: wallpaperCarousel
                        anchors.fill: parent
                        anchors.margins: 4
                        orientation: ListView.Horizontal
                        spacing: 8
                        clip: true
                        cacheBuffer: 480
                        boundsBehavior: Flickable.StopAtBounds
                        model: themeContentRoot.wallpapersList

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
                                wallpaperCarousel.contentX = Math.max(0, Math.min(
                                    Math.max(0, wallpaperCarousel.contentWidth - wallpaperCarousel.width),
                                    wallpaperCarousel.contentX - delta
                                ))
                            }
                        }

                        delegate: Item {
                            id: wpDelegate
                            required property int index
                            required property string modelData
                            readonly property string filePath: modelData
                            readonly property bool isCurrentWallpaper: (Config.options?.background?.wallpaperPath ?? "") === filePath
                            readonly property bool isHovered: wpMouseArea.containsMouse
                            readonly property bool isKbFocused: root.isOptionFocused(1, 0, index)

                            width: themeContentRoot.thumbWidth
                            height: themeContentRoot.thumbHeight

                            Rectangle {
                                anchors.fill: parent
                                radius: 8
                                color: root.colSurfaceL1
                                clip: true

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: wpDelegate.isCurrentWallpaper ? 2 : 0
                                    source: root._toFileUrl(wpDelegate.filePath)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    sourceSize.width: Math.round(themeContentRoot.thumbWidth * 1.25)
                                    sourceSize.height: Math.round(themeContentRoot.thumbHeight * 1.25)
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    color: wpDelegate.isHovered && !wpDelegate.isCurrentWallpaper ? "#40000000" : "transparent"
                                }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 24
                                    height: 24
                                    radius: 12
                                    color: Appearance.colors.colPrimary
                                    visible: wpDelegate.isCurrentWallpaper

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "check"
                                        iconSize: 15
                                        color: Appearance.colors.colOnPrimary
                                    }
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 8
                                color: "transparent"
                                border.width: wpDelegate.isKbFocused ? 2 : (wpDelegate.isCurrentWallpaper ? 2 : 1)
                                border.color: wpDelegate.isKbFocused
                                    ? Appearance.colors.colPrimary
                                    : (wpDelegate.isCurrentWallpaper
                                        ? Appearance.colors.colPrimary
                                        : Qt.alpha(Appearance.colors.colOutlineVariant, 0.25))
                            }

                            MouseArea {
                                id: wpMouseArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.keyboardNavActive = false
                                    Wallpapers.select(wpDelegate.filePath, Appearance.m3colors.darkmode)
                                    wizardCard.forceActiveFocus()
                                }
                            }
                        }
                    }

                    ScrollEdgeFade {
                        target: wallpaperCarousel
                        vertical: false
                        color: root.colSurfaceL2
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: themeContentRoot.thumbHeight + 8
                    visible: themeContentRoot.wallpapersList.length === 0
                    radius: Appearance.rounding.small
                    color: root.colSurfaceL3

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol { Layout.alignment: Qt.AlignHCenter; text: "image"; iconSize: 20; color: Appearance.colors.colSubtext }
                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: Directories.shortHomePath(Directories.wallpapersPath)
                            color: Appearance.colors.colSubtext
                            font.pixelSize: Appearance.font.pixelSize.smaller
                        }
                    }
                }
            }
        }

        // Compact Bottom Theme Bar: Light / Dark + Soften colors
        Rectangle {
            id: themeModeBar
            objectName: "welcomeThemeBar"
            Layout.fillWidth: true
            Layout.maximumWidth: 660
            Layout.alignment: Qt.AlignHCenter
            implicitHeight: 48
            radius: Appearance.rounding.normal
            color: root.colSurfaceL2

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 12
                    rightMargin: 10
                    topMargin: 6
                    bottomMargin: 6
                }
                spacing: 8

                MaterialSymbol {
                    text: "contrast"
                    iconSize: 18
                    color: Appearance.colors.colPrimary
                }

                StyledText {
                    text: Translation.tr("Theme")
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer1
                }

                Row {
                    spacing: 6

                    Repeater {
                        model: [
                            { dark: false, icon: "light_mode", label: Translation.tr("Light") },
                            { dark: true,  icon: "dark_mode",  label: Translation.tr("Dark") }
                        ]
                        RippleButton {
                            id: compactModeBtn
                            required property int index
                            required property var modelData
                            readonly property bool selected: Appearance.m3colors.darkmode === modelData.dark
                            focusPolicy: Qt.NoFocus
                            toggled: selected
                            implicitHeight: 30
                            implicitWidth: compactModeRow.implicitWidth + 20
                            buttonRadius: Appearance.rounding.full
                            colBackground: root.colSurfaceL3
                            colBackgroundHover: root.colSurfaceHover
                            colBackgroundToggled: root.colToggledBg
                            colBackgroundToggledHover: root.colToggledBgHover
                            onClicked: {
                                root.keyboardNavActive = false
                                root.setColorMode(modelData.dark)
                                wizardCard.forceActiveFocus()
                            }
                            FocusOutline {
                                focused: root.isOptionFocused(1, themeContentRoot.themeRowIndex, compactModeBtn.index)
                                outlineRadius: Appearance.rounding.full
                            }
                            contentItem: Item {
                                implicitWidth: compactModeRow.implicitWidth
                                implicitHeight: compactModeRow.implicitHeight
                                Row {
                                    id: compactModeRow
                                    anchors.centerIn: parent
                                    spacing: 5
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: compactModeBtn.modelData.icon
                                        iconSize: 14
                                        color: compactModeBtn.selected ? root.colOnToggled : Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: compactModeBtn.modelData.label
                                        horizontalAlignment: Text.AlignHCenter
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: compactModeBtn.selected ? Font.DemiBold : Font.Medium
                                        color: compactModeBtn.selected ? root.colOnToggled : Appearance.colors.colOnLayer1
                                    }
                                }
                            }
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                ConfigSwitch {
                    Layout.fillWidth: false
                    focusPolicy: Qt.NoFocus
                    buttonIcon: "gradient"
                    text: Translation.tr("Soften colors")
                    checked: Config.options?.appearance?.softenColors ?? true
                    onToggledByUser: checked => {
                        root.keyboardNavActive = false
                        Config.setNestedValue("appearance.softenColors", checked)
                        wizardCard.forceActiveFocus()
                    }
                    FocusOutline {
                        focused: root.isOptionFocused(1, themeContentRoot.themeRowIndex, 2)
                        outlineRadius: 10
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STEP 2 — DESKTOP & MODULES (Presets, Workspaces, Dock & Essentials)
    // ═══════════════════════════════════════════════════════════════════════
    component DesktopContent: Flickable {
        id: desktopFlickable
        width: root.stepWidth
        contentHeight: desktopColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        bottomMargin: 12
        topMargin: Math.max(8, Math.min(24, (height - contentHeight - 12) / 2))

        readonly property int essCols: root.stepWidth >= 500 ? 2 : 1
        readonly property var workspaceOptions: [
            { displayName: Translation.tr("Default"), icon: "workspaces",    value: "default" },
            { displayName: Translation.tr("Pacman"),  icon: "sports_esports", value: "pacman" }
        ]
        readonly property var dockOptions: [
            { displayName: Translation.tr("Bottom"), icon: "arrow_downward", value: "bottom" },
            { displayName: Translation.tr("Left"),   icon: "arrow_back",     value: "left" },
            { displayName: Translation.tr("Right"),  icon: "arrow_forward",  value: "right" }
        ]

        function _toggleEssentialByFlatIndex(idx: int): void {
            if (idx === 0)
                Config.setNestedValue("sounds.notifications", !(Config.options?.sounds?.notifications ?? false))
            else if (idx === 1)
                Config.setNestedValue("gameMode.autoDetect", !(Config.options?.gameMode?.autoDetect ?? true))
            else if (idx === 2)
                Config.setNestedValue("bootGreeting.enable", !(Config.options?.bootGreeting?.enable ?? true))
            else if (idx === 3)
                Config.setNestedValue("audio.protection.enable", !(Config.options?.audio?.protection?.enable ?? true))
        }

        Connections {
            target: root
            function onActivateFocusedOption(stepIdx: int, row: int, col: int): void {
                if (stepIdx !== 2)
                    return
                if (row === 0 && col >= 0 && col < root.builtInDesktopPresets.length) {
                    root.applyDesktopPreset(root.builtInDesktopPresets[col])
                } else if (row === 1 && col >= 0 && col < desktopFlickable.workspaceOptions.length) {
                    Config.setNestedValue("bar.workspaces.style", desktopFlickable.workspaceOptions[col].value)
                } else if (row === 2 && col >= 0 && col < desktopFlickable.dockOptions.length) {
                    Config.setNestedValue("dock.position", desktopFlickable.dockOptions[col].value)
                } else if (desktopFlickable.essCols === 2) {
                    if (row === 3) {
                        if (col === 0)
                            Config.setNestedValue("dock.enable", !(Config.options?.dock?.enable ?? true))
                        else if (col === 1 && (Config.options?.dock?.enable ?? true))
                            Config.setNestedValue("dock.hoverToReveal", !(Config.options?.dock?.hoverToReveal ?? false))
                    } else if (row === 4 || row === 5) {
                        desktopFlickable._toggleEssentialByFlatIndex((row - 4) * 2 + col)
                    }
                } else {
                    if (row === 3)
                        Config.setNestedValue("dock.enable", !(Config.options?.dock?.enable ?? true))
                    else if (row === 4 && (Config.options?.dock?.enable ?? true))
                        Config.setNestedValue("dock.hoverToReveal", !(Config.options?.dock?.hoverToReveal ?? false))
                    else if (row >= 5 && row <= 8)
                        desktopFlickable._toggleEssentialByFlatIndex(row - 5)
                }
            }
        }

        ColumnLayout {
            id: desktopColumn
            width: parent.width
            spacing: 10

            // Desktop Module Preset Card (icon tiles)
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                implicitHeight: presetCardCol.implicitHeight + 20
                radius: Appearance.rounding.normal
                color: root.colSurfaceL2

                ColumnLayout {
                    id: presetCardCol
                    anchors {
                        fill: parent
                        margins: 10
                    }
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        MaterialSymbol {
                            text: "dashboard_customize"
                            iconSize: 18
                            color: Appearance.colors.colPrimary
                        }
                        StyledText {
                            text: Translation.tr("Desktop Module Preset")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer1
                        }
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: root.stepWidth >= 500 ? 4 : 2
                        uniformCellWidths: true
                        columnSpacing: 8
                        rowSpacing: 8

                        Repeater {
                            model: root.builtInDesktopPresets
                            RippleButton {
                                id: presetTileBtn
                                required property int index
                                required property var modelData
                                readonly property bool selected: root.selectedDesktopPresetId === modelData.id
                                Layout.fillWidth: true
                                implicitHeight: 62
                                focusPolicy: Qt.NoFocus
                                toggled: selected
                                buttonRadius: Appearance.rounding.small
                                colBackground: root.colSurfaceL3
                                colBackgroundHover: root.colSurfaceHover
                                colBackgroundToggled: root.colToggledBg
                                colBackgroundToggledHover: root.colToggledBgHover
                                onClicked: {
                                    root.keyboardNavActive = false
                                    root.applyDesktopPreset(presetTileBtn.modelData)
                                    wizardCard.forceActiveFocus()
                                }
                                FocusOutline {
                                    focused: root.isOptionFocused(2, 0, presetTileBtn.index)
                                    outlineRadius: Appearance.rounding.small
                                }
                                contentItem: Item {
                                    anchors.centerIn: parent
                                    implicitWidth: presetBtnCol.implicitWidth
                                    implicitHeight: presetBtnCol.implicitHeight
                                    Column {
                                        id: presetBtnCol
                                        anchors.centerIn: parent
                                        spacing: 4

                                        MaterialSymbol {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: presetTileBtn.modelData.icon ?? "space_dashboard"
                                            iconSize: 20
                                            color: presetTileBtn.selected ? root.colOnToggled : Appearance.colors.colPrimary
                                        }

                                        StyledText {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            text: presetTileBtn.modelData.name
                                            horizontalAlignment: Text.AlignHCenter
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: presetTileBtn.selected ? Font.DemiBold : Font.Medium
                                            color: presetTileBtn.selected ? root.colOnToggled : Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Workspaces Style & Dock Card
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                implicitHeight: dockCardCol.implicitHeight + 20
                radius: Appearance.rounding.normal
                color: root.colSurfaceL2

                ColumnLayout {
                    id: dockCardCol
                    anchors {
                        fill: parent
                        margins: 10
                    }
                    spacing: 8

                    // Row 1: Workspaces Style (Default / Pacman)
                    RowLayout {
                        id: workspacesStyleRow
                        objectName: "welcomeWorkspacesStyleRow"
                        Layout.fillWidth: true
                        spacing: 10

                        MaterialSymbol {
                            text: "workspaces"
                            iconSize: 18
                            color: Appearance.colors.colPrimary
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Workspaces")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer1
                            elide: Text.ElideRight
                        }

                        Row {
                            spacing: 6
                            Repeater {
                                model: desktopFlickable.workspaceOptions
                                RippleButton {
                                    id: wsStyleBtn
                                    required property int index
                                    required property var modelData
                                    readonly property bool selected: (Config.options?.bar?.workspaces?.style ?? "default") === modelData.value
                                    focusPolicy: Qt.NoFocus
                                    toggled: selected
                                    implicitHeight: 30
                                    implicitWidth: wsStyleBtnRow.implicitWidth + 20
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: root.colSurfaceL3
                                    colBackgroundHover: root.colSurfaceHover
                                    colBackgroundToggled: root.colToggledBg
                                    colBackgroundToggledHover: root.colToggledBgHover
                                    onClicked: {
                                        root.keyboardNavActive = false
                                        Config.setNestedValue("bar.workspaces.style", wsStyleBtn.modelData.value)
                                        wizardCard.forceActiveFocus()
                                    }
                                    FocusOutline {
                                        focused: root.isOptionFocused(2, 1, wsStyleBtn.index)
                                        outlineRadius: Appearance.rounding.full
                                    }
                                    contentItem: Item {
                                        implicitWidth: wsStyleBtnRow.implicitWidth
                                        implicitHeight: wsStyleBtnRow.implicitHeight
                                        Row {
                                            id: wsStyleBtnRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: wsStyleBtn.modelData.icon
                                                iconSize: 15
                                                color: wsStyleBtn.selected ? root.colOnToggled : Appearance.colors.colSubtext
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: wsStyleBtn.modelData.displayName
                                                horizontalAlignment: Text.AlignHCenter
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                                font.weight: wsStyleBtn.selected ? Font.DemiBold : Font.Medium
                                                color: wsStyleBtn.selected ? root.colOnToggled : Appearance.colors.colOnLayer1
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.20)
                    }

                    // Row 2: Dock Position
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        MaterialSymbol {
                            text: "dock_to_bottom"
                            iconSize: 18
                            color: Appearance.colors.colPrimary
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Dock Position")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer1
                            elide: Text.ElideRight
                        }

                        Row {
                            spacing: 6
                            Repeater {
                                model: desktopFlickable.dockOptions
                                RippleButton {
                                    id: dockPosBtn
                                    required property int index
                                    required property var modelData
                                    readonly property bool selected: (Config.options?.dock?.position ?? "bottom") === modelData.value
                                    focusPolicy: Qt.NoFocus
                                    toggled: selected
                                    implicitHeight: 30
                                    implicitWidth: dockPosBtnRow.implicitWidth + 20
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: root.colSurfaceL3
                                    colBackgroundHover: root.colSurfaceHover
                                    colBackgroundToggled: root.colToggledBg
                                    colBackgroundToggledHover: root.colToggledBgHover
                                    onClicked: {
                                        root.keyboardNavActive = false
                                        Config.setNestedValue("dock.position", dockPosBtn.modelData.value)
                                        wizardCard.forceActiveFocus()
                                    }
                                    FocusOutline {
                                        focused: root.isOptionFocused(2, 2, dockPosBtn.index)
                                        outlineRadius: Appearance.rounding.full
                                    }
                                    contentItem: Item {
                                        implicitWidth: dockPosBtnRow.implicitWidth
                                        implicitHeight: dockPosBtnRow.implicitHeight
                                        Row {
                                            id: dockPosBtnRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: dockPosBtn.modelData.icon
                                                iconSize: 15
                                                color: dockPosBtn.selected ? root.colOnToggled : Appearance.colors.colSubtext
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: dockPosBtn.modelData.displayName
                                                horizontalAlignment: Text.AlignHCenter
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                                font.weight: dockPosBtn.selected ? Font.DemiBold : Font.Medium
                                                color: dockPosBtn.selected ? root.colOnToggled : Appearance.colors.colOnLayer1
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.20)
                    }

                    GridLayout {
                        Layout.fillWidth: true
                        columns: desktopFlickable.essCols
                        uniformCellWidths: columns > 1
                        columnSpacing: 16
                        rowSpacing: 4

                        ConfigSwitch {
                            focusPolicy: Qt.NoFocus
                            buttonIcon: "dock_to_bottom"
                            text: Translation.tr("Enable Dock")
                            checked: Config.options?.dock?.enable ?? true
                            onToggledByUser: checked => {
                                root.keyboardNavActive = false
                                Config.setNestedValue("dock.enable", checked)
                                wizardCard.forceActiveFocus()
                            }
                            FocusOutline {
                                focused: root.isOptionFocused(2, 3, 0)
                                outlineRadius: 10
                            }
                        }

                        ConfigSwitch {
                            focusPolicy: Qt.NoFocus
                            buttonIcon: "mouse"
                            text: Translation.tr("Auto-hide Dock")
                            enabled: Config.options?.dock?.enable ?? true
                            checked: Config.options?.dock?.hoverToReveal ?? false
                            onToggledByUser: checked => {
                                root.keyboardNavActive = false
                                Config.setNestedValue("dock.hoverToReveal", checked)
                                wizardCard.forceActiveFocus()
                            }
                            FocusOutline {
                                focused: root.isOptionFocused(2, desktopFlickable.essCols === 2 ? 3 : 4, desktopFlickable.essCols === 2 ? 1 : 0)
                                outlineRadius: 10
                            }
                        }
                    }
                }
            }

            // Everyday Essentials Card (strictly without Weather or Desktop Clock toggles)
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                implicitHeight: essentialsGrid.implicitHeight + 18
                radius: Appearance.rounding.normal
                color: root.colSurfaceL2

                GridLayout {
                    id: essentialsGrid
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 10
                        topMargin: 9
                        bottomMargin: 9
                    }
                    columns: desktopFlickable.essCols
                    uniformCellWidths: columns > 1
                    columnSpacing: 16
                    rowSpacing: 4

                    ConfigSwitch {
                        focusPolicy: Qt.NoFocus
                        buttonIcon: "notifications_active"
                        text: Translation.tr("Notification sounds")
                        checked: Config.options?.sounds?.notifications ?? false
                        onToggledByUser: checked => {
                            root.keyboardNavActive = false
                            Config.setNestedValue("sounds.notifications", checked)
                            wizardCard.forceActiveFocus()
                        }
                        FocusOutline {
                            focused: root.isOptionFocused(2, desktopFlickable.essCols === 2 ? 4 : 5, 0)
                            outlineRadius: 10
                        }
                    }
                    ConfigSwitch {
                        focusPolicy: Qt.NoFocus
                        buttonIcon: "sports_esports"
                        text: Translation.tr("Automatic game mode")
                        checked: Config.options?.gameMode?.autoDetect ?? true
                        onToggledByUser: checked => {
                            root.keyboardNavActive = false
                            Config.setNestedValue("gameMode.autoDetect", checked)
                            wizardCard.forceActiveFocus()
                        }
                        FocusOutline {
                            focused: root.isOptionFocused(2, desktopFlickable.essCols === 2 ? 4 : 6, desktopFlickable.essCols === 2 ? 1 : 0)
                            outlineRadius: 10
                        }
                    }
                    ConfigSwitch {
                        focusPolicy: Qt.NoFocus
                        buttonIcon: "waving_hand"
                        text: Translation.tr("Boot greeting")
                        checked: Config.options?.bootGreeting?.enable ?? true
                        onToggledByUser: checked => {
                            root.keyboardNavActive = false
                            Config.setNestedValue("bootGreeting.enable", checked)
                            wizardCard.forceActiveFocus()
                        }
                        FocusOutline {
                            focused: root.isOptionFocused(2, desktopFlickable.essCols === 2 ? 5 : 7, 0)
                            outlineRadius: 10
                        }
                    }
                    ConfigSwitch {
                        focusPolicy: Qt.NoFocus
                        buttonIcon: "hearing"
                        text: Translation.tr("Volume protection")
                        checked: Config.options?.audio?.protection?.enable ?? true
                        onToggledByUser: checked => {
                            root.keyboardNavActive = false
                            Config.setNestedValue("audio.protection.enable", checked)
                            wizardCard.forceActiveFocus()
                        }
                        FocusOutline {
                            focused: root.isOptionFocused(2, desktopFlickable.essCols === 2 ? 5 : 8, desktopFlickable.essCols === 2 ? 1 : 0)
                            outlineRadius: 10
                        }
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STEP 3 — INTEGRATIONS (Built-in & Optional Plugins)
    // ═══════════════════════════════════════════════════════════════════════
    component IntegrationsContent: Flickable {
        id: integrationsFlickable
        objectName: "welcomeIntegrationsContent"
        width: root.stepWidth
        contentHeight: integrationsColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        bottomMargin: 12
        topMargin: Math.max(8, Math.min(24, (height - contentHeight - 12) / 2))

        readonly property int pluginCols: root.stepWidth >= 500 ? 2 : 1
        readonly property var fallbackCatalog: [
            { id: "alis_files",        name: Translation.tr("Alis Files"),        icon: "folder",          desc: Translation.tr("Native GTK4 file manager") },
            { id: "local_music",       name: Translation.tr("Local Music"),       icon: "music_note",      desc: Translation.tr("MPD audio player & queue") },
            { id: "nexus",             name: Translation.tr("Alis Nexus"),        icon: "hub",             desc: Translation.tr("Vault workspace & notes") },
            { id: "planner",           name: Translation.tr("Planner"),           icon: "calendar_month",  desc: Translation.tr("Schedule, Calendar & map") },
            { id: "spaced_repetition", name: Translation.tr("Spaced Repetition"), icon: "school",          desc: Translation.tr("SM-2+ vocabulary study") },
            { id: "exercises_tracker", name: Translation.tr("Exercises Tracker"), icon: "fitness_center",  desc: Translation.tr("Workouts & 3D demo") },
            { id: "tailscale",         name: Translation.tr("Tailscale"),         icon: "vpn_lock",        desc: Translation.tr("Tailnet & tray control") },
            { id: "tlp",               name: Translation.tr("TLP Power"),         icon: "battery_charging_full", desc: Translation.tr("Battery & power rules") },
            { id: "thinkfan",          name: Translation.tr("ThinkFan"),          icon: "mode_fan",        desc: Translation.tr("ThinkPad fan control") }
        ]

        readonly property var catalogItems: {
            void AlisIntergration.pluginCatalog
            void AlisIntergration.installedPlugins
            const sources = AlisIntergration.pluginCatalog.concat(AlisIntergration.installedPlugins)
            const order = ["alis_files", "local_music", "nexus", "planner", "spaced_repetition", "exercises_tracker", "tailscale", "tlp", "thinkfan"]
            const out = []
            for (const base of fallbackCatalog) {
                const live = sources.find(item => item && item.id === base.id)
                out.push({
                    id: base.id,
                    name: live ? (base.id === "nexus" ? "Alis Nexus" : String(live.name ?? base.name)) : base.name,
                    icon: live ? (base.id === "nexus" ? "hub" : String(live.icon ?? base.icon)) : base.icon,
                    desc: base.desc
                })
            }
            for (const live of sources) {
                if (live && live.id && !out.some(item => item.id === live.id)) {
                    out.push({
                        id: live.id,
                        name: live.id === "nexus" ? "Alis Nexus" : String(live.name ?? live.id),
                        icon: live.id === "nexus" ? "hub" : String(live.icon ?? "extension"),
                        desc: String(live.description ?? "")
                    })
                }
            }
            out.sort((a, b) => {
                const ia = order.indexOf(a.id)
                const ib = order.indexOf(b.id)
                return (ia < 0 ? 99 : ia) - (ib < 0 ? 99 : ib)
            })
            return out
        }

        readonly property var builtInPlugins: catalogItems.filter(p => AlisIntergration.isPluginBuiltIn(p.id))
        readonly property var optionalPlugins: catalogItems.filter(p => !AlisIntergration.isPluginBuiltIn(p.id))
        readonly property var visiblePlugins: root.integrationsSection === "optional" ? optionalPlugins : builtInPlugins

        onVisiblePluginsChanged: root.integrationsItemCount = visiblePlugins.length
        Component.onCompleted: root.integrationsItemCount = visiblePlugins.length

        function setSection(section: string): void {
            if (root.integrationsSection === section)
                return
            root.integrationsSection = section
            root.integrationsItemCount = visiblePlugins.length
            if (root.currentStep === 3 && root.focusZone === "content" && root.focusRow > 0) {
                root.focusRow = 0
                root.focusCol = section === "optional" ? 1 : 0
            }
        }

        function activatePluginAt(flatIdx: int): void {
            if (flatIdx < 0 || flatIdx >= visiblePlugins.length)
                return
            const p = visiblePlugins[flatIdx]
            if (AlisIntergration.isPluginInstalled(p.id)) {
                AlisIntergration.setPluginEnabled(p.id, !AlisIntergration.pluginEnabled(p.id))
            } else if (!AlisIntergration.managerBusy) {
                if (AlisIntergration.available)
                    AlisIntergration.installPlugin(p.id)
                else
                    AlisIntergration.manage("install")
            }
        }

        Connections {
            target: root
            function onActivateFocusedOption(stepIdx: int, row: int, col: int): void {
                if (stepIdx !== 3)
                    return
                if (row === 0) {
                    integrationsFlickable.setSection(col === 1 ? "optional" : "builtin")
                } else {
                    const flatIdx = (row - 1) * integrationsFlickable.pluginCols + col
                    integrationsFlickable.activatePluginAt(flatIdx)
                }
            }
        }

        ColumnLayout {
            id: integrationsColumn
            width: parent.width
            spacing: 12

            // Built-in / Optional pill selector bar
            Rectangle {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                implicitHeight: 46
                radius: Appearance.rounding.normal
                color: root.colSurfaceL2

                RowLayout {
                    id: subTabBar
                    objectName: "welcomeIntegrationsSubTabs"
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 10
                        topMargin: 6
                        bottomMargin: 6
                    }
                    spacing: 8

                    Row {
                        spacing: 6
                        Repeater {
                            model: [
                                { id: "builtin",  icon: "widgets",   label: Translation.tr("Built-in") },
                                { id: "optional", icon: "extension", label: Translation.tr("Optional") }
                            ]
                            RippleButton {
                                id: secBtn
                                required property int index
                                required property var modelData
                                readonly property bool selected: root.integrationsSection === modelData.id
                                objectName: "welcomeIntegrationsTab_" + modelData.id
                                focusPolicy: Qt.NoFocus
                                toggled: selected
                                implicitHeight: 32
                                implicitWidth: secBtnRow.implicitWidth + 24
                                buttonRadius: Appearance.rounding.full
                                colBackground: root.colSurfaceL3
                                colBackgroundHover: root.colSurfaceHover
                                colBackgroundToggled: root.colToggledBg
                                colBackgroundToggledHover: root.colToggledBgHover
                                onClicked: {
                                    root.keyboardNavActive = false
                                    integrationsFlickable.setSection(secBtn.modelData.id)
                                    wizardCard.forceActiveFocus()
                                }
                                FocusOutline {
                                    focused: root.isOptionFocused(3, 0, secBtn.index)
                                    outlineRadius: Appearance.rounding.full
                                }
                                contentItem: Item {
                                    implicitWidth: secBtnRow.implicitWidth
                                    implicitHeight: secBtnRow.implicitHeight
                                    Row {
                                        id: secBtnRow
                                        anchors.centerIn: parent
                                        spacing: 6
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: secBtn.modelData.icon
                                            iconSize: 15
                                            color: secBtn.selected ? root.colOnToggled : Appearance.colors.colSubtext
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: secBtn.modelData.label
                                            horizontalAlignment: Text.AlignHCenter
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: secBtn.selected ? Font.DemiBold : Font.Medium
                                            color: secBtn.selected ? root.colOnToggled : Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    StyledText {
                        text: root.integrationsSection === "optional"
                            ? Translation.tr("%1 plugins").arg(integrationsFlickable.optionalPlugins.length)
                            : Translation.tr("%1 plugins").arg(integrationsFlickable.builtInPlugins.length)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: Appearance.colors.colSubtext
                    }
                }
            }

            // Plugin toggle / install cards grid
            GridLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                columns: integrationsFlickable.pluginCols
                uniformCellWidths: columns > 1
                columnSpacing: 10
                rowSpacing: 8

                Repeater {
                    model: integrationsFlickable.visiblePlugins
                    Rectangle {
                        id: pluginCard
                        required property int index
                        required property var modelData
                        readonly property string pluginId: modelData.id
                        readonly property bool installed: AlisIntergration.isPluginInstalled(pluginId)
                        readonly property bool enabledVal: installed && AlisIntergration.pluginEnabled(pluginId)
                        readonly property int navRow: 1 + Math.floor(index / integrationsFlickable.pluginCols)
                        readonly property int navCol: index % integrationsFlickable.pluginCols
                        objectName: "welcomePluginCard_" + pluginId

                        Layout.fillWidth: true
                        implicitHeight: 58
                        radius: Appearance.rounding.normal
                        color: root.colSurfaceL2

                        FocusOutline {
                            focused: root.isOptionFocused(3, pluginCard.navRow, pluginCard.navCol)
                            outlineRadius: Appearance.rounding.normal
                        }

                        RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 12
                                rightMargin: 10
                                topMargin: 8
                                bottomMargin: 8
                            }
                            spacing: 10

                            Rectangle {
                                implicitWidth: 32
                                implicitHeight: 32
                                radius: 10
                                color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, pluginCard.enabledVal ? 0.18 : 0.12)

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: pluginCard.modelData.icon
                                    iconSize: 17
                                    color: Appearance.colors.colPrimary
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 1

                                StyledText {
                                    Layout.fillWidth: true
                                    text: pluginCard.modelData.name
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer1
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: pluginCard.modelData.desc
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }

                            StyledSwitch {
                                visible: pluginCard.installed
                                focusPolicy: Qt.NoFocus
                                enabled: !AlisIntergration.managerBusy
                                checked: pluginCard.enabledVal
                                onToggled: {
                                    root.keyboardNavActive = false
                                    AlisIntergration.setPluginEnabled(pluginCard.pluginId, checked)
                                    wizardCard.forceActiveFocus()
                                }
                            }

                            RippleButton {
                                visible: !pluginCard.installed
                                focusPolicy: Qt.NoFocus
                                enabled: !AlisIntergration.managerBusy
                                implicitHeight: 30
                                implicitWidth: installRow.implicitWidth + 18
                                buttonRadius: Appearance.rounding.full
                                colBackground: root.colSurfaceL3
                                colBackgroundHover: root.colSurfaceHover
                                onClicked: {
                                    root.keyboardNavActive = false
                                    if (AlisIntergration.available)
                                        AlisIntergration.installPlugin(pluginCard.pluginId)
                                    else
                                        AlisIntergration.manage("install")
                                    wizardCard.forceActiveFocus()
                                }
                                contentItem: Item {
                                    implicitWidth: installRow.implicitWidth
                                    implicitHeight: installRow.implicitHeight
                                    Row {
                                        id: installRow
                                        anchors.centerIn: parent
                                        spacing: 4
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "download"
                                            iconSize: 14
                                            color: Appearance.colors.colPrimary
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("Install")
                                            horizontalAlignment: Text.AlignHCenter
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            StyledText {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                visible: AlisIntergration.managerBusy || AlisIntergration.managerError.length > 0
                horizontalAlignment: Text.AlignHCenter
                text: AlisIntergration.managerBusy
                    ? Translation.tr("Installing plugin package…")
                    : AlisIntergration.managerError
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: AlisIntergration.managerError.length > 0 ? Appearance.colors.colError : Appearance.colors.colSubtext
                wrapMode: Text.WordWrap
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STEP 4 — READY
    // ═══════════════════════════════════════════════════════════════════════
    component ReadyContent: Flickable {
        id: readyFlickable
        width: root.stepWidth
        contentHeight: readyColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        bottomMargin: 12
        topMargin: Math.max(8, Math.min(32, (height - contentHeight - 12) / 2))

        readonly property var tryActions: [
            {
                icon: "dashboard",
                label: Translation.tr("Dashboard & Launcher"),
                cmd: [Quickshell.shellPath("scripts/alis"), "overview", "toggle"]
            },
            {
                icon: "dashboard_customize",
                label: Translation.tr("Edit Desktop"),
                cmd: [Quickshell.shellPath("scripts/alis"), "abyss", "editLayout"]
            },
            {
                icon: "colorize",
                label: Translation.tr("Color Picker"),
                cmd: [Quickshell.shellPath("scripts/alis"), "ipc", "colorpicker", "start"]
            },
            {
                icon: "keyboard",
                label: Translation.tr("Shortcut Cheatsheet"),
                cmd: [Quickshell.shellPath("scripts/alis"), "cheatsheet", "toggle"]
            }
        ]

        readonly property var quickLinks: [
            { icon: "settings",   label: Translation.tr("Open Settings"), action: "settings" },
            { icon: "menu_book",  label: Translation.tr("Documentation"), action: "docs" },
            { icon: "bug_report", label: Translation.tr("Report issue"),  action: "issues" }
        ]

        function _triggerQuickLink(action: string): void {
            if (action === "settings")
                root.launchAndFinish([Quickshell.shellPath("scripts/alis"), "settings"])
            else if (action === "docs")
                Qt.openUrlExternally("https://github.com/llocphann/Alis")
            else
                Qt.openUrlExternally("https://github.com/llocphann/Alis/issues")
        }

        Connections {
            target: root
            function onActivateFocusedOption(stepIdx: int, row: int, col: int): void {
                if (stepIdx !== 4)
                    return
                if (row >= 0 && row < readyFlickable.tryActions.length)
                    root.launchAndFinish(readyFlickable.tryActions[row].cmd)
                else if (row === 4 && col >= 0 && col < readyFlickable.quickLinks.length)
                    readyFlickable._triggerQuickLink(readyFlickable.quickLinks[col].action)
            }
        }

        ColumnLayout {
            id: readyColumn
            width: parent.width
            spacing: 12

            GridLayout {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                columns: root.stepWidth >= 560 ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 12
                rowSpacing: 12

                // Keyboard shortcuts card
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: shortcutsCardCol.implicitHeight + 22
                    radius: Appearance.rounding.normal
                    color: root.colSurfaceL2

                    ColumnLayout {
                        id: shortcutsCardCol
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: 11
                        }
                        spacing: 8

                        RowLayout {
                            spacing: 8
                            MaterialSymbol { text: "keyboard"; iconSize: 18; color: Appearance.colors.colPrimary }
                            StyledText {
                                text: Translation.tr("Core Shortcuts")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                            }
                        }

                        Repeater {
                            model: [
                                { keys: "Super+Space",   desc: Translation.tr("Dashboard & App Launcher") },
                                { keys: "Super+/",       desc: Translation.tr("All shortcuts") },
                                { keys: "Super+,",       desc: Translation.tr("Settings") },
                                { keys: "Super+V",       desc: Translation.tr("Clipboard") },
                                { keys: "Super+Shift+C", desc: Translation.tr("Color Picker") },
                                { keys: "Super+Alt+T",   desc: Translation.tr("Edit Desktop & Wallpaper") }
                            ]
                            RowLayout {
                                Layout.fillWidth: true
                                required property var modelData
                                spacing: 8

                                Row {
                                    spacing: 2
                                    Repeater {
                                        model: modelData.keys.split("+")
                                        KeyboardKey {
                                            required property string modelData
                                            key: modelData
                                        }
                                    }
                                }
                                Item { Layout.fillWidth: true }
                                StyledText {
                                    text: modelData.desc
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }

                // Interactive Try-it-now actions card
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitHeight: tryItCardCol.implicitHeight + 22
                    radius: Appearance.rounding.normal
                    color: root.colSurfaceL2

                    ColumnLayout {
                        id: tryItCardCol
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: 11
                        }
                        spacing: 7

                        RowLayout {
                            spacing: 8
                            MaterialSymbol { text: "rocket_launch"; iconSize: 18; color: Appearance.colors.colPrimary }
                            StyledText {
                                text: Translation.tr("Try it now")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                            }
                        }

                        Repeater {
                            model: readyFlickable.tryActions
                            RippleButton {
                                id: tryBtn
                                Layout.fillWidth: true
                                implicitHeight: 36
                                required property int index
                                required property var modelData
                                focusPolicy: Qt.NoFocus
                                buttonRadius: Appearance.rounding.small
                                colBackground: root.colSurfaceL3
                                colBackgroundHover: root.colSurfaceHover

                                onClicked: {
                                    root.keyboardNavActive = false
                                    root.launchAndFinish(modelData.cmd)
                                }

                                FocusOutline {
                                    focused: root.isOptionFocused(4, tryBtn.index, 0)
                                    outlineRadius: Appearance.rounding.small
                                }

                                contentItem: Item {
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        MaterialSymbol {
                                            text: tryBtn.modelData.icon
                                            iconSize: 17
                                            color: Appearance.colors.colPrimary
                                        }
                                        StyledText {
                                            Layout.fillWidth: true
                                            text: tryBtn.modelData.label
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnLayer1
                                            elide: Text.ElideRight
                                        }
                                        MaterialSymbol {
                                            text: "arrow_forward"
                                            iconSize: 15
                                            color: Appearance.colors.colSubtext
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Quick links bar (wraps cleanly on narrow screens)
            Flow {
                Layout.fillWidth: true
                Layout.maximumWidth: 660
                Layout.alignment: Qt.AlignHCenter
                spacing: 10
                readonly property real _contentWidth: {
                    let total = 0
                    for (let i = 0; i < children.length; i++) {
                        if (children[i] && children[i].visible && children[i].width > 0)
                            total += (total > 0 ? spacing : 0) + children[i].width
                    }
                    return total
                }
                leftPadding: Math.max(0, Math.round((width - _contentWidth) / 2))

                Repeater {
                    model: readyFlickable.quickLinks
                    RippleButton {
                        id: readyChipBtn
                        required property int index
                        required property var modelData
                        focusPolicy: Qt.NoFocus
                        implicitWidth: chipBtnRow.implicitWidth + 26
                        implicitHeight: 34
                        buttonRadius: Appearance.rounding.full
                        colBackground: root.colSurfaceL2
                        colBackgroundHover: root.colSurfaceHover
                        onClicked: {
                            root.keyboardNavActive = false
                            readyFlickable._triggerQuickLink(modelData.action)
                        }
                        FocusOutline {
                            focused: root.isOptionFocused(4, 4, readyChipBtn.index)
                            outlineRadius: Appearance.rounding.full
                        }
                        contentItem: Item {
                            implicitWidth: chipBtnRow.implicitWidth
                            implicitHeight: chipBtnRow.implicitHeight
                            Row {
                                id: chipBtnRow
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: readyChipBtn.modelData.icon
                                    iconSize: 15
                                    color: Appearance.colors.colPrimary
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: readyChipBtn.modelData.label
                                    horizontalAlignment: Text.AlignHCenter
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
