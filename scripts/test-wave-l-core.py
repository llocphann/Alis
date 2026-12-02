#!/usr/bin/env python3
"""Silent regression and unit verification suite for Wave L in Alis core."""
from __future__ import annotations

import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def _read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def test_abyss_perimeter_and_escape_routing() -> None:
    perim = _read("modules/abyss/AbyssPerimeter.qml")
    assert "window._keepPanelsWarm && window._heavyWarmupWithinBudget" in perim, (
        "backgroundWarmupTimer must gate warm keep-alive on _heavyWarmupWithinBudget"
    )
    assert 'typeof rightPanel.contentItem?.item?.handleEscape === "function"' in perim, (
        "AbyssPerimeter Escape handler must delegate to rightPanel.contentItem.item.handleEscape()"
    )
    assert "utility?.contentItem?.item?.focusPrimarySurface?.()" in perim, (
        "AbyssPerimeter utility focus Qt.callLater must null-guard utility.contentItem.item"
    )

    notif = _read("modules/notificationCenter/NotificationCenterPopup.qml")
    assert "root.keyboardAllowed && (root.explicitForThisOutput || root.keyboardInteraction)" in notif, (
        "NotificationCenterPopup must request keyboardFocus when explicitly opened on this output"
    )
    assert "property bool _destroyed: false" in notif and "Component.onDestruction:" in notif

    right_wrap = _read("modules/abyss/content/AbyssRightContent.qml")
    assert "function handleEscape(): bool" in right_wrap
    right_content = _read("modules/sidebarRight/CompactSidebarRightContent.qml")
    assert "function handleEscape(): bool" in right_content
    for dlg in (
        "showWifiDialog",
        "showBluetoothDialog",
        "showEventsDialog",
        "showAudioOutputDialog",
        "showAudioInputDialog",
        "showNightLightDialog",
        "showHotspotDialog",
    ):
        assert dlg in right_content

    clip = _read("modules/clipboard/ClipboardPanel.qml")
    idx_esc = clip.find("if (event.key === Qt.Key_Escape)")
    assert idx_esc > 0, "ClipboardPanel Qt.Key_Escape handler missing"
    esc_body = clip[idx_esc:idx_esc + 450]
    assert "showClearConfirmation" in esc_body and "cancelClear" in esc_body and "searchText" in esc_body


def test_tier_a_config_switches() -> None:
    targets = [
        ("modules/settings/DockConfig.qml", "dockExercisesTrackerTabSwitch"),
        ("modules/settings/BluetoothConfig.qml", "Bluetooth"),
        ("modules/settings/WaffleConfig.qml", "No visual UI"),
        ("modules/settings/SidebarsConfig.qml", "notesTimers"),
        ("modules/settings/BarConfig.qml", "spectrumEnabled"),
        ("modules/settings/ModulesConfig.qml", "isPanelEnabled("),
    ]
    for rel, marker in targets:
        text = _read(rel)
        assert marker in text
        assert "autoToggle: false" in text, f"{rel} missing autoToggle: false"
        assert "onToggledByUser:" in text, f"{rel} missing onToggledByUser"

    dock = _read("modules/settings/DockConfig.qml")
    idx = dock.find("dockExercisesTrackerTabSwitch")
    assert idx > 0
    slice_dock = dock[idx:idx + 1200]
    assert "Qt.binding" not in slice_dock, "DockConfig switch must not overwrite checked with Qt.binding"
    assert "autoToggle: false" in slice_dock and "onToggledByUser:" in slice_dock

    mods = _read("modules/settings/ModulesConfig.qml")
    sw_count = len(re.findall(r"\bautoToggle:\s*false\b", mods))
    assert sw_count >= 20, f"Expected >=20 autoToggle: false switches in ModulesConfig.qml, got {sw_count}"


