#!/usr/bin/env python3
"""Optional host discovery, fail-closed actions and disposable QML lifecycle."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
from native_test_session import run_qs

ROOT = Path(__file__).resolve().parents[1]
# The wrapper exposed by Alis must accept SettingsTaskSection metadata even
# when the optional Alis-Intergration package is absent: page creation precedes payload
# discovery. Regression for IntegrationsConfig.qml:38 (owner desktop log).
integration_page = (ROOT / "modules/settings/IntegrationsConfig.qml").read_text()
nexus_wrapper = (ROOT / "modules/settings/NexusThemeSettings.qml").read_text()
assert 'objectName: "integrationPluginSettings"' in integration_page
assert 'AlisIntergration.installedPlugins.map' in integration_page
assert 'property string settingsTaskSection: ""' in nexus_wrapper, (
    "Integrations page passes settingsTaskSection to the Alis-owned wrapper"
)
spec = importlib.util.spec_from_file_location("discovery", ROOT / "scripts/alis-intergration-status.py")
discovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(discovery)
mgr_spec = importlib.util.spec_from_file_location("manager", ROOT / "scripts/alis-intergration-manager.py")
manager = importlib.util.module_from_spec(mgr_spec)
mgr_spec.loader.exec_module(manager)

# Verify MprisController MPD probe checks actual alis-mpdd/mpd-mpris binaries rather than
# unconditionally matching scripts/native-dispatch, and resets availability on hot-install.
mpris_text = (ROOT / "services/MprisController.qml").read_text(encoding="utf-8")
probe_idx = mpris_text.index("id: _mpdMprisProbeProc")
probe_block = mpris_text[probe_idx:probe_idx + 400]
assert "alis-mpdd" in probe_block and "native-dispatch" not in probe_block, (
    "MprisController _mpdMprisProbeProc must check actual alis-mpdd/mpd-mpris availability, not native-dispatch"
)
assert "if (root._mpdBridgeAvailable === 0)" in mpris_text, (
    "MprisController.ensureMpdMprisBridge must reset _mpdBridgeAvailable=0 so hot-installing local_music works"
)
# Verify isolated --data-home manager hook passes isolated --bin-dir/--cache-home instead of touching host ~/.local/bin.
with tempfile.TemporaryDirectory(prefix="alis-hook-scope-") as hook_tmp:
    isolated_home = Path(hook_tmp) / "share" / "alis-intergration"
    inst_args = manager._plugin_hook_scope_args(isolated_home, include_cache=True)
    rem_args = manager._plugin_hook_scope_args(isolated_home, include_cache=False)
    assert "--bin-dir" in inst_args and "--cache-home" in inst_args, inst_args
    assert "--bin-dir" in rem_args and "--cache-home" not in rem_args, rem_args


def package_at(path):
    path.mkdir(parents=True)
    for filename in discovery.ENTRYPOINTS.values():
        target = path / filename
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("import QtQuick\nItem {implicitHeight:32}\n")
    (path / discovery.ENTRYPOINTS["tlpSettings"]).write_text('''
import QtQuick
Item {
 objectName:"fixture-tlp-settings"
 implicitHeight:32
 property int selectedCategoryIndex:0
 readonly property var navigationCategories:[{id:"processor"},{id:"devices"}]
 function selectCategory(index){selectedCategoryIndex=index}
}
''')
    for key,tag in (("tlpRowSettings","classic"),("tlpWaffleRowSettings","waffle")):
        (path/discovery.ENTRYPOINTS[key]).write_text('import QtQuick\nItem { objectName:"fixture-'+tag+'-row";required property var definition;property bool compactProfileRows:false;property bool singleSettingGroup:false;property string groupDescription:"";implicitHeight:32 }\n')
    (path/discovery.ENTRYPOINTS["nexusTodoSettings"]).write_text('import QtQuick\nItem {objectName:"fixture-nexus-todo";implicitHeight:32}\n')
    common='property bool active:false;property string vaultPath:"";property bool ready:false;property bool busy:false;property var list:[];signal migrationCommitted(var payload);signal migrationFinished(bool success,var payload);'
    (path/discovery.ENTRYPOINTS["managedTodo"]).write_text('import QtQuick\nItem {'+common+'property string notePath:"";property bool preferTasksPlugin:true;property bool allowBasicOfflineMutation:true;}\n')
    (path/discovery.ENTRYPOINTS["dailyTodo"]).write_text('import QtQuick\nItem {'+common+'property string folder:"";property string noteFormat:"";property string plannerHeading:"";property int plannerHeadingLevel:2;property int defaultDurationMinutes:30;}\n')
    (path / "AlisSession.qml").write_text('''
import QtQuick
Item {
 id:root
 required property var host
 property int operations:0
 readonly property var tlp:host.tlpEnabled ? charge : null
 readonly property var tlpSettings:host.tlpEnabled ? settings : null
 readonly property var tlpCapabilities:host.tlpEnabled ? caps : null
 readonly property var thinkfan:host.thinkfanEnabled ? fan : null
 readonly property var nexusTheme:null
 readonly property var zettelkasten:null
 QtObject {id:charge; property bool available:true;property int currentLimit:42;function apply(){root.operations++} function refresh(){root.operations++}}
 QtObject {id:settings;property bool available:true;property var categories:[{id:"battery-care"}];signal mutationFinished(string kind,bool success);function apply(){root.operations++;return true}}
 QtObject {id:caps;property var values:({MODE:["auto"]})}
 QtObject {id:fan;property bool available:true;function applyProfile(profile){root.operations++;return true}}
 Component.onDestruction:console.info("ALIS_INTERGRATION_FIXTURE_DESTROYED")
}
''')
    data = {"id":"alis-intergration","version":"fixture","hostApi":1,"sourceSha":"a"*40,
            "session":discovery.ENTRYPOINTS["session"],
            "settings":{key:discovery.ENTRYPOINTS[entry] for key,entry in
                        (("tlp","tlpSettings"),("thinkfan","thinkfanSettings"),("nexus","nexusSettings"),("nexusTodo","nexusTodoSettings"),
                         ("tlpRow","tlpRowSettings"),("tlpWaffle","tlpWaffleSettings"),("tlpWaffleRow","tlpWaffleRowSettings"))},
            "backends":{"managedTodo":discovery.ENTRYPOINTS["managedTodo"],"dailyTodo":discovery.ENTRYPOINTS["dailyTodo"]}}
    data["files"] = {name:hashlib.sha256((path/name).read_bytes()).hexdigest() for name in discovery.ENTRYPOINTS.values()}
    (path / "manifest.json").write_text(json.dumps(data))
    return data


with tempfile.TemporaryDirectory(prefix="alis-intergration-host-") as name:
    private = Path(name)
    data_home = private / "data"
    assert not discovery.inspect(private, data_home)["available"]
    package = data_home / "alis-intergration/releases/fixture"
    manifest = package_at(package)
    (data_home / "alis-intergration/current").symlink_to("releases/fixture")
    assert discovery.inspect(private, data_home)["available"]
    for field, value in (("hostApi",True),("hostApi",2),("id","foreign"),("sourceSha","bad"),("session","../../foreign.qml")):
        (package / "manifest.json").write_text(json.dumps({**manifest,field:value}))
        assert not discovery.inspect(private, data_home)["available"],field
    (package / "manifest.json").write_text(json.dumps(manifest))
    original = (package / "AlisSession.qml").read_bytes()
    (package / "AlisSession.qml").write_text("modified")
    assert not discovery.inspect(private, data_home)["available"]
    (package / "AlisSession.qml").write_bytes(original)
    assert discovery.inspect(private, data_home)["available"]
    for entry in ("thinkfanSettings","nexusTodoSettings","tlpRowSettings","tlpWaffleSettings","tlpWaffleRowSettings"):
        target=package/discovery.ENTRYPOINTS[entry]
        saved=target.read_bytes();target.unlink()
        assert not discovery.inspect(private,data_home)["available"],entry+" incomplete UI accepted"
        target.write_bytes(saved)
    old_settings={key:value for key,value in manifest["settings"].items() if key in ("tlp","nexus")}
    (package/"manifest.json").write_text(json.dumps({**manifest,"settings":old_settings}))
    assert not discovery.inspect(private,data_home)["available"],"old incomplete UI package accepted"
    (package/"manifest.json").write_text(json.dumps(manifest))
    for present in (False, True):
        shell = private / ("present" if present else "absent")
        shell.mkdir()
        for entry in ("services","modules","GlobalStates.qml","qmldir","scripts","defaults","translations","assets"):
            (shell / entry).symlink_to(ROOT / entry)
        config = shell / "config/alis"
        config.mkdir(parents=True)
        options = json.loads((ROOT / "defaults/config.json").read_text())
        options["integrations"]["alisIntergration"] = {key:not present for key in ("tlp","thinkfan","nexus")}
        options["battery"]["chargeLimit"]["enable"] = False
        (config / "config.json").write_text(json.dumps(options))
        (shell / "shell.qml").write_text('''
import QtQuick
import QtTest
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.settings
ShellRoot {
 id:root
 property var charge:TlpService
 property var fan:ThinkFanService
 property var settings:TlpSettingsService
 property var theme:NexusTheme
 property var notes:Zettelkasten
 NexusTodoBackend {id:managed;active:true;vaultPath:"/not-owner-vault";notePath:"Todo.md"}
 DailyNoteTodoBackend {id:daily;active:true;vaultPath:"/not-owner-vault"}
 Window {width:800;height:600;visible:true;color:"#111820"
 TlpPowerSettings {id:power;width:400;visible:false}
 NexusThemeSettings {width:400;visible:false}
 NexusTodoSettings {id:todoUi;width:400}
 TlpSettingRow {id:classicRow;width:400;definition:({key:"fixture"});compactProfileRows:true;groupDescription:"group"}

 }
 TestCase {
  id:test;when:false;optional:true
  function check(value,message){if(!value)throw new Error(message)}
  function checkCoreBattery(){
   const original=JSON.stringify(Config.options.battery)
   tryVerify(()=>findChild(power,"batteryLowWarningControl")!==null,1000)
   check(power.implicitHeight>100,"generic battery settings collapsed to a package hint")
   check(JSON.stringify(Config.options.battery)===original,"constructing core battery settings changed preferences")
   const low=findChild(power,"batteryLowWarningControl")
   const critical=findChild(power,"batteryCriticalWarningControl")
   const full=findChild(power,"batteryFullWarningControl")
   const automatic=findChild(power,"batteryAutomaticSuspendControl")
   const suspend=findChild(power,"batterySuspendThresholdControl")
   check(critical!==null && full!==null && automatic!==null && suspend!==null,"generic battery controls depend on an optional package")
   check(low.to===100 && full.to===101 && full.from===0,"battery warning bounds changed")
   low.valueModified(25);critical.valueModified(10);full.valueModified(101)
   tryCompare(Config.options.battery,"low",25,1000)
   tryCompare(Config.options.battery,"critical",10,1000)
   tryCompare(Config.options.battery,"full",101,1000)
   automatic.toggledByUser(false)
   tryCompare(suspend,"enabled",false,1000)
   automatic.toggledByUser(true)
   tryCompare(suspend,"enabled",true,1000)
   suspend.valueModified(5)
   tryCompare(Config.options.battery,"suspend",5,1000)
   Config.setNestedValue("battery.low",30)
   tryCompare(low,"value",30,1000)
  }
  function checkCoreTodo(){
   const paths=JSON.stringify(Config.options.todo.nexus)
   Config.setNestedValue("todo.backend","nexus")
   tryCompare(Todo,"backend","nexus",1000)
   const button=findChild(todoUi,"alisTodoFallbackRestore")
   tryVerify(()=>button!==null && button.visible && button.enabled,2000)
   check(button!==null && button.visible && button.enabled,"missing integration trapped the canonical task store "+JSON.stringify({visible:button?.visible,enabled:button?.enabled,busy:Todo.internalPersistenceBusy,parentVisible:todoUi.visible,height:todoUi.height}))
   button.clicked()
   tryCompare(Todo,"backend","internal",1000)
   check(JSON.stringify(Config.options.todo.nexus)===paths,"fallback erased saved vault/source settings")
  }
  function runChecks(){try{
   tryCompare(Config,"ready",true,4000)
   const present=Quickshell.env("ALIS_INTERGRATION_PRESENT")==="1"
   if(!present){
    wait(500)
    check(!AlisIntergration.available && !AlisIntergration.enabled && AlisIntergration.session===null,"missing package started")
    check(Config.options.integrations.alisIntergration.tlp,"missing package erased the saved selection")
    check(!TlpService.available && !ThinkFanService.available && !managed.ready && !daily.ready,"missing worker reported ready")
    check(!LocalMusic.pluginInstalled && !LocalMusic.pluginReady && !LocalMusic.enabled && !LocalMusic.available,"absent local_music reported installed/ready/available")
    check(LocalMusic.openExternalFiles(["/tmp/absent.flac"]).startsWith("error:"),"absent local_music accepted openExternalFiles")
    Config.setNestedValue("apps.audioPlayer","alis local-music")
    const absentAudioSummary=AppLauncher.selectedAppSummary("audioPlayer")
    check(!absentAudioSummary.installed,"absent local_music plugin still reported installed in AppLauncher.selectedAppSummary: "+JSON.stringify(absentAudioSummary))
    check(!TlpSettingsService.apply() && !ThinkFanService.applyProfile("managed") && !managed.addTask("no write") && !Zettelkasten.capture("no write","no write"),"missing action reported success")
    check(TlpSettingsService.lastError.length>0 && managed.errorMessage.length>0,"missing action gave no reason")
    checkCoreBattery()
    checkCoreTodo()
   }else{
    tryCompare(AlisIntergration,"available",true,4000)
    check(!AlisIntergration.enabled && AlisIntergration.session===null,"installed package enabled itself")
    check(power.navigationCategories.length===0,"disabled settings retained package categories")
    checkCoreBattery()
    checkCoreTodo()
    power.selectedCategoryIndex=1
    power.visible=true
    Config.setNestedValue("integrations.alisIntergration.tlp",true)
    tryVerify(()=>AlisIntergration.session!==null,2000)
    const owned=AlisIntergration.session
    tryVerify(()=>power.navigationCategories.length===2,1000)
    const page=findChild(power,"fixture-tlp-settings")
    tryVerify(()=>findChild(classicRow,"fixture-classic-row")!==null,1000)
    const row=findChild(classicRow,"fixture-classic-row")
    check(row.definition.key==="fixture" && row.compactProfileRows && row.groupDescription==="group","deferred row lost required inputs")
    classicRow.definition=({key:"changed"});tryVerify(()=>row.definition.key==="changed",1000)
    Config.setNestedValue("integrations.alisIntergration.nexus",true)
    tryVerify(()=>findChild(todoUi,"fixture-nexus-todo")!==null,1000)
    todoUi.visible=false
    tryVerify(()=>findChild(todoUi,"fixture-nexus-todo")===null,1000)
    todoUi.visible=true
    tryVerify(()=>findChild(todoUi,"fixture-nexus-todo")!==null,1000)
    Config.setNestedValue("integrations.alisIntergration.nexus",false)
    tryVerify(()=>findChild(todoUi,"fixture-nexus-todo")===null,1000)
    tryVerify(()=>findChild(power,"batteryLowWarningControl")===null,1000)
    check(page!==null && page.selectedCategoryIndex===1,"deferred settings lost the selected category")
    power.selectedCategoryIndex=0
    tryCompare(page,"selectedCategoryIndex",0,1000)
    page.selectCategory(1)
    tryCompare(power,"selectedCategoryIndex",1,1000)
    tryCompare(TlpService,"currentLimit",42,1000)
    check(TlpSettingsService.categories[0].id==="battery-care" && TlpRuntimeCapabilities.values.MODE[0]==="auto","host lost reactive data")
    TlpService.apply();check(owned.operations===1,"charge action did not reach its sole owner")
    check(TlpSettingsService.apply() && owned.operations===2,"settings action did not reach its sole owner")
    check(!ThinkFanService.available && !ThinkFanService.applyProfile("managed") && owned.operations===2,"disabled fan reached a worker")
    Config.setNestedValue("integrations.alisIntergration.thinkfan",true)
    tryCompare(ThinkFanService,"available",true,1000)
    check(AlisIntergration.session===owned,"enabling a peer rebuilt the session")
    check(ThinkFanService.applyProfile("managed") && owned.operations===3,"fan action lost its owner")
    Config.setNestedValue("integrations.alisIntergration.tlp",false)
    tryCompare(TlpService,"available",false,1000)
    tryVerify(()=>power.navigationCategories.length===0,1000)
    tryVerify(()=>findChild(power,"fixture-tlp-settings")===null,1000)
    tryVerify(()=>findChild(classicRow,"fixture-classic-row")===null,1000)
    checkCoreBattery()
    check(Config.options.battery.low===30 && Config.options.battery.full===101 && Config.options.battery.suspend===5,"unloading optional settings lost battery preferences")
    TlpService.apply();check(owned.operations===3,"disabled charge leaked an action")
    Config.setNestedValue("integrations.alisIntergration.thinkfan",false)
    tryVerify(()=>AlisIntergration.session===null,2000)
    check(!AlisIntergration.enabled && !ThinkFanService.available,"disabled package retained a worker")
   }
   console.info("ALIS_INTERGRATION_HOST_PASS",present ? "present-disabled-selected-unloaded" : "absent-fail-closed")
  }catch(error){console.error("ALIS_INTERGRATION_HOST_FAIL",error.message,error.stack)}Qt.quit()}
 }
 Timer {interval:100;running:true;onTriggered:test.runChecks()}
}
''')
        runtime = shell / "runtime"
        runtime.mkdir(mode=0o700)
        env = dict(os.environ,QT_QPA_PLATFORM="offscreen",XDG_RUNTIME_DIR=str(runtime),
                   XDG_CONFIG_HOME=str(shell/"config"),XDG_STATE_HOME=str(shell/"state"),XDG_CACHE_HOME=str(shell/"cache"),
                   XDG_DATA_HOME=str(data_home if present else shell/"data"),ALIS_INTERGRATION_PRESENT="1" if present else "0")
        env.pop("NIRI_SOCKET",None)
        env.pop("HYPRLAND_INSTANCE_SIGNATURE",None)
        result = run_qs(shell,env,timeout=20)
        if result.returncode or "ALIS_INTERGRATION_HOST_PASS" not in result.stdout or any(token in result.stdout for token in ("ALIS_INTERGRATION_HOST_FAIL","TypeError:","ReferenceError:","Binding loop","Unable to assign","Failed to load configuration","Cannot assign to non-existent property","invalid context")):
            print(result.stdout)
            raise SystemExit(1)
        if present:
            assert "ALIS_INTERGRATION_FIXTURE_DESTROYED" in result.stdout,"session retained engine-owned singleton work"

    # Gate 3 + Gate 4: External MPD preservation when local_music is uninstalled,
    # and cold-async openExternalFiles queue flush when local_music loads later.
    ext_shell = private / "local-music-proxy-gates"
    ext_shell.mkdir()
    def write_ext(rel, text):
        target = ext_shell / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text)
    write_ext("qmldir", "module qs\nsingleton GlobalStates 1.0 GlobalStates.qml\nsingleton Translation 1.0 Translation.qml\n")
    write_ext("GlobalStates.qml", "pragma Singleton\nimport QtQuick\nQtObject { property bool dashboardOpen: false; property string dashboardPageId: 'dashboard'; property bool screenLocked: false }\n")
    write_ext("Translation.qml", "pragma Singleton\nimport QtQuick\nQtObject { function tr(s) { return String(s ?? '') } }\n")
    write_ext("services/qmldir", "module qs.services\nsingleton AlisIntergration 1.0 AlisIntergration.qml\nsingleton LocalMusic 1.0 LocalMusic.qml\nsingleton MprisController 1.0 MprisController.qml\nsingleton Audio 1.0 Audio.qml\nsingleton CompositorService 1.0 CompositorService.qml\nsingleton NiriService 1.0 NiriService.qml\n")
    write_ext("services/AlisIntergration.qml", '''pragma Singleton
import QtQuick
QtObject {
    property var localMusic: null
    property var session: null
    property bool localMusicEnabled: false
    property bool pluginInstalled: false
    property int demandCalls: 0
    function isPluginInstalled(id) { return pluginInstalled && id === "local_music" }
    function demandLocalMusic() { demandCalls++ }
}
''')
    write_ext("services/LocalMusic.qml", (ROOT / "services/LocalMusic.qml").read_text())
    mpris_src = (ROOT / "services/MprisController.qml").read_text().replace("property MprisPlayer mpdPlayer: null", "property var mpdPlayer: null")
    write_ext("services/MprisController.qml", mpris_src)
    write_ext("services/Audio.qml", "pragma Singleton\nimport QtQuick\nQtObject { property var outputAppNodes: [] }\n")
    write_ext("services/CompositorService.qml", "pragma Singleton\nimport QtQuick\nQtObject { property bool isNiri: false }\n")
    write_ext("services/NiriService.qml", "pragma Singleton\nimport QtQuick\nQtObject { property var windows: []; property var activeWindow: null }\n")
    write_ext("modules/common/qmldir", "module qs.modules.common\nsingleton Config 1.0 Config.qml\nsingleton Directories 1.0 Directories.qml\nsingleton AppSearch 1.0 AppSearch.qml\n")
    write_ext("modules/common/Config.qml", "pragma Singleton\nimport QtQuick\nQtObject { signal configChanged(); property bool ready: true; property var options: ({ dashboard: { music: { enable: true } }, sidebar: { music: { mpdHost: '127.0.0.1', mpdPort: 6600, libraryFolder: '' } }, music: { mprisPriorities: [] } }) }\n")
    write_ext("modules/common/Directories.qml", "pragma Singleton\nimport QtQuick\nQtObject { readonly property string scriptsPath: '/tmp'; readonly property string stateUserPath: '/tmp'; readonly property string music: '/tmp' }\n")
    write_ext("modules/common/AppSearch.qml", "pragma Singleton\nimport QtQuick\nQtObject { function lookupDesktopEntry(_) { return null } function guessIcon(_) { return '' } function iconExists(_) { return false } }\n")
    write_ext("modules/common/functions/qmldir", "module qs.modules.common.functions\nsingleton FileUtils 1.0 FileUtils.qml\nsingleton StringUtils 1.0 StringUtils.qml\n")
    write_ext("modules/common/functions/FileUtils.qml", "pragma Singleton\nimport QtQuick\nQtObject { function trimFileProtocol(v) { return String(v ?? '').replace(/^file:\\/\\//, '') } }\n")
    write_ext("modules/common/functions/StringUtils.qml", (ROOT / "modules/common/functions/StringUtils.qml").read_text())
    write_ext("shell.qml", r'''import QtQuick
import QtTest
import Quickshell
import qs.services
ShellRoot {
    id: root
    QtObject {
        id: extMpd
        property string dbusName: "org.mpris.MediaPlayer2.mpd"
        property string identity: "MPD (rmpc)"
        property int uniqueId: 7
        property string trackTitle: "External Track"
        property string trackArtist: "External Artist"
        property string trackAlbum: "External Album"
        property string trackArtUrl: "file:///tmp/rmpc-cover.jpg"
        property var metadata: ({"xesam:url": "file:///music/external.flac"})
        property bool lengthSupported: true
        property real length: 245.5
        property real position: 61.2
        property bool isPlaying: true
        property bool canSeek: true
        property bool canTogglePlaying: true
        property bool canGoNext: true
        property bool canGoPrevious: true
        function togglePlaying() {}
        function seek(_) {}
    }
    QtObject {
        id: fakeBackend
        property bool available: true
        property bool enabled: true
        property var receivedFiles: []
        property real lastSeek: -1
        function openExternalFiles(files) { receivedFiles = files.slice(); return "ok:flushed:" + files.length }
        function seek(sec) { lastSeek = sec }
    }
    TestCase {
        id: test
        when: false
        optional: true
        function check(ok, msg) { if (!ok) throw new Error(msg) }
        function runChecks() {
            try {
                // Gate 3: local_music plugin UNINSTALLED, external MPD active via MPRIS
                check(!LocalMusic.pluginInstalled && !LocalMusic.pluginReady && !LocalMusic.available, "uninstalled local_music reported available")
                MprisController.mpdPlayer = extMpd
                check(Math.abs(MprisController.effectiveLengthForPlayer(extMpd) - 245.5) < 0.01, "external MPD length lost when local_music absent")
                check(Math.abs(MprisController.effectivePositionForPlayer(extMpd) - 61.2) < 0.01, "external MPD position lost when local_music absent")
                check(MprisController.effectiveArtUrl(extMpd) === "file:///tmp/rmpc-cover.jpg", "external MPD album art lost when local_music absent")
                LocalMusic.seek(99.5)
                check(Math.abs(extMpd.position - 99.5) < 0.01, "LocalMusic.seek() did not fall back to MprisController.mpdPlayer.position")
                check(LocalMusic.openExternalFiles(["/tmp/blocked.flac"]).startsWith("error:"), "disabled plugin accepted openExternalFiles")

                // Gate 4: local_music enabled, cold async worker not yet mounted -> queue & flush on backend load
                AlisIntergration.pluginInstalled = true
                AlisIntergration.localMusicEnabled = true
                const queued = LocalMusic.openExternalFiles(["/tmp/A #.flac", "/tmp/B.wav"])
                check(queued.startsWith("ok:"), "cold async openExternalFiles rejected launch: " + queued)
                check(AlisIntergration.demandCalls >= 1, "cold async openExternalFiles did not call demandLocalMusic()")
                check(fakeBackend.receivedFiles.length === 0, "files flushed before backend mounted")
                AlisIntergration.localMusic = fakeBackend
                tryVerify(() => fakeBackend.receivedFiles.length === 2, 1500)
                check(fakeBackend.receivedFiles[0] === "/tmp/A #.flac" && fakeBackend.receivedFiles[1] === "/tmp/B.wav", "cold async queue corrupted paths: " + JSON.stringify(fakeBackend.receivedFiles))
                LocalMusic.seek(123.0)
                check(Math.abs(fakeBackend.lastSeek - 123.0) < 0.01, "LocalMusic.seek() did not delegate to mounted backend")
                AlisIntergration.localMusic = null
                MprisController.mpdPlayer = null
                console.info("LOCAL_MUSIC_PROXY_GATES_PASS")
            } catch (e) {
                console.error("LOCAL_MUSIC_PROXY_GATES_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }
    Timer { interval: 50; running: true; onTriggered: test.runChecks() }
}
''')
    ext_runtime = ext_shell / "runtime"
    ext_runtime.mkdir(mode=0o700)
    ext_env = dict(os.environ, QT_QPA_PLATFORM="offscreen", XDG_RUNTIME_DIR=str(ext_runtime),
                   XDG_CONFIG_HOME=str(ext_shell / "config"), XDG_STATE_HOME=str(ext_shell / "state"),
                   XDG_CACHE_HOME=str(ext_shell / "cache"), XDG_DATA_HOME=str(ext_shell / "data"))
    for k in ("NIRI_SOCKET", "WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE"):
        ext_env.pop(k, None)
    ext_res = run_qs(ext_shell, ext_env, timeout=20)
    if ext_res.returncode or "LOCAL_MUSIC_PROXY_GATES_PASS" not in ext_res.stdout or any(
        t in ext_res.stdout for t in ("LOCAL_MUSIC_PROXY_GATES_FAIL", "TypeError:", "ReferenceError:", "Binding loop", "Unable to assign")
    ):
        print(ext_res.stdout)
        raise SystemExit(1)
print("ALIS_INTERGRATION_HOST_PASS bounded discovery/identity, absent fail-closed, external-MPD preservation, cold-async queue flush, installed default-off, sole-owner actions, reactive peers and unload")
