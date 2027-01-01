#!/usr/bin/env python3
"""Silent QML runtime regression test for NiriWindowRulesEditor & NiriLayerRulesEditor.

Exercises real Qt6 Repeater modelData (where nested JS arrays become QVariantList and
Array.isArray(x) returns false) to guarantee:
1. Saved per-app window rule cards display the actual app-id/title (never blank or generic
   "Window rule") and non-empty match subtitles.
2. Clicking Edit on any saved rule populates Match App ID / Match Title / Excludes and
   shows the app name in the editor header.
3. Multi-clause rules (e.g. title in matches[0], app-id in matches[1]) surface app-id in
   the editor, show readable preserved extra clauses, and round-trip all clauses/extra_lines
   in original order on save.
4. NiriLayerRulesEditor preserves extra matches, excludes, and extra_lines when edited
   from Repeater modelData.
"""
from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs


QML_HARNESS = r'''//@ pragma ShellId alis-niri-window-rules-editor-test
import QtQuick
import QtQuick.Layouts
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common

ShellRoot {
    id: harness
    property int checks: 0
    property var lastSavedWindowRule: null
    property var lastSavedLayerRule: null

    Component.onCompleted: Quickshell.watchFiles = false

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 920
        implicitHeight: 900
        color: "#0b0e14"

        Flickable {
            anchors.fill: parent
            contentWidth: width
            contentHeight: hostCol.implicitHeight + 24

            ColumnLayout {
                id: hostCol
                width: parent.width - 24
                x: 12
                y: 12
                spacing: 16

                Loader {
                    id: wrLoader
                    Layout.fillWidth: true
                    source: Qt.resolvedUrl("modules/settings/NiriWindowRulesEditor.qml")
                    onLoaded: {
                        item.workspaces = [{ name: "browser" }, { name: "vms" }]
                        item.outputNames = ["eDP-1", "HDMI-A-1"]
                        item.rules = [
                            {
                                file: "90-user-extra.kdl",
                                index: 0,
                                enabled: true,
                                comment: "",
                                matches: [{ "app-id": "^firefox$" }],
                                excludes: [{ "title": "^Picture-in-Picture$" }],
                                props: {
                                    open_on_workspace: "browser",
                                    open_maximized: "true",
                                    open_floating: "unset",
                                    open_maximized_to_edges: "unset",
                                    open_fullscreen: "unset",
                                    open_focused: "unset",
                                    block_out_from: "",
                                    variable_refresh_rate: "unset",
                                    clip_to_geometry: "unset",
                                    draw_border_with_background: "unset",
                                    geometry_corner_radius: "12",
                                    opacity: "0.95",
                                    default_column_width_mode: "unset",
                                    default_window_height_mode: "unset",
                                    floating_pos_enabled: false,
                                    focus_ring_off: false,
                                    border_off: false,
                                    shadow_off: false
                                },
                                extra_lines: ["min-width 640"]
                            },
                            {
                                file: "90-user-extra.kdl",
                                index: 1,
                                enabled: true,
                                comment: "",
                                matches: [
                                    { "title": "Virtual Machine Manager" },
                                    { "app-id": "virt-manager" }
                                ],
                                excludes: [],
                                props: {
                                    open_on_workspace: "vms",
                                    open_floating: "true",
                                    open_maximized: "unset",
                                    open_maximized_to_edges: "unset",
                                    open_fullscreen: "unset",
                                    open_focused: "unset",
                                    block_out_from: "",
                                    variable_refresh_rate: "unset",
                                    clip_to_geometry: "unset",
                                    draw_border_with_background: "unset",
                                    geometry_corner_radius: "",
                                    opacity: "",
                                    default_column_width_mode: "unset",
                                    default_window_height_mode: "unset",
                                    floating_pos_enabled: false,
                                    focus_ring_off: false,
                                    border_off: false,
                                    shadow_off: false
                                },
                                extra_lines: ["scroll-factor 0.5"]
                            }
                        ]
                        item.saveRuleRequested.connect(payload => {
                            harness.lastSavedWindowRule = payload
                        })
                    }
                }

                Loader {
                    id: lrLoader
                    Layout.fillWidth: true
                    source: Qt.resolvedUrl("modules/settings/NiriLayerRulesEditor.qml")
                    onLoaded: {
                        item.layerRules = [
                            {
                                file: "35-layer-rules.kdl",
                                index: 0,
                                enabled: true,
                                comment: "Shell backdrop",
                                namespace: "^quickshell:wallpaper$",
                                at_startup: "unset",
                                matches: [
                                    { "namespace": "^quickshell:wallpaper$" },
                                    { "namespace": "^awww-daemon$" }
                                ],
                                excludes: [{ "namespace": "^debug-layer$" }],
                                place_within_backdrop: "true",
                                opacity: "",
                                geometry_corner_radius: "",
                                block_out_from: "",
                                shadow_off: false,
                                extra_lines: ["baba-is-float true"]
                            }
                        ]
                        item.saveLayerRuleRequested.connect(payload => {
                            harness.lastSavedLayerRule = payload
                        })
                    }
                }

                Loader {
                    id: wsLoader
                    Layout.fillWidth: true
                    source: Qt.resolvedUrl("modules/settings/NiriWorkspacesEditor.qml")
                }

                Loader {
                    id: envLoader
                    Layout.fillWidth: true
                    source: Qt.resolvedUrl("modules/settings/NiriEnvVarsEditor.qml")
                }

                Loader {
                    id: niriCfgLoader
                    Layout.fillWidth: true
                    source: Qt.resolvedUrl("modules/settings/NiriConfig.qml")
                }
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(cond, msg) {
            harness.checks++
            if (!cond)
                throw new Error(msg)
        }

        function collectByName(obj, name, out) {
            if (!obj) return
            if (obj.objectName === name)
                out.push(obj)
            const kids = obj.children || []
            for (let i = 0; i < kids.length; ++i)
                collectByName(kids[i], name, out)
        }

        function run() {
            try {
                tryVerify(() => wrLoader.status === Loader.Ready && lrLoader.status === Loader.Ready
                    && wsLoader.status === Loader.Ready && envLoader.status === Loader.Ready
                    && niriCfgLoader.status === Loader.Ready, 8000)
                wait(80)

                const wr = wrLoader.item
                const lr = lrLoader.item
                const ws = wsLoader.item
                const envEd = envLoader.item
                const niriCfg = niriCfgLoader.item
                check(wr !== null && lr !== null && ws !== null && envEd !== null && niriCfg !== null, "editors failed to load")

                // 1. Verify Repeater rule cards display real app names & match subtitles (NOT "Window rule" / empty)
                const titles = []
                const subtitles = []
                const editBtns = []
                collectByName(wr, "wrRuleTitleText", titles)
                collectByName(wr, "wrRuleSubtitleText", subtitles)
                collectByName(wr, "wrRuleEditButton", editBtns)
                check(titles.length === 2 && subtitles.length === 2 && editBtns.length === 2,
                    "expected 2 rendered rule cards, got titles=" + titles.length + " subs=" + subtitles.length + " btns=" + editBtns.length)
                check(titles[0].text === "^firefox$",
                    "rule 0 title wrong (regression to generic 'Window rule'?): got '" + titles[0].text + "'")
                check(subtitles[0].text.indexOf("app=^firefox$") >= 0 && subtitles[0].text.indexOf("!title=^Picture-in-Picture$") >= 0,
                    "rule 0 subtitle missing app/exclude: got '" + subtitles[0].text + "'")
                check(titles[1].text === "virt-manager",
                    "multi-clause rule 1 title should pick app-id 'virt-manager', got '" + titles[1].text + "'")
                check(subtitles[1].text.indexOf("app=virt-manager") >= 0 && subtitles[1].text.indexOf("title=Virtual Machine Manager") >= 0,
                    "multi-clause rule 1 subtitle incomplete: got '" + subtitles[1].text + "'")

                // 2. Click Edit on rule 0 (from real Repeater modelData) -> must populate App ID, Exclude, Extra Lines
                editBtns[0].clicked()
                wait(50)
                const appIdField = findChild(wr, "wrMatchAppIdField")
                const headerTitle = findChild(wr, "wrEditorHeaderTitle")
                const saveBtn = findChild(wr, "wrSaveRuleButton")
                check(appIdField && headerTitle && saveBtn, "missing editor form controls")
                check(wr.editorOpen === true && wr.editingExisting === true, "editor did not open for rule 0")
                check(appIdField.text === "^firefox$",
                    "clicking Edit on rule 0 wiped Match App ID: got '" + appIdField.text + "'")
                check(headerTitle.text.indexOf("^firefox$") >= 0,
                    "editor header must display edited app name, got '" + headerTitle.text + "'")
                check(wr.draftExcludeTitle === "^Picture-in-Picture$",
                    "clicking Edit on rule 0 wiped Exclude Title: got '" + wr.draftExcludeTitle + "'")
                check(wr.preservedExtraLines.length === 1 && wr.preservedExtraLines[0] === "min-width 640",
                    "clicking Edit on rule 0 wiped extra_lines: " + JSON.stringify(wr.preservedExtraLines))

                // Save rule 0 without losing excludes or extra_lines
                harness.lastSavedWindowRule = null
                saveBtn.clicked()
                wait(40)
                check(harness.lastSavedWindowRule !== null, "Save button did not emit saveRuleRequested")
                check(harness.lastSavedWindowRule.matches.length === 1
                    && harness.lastSavedWindowRule.matches[0]["app-id"] === "^firefox$",
                    "saved rule 0 lost app-id: " + JSON.stringify(harness.lastSavedWindowRule.matches))
                check(harness.lastSavedWindowRule.excludes.length === 1
                    && harness.lastSavedWindowRule.excludes[0]["title"] === "^Picture-in-Picture$",
                    "saved rule 0 lost exclude: " + JSON.stringify(harness.lastSavedWindowRule.excludes))
                check(harness.lastSavedWindowRule.extra_lines.length === 1
                    && harness.lastSavedWindowRule.extra_lines[0] === "min-width 640",
                    "saved rule 0 lost extra_lines: " + JSON.stringify(harness.lastSavedWindowRule.extra_lines))

                // 3. Click Edit on multi-clause rule 1 (matches[0]=title, matches[1]=app-id)
                editBtns[1].clicked()
                wait(50)
                const preservedLabel = findChild(wr, "wrPreservedClausesLabel")
                check(appIdField.text === "virt-manager",
                    "multi-clause rule 1 did not surface app-id 'virt-manager' in Match App ID field: got '" + appIdField.text + "'")
                check(headerTitle.text.indexOf("virt-manager") >= 0,
                    "multi-clause rule 1 header missing app name: got '" + headerTitle.text + "'")
                check(preservedLabel && preservedLabel.visible && preservedLabel.text.indexOf("title=Virtual Machine Manager") >= 0,
                    "preserved extra match clause not shown clearly: got '" + (preservedLabel ? preservedLabel.text : "null") + "'")

                // Save rule 1 and verify BOTH clauses keep their original order [title, app-id] + extra_lines
                harness.lastSavedWindowRule = null
                saveBtn.clicked()
                wait(40)
                check(harness.lastSavedWindowRule !== null, "Save button failed on multi-clause rule 1")
                check(harness.lastSavedWindowRule.matches.length === 2
                    && harness.lastSavedWindowRule.matches[0]["title"] === "Virtual Machine Manager"
                    && harness.lastSavedWindowRule.matches[1]["app-id"] === "virt-manager",
                    "multi-clause save corrupted order or dropped clause: " + JSON.stringify(harness.lastSavedWindowRule.matches))
                check(harness.lastSavedWindowRule.extra_lines.length === 1
                    && harness.lastSavedWindowRule.extra_lines[0] === "scroll-factor 0.5",
                    "multi-clause save lost extra_lines: " + JSON.stringify(harness.lastSavedWindowRule.extra_lines))

                // 4. Verify NiriLayerRulesEditor editing from real Repeater modelData preserves extra matches/excludes/lines
                const lrEditBtn = findChild(lr, "")
                // Trigger openEdit via the Repeater card's actual edit button
                const lrButtons = []
                function findLayerEditBtns(obj) {
                    if (!obj) return
                    if (obj.contentItem && obj.contentItem.text === "edit")
                        lrButtons.push(obj)
                    const kids = obj.children || []
                    for (let i = 0; i < kids.length; ++i)
                        findLayerEditBtns(kids[i])
                }
                findLayerEditBtns(lr)
                check(lrButtons.length === 1, "expected 1 layer rule edit button, got " + lrButtons.length)
                lrButtons[0].clicked()
                wait(50)
                const lrNsField = findChild(lr, "lrNamespaceField")
                check(lrNsField && lrNsField.text === "^quickshell:wallpaper$",
                    "layer rule edit lost namespace: got '" + (lrNsField ? lrNsField.text : "null") + "'")
                check(lr.preservedExtraMatches.length === 1 && lr.preservedExtraMatches[0]["namespace"] === "^awww-daemon$",
                    "layer rule edit lost extra match: " + JSON.stringify(lr.preservedExtraMatches))
                check(lr.preservedExcludes.length === 1 && lr.preservedExcludes[0]["namespace"] === "^debug-layer$",
                    "layer rule edit lost excludes: " + JSON.stringify(lr.preservedExcludes))
                check(lr.editExtraLines.length === 1 && lr.editExtraLines[0] === "baba-is-float true",
                    "layer rule edit lost extra_lines: " + JSON.stringify(lr.editExtraLines))

                lr.submitRule()
                wait(40)
                check(harness.lastSavedLayerRule !== null
                    && harness.lastSavedLayerRule.matches.length === 2
                    && harness.lastSavedLayerRule.excludes.length === 1
                    && harness.lastSavedLayerRule.extra_lines.length === 1,
                    "saved layer rule lost clauses: " + JSON.stringify(harness.lastSavedLayerRule))
                // Layer rule save failure must keep editor open and display error instead of wiping draft
                check(lr.editorOpen === true, "layer rule editor must stay open until save confirmation")
                lr.notifySaveFailed("Invalid KDL regex")
                wait(30)
                const lrErrTxt = findChild(lr, "lrValidationErrorText")
                check(lr.editorOpen === true && lrErrTxt && lrErrTxt.visible && lrErrTxt.text.indexOf("Invalid KDL regex") >= 0,
                    "layer rule save failure did not stay open with error message")
                lr.notifySaveSucceeded()
                wait(20)
                check(lr.editorOpen === false, "layer rule editor did not close on notifySaveSucceeded")

                // 5. Verify ruleBehaviorSummary shows 'Auto width' for default_column_width_mode=auto
                const autoSummary = wr.ruleBehaviorSummary({
                    props: { default_column_width_mode: "auto", clip_to_geometry: "true" },
                    extra_lines: []
                })
                check(autoSummary.indexOf("Auto width") >= 0 && autoSummary.indexOf("Clip geometry") >= 0,
                    "ruleBehaviorSummary missed Auto width / Clip geometry: got '" + autoSummary + "'")

                // 6. Verify disabled primary buttons do NOT keep dark colOnPrimary on transparent disabled background
                const wsBtn = findChild(ws, "wsSaveButton")
                const envBtn = findChild(envEd, "envSaveButton")
                check(wsBtn && !wsBtn.enabled && envBtn && !envBtn.enabled, "ws/env buttons expected disabled when empty")
                const wsLabelColor = wsBtn.contentItem.children[0].children[1].color
                const envLabelColor = envBtn.contentItem.children[0].children[1].color
                check(String(wsLabelColor) !== String(Appearance.colors.colOnPrimary),
                    "disabled wsSaveButton kept illegible colOnPrimary foreground: " + wsLabelColor)
                check(String(envLabelColor) !== String(Appearance.colors.colOnPrimary),
                    "disabled envSaveButton kept illegible colOnPrimary foreground: " + envLabelColor)

                // 7. Verify NiriConfig custom XKB layout validation rejects invalid tokens & __custom__
                check(niriCfg.isValidXkbLayoutSpec("us,vn") === true, "valid XKB 'us,vn' rejected")
                check(niriCfg.isValidXkbLayoutSpec("de(nodeadkeys),us") === true, "valid XKB variant rejected")
                check(niriCfg.isValidXkbLayoutSpec("__custom__") === false, "sentinel '__custom__' accepted")
                check(niriCfg.isValidXkbLayoutSpec("bad;semi") === false, "semicolon XKB accepted")
                check(niriCfg.isValidXkbLayoutSpec('bad"quote') === false, "quote XKB accepted")

                // 8. Verify NiriWorkspacesEditor retains draft & displays error on save failure
                const wsField = findChild(ws, "wsNameField")
                check(wsField !== null, "missing wsNameField")
                ws.draftName = "work"
                ws.syncFields()
                wait(20)
                ws.submitDraft()
                wait(20)
                check(ws._pendingSave === true && ws.draftName === "work",
                    "workspace submitDraft must keep draft until save confirmation")
                ws.notifySaveFailed("Duplicate workspace")
                wait(20)
                const wsErrTxt = findChild(ws, "wsSaveErrorText")
                check(ws._pendingSave === false && ws.draftName === "work" && wsErrTxt && wsErrTxt.visible
                    && wsErrTxt.text.indexOf("Duplicate workspace") >= 0,
                    "workspace save failure did not retain draft or show inline error")
                ws.notifySaveSucceeded()
                wait(20)
                check(ws.draftName === "" && ws.saveError === "",
                    "workspace notifySaveSucceeded did not clear draft/error")

                // 9. Verify NiriEnvVarsEditor retains draft on save failure & shows invalid key error
                const envKeyField = findChild(envEd, "envKeyField")
                const envValField = findChild(envEd, "envValField")
                check(envKeyField !== null && envValField !== null, "missing envKeyField/envValField")
                envEd.draftKey = "123BAD"
                envEd.syncFields()
                wait(20)
                const envErrTxt = findChild(envEd, "envSaveErrorText")
                check(envErrTxt && envErrTxt.visible && envEd.draftValidationError.length > 0,
                    "invalid env key did not display inline validation error")
                envEd.draftKey = "MY_CUSTOM_VAR"
                envEd.draftValue = "hello"
                envEd.syncFields()
                wait(20)
                envEd.submitDraft()
                wait(20)
                check(envEd._pendingSave === true && envEd.draftKey === "MY_CUSTOM_VAR",
                    "env submitDraft must retain draft until save confirmation")
                envEd.notifySaveFailed("Validation failed")
                wait(20)
                check(envEd._pendingSave === false && envEd.draftKey === "MY_CUSTOM_VAR" && envEd.draftValue === "hello"
                    && envErrTxt && envErrTxt.visible && envErrTxt.text.indexOf("Validation failed") >= 0,
                    "env save failure did not retain draft or show inline error")
                envEd.notifySaveSucceeded()
                wait(20)
                check(envEd.draftKey === "" && envEd.draftValue === "" && envEd.saveError === "",
                    "env notifySaveSucceeded did not clear draft/error")

                // 10. Verify NiriConfig ANSI stripping, JSON error extraction & cross-tab global error banner
                check(niriCfg.stripAnsi("\x1b[32mINFO\x1b[0m valid") === "INFO valid",
                    "stripAnsi failed to strip ANSI escapes")
                check(niriCfg.extractErrorMessage('{"error":"Bad XKB"}', "", "fallback") === "Bad XKB",
                    "extractErrorMessage failed to parse JSON error payload")
                niriCfg.lastActionError = "\x1b[31mTest failure\x1b[0m"
                wait(20)
                const errBanner = findChild(niriCfg, "niriGlobalActionErrorBanner")
                const errBannerTxt = findChild(niriCfg, "niriGlobalActionErrorText")
                check(errBanner && errBanner.visible && errBannerTxt && errBannerTxt.text === "Test failure",
                    "cross-tab global action error banner did not surface cleaned error text")
                niriCfg.lastActionError = ""
                wait(20)
                check(!errBanner.visible, "global action error banner did not hide after clearing error")

                // 11. Verify Window Rules saveError clears on field edit & Env preset resets stale state
                editBtns[0].clicked()
                wait(30)
                wr.notifySaveFailed("Simulated backend error")
                wait(20)
                check(wr.saveError === "Simulated backend error", "window rule saveError not set")
                appIdField.text = "^firefox-nightly$"
                wait(20)
                check(wr.saveError === "", "editing wrMatchAppIdField did not clear stale saveError")
                wr.notifySaveSucceeded()
                wait(20)

                envEd.beginEdit({ key: "OLD_DISABLED", value: "1", enabled: false, file: "40-environment.kdl" })
                envEd.notifySaveFailed("Old env error")
                wait(20)
                check(envEd.editEnabled === false && envEd.saveError === "Old env error", "env setup failed")
                const presetBtns = []
                function findEnvPresets(obj) {
                    if (!obj) return
                    if (obj.contentItem && obj.contentItem.text && String(obj.contentItem.text).indexOf("QT_QPA_PLATFORM") >= 0)
                        presetBtns.push(obj)
                    const kids = obj.children || []
                    for (let i = 0; i < kids.length; ++i)
                        findEnvPresets(kids[i])
                }
                findEnvPresets(envEd)
                check(presetBtns.length >= 1, "could not find QT_QPA_PLATFORM preset chip")
                presetBtns[0].clicked()
                wait(20)
                check(envEd.draftKey === "QT_QPA_PLATFORM" && envEd.editEnabled === true && envEd.saveError === "",
                    "clicking env preset chip retained stale editEnabled=" + envEd.editEnabled + " or saveError=" + envEd.saveError)

                // 12. Verify primaryMonitorOptions preserves disconnected saved monitor
                Config.setNestedValue("display.primaryMonitor", "HDMI-A-9")
                wait(20)
                const pmOpts = niriCfg.primaryMonitorOptions
                const hasDisconnected = pmOpts.some(o => o && o.value === "HDMI-A-9")
                check(hasDisconnected, "primaryMonitorOptions dropped disconnected saved monitor HDMI-A-9: " + JSON.stringify(pmOpts))
                Config.setNestedValue("display.primaryMonitor", "")
                wait(20)

                console.info("NIRI_WINDOW_RULES_EDITOR_RUNTIME_PASS checks=" + harness.checks)
                Qt.quit()
            } catch (e) {
                console.error("NIRI_WINDOW_RULES_EDITOR_RUNTIME_FAIL", e.message, e.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: tc.run()
    }
}
'''


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-niri-wr-test-") as tmp:
        root_tmp = Path(tmp)
        shell = root_tmp / "shell"
        shell.mkdir()
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (shell / entry).symlink_to(ROOT / entry)
        (shell / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        cfg_dir = root_tmp / "config" / "alis"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg["bar"]["weather"]["enable"] = False
        (cfg_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        with private_wayland(root_tmp, need_niri=False) as env:
            if env is None:
                print("FAIL: private_wayland unavailable", file=sys.stderr)
                return 1
            env["XDG_CONFIG_HOME"] = str(root_tmp / "config")
            res = run_qs(shell, env, timeout=30)
            out = res.stdout

        forbidden = (
            "NIRI_WINDOW_RULES_EDITOR_RUNTIME_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Failed to load",
        )
        bad = [l for l in out.splitlines() if any(tok in l for tok in forbidden)]
        if res.returncode != 0 or "NIRI_WINDOW_RULES_EDITOR_RUNTIME_PASS" not in out or bad:
            print(out, file=sys.stderr)
            if bad:
                print("FORBIDDEN DIAGNOSTICS:", *bad, sep="\n", file=sys.stderr)
            return 1

        for l in out.splitlines():
            if "NIRI_WINDOW_RULES_EDITOR_RUNTIME_PASS" in l:
                print(l.strip())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
