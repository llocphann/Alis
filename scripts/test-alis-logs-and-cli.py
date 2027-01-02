#!/usr/bin/env python3
"""Silent headless tests for scripts/lib/alis-logs.py, scripts/alis CLI, and shell completions."""
from __future__ import annotations

import fcntl
import json
import os
from pathlib import Path
import pty
import re
import shutil
import subprocess
import sys
import tempfile
import termios

ROOT = Path(__file__).resolve().parents[1]
LOGS_PY = ROOT / "scripts/lib/alis-logs.py"
ALIS_CLI = ROOT / "scripts/alis"

ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")

SAMPLE_LOGS = "\n".join([
    "2026-11-23T14:00:01+0700 host quickshell[1234]:   INFO: Configuration Loaded",
    "2026-11-23T14:00:02+0700 host quickshell[1234]:   WARN scene: @services/LocalMusic.qml[259:5]: Unable to assign [undefined] to double",
    "2026-11-23T14:00:02+0700 host quickshell[1234]:   WARN scene: @services/LocalMusic.qml[259:5]: Unable to assign [undefined] to double",
    "2026-11-23T14:00:03+0700 host quickshell[1234]:   WARN scene: @services/LocalMusic.qml[259:5]: Unable to assign [undefined] to double",
    "2026-11-23T14:00:05+0700 host quickshell[1234]:  ERROR qml: [Weather] Forecast request timed out",
    "2026-11-23T14:00:06+0700 host quickshell[1234]:  DEBUG qml: [ShellUpdates] Cache hit for version index",
    "2026-11-23T14:00:07+0700 host systemd[1000]: CRITICAL: fatal segfault simulated check",
])


def _clean_env() -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if k not in ("WAYLAND_DISPLAY", "DISPLAY", "NO_COLOR")}
    env["QT_QPA_PLATFORM"] = "offscreen"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def run_logs(args: list[str], stdin_text: str = SAMPLE_LOGS) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        [sys.executable, str(LOGS_PY), "--stdin", *args],
        input=stdin_text,
        capture_output=True,
        text=True,
        env=_clean_env(),
        timeout=20,
    )
    assert proc.returncode == 0, f"alis-logs {args} failed ({proc.returncode}): {proc.stdout}\n{proc.stderr}"
    return proc


def run_alis(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["bash", str(ALIS_CLI), *args],
        capture_output=True,
        text=True,
        env=_clean_env(),
        timeout=20,
    )


def test_logs_parsing_filtering_and_formats() -> None:
    # 1. Default batch formatting + consecutive collapse + no ANSI when --no-color
    p_plain = run_logs(["--no-color"])
    assert not ANSI_RE.search(p_plain.stdout), "--no-color must not emit ANSI escapes"
    assert "Configuration Loaded" in p_plain.stdout
    assert "×3" in p_plain.stdout, f"expected repeat collapse marker ×3 in:\n{p_plain.stdout}"
    assert "Forecast request timed out" in p_plain.stdout

    # 2. --color emits ANSI escapes even on pipe
    p_col = run_logs(["--color"])
    assert ANSI_RE.search(p_col.stdout), "--color must emit ANSI sequences"

    # 3. --errors hides INFO and DEBUG, keeps WARN/ERROR/CRIT
    p_err = run_logs(["--errors", "--json"])
    rows_err = json.loads(p_err.stdout)
    assert isinstance(rows_err, list) and len(rows_err) == 5, rows_err
    assert all(r["level"] in ("WARN", "ERROR", "CRIT") for r in rows_err), rows_err

    # 4. --level error hides WARN; --level crit keeps only CRIT
    p_lvl = run_logs(["-l", "error", "--json"])
    rows_lvl = json.loads(p_lvl.stdout)
    assert len(rows_lvl) == 2 and all(r["level"] in ("ERROR", "CRIT") for r in rows_lvl), rows_lvl

    p_crit = run_logs(["-l", "crit", "--json"])
    rows_crit = json.loads(p_crit.stdout)
    assert len(rows_crit) == 1 and rows_crit[0]["level"] == "CRIT", rows_crit

    # 5. Component & category & grep filters
    p_comp = run_logs(["-m", "Weather", "--json"])
    rows_comp = json.loads(p_comp.stdout)
    assert len(rows_comp) == 1 and rows_comp[0]["component"] == "Weather", rows_comp

    p_cat = run_logs(["--category", "scene", "--json"])
    rows_cat = json.loads(p_cat.stdout)
    assert len(rows_cat) == 3 and all(r["category"] == "scene" for r in rows_cat), rows_cat

    p_grep = run_logs(["-g", "localmusic\\.qml", "--json"])
    rows_grep = json.loads(p_grep.stdout)
    assert len(rows_grep) == 3, rows_grep

    # 6. --ndjson produces one valid JSON object per line with schema keys
    p_nd = run_logs(["--ndjson"])
    nd_lines = [ln for ln in p_nd.stdout.splitlines() if ln.strip()]
    assert len(nd_lines) == 7, nd_lines
    for ln in nd_lines:
        obj = json.loads(ln)
        for key in ("date", "time", "level", "category", "component", "unit", "pid", "message", "count", "raw"):
            assert key in obj, f"missing {key} in ndjson row {obj}"

    # 7. --summary renders breakdown
    p_sum = run_logs(["--summary", "--no-color"])
    assert "Summary" in p_sum.stdout or "SUMMARY" in p_sum.stdout.upper(), p_sum.stdout
    assert "ERROR" in p_sum.stdout and "WARN" in p_sum.stdout, p_sum.stdout

    # 8. --raw emits unmodified plain lines without headers
    p_raw = run_logs(["--raw", "-n", "2"])
    assert not ANSI_RE.search(p_raw.stdout)
    raw_lines = p_raw.stdout.strip().splitlines()
    assert len(raw_lines) == 2 and "Cache hit" in raw_lines[0], raw_lines


