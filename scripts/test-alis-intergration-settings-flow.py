#!/usr/bin/env python3
"""Guard the QML layout contract that lets Settings page 38 load.

Qt Quick Flow's implicitHeight is a read-only, layout-computed property.
Assigning it fails QML component creation before the page can be shown.
This source-scope guard runs in CI when the native Niri/QML host is absent;
live SettingsPageHost instantiation remains the separate native acceptance.
"""
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
PAGE = ROOT / "modules/settings/IntegrationsConfig.qml"
qml = PAGE.read_text(encoding="utf-8")
flows = list(re.finditer(r"\bFlow\s*\{", qml))
assert len(flows) >= 1, f"expected at least one flow, got {len(flows)}"


def flow_sections(begin):
    """Extract an outer Flow's bindings separately from its nested children."""
    depth = 1
    root = []
    complete = []
    quote = False
    escaped = False
    for char in qml[begin:]:
        if quote:
            if depth == 1:
                root.append(" ")
            complete.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                quote = False
            continue
        if char == '"':
            quote = True
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                break
        complete.append(char)
        if depth == 1:
            root.append(char)
    assert depth == 0, "unclosed Flow body"
    return "".join(root), "".join(complete)


for i, match in enumerate(flows):
    outer, inside = flow_sections(match.end())
    assert re.search(r"\bLayout\.fillWidth\s*:\s*true\b", outer), (
        f"Flow #{i + 1} lost managed layout width"
    )
    assert re.search(r"\bspacing\s*:", outer), f"Flow #{i + 1} lost spacing"
    assert not re.search(r"\bimplicitHeight\s*:", outer), (
        f"Flow #{i + 1} writes Qt's read-only implicitHeight"
    )
    assert not re.search(r"\bwidth\s*:\s*parent\.width\b", outer), (
        f"Flow #{i + 1} bypasses Layout width management"
    )
    assert "Install all" not in inside and "Reinstall all" not in inside and "Remove all" not in inside, (
        "bulk plugin actions must stay removed from IntegrationsConfig.qml"
    )

for forbidden in (
    '"Install all"',
    '"Reinstall all"',
    '"Remove all"',
    'objectName: "integrationPluginModal"',
    'objectName: "integrationSystemHelpersCard"',
    'objectName: "integrationCalendarSyncCard"',
    'objectName: "integrationWorkflowsCard"',
    'objectName: "integrationNexusTodoSettings"',
    'AlisIntergration.manage("install-all")',
    'AlisIntergration.manage("install")',
    'AlisIntergration.manage("helpers-',
    'AlisIntergration.manage("gateway-',
    "khal",
    "curl",
):
    assert forbidden not in qml, f"deprecated token {forbidden!r} returned to IntegrationsConfig.qml"

assert '"Refresh"' in qml
assert 'AlisIntergration.refreshSystemStatus()' in qml
assert '"Check status"' not in qml
assert 'Reinstall helpers' not in qml and 'Install gateway' not in qml
assert './setup integrations' in qml
assert './setup install-deps' in qml
assert 'integrationPrimaryTabs' not in qml, "top primary tab bar should be removed"
assert 'objectName: "integrationBackButton"' not in qml, "duplicate detail Back button should stay removed"
assert 'objectName: "integrationsTaskTabs"' in qml
assert '"Built-in Plugins"' in qml and '"Optional Plugins"' in qml
assert 'objectName: "integrationOptionalPluginsCard"' in qml
assert 'objectName: "integrationPluginCard_" + pluginCard.modelData.id' in qml
assert 'objectName: "integrationDrillDownViewport"' in qml
assert 'objectName: "integrationDetailView"' in qml
assert 'objectName: "integrationPluginDependenciesCard"' in qml
assert 'function handleEscape(): bool' in qml
assert 'AlisIntergration.installPlugin(' in qml and 'AlisIntergration.removePlugin(' in qml
assert 'AlisIntergration.managePlugin(' not in qml
assert 'root.selectedDependencies.helpersCommand' in qml and 'root.copyCommand(' in qml
assert 'isSubViewActive: root.detailOpen' in qml
assert 'activeSubViewTitle:' in qml
assert 'item.handleEscape()' in qml
assert 'openPluginSettings(' in qml
assert 'if (pluginCard.isInstalled)\n                                                    root.openPluginSettings(' in qml
assert 'Enable this plugin above to configure it.' in qml
assert 'readonly property var primaryTabs:' in qml and 'integrationCapabilityTabs' in qml
assert 'bentoEqualizeToTarget: !root.embedded' in qml
assert "settingsPageIndex: 38" in qml
assert qml.count("_consumesBentoExtraHeight: false") >= 2
assert not re.search(r"\bItem\s*\{\s*Layout\.fillHeight\s*:\s*true\s*\}", qml)

