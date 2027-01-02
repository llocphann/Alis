#!/usr/bin/env python3
"""Parser fallback rejects syntax diagnostics even if qmllint exits zero,
and guards all Alis QML against Qt 6.8-incompatible Process.environment bindings."""
from pathlib import Path
import importlib.util
import os
import re
import tempfile

root = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("qml_check", root / "scripts/lib/qml-syntax-check.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
with tempfile.TemporaryDirectory() as directory:
    stage = Path(directory)
    parser = stage / "qmlformat"
    linter = stage / "qmllint"
    fixture = stage / "Fixture.qml"
    fixture.write_text("import QtQuick\nQtObject { property string id: \"\" }\n")
    parser.write_text("#!/bin/sh\nexit 1\n")
    linter.write_text('''#!/usr/bin/env python3
import json,os,sys
if '--version' in sys.argv:
    print('qmllint 6.11.2'); raise SystemExit(0)
mode = os.environ['ALIS_PARSER_FIXTURE']
warning = {'id':'syntax','type':'warning'} if mode == 'syntax' else {'id':'unused-imports','type':'info'}
print(json.dumps({'files':[{'filename':sys.argv[-1],'success':mode == 'valid','warnings':[warning]}]}))
''')
    parser.chmod(0o755); linter.chmod(0o755)
    for mode in ("valid", "syntax", "failed"):
        os.environ["ALIS_PARSER_FIXTURE"] = mode
        assert module.check(str(parser), str(fixture)) == (mode == "valid")
    parser.write_text("#!/bin/sh\nexit 0\n")
    assert module.check(str(parser), str(fixture))
    del os.environ["ALIS_PARSER_FIXTURE"]

# Qt 6.8.2 rejects JS object assignment to Quickshell Process.environment
# ("Cannot assign QJSValue to QVariantHash"). Keep zero hits across all QML,
# including single-line `Process { environment: ({...}) }` declarations.
env_assign_re = re.compile(r"(\.environment\s*=|(?:^|[;{])\s*environment\s*:)")
_ignored_dirs = {".git", "target", "node_modules", "__pycache__"}
qml_files = sorted(
    p for p in root.rglob("*.qml")
    if not any(part in _ignored_dirs for part in p.relative_to(root).parts)
)

offenders = []
for qml_path in qml_files:
    for lineno, line in enumerate(qml_path.read_text(encoding="utf-8").splitlines(), start=1):
        if env_assign_re.search(line):
            offenders.append(f"{qml_path.relative_to(root)}:{lineno}: {line.strip()}")

assert not offenders, "Qt 6.8 Process.environment regression(s) found:\n" + "\n".join(offenders)
print(
    f"ok - Qt syntax diagnostics are authoritative over formatter round-trip and exit status "
    f"(+ 0 Process.environment assignments across {len(qml_files)} QML files)"
)
