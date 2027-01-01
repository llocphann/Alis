import QtQuick
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss.looks
import "looks/AbyssWave.js" as Wave

Item {
    id: root
    width: sampleCount; height: 1
    property real outputWidth: 1920
    property real outputHeight: 1080
    property bool presented: true
    property var records: []
    readonly property int sampleCount: AbyssStyle.quality === "performance" ? 128 : 256
    readonly property var parameters: Wave.parameters(Config.options?.abyss?.waves)
    property var simulation: null
    property var massKernels: new Map()
    property string mode: "SLEEPING"
    property int revision: 0
    property real crestPeak: 0
    property real _paintedCrestPeak: 0
    property real _prevPaintedCrestPeak: 0
    property int _projectedRevision: -1
    property bool _textureHasPixels: true
    property real lastStep: 0
    property var _lastTexWords: new Int32Array(0)
    property var _nextTexWords: new Int32Array(0)
    property bool _lastTexCleared: false
    readonly property bool running: ticker.running
    readonly property var texture: textureSource
    property bool wavesEnabled: Config.options?.abyss?.waves?.enabled ?? false
    property bool idleDisturbance: false
    property int idlePoint: 0
    readonly property bool motionAllowed: presented && AbyssStyle.motionEnabled && wavesEnabled
        && !AbyssRenderPolicy.powerSaver && !GameMode.active && !GlobalStates.screenLocked
        && !RecorderStatus.isRecording
    readonly property bool integrationAllowed: motionAllowed
    signal configurationChanged()
    function reset(): void {
        massKernels = new Map()
        simulation = Wave.create(sampleCount,outputWidth,outputHeight,parameters)
        // Disarm the shader synchronously; a hidden/offscreen Canvas may not
        // produce another paint after its last animation clock has stopped.
        crestPeak = 0
        _paintedCrestPeak = 0
        _prevPaintedCrestPeak = 0
        _lastTexWords = new Int32Array(0)
        _lastTexCleared = false
        // A disabled wave solver never consumes mass. The output field still
        // animates while Waves is off, so recalculating up to 256 mass samples
        // on every Recording/Notification geometry frame was wasted CPU work.
        // Resynchronize before the first enabled impulse frame.
        if (integrationAllowed)
            Wave.setMassCached(simulation,records,massKernels)
        mode = "SLEEPING"
        revision++
        configurationChanged()
    }
    function impulse(edge, along, span, strength, mass = 1, channel = "module"): void {
        if (!motionAllowed || strength === 0) return
        if (!simulation) reset()
        const factor = channel === "module" ? (Math.abs(strength)<0.5 ? parameters.hover : parameters.press)
            : (parameters[channel] ?? 1)
        Wave.impulse(simulation,edge,along,span,strength*factor*AbyssStyle.motionIntensity,mass)
        if(channel === "open" || channel === "close")
            Wave.travel(simulation,edge,along,span,strength*factor*AbyssStyle.motionIntensity,mass)
        idleDisturbance = channel === "idle"
        lastStep = Date.now()
        mode = simulation.mode
        revision++
    }
    onMotionAllowedChanged: if(!motionAllowed && simulation) Wave.clearTravel(simulation)
    onIntegrationAllowedChanged: {
        if (!integrationAllowed)
            reset()
        else if (simulation)
            Wave.setMassCached(simulation,records,massKernels)
    }
    onOutputWidthChanged: reset()
    onOutputHeightChanged: reset()
    onSampleCountChanged: reset()
    onParametersChanged: {
        if (simulation) {
            simulation.parameters = parameters
            if(!parameters.popupTravel) Wave.clearTravel(simulation)
        }
        configurationChanged()
    }
    function _syncWaveTexture(): void {
        if (!root.simulation || samples.width <= 0)
            return
        const width = samples.width
        root.crestPeak = Wave.projectCrests(root.simulation, Appearance.effectsEnabled && AbyssStyle.quality !== "performance")
        root._projectedRevision = root.revision
        if (root.crestPeak <= 0.01 && root._paintedCrestPeak <= 0.01
                && root._prevPaintedCrestPeak <= 0.01 && !root._textureHasPixels)
            return
        if (root.idleDisturbance && root.crestPeak < 0.05 && !root._textureHasPixels)
            return
        if (root.crestPeak <= 0.01) {
            root._lastTexCleared = true
            samples.requestPaint()
            return
        }
        const crests = root.simulation.crests
        const whitewater = root.simulation.whitewater
        const inv256 = 65535 / 256
        let nextWords = root._nextTexWords
        if (!nextWords || nextWords.length !== width) {
            nextWords = new Int32Array(width)
            root._nextTexWords = nextWords
        }
        const lastWords = root._lastTexWords
        let changed = root._lastTexCleared || !lastWords || lastWords.length !== width
        for (let i = 0; i < width; i++) {
            const value = Math.round(crests[i] * inv256)
            const foam = Math.round(whitewater[i] * 255)
            const rgb = ((value & 65535) << 8) | (foam & 255)
            nextWords[i] = rgb
            if (!changed && lastWords[i] !== rgb)
                changed = true
        }
        if (!changed)
            return
        if (!root._lastTexWords || root._lastTexWords.length !== width) {
            root._lastTexWords = new Int32Array(nextWords)
        } else {
            root._lastTexWords.set(nextWords)
        }
        root._lastTexCleared = false
        samples.requestPaint()
    }
    onRecordsChanged: if (simulation && integrationAllowed)
        Wave.setMassCached(simulation,records,massKernels)
    onRevisionChanged: root._syncWaveTexture()
    Component.onCompleted: reset()
    Timer {
        id: ticker
        interval: root.idleDisturbance ? 100 : AbyssStyle.quality === "performance" ? 33 : 16
        repeat: true
        running: root.integrationAllowed && root.mode !== "SLEEPING"
        onTriggered: {
            if (!root.simulation)
                return
            const now = Date.now()
            let remaining = Math.max(0, Math.min(0.10, (now - root.lastStep) / 1000))
            root.lastStep = now
            if (remaining > 0.05) {
                Wave.advance(root.simulation, 0.05)
                remaining -= 0.05
            }
            if (root.simulation.mode !== "SLEEPING")
                Wave.advance(root.simulation, remaining)
            root.mode = root.simulation.mode
            root.revision++
        }
    }
    Timer {
        interval: 8000;repeat:true
        running: root.motionAllowed && root.parameters.idle
            && AbyssStyle.quality !== "performance"
            && ((typeof AbyssRenderPolicy === "undefined" || !AbyssRenderPolicy)
                ? true
                : (AbyssRenderPolicy.animationProfile === "performance"))
            && !Appearance.lowPowerMode
        onTriggered: if (root.mode === "SLEEPING") {
            root.idlePoint = (root.idlePoint+1)%7
            root.impulse("top",root.outputWidth*(root.idlePoint+.5)/7,120,.04,1,"idle")
        }
    }
    // One tiny, explicitly updated texture; no desktop capture or time uniform.
    Canvas {
        id: samples
        width: root.sampleCount; height: 1
        renderTarget: Canvas.Image
        onAvailableChanged: if (available) root._syncWaveTexture()
        onWidthChanged: if (width > 0) {
            root._textureHasPixels = true
            root._lastTexWords = new Int32Array(0)
            root._lastTexCleared = false
            if (available) root._syncWaveTexture()
        }
        onPainted: {
            root._prevPaintedCrestPeak = root._paintedCrestPeak
            root._paintedCrestPeak = root.crestPeak
            textureSource.scheduleUpdate()
        }
        onPaint: {
            if (!root.simulation || width <= 0) return
            const reprojected = root._projectedRevision !== root.revision
            if (reprojected) {
                root.crestPeak = Wave.projectCrests(root.simulation, Appearance.effectsEnabled && AbyssStyle.quality !== "performance")
                root._projectedRevision = root.revision
            }
            const ctx = getContext("2d")
            if (root.crestPeak <= 0.01) {
                root._textureHasPixels = false
                ctx.fillStyle = "#000000"
                ctx.fillRect(0, 0, width, 1)
                return
            }
            root._textureHasPixels = true
            // Run-length batch opaque fillRect spans so flat perimeter segments
            // collapse into single draw calls while keeping alpha=255 pixels.
            const precomputed = root._nextTexWords
            const usePrecomputed = !reprojected && precomputed && precomputed.length === width && !root._lastTexCleared
            const crests = root.simulation.crests
            const whitewater = root.simulation.whitewater
            const inv256 = 65535 / 256
            let runStart = 0
            let runRgb = -1
            for (let i = 0; i < width; i++) {
                const rgb = usePrecomputed
                    ? precomputed[i]
                    : (((Math.round(crests[i] * inv256) & 65535) << 8) | (Math.round(whitewater[i] * 255) & 255))
                if (rgb !== runRgb) {
                    if (runRgb >= 0) {
                        ctx.fillStyle = runRgb === 0
                            ? "#000000"
                            : "rgb(" + ((runRgb >> 16) & 255) + "," + ((runRgb >> 8) & 255) + "," + (runRgb & 255) + ")"
                        ctx.fillRect(runStart, 0, i - runStart, 1)
                    }
                    runStart = i
                    runRgb = rgb
                }
            }
            if (runRgb >= 0) {
                ctx.fillStyle = runRgb === 0
                    ? "#000000"
                    : "rgb(" + ((runRgb >> 16) & 255) + "," + ((runRgb >> 8) & 255) + "," + (runRgb & 255) + ")"
                ctx.fillRect(runStart, 0, width - runStart, 1)
            }
        }
    }
    ShaderEffectSource {
        id: textureSource
        // RG16 encodes height / 256; filtered Hermite sampling is monotone.
        readonly property real encodedHeightCeiling: 256
        // Tight upper bound on active crest height so AbyssField.vert only
        // shrinks its skipped transparent interior by the real wave height.
        // Keep a 1-frame high-water mark across GPU texture uploads so decay
        // can never clip a crest still in textureSource.
        readonly property real _effectivePeak: (root.idleDisturbance && root.crestPeak < 0.05 && !root._textureHasPixels)
            ? 0
            : Math.max(root.crestPeak, root._paintedCrestPeak, root._prevPaintedCrestPeak)
        readonly property real activePeakHeight: _effectivePeak > 0.01 ? Math.min(256, Math.ceil(_effectivePeak) + 2) : 0
        readonly property bool activeProfile: root.crestPeak > (root.idleDisturbance && !root._textureHasPixels ? 0.05 : 0.01)
        width: samples.width; height: samples.height
        x: -width; y: -height
        sourceItem: samples
        hideSource: true
        live: false
        smooth: true
        textureSize: Qt.size(root.sampleCount,1)
    }
}