def test_modern_parsers_and_diagnose() -> None:
    mixed_logs = "\n".join([
        # ANSI color codes in `qs log` output should be stripped & category parsed
        "2026-11-24T07:14:28+0700 host quickshell[1596]: \x1b[33m  WARN\x1b[97m qt.svg\x1b[0m: <input>:1:5634: Could not resolve property: a",
        # Known portal registration duplicate warning classified as noise
        "2026-11-24T07:14:29+0700 host quickshell[1596]:   WARN qt.qpa.services: Failed to register with host portal QDBusError(\"org.freedesktop.portal.Error.Failed\", \"Connection already associated with an application ID\")",
        # Double-prefixed xwayland-satellite non-fatal xkbcomp message must NOT become CRIT
        "2026-11-24T07:14:30+0700 host niri[1400]: thinkpadt14 xwayland-satellite[2482]: Errors from xkbcomp are not fatal to the X server",
        # Rust tracing line from Niri
        "2026-11-24T07:14:31+0700 host niri[1400]: 2026-11-24T00:54:41.891605Z  INFO niri::niri: unlocking session",
        # Actionable runtime warning with component & no-category QML FileView warning
        "2026-11-24T07:14:48+0700 host quickshell[1596]:   WARN qml: [WindowPreviewService] capture process failed 1 0",
        "2026-11-24T07:54:43+0700 host quickshell[1596]:   WARN: @services/ScreenTime.qml[529:5]: Read of /tmp/2026-11-24.json failed: File does not exist",
        # Repeated QML warning should group cleanly in diagnose
        "2026-11-24T08:00:01+0700 host quickshell[1596]:   WARN scene: @modules/nexus/NexusWorkspace.qml[1608:13]: Window.window only supports types derived from Item",
        "2026-11-24T08:00:02+0700 host quickshell[1596]:   WARN scene: @modules/nexus/NexusWorkspace.qml[1608:13]: Window.window only supports types derived from Item",
    ])

    rows = json.loads(run_logs(["--json", "--no-collapse"], stdin_text=mixed_logs).stdout)
    assert len(rows) == 8, f"expected 8 parsed entries, got {len(rows)}: {rows}"
    assert rows[0]["level"] == "WARN" and rows[0]["category"] == "qt.svg", rows[0]
    assert not ANSI_RE.search(rows[0]["message"]), rows[0]
    assert rows[2]["unit"] == "xwayland-satellite" and rows[2]["level"] != "CRIT", rows[2]
    assert rows[3]["component"] == "niri::niri" and rows[3]["level"] == "INFO", rows[3]
    assert rows[5]["level"] == "WARN" and "@services/ScreenTime.qml[529:5]" in rows[5]["message"], rows[5]

    # --hide-noise removes noisy WARN entries (qt.svg / qt.qpa.services) while keeping INFO & actionable lines
    filtered_rows = json.loads(run_logs(["--hide-noise", "--json", "--no-collapse"], stdin_text=mixed_logs).stdout)
    assert len(filtered_rows) == 6, f"expected 6 non-noise entries, got {len(filtered_rows)}: {filtered_rows}"

    # --diagnose --json separates actionable issues (with hints & grouped counts) from noise
    diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=mixed_logs).stdout)
    assert diag["actionableCount"] == 4, diag
    assert diag["actionableGroups"] == 3, diag
    assert diag["noiseCount"] == 2, diag
    assert diag["healthy"] is False, diag
    nexus_group = next((g for g in diag["actionable"] if "NexusWorkspace" in g.get("sourceLoc", "")), None)
    assert nexus_group is not None and nexus_group["count"] == 2, diag

    # --fail-on-error exits 1 whenever actionable warnings or errors exist, exits 0 when only INFO/noise remain
    p_warn_fail = subprocess.run(
        [sys.executable, str(LOGS_PY), "--stdin", "--diagnose", "--fail-on-error", "--no-color"],
        input=mixed_logs,
        capture_output=True,
        text=True,
        env=_clean_env(),
        timeout=20,
    )
    assert p_warn_fail.returncode == 1 and "ACTIONABLE" in p_warn_fail.stdout, (p_warn_fail.returncode, p_warn_fail.stdout)

    noise_only_log = "\n".join([
        "2026-11-24T08:02:00+0700 host quickshell[1596]:   INFO: Configuration Loaded",
        "2026-11-24T08:02:01+0700 host quickshell[1596]:   WARN qt.svg: <input>:1:1: Could not resolve property: a",
        "2026-11-24T08:02:02+0700 host quickshell[1596]:   WARN quickshell.service.sni.item: Failed to load tray item \":1.539/StatusNotifierItem/org.kde.StatusNotifierItem\"",
        "2026-11-24T08:02:03+0700 host quickshell[1596]:   WARN qt.core.qobject.connect: QObject::connect(QJSEngine, QtObject): invalid nullptr parameter",
        "2026-11-24T08:02:04+0700 host alis[1596]:   WARN: QSettings::value: Empty key passed",
        "2026-11-24T08:02:05+0700 host alis[1596]:   WARN: setHighDpiScaleFactorRoundingPolicy must be called before creating the QGuiApplication instance",
    ]) + "\n"
    p_noise_ok = run_logs(["--diagnose", "--fail-on-error", "--no-color"], stdin_text=noise_only_log)
    assert "HEALTHY" in p_noise_ok.stdout, p_noise_ok.stdout

    # Non-WorkerScript qt.core.qobject.connect warnings must remain actionable (never over-suppressed)
    other_connect_log = (
        "2026-11-24T08:02:04+0700 host quickshell[1596]:   WARN qt.core.qobject.connect: "
        "QObject::connect(QQuickItem, Unknown): invalid nullptr parameter\n"
    )
    other_connect_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=other_connect_log).stdout)
    assert other_connect_diag["healthy"] is False and other_connect_diag["actionableCount"] == 1, other_connect_diag

    # Healthy clean log exits 0 with healthy: true
    p_clean = run_logs(["--diagnose", "--json"], stdin_text="2026-11-24T08:02:00+0700 host quickshell[1596]:   INFO: Configuration Loaded\n")
    clean_diag = json.loads(p_clean.stdout)
    assert clean_diag["healthy"] is True and clean_diag["actionableCount"] == 0, clean_diag

    # Qt/Quickshell ABI mismatch stays actionable and points directly to `alis doctor --fix-abi`
    abi_log = "2026-11-26T00:10:20+0700 host alis[1596]:   WARN: Quickshell was built against Qt 6.12.0 but the system has updated to Qt 6.12.1\n"
    p_abi = run_logs(["--diagnose", "--json"], stdin_text=abi_log)
    abi_diag = json.loads(p_abi.stdout)
    assert abi_diag["healthy"] is False and abi_diag["actionableCount"] == 1, abi_diag
    assert "alis doctor --fix-abi" in abi_diag["actionable"][0]["hint"], abi_diag

    # Smithay/Niri glTexSubImage2D damage mismatch groups cleanly and gives a Smithay GLES triage hint;
    # Component.onDestruction ReferenceError gets priority sorting & explicit teardown-leak hint.
    smithay_and_dest_log = "\n".join([
        "2026-12-01T11:52:46+07:00 thinkpadt14 niri[1620]: 2026-12-01T04:52:46.181235Z ERROR smithay::backend::renderer::gles: [GL] GL_INVALID_VALUE in glTexSubImage2D(xoffset 0 + width 1930 > 1890)",
        "2026-12-01T11:52:46+07:00 thinkpadt14 niri[1620]: 2026-12-01T04:52:46.181241Z ERROR smithay::backend::renderer::gles: [GL] GL_INVALID_VALUE in glTexSubImage2D(xoffset 0 + width 920 > 880)",
        "2026-12-01T11:53:00+07:00 thinkpadt14 quickshell[1596]:   WARN scene: @modules/nexus/NexusWorkspace.qml[44:13]: Component.onDestruction: ReferenceError: leaveGraceTimer is not defined",
    ]) + "\n"
    sd_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=smithay_and_dest_log).stdout)
    assert sd_diag["healthy"] is False and sd_diag["actionableGroups"] == 2, sd_diag
    assert sd_diag["actionable"][0]["hint"].startswith("Component.onDestruction"), sd_diag
    smithay_grp = next((g for g in sd_diag["actionable"] if g["component"] == "smithay-gles"), None)
    assert smithay_grp is not None and smithay_grp["count"] == 2 and "Smithay/Niri GLES" in smithay_grp["hint"], sd_diag

    # Same-severity sorting: teardown error whose onDestruction appears only in deep stack extras still sorts first
    teardown_prio_log = "\n".join([
        "2026-12-01T11:53:01+07:00 thinkpadt14 quickshell[1596]:   WARN scene: @modules/foo.qml[10:5]: TypeError: Cannot read property 'x' of null",
        "2026-12-01T11:53:02+07:00 thinkpadt14 quickshell[1596]:   WARN scene: @modules/foo.qml[10:5]: TypeError: Cannot read property 'x' of null",
        "2026-12-01T11:53:03+07:00 thinkpadt14 quickshell[1596]:   WARN scene: @modules/bar.qml[44:13]: ReferenceError: leaveGraceTimer is not defined",
        "  helperA@file:///tmp/bar.qml:10",
        "  helperB@file:///tmp/bar.qml:20",
        "  expression for onDestruction@file:///tmp/bar.qml:44",
    ]) + "\n"
    tp_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=teardown_prio_log).stdout)
    assert tp_diag["actionableGroups"] == 2, tp_diag
    assert tp_diag["actionable"][0]["hint"].startswith("Component.onDestruction"), tp_diag

    # Qt Quick Layout recursive rearrange and qt.svg.draw oversized raster buffer stay actionable with exact triage hints
    layout_and_svg_log = "\n".join([
        "2026-12-01T15:34:52+07:00 thinkpadt14 alis[1596]:   WARN scene: QML RowLayout at @modules/settings/AutostartConfig.qml[627:37]: Qt Quick Layouts: Detected recursive rearrange. Aborting after two iterations.",
        "2026-12-01T15:34:54+07:00 thinkpadt14 alis[1596]:   WARN qt.svg.draw: The requested buffer size is too big, ignoring",
    ]) + "\n"
    ls_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=layout_and_svg_log).stdout)
    assert ls_diag["healthy"] is False and ls_diag["actionableGroups"] == 2, ls_diag
    rearr_grp = next((g for g in ls_diag["actionable"] if "Detected recursive rearrange" in g["message"]), None)
    svg_grp = next((g for g in ls_diag["actionable"] if "The requested buffer size is too big" in g["message"]), None)
    assert rearr_grp is not None and "Layout.fillWidth" in rearr_grp["hint"], ls_diag
    assert svg_grp is not None and "IconImage.implicitSize" in svg_grp["hint"] and "feGaussianBlur" in svg_grp["hint"], ls_diag

    # ShaderEffect uniform mismatch stays actionable with dedicated .qsb uniform alignment hint
    shader_log = "2026-12-01T15:35:00+07:00 thinkpadt14 alis[1596]:   WARN scene: @modules/common/widgets/FluidRipple.qml[70:5]: ShaderEffect: 'u_missing' does not have a matching property\n"
    sh_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=shader_log).stdout)
    assert sh_diag["healthy"] is False and sh_diag["actionableGroups"] == 1, sh_diag
    assert ".qsb" in sh_diag["actionable"][0]["hint"] and "ShaderEffect" in sh_diag["actionable"][0]["hint"], sh_diag

    # Qt 6 MultiEffect blurSrc1..4 mismatch stays actionable with MultiEffect-specific guidance
    me_log = "2026-12-20T21:16:18+07:00 thinkpadt14 alis[908554]:   WARN: ShaderEffect: 'blurSrc1' does not have a matching property\n"
    me_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=me_log).stdout)
    assert me_diag["healthy"] is False and me_diag["actionableGroups"] == 1, me_diag
    assert "MultiEffect" in me_diag["actionable"][0]["hint"] and "blurSrc" in me_diag["actionable"][0]["hint"], me_diag

    bluez_log = (
        '2027-01-01T17:58:15+00:00 host alis[100]:   WARN quickshell.dbus.objectmanager: '
        'Failed to create DBusObjectManagerInterface for "org.bluez" "/" : QDBusError("", "")\n'
    )
    bluez_diag = json.loads(run_logs(["--diagnose", "--json"], stdin_text=bluez_log).stdout)
    assert bluez_diag["healthy"] is True and bluez_diag["actionableGroups"] == 0, bluez_diag
    assert any(n["label"] == "quickshell.bluez-absent" for n in bluez_diag["noise"]), bluez_diag


