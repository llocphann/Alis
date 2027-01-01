#!/usr/bin/env python3
"""Exercise real page Loaders/input in a private Niri session.

Frame samples qualify readiness and continued animation, not physical-display
smoothness. All configuration and service data belong to the temporary session.
"""
import hashlib
import json
import tempfile
from pathlib import Path
from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def _install_local_music_stub(data_home: Path) -> None:
    base = data_home / "alis-intergration"
    rel = base / "releases" / ("f" * 40)
    rel.mkdir(parents=True, exist_ok=True)
    session_bytes = (ROOT / "assets/alis-intergration-base/AlisSession.qml").read_bytes()
    license_bytes = (ROOT / "assets/alis-intergration-base/LICENSE").read_bytes()
    (rel / "AlisSession.qml").write_bytes(session_bytes)
    (rel / "LICENSE").write_bytes(license_bytes)
    manifest = json.loads((ROOT / "assets/alis-intergration-base/manifest.json").read_text(encoding="utf-8"))
    manifest.update(layout="base-v2", sourceSha="f" * 40, files={
        "AlisSession.qml": hashlib.sha256(session_bytes).hexdigest(),
        "LICENSE": hashlib.sha256(license_bytes).hexdigest(),
    })
    (rel / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    (base / "current").symlink_to("releases/" + ("f" * 40))
    plugin_dir = base / "plugins/local_music"
    dash_file = plugin_dir / "modules/dashboard/DashboardMusic.qml"
    dash_file.parent.mkdir(parents=True, exist_ok=True)
    dash_bytes = b'import QtQuick\nItem { objectName: "dashboardMusic"; property var backend: null; property bool presentationActive: false; property bool embeddedSurface: false }\n'
    dash_file.write_bytes(dash_bytes)
    pman = {
        "id": "local_music",
        "hostApi": 1,
        "layout": "plugin-v1",
        "sourceSha": "f" * 40,
        "files": {"modules/dashboard/DashboardMusic.qml": hashlib.sha256(dash_bytes).hexdigest()},
    }
    (plugin_dir / "plugin-manifest.json").write_text(json.dumps(pman), encoding="utf-8")
    (base / "installed-plugins.json").write_text(json.dumps({"schemaVersion": 1, "plugins": ["local_music"]}), encoding="utf-8")
QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard
Window {
 id:root;visible:true;width:1180;height:780;color:"#171a20"
 property var samples:[]
 property var selections:[]
 property string phase:""
 Component.onCompleted:Quickshell.watchFiles=false
 QtObject {
  id:fakeMusic
  property var libraryTracks:[]
  property var activeQueue:[]
  property var playlists:[]
  property var localLyricsLines:[]
  property var mprisPlayer:null
  property bool available:false
  property string error:""
 }
 DashboardContent {
  id:dashboard;anchors.fill:parent;embeddedSurface:true
  presentationActive:true;musicBackend:fakeMusic
 }
 Connections {
  target:dashboard
  function onCurrentPageIdChanged(){
   if(root.phase)root.selections.push({phase:root.phase,id:dashboard.currentPageId,
    ready:test.ready(dashboard.currentPageId)})
  }
 }
 FrameAnimation {
  running:dashboard.presentationActive && root.phase.length>0
  onTriggered:root.samples.push({phase:root.phase,time:Date.now(),
   position:test.pages.pagePosition,id:dashboard.currentPageId,
   ready:test.ready(dashboard.currentPageId),
   transitActive:test.transitLoader?.active ?? false,
   indicatorX:test.indicator?.x ?? -1,
   indicatorVisible:test.indicator?.visible ?? false})
 }
 TestCase {
  id:test;optional:true;when:false
  property int checks:0
  property var custom1:null
  property var custom2:null
  property var pages:null
  property var transitLoader:null
  property var indicator:null
  property var rows:[]
  function check(v,m){checks++;if(!v)throw new Error(m)}
  function button(id){return findChild(dashboard,"dashboardPage"+dashboard.pageIds.indexOf(id))}
  function ready(id){
   if(id==="dashboard")return true
   const loader=findChild(dashboard,"dashboardCustomPageLoader-"+id)
   return !!loader && loader.status===Loader.Ready && loader.item!==null
  }
  function painted(){
   let captured=false
   check(dashboard.grabToImage(image=>captured=true),"frame request refused")
   tryVerify(()=>captured,2500)
   check(captured,"no rendered frame")
  }
  function settle(id){
   tryCompare(dashboard,"currentPageId",id,6000)
   check(dashboard.currentPageId===id,"selection did not settle: "+id)
   tryCompare(pages,"pagePosition",dashboard.pageIds.indexOf(id),3000)
   check(ready(id),"selected page has no ready content: "+id)
   painted()
  }
  function run(){try{
   tryCompare(Config,"ready",true,6000)
   tryCompare(AlisIntergration,"localMusicEnabled",true,6000)
   Config.setNestedValues({"dashboard.music.enable":true,"performance.reduceAnimations":false,
    "dashboard.customTabs":[
     {id:"custom-1",name:"Private request test"},
     {id:"custom-2",name:"Private second tab"}],
    "dashboard.customTabLayouts":[]})
   check(findChild(dashboard,"dashboardMusicPageLoader")===null
    && findChild(dashboard,"dashboardPlannerPageLoader")===null
    && !dashboard.pageIds.includes("music")
    && !dashboard.pageIds.includes("weeklyPlanner")
    && !dashboard.pageIds.includes("spacedRepetition")
    && !dashboard.pageIds.includes("exercisesTracker"),
    "standalone workspace apps must no longer mount as Dashboard tabs")
   custom1=findChild(dashboard,"dashboardCustomPageLoader-custom-1")
   custom2=findChild(dashboard,"dashboardCustomPageLoader-custom-2")
   pages=findChild(dashboard,"dashboardPages")
   indicator=findChild(dashboard,"dashboardActivePageIndicator")
   check(!!custom1 && !!custom2 && !!pages,"production Loaders/pages unavailable")
   check(!!indicator && indicator.visible,"Dashboard active tab indicator missing")
   check(dashboard.currentPageId==="dashboard","unexpected starting selection")
   painted()
   check(!custom1.active,"unvisited custom-1 page eagerly loaded")
   check(!custom2.active,"unvisited custom-2 page eagerly loaded")

   root.phase="cold-key-reversal"
   const header=findChild(dashboard,"dashboardPageDots").parent
   header.forceActiveFocus();keyClick(Qt.Key_Right,Qt.NoModifier,0)
   check(dashboard.currentPageId==="dashboard" && dashboard._pendingPageId==="custom-1",
    "cold keyboard request must remain pending for this reversal probe")
   keyClick(Qt.Key_Left,Qt.NoModifier,0)
   check(dashboard.currentPageId==="dashboard" && !dashboard._pendingPageId,
    "Left did not cancel an uncommitted Right request")
   keyClick(Qt.Key_Right,Qt.NoModifier,0);keyClick(Qt.Key_Right,Qt.NoModifier,0)
   check((dashboard._pendingPageId || dashboard.currentPageId)==="custom-2","rapid Right keys lost navigation intent")
   keyClick(Qt.Key_Left,Qt.NoModifier,0)
   check((dashboard._pendingPageId || dashboard.currentPageId)==="custom-1","rapid keyboard reversal skipped navigation intent")
   keyClick(Qt.Key_Left,Qt.NoModifier,0)
   check((dashboard._pendingPageId || dashboard.currentPageId)==="dashboard","rapid keyboard cancellation lost target")
   settle("dashboard")
   check(!dashboard._pendingPageId,"rapid keyboard cancellation retained a late target")

   root.phase="cold-replace-cancel"
   button("custom-1").click()
   check(dashboard.currentPageId==="dashboard" && dashboard._pendingPageId==="custom-1",
    "cold request replaced the current page before deferred commitment")
   check(custom1.active && custom1.asynchronous && !custom2.active,"request did not isolate asynchronous target")
   check(pages.pagePosition===0,"slide began before cold target readiness")
   button("custom-2").click()
   check(dashboard.currentPageId==="dashboard" && dashboard._pendingPageId==="custom-2",
    "replacement committed the abandoned page")
   check(!custom1.active && custom2.active && custom2.asynchronous,"abandoned cold Loader remained active")
   button("dashboard").click()
   check(!dashboard._pendingPageId && !custom1.active && !custom2.active,"current-page cancellation retained cold work")
   wait(150)
   check(dashboard.currentPageId==="dashboard","cancelled request replayed later")

   for(const target of ["custom-1","dashboard","custom-2","dashboard","custom-1","dashboard"]){
    root.phase="switch-"+rows.length+"-"+target
    const before=dashboard.currentPageId,start=Date.now()
    button(target).click()
    const callMs=Date.now()-start
    check(dashboard.currentPageId===before && dashboard._pendingPageId===target,
     "signal request did not retain old selection until commitment: "+target)
    rows.push({target,call_ms:callMs,old:before,pending:dashboard._pendingPageId})
    settle(target)
   }
   check(root.samples.some(row=>row.position>0 && row.position<1),"no intermediate native page-animation frame")
   // A single highlight must follow intermediate page-strip positions rather
   // than extinguishing and immediately lighting the newly selected dot.
   const track=root.samples.filter(row=>row.phase==="switch-0-custom-1"
     && row.id==="custom-1" && row.position>.08 && row.position<.92)
   check(track.length>0,"no rendered indicator animation frames")
   const stride=button("custom-1").x-button("dashboard").x
   const start=button("dashboard").mapToItem(header,button("dashboard").width/2,16).x
     -indicator.width/2
   check(track.every(row=>row.indicatorVisible
     && Math.abs(row.indicatorX-(start+row.position*stride))<3),
     "active dot hidden or out of sync with the page slide")

   root.phase="native-click-key-wheel"
   mouseClick(button("custom-1"));settle("custom-1")
   header.forceActiveFocus();keyClick(Qt.Key_Right);settle("custom-2")
   header.forceActiveFocus();keyClick(Qt.Key_Left);settle("custom-1")
   dashboard.resetPageWheel()
   mouseWheel(header,header.width/2,header.height/2,0,-120)
   wait(80)
   check(dashboard.currentPageId==="custom-1" && !dashboard._pendingPageId,"vertical wheel changed pages")
   mouseWheel(header,header.width/2,header.height/2,120,0)
   wait(80)
   check(dashboard.currentPageId==="custom-1" && !dashboard._pendingPageId,"horizontal wheel changed pages despite disabled wheel switching")
   mouseClick(button("dashboard"));settle("dashboard")
   tryVerify(()=>!custom1.active && !custom2.active,3000)

   root.phase="hidden-cold-custom"
   button("custom-1").click()
   check(dashboard._pendingPageId==="custom-1" && custom1.active && custom1.asynchronous,
    "custom request was not incubated separately")
   dashboard.presentationActive=false
   check(!dashboard._pendingPageId,"hidden Dashboard retained a pending request")
   wait(120)
   dashboard.presentationActive=true
   check(dashboard.currentPageId==="dashboard","hidden pending custom request replayed")
   button("custom-1").click();settle("custom-1")
   check(dashboard.canvasController!==null,"ready custom canvas unavailable")
   const savedCustom=JSON.stringify(Array.from(Config.options.dashboard.customTabLayouts))
   const customCanvas=dashboard.canvasController
   customCanvas.beginEditMode()
   customCanvas.setWidgetVisible("clock",true)
   check(customCanvas.editMode && customCanvas.visibleIds.includes("clock"),"custom draft not editable")
   check(dashboard.handleEscape(),"custom draft Escape not consumed")
   check(!customCanvas.editMode && !customCanvas.visibleIds.includes("clock")
    && dashboard.currentPageId==="custom-1","Escape did not cancel the selected custom canvas")
   check(JSON.stringify(Array.from(Config.options.dashboard.customTabLayouts))===savedCustom,
    "custom Escape wrote draft layout to saved settings")
   mouseClick(button("dashboard"))
   tryCompare(dashboard,"currentPageId","dashboard",2500)
   if(Math.abs(pages.pagePosition-dashboard.currentPage)>.01)
    check(custom1.active,"outgoing custom canvas unloaded during page slide")
   settle("dashboard")
   tryVerify(()=>!custom1.active,3000)
   check(!custom1.active,"offscreen custom canvas escaped existing unload policy")

   // Jump across an unselected custom page without loading its widgets.
   root.phase="skip-intermediate-custom"
   transitLoader=findChild(dashboard,"dashboardCustomPageLoader-custom-1")
   check(!!transitLoader && !transitLoader.active,"unexpected intermediate loader")
   const intermediateIndex=dashboard.pageIds.indexOf("custom-1")
   mouseClick(button("custom-2"));settle("custom-2")
   const passed=root.samples.filter(row=>row.phase==="skip-intermediate-custom"
    && row.id==="custom-2"
    && Math.abs(row.position-intermediateIndex)<.95)
   check(passed.length>0,"long tab slide did not sample intermediate position")
   check(passed.every(row=>!row.transitActive),
    "unselected custom tab Loader activated while sliding past")
   mouseClick(button("dashboard"));settle("dashboard")
   tryVerify(()=>!transitLoader.active,3000)
   transitLoader=null

   root.phase="remove-pending-custom"
   button("custom-1").click()
   Config.setNestedValue("dashboard.customTabs",[])
   check(!dashboard._pendingPageId,"removed target remained pending")
   wait(120)
   check(dashboard.currentPageId==="dashboard","removed target committed later")
   Config.setNestedValue("dashboard.customTabs",[{id:"custom-1",name:"Sync target"}])
   tryVerify(()=>!!button("custom-1"),3000)
   dashboard.canvasController.beginEditMode()
   check(dashboard.canvasController.editMode,"main canvas did not enter edit mode")
   check(dashboard.handleEscape() && !dashboard.canvasController.editMode,"main canvas Escape did not cancel editing")
   root.phase=""
   dashboard.selectPage("custom-1")
   check(dashboard.currentPageId==="custom-1" && ready("custom-1"),"synchronous restoration lost ready content")
   check(!root.selections.some(row=>!row.ready),"an unready page became selected: "+JSON.stringify(root.selections))
   check(!root.samples.some(row=>!row.ready),"a rendered frame selected an unready page")
   console.info("DASH_PAGE_REQUEST_NATIVE_PASS",checks,JSON.stringify({calls:rows,frames:root.samples.length,selections:root.selections}))
  }catch(error){console.error("DASH_PAGE_REQUEST_NATIVE_FAIL",error.message,error.stack)}Qt.quit()}
 }
 Timer {interval:150;running:true;onTriggered:test.run()}
}
'''

with tempfile.TemporaryDirectory(prefix="alis-dash-request-") as tmp:
    folder = Path(tmp)
    for name in ("modules", "services", "GlobalStates.qml", "qmldir",
                 "assets", "scripts", "defaults", "translations"):
        (folder / name).symlink_to(ROOT / name)
    (folder / "shell.qml").write_text(QML)
    with private_wayland(folder, capture_focus=True) as env:
        if env is None:
            print("SKIP: Dashboard page requests need private Niri")
            raise SystemExit(0)
        _install_local_music_stub(folder / "data")
        file = folder / "config/alis/config.json"
        file.parent.mkdir(parents=True, exist_ok=True)
        sample = json.loads((ROOT / "defaults/config.json").read_text())
        sample["panelFamily"] = "abyss"
        file.write_text(json.dumps(sample))
        result = run_qs(folder, env, timeout=50)
    failures = ("DASH_PAGE_REQUEST_NATIVE_FAIL", "ReferenceError:", "TypeError:",
                "Binding loop", "Unable to assign", "Cannot assign to non-existent property",
                "Failed to load configuration")
    if result.returncode or "DASH_PAGE_REQUEST_NATIVE_PASS" not in result.stdout \
            or any(phrase in result.stdout for phrase in failures):
        print(result.stdout)
        raise SystemExit(1)
    for line in result.stdout.splitlines():
        if "DASH_PAGE_REQUEST_NATIVE_PASS" in line:
            print(line)