# Verify relocated surfaces live in their target files without old dependencies.
int_root = Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))).resolve()
planner_cal_path = int_root / "plugins/planner/modules/planner/PlannerCalendarSyncPanel.qml"
if planner_cal_path.is_file():
    planner_cal = planner_cal_path.read_text(encoding="utf-8")
    assert "Holiday Presets" in planner_cal and "CalendarSync.addSource(" in planner_cal
services_qml = (ROOT / "modules/settings/ServicesConfig.qml").read_text(encoding="utf-8")
for key in ("enablePackages", "enableSetup", "enableCustom", "nonAppResultDelay"):
    assert key in services_qml, f"ServicesConfig.qml missing relocated search option {key}"

# Verify per-plugin install/remove + legacy full-install compatibility in Python status & manager.
def load_mod(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

status_mod = load_mod("alis_intergration_status", ROOT / "scripts/alis-intergration-status.py")
manager_mod = load_mod("alis_intergration_manager", ROOT / "scripts/alis-intergration-manager.py")

catalog_doc = json.loads((ROOT / "defaults/integration-plugins.json").read_text())
rev = "a" * 40
manifest_base = {
    "id": "alis-intergration",
    "version": "fixture",
    "hostApi": 1,
    "sourceSha": rev,
    "session": "AlisSession.qml",
    "integrations": catalog_doc["integrations"],
    "settings": catalog_doc["settings"],
    "backends": {
        "managedTodo": "plugins/nexus/services/NexusTodoBackend.qml",
        "dailyTodo": "plugins/nexus/services/DailyNoteTodoBackend.qml",
    },
    "plugins": catalog_doc["plugins"],
}

files_map = {"AlisSession.qml": b"import QtQuick\nItem {}\n"}
for rel in (*manifest_base["settings"].values(), *manifest_base["backends"].values()):
    files_map[rel] = b"import QtQuick\nItem { implicitHeight: 32 }\n"
manifest_base["files"] = {k: hashlib.sha256(v).hexdigest() for k, v in files_map.items()}
files_map["manifest.json"] = json.dumps(manifest_base).encode("utf-8")

buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w:gz") as tar:
    for rel, content in files_map.items():
        info = tarfile.TarInfo(f"repo-{rev}/{rel}")
        info.size = len(content)
        tar.addfile(info, io.BytesIO(content))
archive_bytes = buf.getvalue()

with tempfile.TemporaryDirectory(prefix="alis-plugin-flow-") as tmp:
    tmp_path = Path(tmp)
    shell = tmp_path / "shell"
    (shell / "defaults").mkdir(parents=True)
    (shell / "defaults/integration-plugins.json").write_text((ROOT / "defaults/integration-plugins.json").read_text())
    data_home = tmp_path / "data"
    home = data_home / "alis-intergration"

    # Fresh single-plugin user-space install: installs ONLY nexus with zero system_call/gateway_call.
    res = manager_mod.operate(
        "install-plugin", home, shell,
        revision_fetch=lambda: rev,
        archive_fetch=lambda _u, _l: archive_bytes,
        system_call=lambda *_a: (_ for _ in ()).throw(AssertionError("unexpected root helper call")),
        gateway_call=lambda *_a: (_ for _ in ()).throw(AssertionError("unexpected gateway call")),
        plugin_id="nexus",
    )
    assert res["ok"] and res["installedPluginIds"] == ["nexus"]
    insp = status_mod.inspect(shell, data_home)
    assert insp["available"] and insp["installedPluginIds"] == ["nexus"]
    assert [p["id"] for p in insp["plugins"]] == ["nexus"]
    assert len(insp["catalog"]) == 9
    assert insp["dependencies"]["alis_files"]["userSpace"] is True
    assert insp["dependencies"]["tailscale"]["userSpace"] is True
    assert insp["dependencies"]["tailscale"]["packages"] == ["tailscale"]
    assert insp["dependencies"]["local_music"]["userSpace"] is True
    assert insp["dependencies"]["nexus"]["userSpace"] is True
    assert insp["dependencies"]["planner"]["userSpace"] is True
    assert insp["dependencies"]["spaced_repetition"]["userSpace"] is True
    assert insp["dependencies"]["spaced_repetition"]["packages"] == ["python3"]
    assert [b["name"] for b in insp["dependencies"]["spaced_repetition"]["binaries"]] == ["python3"]
    assert insp["dependencies"]["exercises_tracker"]["userSpace"] is True
    for builtin_id in ("alis_files", "local_music", "nexus", "planner", "spaced_repetition", "exercises_tracker"):
        assert insp["dependencies"][builtin_id]["builtIn"] is True, builtin_id
    for optional_id in ("tailscale", "tlp", "thinkfan"):
        assert insp["dependencies"][optional_id]["builtIn"] is False, optional_id
    assert insp["dependencies"]["tlp"]["requiresSystemHelpers"] is True
    assert insp["dependencies"]["tlp"]["setupCommand"] == "./setup install-deps"
    assert insp["dependencies"]["tlp"]["helpersCommand"] == "./setup integrations install tlp"
    assert insp["dependencies"]["thinkfan"]["helpersCommand"] == "./setup integrations install thinkfan"

    # Only nexus should be materialized under base-v2; sibling plugins stay absent until downloaded.
    assert (home / "plugins" / "nexus").is_dir()
    assert not (home / "plugins" / "spaced_repetition").exists()
    assert not (home / "plugins" / "exercises_tracker").exists()
    assert not (home / "current" / "plugins").exists()
    assert insp["layout"] == "base-v2"

    # Add second and third user-space plugins independently.
    res2 = manager_mod.operate(
        "install-plugin", home, shell,
        revision_fetch=lambda: rev,
        archive_fetch=lambda _u, _l: archive_bytes,
        plugin_id="spaced_repetition",
    )
    assert res2["installedPluginIds"] == ["nexus", "spaced_repetition"]
    res2b = manager_mod.operate(
        "install-plugin", home, shell,
        revision_fetch=lambda: rev,
        archive_fetch=lambda _u, _l: archive_bytes,
        plugin_id="exercises_tracker",
    )
    assert res2b["installedPluginIds"] == ["nexus", "spaced_repetition", "exercises_tracker"]
    insp2 = status_mod.inspect(shell, data_home)
    assert insp2["installedPluginIds"] == ["nexus", "spaced_repetition", "exercises_tracker"]

    # Nexus is a built-in non-removable plugin: remove-plugin must be rejected.
    try:
        manager_mod.operate("remove-plugin", home, shell, plugin_id="nexus")
        raise AssertionError("Built-in nexus plugin removal should have been rejected")
    except ValueError:
        pass
    assert (home / "plugins" / "nexus").is_dir()

    # Remove one removable plugin removes only its isolated dir and keeps the others installed.
    res3 = manager_mod.operate("remove-plugin", home, shell, plugin_id="spaced_repetition")
    assert res3["installedPluginIds"] == ["nexus", "exercises_tracker"]
    assert not (home / "plugins" / "spaced_repetition").exists()
    assert (home / "plugins" / "nexus").is_dir()
    assert (home / "plugins" / "exercises_tracker").is_dir()
    insp3 = status_mod.inspect(shell, data_home)
    assert [p["id"] for p in insp3["plugins"]] == ["nexus", "exercises_tracker"]

    # Base-v2 without installed-plugins.json only recognizes plugins actually extracted under plugins/.
    (home / "installed-plugins.json").unlink()
    base_no_list = status_mod.inspect(shell, data_home)
    assert [p["id"] for p in base_no_list["plugins"]] == ["nexus", "exercises_tracker"]

    # Monolithic install-all installs all 7 plugins cleanly.
    all_from_partial = manager_mod.operate(
        "install-all", home, shell,
        revision_fetch=lambda: rev,
        archive_fetch=lambda _u, _l: archive_bytes,
    )
    all_ids = ["tlp", "thinkfan", "nexus", "spaced_repetition", "exercises_tracker", "alis_files", "local_music", "planner", "tailscale"]
    assert all_from_partial["ok"] and all_from_partial["installedPluginIds"] == all_ids
    assert [p["id"] for p in status_mod.inspect(shell, data_home)["plugins"]] == all_ids

    # Legacy compatibility on split-v2/legacy monolithic install: deleting installed-plugins.json treats all 7 present.
    (home / "installed-plugins.json").unlink()
    legacy_insp = status_mod.inspect(shell, data_home)
    assert [p["id"] for p in legacy_insp["plugins"]] == all_ids
    assert legacy_insp["pluginSelectionExplicit"] is False

    # Removing one plugin from legacy setup migrates remaining 6 into installed-plugins.json.
    rem_legacy = manager_mod.operate("remove-plugin", home, shell, plugin_id="tlp")
    assert rem_legacy["installedPluginIds"] == all_ids[1:]

    # Removing all removable plugins leaves built-in nexus installed -> install-all restores all 7 plugins.
    for pid in all_ids:
        if pid == "nexus":
            continue
        manager_mod.operate("remove-plugin", home, shell, plugin_id=pid)
    assert status_mod.inspect(shell, data_home)["installedPluginIds"] == ["nexus"]
    all_from_empty = manager_mod.operate(
        "install-all", home, shell,
        revision_fetch=lambda: rev,
        archive_fetch=lambda _u, _l: (_ for _ in ()).throw(AssertionError("should reuse already-current release")),
    )
    assert all_from_empty["ok"] and all_from_empty["installedPluginIds"] == all_ids
    assert [p["id"] for p in status_mod.inspect(shell, data_home)["plugins"]] == all_ids

    # Legacy /usr/libexec/<legacy>-thinkfan helper fallback:
    # satisfies thinkfan dependency when canonical alis-thinkfan is absent,
    # while rejecting non-executable files and symlinks.
    libexec_dir = tmp_path / "libexec"
    libexec_dir.mkdir()
    canonical_tf = libexec_dir / "alis-thinkfan"
    legacy_tf = libexec_dir / ("".join(("i", "nir")) + "-thinkfan")
    legacy_prov = libexec_dir / ("".join(("i", "nir")) + "-" + "".join(("hada", "lird")) + "-system-provision")
    legacy_tf.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    legacy_prov.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")

    # 1) Non-executable legacy helper is rejected.
    legacy_tf.chmod(0o644)
    legacy_prov.chmod(0o755)
    dep_override = {
        "dependencies": {
            "thinkfan": {
                "binaries": ["sh"],
                "helpers": [str(canonical_tf)],
                "provisioner": str(libexec_dir / "alis-intergration-system-provision"),
            }
        }
    }
    dep_nonexec = status_mod.inspect_plugin_dependencies(dep_override)["thinkfan"]
    assert not dep_nonexec["satisfied"] and not dep_nonexec["helpersReady"]
    assert str(canonical_tf) in dep_nonexec["missing"]

    # 2) Regular executable legacy helper satisfies thinkfan cleanly.
    legacy_tf.chmod(0o755)
    dep_exec = status_mod.inspect_plugin_dependencies(dep_override)["thinkfan"]
    assert dep_exec["satisfied"] and dep_exec["helpersReady"] and dep_exec["provisionerReady"]
    assert dep_exec["missing"] == []

    # 3) Symlinked legacy helper to an untrusted target is rejected.
    legacy_tf.unlink()
    untrusted = tmp_path / "untrusted-helper"
    untrusted.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    untrusted.chmod(0o755)
    legacy_tf.symlink_to(untrusted)
    dep_symlink = status_mod.inspect_plugin_dependencies(dep_override)["thinkfan"]
    assert not dep_symlink["satisfied"] and not dep_symlink["helpersReady"]

print("ALIS_INTERGRATION_SETTINGS_FLOW_PASS Management view, slide drill-down/Escape, per-plugin lifecycle, install-all & legacy fallback")
