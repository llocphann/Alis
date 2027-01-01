#!/usr/bin/env python3
"""100% Silent / Zero-Focus verification for Left Sidebar Translator & Tools:
1. TranslatorLanguages.js parity with native translate.rs catalog + search/filtering.
2. tools-run.sh fastfetch config resolution, terminal launcher argv & Arch fallbacks.
3. Offscreen Quickshell runtime check for Translator, History, Language Picker,
   ToolsView and SidebarLeftContent at 320px, 440px and 720px widths.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import native_test_session  # noqa: E402


def parse_rust_language_codes() -> list[str]:
    proc = subprocess.run(
        [str(ROOT / "scripts/native-dispatch"), "translate", "--list-languages"],
        capture_output=True,
        text=True,
        timeout=15,
    )
    if proc.returncode != 0:
        raise AssertionError(f"native-dispatch translate --list-languages failed: {proc.stderr}")
    codes = [line.strip() for line in proc.stdout.splitlines() if line.strip()]
    if not codes:
        raise AssertionError("native-dispatch translate --list-languages returned empty catalog")
    return codes


def test_translator_languages_catalog_js() -> None:
    rust_codes = parse_rust_language_codes()
    if len(rust_codes) != 110:
        raise AssertionError(f"Expected 110 language codes in translate.rs, got {len(rust_codes)}")

    raw_js = (ROOT / "modules/sidebarLeft/translator/TranslatorLanguages.js").read_text(encoding="utf-8")
    js_body = re.sub(r"^\s*\.pragma\s+library\s*;?\s*$", "", raw_js, flags=re.M)

    script = f"""
const assert = require("node:assert/strict");
const Lang = (function() {{
{js_body}
return {{
    LANGUAGES,
    DEFAULT_QUICK_CODES,
    normalizeCode,
    entryFor,
    labelFor,
    nativeLabelFor,
    shortBadgeFor,
    normalizeSearch,
    filterLanguages
}};
}})();

const rustCodes = {json.dumps(rust_codes)};
const catalogCodes = Lang.LANGUAGES.map(e => e.code);
const uniqueCatalog = new Set(catalogCodes);
assert.equal(uniqueCatalog.size, Lang.LANGUAGES.length, "Duplicate language codes in TranslatorLanguages.js");

for (const code of rustCodes) {{
    assert.ok(uniqueCatalog.has(code), "Missing translate.rs code in TranslatorLanguages.js: " + code);
    const entry = Lang.entryFor(code);
    assert.ok(entry && entry.name && entry.name.trim().length > 0, "Empty English name for " + code);
    assert.ok(entry && entry.nativeName && entry.nativeName.trim().length > 0, "Empty nativeName for " + code);
}}

assert.equal(Lang.labelFor("auto"), "Auto-detect");
assert.equal(Lang.labelFor("vi"), "Vietnamese");
assert.equal(Lang.labelFor("en"), "English");
assert.equal(Lang.normalizeCode("zh_tw"), "zh-TW");
assert.equal(Lang.normalizeCode("ZH-cn"), "zh-CN");
assert.equal(Lang.shortBadgeFor("auto"), "AUTO");

const vietMatches = Lang.filterLanguages(rustCodes, "viet", true);
assert.ok(vietMatches.some(e => e.code === "vi"), "Query 'viet' must match 'vi'");

const asciiFoldMatches = Lang.filterLanguages(rustCodes, "tieng viet", true);
assert.ok(asciiFoldMatches.some(e => e.code === "vi"), "Diacritic-folded 'tieng viet' must match 'vi'");

const nativeMatches = Lang.filterLanguages(rustCodes, "日本語", false);
assert.ok(nativeMatches.some(e => e.code === "ja"), "Native script '日本語' must match 'ja'");

const twMatches = Lang.filterLanguages(rustCodes, "zh-tw", false);
assert.ok(twMatches.some(e => e.code === "zh-TW"), "Lowercase 'zh-tw' must match 'zh-TW'");

const noAuto = Lang.filterLanguages(rustCodes, "", false);
assert.ok(!noAuto.some(e => e.code === "auto"), "includeAuto=false must omit auto-detect");

const withAuto = Lang.filterLanguages(rustCodes, "", true);
assert.equal(withAuto[0].code, "auto", "includeAuto=true must keep auto-detect first");