def test_alis_cli_subcommands() -> None:
    # 1. Per-subcommand --help
    for sub in ("start", "stop", "run", "restart", "kill", "logs", "doctor", "status", "test", "test-local", "ipc"):
        p = run_alis(sub, "--help")
        combined = (p.stdout + "\n" + p.stderr).lower()
        assert p.returncode == 0, f"alis {sub} --help exited {p.returncode}: {p.stdout}\n{p.stderr}"
        assert sub.split("-")[0] in combined or "usage" in combined, combined

    # 2. Global help sanity (no dead docs/IPC.md link, mentions new commands)
    p_help = run_alis("help")
    assert p_help.returncode == 0
    assert "docs/IPC.md" not in p_help.stdout, "alis help still references dead docs/IPC.md"
    for needle in ("status", "test", "logs", "service"):
        assert needle in p_help.stdout, f"alis help missing {needle}"

    # 3. alis status --json
    p_status = run_alis("status", "--json")
    assert p_status.returncode == 0, f"alis status --json failed: {p_status.stdout}\n{p_status.stderr}"
    st = json.loads(p_status.stdout)
    for key in ("version", "commit", "branch", "installMode", "serviceActive", "panelFamily", "companion", "integration", "qtAbiStatus", "qtAbiDetail", "runningBinaryStale", "runningBinaryDetail"):
        assert key in st, f"alis status --json missing key {key!r}: {st}"
    assert isinstance(st["runningBinaryStale"], bool), st

    # 4. alis status --short
    p_short = run_alis("status", "--short")
    assert p_short.returncode == 0 and len(p_short.stdout.strip()) > 0

    # 5. alis test list
    p_tlist = run_alis("test", "list")
    assert p_tlist.returncode == 0, p_tlist.stdout
    for suite in ("quick", "local", "validate", "rust", "qml", "docs", "integration", "companion"):
        assert suite in p_tlist.stdout, f"alis test list missing suite {suite}"

    # 6. Read-only / GC memory IPC calls must not auto-start a stopped shell
    with tempfile.TemporaryDirectory(prefix="alis_no_autostart_") as td:
        td_path = Path(td)
        fake_bin = td_path / "bin"
        fake_bin.mkdir()
        qs_log = td_path / "qs_calls.log"
        fake_qs = fake_bin / "qs"
        fake_qs.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "%s\\n" "$*" >> "{qs_log}"\n'
            'if [[ " $* " == *" list "* ]]; then\n'
            '    printf "No running instances for %s\\n" "${2:-}"\n'
            '    exit 0\n'
            'fi\n'
            'printf "No running instances\\n" >&2\n'
            'exit 1\n',
            encoding="utf-8",
        )
        fake_qs.chmod(0o755)
        iso_env = _clean_env()
        iso_env["ALIS_QS_BIN"] = str(fake_qs)
        iso_env["ALIS_RUNTIME_DIR"] = str(ROOT)
        iso_env["PATH"] = f"{fake_bin}:{iso_env.get('PATH', '')}"
        iso_env["XDG_RUNTIME_DIR"] = str(td_path)
        for fn in ("stats", "reclaim"):
            p_mem = subprocess.run(
                [str(ALIS_CLI), "memory", fn],
                capture_output=True,
                text=True,
                env=iso_env,
                timeout=5,
            )
            assert p_mem.returncode != 0, f"alis memory {fn} unexpectedly succeeded with no instance"
        logged_calls = qs_log.read_text(encoding="utf-8").splitlines()
        assert logged_calls, "stub qs was not invoked"
        for call in logged_calls:
            assert call.startswith("list") or " list" in call or " ipc --any-display call memory " in call, (
                f"alis memory stats/reclaim attempted to auto-start shell or missed headless --any-display: {call!r}"
            )
        assert any(" list --any-display" in call for call in logged_calls), (
            f"headless list_instances must pass --any-display when WAYLAND_DISPLAY is unset: {logged_calls}"
        )
        assert any(" ipc --any-display call memory stats" in call for call in logged_calls), (
            f"headless IPC call must pass --any-display when WAYLAND_DISPLAY is unset: {logged_calls}"
        )

        # When WAYLAND_DISPLAY IS set, --any-display must NOT be passed (preserves display isolation)
        qs_log.unlink()
        disp_env = dict(iso_env, WAYLAND_DISPLAY="wayland-9")
        subprocess.run(
            [str(ALIS_CLI), "memory", "stats"],
            capture_output=True,
            text=True,
            env=disp_env,
            timeout=5,
        )
        disp_calls = qs_log.read_text(encoding="utf-8").splitlines()
        assert disp_calls, "stub qs was not invoked with WAYLAND_DISPLAY set"
        assert all("--any-display" not in call for call in disp_calls), (
            f"--any-display must NOT be passed when WAYLAND_DISPLAY is set: {disp_calls}"
        )
        assert any(" ipc call memory stats" in call for call in disp_calls), disp_calls

        # `alis nexus -- <rel>` and `alis nexus window <f1> <f2>` forward absolute paths via openPath IPC
        nx_qs = td_path / "nx_qs"
        nx_log = td_path / "nx_calls.log"
        nx_qs.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "%s\\n" "$*" >> "{nx_log}"\n'
            'if [[ " $* " == *" list "* ]]; then\n'
            '    printf "Instance 1 (pid: 99999)\\n"\n'
            'fi\n'
            'exit 0\n',
            encoding="utf-8",
        )
        nx_qs.chmod(0o755)
        nx_env = dict(disp_env, ALIS_QS_BIN=str(nx_qs))
        sample_md = td_path / "note #1.md"
        sample_md2 = td_path / "second.md"
        sample_md.write_text("# Sample\n", encoding="utf-8")
        sample_md2.write_text("# Second\n", encoding="utf-8")
        for args in (
            ["nexus", "--", "note #1.md"],
            ["nexus", "window", "note #1.md", "second.md"],
        ):
            res_nx = subprocess.run(
                [str(ALIS_CLI), *args],
                cwd=str(td_path),
                capture_output=True,
                text=True,
                env=nx_env,
                timeout=5,
            )
            assert res_nx.returncode == 0, f"alis {' '.join(args)} failed: {res_nx.stderr}"
        nx_calls = nx_log.read_text(encoding="utf-8").splitlines()
        assert any(f"ipc call nexus openPath {sample_md}" in call for call in nx_calls), nx_calls
        assert any("ipc call nexus openWindow" in call for call in nx_calls), nx_calls
        assert any(f"ipc call nexus openPath {sample_md2}" in call for call in nx_calls), nx_calls

    # 7. scripts/alis must double-fork ensure_systemd_graphical_env before `exec qs` (prevents defunct bash zombie child)
    alis_src = ALIS_CLI.read_text(encoding="utf-8")
    assert "_spawn_detached_systemd_graphical_env()" in alis_src, "missing _spawn_detached_systemd_graphical_env helper"
    assert "ensure_systemd_graphical_env &" not in alis_src, (
        "scripts/alis must not background ensure_systemd_graphical_env directly before exec qs"
    )

    # 8. Freeze-recovery hardening: list_instances/IPC must time out cleanly and kill_shell must escalate to SIGKILL
    with tempfile.TemporaryDirectory(prefix="alis_freeze_recovery_") as td:
        td_path = Path(td)
        cfg_dir = td_path / "cfg"
        cfg_dir.mkdir()
        (cfg_dir / "shell.qml").write_text("//@ pragma ShellId alis\n", encoding="utf-8")
        fake_bin = td_path / "bin"
        fake_bin.mkdir()
        fake_qs = fake_bin / "qs"
        fake_qs.write_text(
            "#!/usr/bin/env bash\n"
            'if [[ " $* " == *" list "* || " $* " == *" ipc "* || " $* " == *" kill"* ]]; then\n'
            "    trap '' TERM\n"
            "    sleep 30\n"
            "    exit 0\n"
            "fi\n"
            "exit 1\n",
            encoding="utf-8",
        )
        fake_qs.chmod(0o755)
        iso_env = _clean_env()
        iso_env["ALIS_QS_BIN"] = str(fake_qs)
        iso_env["ALIS_RUNTIME_DIR"] = str(cfg_dir)
        iso_env["ALIS_QS_LIST_TIMEOUT_SEC"] = "1"
        iso_env["ALIS_QS_KILL_TIMEOUT_SEC"] = "1"
        iso_env["ALIS_IPC_TIMEOUT_SEC"] = "1"
        iso_env["PATH"] = f"{fake_bin}:{iso_env.get('PATH', '')}"

        # 8a. IPC call against a deadlocked qs must time out with exit 124 (never hang)
        p_ipc_to = subprocess.run(
            [str(ALIS_CLI), "ipc", "-c", str(cfg_dir), "dev", "current"],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=6,
        )
        assert p_ipc_to.returncode == 124, (p_ipc_to.returncode, p_ipc_to.stdout, p_ipc_to.stderr)
        assert "timed out" in p_ipc_to.stderr.lower(), p_ipc_to.stderr

        # 8b. list_instances and kill_shell extracted from scripts/alis handle TERM-ignoring processes via timeout + SIGKILL
        fn_end = alis_src.index("\ncommand_name=")
        fn_lib = td_path / "alis_lib.sh"
        fn_lib.write_text(alis_src[:fn_end] + "\n", encoding="utf-8")

        stub_runner = td_path / "qs"
        stub_runner.write_text("#!/usr/bin/env bash\ntrap '' TERM\nwhile true; do sleep 1; done\n", encoding="utf-8")
        stub_runner.chmod(0o755)
        stub_proc = subprocess.Popen([str(stub_runner), "-n", "-p", str(cfg_dir)])
        try:
            iso_env["ALIS_QS_BIN"] = str(stub_runner)
            list_res = subprocess.run(
                ["bash", "-c", f'source "{fn_lib}"\nlist_instances "{cfg_dir}"\nprintf "LIST_DONE\\n"'],
                capture_output=True,
                text=True,
                env=iso_env,
                timeout=6,
            )
            assert list_res.returncode == 0 and "LIST_DONE" in list_res.stdout, list_res.stdout + list_res.stderr

            kill_res = subprocess.run(
                ["bash", "-c", f'source "{fn_lib}"\nkill_shell "{cfg_dir}"\nprintf "KILL_DONE\\n"'],
                capture_output=True,
                text=True,
                env=iso_env,
                timeout=12,
            )
            assert kill_res.returncode == 0 and "KILL_DONE" in kill_res.stdout, kill_res.stdout + kill_res.stderr
            rc = stub_proc.wait(timeout=3)
            assert rc != 0, f"expected TERM-ignoring qs stub to be SIGKILLed, got {rc}"
        finally:
            if stub_proc.poll() is None:
                stub_proc.kill()
                stub_proc.wait(timeout=3)


