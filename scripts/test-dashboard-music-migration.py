#!/usr/bin/env python3
"""Preserve enabled/disabled MPD intent and unrelated config across the move."""
import json, os, subprocess, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
MIGRATION=ROOT/"sdata/migrations/059-dashboard-local-music.sh"
MIGRATION_INTEGRATION=ROOT/"sdata/migrations/063-local-music-integration-preferences.sh"
for dirname in ["alis","illogical-impulse"]:
 for enabled in [False,True]:
  for explicit in [None,False,True]:
   with tempfile.TemporaryDirectory(prefix="alis-music-move-") as name:
    base=Path(name); path=base/dirname/"config.json"; path.parent.mkdir()
    original={"sidebar":{"music":{"enable":enabled,"mpdHost":"/tmp/private mpd.sock","mpdPort":6610,"libraryFolder":"/Music/四"},"left":{"tabOrder":["news","music","ai","ytmusic","tools"]}},"custom":{"keep":[0,False,"四"]}}
    if explicit is not None: original["dashboard"]={"music":{"enable":explicit},"showHeader":False}
    path.write_text(json.dumps(original));path.chmod(0o640)
    env=dict(os.environ,XDG_CONFIG_HOME=str(base))
    run=lambda mig,action:subprocess.run(["bash","-c",'source "$1"; "$2"',"migration",str(mig),action],env=env,text=True,capture_output=True)
    result=run(MIGRATION,"migration_apply")
    assert result.returncode==0,result.stderr
    updated=json.loads(path.read_text())
    assert updated["dashboard"]["music"]["enable"]==(enabled if explicit is None else explicit)
    assert updated["sidebar"]["music"]==original["sidebar"]["music"]
    assert updated["sidebar"]["left"]["tabOrder"]==["news","ai","tools"]
    assert updated["custom"]==original["custom"]
    assert path.stat().st_mode & 0o777==0o640
    before=path.read_bytes();assert run(MIGRATION,"migration_apply").returncode==0
    assert path.read_bytes()==before and run(MIGRATION,"migration_check").returncode==1

    # Chain migration 063 on top of 059-migrated legacy config: seeds
    # integrations.alisIntergration.local_music from dashboard.music.enable
    # without touching dashboard.music, sidebar.music, or unrelated keys.
    assert run(MIGRATION_INTEGRATION,"migration_check").returncode==0
    res63=run(MIGRATION_INTEGRATION,"migration_apply")
    assert res63.returncode==0,res63.stderr
    after63=json.loads(path.read_text())
    expected_lm=(enabled if explicit is None else explicit)
    assert after63["integrations"]["alisIntergration"]["local_music"] is expected_lm, after63
    assert after63["dashboard"]["music"]==updated["dashboard"]["music"]
    assert after63["sidebar"]["music"]==original["sidebar"]["music"]
    assert after63["custom"]==original["custom"]
    assert path.stat().st_mode & 0o777==0o640
    before63=path.read_bytes()
    assert run(MIGRATION_INTEGRATION,"migration_apply").returncode==0
    assert path.read_bytes()==before63 and run(MIGRATION_INTEGRATION,"migration_check").returncode==1

# Explicit integrations.alisIntergration.local_music must NEVER be overwritten by 063.
for dirname in ["alis","illogical-impulse"]:
 for dash_en in [False,True]:
  for explicit_lm in [False,True]:
   with tempfile.TemporaryDirectory(prefix="alis-music-int-keep-") as name:
    base=Path(name); path=base/dirname/"config.json"; path.parent.mkdir()
    original={
     "dashboard":{"music":{"enable":dash_en,"showScrollbars":True}},
     "integrations":{"alisIntergration":{"local_music":explicit_lm,"nexus":True}},
     "custom":{"keep":1},
    }
    path.write_text(json.dumps(original));path.chmod(0o640)
    env=dict(os.environ,XDG_CONFIG_HOME=str(base))
    run=lambda action:subprocess.run(["bash","-c",'source "$1"; "$2"',"migration",str(MIGRATION_INTEGRATION),action],env=env,text=True,capture_output=True)
    assert run("migration_check").returncode==1
    before=path.read_bytes()
    assert run("migration_apply").returncode==0
    assert path.read_bytes()==before
    loaded=json.loads(path.read_text())
    assert loaded["integrations"]["alisIntergration"]["local_music"] is explicit_lm
    assert loaded["dashboard"]["music"]["enable"] is dash_en
print("DASHBOARD_MUSIC_MIGRATION_PASS 059+063 layouts/preferences, MPD endpoint/library, retained order, mode, explicit preservation, idempotence")