console.log("TRANSLATOR_JS_PASS", rustCodes.length);
"""
    res = subprocess.run(["node"], input=script, capture_output=True, text=True, timeout=20)
    if res.returncode != 0:
        raise AssertionError(f"TranslatorLanguages.js Node test failed:\n{res.stdout}\n{res.stderr}")
    print("PASS [TranslatorLanguagesJS]:", res.stdout.strip())


def _make_executable(path: Path, body: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


def _build_base_fixture_path(bin_dir: Path) -> None:
    bin_dir.mkdir(parents=True, exist_ok=True)
    for util in (
        "bash", "sh", "dirname", "basename", "realpath", "readlink", "env",
        "sed", "grep", "awk", "head", "tail", "tr", "wc", "cut", "sort", "cat",
        "mkdir", "rm", "uname", "which", "python3", "find", "du",
    ):
        real = shutil.which(util)
        if real:
            target = bin_dir / util
            if not target.exists():
                target.symlink_to(real)


def _run_tools_plan(home: Path, path_dir: Path, extra_env: dict[str, str], args: list[str]) -> dict[str, str]:
    env = {
        "HOME": str(home),
        "XDG_CONFIG_HOME": str(home / ".config"),
        "PATH": str(path_dir),
        "LC_ALL": "C.UTF-8",
    }
    env.update(extra_env)
    proc = subprocess.run(
        ["bash", str(ROOT / "scripts/tools-run.sh"), *args],
        env=env,
        capture_output=True,
        text=True,
        timeout=15,
    )
    if proc.returncode != 0:
        raise AssertionError(f"tools-run.sh {args} failed ({proc.returncode}):\n{proc.stdout}\n{proc.stderr}")
    parsed: dict[str, str] = {}
    for line in proc.stdout.splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            parsed[k.strip()] = v.strip()
    return parsed


def test_tools_run_script_fixtures() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-tools-fixture-") as tmp:
        root_tmp = Path(tmp)

        # Case 1: fastfetch resolution precedence & host-like paru fallback (no paccache/yay/arch-update)
        h1 = root_tmp / "home1"
        b1 = root_tmp / "bin1"
        _build_base_fixture_path(b1)
        _make_executable(b1 / "kitty", "exit 0")
        _make_executable(b1 / "paru", "exit 0")
        _make_executable(b1 / "pacman", "exit 0")
        _make_executable(b1 / "fastfetch", "exit 0")

        zsh_cfg = h1 / ".config/fastfetch/config/config.json"
        zsh_cfg.parent.mkdir(parents=True, exist_ok=True)
        zsh_cfg.write_text('{"modules":["title"]}\n', encoding="utf-8")
        (h1 / ".zshrc").write_text("alias fastfetch='fastfetch -c ~/.config/fastfetch/config/config.json'\n", encoding="utf-8")

        default_cfg = h1 / ".config/fastfetch/config.jsonc"
        default_cfg.write_text('{"modules":["os"]}\n', encoding="utf-8")

        res_env = _run_tools_plan(h1, b1, {"FASTFETCH_CONFIG": str(default_cfg)}, ["--plan", "system-info", "kitty", "kitty -e arch-update"])
        assert res_env["FASTFETCH_CONFIG"] == str(default_cfg), f"Expected FASTFETCH_CONFIG override, got {res_env}"

        res_zsh = _run_tools_plan(h1, b1, {}, ["--plan", "system-info", "kitty", "kitty -e arch-update"])
        assert res_zsh["FASTFETCH_CONFIG"] == str(zsh_cfg), f"Expected .zshrc fastfetch config {zsh_cfg}, got {res_zsh}"

        res_clean = _run_tools_plan(h1, b1, {}, ["--plan", "clean-packages", "kitty", "kitty -e arch-update"])
        assert res_clean["CLEAN_TOOL"] == "paru", f"Expected CLEAN_TOOL=paru when paccache absent, got {res_clean}"

        res_upd = _run_tools_plan(h1, b1, {}, ["--plan", "check-updates", "kitty", "kitty -e arch-update"])
        assert res_upd["UPDATE_TOOL"] == "paru", f"Expected UPDATE_TOOL=paru when arch-update absent, got {res_upd}"

        # Case 2: fish greeting fallback when no .zshrc alias
        h2 = root_tmp / "home2"
        fish_cfg = h2 / ".config/fastfetch/custom.jsonc"
        fish_cfg.parent.mkdir(parents=True, exist_ok=True)
        fish_cfg.write_text("{}\n", encoding="utf-8")
        fish_fn = h2 / ".config/fish/functions/fish_greeting.fish"
        fish_fn.parent.mkdir(parents=True, exist_ok=True)
        fish_fn.write_text("fastfetch --config ~/.config/fastfetch/custom.jsonc\n", encoding="utf-8")
        res_fish = _run_tools_plan(h2, b1, {}, ["--plan", "system-info", "kitty", ""])
        assert res_fish["FASTFETCH_CONFIG"] == str(fish_cfg), f"Expected fish fastfetch config {fish_cfg}, got {res_fish}"

        # Case 3: default config.jsonc when no shell alias exists
        h3 = root_tmp / "home3"
        def3 = h3 / ".config/fastfetch/config.jsonc"
        def3.parent.mkdir(parents=True, exist_ok=True)
        def3.write_text("{}\n", encoding="utf-8")
        res_def = _run_tools_plan(h3, b1, {}, ["--plan", "system-info", "kitty", ""])
        assert res_def["FASTFETCH_CONFIG"] == str(def3), f"Expected default fastfetch config {def3}, got {res_def}"

        # Case 4: paccache present & arch-update installed honored
        b2 = root_tmp / "bin2"
        _build_base_fixture_path(b2)
        for tool in ("kitty", "paccache", "paru", "pacman", "arch-update"):
            _make_executable(b2 / tool, "exit 0")
        paccache_plan = _run_tools_plan(h1, b2, {}, ["--plan", "clean-packages", "kitty", "kitty -e arch-update"])
        assert paccache_plan["CLEAN_TOOL"] == "paccache", f"Expected CLEAN_TOOL=paccache, got {paccache_plan}"
        custom_upd_plan = _run_tools_plan(h1, b2, {}, ["--plan", "check-updates", "kitty", "kitty -e arch-update"])
        assert custom_upd_plan["UPDATE_TOOL"] == "configured:arch-update", f"Expected configured update honored, got {custom_upd_plan}"

        # Case 5: pacman-only fallback plan + paru/fastfetch --exec invocation verification (zero sudo)
        b3 = root_tmp / "bin3"
        _build_base_fixture_path(b3)
        exec_log = root_tmp / "exec.log"
        _make_executable(b3 / "pacman", f'echo "pacman:$*" >> "{exec_log}"')
        _make_executable(b3 / "fastfetch", f'echo "fastfetch:$*" >> "{exec_log}"')
        _make_executable(b3 / "kitty", "exit 0")

        pac_clean = _run_tools_plan(h1, b3, {}, ["--plan", "clean-packages", "kitty", "kitty -e arch-update"])
        assert pac_clean["CLEAN_TOOL"] == "pacman", f"Expected CLEAN_TOOL=pacman fallback, got {pac_clean}"
        pac_upd = _run_tools_plan(h1, b3, {}, ["--plan", "check-updates", "kitty", "kitty -e arch-update"])
        assert pac_upd["UPDATE_TOOL"] == "pacman", f"Expected UPDATE_TOOL=pacman fallback, got {pac_upd}"

        _make_executable(b3 / "paru", f'echo "paru:$*" >> "{exec_log}"')
        empty_cache = root_tmp / "empty-pkg-cache"
        empty_cache.mkdir(parents=True, exist_ok=True)
        for exec_action in ("system-info", "clean-packages", "check-updates"):
            proc = subprocess.run(
                ["bash", str(ROOT / "scripts/tools-run.sh"), "--exec", exec_action, "kitty -e arch-update"],
                env={
                    "HOME": str(h1),
                    "XDG_CONFIG_HOME": str(h1 / ".config"),
                    "PATH": str(b3),
                    "LC_ALL": "C.UTF-8",
                    "ALIS_PACMAN_CACHE_DIR": str(empty_cache),
                },
                stdin=subprocess.DEVNULL,
                capture_output=True,
                text=True,
                timeout=10,
            )
            if proc.returncode != 0:
                raise AssertionError(f"--exec {exec_action} failed: {proc.stdout}\n{proc.stderr}")

        logged = exec_log.read_text(encoding="utf-8")
        assert f"fastfetch:-c {zsh_cfg}" in logged, f"Missing fastfetch -c in exec log: {logged}"
        assert "paru:-Sc" in logged, f"Missing paru -Sc in exec log: {logged}"
        assert "paru:-Syu" in logged, f"Missing paru -Syu in exec log: {logged}"

        # Case 6: terminal wrapper flags verification
        b4 = root_tmp / "bin4"
        _build_base_fixture_path(b4)
        term_expectations = {
            "kitty": ("-e",),
            "foot": ("--",),
            "alacritty": ("-e",),
            "ghostty": ("-e",),
            "wezterm": ("start", "--"),
            "konsole": ("-e",),
        }
        for term, flags in term_expectations.items():
            _make_executable(b4 / term, "exit 0")
            plan = _run_tools_plan(h1, b4, {}, ["--plan", "system-info", term, ""])
            argv = plan["TERMINAL_ARGV"]
            assert term in argv, f"Terminal {term} not reflected in {argv}"
            for fl in flags:
                assert fl in argv.split(), f"Expected flag '{fl}' for {term} in {argv}"

        # Case 7: stale incomplete pacman downloads detection & cleanup (lock, decline, EOF, default Yes)
        stale_cache = root_tmp / "pacman-pkg"
        d1 = stale_cache / "download-abc123"
        d1.mkdir(parents=True, exist_ok=True)
        (d1 / "partial.pkg").write_bytes(b"incomplete")
        d2 = stale_cache / "download-def456"
        d2.mkdir()
        part_file = stale_cache / "foo.pkg.tar.zst.part"
        part_file.write_bytes(b"partial")
        valid_pkg = stale_cache / "valid-1.0-1-any.pkg.tar.zst"
        valid_pkg.write_bytes(b"validpkg")
        stale_lock = root_tmp / "db.lck"

        stale_env = {
            "HOME": str(h1),
            "XDG_CONFIG_HOME": str(h1 / ".config"),
            "PATH": str(b3),
            "LC_ALL": "C.UTF-8",
            "ALIS_PACMAN_CACHE_DIR": str(stale_cache),
            "ALIS_PACMAN_DB_LOCK": str(stale_lock),
        }

        stale_plan = _run_tools_plan(h1, b3, stale_env, ["--plan", "clean-packages", "kitty", ""])
        assert stale_plan["STALE_PACMAN_DOWNLOADS"] == "3", f"Expected STALE_PACMAN_DOWNLOADS=3, got {stale_plan}"

        # 7a. Database lock active refuses cleanup even on 'y'
        stale_lock.write_text("1234\n", encoding="utf-8")
        lock_proc = subprocess.run(
            ["bash", str(ROOT / "scripts/tools-run.sh"), "--exec", "clean-packages", ""],
            env=stale_env,
            input="y\n",
            capture_output=True,
            text=True,
            timeout=10,
        )
        assert lock_proc.returncode == 0
        assert "is active; skipping cleanup" in lock_proc.stdout, f"Expected lock message, got: {lock_proc.stdout}"
        assert d1.exists() and d2.exists() and part_file.exists() and valid_pkg.exists()
        stale_lock.unlink()

        # 7b. Explicit 'n' preserves all stale entries
        no_proc = subprocess.run(
            ["bash", str(ROOT / "scripts/tools-run.sh"), "--exec", "clean-packages", ""],
            env=stale_env,
            input="n\n",
            capture_output=True,
            text=True,
            timeout=10,
        )
        assert no_proc.returncode == 0
        assert d1.exists() and d2.exists() and part_file.exists() and valid_pkg.exists()

        # 7c. Non-interactive EOF skips cleanup safely
        eof_proc = subprocess.run(
            ["bash", str(ROOT / "scripts/tools-run.sh"), "--exec", "clean-packages", ""],
            env=stale_env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=10,
        )
        assert eof_proc.returncode == 0
        assert "non-interactive input" in eof_proc.stdout, f"Expected non-interactive note, got: {eof_proc.stdout}"
        assert d1.exists() and d2.exists() and part_file.exists() and valid_pkg.exists()

        # 7d. Enter (default Yes) removes all 3 stale entries before paru -Sc while preserving valid packages
        exec_log.write_text("", encoding="utf-8")
        yes_proc = subprocess.run(
            ["bash", str(ROOT / "scripts/tools-run.sh"), "--exec", "clean-packages", ""],
            env=stale_env,
            input="\n",
            capture_output=True,
            text=True,
            timeout=10,
        )
        assert yes_proc.returncode == 0
        assert "Removed 3 incomplete download entries." in yes_proc.stdout, f"Expected removal count, got: {yes_proc.stdout}"
        assert not d1.exists() and not d2.exists() and not part_file.exists(), "All stale entries must be removed"
        assert valid_pkg.exists(), "Valid cached package must be preserved"
        assert "paru:-Sc" in exec_log.read_text(encoding="utf-8"), "paru -Sc must run after stale cleanup"
        after_plan = _run_tools_plan(h1, b3, stale_env, ["--plan", "clean-packages", "kitty", ""])
        assert after_plan["STALE_PACMAN_DOWNLOADS"] == "0", f"Expected STALE_PACMAN_DOWNLOADS=0 after clean, got {after_plan}"

    print("PASS [ToolsRunScript]: all fastfetch, package-manager fallback, stale-cache, --exec & terminal cases passed")


def test_quickshell_silent_runtime() -> None:
    qml = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.sidebarLeft

ShellRoot {
    id: root
    property int checks: 0
    property int phase: 0

    Component.onCompleted: Quickshell.watchFiles = false

    function check(cond, msg) {
        checks++
        if (!cond) throw new Error(msg)
    }

    function find(item, pred) {
        if (!item) return null
        try {
            if (pred(item)) return item
        } catch (e) {}
        const kids = item.children || []
        for (let i = 0; i < kids.length; i++) {
            const found = find(kids[i], pred)
            if (found) return found
        }
        const cKids = item.contentChildren || []
        for (let i = 0; i < cKids.length; i++) {
            const found = find(cKids[i], pred)
            if (found) return found
        }
        if (item.contentItem) {
            const c = find(item.contentItem, pred)
            if (c) return c
        }
        if (item.item) {
            const sub = find(item.item, pred)
            if (sub) return sub
        }
        return null
    }

    function findByObjectName(item, name) {
        return find(item, node => node && node.objectName === name)
    }

    function collectButtons(item, list) {
        if (!item) return
        if (item.visible && item.width > 0 && item.height > 0 && item.objectName && item.objectName.indexOf("translator") === 0) {
            list.push(item)
        }
        const kids = item.children || []
        for (let i = 0; i < kids.length; i++) collectButtons(kids[i], list)
    }

    function assertNoClippedChildren(container, label) {
        const items = []
        collectButtons(container, items)
        for (let i = 0; i < items.length; i++) {
            const it = items[i]
            check(it.width >= 0 && it.height >= 0, label + " negative geometry on " + it.objectName)
            const tl = it.mapToItem(container, 0, 0)
            const br = it.mapToItem(container, it.width, it.height)
            check(tl.x >= -1 && br.x <= container.width + 1.5,
                label + " horizontal clip on " + it.objectName + " (" + tl.x + ".." + br.x + " vs " + container.width + ")")
        }
    }

    // Legacy / malformed pre-existing persisted translator fixture
    Timer {
        id: initTimer
        property int waits: 0
        interval: 60
        running: true
        repeat: false
        onTriggered: {
            try {
                if (!Persistent.ready && waits < 35) {
                    waits++
                    initTimer.restart()
                    return
                }
                check(Persistent.ready === true, "Persistent.ready became true")
                Persistent.states.translator.historyJson = JSON.stringify([
                    { id: "legacy-1", source: "hello", target: "xin chao", from: "en", to: "vi" },
                    { source: "morning", target: "早安", from: "AUTO", to: "zh_tw", pinned: true, timestamp: 1700000000000 },
                    { badEntry: true }
                ])
                Persistent.states.translator.recentLanguages = ["en", "vi", "ja"]
                translator.sourceLanguage = "auto"
                translator.targetLanguage = "vi"
                translator._loadPersistedState()
                root.phase = 1
                translatorHost.width = 320
                sidebarHost.width = 320
                GlobalStates.sidebarLeftOpen = true
                sidebarContent.selectedTabId = "translator"
                sidebarContent.syncSelectedTabIndex()
                stepTimer.restart()
            } catch (e) {
                console.error("SILENT_TRANSLATOR_TOOLS_FAIL:", e.message, e.stack ?? "")
                Qt.quit()
            }
        }
    }

    Window {
        id: testWindow
        width: 800
        height: 820
        visible: true

        Item {
            id: translatorHost
            width: 440
            height: 760
            Translator {
                id: translator
                anchors.fill: parent
            }
        }

        Item {
            id: toolsHost
            width: 440
            height: 760
            ToolsView {
                id: toolsView
                anchors.fill: parent
            }
        }

        Item {
            id: sidebarHost
            width: 440
            height: 760
            SidebarLeftContent {
                id: sidebarContent
                anchors.fill: parent
                panelVisible: GlobalStates.sidebarLeftOpen
            }
        }
    }

    Timer {
        id: stepTimer
        interval: 90
        repeat: false
        onTriggered: {
            try {
                if (root.phase === 1) {
                    // Verify at 320px
                    root.assertNoClippedChildren(translatorHost, "320px")
                    check(translator.activeView === "main", "Initial Translator view is main")
                    check(translator.translationHistory.length === 2, "Legacy malformed history filtered cleanly to 2 valid entries, got " + translator.translationHistory.length)
                    check(translator.translationHistory[0].from === "en" && translator.translationHistory[0].to === "vi", "Legacy entry preserves source/target codes")
                    check(translator.translationHistory[1].from === "auto" && translator.translationHistory[1].to === "zh-TW" && translator.translationHistory[1].id.length > 0,
                        "Legacy entry normalizes AUTO/zh_tw codes and synthesizes unique id")

                    const outArea = root.findByObjectName(translator, "translatorOutputTextArea")
                    const inArea = root.findByObjectName(translator, "translatorInputTextArea")
                    check(Boolean(outArea) && Boolean(inArea), "Input and Output StyledTextArea objects located")
                    check(outArea.leftPadding >= 12 && outArea.rightPadding >= 12,
                        "Output left/rightPadding >= 12 (got " + outArea.leftPadding + ", " + outArea.rightPadding + ")")
                    check(outArea.leftPadding === inArea.leftPadding && outArea.rightPadding === inArea.rightPadding,
                        "Output horizontal padding matches Input padding")
                    translator.translatedText = "xin chào"
                    check(outArea.text === "xin chào", "Output area reflects translatedText")

                    const srcBtn = root.findByObjectName(translator, "translatorSourceLanguageButton")
                    const tgtBtn = root.findByObjectName(translator, "translatorTargetLanguageButton")
                    check(Boolean(srcBtn) && Boolean(tgtBtn), "Language buttons located")
                    check(srcBtn.displayText === "Auto-detect", "Source label shows full name Auto-detect, got " + srcBtn.displayText)
                    check(tgtBtn.displayText === "Vietnamese", "Target label shows full name Vietnamese, got " + tgtBtn.displayText)

                    // Open in-tab language picker
                    tgtBtn.clicked()
                    root.phase = 2
                    stepTimer.restart()
                } else if (root.phase === 2) {
                    const picker = root.findByObjectName(translator, "translatorLanguagePicker")
                    const searchInput = root.findByObjectName(translator, "translatorLanguageSearchInput")
                    const listView = root.findByObjectName(translator, "translatorLanguageListView")
                    check(translator.activeView === "language" && translator.showLanguageSelector === true,
                        "Target button switches full tab to language view")
                    check(Boolean(picker) && picker.visible === true, "Language picker visible inline inside tab")
                    check(Boolean(searchInput) && Boolean(listView), "Language search input and ListView present")
                    root.assertNoClippedChildren(translatorHost, "picker-320px")

                    searchInput.text = "日本語"
                    check(listView.count >= 1, "Search '日本語' returns Japanese match (count=" + listView.count + ")")

                    // Escape first clears search without leaving picker
                    check(translator.handleEscape() === true, "Escape handled when search non-empty")
                    check(searchInput.text === "" && translator.activeView === "language",
                        "First Escape clears language search before closing picker")

                    // Next Escape closes picker back to main without closing sidebar via SidebarLeftContent
                    const sidebarTr = root.find(sidebarContent, n => n && n.activeView !== undefined && typeof n.showLanguageSelectorDialog === "function")
                    check(Boolean(sidebarTr), "SidebarLeftContent embedded Translator located")
                    sidebarTr.showLanguageSelectorDialog(true)
                    check(sidebarTr.activeView === "language", "Embedded Translator entered language view")
                    check(sidebarContent.handleEscape() === true, "SidebarLeftContent.handleEscape delegates to embedded Translator")
                    check(sidebarTr.activeView === "main" && GlobalStates.sidebarLeftOpen === true,
                        "Sidebar Escape returns embedded Translator to main while keeping Left Sidebar open")
                    check(translator.handleEscape() === true && translator.activeView === "main",
                        "Standalone Translator Escape returns to main")

                    // Re-open picker at 440px and test opposite-language auto-swap (both directions)
                    translatorHost.width = 440
                    sidebarHost.width = 440
                    translator.sourceLanguage = "en"
                    translator.targetLanguage = "vi"
                    translator.applyLanguageSelection(true, "en")
                    check(translator.sourceLanguage === "vi" && translator.targetLanguage === "en",
                        "Selecting sourceLanguage for target auto-swaps pair (" + translator.sourceLanguage + " -> " + translator.targetLanguage + ")")
                    translator.applyLanguageSelection(false, "en")
                    check(translator.sourceLanguage === "en" && translator.targetLanguage === "vi",
                        "Selecting targetLanguage for source auto-swaps pair (" + translator.sourceLanguage + " -> " + translator.targetLanguage + ")")

                    // History view QOL checks
                    translator.sourceLanguage = "en"
                    translator.targetLanguage = "vi"
                    translator._recordHistory("good morning", "chào buổi sáng", "en")
                    const histBtn = root.findByObjectName(translator, "translatorHistoryButton")
                    check(Boolean(histBtn), "History button located")
                    histBtn.clicked()
                    root.phase = 3
                    stepTimer.restart()
                } else if (root.phase === 3) {
                    const histView = root.findByObjectName(translator, "translatorHistoryView")
                    const histList = root.findByObjectName(translator, "translatorHistoryListView")
                    const pinBtn = root.findByObjectName(translator, "translatorHistoryPinButton")
                    const delBtn = root.findByObjectName(translator, "translatorHistoryDeleteButton")
                    const clearBtn = root.findByObjectName(translator, "translatorHistoryClearButton")
                    const filterInput = root.findByObjectName(translator, "translatorHistoryFilterInput")
                    check(translator.activeView === "history" && Boolean(histView) && histView.visible === true,
                        "History view opened inline in full tab")
                    check(histList.count === 3, "History list shows 3 entries (got " + histList.count + ")")
                    root.assertNoClippedChildren(translatorHost, "history-440px")

                    filterInput.text = "chào buổi sáng"
                    check(histList.count === 1, "History search filter narrows to matching translation")
                    filterInput.text = ""
                    check(histList.count === 3, "Clearing history filter restores all 3 entries")

                    const targetEntry = translator.translationHistory.find(e => e.source === "good morning")
                    check(Boolean(targetEntry) && targetEntry.pinned === false, "New entry starts unpinned")
                    translator.togglePinHistoryEntry(targetEntry.id)
                    check(translator.translationHistory.find(e => e.id === targetEntry.id).pinned === true, "Pin toggles entry pinned state")

                    // Delete one entry
                    translator.deleteHistoryEntry(translator.translationHistory[2].id)
                    check(translator.translationHistory.length === 2, "Delete removed 1 entry cleanly")

                    // 2-step Clear all + Undo banner
                    clearBtn.clicked()
                    clearBtn.clicked()
                    check(translator.translationHistory.length === 0, "Second Clear all click cleared history")
                    const undoBanner = root.findByObjectName(translator, "translatorHistoryUndoBanner")
                    const undoBtn = root.findByObjectName(translator, "translatorHistoryUndoButton")
                    check(Boolean(undoBanner) && undoBanner.visible === true && Boolean(undoBtn), "Undo banner shown after Clear all")
                    undoBtn.clicked()
                    check(translator.translationHistory.length === 2, "Undo restored cleared entries (" + translator.translationHistory.length + ")")

                    // Escape from history returns to main
                    check(translator.handleEscape() === true && translator.activeView === "main",
                        "Escape closes History back to main view")

                    // Test 720px responsive sizing
                    translatorHost.width = 720
                    sidebarHost.width = 720
                    root.phase = 4
                    stepTimer.restart()
                } else if (root.phase === 4) {
                    root.assertNoClippedChildren(translatorHost, "720px")

                    // ToolsView interactive checks
                    const switchNames = [
                        "toolsIdleInhibitorToggle",
                        "toolsDndToggle",
                        "toolsGameModeToggle",
                        "toolsNiriDebugTintToggle",
                        "toolsNiriShowDamageToggle",
                        "toolsNiriOpaqueRegionsToggle"
                    ]
                    for (let i = 0; i < switchNames.length; i++) {
                        const sw = root.findByObjectName(toolsView, switchNames[i])
                        check(Boolean(sw), "ToolsView switch present: " + switchNames[i])
                        check(sw.autoToggle === false, switchNames[i] + " keeps autoToggle: false")
                    }

                    const dndSw = root.findByObjectName(toolsView, "toolsDndToggle")
                    const initialDnd = Notifications.silent
                    check(dndSw.checked === initialDnd, "DND switch matches Notifications.silent initially")
                    dndSw.clicked()
                    check(Notifications.silent !== initialDnd && dndSw.checked === Notifications.silent,
                        "DND ConfigSwitch clicked toggles Notifications.silent cleanly")
                    dndSw.clicked()
                    check(Notifications.silent === initialDnd && dndSw.checked === initialDnd,
                        "Second DND click restores Notifications.silent cleanly")

                    const sysBtn = root.findByObjectName(toolsView, "toolsSystemInfoButton")
                    const cleanBtn = root.findByObjectName(toolsView, "toolsCleanPackagesButton")
                    const updBtn = root.findByObjectName(toolsView, "toolsCheckUpdatesButton")
                    check(Boolean(sysBtn) && Boolean(cleanBtn) && Boolean(updBtn), "System Tools buttons located")
                    sysBtn.clicked()
                    cleanBtn.clicked()
                    updBtn.clicked()

                    check(typeof toolsView.runAfterSidebarClose === "function", "runAfterSidebarClose helper present")
                    check(typeof toolsView.launchSystemTool === "function", "launchSystemTool helper present")

                    console.info("SILENT_TRANSLATOR_TOOLS_PASS", root.checks)
                    Qt.quit()
                }
            } catch (e) {
                console.error("SILENT_TRANSLATOR_TOOLS_FAIL:", e.message, e.stack ?? "")
                Qt.quit()
            }
        }
    }
}
"""
    with tempfile.TemporaryDirectory(prefix="alis-translator-tools-rt-") as tmp:
        folder = Path(tmp)
        for name in (
            "modules",
            "services",
            "GlobalStates.qml",
            "qmldir",
            "assets",
            "scripts",
            "defaults",
            "translations",
        ):
            (folder / name).symlink_to(ROOT / name)

        # Fake external commands so ToolsView execDetached calls cannot open windows on host
        mock_bin = folder / "mock-bin"
        _build_base_fixture_path(mock_bin)
        for dummy in ("kitty", "foot", "paru", "pacman", "fastfetch", "grim", "slurp", "wl-copy", "cliphist"):
            _make_executable(mock_bin / dummy, "exit 0")

        cfg_dir = folder / "config/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["abyss"]["companion"]["enabled"] = False
        cfg.setdefault("sidebar", {}).setdefault("translator", {})["enable"] = True
        cfg.setdefault("sidebar", {}).setdefault("tools", {})["enable"] = True
        cfg.setdefault("language", {}).setdefault("translator", {})["sourceLanguage"] = "auto"
        cfg["language"]["translator"]["targetLanguage"] = "vi"
        (cfg_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        (folder / "shell.qml").write_text(qml, encoding="utf-8")

        if not shutil.which("qs"):
            print("SKIP: qs binary unavailable for SilentQuickshellTranslatorAndTools")
            return
        with native_test_session.private_wayland(folder, isolate_xdg=True) as env:
            if env is None:
                print("SKIP: private Wayland unavailable for SilentQuickshellTranslatorAndTools")
                return
            env = dict(env)
            env.pop("QS_CONFIG_NAME", None)
            env.pop("QS_CONFIG_PATH", None)
            env["PATH"] = f"{mock_bin}{os.pathsep}{env.get('PATH', '')}"
            res = native_test_session.run_qs(folder, env, timeout=30)
        out = res.stdout or ""
        if (
            res.returncode != 0
            or "SILENT_TRANSLATOR_TOOLS_PASS" not in out
            or "SILENT_TRANSLATOR_TOOLS_FAIL" in out
        ):
            raise AssertionError(f"Offscreen Quickshell runtime test failed ({res.returncode}):\n{out}")
        for bad in ("TypeError:", "ReferenceError:", "Binding loop", "Unable to assign"):
            if bad in out:
                raise AssertionError(f"QML runtime error ({bad}) detected:\n{out}")
        pass_line = [ln for ln in out.splitlines() if "SILENT_TRANSLATOR_TOOLS_PASS" in ln][-1]
        print("PASS [SilentQuickshellTranslatorAndTools]:", pass_line.strip())


def test_settings_window_footer_contract() -> None:
    src = (ROOT / "settings.qml").read_text(encoding="utf-8")
    for forbidden in (
        "configFileBtn",
        "Open the shell config file",
        "configFileBtnLabel",
    ):
        assert forbidden not in src, f"settings.qml Window sidebar must omit {forbidden}"

    m = re.search(r"id:\s*navBottomActions\b(.*?)Timer\s*\{\s*id:\s*settingsRestartTimer", src, re.S)
    assert m, "Could not locate navBottomActions footer block in settings.qml"
    footer_block = m.group(1)
    assert 'objectName: "windowOverlayModeButton"' in footer_block, "navBottomActions must keep windowOverlayModeButton"
    assert "GridLayout" not in footer_block, "navBottomActions should place Overlay button directly without 2-column GridLayout"
    print("PASS [SettingsWindowFooterContract]")


if __name__ == "__main__":
    test_translator_languages_catalog_js()
    test_tools_run_script_fixtures()
    test_settings_window_footer_contract()
    test_quickshell_silent_runtime()
    print("ALL_SIDEBAR_LEFT_TRANSLATOR_TOOLS_PASS")