def test_shell_completions() -> None:
    comp_dir = ROOT / "scripts/completions"
    bash_comp = comp_dir / "alis.bash"
    zsh_comp = comp_dir / "alis.zsh"
    fish_comp = comp_dir / "alis.fish"

    p_b = subprocess.run(["bash", "-n", str(bash_comp)], capture_output=True, text=True)
    assert p_b.returncode == 0, p_b.stderr
    p_f = subprocess.run(["fish", "-n", str(fish_comp)], capture_output=True, text=True)
    assert p_f.returncode == 0, p_f.stderr

    for token in ("status", "test", "--errors", "--summary", "--diagnose", "--since-restart", "--fail-on-error", "--hide-noise"):
        for f in (bash_comp, zsh_comp):
            txt = f.read_text(encoding="utf-8")
            assert token in txt, f"{f.name} missing completion token {token!r}"

    fish_txt = fish_comp.read_text(encoding="utf-8")
    for token in ("status", "test", "-l errors", "-l summary", "-l diagnose", "-l since-restart", "-l fail-on-error", "-l hide-noise"):
        assert token in fish_txt, f"alis.fish missing completion token {token!r}"


def _alis_functions_prefix(root_dir: Path) -> str:
    """Return scripts/alis up to (excluding) top-level CLI dispatch so helpers can be sourced in tests."""
    lines = ALIS_CLI.read_text(encoding="utf-8").splitlines(keepends=True)
    out: list[str] = []
    for line in lines:
        if line == 'command_name="${1:-help}"\n':
            break
        out.append(line)
    assert len(out) < len(lines), "failed to locate CLI dispatch boundary in scripts/alis"
    return "".join(out)


