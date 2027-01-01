#!/usr/bin/env python3
"""Native image decode/layout and reused-delegate regression; private cache only."""
from pathlib import Path
import os, shutil, struct, subprocess, tempfile, zlib

ROOT=Path(__file__).resolve().parents[1]
if not shutil.which("qs"):
    print("SKIP: native clipboard images require Quickshell")
    raise SystemExit(0)

def png(width,height):
    def chunk(kind,data):
        return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data)&0xffffffff)
    scan=(b"\0"+bytes([35,170,220,255])*width)*height
    return b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",width,height,8,6,0,0,0))+chunk(b"IDAT",zlib.compress(scan))+chunk(b"IEND",b"")

with tempfile.TemporaryDirectory(prefix="alis-clipboard-image-") as name:
    folder=Path(name)
    for entry in ["services","GlobalStates.qml","qmldir","assets","scripts","defaults","translations"]:
        (folder/entry).symlink_to(ROOT/entry)
    # Directories bootstraps and clears session caches on first use. Keep both
    # the standalone preview and the real Abyss delegate away from owner caches.
    modules=folder/"modules";modules.mkdir()
    for entry in (ROOT/"modules").iterdir():
        if entry.name != "common": (modules/entry.name).symlink_to(entry)
    common=modules/"common";common.mkdir()
    for entry in (ROOT/"modules/common").iterdir():
        if entry.name != "Directories.qml": (common/entry.name).symlink_to(entry)
    (common/"Directories.qml").write_text((ROOT/"modules/common/Directories.qml").read_text().replace(
        "/tmp/quickshell",str(folder/"runtime")))
    config=folder/"config/alis";config.mkdir(parents=True)
    shutil.copy(ROOT/"defaults/config.json",config/"config.json")
    (folder/"one.png").write_bytes(png(200,80))
    (folder/"two.png").write_bytes(png(64,128))
    fake=folder/"cliphist-native-fixture"
    fake.write_text("#!/usr/bin/python3\nimport os,pathlib,sys,time\nroot=pathlib.Path(__file__).parent\nif sys.argv[1:]==['list']:\n time.sleep(float(os.environ.get('ALIS_CLIPBOARD_IMAGE_LIST_DELAY','.35')))\n print('4\\tCopied plain text sample entry')\n print('2\\t[[ binary data image/png ]]')\nelif len(sys.argv)>2 and sys.argv[1]=='decode':\n if sys.argv[2]=='3': time.sleep(.35)\n sys.stdout.buffer.write((root/('one.png' if sys.argv[2] in ('1','3') else 'two.png')).read_bytes())\nelse: sys.exit(91)\n")
    fake.chmod(0o755)
    (folder/"shell.qml").write_text(r'''
import QtQuick
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks
import qs.services.deferred
import qs.modules.abyss.content
ShellRoot {
 id:root
 Component.onCompleted:Quickshell.watchFiles=false
 function named(item,name){if(item.objectName===name)return item;for(const child of item.data ?? item.children ?? []){const result=named(child,name);if(result)return result}return null}
 function namedAll(item,name,out){if(!out)out=[];if(item.objectName===name)out.push(item);for(const child of item.data ?? item.children ?? [])namedAll(child,name,out);return out}
 property int step:0
 property int ticks:0
 function check(ok,message): bool {
  if(ok)return true
  console.error("CLIPBOARD_IMAGE_FAIL",message,"step",root.step,"rows",Cliphist.entries.length);Qt.quit();return false
 }
 FloatingWindow {
  visible:true;implicitWidth:600;implicitHeight:500;color:"#111820"
  CliphistImage {
   id:preview
   x:100;y:20
   width:implicitWidth;height:implicitHeight
   maxWidth:160;maxHeight:100
   imageDecodePath:Quickshell.env("CLIPBOARD_IMAGE_CACHE")
  }
  // Instantiate after selecting the fake backend. Its real refresh must supply
  // the row; assigning entries directly races the outstanding initial list.
  Loader {
   id:abyss;x:0;y:130;width:600;height:350
   active:root.step>=5
   sourceComponent:AbyssClipboardContent {}
  }
 }
 Timer {
  interval:80;repeat:true;running:true
  onTriggered:{
   if(++root.ticks>150){root.check(false,"decode did not settle");return}
   if(!Config.ready)return
   const image=preview.children.find(child=>child.objectName==="clipboardDecodedImage")
   if(root.step===0){
    Config.setNestedValue("clipboard.pinned",["Pinned text sample entry"])
    Cliphist.cliphistBinary=Quickshell.env("CLIPBOARD_IMAGE_DECODER")
    preview.entry="1\t[[ binary data png 200 × 80 ]]";root.step++
   }else if(root.step===1 && image.status===Image.Ready){
    if(!root.check(image.implicitWidth===200 && preview.width===160 && Math.abs(preview.height-64)<.1,"spaced Unicode dimensions decode and display at bounded size"))return
    preview.entry="2\t[[ binary data image/png ]]";root.step++
   }else if(root.step===2 && image.status===Image.Ready && String(preview.source).endsWith('/2')){
    if(!root.check(image.implicitWidth===64 && image.implicitHeight===128 && preview.width>0 && preview.height===100,"dimensionless metadata uses decoded intrinsic pixels"))return
    preview.entry="3\t[[ binary data png 200x80 ]]";root.step++
   }else if(root.step===3){
    preview.entry="2\t[[ binary data png ]]";root.step++
   }else if(root.step===4 && image.status===Image.Ready && String(preview.source).endsWith('/2')){
    if(!root.check(image.implicitWidth===64 && preview.width<=160 && preview.height<=100,"reused delegate never publishes a stale image"))return
    GlobalStates.clipboardOpen=true
    root.step++
   }else if(root.step===5){
    const rendered=abyss.item ? root.namedAll(abyss.item,"abyssClipboardImage").find(i=>i.visible) : null
    const decoded=rendered ? root.named(rendered,"clipboardDecodedImage") : null
    if(!decoded || decoded.status!==Image.Ready)return
    if(!root.check(Cliphist.entries.length===2 && Cliphist.entryId(Cliphist.entries[1])==="2","Abyss row must come from the asynchronous private history backend"))return
    if(!root.check(rendered.visible && rendered.width>0 && rendered.height>0 && decoded.implicitWidth===64,"Abyss clipboard did not display the copied image"))return
    const tabs=[["all","apps"],["text","text_fields"],["image","image"],["pinned","keep"]]
    let firstTabWidth=-1
    for(const pair of tabs){
     const tab=root.named(abyss.item,"abyssClipboardFilter_"+pair[0])
     if(!root.check(tab && tab.text==="" && tab.glyph===pair[1] && String(tab.description ?? "").length>0 && tab.width>0,"filter tab must be icon-only with tooltip description: "+pair[0]))return
     if(firstTabWidth<0) firstTabWidth=tab.width
     else if(!root.check(Math.abs(tab.width-firstTabWidth)<=2,"filter tabs must have equal widths"))return
    }
    const card=root.namedAll(abyss.item,"abyssClipboardImageCard").find(c=>c.visible)
    const textCards=root.namedAll(abyss.item,"abyssClipboardTextCard").filter(c=>c.visible)
    if(!root.check(card && card.color.a===0 && rendered.color.a===0,"copied image card and CliphistImage must match transparent Clipboard background"))return
    if(!root.check(textCards.length===2 && textCards[0].color.a===0 && textCards[1].color.a===0,"copied text & pinned cards must match transparent Clipboard background like image cards"))return
    if(!root.check(textCards[0].radius===card.radius && textCards[1].radius===card.radius,"text cards must share image card corner radius"))return
    if(!root.check(rendered.naturalWidth===64 && rendered.naturalHeight===128,"CliphistImage must expose natural pixel dimensions"))return
    // Row 0 (pinned) is selected by default -> expanded unpin action; rows 1 & 2 -> hidden collapsed actions
    const rows=root.namedAll(abyss.item,"abyssClipboardRow")
    if(!root.check(rows.length===3,"expected 3 visible clipboard rows (1 pinned, 1 text, 1 image)"))return
    const a0=root.named(rows[0],"abyssClipboardRowActions")
    const a1=root.named(rows[1],"abyssClipboardRowActions")
    const a2=root.named(rows[2],"abyssClipboardRowActions")
    if(!root.check(a0 && a0.width>0 && a1 && a1.width===0 && a2 && a2.width===0,"only selected/focused row must reveal sliding actions initially; idle rows must hide actions"))return
    // Move selection to row 1 (plain text with Pin + Delete) and wait for slide animation to settle
    abyss.item.selectedIndex=1
    root.step++
   }else if(root.step===6){
    const rows=root.namedAll(abyss.item,"abyssClipboardRow")
    const a0=root.named(rows[0],"abyssClipboardRowActions")
    const a1=root.named(rows[1],"abyssClipboardRowActions")
    const tc1=root.named(rows[1],"abyssClipboardTextCard")
    const pin1=root.named(rows[1],"abyssClipboardPinButton")
    const del1=root.named(rows[1],"abyssClipboardDeleteButton")
    if(!a0 || !a1 || a0.width>0.5 || a1.width<70)return
    if(!root.check(tc1 && tc1.width+a1.width===rows[1].width,"text card width + sliding actions width must partition row cleanly without overlap"))return
    if(!root.check(pin1 && pin1.enabled && del1 && del1.enabled,"focused text row must enable both Pin and Delete buttons"))return
    // Exercise Power Saver fadeOnlyAnimations parity when moving focus to row 2 (image)
    AbyssRenderPolicy._testProfileOverride="power-saver"
    abyss.item.selectedIndex=2
    root.step++
   }else if(root.step===7){
    const rows=root.namedAll(abyss.item,"abyssClipboardRow")
    const a1=root.named(rows[1],"abyssClipboardRowActions")
    const a2=root.named(rows[2],"abyssClipboardRowActions")
    if(!root.check(a1 && a1.width===0 && a2 && a2.width>0,"power-saver focus switch must collapse row 1 and reveal image row actions immediately"))return
    AbyssRenderPolicy._testProfileOverride=""
    abyss.item.selectedIndex=0
    abyss.item.filterKind="image"
    root.step++
   }else if(root.step===8){
    const grid=abyss.item ? root.named(abyss.item,"abyssClipboardImageGrid") : null
    const tile=grid ? root.named(grid,"abyssClipboardImageTile") : null
    const tileActions=tile ? root.named(tile,"abyssClipboardTileActions") : null
    const gridImg=tile ? root.named(tile,"abyssClipboardImage") : null
    const gridDecoded=gridImg ? root.named(gridImg,"clipboardDecodedImage") : null
    if(!grid || !grid.visible || !tile || !tileActions || !gridImg || !gridDecoded || gridDecoded.status!==Image.Ready)return
    if(!root.check(tileActions.width>=25,"selected gallery tile must reveal delete action"))return
    if(!root.check(tile.color.a===0 && gridImg.color.a===0,"gallery image tile must match transparent Clipboard background"))return
    if(!root.check(grid.columns===2 && tile.width>0 && tile.height>0 && gridImg.width>0 && gridImg.height>0,"Images tab gallery should lay out 2 columns at 600px width"))return
    abyss.width=360
    root.step++
   }else if(root.step===9){
    const grid=abyss.item ? root.named(abyss.item,"abyssClipboardImageGrid") : null
    const tile=grid ? root.named(grid,"abyssClipboardImageTile") : null
    const gridImg=tile ? root.named(tile,"abyssClipboardImage") : null
    if(!root.check(grid && grid.columns===1 && tile && tile.width>0 && gridImg && gridImg.width<=tile.width,"Images tab gallery must adapt cleanly to 1 column at 360px min width"))return
    abyss.width=820
    root.step++
   }else if(root.step===10){
    const grid=abyss.item ? root.named(abyss.item,"abyssClipboardImageGrid") : null
    const tile=grid ? root.named(grid,"abyssClipboardImageTile") : null
    const gridImg=tile ? root.named(tile,"abyssClipboardImage") : null
    if(!root.check(grid && grid.columns===3 && tile && tile.width>0 && gridImg && gridImg.width<=tile.width,"Images tab gallery must adapt cleanly to 3 columns at 820px max width"))return
    console.info("CLIPBOARD_IMAGE_PASS native-binary Unicode-metadata intrinsic-size delegate-reuse bounded-preview Abyss-history icon-tabs transparent-text-and-image-bg auto-hide-slide-actions adaptive-gallery")
    Qt.quit()
   }
  }
 }
}
''')
    env=dict(os.environ,QT_QPA_PLATFORM="offscreen",QSG_RHI_BACKEND="software",
        XDG_CONFIG_HOME=str(folder/"config"),XDG_STATE_HOME=str(folder/"state"),XDG_CACHE_HOME=str(folder/"cache"),XDG_DATA_HOME=str(folder/"data"),
        DISPLAY="",WAYLAND_DISPLAY="",NIRI_SOCKET="",
        CLIPBOARD_IMAGE_CACHE=str(folder/"images"),CLIPBOARD_IMAGE_DECODER=str(fake))
    for key in ["QS_CONFIG_NAME","QS_CONFIG_PATH","QS_MANIFEST"]:env.pop(key,None)
    result=subprocess.run(["dbus-run-session","--","qs","-p",str(folder),"--no-color"],env=env,text=True,capture_output=True,timeout=15)
    output=result.stdout+result.stderr
    bad=["CLIPBOARD_IMAGE_FAIL","ReferenceError:","TypeError:","Binding loop","Unable to assign","is not a type","unavailable"]
    if result.returncode or "CLIPBOARD_IMAGE_PASS" not in output or any(word in output for word in bad):
        print(output);raise SystemExit(1)
    for line in output.splitlines():
        if "CLIPBOARD_IMAGE_PASS" in line:print(line)
