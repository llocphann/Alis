pragma Singleton
import QtQuick
import Quickshell
import qs.modules.common
import qs.services
import "PowerRenderQuality.js" as Policy

Singleton {
    id: root
    // Optional test-only override ("power-saver" | "balanced" | "performance")
    // so silent offscreen tests can exercise all 3 power profiles without DBus.
    property string _testProfileOverride: ""
    on_TestProfileOverrideChanged: {
        if (typeof Appearance !== "undefined" && Appearance)
            Appearance._testPowerProfileOverride = _testProfileOverride
    }
    readonly property string powerProfile: _testProfileOverride.length > 0
        ? _testProfileOverride
        : PowerProfileBridge.profileName
    readonly property bool powerSaver: powerProfile === "power-saver"
        || Boolean(Config.options?.performance?.lowPower ?? false)
    readonly property string animationProfile: Policy.animationProfile(
        powerProfile, Boolean(Config.options?.performance?.lowPower ?? false))
    readonly property bool fadeOnlyAnimations: animationProfile === "power-saver"
    readonly property bool largeOverlayFadeAnimations:
        Policy.surfaceAnimationMode(animationProfile, "largeOverlay") === "fade"
    readonly property bool screenEdgeSlideAllowed:
        Policy.surfaceAnimationMode(animationProfile, "screenEdge") === "slide"
    readonly property bool islandLiquidMorphAllowed:
        Policy.surfaceAnimationMode(animationProfile, "island") === "liquid"
    readonly property bool windowLiquidMorphAllowed:
        Policy.surfaceAnimationMode(animationProfile, "window") === "liquid"
    readonly property bool wallpaperFadeOnly:
        Policy.surfaceAnimationMode(animationProfile, "wallpaper") === "fade"
    readonly property bool keepPanelsWarmEffective:
        Policy.keepPanelsWarmAllowed(animationProfile, Boolean(Config.options?.performance?.keepPanelsWarm ?? false))
    function surfaceAnimationMode(surfaceKind): string {
        return Policy.surfaceAnimationMode(root.animationProfile, surfaceKind)
    }
    function surfaceFadeDuration(baseMs): int {
        return Policy.surfaceFadeDuration(root.animationProfile, baseMs)
    }
    readonly property string abyssQuality: Policy.abyss(Config.options?.abyss?.quality,
        Config.options?.abyss?.autoQuality ?? false,powerProfile)
    readonly property string aquaQuality: Policy.aqua(Config.options?.abyss?.companion?.renderQuality,
        Config.options?.abyss?.companion?.autoQuality ?? false,powerProfile)
    readonly property string aquaQualityLabel:
        Policy.aquaLabel(aquaQuality)
}