def test_alis_fix_abi_tty_and_fallback() -> None:
    pinned_builder = ROOT / "scripts/lib/quickshell-pinned-build.sh"

    with tempfile.TemporaryDirectory(prefix="alis_fix_abi_test_") as td:
        td_path = Path(td)
        fake_scripts = td_path / "scripts"
        fake_lib = fake_scripts / "lib"
        fake_lib.mkdir(parents=True)
        shutil.copy2(ALIS_CLI, fake_scripts / "alis")
        (fake_scripts / "alis").chmod(0o755)
        for helper in (ROOT / "scripts/lib").glob("*.sh"):
            shutil.copy2(helper, fake_lib / helper.name)

        fn_lib = fake_scripts / "alis_functions.sh"
        fn_lib.write_text(_alis_functions_prefix(td_path), encoding="utf-8")

        # 1. PTY foreground process-group test: timeout --foreground must keep tcgetpgrp(0) == getpgrp()
        master_fd, slave_fd = pty.openpty()

        def _attach_ctty() -> None:
            os.setsid()
            fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)

        pty_script = (
            f'source "{fn_lib}"\n'
            '_alis_exec_rebuild_cmd "python3 -c \'import os; '
            'assert os.tcgetpgrp(0) == os.getpgrp(), (os.tcgetpgrp(0), os.getpgrp())\'"\n'
        )
        proc_pty = subprocess.Popen(
            ["bash", "-c", pty_script],
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            env=_clean_env(),
            preexec_fn=_attach_ctty,
            close_fds=True,
        )
        os.close(slave_fd)
        pty_output = bytearray()
        try:
            while True:
                try:
                    chunk = os.read(master_fd, 4096)
                except OSError:
                    break
                if not chunk:
                    break
                pty_output.extend(chunk)
        finally:
            os.close(master_fd)
        pty_rc = proc_pty.wait(timeout=15)
        assert pty_rc == 0, (
            f"_alis_exec_rebuild_cmd lost controlling-TTY foreground ownership (rc={pty_rc}): "
            f"{pty_output.decode('utf-8', errors='replace')}"
        )

        # 2. Double-space formatting test for _alis_strip_noconfirm
        strip_cmd = (
            f'source "{fn_lib}"\n'
            'printf "%s" "$(_alis_strip_noconfirm '
            '"sudo pacman -Syu --noconfirm quickshell || bash \'/x/quickshell-pinned-build.sh\' --arch-pkg --noconfirm")"'
        )
        p_strip = subprocess.run(
            ["bash", "-c", strip_cmd],
            capture_output=True,
            text=True,
            env=_clean_env(),
            timeout=10,
        )
        assert p_strip.returncode == 0, p_strip.stderr
        assert p_strip.stdout == "sudo pacman -Syu quickshell || bash '/x/quickshell-pinned-build.sh' --arch-pkg", (
            f"unexpected _alis_strip_noconfirm output: {p_strip.stdout!r}"
        )

        # 3. Arch mirror-lag fallback test via full CLI (`alis doctor --fix-abi --noninteractive`)
        fake_bin = td_path / "bin"
        fake_bin.mkdir()
        calls_log = td_path / "calls.log"
        qs_fixed = td_path / "qs_fixed"

        fake_qs = fake_bin / "qs"
        fake_qs.write_text(
            "#!/usr/bin/env bash\n"
            f'if [[ -f "{qs_fixed}" ]]; then\n'
            '    echo "Quickshell 0.3.2"\n'
            "else\n"
            '    echo "Quickshell built against Qt 6.12.0 but system has Qt 6.12.1"\n'
            "fi\n"
            "exit 0\n",
            encoding="utf-8",
        )
        fake_qs.chmod(0o755)

        fake_pacman = fake_bin / "pacman"
        fake_pacman.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "pacman %s\\n" "$*" >> "{calls_log}"\n'
            'if [[ "${1:-}" == "-Qi" && "${2:-}" == "quickshell" ]]; then exit 0; fi\n'
            'if [[ "${1:-}" == "-Qi" || "${1:-}" == "-Qm" ]]; then exit 1; fi\n'
            "exit 0\n",
            encoding="utf-8",
        )
        fake_pacman.chmod(0o755)

        fake_sudo = fake_bin / "sudo"
        fake_sudo.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "sudo %s\\n" "$*" >> "{calls_log}"\n'
            'exec "$@"\n',
            encoding="utf-8",
        )
        fake_sudo.chmod(0o755)

        fake_builder = fake_lib / "quickshell-pinned-build.sh"
        fake_builder.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "pinned-builder %s\\n" "$*" >> "{calls_log}"\n'
            f'touch "{qs_fixed}"\n'
            "exit 0\n",
            encoding="utf-8",
        )
        fake_builder.chmod(0o755)

        for d in ("home", "cache", "config", "run"):
            (td_path / d).mkdir()

        iso_env = _clean_env()
        iso_env["HOME"] = str(td_path / "home")
        iso_env["XDG_CACHE_HOME"] = str(td_path / "cache")
        iso_env["XDG_CONFIG_HOME"] = str(td_path / "config")
        iso_env["XDG_RUNTIME_DIR"] = str(td_path / "run")
        iso_env["ALIS_QS_BIN"] = str(fake_qs)
        iso_env["PATH"] = f"{fake_bin}:{iso_env.get('PATH', '')}"

        p_fallback = subprocess.run(
            ["bash", str(fake_scripts / "alis"), "doctor", "--fix-abi", "--noninteractive"],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=20,
        )
        assert p_fallback.returncode == 0, (
            f"alis doctor --fix-abi fallback failed ({p_fallback.returncode}): "
            f"{p_fallback.stdout}\n{p_fallback.stderr}"
        )
        logged = calls_log.read_text(encoding="utf-8").splitlines()
        sudo_idx = next((i for i, line in enumerate(logged) if line == "sudo pacman -Syu --noconfirm quickshell"), None)
        builder_idx = next(
            (i for i, line in enumerate(logged) if line == "pinned-builder --arch-pkg --noconfirm"),
            None,
        )
        assert sudo_idx is not None, f"primary pacman upgrade did not run: {logged}"
        assert builder_idx is not None and builder_idx > sudo_idx, (
            f"pinned builder fallback did not run after mirror-lag pacman: {logged}"
        )
        assert "ABI mismatch is resolved" in p_fallback.stderr, p_fallback.stderr

        # 4. Stale local binary short-circuit test must NOT run pinned builder fallback
        calls_log.unlink(missing_ok=True)
        qs_fixed.unlink(missing_ok=True)
        stale_script = (
            f'source "{fn_lib}"\n'
            'script_dir="' + str(fake_scripts) + '"\n'
            '_alis_detect_stale_local_qs() { printf "/usr/local/bin/qs"; return 0; }\n'
            '_alis_run_quickshell_rebuild noninteractive\n'
        )
        p_stale = subprocess.run(
            ["bash", "-c", stale_script],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=20,
        )
        assert p_stale.returncode == 1, f"expected rc=1 for stale local binary, got {p_stale.returncode}: {p_stale.stderr}"
        stale_calls = calls_log.read_text(encoding="utf-8").splitlines() if calls_log.exists() else []
        assert not any(line.startswith("pinned-builder") for line in stale_calls), (
            f"pinned builder fallback must not run when stale local qs is detected: {stale_calls}"
        )
        assert "Stale local binary detected: /usr/local/bin/qs" in p_stale.stderr, p_stale.stderr

        # 4b. Locally built Alis pinned quickshell classifies as arch-aur-foreign:quickshell and routes
        # directly to quickshell-pinned-build.sh (skipping sudo pacman -Syu)
        calls_log.unlink(missing_ok=True)
        qs_fixed.unlink(missing_ok=True)
        fake_pacman.write_text(
            "#!/usr/bin/env bash\n"
            f'printf "pacman %s\\n" "$*" >> "{calls_log}"\n'
            'if [[ "${1:-}" == "-Qi" && "${2:-}" == "quickshell" ]]; then\n'
            '    printf "Name            : quickshell\\nVersion         : 0.3.2-99.1\\nDescription     : Pinned Quickshell runtime for Alis (built against host Qt6)\\n"\n'
            '    exit 0\n'
            'fi\n'
            'if [[ "${1:-}" == "-Qi" || "${1:-}" == "-Qm" ]]; then exit 1; fi\n'
            "exit 0\n",
            encoding="utf-8",
        )
        fake_pacman.chmod(0o755)
        p_pinned = subprocess.run(
            ["bash", str(fake_scripts / "alis"), "doctor", "--fix-abi", "--noninteractive"],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=20,
        )
        assert p_pinned.returncode == 0, (
            f"pinned quickshell fix-abi failed ({p_pinned.returncode}): {p_pinned.stdout}\n{p_pinned.stderr}"
        )
        pinned_calls = calls_log.read_text(encoding="utf-8").splitlines()
        assert any(line == "pinned-builder --arch-pkg --noconfirm" for line in pinned_calls), (
            f"pinned quickshell did not route to pinned builder: {pinned_calls}"
        )
        assert not any(line.startswith("sudo pacman -Syu") for line in pinned_calls), (
            f"pinned quickshell must skip sudo pacman -Syu: {pinned_calls}"
        )

        # 4c. Running process whose binary was replaced on disk (/proc/<pid>/exe ends with " (deleted)")
        # is detected cleanly by _alis_running_qs_deleted_exe
        sleep_src = shutil.which("sleep")
        assert sleep_src, "sleep binary required for (deleted) /proc/<pid>/exe test"
        ephemeral_bin = td_path / "ephemeral_qs"
        shutil.copy2(sleep_src, ephemeral_bin)
        ephemeral_bin.chmod(0o755)
        ephemeral_proc = subprocess.Popen([str(ephemeral_bin), "30"])
        try:
            ephemeral_bin.unlink()
            del_script = (
                f'source "{fn_lib}"\n'
                f'_alis_running_qs_deleted_exe "{ephemeral_proc.pid}"\n'
                'printf "rc=$? pid=%s exe=%s\\n" "$_alis_deleted_qs_pid" "$_alis_deleted_qs_exe"\n'
            )
            p_del = subprocess.run(
                ["bash", "-c", del_script],
                capture_output=True,
                text=True,
                env=_clean_env(),
                timeout=10,
            )
            assert p_del.returncode == 0, p_del.stderr
            assert f"pid={ephemeral_proc.pid}" in p_del.stdout and "(deleted)" in p_del.stdout, p_del.stdout
        finally:
            ephemeral_proc.terminate()
            ephemeral_proc.wait(timeout=5)

    # 5. quickshell-pinned-build.sh dry-run & repeated-rebuild flags contract
    p_dry = subprocess.run(
        ["bash", str(pinned_builder), "--arch-pkg", "--dry-run"],
        capture_output=True,
        text=True,
        env=_clean_env(),
        timeout=15,
    )
    assert p_dry.returncode == 0 and "DRY_RUN_OK" in p_dry.stdout, (
        f"pinned builder dry-run failed ({p_dry.returncode}): {p_dry.stdout}\n{p_dry.stderr}"
    )
    builder_src = pinned_builder.read_text(encoding="utf-8")
    assert "makepkg_flags=(-si)" in builder_src, "quickshell-pinned-build.sh must use makepkg_flags=(-si)"
    assert "makepkg_flags=(-si --needed)" not in builder_src, (
        "quickshell-pinned-build.sh must not pass --needed (skips repeated ABI rebuilds)"
    )
    assert "pkgrel=99.1" in builder_src, "quickshell-pinned-build.sh must use valid integer[.integer] pkgrel=99.1"
    assert "pkgrel=99alis1" not in builder_src, "quickshell-pinned-build.sh must not use invalid pkgrel=99alis1"


