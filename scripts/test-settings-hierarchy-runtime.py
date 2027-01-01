#!/usr/bin/env python3
"""Private pointer navigation and deep links on the actual Settings chrome."""
import json,tempfile
from pathlib import Path
from native_test_session import private_wayland,run_qs
ROOT=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='alis-settings-hierarchy-') as name:
 folder=Path(name)
 for entry in ['modules','services','GlobalStates.qml','qmldir','assets','scripts','defaults','translations','settings.qml']:(folder/entry).symlink_to(ROOT/entry)
 vault=folder/'vault/.nexus';vault.mkdir(parents=True)
 (vault/'appearance.json').write_text(json.dumps({'cssTheme':'Border','enabledCssSnippets':['user-snippet'],'ownerSetting':42}))
 (folder/'shell.qml').write_text(r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.settings
import qs.services
Window {
 id:root;visible:true;width:1120;height:820;color:"#111820"
 property int frames:0
 Component.onCompleted:Quickshell.watchFiles=false
 Item {id:host;anchors.fill:parent}
 SettingsOverlay {id:overlay;embeddedHost:host;settingsOpen:true}
 TestCase {
  id:test;when:false;optional:true
  function check(value,message){if(!value)throw new Error(message)}
  function find(item,name){if(!item)return null;if(item.objectName===name)return item;for(const child of item.children ?? []){const result=find(child,name);if(result)return result}return null}
  function clickNavigation(name){
   tryVerify(()=>find(host,name)!==null,5000)
   const before=root.frames
   check(host.grabToImage(image=>root.frames++),"navigation frame request failed")
   tryVerify(()=>root.frames>before,2500)
   const button=find(host,name)
   check(button && button.width>0 && button.height>0 && button.enabled,"navigation button unavailable: "+name)
   mouseClick(button,button.width/2,button.height/2)
  }
  function runChecks(){try {
   tryCompare(Config,"ready",true,4000)
   tryCompare(Persistent,"ready",true,4000)
   tryCompare(overlay,"_navigationInitialized",true,4000)
   Config.setNestedValues({"panelFamily":"abyss","performance.reduceAnimations":true})
   tryVerify(()=>find(host,"settingsNav_abyss")!==null,8000)
   overlay.navGroup="";wait(100)
   check(overlay.visibleNavItems.length===overlay.navPageOrder.length,"single-level sidebar did not expose all ordered pages")
   check(!overlay.visibleNavItems.some(item=>Boolean(item.back || item.groupKey)),"single-level sidebar retained nested folder or back rows")
   clickNavigation("settingsNav_abyss");wait(180)
   check(overlay.overlayCurrentPage===2,"Abyss page changed its numeric route: "+overlay.overlayCurrentPage)
   clickNavigation("settingsNav_system");wait(180)
   check(overlay.overlayCurrentPage===1,"System page changed its numeric route: "+overlay.overlayCurrentPage)
   check(SettingsPageRegistry.navigateToKey("services","Search"),"Weather & Search route failed")
   tryVerify(()=>overlay.pageHost?.currentIndex===7,7000)
   check(SettingsPageRegistry.navigateToKey("integrations","Nexus"),"integration deep link is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===38 && overlay.pageHost?.currentItem?.activePlugin==="management" && !overlay.pageHost?.currentItem?.detailOpen,7000)
   check(!AlisIntergration.spacedRepetitionDemanded && !AlisIntergration.exercisesTrackerDemanded,"visiting Integrations eagerly demanded SR/ET workers")
   check(SettingsPageRegistry.navigateToKey("modules","Modules"),"legacy Modules route is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===2,7000)
   check(SettingsPageRegistry.navigateToKey("modules","panels"),"Panels redirect route is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===23 && overlay.pageHost?.currentItem?.settingsPageName==="Sidebars",7000)
   check(SettingsPageRegistry.navigateToKey("sidebars",""),"Sidebars route is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===23 && overlay.pageHost?.currentItem?.settingsPageName==="Sidebars",7000)
   check(SettingsPageRegistry.navigateToKey("edgebars",""),"Edgebars & Corners route is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===41 && overlay.pageHost?.currentItem?.settingsPageName==="Edgebars & Corners",7000)
   check(SettingsPageRegistry.navigateToKey("overview",""),"Overview route is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===29 && overlay.pageHost?.currentItem?.settingsPageName==="Overview",7000)
   check(SettingsPageRegistry.safePageIndex(16)===23,"retired Dashboard Settings slot 16 did not redirect to Panels")
   check(SettingsPageRegistry.safePageIndex(22)===23,"retired Dock Settings slot 22 did not redirect to Panels")
   GlobalStates.dashboardEditRequested=false;GlobalStates.dashboardOpen=false
   check(SettingsPageRegistry.navigateToKey("dashboard",""),"Dashboard edit quick-jump route failed")
   check(GlobalStates.dashboardEditRequested===true && GlobalStates.dashboardOpen===true,"Dashboard quick-jump must open Dashboard Edit mode")
   GlobalStates.dashboardEditRequested=false;GlobalStates.dashboardOpen=false
   GlobalStates.settingsOverlayOpen=true
   check(SettingsPageRegistry.navigateToKey("modules","Alt-Tab"),"Alt-Tab MRU redirect route failed")
   tryVerify(()=>overlay.pageHost?.currentIndex===12,7000)
   check(SettingsPageRegistry.safePageIndex(10)===23,"retired Shell & Interface slot 10 did not redirect to Panels")
   check(SettingsPageRegistry.safePageIndex(11)===23,"retired Waffle slot 11 did not redirect to Panels")
   check(SettingsPageRegistry.navigateToKey("services","To-do & Quick Notes"),"legacy Services deep link is unreachable")
   tryVerify(()=>overlay.pageHost?.currentIndex===38 && overlay.pageHost?.currentItem?.activePlugin==="management",7000)
   overlay.pageHost.currentItem.activateSettingsSearchSection("To-do & Quick Notes")
   check(overlay.pageHost.currentItem.activePlugin==="management","legacy data search lost its destination")
   Config.setNestedValues({"todo.nexus.vaultPath":Quickshell.env("NEXUS_VAULT"),"integrations.nexus.autoTheme":true})
   // Actual theme apply/restore and vault fields belong to Alis-Intergration's native
   // suite. Core navigation must work without activating a missing package.
   check(!AlisIntergration.nexusEnabled && !NexusTheme.enabled && !NexusTheme.busy,
         "missing optional integration activated a worker")
   check(!overlay.hasOwnProperty("navEditMode"),"retired Edit Navigation mode remained on SettingsOverlay")
   check(SettingsLayoutManager.editMode===false,"retired Edit Layout mode was not inert")
   check(overlay.visibleNavItems.length===overlay.navPageOrder.length,"flat navigation order lost pages")
   overlay.settingsOpen=false;wait(200)
   const component=Qt.createComponent("settings.qml")
   check(component.status===Component.Ready,"standalone Settings could not compile: "+component.errorString())
   const standalone=component.createObject(null)
   check(standalone!==null,"standalone Settings could not open")
   tryVerify(()=>standalone.navPageOrder.length>0,3000)
   standalone.currentPage=38;wait(350)
   check(standalone.navGroup==="apps" && standalone.pages[38].key==="integrations","standalone does not share hierarchy and routes")
   standalone.destroy()
   console.info("SETTINGS_HIERARCHY_NATIVE_PASS pointer-parent child Back deep-link legacy-search edit-order standalone")
  }catch(e){console.error("SETTINGS_HIERARCHY_NATIVE_FAIL",e.message,e.stack)}Qt.quit()}
 }
 Timer {interval:100;running:true;onTriggered:test.runChecks()}
}
""")
 with private_wayland(folder) as env:
  if env is None:print('SKIP: Settings native navigation requires private Niri');raise SystemExit(0)
  conf=folder/'config/alis';conf.mkdir(parents=True,exist_ok=True)
  value=json.loads((ROOT/'defaults/config.json').read_text());value['panelFamily']='abyss';(conf/'config.json').write_text(json.dumps(value))
  env.update(QT_QUICK_BACKEND='software',NEXUS_VAULT=str(vault.parent))
  result=run_qs(folder,env,timeout=40);output=result.stdout
  if result.returncode or 'SETTINGS_HIERARCHY_NATIVE_PASS' not in output or any(e in output for e in ['SETTINGS_HIERARCHY_NATIVE_FAIL','ReferenceError:','TypeError:','Unable to assign','Binding loop','Failed to load configuration']):print(output);raise SystemExit(1)
  final=json.loads((vault/'appearance.json').read_text());assert final=={'cssTheme':'Border','enabledCssSnippets':['user-snippet'],'ownerSetting':42},'core changed a vault without its optional integration'
  for line in output.splitlines():
   if 'SETTINGS_HIERARCHY_NATIVE_PASS' in line:print(line)
