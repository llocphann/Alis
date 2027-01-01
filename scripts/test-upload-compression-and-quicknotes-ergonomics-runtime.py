#!/usr/bin/env python3
"""Regression + real-QML visual verification for:
1. Recording Upload compression (renamed from Discord compression, custom filename
   format defaulting to `{name}.compressed`, skip-when-under-target always enforced).
2. QuickNotes forgiving Markdown ergonomics (Enter line breaks, standalone
   checkboxes, multi-hash headings, dash dividers, blockquotes, HTML alignment
   boundaries, tables, fenced/inline code safety, source byte invariance).
"""
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs

OUT_DIR = Path(os.environ.get("ALIS_UPLOAD_QN_OUT", "/tmp/alis-upload-quicknotes-verify"))


def load_compressor_module():
    spec = importlib.util.spec_from_file_location(
        "compress_discord",
        ROOT / "scripts" / "videos" / "compress-discord.py",
    )
    mod = importlib.util.module_from_spec(spec)
    sys.modules["compress_discord"] = mod
    spec.loader.exec_module(mod)
    return mod


def test_upload_compression_python_and_contracts() -> int:
    checks = 0

    def check(cond: bool, msg: str) -> None:
        nonlocal checks
        checks += 1
        if not cond:
            raise AssertionError(msg)

    cd = load_compressor_module()
    fixed_now = datetime(2026, 12, 30, 14, 25, 36)

    with tempfile.TemporaryDirectory(prefix="alis-upload-compress-test-") as tmp:
        base = Path(tmp)
        src = base / "recording_2026-12-30_14.00.00.mp4"
        src.write_bytes(b"placeholder")

        # Default suffix must be .compressed.mp4, never .discord.mp4
        default_out = cd.default_output_path(src)
        check(default_out.name == "recording_2026-12-30_14.00.00.compressed.mp4", f"bad default: {default_out}")
        check(".discord." not in default_out.name, f"discord leaked: {default_out}")

        # resolve_output_path variants
        check(
            cd.resolve_output_path(src, None, fixed_now).name == "recording_2026-12-30_14.00.00.compressed.mp4",
            "None format fallback failed",
        )
        check(
            cd.resolve_output_path(src, "   ", fixed_now).name == "recording_2026-12-30_14.00.00.compressed.mp4",
            "blank format fallback failed",
        )
        check(
            cd.resolve_output_path(src, "{name}.compressed", fixed_now).name
            == "recording_2026-12-30_14.00.00.compressed.mp4",
            "{name}.compressed failed",
        )
        check(
            cd.resolve_output_path(src, "share_{name}_%Y%m%d", fixed_now).name
            == "share_recording_2026-12-30_14.00.00_20261230.mp4",
            "custom format with date tokens failed",
        )
        check(
            cd.resolve_output_path(src, "{name}.small.mp4", fixed_now).name
            == "recording_2026-12-30_14.00.00.small.mp4",
            ".mp4 deduplication failed",
        )
        check(
            cd.resolve_output_path(src, "{name}.SMALL.MP4", fixed_now).name
            == "recording_2026-12-30_14.00.00.SMALL.mp4",
            "case-insensitive .MP4 deduplication failed",
        )
        # Same-as-input collision guard
        check(
            cd.resolve_output_path(src, "{name}", fixed_now).name
            == "recording_2026-12-30_14.00.00.compressed.mp4",
            "same-as-input collision guard failed",
        )
        # Path traversal sanitization stays inside source parent
        trav = cd.resolve_output_path(src, "../../escape/{name}/clip", fixed_now)
        check(trav.parent == base, f"path traversal escaped parent: {trav}")
        check("/" not in trav.name and "\\" not in trav.name, f"slash in output name: {trav.name}")
        # Source stem containing % must not break strftime
        pct_src = base / "clip_100%_demo.mp4"
        pct_src.write_bytes(b"placeholder")
        pct_out = cd.resolve_output_path(pct_src, "{name}_%Y.compressed", fixed_now)
        check(pct_out.name == "clip_100%_demo_2026.compressed.mp4", f"percent in stem broke strftime: {pct_out}")
        # Invalid strftime directive must fall back without raising
        bad_fmt_out = cd.resolve_output_path(src, "{name}_%Q.compressed", fixed_now)
        check(bad_fmt_out.parent == base and bad_fmt_out.suffix == ".mp4", f"invalid strftime failed: {bad_fmt_out}")
        # Stray trailing % alongside valid %Y token should still expand %Y
        check(
            cd.resolve_output_path(src, "clip_%Y_100%", fixed_now).name == "clip_2026_100%.mp4",
            "stray % alongside valid %Y token should still expand %Y",
        )
        # Unicode Vietnamese stem
        vi_src = base / "ghi_hình_tiếng_việt.mp4"
        check(
            cd.resolve_output_path(vi_src, "{name}.compressed", fixed_now).name
            == "ghi_hình_tiếng_việt.compressed.mp4",
            "Unicode Vietnamese stem failed",
        )
        # Non-mp4 source with {name}.mp4
        mkv_src = base / "clip.mkv"
        check(
            cd.resolve_output_path(mkv_src, "{name}.mp4", fixed_now).name == "clip.mp4",
            "non-mp4 source with {name}.mp4 should resolve cleanly",
        )

        # End-to-end real ffmpeg test if available
        if shutil.which("ffmpeg") and shutil.which("ffprobe"):
            small_vid = base / "tiny_clip.mp4"
            subprocess.run(
                [
                    "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
                    "-f", "lavfi", "-i", "color=c=black:s=320x240:d=1",
                    "-c:v", "libx264", "-pix_fmt", "yuv420p",
                    str(small_vid),
                ],
                check=True,
                timeout=30,
            )
            # Under target -> skipped automatically
            res_skip = subprocess.run(
                [
                    sys.executable, str(ROOT / "scripts/videos/compress-discord.py"),
                    "--input", str(small_vid),
                    "--filename-format", "share_{name}",
                    "--target-mb", "10",
                    "--acceleration", "software",
                    "--preset", "ultrafast",
                    "--quiet", "--json",
                ],
                check=True,
                text=True,
                capture_output=True,
                timeout=30,
            )
            payload_skip = json.loads(res_skip.stdout.strip())
            check(payload_skip["status"] == "skipped", f"expected skipped: {payload_skip}")
            check(payload_skip["reason"] == "already_under_target", f"wrong reason: {payload_skip}")

            # Over target -> compresses into custom filename format
            noisy_vid = base / "noisy_clip.mp4"
            subprocess.run(
                [
                    "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
                    "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30:duration=2",
                    "-c:v", "libx264", "-crf", "12", "-pix_fmt", "yuv420p",
                    str(noisy_vid),
                ],
                check=True,
                timeout=30,
            )
            assert noisy_vid.stat().st_size > 150_000, f"synthetic video unexpectedly tiny: {noisy_vid.stat().st_size}"
            res_comp = subprocess.run(
                [
                    sys.executable, str(ROOT / "scripts/videos/compress-discord.py"),
                    "--input", str(noisy_vid),
                    "--filename-format", "upload_{name}.compressed",
                    "--target-mb", "0.14",
                    "--safety-margin-mb", "0.02",
                    "--acceleration", "software",
                    "--preset", "ultrafast",
                    "--quiet", "--json",
                ],
                check=True,
                text=True,
                capture_output=True,
                timeout=60,
            )
            payload_comp = json.loads(res_comp.stdout.strip())
            expected_comp = base / "upload_noisy_clip.compressed.mp4"
            check(payload_comp["status"] == "compressed", f"expected compressed: {payload_comp}")
            check(Path(payload_comp["output"]) == expected_comp, f"wrong output path: {payload_comp}")
            check(expected_comp.is_file() and expected_comp.stat().st_size <= 140_000, f"compressed size exceeded budget")
            check(noisy_vid.is_file(), "original video must remain intact")

    # Source contract assertions
    tools_qml = (ROOT / "modules/settings/ToolsConfig.qml").read_text(encoding="utf-8")
    check('Translation.tr("Upload compression")' in tools_qml, "ToolsConfig missing Upload compression title")
    check('Translation.tr("Compress recordings for upload")' in tools_qml, "ToolsConfig missing generic toggle text")
    check('Translation.tr("Compressed filename format")' in tools_qml, "ToolsConfig missing filename format input")
    check("Discord compression" not in tools_qml, "Discord compression still present in ToolsConfig.qml")
    check("Compress recordings for Discord" not in tools_qml, "Discord switch label still present in ToolsConfig.qml")
    check("Skip compression when already under target" not in tools_qml, "Skip toggle must be removed from ToolsConfig.qml")

    record_sh = (ROOT / "scripts/videos/record.sh").read_text(encoding="utf-8")
    check("--force" not in record_sh, "record.sh must never pass --force (skip-under-target always enforced)")
    check("--filename-format" in record_sh, "record.sh must pass --filename-format")
    check(".discord.mp4" not in record_sh, "record.sh still references .discord.mp4")
    check("Discord compression" not in record_sh, "record.sh still shows Discord compression notifications")
    check("Discord-ready" not in record_sh, "record.sh still shows Discord-ready notifications")

    # Upgraded upload compression invariants (2-pass quality mode, bpp + 60->30fps, bt709, aq-mode=3)
    info_60 = cd.MediaInfo(duration=50.0, size_bytes=35_000_000, width=1920, height=1200, has_audio=False, fps=60.0)
    plan_split50 = cd.build_plan(info_60, 9_700_000, 96, 1920, max_fps="auto")
    check(plan_split50.fps == 30.0, f"50s 10MB 60fps should auto-step to 30fps: {plan_split50}")
    check(plan_split50.width == 1920 and plan_split50.height == 1200, f"50s 10MB should keep native 1920x1200: {plan_split50}")

    info_173 = cd.MediaInfo(duration=172.88, size_bytes=55_300_000, width=1920, height=1200, has_audio=False, fps=60.0)
    plan_long = cd.build_plan(info_173, 9_500_000, 96, 1920, max_fps="auto")
    check(plan_long.fps == 30.0, f"173s 10MB should auto-step to 30fps: {plan_long}")
    check(1100 <= plan_long.width <= 1440, f"173s 10MB bpp scaling expected ~1280px, got {plan_long}")

    vargs = cd.video_args(plan_split50, "slow", info_60, 4)
    vstr = " ".join(vargs)
    check(f"-maxrate {plan_split50.video_kbps * 2}k" in vstr, f"2x VBR maxrate missing: {vstr}")
    check("-colorspace bt709" in vstr and "aq-mode=3" in vstr and "-profile:v high" in vstr, f"Dark UI / bt709 flags missing: {vstr}")

    ns_auto = type("A", (), {"encoder_mode": None, "acceleration": "auto"})()
    check(cd.resolve_encoder_mode(ns_auto) == "quality", "acceleration=auto must default to 2-pass quality mode")
    ns_gpu = type("A", (), {"encoder_mode": None, "acceleration": "gpu"})()
    check(cd.resolve_encoder_mode(ns_gpu) == "fast_gpu", "explicit acceleration=gpu without encoder_mode should use fast_gpu")

    cli_help = subprocess.run([str(ROOT / "scripts/alis"), "compress", "--help"], capture_output=True, text=True, check=False)
    check(cli_help.returncode == 0 and "--max-fps" in cli_help.stdout, f"alis compress --help failed: {cli_help.stderr}")

    nai_qml = (ROOT / "modules/common/widgets/NotificationAppIcon.qml").read_text(encoding="utf-8")
    check("hasValidAppIcon" in nai_qml and "isMaterialSymbolIconName" in nai_qml, "NotificationAppIcon missing MaterialSymbol fallback guard")

    cfg_qml = (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8")
    check('property string filenameFormat: "{name}.compressed"' in cfg_qml, "Config.qml missing filenameFormat")
    check('property string encoderMode: "quality"' in cfg_qml and 'property string maxFps: "auto"' in cfg_qml, "Config.qml missing encoderMode/maxFps")
    defaults = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    check(
        defaults["screenRecord"]["discordCompress"]["filenameFormat"] == "{name}.compressed",
        "defaults/config.json missing default filenameFormat",
    )
    check(
        defaults["screenRecord"]["discordCompress"].get("encoderMode") == "quality"
        and defaults["screenRecord"]["discordCompress"].get("maxFps") == "auto",
        "defaults/config.json missing encoderMode/maxFps",
    )

    print(f"UPLOAD_COMPRESSION_UNIT_PASS {checks} checks")
    return checks


def test_quicknotes_markdown_ergonomics_node() -> int:
    node_code = r"""
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");

const src = fs.readFileSync("modules/sidebarRight/notepad/MarkdownNote.js", "utf8");
const ctx = {};
vm.runInNewContext(src, ctx, { filename: "MarkdownNote.js" });
const { safeReading } = ctx;
let checks = 0;
function eq(a, b, msg) { checks++; assert.strictEqual(a, b, msg); }
function ok(cond, msg) { checks++; assert.ok(cond, msg); }

// 1. User's exact 5-line playlist note (Enter line breaks preserved)
const playlist = [
    "Temper City - Self Aware",
    "Phép màu - Mountern",
    "Gói con tim làm quà - Mounter",
    "Lỡ thương nhau - Mounter",
    "Sombre - Back to being friendsn",
].join("\n");
eq(
    safeReading(playlist),
    [
        "Temper City - Self Aware  ",
        "Phép màu - Mountern  ",
        "Gói con tim làm quà - Mounter  ",
        "Lỡ thương nhau - Mounter  ",
        "Sombre - Back to being friendsn",
    ].join("\n"),
    "5-line playlist must preserve every Enter as a hard break"
);

// 2. CRLF normalization
eq(safeReading("line 1\r\nline 2\r\nline 3"), "line 1  \nline 2  \nline 3", "CRLF failed");

// 3. Blank lines remain clean paragraph breaks (no redundant trailing spaces)
eq(safeReading("para 1\n\npara 2"), "para 1\n\npara 2", "paragraph break corrupted");

// 4. Already-hard-broken lines are not doubled
eq(safeReading("line 1  \nline 2\\\nline 3"), "line 1  \nline 2\\\nline 3", "existing hard breaks doubled");

// 5. Standalone, empty-bracket, and blockquote checkboxes without strict `- [ ] ` prefix
eq(
    safeReading("Tasks:\n[ ] Buy milk\n[] Grab bread\n- [] Pack lunch\n[x] Call mom\n  [X] Nested task\n> [ ] Quoted task"),
    "Tasks:\n- [ ] Buy milk\n- [ ] Grab bread\n- [ ] Pack lunch\n- [x] Call mom\n  - [X] Nested task\n> - [ ] Quoted task",
    "ergonomic checkboxes failed"
);

// 6. Links/references starting with [x] or [] must NOT turn into checkboxes
eq(safeReading("[x](https://example.com)"), "[x](https://example.com)", "link mangled as checkbox");
eq(safeReading("[](https://example.com)"), "[](https://example.com)", "empty link mangled as checkbox");
eq(safeReading("[x]: https://example.com"), "[x]: https://example.com", "link def mangled as checkbox");
eq(safeReading("[x][ref]"), "[x][ref]", "ref link mangled as checkbox");

// 7. Multi-hash headings missing space vs single #hashtag
eq(safeReading("##Shopping\nMilk\nEggs"), "## Shopping\nMilk  \nEggs", "##Heading failed");
eq(safeReading("###Deep\n#music\n#chill"), "### Deep\n#music  \n#chill", "#hashtag mangled");

// 8. Dash divider `---` immediately after plain text must not create Setext H2
eq(safeReading("Section A\n---\nSection B"), "Section A\n\n---\nSection B", "dash divider Setext trap failed");
// Intentional Setext H1 `===` still preserved
eq(safeReading("Big Title\n==="), "Big Title\n===", "Setext === broken");

// 9. Blockquotes: consecutive lines break cleanly, non-quote exits quote
eq(
    safeReading("> line one\n> line two\nafter quote"),
    "> line one  \n> line two\n\nafter quote",
    "blockquote ergonomics failed"
);

// 10. Multi-line list continuation + non-1 ordered list after text
eq(
    safeReading("- Buy milk\norganic 2%\n- Eggs"),
    "- Buy milk  \norganic 2%\n- Eggs",
    "list continuation failed"
);
eq(
    safeReading("Remaining:\n2. Build\n3. Deploy"),
    "Remaining:  \n2. Build  \n3. Deploy",
    "non-1 ordered list after text failed"
);

// 11. GFM tables (piped, unpiped, 1-column, and short-dash) remain untouched
const pipedTable = "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |";
eq(safeReading(pipedTable), pipedTable, "piped table corrupted");
const unpipedTable = "A | B\n--- | ---\n1 | 2\n3 | 4";
eq(safeReading(unpipedTable), unpipedTable, "unpiped table corrupted");
const shortTable = "A | B\n- | -\n1 | 2";
eq(safeReading(shortTable), shortTable, "short-dash table corrupted");
const oneColTable = "| Header |\n| --- |\n| Value |";
eq(safeReading(oneColTable), oneColTable, "1-col table corrupted");

// 12. Inline backtick code span across newline does not get trailing spaces injected
eq(safeReading("`code\nspan`\nnext"), "`code\nspan`  \nnext", "inline code span corrupted");

// 13. HTML alignment blocks open & close cleanly without Qt merging them onto prior lines
eq(
    safeReading('before\n<p align="center">centered</p>\n**bold**'),
    'before\n\n<p>\u200b</p><p align="center">centered</p>\n\n**bold**',
    "HTML alignment entry/exit failed"
);
eq(
    safeReading('before\n<p align="center">centered</p>\n<p align="right">right</p>\n**bold**'),
    'before\n\n<p>\u200b</p><p align="center">centered</p><p align="right">right</p>\n\n**bold**',
    "consecutive HTML alignment grouping failed"
);
eq(safeReading("<u>hello</u>"), "<u>hello</u>", "single underline identity failed");
eq(safeReading('<p align="right">hello</p>'), '<p align="right">hello</p>', "single align identity failed");

// 14. Security & fenced code block invariance (closed & unclosed)
const fence = "```";
const fenced = fence + "md\n[ ] literal\nline 1\nline 2\n![img](https://evil.invalid/a.png)\n" + fence;
eq(safeReading(fenced), fenced, "fenced code block modified");
const unclosedFence = "Intro\n" + fence + "py\nline 1\nline 2\n[ ] stay raw";
eq(safeReading(unclosedFence), unclosedFence, "unclosed fenced code block modified");
eq(
    safeReading(fence + "\ncode\n" + fence + '\n<p align="center">after fence</p>'),
    fence + "\ncode\n" + fence + '\n<p>\u200b</p><p align="center">after fence</p>',
    "alignment after code fence missing zero-width separator"
);
ok(!safeReading("![x](https://evil.invalid/a.png)").includes("!["), "remote image leaked");
ok(safeReading('<img src="https://evil.invalid/a.png">').includes("&lt;img"), "html img not escaped");

console.log("QUICKNOTES_ERGONOMICS_NODE_PASS", checks, "checks");
"""
    res = subprocess.run(["node", "-e", node_code], cwd=ROOT, text=True, capture_output=True, check=False, timeout=30)
    if res.returncode != 0 or "QUICKNOTES_ERGONOMICS_NODE_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr)
        raise SystemExit(1)
    print(res.stdout.strip())
    return int(res.stdout.strip().split()[1])


def test_real_qml_visual_and_runtime() -> int:
    if not shutil.which("qs"):
        print("SKIP: qs not installed")
        return 0

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for old in OUT_DIR.glob("*.png"):
        old.unlink()

    with tempfile.TemporaryDirectory(prefix="alis-upload-qn-qml-") as tmp:
        folder = Path(tmp)
        for entry in [
            "modules", "services", "GlobalStates.qml", "qmldir",
            "assets", "scripts", "defaults", "translations",
        ]:
            (folder / entry).symlink_to(ROOT / entry)

        cfg_dir = folder / "config/alis"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["screenRecord"]["discordCompress"]["enabled"] = True
        cfg["screenRecord"]["discordCompress"]["filenameFormat"] = "{name}.compressed"
        (cfg_dir / "config.json").write_text(json.dumps(cfg))

        store = folder / "state/alis-framework/alis-intergration/nexus/vault/.nexus/db"
        store.mkdir(parents=True)
        playlist_text = (
            "Temper City - Self Aware\n"
            "Phép màu - Mountern\n"
            "Gói con tim làm quà - Mounter\n"
            "Lỡ thương nhau - Mounter\n"
            "Sombre - Back to being friendsn"
        )
        showcase_text = (
            "##Daily Notes\n"
            "First plain line\n"
            "Second plain line\n"
            "---\n"
            "[ ] Buy coffee beans\n"
            "[x] Ship upload compression\n"
            "> Remember to test edge cases\n"
            "> On both Reading and Edit views\n"
            "Normal text after quote\n"
            '<p align="center">Centered heading</p>\n'
            "**Bold** works right after alignment"
        )
        note_file = store / "quick-notes.json"
        note_file.write_text(json.dumps({
            "currentTab": 0,
            "tabs": [
                {"id": "playlist-tab", "title": "Playlist", "text": playlist_text},
                {"id": "showcase-tab", "title": "Showcase", "text": showcase_text},
            ],
        }))

        qml_code = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtTest
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.sidebarRight.notepad

ShellRoot {
    id: root
    property int checks: 0
    readonly property string outDir: Quickshell.env("ALIS_UPLOAD_QN_OUT")
    Component.onCompleted: Quickshell.watchFiles = false

    FloatingWindow {
        id: qnWin
        visible: true
        implicitWidth: 480
        implicitHeight: 420
        color: "#091211"

        QuickNotesView {
            id: qnView
            anchors.fill: parent
            anchors.margins: 12
            showHeader: false
            showZettelkastenActions: false
            verticalDotNavigation: true
            autoMarkdownReading: true
        }

        // Hidden single-line & un-normalized Markdown height probes for exact line-break measurement
        Text {
            id: oneLineProbe
            visible: false
            width: 400
            textFormat: Text.MarkdownText
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.small
            text: "Temper City - Self Aware"
        }
        Text {
            id: rawCollapsedProbe
            visible: false
            width: 400
            textFormat: Text.MarkdownText
            wrapMode: Text.Wrap
            font.pixelSize: Appearance.font.pixelSize.small
            text: "Temper City - Self Aware\nPhép màu - Mountern\nGói con tim làm quà - Mounter\nLỡ thương nhau - Mounter\nSombre - Back to being friendsn"
        }
    }

    FloatingWindow {
        id: toolsWin
        visible: true
        implicitWidth: 760
        implicitHeight: 620
        color: Appearance.colors.colLayer0

        Loader {
            id: toolsLoader
            anchors.fill: parent
            anchors.margins: 12
            source: Qt.resolvedUrl("modules/settings/ToolsConfig.qml")
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(ok, msg) {
            root.checks++
            if (!ok) throw new Error(msg)
        }

        function grabItem(item, filename) {
            let done = false
            let saved = false
            item.grabToImage(function(res) {
                saved = res.saveToFile(root.outDir + "/" + filename)
                done = true
            })
            tryVerify(() => done, 4000)
            check(saved, "failed to save capture " + filename)
        }

        function collectTexts(node, out) {
            if (!node) return
            if (node.visible === false) return
            if (typeof node.text === "string" && node.text.length > 0)
                out.push(node.text)
            const kids = node.children || []
            for (let i = 0; i < kids.length; i++)
                collectTexts(kids[i], out)
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 6000)
                tryCompare(Notepad, "ready", true, 6000)
                const editor = qnView.editor
                tryVerify(() => editor.displayedTabId === "playlist-tab", 4000)

                const reader = findChild(editor, "quickNotesMarkdownReading")
                const body = findChild(editor, "quickNotesMarkdownBody")
                const source = findChild(editor, "quickNotesSourceEditor")
                check(!!reader && !!body && !!source, "QuickNotes subcomponents missing")
                check(reader.visible && !editor.markdownEditing, "QuickNotes must start in Reading mode")
                wait(150)

                // Verify user's 5-line playlist renders as 5 distinct lines (not collapsed into 2-3 wrapped lines)!
                // Note: Qt Quick Text.lineCount is always 1 for MarkdownText/RichText, so compare rendered implicitHeight.
                const singleH = oneLineProbe.implicitHeight
                const collapsedH = rawCollapsedProbe.implicitHeight
                check(singleH > 10, "singleLine probe height invalid: " + singleH)
                check(body.implicitHeight >= singleH * 4.2,
                    "Expected 5 rendered lines (~" + (singleH * 5) + "px), got implicitHeight=" + body.implicitHeight
                    + " singleH=" + singleH + " collapsedH=" + collapsedH)
                check(body.implicitHeight > collapsedH + singleH * 1.2,
                    "Ergonomic Markdown did not expand beyond collapsed raw Markdown: body="
                    + body.implicitHeight + " collapsed=" + collapsedH)
                check(Notepad.tabs[0].text === source.text, "Source bytes mutated by reading preview")
                grabItem(qnView, "01_quicknotes_playlist_reading.png")

                // Switch to Tab 1 (ergonomic showcase)
                editor.switchToTab(1)
                tryVerify(() => editor.displayedTabId === "showcase-tab", 3000)
                wait(150)
                check(body.text.includes("## Daily Notes"), "Multi-hash heading not normalized")
                check(body.text.includes("- [ ] Buy coffee beans"), "Unchecked standalone checkbox not normalized")
                check(body.text.includes("- [x] Ship upload compression"), "Checked standalone checkbox not normalized")
                check(body.text.includes("Second plain line\n\n---"), "Dash divider Setext protection missing")
                check(body.text.includes("> Remember to test edge cases  \n> On both Reading and Edit views\n\nNormal text after quote"),
                    "Blockquote ergonomic rendering missing")
                check(body.text.includes('Normal text after quote\n\n<p>\u200b</p><p align="center">Centered heading</p>\n\n**Bold**'),
                    "HTML alignment zero-width block separator missing")
                // Verify raw source bytes on disk were NOT mutated!
                check(source.text.startsWith("##Daily Notes\n"), "Source editor bytes must stay verbatim")
                check(body.implicitHeight >= 180, "Showcase rendered height unexpectedly small: " + body.implicitHeight)
                grabItem(qnView, "02_quicknotes_ergonomic_showcase.png")

                // Verify ToolsConfig Upload compression UI
                tryVerify(() => toolsLoader.status === Loader.Ready && !!toolsLoader.item, 6000)
                const toolsPage = toolsLoader.item
                tryVerify(() => toolsPage.contentHeight > 200, 4000)
                const filenameField = findChild(toolsPage, "uploadCompressionFilenameField")
                check(!!filenameField, "uploadCompressionFilenameField not found in ToolsConfig")
                check(filenameField.visible, "uploadCompressionFilenameField must be visible when compression enabled")
                check(filenameField.text === "{name}.compressed",
                    "Unexpected default filenameField text: " + JSON.stringify(filenameField.text))
                check(filenameField.placeholderText === "{name}.compressed",
                    "Unexpected placeholderText: " + JSON.stringify(filenameField.placeholderText))

                // Scroll Upload compression section into view & inspect visible text
                const mapped = filenameField.mapToItem(toolsPage.contentItem, 0, 0)
                toolsPage.contentY = Math.max(0, Math.min(toolsPage.contentHeight - toolsPage.height, mapped.y - 250))
                wait(150)

                const visibleTexts = []
                collectTexts(toolsPage, visibleTexts)
                check(visibleTexts.includes("Upload compression"), "Visible UI missing 'Upload compression'")
                check(visibleTexts.includes("Compress recordings for upload"),
                    "Visible UI missing 'Compress recordings for upload'")
                check(visibleTexts.includes("Compressed filename format"),
                    "Visible UI missing 'Compressed filename format'")
                for (let i = 0; i < visibleTexts.length; i++) {
                    const t = visibleTexts[i]
                    check(!t.includes("Discord compression"), "Forbidden label rendered: " + t)
                    check(!t.includes("Compress recordings for Discord"), "Forbidden label rendered: " + t)
                    check(!t.includes("Skip compression when already under target"),
                        "Forbidden skip toggle rendered: " + t)
                }

                grabItem(toolsLoader, "03_tools_upload_compression.png")

                // Test editing custom compressed filename & blank normalization
                filenameField.text = "  clip_{name}_share  "
                filenameField.editingFinished()
                wait(50)
                check(Config.options.screenRecord.discordCompress.filenameFormat === "clip_{name}_share",
                    "Custom filename format did not save trimmed value: "
                    + Config.options.screenRecord.discordCompress.filenameFormat)
                check(filenameField.text === "clip_{name}_share", "Field text not normalized after trim")

                filenameField.text = "   "
                filenameField.editingFinished()
                wait(50)
                check(Config.options.screenRecord.discordCompress.filenameFormat === "{name}.compressed",
                    "Blank filename format did not reset to default: "
                    + Config.options.screenRecord.discordCompress.filenameFormat)
                check(filenameField.text === "{name}.compressed", "Blank field did not reset text to default")

                // Confirm reactive binding on filenameField.text survived normalization
                Config.setNestedValue("screenRecord.discordCompress.filenameFormat", "external_%Y_{name}")
                wait(50)
                check(filenameField.text === "external_%Y_{name}",
                    "External config update did not propagate to filenameField (binding broken): "
                    + JSON.stringify(filenameField.text))
                Config.setNestedValue("screenRecord.discordCompress.filenameFormat", "{name}.compressed")
                wait(30)

                console.info("UPLOAD_AND_QUICKNOTES_RUNTIME_PASS", root.checks, "checks")
            } catch (err) {
                console.error("UPLOAD_AND_QUICKNOTES_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 150; running: true; onTriggered: test.runChecks() }
}
"""
        (folder / "shell.qml").write_text(qml_code)

        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return 0
            env["ALIS_UPLOAD_QN_OUT"] = str(OUT_DIR)
            res = run_qs(folder, env, timeout=60)
            bad = [
                "UPLOAD_AND_QUICKNOTES_RUNTIME_FAIL",
                "ReferenceError:",
                "TypeError:",
                "Binding loop",
                "Unable to assign",
                "is not a type",
                "Failed to load configuration",
            ]
            if res.returncode != 0 or "UPLOAD_AND_QUICKNOTES_RUNTIME_PASS" not in res.stdout or any(
                tok in res.stdout for tok in bad
            ):
                print(res.stdout)
                raise SystemExit(1)

            # Confirm disk note file remained untouched
            saved_notes = json.loads(note_file.read_text(encoding="utf-8"))
            assert saved_notes["tabs"][0]["text"] == playlist_text, "Playlist disk bytes mutated"
            assert saved_notes["tabs"][1]["text"] == showcase_text, "Showcase disk bytes mutated"

            line = next(l for l in res.stdout.splitlines() if "UPLOAD_AND_QUICKNOTES_RUNTIME_PASS" in l)
            print(line.strip())
            return int(line.split("UPLOAD_AND_QUICKNOTES_RUNTIME_PASS")[1].strip().split()[0])


def main() -> int:
    total = 0
    total += test_upload_compression_python_and_contracts()
    total += test_quicknotes_markdown_ergonomics_node()
    total += test_real_qml_visual_and_runtime()
    print(f"UPLOAD_COMPRESSION_AND_QUICKNOTES_ALL_PASS {total} checks")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