def test_setup_status_boot_timing_and_headless_guard() -> None:
    setup_src = (ROOT / "setup").read_text(encoding="utf-8")

    # 1. Every `qs -p "$resolved_runtime_dir" list` in setup must forward headless --any-display
    raw_list_calls = re.findall(r'qs -p "\$resolved_runtime_dir" list[^\n]*', setup_src)
    assert len(raw_list_calls) >= 3, f"expected >=3 qs list checks in setup, found {raw_list_calls}"
    for call in raw_list_calls:
        assert '"${qs_list_extra[@]}"' in call, f"setup qs list call missing headless --any-display guard: {call}"

    # 2. Extract and run the exact qs_delta_ms clock-skew logic from setup
    m = re.search(
        r'(    if \(\( coherent \)\) && \[\[ "\$qs_start_ms" -gt 0 && "\$service_start_ms" -gt 0 \]\]; then\n'
        r'.*?\n    fi\n)',
        setup_src,
        re.S,
    )
    assert m, "could not locate qs_delta_ms block in setup"
    snippet = m.group(1)

    def eval_delta(service_start_ms: int, qs_start_ms: int, service_mono_ms: int, qs_mono_ms: int) -> str:
        origin = min(service_start_ms, qs_start_ms)
        script = (
            "coherent=1\n"
            f"service_start_ms={service_start_ms}\n"
            f"qs_start_ms={qs_start_ms}\n"
            f"service_mono_ms={service_mono_ms}\n"
            f"qs_mono_ms={qs_mono_ms}\n"
            f"origin={origin}\n"
            '_fmt_ms() { local ms=$1; if [[ "$ms" -lt 0 ]]; then printf -- "—"; return; fi; '
            'if [[ "$ms" -ge 1000 ]]; then printf "%d.%02ds" "$((ms/1000))" "$(((ms%1000)/10))"; else printf "%dms" "$ms"; fi; }\n'
            'tui_table_row() { printf "%s\\n" "$2"; }\n'
            "run_block() {\n"
            + snippet
            + "}\nrun_block\n"
        )
        res = subprocess.run(["bash", "-c", script], capture_output=True, text=True, check=True, timeout=10)
        return res.stdout.strip()

    assert eval_delta(1_700_000_000_000, 1_700_000_000_500, 37_034_431, 37_034_571) == "140ms"
    assert eval_delta(1_700_000_000_000, 1_700_000_000_300, 37_034_431, 37_034_429) == "0ms"
    # 1-hour suspend before service start skews CLOCK_BOOTTIME (/proc/pid/stat) vs CLOCK_MONOTONIC
    assert eval_delta(1_700_000_000_000, 1_700_000_000_450, 37_034_431, 40_634_551) == "450ms"


