pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.background.widgets

AbstractBackgroundWidget {
    id: root

    configEntryName: "visualizer"
    defaultConfig: ({
        placementStrategy: "free", preset: "default", vizType: "bars", waveOpacity: -1,
        paletteMode: "cava", barsOrigin: "bottom", waveMode: "fill",
        frequencyProfile: "flat", smoothing: 2, fillRatio: 90, barOpacity: 100,
        barCount: 48, barSpacing: 2, barRadius: 2, barMinHeight: 1,
        lineWidth: 2, edgeInset: 0, edgeSoftness: 28, accentStrength: 70,
        contentWidth: 304, contentHeight: 104, dim: 0,
        widgetScale: 100, widgetOpacity: 100, colorMode: "auto",
        showBackground: true, useBlur: false, showBorder: true,
        backgroundOpacity: 0.76, borderWidth: 1, borderOpacity: 0.2,
        cornerRadius: -1, x: 100, y: 100
    })

    implicitWidth: Math.round(Number(root._readConfigKey("contentWidth") ?? 304) * scaleFactor)
    implicitHeight: Math.round(Number(root._readConfigKey("contentHeight") ?? 104) * scaleFactor)

    visibleWhenLocked: false
    needsColText: true
    resizableAxes: ({ width: "contentWidth", height: "contentHeight" })
    resizeMinWidth: 120
    resizeMinHeight: 48

    readonly property string vizType: Config.getNestedValue("background.widgets.visualizer.vizType", "bars")
    readonly property int waveOpacity: Config.getNestedValue("background.widgets.visualizer.waveOpacity", -1)
    readonly property string paletteMode: Config.getNestedValue(
        "background.widgets.visualizer.paletteMode", "cava")
    readonly property var spectrumPalette: {
        if (root.paletteMode === "accent")
            return [root.widgetAccentVisible, root.widgetAccent2Visible, root.widgetAccent3Visible]
        if (root.paletteMode === "primary")
            return [root.widgetAccent]
        return CavaTheme.visualizerColors
    }

    readonly property bool _active: root.visible
        && root.powerActive && MprisController.anyAudioPlaying

    // ── Style tokens ───────────────────────────────────────────
    readonly property real cardRadius: root.widgetCardRadius

    CavaProcess {
        id: cavaProcess
        active: root._active
        sampleCount: Math.max(50,
            Config.getNestedValue("background.widgets.visualizer.barCount", 48))
    }

    // ── Card background ────────────────────────────────────────
    WidgetSurface {
        regionBrightness: root.regionBrightness
        id: cardBg
        anchors.centerIn: parent
        width: parent.width
        height: parent.height
        surfaceRadius: root.cornerRadiusOverride >= 0 ? root.cornerRadiusOverride : root.cardRadius
        surfaceOpacity: root.backgroundOpacity
        surfaceBorderWidth: root.borderWidth
        surfaceBorderOpacity: root.borderOpacity
        surfaceColor: root.widgetSurfaceInk
        colorMode: root.colorMode
        surfaceAccent: root.widgetAccent
        surfaceFill: root.widgetPlateColor
        surfaceUseBlur: root.effectiveBlur
        screenX: root.x
        screenY: root.y
        screenWidth: root.scaledScreenWidth
        screenHeight: root.scaledScreenHeight
        visible: root.backgroundOpacity > 0 || root.borderWidth > 0 || root.effectiveBlur
    }

    // ── Visualizer rendering ─────────────────────────────────────
    CavaSpectrum {
        anchors.fill: parent
        anchors.margins: root._isAbyssFamily && root.widgetHasSurface
            ? Math.round(8 * root.scaleFactor)
            : (Appearance.angelEverywhere || Appearance.alisEverywhere ? 4 : 0)
        points: cavaProcess.points
        active: root._active && cavaProcess.audioSignalActive
        threadedRendering: true
        visualizerType: root.vizType
        normalizationCeiling: cavaProcess.normalizationCeiling
        spectrumColors: root.spectrumPalette
        spectrumColor: root.widgetAccentVisible
        spectrumOpacity: (root.vizType === "wave"
            ? (root.waveOpacity >= 0 ? root.waveOpacity
                : (Config.options?.appearance?.cava?.waveOpacity ?? 30))
            : Config.getNestedValue("background.widgets.visualizer.barOpacity", 100)) / 100
        fillRatio: Config.getNestedValue("background.widgets.visualizer.fillRatio", 90) / 100
        pixelsPerBar: Math.max(3, (width + barSpacing)
            / Math.max(4, Config.getNestedValue("background.widgets.visualizer.barCount", 48)))
        barSpacing: Config.getNestedValue("background.widgets.visualizer.barSpacing", 2)
        barMinHeight: Config.getNestedValue("background.widgets.visualizer.barMinHeight", 1)
        barRadius: Config.getNestedValue("background.widgets.visualizer.barRadius", 2)
        barsOrigin: Config.getNestedValue("background.widgets.visualizer.barsOrigin", "bottom")
        smoothing: Config.getNestedValue("background.widgets.visualizer.smoothing", 2)
        waveMode: Config.getNestedValue("background.widgets.visualizer.waveMode", "fill")
        // Large threaded desktop Canvas: avoid tracing/stroking the same wave
        // a second time after the filled/ribbon path has already been painted.
        waveOutlineEnabled: false
        lineWidth: Config.getNestedValue("background.widgets.visualizer.lineWidth", 2)
        edgeInset: Config.getNestedValue("background.widgets.visualizer.edgeInset", 0)
        edgeSoftness: Config.getNestedValue("background.widgets.visualizer.edgeSoftness", 28) / 100
        frequencyProfile: Config.getNestedValue(
            "background.widgets.visualizer.frequencyProfile", "flat")
        accentStrength: Config.getNestedValue(
            "background.widgets.visualizer.accentStrength", 70) / 100
        readonly property real _spectrumRadius: (root._isAbyssFamily && root.widgetHasSurface)
            ? Appearance.concentricRadius(cardBg.surfaceRadius, Math.round(8 * root.scaleFactor))
            : cardBg.surfaceRadius
        topLeftRadius: _spectrumRadius
        topRightRadius: _spectrumRadius
        bottomLeftRadius: _spectrumRadius
        bottomRightRadius: _spectrumRadius
    }
}
