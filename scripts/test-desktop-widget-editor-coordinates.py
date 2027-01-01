#!/usr/bin/env python3
"""Actual Background/field coordinates with disabled and active wallpaper pan."""
import json
import struct
import tempfile
import zlib
from pathlib import Path

from native_test_session import private_wayland, run_qs


def _write_solid_png(path: Path, width: int, height: int, rgb: bytes) -> None:
    def chunk(tag: bytes, payload: bytes) -> bytes:
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)

    row = b"\x00" + rgb * width
    raw = zlib.compress(row * height, level=1)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", raw) + chunk(b"IEND", b""))


ROOT = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="alis-widget-coordinates-") as name:
    folder = Path(name)
    for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets",
                  "scripts", "defaults", "translations"]:
        (folder / entry).symlink_to(ROOT / entry)
    wallpaper = folder / "wallpaper.png"
    _write_solid_png(wallpaper, 1600, 900, b"\x19\x30\x3c")
    (folder / "shell.qml").write_text(r'''
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.background
import qs.modules.abyss
import qs.services
ShellRoot {
 id:root
 Component.onCompleted:Quickshell.watchFiles=false
 Background {id:background}
 AbyssPerimeter {}
 TestCase {
  id:test;when:false;optional:true
  function check(value,message){if(!value)throw new Error(message)}
  function close(a,b){return Math.abs(a-b)<0.5}
  function layoutSnapshot(){
   return JSON.stringify(Config.options.background.widgets.outputOverrides,(key,value)=>{
    if(!value || typeof value!=="object" || Array.isArray(value))return value
    const sorted={};for(const name of Object.keys(value).sort())sorted[name]=value[name]
    return sorted
   })
  }
  function runChecks(){try{
   tryCompare(Config,"ready",true,4000)
   GlobalStates.deferredPanelsReady=true
   const variants=qtest_results.findChild(background,"desktopBackgroundOutputs")
   tryVerify(()=>variants?.instances.length>0,4000)
   const window=variants.instances[0]
   tryVerify(()=>GlobalStates.desktopWidgetEditors[window.screenName]!==undefined,4000)
   const toolbar=GlobalStates.desktopWidgetEditors[window.screenName]
   const canvas=toolbar.fallbackParent.parent
   const grid=toolbar.safeBounds
   tryVerify(()=>toolbar.anyHosted,5000)
   tryVerify(()=>canvas._loadedDesktopWidgets().some(item=>item.configEntryName==="customImage"),5000)
   const widget=canvas._loadedDesktopWidgets().find(item=>item.configEntryName==="customImage")
   check(!window.hasPan,"expected pan disabled initially")
   // Qualify editor behavior after the normal first-output migration completes.
   tryVerify(()=>DesktopWidgetLayout.outputLayoutMatches(window.screenName,canvas.width,canvas.height),5000)
   wait(500)
   const saved=layoutSnapshot()
   const position=Qt.point(widget.x,widget.y)
   const dimensions=Qt.size(widget.width,widget.height)
   function outputAligned(label){
    const c=window.editCard
    const sx=c.s,ox=c.x,oy=c.y
    const origin=canvas.mapToItem(window.contentItem,0,0)
    check(close(origin.x,ox) && close(origin.y,oy),label+" canvas displaced: "+JSON.stringify(origin)+" expected "+JSON.stringify({x:ox,y:oy}))
    const smartArea=grid.smartGridBounds
    const obs=GlobalStates.abyssDesktopObstaclesFor(window.screenName)
    check(obs && obs.insets && Array.isArray(obs.surfaceObstacles),label+" Abyss smart grid must have live obstacle payload")
    const center=grid.mapToItem(window.contentItem,grid.zoneLeft+grid.zoneWidth/2,grid.zoneTop+grid.zoneHeight/2)
    check(grid.zoneTop>12,label+" Abyss grid.zoneTop must clear Abyss bar/perimeter: "+grid.zoneTop)
    check(close(center.x,ox+(smartArea.left+smartArea.width/2)*sx) && close(center.y,oy+(smartArea.top+smartArea.height/2)*sx),label+" grid is not centered on smartGridBounds: "+JSON.stringify(center)+" expected "+JSON.stringify({x:ox+(smartArea.left+smartArea.width/2)*sx,y:oy+(smartArea.top+smartArea.height/2)*sx}))
    const painted=widget.mapToItem(window.contentItem,0,0)
    check(close(painted.x,ox+widget.x*sx) && close(painted.y,oy+widget.y*sx),label+" painted widget differs from stage-scaled coordinates: "+JSON.stringify(painted))
    const obstacle=toolbar.obstacles.find(item=>item.key===widget.editInstanceKey)
    check(obstacle && close(obstacle.x,widget.x) && close(obstacle.y,widget.y),label+" toolbar avoidance uses another coordinate space: "+JSON.stringify(obstacle))
    const activeHost=toolbar.abyssLeftHost ?? toolbar.abyssHost
    check((activeHost?.inputBounds ?? activeHost?.targetRecord?.content)?.width>0,"connected editor has no input")
    check(widget.x===position.x && widget.y===position.y && widget.width===dimensions.width && widget.height===dimensions.height,"editing changed widget geometry")
    check(layoutSnapshot()===saved,"editing persisted a layout change")
   }
   GlobalStates.setWidgetEditMode(true)
   tryVerify(()=>{const h=toolbar.abyssLeftHost ?? toolbar.abyssHost;return (h?.acceptsInput ?? h?.visualResident) && (!DesktopEditStage.hosted(window.screenName) || window.editCard.p>0.99)},3000)
   outputAligned("pan disabled")
   GlobalStates.setWidgetEditMode(false)
   tryVerify(()=>window.editCard.p<0.01,3000)
   Config.setNestedValue("background.pan.zoom",1.08)
   Config.setNestedValue("background.pan.x",0.5)
   tryVerify(()=>window.hasPan && window.wallpaperWidth===1600 && window.panTotalX>0,4000)
   wait(500)
   // Entering the editor preserves DesktopEditStage-aligned coordinates;
   // no settled frame may move the grid, input or avoidance rectangles.
   for(let i=0;i<3;i++){
    GlobalStates.setWidgetEditMode(true)
    tryVerify(()=>{const h=toolbar.abyssLeftHost ?? toolbar.abyssHost;return (h?.acceptsInput ?? h?.visualResident) && (!DesktopEditStage.hosted(window.screenName) || window.editCard.p>0.99)},3000)
    outputAligned("active pan edit "+i)
    wait(80);outputAligned("stable edit "+i)
    GlobalStates.setWidgetEditMode(false)
    tryVerify(()=>window.hasPan && window.editCard.p<0.01,3000)
    wait(200)
   }
   Config.setNestedValue("background.pan.zoom",1.0)
   Config.setNestedValue("background.pan.x",0.0)
   tryVerify(()=>!window.hasPan && window.editCard.p<0.01,2000)
   const resting=canvas.mapToItem(window.contentItem,0,0)
   check(close(resting.x,0) && close(resting.y,0),"disabling pan retained an unexpected canvas offset")
   GlobalStates.setWidgetEditMode(true)
   tryVerify(()=>{const h=toolbar.abyssLeftHost ?? toolbar.abyssHost;return (h?.acceptsInput ?? h?.visualResident) && (!DesktopEditStage.hosted(window.screenName) || window.editCard.p>0.99)},3000)
   outputAligned("pan disabled again")
   GlobalStates.setWidgetEditMode(false)
   console.info("WIDGET_COORDINATES_PASS physical grid/widget/input/avoidance; disabled and active pan; layout preserved")
  }catch(error){console.error("WIDGET_COORDINATES_FAIL",error.message,error.stack)}Qt.quit()}
 }
 Timer {interval:150;running:true;onTriggered:test.runChecks()}
}
''')
    with private_wayland(folder) as env:
        if env is None:
            print("SKIP: widget coordinates require private Niri")
            raise SystemExit(0)
        config = folder / "config/illogical-impulse"
        config.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text())
        data["panelFamily"] = "abyss"
        data.setdefault("performance", {})["keepPanelsWarm"] = True
        data["abyss"]["companion"]["enabled"] = False
        data["background"]["wallpaperPath"] = str(wallpaper)
        # Internal ownership keeps this fixture off the owner's awww socket.
        data["background"]["transition"]["type"] = "alisMelt"
        data["background"]["effects"]["enableBlur"] = False
        data["background"].setdefault("pan", {}).update(zoom=1.0, x=0.0, y=0.0)
        data["background"]["widgets"] = {"clock": {"enable": False},
            "customImage": {"enable": True, "path": str(wallpaper),
                "contentWidth": 220, "contentHeight": 160,
                "x": 240, "y": 200, "locked": True}}
        (config / "config.json").write_text(json.dumps(data))
        env.update(QSG_RHI_BACKEND="opengl", QT_QUICK_CONTROLS_STYLE="Basic",
                   QT_QPA_PLATFORMTHEME="generic")
        result = run_qs(folder, env, timeout=35)
        failures = ["WIDGET_COORDINATES_FAIL", "ReferenceError:", "TypeError:",
                    "Binding loop", "Failed to load configuration", "Unable to assign"]
        if result.returncode or "WIDGET_COORDINATES_PASS" not in result.stdout or any(
                message in result.stdout for message in failures):
            print(result.stdout)
            raise SystemExit(1)
        print("WIDGET_COORDINATES_PASS actual desktop and connected field: output-aligned grid, widget paint, input, avoidance; pan resumes; saved layout unchanged")
