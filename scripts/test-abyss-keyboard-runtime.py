#!/usr/bin/env python3
"""Actual connected keyboard; fake input backend cannot touch the owner keyboard."""
import json,os,tempfile
from pathlib import Path
from native_test_session import private_wayland,run_qs
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='alis-abyss-keyboard-') as name:
 folder=Path(name)
 for entry in ['modules','services','GlobalStates.qml','qmldir','assets','defaults','translations']:(folder/entry).symlink_to(ROOT/entry)
 scripts_dir=folder/'scripts';scripts_dir.mkdir()
 for entry in (ROOT/'scripts').iterdir():
  if entry.name!='native-dispatch':(scripts_dir/entry.name).symlink_to(entry)
 stub=scripts_dir/'native-dispatch'
 stub.write_text('#!/bin/sh\nif [ "$1" = "input-session" ]; then\n  while IFS= read -r line; do\n    printf "%s\\n" "$line" >> "$OSK_LOG"\n    [ "$line" = "quit" ] && break\n  done\n  exit 0\nfi\nprintf "%s\\n" "$*" >> "$OSK_LOG"\n');stub.chmod(0o700)
 (folder/'shell.qml').write_text(r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.abyss
import qs.services.deferred
ShellRoot {
 id:root
 Component.onCompleted:Quickshell.watchFiles=false
 AbyssPerimeter {id:perimeter}
 TestCase {
  id:test;when:false;optional:true
  function check(value,message){if(!value)throw new Error(message)}
  function key(item,label){if(item.keyData?.label===label)return item;for(const child of item.children ?? []){const found=key(child,label);if(found)return found}return null}
  function runChecks(){try {
   tryCompare(Config,"ready",true,4000)
   GlobalStates.deferredPanelsReady=true
   GlobalStates.oskOpen=true
   const name="abyssOutputHost_"+Quickshell.screens[0].name
   tryVerify(()=>perimeter.outputHosts.length>0,8000)
   const win=perimeter.outputHosts[0]
   tryVerify(()=>findChild(win.contentItem,"oskPin")!==null,8000)
   const pin=findChild(win.contentItem,"oskPin"),content=pin.parent.parent.parent.parent
   const participant=content.participant
   check(participant?.identity==="keyboard" && participant.ready,"keyboard did not join the shared field")
   const a=key(content,"a")
   check(a && a.abyss,"keycaps did not use Abyss palette")
   // A 99% reveal can still leave several pixels of valid entrance motion.
   // Measure the fitted body only once its presentation has actually ended.
   tryCompare(participant,"progress",1,3000)
   const keys=findChild(content,"abyssKeyboardKeys")
   check(keys!==null,"actual key layout missing")
   const keyRect=keys.mapToItem(content,0,0,keys.width,keys.height)
   check(Math.abs(content.height-keyRect.height)<1 && Math.abs(participant.depth-content.height-2*participant.padding)<1,"keyboard body kept unused vertical space")
   check(Math.abs(participant.span-content.implicitWidth*participant.fitScale-2*participant.padding)<1,"keyboard frame did not fit its natural content")
   mousePress(a);wait(30);mouseRelease(a);wait(120)
   check(content.pinned,"Pin should default to locked on startup")
   check(Config.options.osk.keepOnTop===true,"Keep OSK on top should default to enabled")
   // Latch a virtual modifier (Shift) before switching layout; layout change must release held modifiers
   const shiftKey=key(content,"Shift")
   check(shiftKey!==null,"Shift key missing before layout switch")
   mousePress(shiftKey);wait(30);mouseRelease(shiftKey);wait(60)
   const layoutBtn=findChild(content,"oskLayout")
   check(layoutBtn!==null,"OSK layout button missing from popup rail")
   mouseClick(layoutBtn);wait(80)
   const picker=findChild(content,"oskLayoutPicker")
   check(picker!==null && picker.visible,"OSK layout picker did not open")
   const pickerRect=picker.mapToItem(content,0,0,picker.width,picker.height)
   check(pickerRect.x>=0 && pickerRect.y>=0 && pickerRect.x+pickerRect.width<=content.width+1 && pickerRect.y+pickerRect.height<=content.height+1,"OSK layout picker overflowed keyboard bounds")
   const deOpt=findChild(content,"oskLayoutOption_DE")
   check(deOpt!==null,"German layout option missing from OSK popup picker")
   mouseClick(deOpt);wait(100)
   check(!picker.visible,"OSK layout picker did not close after selection")
   check(keys.activeLayoutName==="German" && Config.options.osk.layout==="German","OSK popup layout switch did not persist German layout")
   check(Ydotool.shiftMode===0,"Held Shift modifier stayed active after OSK layout switch")
   mouseClick(layoutBtn);wait(80)
   const usOpt=findChild(content,"oskLayoutOption_US")
   check(usOpt!==null,"English (US) layout option missing from OSK popup picker")
   mouseClick(usOpt);wait(100)
   check(keys.activeLayoutName==="English (US)" && Config.options.osk.layout==="English (US)","OSK popup layout switch did not restore English (US)")
   mouseClick(pin);check(!content.pinned,"Pin could not release default startup lock")
   mouseClick(pin);check(content.pinned,"Pin did not re-lock position")
   mouseClick(pin);check(!content.pinned,"Pin could not release before drag")
   const handle=findChild(content,"oskDrag")
   mousePress(handle);mouseMove(handle,handle.width/2+75,handle.height/2-90,100);mouseRelease(handle);wait(200)
   const saved=Array.from(Config.options.abyss.positions).find(p=>p.kind==="keyboard" && p.outputName===win.screen.name)
   check(saved && saved.alignment==="custom" && saved.position>=0 && saved.position<=1,"drag did not save a bounded output position")
   const count=Array.from(Config.options.abyss.positions).length
   mouseClick(findChild(content,"oskClose"));wait(600)
   check(!GlobalStates.oskOpen,"Close did not dismiss keyboard")
   GlobalStates.oskOpen=true
   tryVerify(()=>findChild(win.contentItem,"oskPin")!==null,5000)
   check(Array.from(Config.options.abyss.positions).length===count,"reopen duplicated position preferences")
   GlobalStates.oskOpen=false;wait(600)
   console.info("ABYSS_KEYBOARD_PASS shared-field key-down-up Pin drag output-save close reopen")
  }catch(e){console.error("ABYSS_KEYBOARD_FAIL",e.message,e.stack)}Qt.quit()}
 }
 Timer {interval:100;running:true;onTriggered:test.runChecks()}
}
""")
 with private_wayland(folder) as env:
  if env is None:print('SKIP: connected keyboard requires private Niri');raise SystemExit(0)
  config=folder/'config/alis';config.mkdir(parents=True,exist_ok=True)
  value=json.loads((ROOT/'defaults/config.json').read_text());value['panelFamily']='abyss';value['enabledPanels']=['iiOnScreenKeyboard'];value['abyss']['companion']['enabled']=False;(config/'config.json').write_text(json.dumps(value))
  env.update(OSK_LOG=str(folder/'input.log'),QSG_RHI_BACKEND='opengl')
  result=run_qs(folder,env,timeout=40);output=result.stdout
  if result.returncode or 'ABYSS_KEYBOARD_PASS' not in output or any(e in output for e in ['ABYSS_KEYBOARD_FAIL','ReferenceError:','TypeError:','Unable to assign','Binding loop','Failed to load configuration']):print(output);raise SystemExit(1)
  lines=(folder/'input.log').read_text().splitlines()
  assert 'press 30' in lines and 'release 30' in lines,'typing transport lost press/release: '+repr(lines)
  assert 'release_all' in lines,'Close did not release held modifiers: '+repr(lines)
  print('ABYSS_KEYBOARD_PASS shared-field key-down-up Pin drag output-save close reopen modifier-release (isolated fake input backend)')
