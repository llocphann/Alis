"""Evaluate the real Loader binding against surface-lifetime contracts."""
import re
import subprocess


def verify_loader_residency(host: str) -> None:
    loader = host[host.index("id: content\n"):]
    binding = re.search(r"\n\s*active:([\s\S]*?)\n\s*source:", loader)
    assert binding, "body content must expose a Loader activation binding"
    expr = binding.group(1).strip()
    if expr == "root._contentActive":
        wanted = re.search(
            r"\n\s*readonly property bool _contentWanted:([\s\S]*?)\n\s*(?:Timer|property|readonly property|function|on_ContentWantedChanged)",
            host,
        )
        assert wanted, "body content delegating active to root._contentActive must define readonly property bool _contentWanted"
        assert "on_ContentWantedChanged:" in host, "AbyssBodyHost must react to _contentWanted changes"
        assert "function _syncContentActive()" in host, "AbyssBodyHost must sync _contentActive from _contentWanted"
        expr = wanted.group(1)
    subprocess.run(["node", "-e", r'''
const assert=require('node:assert/strict'),vm=require('node:vm');
const closed={embeddedItem:null,residentContent:false,visualResident:false,warmHeld:false,_coldOpenSlideReady:true,_idleEvicted:false,backgroundPreload:false,retainAfterFirstOpen:false,openedOnce:false};
const cases=[
 ['cold closed',{},true,false],
 ['open/retracting', {visualResident:true},true,true],
 ['cold-open slide pending', {visualResident:true,_coldOpenSlideReady:false},true,false],
 ['closed resident Dock',{residentContent:true},true,true],
 ['closed warm canvas',{warmHeld:true},true,true],
 ['idle evicted warm canvas',{warmHeld:true,_idleEvicted:true},true,false],
 ['expired warm canvas',{},true,false],
 ['embedded content',{embeddedItem:{},residentContent:true,visualResident:true,warmHeld:true},true,false],
 ['deferred startup',{residentContent:true,visualResident:true,warmHeld:true},false,false],
];
for(const [label,values,ready,expected] of cases) {
 const actual=vm.runInNewContext(process.argv[1],{
  root:{...closed,...values},GlobalStates:{deferredPanelsReady:ready}
 },{timeout:100});
 assert.equal(actual,expected,label);
}
''', expr], check=True)