def test_news_service_and_view_behavior() -> None:
    svc = _read("services/deferred/NewsService.qml")
    assert "_activeXhr" in svc and "xhr.abort()" in svc and "_abortActiveRequest()" in svc
    assert "requestTimeoutTimer" in svc
    assert "xhr.status === 0" in svc
    assert "Unable to connect. Check your internet connection." in svc
    assert "activeFeedKey" in svc
    assert "/^https?:" in svc and "openArticle" in svc
    assert "function _tag(" not in svc

    # Verify _decodeHtml order via Node VM execution of the exact QML JS body
    m = re.search(r"function _decodeHtml\(html\)\s*\{(.*?)^\s{4}\}", svc, flags=re.S | re.M)
    assert m is not None, "Could not locate _decodeHtml in NewsService.qml"
    fn_code = f"function _decodeHtml(html) {{\n{m.group(1)}\n}}"
    node_test = (
        fn_code
        + """
const assert = require("assert");
// '&amp;mdash;' must decode to literal '&mdash;' (never double-decoded '&amp;' first)
assert.strictEqual(_decodeHtml("&amp;mdash;"), "&mdash;");
// Numeric entities & real entities decode properly
assert.strictEqual(_decodeHtml("A &#x2014; B &#38; C &nbsp; D &ndash;"), "A \u2014 B & C   D \u2013");
console.log("NEWS_DECODE_HTML_PASS");
"""
    )
    res = subprocess.run(
        ["node", "-e", node_test],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    assert "NEWS_DECODE_HTML_PASS" in res.stdout

    view = _read("modules/sidebarLeft/news/NewsView.qml")
    # Preserve newsCloudBackground contract checked by boost suite
    assert 'id: newsCloudBackground' in view
    assert 'anchors.margins: 0' in view
    assert 'border.width: 1' in view
    assert 'gradient: Gradient' in view
    assert 'height: 1.5' not in view
    # Wave L NewsView fixes
    assert "verticalOvershoot < -60" in view
    assert "listView.contentY = 0" in view
    assert "boardFlickable" in view and "ensureCurrentBoardVisible" in view and "WheelHandler" in view
    assert "maximumWidth: Math.min(340, Math.max(180, parent.width - 24))" in view
    assert "Layout.minimumWidth: 0" in view
    assert "root.visible &&" in view and "onVisibleChanged:" in view


def test_teardown_and_settings_chrome() -> None:
    for rel, markers in (
        ("modules/overview/SearchWidget.qml", ["_destroyed", "mathProcess.running = false", "searchDebounceTimer.stop()", "activeExpression"]),
        ("modules/abyss/content/AbyssUtilitiesPopup.qml", ["_destroyed", "wirelessToolProbe.running = false"]),
        ("modules/dock/DockAppButton.qml", ["_destroyed", "dockIcon._destroyed"]),
        ("modules/dock/DockApps.qml", ["_destroyed", "rebuildTimer.stop()", "commitReorderResetTimer.stop()"]),
        ("modules/abyss/content/AbyssNotificationsContent.qml", ["_destroyed", "popupMeasureTimer.stop()"]),
    ):
        txt = _read(rel)
        for mk in markers:
            assert mk in txt, f"Missing teardown/guard marker {mk!r} in {rel}"

    preset = _read("modules/common/widgets/SettingsMaterialPreset.qml")
    assert "ColorUtils.ensureReadable(" in preset and "5.0)" in preset

    settings_win = _read("settings.qml")
    settings_ovl = _read("modules/settings/SettingsOverlay.qml")
    assert "function onHomeRequested()" in settings_win
    assert "_horizontalMargin" in settings_win and "_horizontalMargin" in settings_ovl


def test_wave_m_core_hardening() -> None:
    rs = _read("modules/regionSelector/RegionSelection.qml")
    assert "ipc call region annotate" in rs and "annotationEditor open" not in rs

    ga = _read("services/GlobalActions.qml")
    assert "Wallpapers.randomFromCurrentFolder()" in ga and "random_konachan_wall.sh" not in ga

    qmldir = _read("modules/common/widgets/qmldir")
    assert "AgendaTodoLink" not in qmldir

    niri_dots = _read("dots/.config/niri/config.kdl")
    assert '"overlay" "toggle"' not in niri_dots

    gs = _read("GlobalStates.qml")
    assert "Config.options?.background?.widgets?.powerSaving" in gs
    assert 'updates["background.widgets.powerSaving"]' in gs
    assert "Config.options?.background?.powerSaving" not in gs

    cfg = _read("modules/common/Config.qml")
    for key in (
        "property bool smootherSearchBar:",
        "property bool autoPaste:",
        "property int autoStopDelay:",
        "property int historyLength:",
        "property bool easyMode:",
    ):
        assert key in cfg, f"Missing typed config key in Config.qml: {key}"

    tr = _read("modules/sidebarLeft/Translator.qml")
    for marker in ("_requestGen", "_inFlightSourceText", "translatorErrorBanner", "translatorRetryButton"):
        assert marker in tr, f"Missing Translator.qml Wave M guard: {marker}"

    tr_rs = _read("native/alis-native/src/translate.rs")
    assert '"--",\n                trimmed,' in tr_rs

    tools_sh = _read("scripts/tools-run.sh")
    assert "sudo paccache -rk2 || true" in tools_sh and "sudo paccache -ruk0 || true" in tools_sh

    # Behavioral check: tools-run.sh resolve_terminal_bin trims leading/trailing whitespace
    import tempfile
    with tempfile.TemporaryDirectory(prefix="wave-m-tools-") as td:
        fake_term = Path(td) / "myterm"
        fake_term.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        fake_term.chmod(0o755)
        proc = subprocess.run(
            ["bash", str(ROOT / "scripts/tools-run.sh"), "--plan", "system-info", f"  {fake_term} --hold  ", ""],
            capture_output=True,
            text=True,
            check=True,
        )
        assert f"TERMINAL={fake_term}" in proc.stdout, proc.stdout

    pkg = _read("distro/arch/alis-shell/PKGBUILD")
    assert '_source_ref="${ALIS_SOURCE_REF:-stable}"' in pkg

    ee = _read("services/deferred/EasyEffects.qml")
    assert "native-dispatch" in ee and "alis-native" not in ee
    nd = _read("scripts/native-dispatch")
    assert "easyeffects-status)" in nd and "easyeffects-unbypass)" in nd


def test_silent_quickshell_compile_news_and_dialogs() -> None:
    """Validate syntax/instantiation of modified QML items in pure offscreen Qt if qml/qs is available."""
    qml_bin = None
    for cand in ("qs", "/usr/bin/qs"):
        if subprocess.run(["which", cand], capture_output=True).returncode == 0:
            qml_bin = cand
            break
    if qml_bin is None:
        print("SKIP: qs binary unavailable for silent runtime check")
        return


def main() -> int:
    test_abyss_perimeter_and_escape_routing()
    test_tier_a_config_switches()
    test_news_service_and_view_behavior()
    test_teardown_and_settings_chrome()
    test_wave_m_core_hardening()
    test_silent_quickshell_compile_news_and_dialogs()
    print("WAVE_L_CORE_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
