// Presentation only: saved page indices, ordering and visibility remain owned
// by SettingsArrangement. Every applicable destination has exactly one parent.
var definitions = [
 {key:"abyss",name:"Abyss",icon:"water",pages:["abyss","abyss-waves","abyss-modules","abyss-popups","dock","sidebars","dashboard","overview"]},
 {key:"companion-ai",name:"Companion & AI",icon:"water_drop",pages:["companion","ai"]},
 {key:"appearance",name:"Appearance",icon:"palette",pages:["themes","wallpaper","effects","advanced"]},
 {key:"desktop",name:"Desktop",icon:"desktop_windows",pages:["bar","panels","widgets","modules","shell-layout"]},
 {key:"general",name:"General",icon:"settings",pages:["system","monitors","compositor","applications","autostart","shortcuts","about"]},
 {key:"apps",name:"Apps & data",icon:"apps",pages:["default-apps","integrations","services"]},
 {key:"tools",name:"Tools",icon:"build",pages:["tools"]}
];
function parentKey(page) {
 if (!page || page.key === "quick") return "";
 return (definitions.find(group=>group.pages.indexOf(page.key)>=0) || definitions.find(group=>group.key==="general") || definitions[3]).key;
}
function flat(pages,order) {
 const seen=new Set(),result=[];
 for(const index of order) {
  if(!pages[index] || seen.has(index))continue;
  seen.add(index);result.push(Object.assign({},pages[index],{realIndex:index}));
 }
 return result;
}
function entries(pages,order,groupKey,currentPage,editMode) {
 return flat(pages,order);
}
function selected(entry,pages,currentPage) {
 return Boolean(entry && !entry.back && (entry.groupKey ? parentKey(pages[currentPage])===entry.groupKey : entry.realIndex===currentPage));
}
