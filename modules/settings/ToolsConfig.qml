import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

ContentPage {
    id: root
    settingsPageIndex: 6
    settingsPageName: Translation.tr("Capture")
    property string activeSection: "recording"

    onActiveSectionChanged: {
        if (root.activeSection !== "recording" && root.activeSection !== "snipping") {
            root.activeSection = "recording"
            return
        }
        root.contentY = 0
        root._updateCardTabs()
        root._scheduleCardTabsUpdate()
    }

    function activateSettingsSearchSection(section: string): bool {
        const lower = String(section ?? "").toLowerCase()
        if (lower.includes("snip") || lower.includes("screenshot") || lower.includes("ocr")
                || lower.includes("lens") || lower.includes("region") || lower.includes("circle")
                || lower.includes("satty"))
            root.activeSection = "snipping"
        else
            root.activeSection = "recording"
        return true
    }

    SettingsTaskNavigator {
        showTabBar: true
        showIntro: false
        icon: "build"
        title: Translation.tr("Tools")
        description: Translation.tr("Capture, selection and overlay settings by tool.")
        summary: Translation.tr("Screen Recording · Screen Snipping")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Screen Recording"), icon: "screen_record", value: "recording" },
            { displayName: Translation.tr("Screen Snipping"), icon: "screenshot_frame_2", value: "snipping" }
        ]
    }

    property bool recordingCapabilitiesLoaded: false
    property var detectedVideoCodecs: []
    property var detectedAudioCodecs: []
    property var detectedAudioSources: []
    property var detectedHardwareDevices: []
    property string detectedPreferredCodec: ""
    property string detectedDefaultSink: ""
    property string detectedDefaultSource: ""
    property bool audioMixAvailable: false
    property string captureFolderTarget: "recordings"

    readonly property string recordingAudioMode: RecorderStatus.configuredAudioMode
    readonly property string effectiveRecordingPath: {
        const configured = String(Config.getNestedValue("screenRecord.savePath", ""))
        return configured.length > 0 ? configured : Directories.videosPath
    }
    readonly property string effectiveScreenshotPath: Directories.screenshotsPath
    readonly property string detectedDefaultAudioSource: detectedDefaultSink.length > 0 ? `${detectedDefaultSink}.monitor` : ""
    readonly property var recordingAudioModeOptions: [
        { value: "none", displayName: Translation.tr("No audio") },
        { value: "system", displayName: Translation.tr("System audio") },
        { value: "microphone", displayName: Translation.tr("Microphone") },
        { value: "both", displayName: Translation.tr("System + microphone") }
    ]

    function isPanelEnabled(panelId: string): bool {
        return (Config.options?.enabledPanels ?? []).includes(panelId)
    }

    function setPanelEnabled(panelId: string, enabled: bool): void {
        let panels = [...(Config.options?.enabledPanels ?? [])]
        const idx = panels.indexOf(panelId)
        if (enabled && idx === -1) {
            panels.push(panelId)
            Config.setNestedValue("enabledPanels", panels)
        } else if (!enabled && idx !== -1) {
            panels.splice(idx, 1)
            Config.setNestedValue("enabledPanels", panels)
        }
    }

    function openCaptureFolderDialog(target: string): void {
        root.captureFolderTarget = target
        captureFolderDialog.open()
    }

    FolderDialog {
        id: captureFolderDialog
        title: root.captureFolderTarget === "screenshots"
            ? Translation.tr("Select screenshots folder")
            : Translation.tr("Select recordings folder")
        currentFolder: `file://${root.captureFolderTarget === "screenshots"
            ? root.effectiveScreenshotPath : root.effectiveRecordingPath}`
        onAccepted: {
            const path = FileUtils.trimFileProtocol(String(selectedFolder))
            Config.setNestedValue(root.captureFolderTarget === "screenshots"
                ? "regionSelector.savePath" : "screenRecord.savePath", path)
        }
    }

    SettingsNativeDialogGuard {
        dialog: captureFolderDialog
        dialogKey: "tools-capture-folder"
    }

    property string manualCompressStatus: ""
    property bool manualCompressRunning: false

    function startManualVideoCompression(filePath: string): void {
        const cleanPath = String(filePath ?? "").trim()
        if (cleanPath.length === 0 || root.manualCompressRunning)
            return
        root.manualCompressRunning = true
        root.manualCompressStatus = Translation.tr("Compressing video…")
        const targetMb = Config.options?.screenRecord?.discordCompress?.targetSizeMb ?? 10
        const maxDim = Config.options?.screenRecord?.discordCompress?.maxDimension ?? 1280
        const maxFps = String(Config.options?.screenRecord?.discordCompress?.maxFps ?? "auto")
        const encMode = String(Config.options?.screenRecord?.discordCompress?.encoderMode ?? "quality")
        const preset = String(Config.options?.screenRecord?.discordCompress?.preset ?? "slow")
        const audioKbps = Config.options?.screenRecord?.discordCompress?.audioBitrateKbps ?? 96
        const fmt = String(Config.options?.screenRecord?.discordCompress?.filenameFormat ?? "{name}.compressed")
        const safetyMargin = Config.options?.screenRecord?.discordCompress?.safetyMarginMb ?? 0.5
        const cmd = [
            "python3",
            `${Directories.scriptsPath}/videos/compress-discord.py`,
            "--input", cleanPath,
            "--filename-format", fmt,
            "--target-mb", String(targetMb),
            "--safety-margin-mb", String(safetyMargin),
            "--audio-kbps", String(audioKbps),
            "--preset", preset,
            "--max-dimension", String(maxDim),
            "--max-fps", maxFps,
            "--encoder-mode", encMode,
            "--quiet",
            "--json"
        ]
        manualVideoCompressProcess.command = cmd
        manualVideoCompressProcess.running = true
    }

    FileDialog {
        id: compressVideoFileDialog
        title: Translation.tr("Select video to compress")
        fileMode: FileDialog.OpenFile
        currentFolder: `file://${root.effectiveRecordingPath}`
        nameFilters: [
            Translation.tr("Videos") + " (*.mp4 *.mkv *.webm *.mov *.m4v)",
            Translation.tr("All files") + " (*)"
        ]
        onAccepted: root.startManualVideoCompression(FileUtils.trimFileProtocol(String(selectedFile)))
    }

    SettingsNativeDialogGuard {
        dialog: compressVideoFileDialog
        dialogKey: "tools-compress-video"
    }

    Process {
        id: manualVideoCompressProcess
        stdout: StdioCollector {
            id: manualVideoCompressStdout
        }
        stderr: StdioCollector {
            id: manualVideoCompressStderr
        }
        onExited: (exitCode) => {
            root.manualCompressRunning = false
            const rawOut = String(manualVideoCompressStdout.text ?? "").trim()
            if (exitCode === 0 && rawOut.length > 0) {
                try {
                    const payload = JSON.parse(rawOut)
                    if (payload.status === "skipped") {
                        root.manualCompressStatus = Translation.tr("Already under target size; original kept.")
                        return
                    }
                    if (payload.output) {
                        const mb = ((Number(payload.sizeBytes ?? 0)) / 1000000).toFixed(2)
                        const parts = String(payload.output).split("/")
                        root.manualCompressStatus = `${parts[parts.length - 1]} (${mb} MB)`
                        return
                    }
                } catch (e) {}
                root.manualCompressStatus = Translation.tr("Compressed copy ready.")
            } else {
                const errLine = String(manualVideoCompressStderr.text ?? "").trim().split("\n").slice(-1)[0] ?? ""
                root.manualCompressStatus = errLine.length > 0 ? errLine : Translation.tr("Compression failed.")
            }
        }
    }
    readonly property bool vaapiRecordingAvailable: detectedVideoCodecs.some(codec => String(codec).indexOf("_vaapi") !== -1)
    readonly property bool nvencRecordingAvailable: detectedVideoCodecs.some(codec => String(codec).indexOf("_nvenc") !== -1)
    readonly property bool gpuRecordingAvailable: vaapiRecordingAvailable || nvencRecordingAvailable
    readonly property string configuredAccelerationMode: {
        const mode = String(Config.options?.screenRecord?.accelerationMode ?? "auto")
        if (mode === "cpu" || mode === "software")
            return "software"
        if (mode === "gpu" || mode === "hardware")
            return "gpu"
        return "auto"
    }
    readonly property string configuredVideoCodec: String(Config.options?.screenRecord?.videoCodec ?? "libx264")
    readonly property string effectiveVideoCodec: {
        const accel = root.configuredAccelerationMode
        const codec = root.configuredVideoCodec
        const isDefault = codec.length === 0 || codec === "null" || codec === "libx264"
        if (accel === "software") {
            if (isDefault || root.isHardwareVideoCodec(codec))
                return "libx264"
            return codec
        }
        if (isDefault) {
            if (root.detectedPreferredCodec.length > 0)
                return root.detectedPreferredCodec
            const hwCodec = root.preferredHardwareVideoCodec()
            return hwCodec.length > 0 ? hwCodec : "libx264"
        }
        return codec
    }
    readonly property bool effectiveSoftwareEncoding: !root.isHardwareVideoCodec(root.effectiveVideoCodec)
    readonly property string softwareOnlyDisabledHint: Translation.tr("Available with software codecs (libx264 / libx265) only.")
    readonly property var recordingQualityPresetOptions: [
        { value: "compact", displayName: Translation.tr("Compact") },
        { value: "balanced", displayName: Translation.tr("Balanced") },
        { value: "quality", displayName: Translation.tr("Quality") },
        { value: "master", displayName: Translation.tr("Master") },
        { value: "custom", displayName: Translation.tr("Custom") }
    ]
    readonly property var recordingAccelerationOptions: gpuRecordingAvailable
        ? [
            { value: "auto", displayName: Translation.tr("Auto") },
            { value: "gpu", displayName: Translation.tr("Prefer GPU") },
            { value: "software", displayName: Translation.tr("Software only") }
        ]
        : [
            { value: "auto", displayName: Translation.tr("Auto") },
            { value: "software", displayName: Translation.tr("Software only") }
        ]
    readonly property var recordingFpsOptions: [24, 30, 45, 60, 90, 120, 144].map(value => ({ value: value, displayName: `${value} FPS` }))
    readonly property var recordingVideoBitrateOptions: [4000, 6000, 8000, 10000, 12000, 16000, 20000, 28000].map(value => ({ value: value, displayName: `${value} kbps` }))
    readonly property var recordingAudioBitrateOptions: [96, 128, 160, 192, 256, 320].map(value => ({ value: value, displayName: `${value} kbps` }))
    readonly property var recordingSampleRateOptions: [32000, 44100, 48000, 96000].map(value => ({ value: value, displayName: `${value} Hz` }))
    readonly property var recordingSoftwarePresetOptions: ["ultrafast", "superfast", "veryfast", "faster", "fast", "medium", "slow", "slower", "veryslow"].map(value => ({ value: value, displayName: value }))
    readonly property var recordingPixelFormatOptions: [
        { value: "yuv420p", displayName: Translation.tr("yuv420p — smaller files") },
        { value: "yuv444p", displayName: Translation.tr("yuv444p — sharper text, bigger files") }
    ]
    readonly property var recordingCrfOptions: [14, 18, 21, 23, 26, 28, 30, 35].map(value => ({ value: value, displayName: `CRF ${value}` }))
    readonly property var recordingDiscordTargetSizeOptions: [
        { value: 8, displayName: Translation.tr("8 MB") },
        { value: 10, displayName: Translation.tr("10 MB") },
        { value: 20, displayName: Translation.tr("20 MB") },
        { value: 25, displayName: Translation.tr("25 MB") },
        { value: 50, displayName: Translation.tr("50 MB") }
    ]
    readonly property var recordingDiscordDimensionOptions: [540, 720, 960, 1280, 1440, 1920].map(value => ({ value: value, displayName: `${value}px` }))
    readonly property var recordingUploadEncoderModeOptions: [
        { value: "quality", displayName: Translation.tr("Quality (2-pass)") },
        { value: "fast_gpu", displayName: Translation.tr("Fast (GPU)") }
    ]
    readonly property var recordingUploadMaxFpsOptions: [
        { value: "auto", displayName: Translation.tr("Auto") },
        { value: "30", displayName: "30 FPS" },
        { value: "60", displayName: "60 FPS" },
        { value: "keep", displayName: Translation.tr("Keep source") }
    ]
    readonly property var recordingAudioBackendOptions: [
        { value: "", displayName: Translation.tr("Auto") },
        { value: "pipewire", displayName: "PipeWire" },
        { value: "pulse", displayName: "PulseAudio" }
    ]
    readonly property var recordingVaapiFilterOptions: [
        { value: "scale_vaapi=format=nv12:out_range=full", displayName: Translation.tr("Full range — recommended") },
        { value: "scale_vaapi=format=nv12", displayName: Translation.tr("Limited range") },
        { value: "", displayName: Translation.tr("No VAAPI filter") }
    ]

    function setRecordingConfig(path, value) {
        Config.setNestedValue(path, value)
        if (path !== "screenRecord.qualityPreset" && (Config.options?.screenRecord?.qualityPreset ?? "balanced") !== "custom")
            Config.setNestedValue("screenRecord.qualityPreset", "custom")
    }

    function isVaapiCodec(codec): bool {
        return ["h264_vaapi", "hevc_vaapi", "vp9_vaapi", "av1_vaapi"].includes(String(codec ?? ""))
    }

    function isNvencCodec(codec): bool {
        return ["h264_nvenc", "hevc_nvenc", "av1_nvenc"].includes(String(codec ?? ""))
    }

    function isHardwareVideoCodec(codec): bool {
        return root.isVaapiCodec(codec) || root.isNvencCodec(codec)
    }

    function preferredHardwareVideoCodec(): string {
        if (root.isHardwareVideoCodec(root.detectedPreferredCodec))
            return root.detectedPreferredCodec
        const firstHw = root.detectedVideoCodecs.find(codec => root.isHardwareVideoCodec(codec))
        return firstHw ? String(firstHw) : ""
    }

    function isCodecCompatibleWithAcceleration(codec, accelMode): bool {
        const value = String(codec ?? "")
        if (value.length === 0)
            return false
        if (accelMode === "software")
            return !root.isHardwareVideoCodec(value)
        if (!root.gpuRecordingAvailable)
            return !root.isHardwareVideoCodec(value)
        if (accelMode === "gpu")
            return root.isHardwareVideoCodec(value)
        // In "auto" mode with GPU available, record.sh overrides "libx264" to detect_hw_video_codec().
        return value !== "libx264"
    }

    function setRecordingAccelerationMode(newMode: string): void {
        if (newMode === root.configuredAccelerationMode)
            return
        const updates = { "screenRecord.accelerationMode": newMode }
        if ((Config.options?.screenRecord?.qualityPreset ?? "balanced") !== "custom")
            updates["screenRecord.qualityPreset"] = "custom"
        const currentCodec = root.configuredVideoCodec
        if (newMode === "software" && root.isHardwareVideoCodec(currentCodec)) {
            updates["screenRecord.videoCodec"] = "libx264"
        } else if (newMode === "gpu" && !root.isHardwareVideoCodec(currentCodec)) {
            const hwCodec = root.preferredHardwareVideoCodec()
            if (hwCodec.length > 0)
                updates["screenRecord.videoCodec"] = hwCodec
        } else if (newMode === "auto" && root.gpuRecordingAvailable
                && (currentCodec.length === 0 || currentCodec === "null" || currentCodec === "libx264")) {
            const hwCodec = root.preferredHardwareVideoCodec()
            if (hwCodec.length > 0)
                updates["screenRecord.videoCodec"] = hwCodec
        }
        Config.setNestedValues(updates)
    }

    function choiceIndex(options, value) {
        for (let i = 0; i < options.length; ++i) {
            if (options[i].value === value)
                return i
        }
        return options.length > 0 ? 0 : -1
    }

    function ensureOption(options, value, displayName) {
        const normalized = String(value ?? "")
        const result = Array.isArray(options) ? options.slice() : []
        if (normalized.length === 0)
            return result
        if (!result.some(option => String(option.value) === normalized))
            result.push({ value: value, displayName: displayName })
        return result
    }

    function videoCodecDisplayName(codec) {
        switch (codec) {
        case "h264_vaapi": return Translation.tr("H.264 (GPU / VAAPI)")
        case "hevc_vaapi": return Translation.tr("H.265 / HEVC (GPU / VAAPI)")
        case "vp9_vaapi": return Translation.tr("VP9 (GPU / VAAPI)")
        case "av1_vaapi": return Translation.tr("AV1 (GPU / VAAPI)")
        case "h264_nvenc": return Translation.tr("H.264 (GPU / NVENC)")
        case "hevc_nvenc": return Translation.tr("H.265 / HEVC (GPU / NVENC)")
        case "av1_nvenc": return Translation.tr("AV1 (GPU / NVENC)")
        case "libx264": return Translation.tr("H.264 (software)")
        case "libx265": return Translation.tr("H.265 / HEVC (software)")
        default: return codec
        }
    }

    function audioCodecDisplayName(codec) {
        switch (codec) {
        case "aac": return Translation.tr("AAC")
        case "libopus": return Translation.tr("Libopus")
        case "opus": return Translation.tr("Opus")
        default: return codec
        }
    }

    function systemAudioSourceDisplayName(source) {
        if (source === "")
            return detectedDefaultAudioSource.length > 0
                ? `${Translation.tr("Default output monitor")} (${detectedDefaultAudioSource})`
                : Translation.tr("Default output monitor")
        if (source === detectedDefaultAudioSource)
            return `${Translation.tr("Default output monitor")} (${source})`
        return `${Translation.tr("Output monitor")} (${source})`
    }

    function microphoneSourceDisplayName(source) {
        if (source === "")
            return detectedDefaultSource.length > 0
                ? `${Translation.tr("Default microphone")} (${detectedDefaultSource})`
                : Translation.tr("Default microphone")
        if (source === detectedDefaultSource)
            return `${Translation.tr("Default microphone")} (${source})`
        return source
    }

    function hardwareDeviceDisplayName(device) {
        return device === "/dev/dri/renderD128"
            ? `${Translation.tr("Primary render device")} (${device})`
            : device
    }

    function updateRecordingCapabilities(payloadText) {
        try {
            const payload = JSON.parse((payloadText ?? "").trim() || "{}")
            detectedVideoCodecs = payload.videoCodecs ?? []
            detectedAudioCodecs = payload.audioCodecs ?? []
            detectedAudioSources = payload.audioSources ?? []
            detectedHardwareDevices = payload.hardwareDevices ?? []
            detectedPreferredCodec = payload.preferredCodec ?? ""
            detectedDefaultSink = payload.defaultSink ?? ""
            detectedDefaultSource = payload.defaultSource ?? ""
            audioMixAvailable = payload.audioMixAvailable ?? false
        } catch (e) {
            detectedVideoCodecs = []
            detectedAudioCodecs = []
            detectedAudioSources = []
            detectedHardwareDevices = []
            detectedPreferredCodec = ""
            detectedDefaultSink = ""
            detectedDefaultSource = ""
            audioMixAvailable = false
        }
        recordingCapabilitiesLoaded = true
    }

    function availableVideoCodecOptions() {
        const accel = root.configuredAccelerationMode
        const effective = root.effectiveVideoCodec
        const effectiveName = videoCodecDisplayName(effective)
        const fallbackLabel = effectiveName !== effective
            ? effectiveName
            : `${Translation.tr("Configured")}: ${effective}`
        if (!root.recordingCapabilitiesLoaded)
            return ensureOption([], effective, fallbackLabel)
        let options = detectedVideoCodecs
            .filter(codec => root.isCodecCompatibleWithAcceleration(codec, accel))
            .map(codec => ({ value: codec, displayName: videoCodecDisplayName(codec) }))
        if (root.isCodecCompatibleWithAcceleration(effective, accel) || options.length === 0)
            options = ensureOption(options, effective, fallbackLabel)
        return options
    }

    function availableAudioCodecOptions() {
        let options = detectedAudioCodecs.map(codec => ({ value: codec, displayName: audioCodecDisplayName(codec) }))
        options = ensureOption(options, Config.options?.screenRecord?.audioCodec ?? "aac", `${Translation.tr("Configured")}: ${Config.options?.screenRecord?.audioCodec ?? "aac"}`)
        return options
    }

    function availableSystemAudioSourceOptions() {
        let options = [{ value: "", displayName: systemAudioSourceDisplayName("") }]
        for (const source of detectedAudioSources) {
            if (String(source).endsWith(".monitor"))
                options.push({ value: source, displayName: systemAudioSourceDisplayName(source) })
        }
        const configured = RecorderStatus.configuredSystemAudioSource
        options = ensureOption(options, configured, `${Translation.tr("Configured source")}: ${configured}`)
        return options
    }

    function availableMicrophoneSourceOptions() {
        let options = [{ value: "", displayName: microphoneSourceDisplayName("") }]
        for (const source of detectedAudioSources) {
            if (!String(source).endsWith(".monitor"))
                options.push({ value: source, displayName: microphoneSourceDisplayName(source) })
        }
        const configured = RecorderStatus.configuredMicrophoneSource
        options = ensureOption(options, configured, `${Translation.tr("Configured source")}: ${configured}`)
        return options
    }

    function availableHardwareDeviceOptions() {
        let options = detectedHardwareDevices.map(device => ({ value: device, displayName: hardwareDeviceDisplayName(device) }))
        options = ensureOption(options, Config.options?.screenRecord?.hardwareDevice ?? "/dev/dri/renderD128", `${Translation.tr("Configured device")}: ${Config.options?.screenRecord?.hardwareDevice ?? "/dev/dri/renderD128"}`)
        return options
    }

    component RecordingDropdownField: Item {
        id: field
        required property string title
        required property string description
        required property var options
        required property var currentValue
        property bool fieldEnabled: true
        property string disabledTooltip: ""
        signal selected(var newValue)

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitWidth: fieldCol.implicitWidth
        implicitHeight: fieldCol.implicitHeight

        HoverHandler {
            id: fieldHover
        }

        StyledToolTip {
            useParentHover: false
            externalHoverState: fieldHover.hovered
            extraVisibleCondition: !field.fieldEnabled && field.disabledTooltip.length > 0
            text: field.disabledTooltip
        }

        ColumnLayout {
            id: fieldCol
            anchors.fill: parent
            spacing: 4

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                wrapMode: Text.WordWrap
                text: field.title
                color: field.fieldEnabled ? SettingsMaterialPreset.textColor : SettingsMaterialPreset.secondaryTextColor
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: field.description.length > 0
                text: field.description
                color: Appearance.angelEverywhere ? Appearance.angel.colTextMuted
                    : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary
                    : Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smallie
                wrapMode: Text.WordWrap
            }

            StyledComboBox {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: field.fieldEnabled
                model: field.options
                textRole: "displayName"
                currentIndex: root.choiceIndex(field.options, field.currentValue)
                onActivated: index => {
                    if (index >= 0 && index < field.options.length)
                        field.selected(field.options[index].value)
                }
            }
        }
    }

    Process {
        id: recordingCapabilityProbe
        running: true
        command: ["/usr/bin/bash", Directories.recordScriptPath, "--probe-capabilities"]
        stdout: StdioCollector {
            id: recordingCapabilityCollector
            onStreamFinished: root.updateRecordingCapabilities(recordingCapabilityCollector.text)
        }
        onExited: (exitCode) => {
            if (exitCode !== 0 && !root.recordingCapabilitiesLoaded)
                root.recordingCapabilitiesLoaded = true
        }
    }

    function applyRecordingPreset(preset) {
        Config.setNestedValue("screenRecord.qualityPreset", preset)
        switch (preset) {
        case "compact":
            Config.setNestedValue("screenRecord.accelerationMode", "auto")
            Config.setNestedValue("screenRecord.videoCodec", "libx264")
            Config.setNestedValue("screenRecord.audioCodec", "aac")
            Config.setNestedValue("screenRecord.fps", 30)
            Config.setNestedValue("screenRecord.videoBitrateKbps", 6000)
            Config.setNestedValue("screenRecord.audioBitrateKbps", 128)
            Config.setNestedValue("screenRecord.audioSampleRate", 48000)
            Config.setNestedValue("screenRecord.pixelFormat", "yuv420p")
            Config.setNestedValue("screenRecord.preset", "veryfast")
            Config.setNestedValue("screenRecord.crf", 28)
            break
        case "balanced":
            Config.setNestedValue("screenRecord.accelerationMode", "auto")
            Config.setNestedValue("screenRecord.videoCodec", "libx264")
            Config.setNestedValue("screenRecord.audioCodec", "aac")
            Config.setNestedValue("screenRecord.fps", 60)
            Config.setNestedValue("screenRecord.videoBitrateKbps", 10000)
            Config.setNestedValue("screenRecord.audioBitrateKbps", 160)
            Config.setNestedValue("screenRecord.audioSampleRate", 48000)
            Config.setNestedValue("screenRecord.pixelFormat", "yuv420p")
            Config.setNestedValue("screenRecord.preset", "veryfast")
            Config.setNestedValue("screenRecord.crf", 23)
            break
        case "quality":
            Config.setNestedValue("screenRecord.accelerationMode", "auto")
            Config.setNestedValue("screenRecord.videoCodec", "libx264")
            Config.setNestedValue("screenRecord.audioCodec", "aac")
            Config.setNestedValue("screenRecord.fps", 60)
            Config.setNestedValue("screenRecord.videoBitrateKbps", 16000)
            Config.setNestedValue("screenRecord.audioBitrateKbps", 192)
            Config.setNestedValue("screenRecord.audioSampleRate", 48000)
            Config.setNestedValue("screenRecord.pixelFormat", "yuv420p")
            Config.setNestedValue("screenRecord.preset", "medium")
            Config.setNestedValue("screenRecord.crf", 18)
            break
        case "master":
            Config.setNestedValue("screenRecord.accelerationMode", "auto")
            Config.setNestedValue("screenRecord.videoCodec", "libx264")
            Config.setNestedValue("screenRecord.audioCodec", "aac")
            Config.setNestedValue("screenRecord.fps", 60)
            Config.setNestedValue("screenRecord.videoBitrateKbps", 28000)
            Config.setNestedValue("screenRecord.audioBitrateKbps", 256)
            Config.setNestedValue("screenRecord.audioSampleRate", 48000)
            Config.setNestedValue("screenRecord.pixelFormat", "yuv420p")
            Config.setNestedValue("screenRecord.preset", "slow")
            Config.setNestedValue("screenRecord.crf", 14)
            break
        }
    }

    SettingsCardSection {
        id: screenRecordSection
        settingsTaskSection: "recording"
        _preventBentoReparent: true
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        visible: root.activeSection === "recording"
        expanded: true
        icon: "screen_record"
        title: Translation.tr("Screen recording")

        readonly property bool isCustomPreset: (Config.options?.screenRecord?.qualityPreset ?? "balanced") === "custom"

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 740 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 12
                rowSpacing: 8

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "pip"
                    text: Translation.tr("Show recording overlay")
                    autoToggle: false
                    checked: root.isPanelEnabled("iiRecordingOsd")
                    onToggledByUser: nextChecked => {
                        Config.setNestedValue("screenRecord.showOsd", nextChecked)
                        root.setPanelEnabled("iiRecordingOsd", nextChecked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "mouse"
                    text: Translation.tr("Auto-hide recording OSD")
                    checked: Config.options?.screenRecord?.recordingOsd?.autoHide ?? false
                    onCheckedChanged: Config.setNestedValue("screenRecord.recordingOsd.autoHide", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications"
                    text: Translation.tr("Recording notifications")
                    checked: Config.options?.screenRecord?.showNotifications ?? true
                    onCheckedChanged: Config.setNestedValue("screenRecord.showNotifications", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "swap_horiz"
                    text: Translation.tr("Fallback if preferred encoder fails")
                    checked: Config.options?.screenRecord?.enableFallback ?? true
                    onCheckedChanged: {
                        if (checked !== (Config.options?.screenRecord?.enableFallback ?? true))
                            root.setRecordingConfig("screenRecord.enableFallback", checked);
                    }
                }
            }

            LoadingText {
                Layout.fillWidth: true
                visible: false
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Recording folder")

                Rectangle {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: recFolderGrid.implicitHeight + 16
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 0

                    GridLayout {
                        id: recFolderGrid
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 12
                            rightMargin: 10
                        }
                        columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 8

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: Directories.shortHomePath(root.effectiveRecordingPath)
                            color: SettingsMaterialPreset.textColor
                            elide: Text.ElideMiddle
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                            spacing: 8

                            RippleButtonWithIcon {
                                materialIcon: "folder_open"
                                mainText: Translation.tr("Open folder")
                                onClicked: ShellExec.openDirectory(root.effectiveRecordingPath, Translation.tr("Open recordings folder"))
                            }

                            RippleButtonWithIcon {
                                materialIcon: "drive_file_move"
                                mainText: Translation.tr("Change folder")
                                onClicked: root.openCaptureFolderDialog("recordings")
                            }
                        }
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Quality preset")
                tooltip: Translation.tr("Tradeoff between file size and quality.")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    wrapFullLabels: true
                    currentValue: Config.options?.screenRecord?.qualityPreset ?? "balanced"
                    onSelected: newValue => {
                        if (newValue === "custom")
                            Config.setNestedValue("screenRecord.qualityPreset", "custom")
                        else
                            root.applyRecordingPreset(newValue)
                    }
                    options: root.recordingQualityPresetOptions
                }
            }

            SettingsPresetRow {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                icon: "speed"
                text: Translation.tr("Frame rate")
                from: 15
                to: 144
                stepSize: 1
                value: Config.options?.screenRecord?.fps ?? 60
                displayValue: Math.round(liveValue) + " FPS"
                presets: [
                    { label: "24 FPS", value: 24 },
                    { label: "30 FPS", value: 30 },
                    { label: "60 FPS", value: 60 },
                    { label: "120 FPS", value: 120 }
                ]
                onMoved: nextValue => root.setRecordingConfig("screenRecord.fps", Math.round(nextValue))
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 520 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 14
                rowSpacing: 10

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                    title: Translation.tr("Acceleration")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        wrapFullLabels: true
                        currentValue: root.configuredAccelerationMode
                        onSelected: newValue => root.setRecordingAccelerationMode(newValue)
                        options: root.recordingAccelerationOptions
                    }
                }

                RecordingDropdownField {
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: 4
                    title: Translation.tr("Codec")
                    description: ""
                    options: root.availableVideoCodecOptions()
                    currentValue: root.effectiveVideoCodec
                    onSelected: newValue => root.setRecordingConfig("screenRecord.videoCodec", newValue)
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Recording audio")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    wrapFullLabels: true
                    currentValue: root.recordingAudioMode
                    onSelected: newValue => RecorderStatus.setConfiguredAudioMode(newValue)
                    options: root.recordingAudioModeOptions
                }

                NoticeBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.recordingAudioMode === "both"
                    materialIcon: root.audioMixAvailable ? "instant_mix" : "warning"
                    text: root.audioMixAvailable
                        ? Translation.tr("Alis combines system audio and microphone automatically. The temporary audio route is removed when recording ends.")
                        : Translation.tr("System and microphone audio cannot be combined on this setup. Recording will continue with whichever source is available.")
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.recordingAudioMode === "system" || root.recordingAudioMode === "microphone" || root.recordingAudioMode === "both"
                    columns: (root.recordingAudioMode === "both" && width >= 520 * Appearance.fontSizeScale) ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    RecordingDropdownField {
                        visible: root.recordingAudioMode === "system" || root.recordingAudioMode === "both"
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("System audio source")
                        description: Translation.tr("Auto follows the current default output device.")
                        options: root.availableSystemAudioSourceOptions()
                        currentValue: RecorderStatus.configuredSystemAudioSource
                        onSelected: newValue => RecorderStatus.setConfiguredSystemAudioSource(newValue)
                    }

                    RecordingDropdownField {
                        visible: root.recordingAudioMode === "microphone" || root.recordingAudioMode === "both"
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Microphone source")
                        description: Translation.tr("Auto follows the current default microphone.")
                        options: root.availableMicrophoneSourceOptions()
                        currentValue: RecorderStatus.configuredMicrophoneSource
                        onSelected: newValue => RecorderStatus.setConfiguredMicrophoneSource(newValue)
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: screenRecordSection.isCustomPreset
                title: Translation.tr("Video")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 520 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Bitrate")
                        description: Translation.tr("Higher = better quality, bigger file.")
                        options: root.recordingVideoBitrateOptions
                        currentValue: Config.options?.screenRecord?.videoBitrateKbps ?? 12000
                        onSelected: newValue => root.setRecordingConfig("screenRecord.videoBitrateKbps", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        fieldEnabled: root.effectiveSoftwareEncoding
                        title: Translation.tr("CRF")
                        description: Translation.tr("Lower = better quality. Software mode only.")
                        disabledTooltip: root.softwareOnlyDisabledHint
                        options: root.recordingCrfOptions
                        currentValue: Config.options?.screenRecord?.crf ?? 21
                        onSelected: newValue => root.setRecordingConfig("screenRecord.crf", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        fieldEnabled: root.effectiveSoftwareEncoding
                        title: Translation.tr("Encoder speed")
                        description: Translation.tr("Software mode only.")
                        disabledTooltip: root.softwareOnlyDisabledHint
                        options: root.recordingSoftwarePresetOptions
                        currentValue: Config.options?.screenRecord?.preset ?? "veryfast"
                        onSelected: newValue => root.setRecordingConfig("screenRecord.preset", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        fieldEnabled: root.effectiveSoftwareEncoding
                        title: Translation.tr("Pixel format")
                        description: Translation.tr("Software mode only.")
                        disabledTooltip: root.softwareOnlyDisabledHint
                        options: root.recordingPixelFormatOptions
                        currentValue: Config.options?.screenRecord?.pixelFormat ?? "yuv420p"
                        onSelected: newValue => root.setRecordingConfig("screenRecord.pixelFormat", newValue)
                    }
                }

                SettingsNote {
                    visible: !root.effectiveSoftwareEncoding
                    icon: "info"
                    text: Translation.tr("CRF, encoder speed and pixel format apply to software codecs only; GPU encoding uses bitrate.")
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: screenRecordSection.isCustomPreset
                title: Translation.tr("Audio encoding")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 520 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Bitrate")
                        description: ""
                        options: root.recordingAudioBitrateOptions
                        currentValue: Config.options?.screenRecord?.audioBitrateKbps ?? 192
                        onSelected: newValue => root.setRecordingConfig("screenRecord.audioBitrateKbps", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Backend")
                        description: ""
                        options: root.recordingAudioBackendOptions
                        currentValue: Config.options?.screenRecord?.audioBackend ?? ""
                        onSelected: newValue => root.setRecordingConfig("screenRecord.audioBackend", newValue)
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: screenRecordSection.isCustomPreset && root.vaapiRecordingAvailable
                title: Translation.tr("VAAPI hardware")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 520 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Render device")
                        description: ""
                        options: root.availableHardwareDeviceOptions()
                        currentValue: Config.options?.screenRecord?.hardwareDevice ?? "/dev/dri/renderD128"
                        onSelected: newValue => root.setRecordingConfig("screenRecord.hardwareDevice", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("VAAPI filter")
                        description: ""
                        options: root.ensureOption(root.recordingVaapiFilterOptions, Config.options?.screenRecord?.vaapiFilter ?? "scale_vaapi=format=nv12:out_range=full", `${Translation.tr("Configured filter")}: ${Config.options?.screenRecord?.vaapiFilter ?? "scale_vaapi=format=nv12:out_range=full"}`)
                        currentValue: Config.options?.screenRecord?.vaapiFilter ?? "scale_vaapi=format=nv12:out_range=full"
                        onSelected: newValue => root.setRecordingConfig("screenRecord.vaapiFilter", newValue)
                    }
                }
            }
        }
    }

    SettingsCardSection {
        id: recordingFileAndCompressSection
        settingsTaskSection: "recording"
        _preventBentoReparent: true
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        visible: root.activeSection === "recording"
        expanded: true
        icon: "video_file"
        title: Translation.tr("Recording File & Compression")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 520 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 14
                rowSpacing: 8

                RecordingDropdownField {
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    title: Translation.tr("Audio codec")
                    description: ""
                    options: root.availableAudioCodecOptions()
                    currentValue: Config.options?.screenRecord?.audioCodec ?? "aac"
                    onSelected: newValue => root.setRecordingConfig("screenRecord.audioCodec", newValue)
                }

                RecordingDropdownField {
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    title: Translation.tr("Sample rate")
                    description: ""
                    options: root.recordingSampleRateOptions
                    currentValue: Config.options?.screenRecord?.audioSampleRate ?? 48000
                    onSelected: newValue => root.setRecordingConfig("screenRecord.audioSampleRate", newValue)
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Upload compression")

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "compress"
                    text: Translation.tr("Compress recordings for upload")
                    checked: Config.options?.screenRecord?.discordCompress?.enabled ?? false
                    onCheckedChanged: Config.setNestedValue("screenRecord.discordCompress.enabled", checked)
                    StyledToolTip {
                        text: Translation.tr("Creates a separate compressed copy after recording")
                    }
                }

                NoticeBox {
                    visible: Config.options?.screenRecord?.discordCompress?.enabled ?? false
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    materialIcon: "info"
                    text: Translation.tr("Two-pass H.264 makes a smaller copy; original stays intact. Higher CPU load.")
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.screenRecord?.discordCompress?.enabled ?? false
                    title: Translation.tr("Target size")
                    tooltip: Translation.tr("Clips already under target are skipped. A safety margin is applied automatically.")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        wrapFullLabels: true
                        currentValue: Config.options?.screenRecord?.discordCompress?.targetSizeMb ?? 10
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.targetSizeMb", newValue)
                        options: root.recordingDiscordTargetSizeOptions
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.screenRecord?.discordCompress?.enabled ?? false
                    title: Translation.tr("Compressed filename format")
                    tooltip: Translation.tr("Use {name} for the original filename and date tokens. Defaults to {name}.compressed.")

                    MaterialTextField {
                        id: compressedFilenameField
                        objectName: "uploadCompressionFilenameField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumHeight: 44
                        wrapMode: TextEdit.NoWrap
                        placeholderText: "{name}.compressed"
                        text: Config.options?.screenRecord?.discordCompress?.filenameFormat ?? "{name}.compressed"
                        onEditingFinished: {
                            const trimmed = text.trim()
                            const normalized = trimmed.length > 0 ? trimmed : "{name}.compressed"
                            Config.setNestedValue("screenRecord.discordCompress.filenameFormat", normalized)
                            text = Qt.binding(() => Config.options?.screenRecord?.discordCompress?.filenameFormat ?? "{name}.compressed")
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.screenRecord?.discordCompress?.enabled ?? false
                    columns: width >= 660 * Appearance.fontSizeScale ? 3 : (width >= 440 * Appearance.fontSizeScale ? 2 : 1)
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Max dimension")
                        description: "Caps resolution to preserve bitrate on longer clips."
                        options: root.recordingDiscordDimensionOptions
                        currentValue: Config.options?.screenRecord?.discordCompress?.maxDimension ?? 1280
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.maxDimension", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Encoding mode")
                        description: Translation.tr("Two-pass software maximizes sharpness; GPU favors speed.")
                        options: root.recordingUploadEncoderModeOptions
                        currentValue: Config.options?.screenRecord?.discordCompress?.encoderMode ?? "quality"
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.encoderMode", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Max FPS")
                        description: Translation.tr("Auto steps 60 FPS down to 30 FPS before lowering resolution.")
                        options: root.recordingUploadMaxFpsOptions
                        currentValue: Config.options?.screenRecord?.discordCompress?.maxFps ?? "auto"
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.maxFps", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        fieldEnabled: (Config.options?.screenRecord?.discordCompress?.encoderMode ?? "quality") === "quality"
                        disabledTooltip: Translation.tr("Applies to Quality (2-pass) software encoding.")
                        title: Translation.tr("Encoder speed")
                        description: "Slower presets yield smaller files at equal sharpness."
                        options: root.recordingSoftwarePresetOptions
                        currentValue: Config.options?.screenRecord?.discordCompress?.preset ?? "slow"
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.preset", newValue)
                    }

                    RecordingDropdownField {
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        title: Translation.tr("Audio bitrate")
                        description: Translation.tr("Automatically reduced if the clip needs more video budget.")
                        options: root.recordingAudioBitrateOptions
                        currentValue: Config.options?.screenRecord?.discordCompress?.audioBitrateKbps ?? 96
                        onSelected: newValue => Config.setNestedValue("screenRecord.discordCompress.audioBitrateKbps", newValue)
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 10

                    RippleButtonWithIcon {
                        objectName: "compressExistingVideoButton"
                        enabled: !root.manualCompressRunning
                        materialIcon: "compress"
                        mainText: root.manualCompressRunning
                            ? Translation.tr("Compressing…")
                            : Translation.tr("Compress existing video…")
                        onClicked: compressVideoFileDialog.open()
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: root.manualCompressStatus.length > 0
                        text: root.manualCompressStatus
                        color: SettingsMaterialPreset.secondaryTextColor
                        font.pixelSize: Appearance.font.pixelSize.smallie
                        elide: Text.ElideMiddle
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Recording filename format (date tokens)")

                MaterialTextField {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumHeight: 44
                    wrapMode: TextEdit.NoWrap
                    placeholderText: "recording_%Y-%m-%d_%H.%M.%S"
                    text: Config.options?.screenRecord?.recordingNameFormat ?? "recording_%Y-%m-%d_%H.%M.%S"
                    onEditingFinished: Config.setNestedValue("screenRecord.recordingNameFormat", text)
                }
            }
        }
    }

    SettingsCardSection {
        id: screenSnippingSection
        settingsTaskSection: "snipping"
        _preventBentoReparent: true
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        visible: root.activeSection === "snipping"
        expanded: true
        icon: "screenshot_frame_2"
        title: Translation.tr("Screen Snipping, OCR & Lens")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 500 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 12
                rowSpacing: 8

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "history"
                    text: Translation.tr("Remember last snip choice")
                    checked: Config.options?.regionSelector?.rememberSnipChoice ?? true
                    onCheckedChanged: Config.setNestedValue("regionSelector.rememberSnipChoice", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "point_scan"
                    text: Translation.tr("Show aim lines")
                    checked: Config.options?.regionSelector?.rect?.showAimLines ?? true
                    onCheckedChanged: {
                        Config.setNestedValue("regionSelector.rect.showAimLines", checked);
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Screenshots folder")

                Rectangle {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: shotFolderGrid.implicitHeight + 16
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 0

                    GridLayout {
                        id: shotFolderGrid
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 12
                            rightMargin: 10
                        }
                        columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 8

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: Directories.shortHomePath(root.effectiveScreenshotPath)
                            color: SettingsMaterialPreset.textColor
                            elide: Text.ElideMiddle
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                            spacing: 8

                            RippleButtonWithIcon {
                                materialIcon: "folder_open"
                                mainText: Translation.tr("Open folder")
                                onClicked: ShellExec.openDirectory(root.effectiveScreenshotPath, Translation.tr("Open screenshots folder"))
                            }

                            RippleButtonWithIcon {
                                materialIcon: "drive_file_move"
                                mainText: Translation.tr("Change folder")
                                onClicked: root.openCaptureFolderDialog("screenshots")
                            }
                        }
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Hint target regions")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 540 * Appearance.fontSizeScale ? 3 : (width >= 340 * Appearance.fontSizeScale ? 2 : 1)
                    uniformCellWidths: columns > 1
                    columnSpacing: 16
                    rowSpacing: 6

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 1
                        buttonIcon: "select_window"
                        text: Translation.tr('Windows')
                        checked: Config.options?.regionSelector?.targetRegions?.windows ?? true
                        onCheckedChanged: {
                            Config.setNestedValue("regionSelector.targetRegions.windows", checked);
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 1
                        buttonIcon: "right_panel_open"
                        text: Translation.tr('Layers')
                        checked: Config.options?.regionSelector?.targetRegions?.layers ?? true
                        onCheckedChanged: {
                            Config.setNestedValue("regionSelector.targetRegions.layers", checked);
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 1
                        buttonIcon: "nearby"
                        text: Translation.tr('Content')
                        checked: Config.options?.regionSelector?.targetRegions?.content ?? false
                        onCheckedChanged: {
                            Config.setNestedValue("regionSelector.targetRegions.content", checked);
                        }
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Google Lens")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: (Config.options?.search?.imageSearch?.useCircleSelection ?? false) ? "circle" : "rectangles"
                    onSelected: newValue => {
                        Config.setNestedValue("search.imageSearch.useCircleSelection", newValue === "circle");
                    }
                    options: [
                        { icon: "activity_zone", value: "rectangles", displayName: Translation.tr("Rectangular") },
                        { icon: "gesture", value: "circle", displayName: Translation.tr("Circle to Search") }
                    ]
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 780 * Appearance.fontSizeScale ? 3 : (width >= 480 * Appearance.fontSizeScale ? 2 : 1)
                uniformCellWidths: columns > 1
                columnSpacing: 14
                rowSpacing: 8

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "draw"
                    text: Translation.tr("Native screenshot editor")
                    checked: Config.options?.regionSelector?.annotation?.useNativeEditor ?? true
                    onCheckedChanged: Config.setNestedValue("regionSelector.annotation.useNativeEditor", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "label"
                    text: Translation.tr("Region labels")
                    checked: Config.options?.regionSelector?.targetRegions?.showLabel ?? false
                    onCheckedChanged: Config.setNestedValue("regionSelector.targetRegions.showLabel", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "open_in_new"
                    text: Translation.tr("External Satty editor")
                    checked: Config.options?.regionSelector?.annotation?.useSatty ?? false
                    onCheckedChanged: Config.setNestedValue("regionSelector.annotation.useSatty", checked)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 12
                rowSpacing: 10

                SettingsMetricControl {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    icon: "padding"
                    text: Translation.tr("Target padding (px)")
                    from: 0
                    to: 24
                    stepSize: 1
                    unit: " px"
                    currentValue: Config.options?.regionSelector?.targetRegions?.selectionPadding ?? 5
                    onMoved: nextValue => Config.setNestedValue("regionSelector.targetRegions.selectionPadding", Math.round(nextValue))
                }

                SettingsMetricControl {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    icon: "gesture"
                    text: Translation.tr("Circle stroke (px)")
                    from: 2
                    to: 16
                    stepSize: 1
                    unit: " px"
                    currentValue: Config.options?.regionSelector?.circle?.strokeWidth ?? 6
                    onMoved: nextValue => Config.setNestedValue("regionSelector.circle.strokeWidth", Math.round(nextValue))
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Screenshot filename format")

                MaterialTextField {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumHeight: 44
                    wrapMode: TextEdit.NoWrap
                    placeholderText: "ss-%Y%m%d-%H%M%S"
                    text: Config.options?.regionSelector?.screenshotNameFormat ?? "ss-%Y%m%d-%H%M%S"
                    onEditingFinished: Config.setNestedValue("regionSelector.screenshotNameFormat", text)
                }
            }
        }
    }
}