def test_alis_status_systemd_property_order_invariance() -> None:
    """systemd 257 (Debian 13) returns MainPID before ActiveState; key=value parsing stays invariant."""
    with tempfile.TemporaryDirectory(prefix="alis_sd_order_") as td:
        fake_bin = Path(td) / "bin"
        fake_bin.mkdir()
        fake_systemctl = fake_bin / "systemctl"
        fake_systemctl.write_text(
            "#!/usr/bin/env bash\n"
            'if [[ " $* " == *" show "* ]]; then\n'
            '    printf "MainPID=75903\\nActiveState=active\\n"\n'
            '    exit 0\n'
            'fi\n'
            'exit 0\n',
            encoding="utf-8",
        )
        fake_systemctl.chmod(0o755)
        iso_env = _clean_env()
        iso_env["ALIS_RUNTIME_DIR"] = str(ROOT)
        iso_env["PATH"] = f"{fake_bin}:{iso_env.get('PATH', '')}"
        p_json = subprocess.run(
            [str(ALIS_CLI), "status", "--json"],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=10,
        )
        assert p_json.returncode == 0, p_json.stderr
        doc = json.loads(p_json.stdout)
        assert doc["serviceActive"] == "active", doc
        assert str(doc["servicePid"]) == "75903", doc
        p_short = subprocess.run(
            [str(ALIS_CLI), "status", "--short"],
            capture_output=True,
            text=True,
            env=iso_env,
            timeout=10,
        )
        assert p_short.returncode == 0, p_short.stderr
        assert "● active" in p_short.stdout and "pid=75903" in p_short.stdout, p_short.stdout


def main() -> int:
    test_logs_parsing_filtering_and_formats()
    test_modern_parsers_and_diagnose()
    test_alis_cli_subcommands()
    test_shell_completions()
    test_alis_fix_abi_tty_and_fallback()
    test_setup_status_boot_timing_and_headless_guard()
    test_alis_status_systemd_property_order_invariance()
    print("PASS test-alis-logs-and-cli (logs parser/filters/diagnose/json/summary, alis status/test/fix-abi/pty/--help, bash/zsh/fish completions)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
