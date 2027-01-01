#!/usr/bin/env bash
# Qualify actual adapter migration before Config.ready and persisted preferences.
set -euo pipefail
repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
if ! command -v qs >/dev/null; then printf 'SKIP: style adapter (Quickshell unavailable)\n'; exit 0; fi
python3 - "$repo_root" <<'PY'
import json, os, pathlib, subprocess, sys, tempfile, time
repo=pathlib.Path(sys.argv[1])
for family in ('ii','waffle','abyss'):
    with tempfile.TemporaryDirectory(prefix='alis-style-adapter-') as directory:
        root=pathlib.Path(directory)
        for entry in ('modules','services','GlobalStates.qml','qmldir','assets','scripts','defaults','translations'):
            (root/entry).symlink_to(repo/entry)
        config=root/'config/alis/config.json';config.parent.mkdir(parents=True)
        old={'panelFamily':family,'enabledPanels':['iiBar','iiCheatsheet','wBar'],
             'knownPanels':['iiDock','iiBar','iiCheatsheet','wBar'],'visitedPanelFamilies':[family],
             'dock':{'iconSize':43},'waffles':{'widgetsPanel':{'weatherHideLocation':True}},'customExample':{'keep':'unchanged'}}
        config.write_text(json.dumps(old))
        (root/'shell.qml').write_text('''//@ pragma ShellId alis-style-adapter-test
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
ShellRoot {
    property bool firstReady: false
    property bool firstReadyMigrated: false
    Connections {
        target: Config
        function onReadyChanged() {
            if(Config.ready && !firstReady) {
                firstReady=true
                firstReadyMigrated=Config.options.panelStyleVersion===2 && Config.options.panelFamily==="abyss"
            }
        }
    }
    IpcHandler {
        target: "migrationProbe"
        function snapshot(): string {
            return JSON.stringify({ready:Config.ready,firstReadyMigrated:firstReadyMigrated,
                family:Config.options.panelFamily,version:Config.options.panelStyleVersion,
                enabled:Array.from(Config.options.enabledPanels),known:Array.from(Config.options.knownPanels),
                hideLocation:Boolean(Config.options.bar.weather.hideLocation),
                iconSize:Config.options.dock.iconSize})
        }
    }
}
''')
        env=os.environ.copy()
        for key in ('QS_CONFIG_PATH','QS_CONFIG_NAME','QS_MANIFEST','WAYLAND_DISPLAY','DISPLAY'):
            env.pop(key,None)
        env.update(QT_QPA_PLATFORM='offscreen',LC_ALL='C.UTF-8',XDG_CONFIG_HOME=str(root/'config'),
                   XDG_STATE_HOME=str(root/'state'),XDG_CACHE_HOME=str(root/'cache'))
        with (root/'runtime.log').open('w') as log:
            process=subprocess.Popen(['qs','-p',str(root),'--no-color'],env=env,stdout=log,stderr=log)
            try:
                deadline=time.monotonic()+6
                while True:
                    try:
                        data=json.loads(subprocess.check_output(['qs','ipc','--pid',str(process.pid),'call',
                            'migrationProbe','snapshot'],env=env,stderr=subprocess.DEVNULL,text=True,timeout=2))
                        if data['ready']: break
                    except (subprocess.CalledProcessError,json.JSONDecodeError): pass
                    assert time.monotonic()<deadline,(root/'runtime.log').read_text()
                    time.sleep(.02)
                assert data['firstReadyMigrated'],data
                assert data['family']=='abyss',data
                assert data['version']==2 and data['iconSize']==43 and data['hideLocation'] is True,data
                assert 'abyssBar' in data['enabled'] and 'abyssDock' not in data['enabled'],data
                assert 'abyssDock' in data['known'] and 'wBar' not in data['enabled'] and 'wBar' not in data['known'] and 'iiCheatsheet' in data['enabled'],data
                while json.loads(config.read_text()).get('panelStyleVersion')!=2:
                    assert time.monotonic()<deadline,'migration was not persisted'
                    time.sleep(.02)
                saved=json.loads(config.read_text())
                assert 'waffles' not in saved, saved
                assert saved['customExample']==old['customExample'] and saved['dock']['iconSize']==43,saved
                config.write_text(json.dumps(saved))
                time.sleep(.15)
                assert json.loads(config.read_text())==saved,'reloading must not change migrated preferences'
            finally:
                process.terminate()
                try: process.wait(timeout=3)
                except subprocess.TimeoutExpired: process.kill();process.wait()
print('PASS: adapter migrates before ready, strips retired Waffle state, migrates weatherHideLocation, preserves disabled panels/custom fields and reloads idempotently')
PY
