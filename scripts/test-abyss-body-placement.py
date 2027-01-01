#!/usr/bin/env python3
"""Exercise anchor-preserving body allocation, reflow and eviction."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
host_source = (root / "modules/abyss/AbyssBodyHost.qml").read_text()
if 'property bool placementCanStackInward: identity !== "dock"' not in host_source:
    raise SystemExit("FAIL: Dock must opt out of inward allocator stacking")
if "allowInward:root.placementCanStackInward" not in host_source:
    raise SystemExit("FAIL: AbyssBodyHost must publish inward-stacking policy to the allocator")

program = ((root / "modules/abyss/looks/AbyssGeometry.js").read_text() + "\n" + (
    root / "modules/abyss/looks/AbyssBodyPlacement.js"
).read_text() + "\n" + (
    root / "modules/abyss/looks/AbyssVacancyBorrowing.js"
).read_text()).replace(".pragma library", "") + r"""
const assert=require('node:assert/strict');
const edgeInsets={left:16,right:16,top:48,bottom:16};

function overlap(a,b,gap=0) {
 return a.x<b.x+b.width+gap && a.x+a.width+gap>b.x
     && a.y<b.y+b.height+gap && a.y+a.height+gap>b.y;
}
function request(id,edge,order,depth=200,along=300,span=420,options={}) {
 const padding=options.padding ?? 14;
 const record=panel(1200,900,edgeInsets,edge,along,span,depth,1,padding,[],true);
 return {id,open:true,order,priority:options.priority ?? 0,padding,
   allowInward:options.allowInward ?? true,
   stackPolicy:options.stackPolicy ?? "",
   stackProximity:options.stackProximity ?? 24,
   minSpan:Math.min(record.span,options.minSpan ?? 220),
   minDepth:Math.min(record.targetDepth,options.minDepth ?? 120),record};
}
function center(record) { return record.along+record.span/2; }
function verify(requests,result) {
 const rects=[];
 for(const request of requests) {
  const placement=result[request.id];
  if(!placement?.visible) continue;
  assert(Math.abs((placement.along+placement.span/2)-center(request.record))<1e-6,
      'physical Edge anchor center is retained');
  assert(placement.span+1e-6>=request.minSpan && placement.depth+1e-6>=request.minDepth,
      'reflow never crosses readable minima');
  const record=placedPanel(1200,900,edgeInsets,request.record.edge,
      request.record.along,request.record.span,request.record.targetDepth,1,
      request.padding,[],true,placement);
  assert.deepEqual(record.content,placement.content,
      'field, content, allocator and input share exact coordinates');
  const content=record.content;
  assert(content.x>=edgeInsets.left-.01 && content.y>=edgeInsets.top-.01
      && content.x+content.width<=1184.01 && content.y+content.height<=884.01,
      'allocated content stays inside the viewport');
  for(const other of rects) assert(!overlap(content,other,23.99),
      'visible bodies retain the configured content gap');
  rects.push(content);
 }
}

for(const edge of ['top','bottom','left','right']) {
 const requests=[request('old',edge,1),request('middle',edge,2),request('new',edge,3)];
 const snapshot=JSON.stringify(requests);
 const result=arrange(requests,1200,900,edgeInsets);
 verify(requests,result);
 assert(result.old.visible && result.middle.visible && result.new.visible);
 assert.equal(result.new.inward,0,'newest body keeps the direct Edge slot');
 assert(result.old.inward>result.middle.inward && result.middle.inward>0,
     'older same-anchor bodies stack inward without lateral relocation');
 assert.equal(result.new.shrunk,false,'roomy layouts retain requested dimensions');
 assert.equal(JSON.stringify(requests),snapshot,'allocator never mutates caller requests');
 const fading=placedPanel(1200,900,edgeInsets,edge,
     requests[0].record.along,requests[0].record.span,requests[0].record.targetDepth,.4,
     requests[0].padding,[],true,result.old);
 assert(Math.abs((fading.along+fading.span/2)-center(requests[0].record))<1e-6,
     'reveal frames retain the same anchor');
}

// Pyramid grouping follows the common case: different anchors on one Edge
// whose requested content intervals overlap (or are within the 24 px clearance).
// Outsiders keep their legacy slots while connected neighborhood members
// deterministically reorder those slots by resting area.
const pyramidLarge=request('pyramidLarge','top',1,260,400,400,{stackPolicy:'pyramid'});
const pyramidSmall=request('pyramidSmall','top',3,140,650,260,{stackPolicy:'pyramid'});
const remote=request('remote','top',2,180,40,250,{stackPolicy:'pyramid'});
const expectedOrder=['pyramidLarge','remote','pyramidSmall'];
const permutations=[
 [pyramidLarge,pyramidSmall,remote],
 [pyramidLarge,remote,pyramidSmall],
 [pyramidSmall,pyramidLarge,remote],
 [pyramidSmall,remote,pyramidLarge],
 [remote,pyramidLarge,pyramidSmall],
 [remote,pyramidSmall,pyramidLarge]
];
for(const permutation of permutations)
 assert.deepEqual(_orderedRequests(permutation).map(request=>request.id),expectedOrder,
     'pyramid ordering is deterministic and preserves outsider legacy slots');

const pyramidPair=[pyramidLarge,pyramidSmall];
let pyramidPacked=arrange(pyramidPair,1200,900,edgeInsets);
assert.equal(pyramidPacked.pyramidLarge.inward,0,
    'larger same-neighborhood popup owns the physical Edge tier');
assert(pyramidPacked.pyramidSmall.inward>0,
    'overlapping different-anchor popup stacks inward');

const crowded=[
 request('settings','bottom',1,760,80,1040,{minSpan:520,minDepth:240}),
 request('osd','bottom',2,200,400,420,{minSpan:220,minDepth:120})
];
let packed=arrange(crowded,1200,900,edgeInsets);
verify(crowded,packed);
assert(packed.osd.visible && packed.settings.visible,
    'older content reflows before it is evicted');
assert(packed.settings.shrunk,'constrained older content reports reflow');
assert(Math.abs((packed.settings.along+packed.settings.span/2)-center(crowded[0].record))<1e-6,
    'reflow keeps the requested physical anchor');

const impossible=[
 request('settings','bottom',1,760,80,1040,{minSpan:1040,minDepth:700}),
 request('osd','bottom',2,200,400,420,{minSpan:420,minDepth:200})
];
packed=arrange(impossible,1200,900,edgeInsets);
assert(packed.osd.visible && packed.settings.evicted && !packed.settings.visible,
    'lower-priority body is evicted only after readable minima cannot fit');
impossible[1].open=false;
packed=arrange(impossible,1200,900,edgeInsets);
assert(packed.settings.visible && !packed.settings.evicted,
    'evicted body automatically becomes placeable when the newer body closes');

const mixed=[
 request('left','left',1,250,140,420,{minSpan:240,minDepth:140}),
 request('top','top',2,220,240,500,{minSpan:260,minDepth:140}),
 request('bottom','bottom',3,220,430,420,{minSpan:240,minDepth:140}),
 request('right','right',4,240,180,440,{minSpan:240,minDepth:140})
];
packed=arrange(mixed,1200,900,edgeInsets);
verify(mixed,packed);
assert(Object.values(packed).filter(p=>p.visible).length>=3,
    'perpendicular bodies partition/reflow rather than all collapsing');
mixed[0].priority=2;
packed=arrange(mixed,1200,900,edgeInsets);
assert(packed.left.visible && packed.left.inward===0 && !packed.left.shrunk,
    'modal/high-priority body retains its direct anchor and requested size');

// Dock is edge-locked: it may yield by retracting, but it must never become
// a floating inner-tier panel when a higher-priority surface owns its space.
const dock=request('dock','bottom',1,96,390,420,{
 priority:-1,minSpan:420,minDepth:96,allowInward:false
});
const blocker=request('dockBlocker','bottom',2,180,320,560,{
 minSpan:560,minDepth:180
});
packed=arrange([dock,blocker],1200,900,edgeInsets);
assert(blocker.open && packed.dock.evicted && !packed.dock.visible,
    'edge-locked Dock retracts when its physical Edge slot is unavailable');
assert.equal(packed.dock.inward,0,
    'edge-locked Dock is never reassigned to an inward tier');
blocker.open=false;
packed=arrange([dock,blocker],1200,900,edgeInsets);
assert(packed.dock.visible && !packed.dock.evicted,
    'edge-locked Dock restores automatically when the conflict clears');
assert.equal(packed.dock.inward,0,
    'restored Dock returns to the physical Edge');

assert.deepEqual(arrange([],1200,900,edgeInsets),{});

// Dashboard + 1 or 2 Sidebars: Dashboard keeps full width while both Sidebars
// shrink width at inward=0 instead of closing or being pushed inward.
const hdInsets={left:14,right:14,top:40,bottom:14};
function hdRequest(id,edge,order,depth,along,span,options={}) {
 const padding=options.padding ?? 14;
 const record=panel(1920,1080,hdInsets,edge,along,span,depth,1,padding,[],options.largeSurface ?? true);
 return {id,open:true,order,priority:options.priority ?? 0,intentWeight:options.intentWeight ?? 0,padding,
   allowInward:options.allowInward ?? true,
   allowLateralShift:options.allowLateralShift ?? (options.maxLateralShift > 0),
   maxLateralShift:options.maxLateralShift,
   cooperativeShrink:options.cooperativeShrink ?? false,
   cooperativePeer:options.cooperativePeer ?? false,
   stackPolicy:options.stackPolicy ?? '',
   preserveAspect:options.preserveAspect ?? false,
   minSpan:Math.min(record.span,options.minSpan ?? (options.largeSurface ? 520 : 220)),
   minDepth:Math.min(record.targetDepth,options.minDepth ?? (options.largeSurface ? 360 : 120)),record};
}
const leftSb=hdRequest('leftPanel','left',1,460,190,700,{priority:2,largeSurface:false});
const rightSb=hdRequest('rightPanel','right',2,460,190,700,{priority:2,largeSurface:false});
const dash=hdRequest('dashboard','top',3,818,268,1384,{priority:3,largeSurface:true});
let hdPacked=arrange([leftSb,rightSb,dash],1920,1080,hdInsets);
assert(hdPacked.dashboard.visible && !hdPacked.dashboard.shrunk,'Dashboard keeps full dimensions');
assert(hdPacked.leftPanel.visible && hdPacked.leftPanel.inward===0 && hdPacked.leftPanel.shrunk && hdPacked.leftPanel.depth===258,
    'Left sidebar shrinks width to exact gap beside Dashboard');
assert(hdPacked.rightPanel.visible && hdPacked.rightPanel.inward===0 && hdPacked.rightPanel.shrunk && hdPacked.rightPanel.depth===258,
    'Right sidebar shrinks width to exact gap beside Dashboard');

// Overview hovered first (order=1, prio=2) then Sidebar opened second (order=2, prio=1):
// Overview stays full size and Sidebar scales down below Overview at inward=0.
const ovFirst=hdRequest('overview','top',1,232,100,1720,{priority:2,largeSurface:false,preserveAspect:true});
const sbSecond=hdRequest('leftPanel','left',2,460,190,700,{priority:1,largeSurface:false});
hdPacked=arrange([ovFirst,sbSecond],1920,1080,hdInsets);
assert(hdPacked.overview.visible && !hdPacked.overview.shrunk && hdPacked.overview.inward===0,
    'Overview hovered first retains full size at top edge');
assert(hdPacked.leftPanel.visible && hdPacked.leftPanel.inward===0 && hdPacked.leftPanel.shrunk && hdPacked.leftPanel.along===268,
    'Sidebar opened after Overview scales down below Overview at inward=0');

// Sidebar opened first (order=1, prio=2) then Overview hovered second (order=2, prio=1):
// Sidebar stays full size and Overview scales down above Sidebar at inward=0.
const sbFirst=hdRequest('leftPanel','left',1,460,190,700,{priority:2,largeSurface:false});
const ovSecond=hdRequest('overview','top',2,232,100,1720,{priority:1,largeSurface:false,preserveAspect:true});
hdPacked=arrange([sbFirst,ovSecond],1920,1080,hdInsets);
assert(hdPacked.leftPanel.visible && !hdPacked.leftPanel.shrunk && hdPacked.leftPanel.inward===0,
    'Sidebar opened first retains full size at left edge');
assert(hdPacked.overview.visible && hdPacked.overview.inward===0 && hdPacked.overview.shrunk && hdPacked.overview.depth===154,
    'Overview opened after Sidebar scales down at top edge instead of jumping to bottom');

// Edgebar + Sidebar same-priority order rules:
// 1. Edgebar first (order=1, prio=2), Sidebar second (order=2, prio=2) -> Sidebar at inward=0, Edgebar pushed outward at full size.
const ebFirst=hdRequest('quickNotes','left',1,346,696,370,{priority:2,largeSurface:false});
const sbAfterEb=hdRequest('leftPanel','left',2,460,190,700,{priority:2,largeSurface:false});
hdPacked=arrange([ebFirst,sbAfterEb],1920,1080,hdInsets);
assert(hdPacked.leftPanel.visible && hdPacked.leftPanel.inward===0 && !hdPacked.leftPanel.shrunk,
    'Sidebar opened after Edgebar claims inward=0 at full size');
assert(hdPacked.quickNotes.visible && hdPacked.quickNotes.inward===456 && !hdPacked.quickNotes.shrunk,
    'Edgebar opened first is pushed outward to inward=456 while keeping full original size');

// 2. Sidebar first (order=1, prio=2), Edgebar second (order=2, prio=2) -> Edgebar at inward=0, Sidebar pushed outward at full size.
const sbBeforeEb=hdRequest('leftPanel','left',1,460,190,700,{priority:2,largeSurface:false});
const ebSecond=hdRequest('quickNotes','left',2,346,696,370,{priority:2,largeSurface:false});
hdPacked=arrange([sbBeforeEb,ebSecond],1920,1080,hdInsets);
assert(hdPacked.quickNotes.visible && hdPacked.quickNotes.inward===0 && !hdPacked.quickNotes.shrunk,
    'Edgebar opened after Sidebar claims inward=0 at full size');
assert(hdPacked.leftPanel.visible && hdPacked.leftPanel.inward===342 && !hdPacked.leftPanel.shrunk,
    'Sidebar opened first is pushed outward to inward=342 while keeping full original size');

// Cooperative shrinking (A1): Dashboard + 2 Sidebars on 1920x1080 share width cleanly
// above readable minimums (320px Left, 360px Right, 920px Dashboard) with zero crushing.
const coopLeft=hdRequest('leftPanel','left',1,460,190,700,{priority:2,intentWeight:1,largeSurface:false,minDepth:320,minSpan:320,cooperativePeer:true});
const coopRight=hdRequest('rightPanel','right',2,460,190,700,{priority:2,intentWeight:0,largeSurface:false,minDepth:360,minSpan:420,cooperativePeer:true});
const coopDash=hdRequest('dashboard','bottom',3,818,249,1422,{priority:3,intentWeight:2,largeSurface:true,minSpan:920,minDepth:460,cooperativeShrink:true});
hdPacked=arrange([coopLeft,coopRight,coopDash],1920,1080,hdInsets);
assert(hdPacked.dashboard.visible && hdPacked.dashboard.shrunk && hdPacked.dashboard.span>=920,
    'Dashboard cooperatively narrows within its readable minimum');
assert(hdPacked.leftPanel.visible && hdPacked.leftPanel.depth>=320,
    'Left sidebar stays at or above 320px readable minimum');
assert(hdPacked.rightPanel.visible && hdPacked.rightPanel.depth>=360,
    'Right sidebar stays at or above 360px readable minimum');

// Bounded tangential lateral shift (A2 #1): partially overlapping same-edge popup shifts
// along the edge at inward=0 before shrinking or Pyramid stacking.
const latA=hdRequest('latA','top',1,180,400,360,{priority:1,stackPolicy:'pyramid',maxLateralShift:220,largeSurface:false});
const latB=hdRequest('latB','top',2,180,660,260,{priority:0,stackPolicy:'pyramid',maxLateralShift:220,largeSurface:false});
hdPacked=arrange([latA,latB],1920,1080,hdInsets);
assert(hdPacked.latB.visible && hdPacked.latB.inward===0 && !hdPacked.latB.shrunk && Math.abs(hdPacked.latB.lateralShift)>0,
    'Partially overlapping same-edge popup shifts laterally along the same edge before stacking inward');

// Modal Polkit + bottom overlays (Files, Dashboard, Settings, Nexus) on 1920x1200 and 1920x1080:
// Polkit keeps full size below top bar, never welds via SDF with bottom overlays, and bottom overlays
// shrink gracefully without overlapping or clipping Polkit controls.
function polkitScenario(vw, vh, ovId, ovW, ovH, ovMinW, ovMinH) {
    const barInsets={left:10,right:10,top:48,bottom:10};
    const bodyInsets={left:10,right:10,top:10,bottom:10};
    const pad=20;
    const polSpan=400+pad*2, polDepth=250+pad*2;
    const polRec=panel(vw,vh,barInsets,'top',(vw-polSpan)/2,polSpan,polDepth,1,pad,[],false);
    const polReq={id:'polkit',open:true,order:10,priority:5,intentWeight:2,intent:'modal',padding:pad,
        allowInward:true,allowLateralShift:false,allowPerpendicularShift:false,
        edgeInsets:barInsets,minSpan:polSpan,minDepth:polDepth,record:polRec};
    const ovSpan=ovW, ovDepth=ovH;
    const ovRec=panel(vw,vh,bodyInsets,'bottom',(vw-ovSpan)/2,ovSpan,ovDepth,1,pad,[],true);
    const ovReq={id:ovId,open:true,order:2,priority:3,intentWeight:2,intent:'overlay',padding:pad,
        allowInward:true,cooperativeShrink:true,edgeInsets:bodyInsets,
        minSpan:Math.min(ovSpan,ovMinW),minDepth:Math.min(ovDepth,ovMinH),record:ovRec};
    const placed=arrange([polReq,ovReq],vw,vh,bodyInsets,24,[],24);
    assert(placed.polkit.visible && !placed.polkit.shrunk && placed.polkit.inward===0,
        `${ovId} (${vw}x${vh}): Polkit remains unshrunk at direct top slot`);
    assert(placed[ovId].visible, `${ovId} (${vw}x${vh}): bottom overlay remains visible below Polkit`);
    const polSurfBottom = barInsets.top + placed.polkit.depth;
    const ovSurfTop = vh - bodyInsets.bottom - placed[ovId].depth;
    assert(ovSurfTop - polSurfBottom >= 31.9,
        `${ovId} (${vw}x${vh}): painted surface separation (${ovSurfTop - polSurfBottom}) exceeds SDF connectionSoftness (24px)`);
    assert(placed[ovId].content.y - (placed.polkit.content.y + placed.polkit.content.height) >= 71.9,
        `${ovId} (${vw}x${vh}): readable content clearance preserved`);
}
for (const [vw, vh] of [[1920, 1200], [1920, 1080]]) {
    polkitScenario(vw, vh, 'files', Math.min(1680, vw*0.9), Math.min(1080, vh*0.9), Math.round(vw*0.48), Math.round(vh*0.52));
    polkitScenario(vw, vh, 'dashboard', vw*0.72+40, vh*0.72+40, Math.round(vw*0.48), Math.round(vh*0.52));
    polkitScenario(vw, vh, 'settings', vw*0.72+40, vh*0.72+40, Math.round(vw*0.48), Math.round(vh*0.52));
    polkitScenario(vw, vh, 'nexus', Math.min(1680, vw*0.9), Math.min(1080, vh*0.9), Math.round(vw*0.48), Math.round(vh*0.52));
}
// Tight viewport (1366x768) where bottom overlay minimumDepth (430px) cannot fit under modal Polkit (290px)
{
    const barInsets={left:10,right:10,top:48,bottom:10};
    const bodyInsets={left:10,right:10,top:10,bottom:10};
    const pad=20;
    const polRec=panel(1366,768,barInsets,'top',(1366-440)/2,440,290,1,pad,[],false);
    const polReq={id:'polkit',open:true,order:10,priority:5,intentWeight:2,intent:'modal',padding:pad,
        edgeInsets:barInsets,minSpan:440,minDepth:290,record:polRec};
    const ovRec=panel(1366,768,bodyInsets,'bottom',(1366-1200)/2,1200,680,1,pad,[],true);
    const ovReq={id:'files',open:true,order:2,priority:3,intentWeight:2,intent:'overlay',padding:pad,
        edgeInsets:bodyInsets,minSpan:760,minDepth:430,record:ovRec};
    const evicted=arrange([polReq,ovReq],1366,768,bodyInsets,24,[],24);
    assert(evicted.polkit.visible && !evicted.polkit.shrunk && evicted.files.evicted,
        'Lower-priority overlay yields/evicts cleanly on tight viewports instead of colliding with Polkit');
    polReq.open=false;
    const restored=arrange([polReq,ovReq],1366,768,bodyInsets,24,[],24);
    assert(restored.files.visible && !restored.files.evicted,
        'Overlay restores automatically after Polkit closes');
}

// Detached Island popups must never shove Screen Edge popups/Pyramids or push
// a Screen Edge popup onto an inward SDF pillar underneath a floating Island.
{
    const ins={left:10,right:10,top:10,bottom:10};
    const pad=14;
    const batRec=panel(1920,1200,ins,'top',1564,346,450,1,pad,[],false);
    const batReq={id:'battery',open:true,order:10,priority:0,intentWeight:0,intent:'hover',padding:pad,
        allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',
        floatingPopup:false,edgeInsets:ins,minSpan:346,minDepth:450,record:batRec};
    const weatherRec=panel(1920,1200,ins,'top',866,785,304,1,pad,[],false);
    const weatherReq={id:'weather',open:true,order:11,priority:0,intentWeight:0,intent:'hover',padding:pad,
        allowInward:false,allowLateralShift:true,maxLateralShift:240,stackPolicy:'pyramid',
        floatingPopup:true,minimumInward:48,edgeInsets:ins,minSpan:785,minDepth:304,record:weatherRec};
    const mix1=arrange([batReq,weatherReq],1920,1200,ins,24,[],24);
    assert(mix1.battery.visible && mix1.battery.inward===0 && mix1.battery.lateralShift===0,
        'Screen Edge battery must stay anchored at inward=0 without an inward stalk when Island weather opens');
    assert(mix1.weather.visible && mix1.weather.inward===48 && mix1.weather.content.x + mix1.weather.content.width <= mix1.battery.content.x - 24 + 0.5,
        'Floating Island weather shifts laterally clear of Screen Edge battery instead of colliding or pushing battery inward');

    // 3-tier Screen Edge Pyramid + wide overlapping floating Island popup:
    // Screen Edge Pyramid stays completely undisturbed while Island popup still opens cleanly.
    const resRec=panel(1920,1200,ins,'top',514,355,178,1,pad,[],false);
    const clkRec=panel(1920,1200,ins,'top',603,676,320,1,pad,[],false);
    const bat2Rec=panel(1920,1200,ins,'top',948,332,436,1,pad,[],false);
    const islRec=panel(1920,1200,ins,'top',1105,785,304,1,pad,[],false);
    const mix2=arrange([
        {id:'resources',open:true,order:20,priority:0,intentWeight:0,padding:pad,allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,minSpan:355,minDepth:178,record:resRec},
        {id:'clock',open:true,order:21,priority:0,intentWeight:0,padding:pad,allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,minSpan:676,minDepth:320,record:clkRec},
        {id:'battery2',open:true,order:22,priority:0,intentWeight:0,padding:pad,allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,minSpan:332,minDepth:436,record:bat2Rec},
        {id:'weatherIsland',open:true,order:23,priority:0,intentWeight:0,padding:pad,allowInward:false,allowLateralShift:true,maxLateralShift:240,stackPolicy:'pyramid',floatingPopup:true,minimumInward:48,edgeInsets:ins,minSpan:785,minDepth:304,record:islRec},
    ],1920,1200,ins,24,[],24);
    assert(mix2.clock.visible && mix2.clock.inward===0 && Math.abs(mix2.clock.along - 603) < 0.5,
        'Screen Edge Pyramid base (clock) must not be shoved sideways by floating Island popup');
    assert(mix2.battery2.visible && mix2.battery2.inward > 0,
        'Screen Edge Pyramid tier-2 (battery2) remains cleanly stacked under clock');
    assert(mix2.weatherIsland.visible && mix2.weatherIsland.inward===48,
        'Floating Island popup still opens cleanly in floating layer without disturbing Screen Edge Pyramid');

    // Even a higher-priority pinned Island popup must never force a Screen Edge popup into an inward stalk or evict it.
    const pinnedIsland=Object.assign({},weatherReq,{id:'pinnedIsland',priority:2,intentWeight:1,intent:'explicit'});
    const mix3=arrange([batReq,pinnedIsland],1920,1200,ins,24,[],24);
    assert(mix3.pinnedIsland.visible && mix3.pinnedIsland.lateralShift===0 && mix3.pinnedIsland.inward===48,
        'Pinned Island popup stays cleanly anchored in floating layer');
    assert(mix3.battery.visible && !mix3.battery.evicted && mix3.battery.inward===0,
        'Screen Edge popup must remain visible at inward=0 instead of being evicted or stalk-stacked by a pinned Island popup');

    // Pinned Island + 2 overlapping Screen Edge popups: Screen Edge popups still form a clean Pyramid with each other.
    const mix4=arrange([
        pinnedIsland,
        {id:'clk4',open:true,order:30,priority:0,intentWeight:0,padding:pad,allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,minSpan:676,minDepth:320,record:clkRec},
        {id:'bat4',open:true,order:31,priority:0,intentWeight:0,padding:pad,allowInward:true,allowLateralShift:true,maxLateralShift:220,stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,minSpan:332,minDepth:436,record:bat2Rec},
    ],1920,1200,ins,24,[],24);
    assert(mix4.pinnedIsland.visible && mix4.clk4.visible && mix4.bat4.visible,
        'Pinned Island + Screen Edge Pyramid members must all remain visible without eviction');
    assert(mix4.clk4.inward===0 && mix4.bat4.inward>0,
        'Screen Edge Pyramid stacking remains intact alongside a pinned Island popup');
}

// Co-tier Pyramid repacking + Pyramid monotonicity:
// 7-popup Top-Edge Pyramid (`workspaces`, `launcher`, `resources`, `displays`, `media`, `calendar`, `weather`):
// Larger `resources` packs into Tier-1 beside shifted `displays`+`weather`, while smaller `launcher`
// MUST sit outermost directly below `resources` (never sneaking above `resources` into a Tier-1 slot).
{
    const ins={left:10,right:10,top:38,bottom:10};
    const pad=12;
    function mkTop(id,along,span,depth,order,opts={}) {
        const rec=panel(1920,1200,ins,'top',along,span,depth,1,pad,[],false);
        const baseShift=Math.min(Math.max(240,Math.round(1920*0.24)),Math.max(160,Math.round(span*0.85)));
        return {
            id,open:true,order,priority:opts.priority ?? 0,intentWeight:0,padding:pad,
            allowInward:true,allowLateralShift:true,maxLateralShift:baseShift,
            stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,
            joinedEdge:opts.joinedEdge ?? '',minSpan:span,minDepth:depth,record:rec
        };
    }
    const reqs7=[
        mkTop('workspaces',10,1800,220,1,{priority:2,joinedEdge:'left'}),
        mkTop('launcher',10,220,155,2,{joinedEdge:'left'}),
        mkTop('resources',10,360,165,3,{joinedEdge:'left'}),
        mkTop('displays',440,610,320,4),
        mkTop('media',680,400,300,5),
        mkTop('calendar',860,580,270,6),
        mkTop('weather',920,770,270,7),
    ];
    const p7=arrange(reqs7,1920,1200,ins,16,[],16);
    for (const k of ['workspaces','launcher','resources','displays','media','calendar','weather']) {
        assert(p7[k].visible && !p7[k].evicted, `${k} must be visible in 7-popup Pyramid`);
    }
    assert.equal(p7.media.inward, p7.displays.inward,
        `larger media must co-pack on Tier 1 beside displays & weather (media=${p7.media.inward}, displays=${p7.displays.inward})`);
    assert(p7.launcher.inward > p7.resources.inward,
        `smaller launcher (${p7.launcher.inward}) must stack outward below resources (${p7.resources.inward})`);
    assert(p7.launcher.inward > p7.displays.inward && p7.launcher.inward > p7.media.inward,
        `launcher (${p7.launcher.inward}) must occupy the outermost tier`);

    // 5-popup subset (`workspaces`, `launcher`, `resources`, `displays`, `weather`):
    // `resources` co-packs onto Tier 1 beside shifted `displays` + `weather`, and smaller
    // `launcher` stacks directly below `resources` at Tier 2.
    const reqs5=[
        mkTop('workspaces',10,1800,220,1,{priority:2,joinedEdge:'left'}),
        mkTop('launcher',10,220,155,2,{joinedEdge:'left'}),
        mkTop('resources',10,360,165,3,{joinedEdge:'left'}),
        mkTop('displays',440,610,320,4),
        mkTop('weather',920,770,270,5),
    ];
    const p5=arrange(reqs5,1920,1200,ins,16,[],16);
    assert.equal(p5.resources.inward, p5.displays.inward,
        `5-popup: resources must co-pack on Tier 1 beside displays (${p5.resources.inward} vs ${p5.displays.inward})`);
    assert(p5.launcher.inward > p5.resources.inward,
        `5-popup: smaller launcher (${p5.launcher.inward}) must stack outward below resources (${p5.resources.inward})`);

    // Tight viewport (1366x768) where resources cannot fit on Tier 1 beside displays:
    // smaller launcher STILL must stack outward below resources (never invert into Tier 1 above resources).
    function mkTight(id,along,span,depth,order,opts={}) {
        const rec=panel(1366,768,ins,'top',along,span,depth,1,pad,[],false);
        const baseShift=Math.min(Math.max(240,Math.round(1366*0.24)),Math.max(160,Math.round(span*0.85)));
        return {
            id,open:true,order,priority:opts.priority ?? 0,intentWeight:0,padding:pad,
            allowInward:true,allowLateralShift:true,maxLateralShift:baseShift,
            stackPolicy:'pyramid',floatingPopup:false,edgeInsets:ins,
            joinedEdge:opts.joinedEdge ?? '',minSpan:span,minDepth:depth,record:rec
        };
    }
    const tightReqs=[
        mkTight('workspaces',10,1300,140,1,{priority:2,joinedEdge:'left'}),
        mkTight('launcher',10,200,120,2,{joinedEdge:'left'}),
        mkTight('resources',10,360,130,3,{joinedEdge:'left'}),
        mkTight('displays',420,560,180,4),
        mkTight('weather',820,500,180,5),
    ];
    const pTight=arrange(tightReqs,1366,768,ins,16,[],16);
    if (pTight.launcher.visible && pTight.resources.visible) {
        assert(pTight.launcher.inward > pTight.resources.inward,
            `tight viewport: smaller launcher (${pTight.launcher.inward}) must never sit shallower than resources (${pTight.resources.inward})`);
    }
}
// System Tray + Battery Pyramid monotonicity (`media_1798798239939_d56d3db4.jpg` regression):
// Small `systray` popup must NEVER occupy Tier 1 above larger `battery`!
{
    const ins={left:10,top:34,right:10,bottom:10};
    function mkTrayCase(id,along,span,depth,order,opts={}){
        const pad=12;
        const rec={edge:'top',along,span,depth,targetDepth:depth,content:{x:along+pad,y:ins.top+pad,width:span-2*pad,height:depth-2*pad}};
        return {
            id,open:true,order,priority:opts.priority ?? 0,intentWeight:0,padding:pad,
            allowInward:true,allowLateralShift:true,maxLateralShift:Math.min(460,Math.max(160,span*0.85)),
            stackPolicy:'pyramid',pyramidAnchor:true,floatingPopup:false,edgeInsets:ins,
            joinedEdge:opts.joinedEdge ?? '',minSpan:span*0.7,minDepth:depth*0.7,record:rec
        };
    }
    const p7Tray=arrange([
        mkTrayCase('workspaces',60,1780,210,1,{priority:2}),
        mkTrayCase('displays',250,610,350,2),
        mkTrayCase('weather',840,770,320,3),
        mkTrayCase('calendar',820,580,310,4),
        mkTrayCase('media',440,400,340,5),
        mkTrayCase('battery',1560,346,390,6,{joinedEdge:'right'}),
        mkTrayCase('systray',1680,210,130,7,{joinedEdge:''}),
    ],1920,1200,ins,18,[],24);
    assert(p7Tray.battery.visible && p7Tray.systray.visible && p7Tray.media.visible,
        'p7Tray: battery, media, and systray must all be visible');
    assert(p7Tray.systray.inward > p7Tray.battery.inward,
        `p7Tray: smaller systray (${p7Tray.systray.inward}) must stack outward below battery (${p7Tray.battery.inward})`);
    assert(p7Tray.media.inward <= 560,
        `p7Tray: media (${p7Tray.media.inward}) must stay on Tier 2 beneath shifted displays rather than dropping to Tier 3`);

    const pTightTray=arrange([
        mkTrayCase('workspaces',60,1780,200,1,{priority:2}),
        mkTrayCase('displays',250,660,340,2),
        mkTrayCase('weather',845,860,310,3),
        mkTrayCase('calendar',825,560,300,4),
        mkTrayCase('media',440,390,330,5),
        mkTrayCase('battery',1564,346,380,6,{joinedEdge:'right'}),
        mkTrayCase('systray',1540,210,130,7),
    ],1920,1200,ins,18,[],24);
    if (pTightTray.battery.visible && pTightTray.systray.visible) {
        assert(pTightTray.systray.inward > pTightTray.battery.inward,
            `pTightTray: smaller systray (${pTightTray.systray.inward}) must never invert above battery (${pTightTray.battery.inward})`);
    }
}

// 7-popup mixed Left-Sidebar + QuickNotes + Top-Edge Pyramid (`media_1798800986721_19600d1d.jpg` regression):
// 1. Cross-edge fused inward peers close the U-shaped bottom pocket beneath `leftPanel` (flush with `media`).
// 2. `resources` aligns flush on its right side with `quickNotes` directly below it.
// 3. Shrunk `preserveAspect` `workspaces` trims unused empty overhang past `weather`'s right edge.
{
    const ins={left:10,top:34,right:10,bottom:10};
    const pad=9;
    function mkTop7(id,along,span,depth,order,opts={}) {
        const rec=panel(1920,1200,ins,'top',along,span,depth,1,pad,[],false,opts.joinedEdge ?? '');
        const baseShift=Math.min(Math.max(240,Math.round(1920*0.24)),Math.max(160,Math.round(span*0.85)));
        return {
            id,open:true,order,priority:opts.priority ?? 0,intentWeight:0,padding:pad,
            allowInward:true,allowLateralShift:true,maxLateralShift:baseShift,
            stackPolicy:'pyramid',pyramidAnchor:true,floatingPopup:false,edgeInsets:ins,
            joinedEdge:opts.joinedEdge ?? '',preserveAspect:Boolean(opts.preserveAspect),
            minSpan:opts.minSpan ?? span,minDepth:opts.minDepth ?? depth,record:rec
        };
    }
    function mkLeft7(id,along,span,depth,order,opts={}) {
        const p=opts.padding ?? pad;
        const rec=panel(1920,1200,ins,'left',along,span,depth,1,p,[],false,opts.joinedEdge ?? '',opts.maxCrossRatio ?? 0);
        return {
            id,open:true,order,priority:opts.priority ?? 2,intentWeight:0,padding:p,
            allowInward:true,allowLateralShift:false,allowPerpendicularShift:Boolean(opts.allowPerpendicularShift),
            maxLateralShift:0,stackPolicy:opts.stackPolicy ?? '',pyramidAnchor:true,floatingPopup:false,
            edgeInsets:ins,joinedEdge:opts.joinedEdge ?? '',preserveAspect:false,
            minSpan:opts.minSpan ?? 320,minDepth:opts.minDepth ?? 260,record:rec
        };
    }
    const reqs7=[
        mkLeft7('leftPanel',206,788,488,1,{priority:2,padding:14,minSpan:320,minDepth:320,allowPerpendicularShift:true,maxCrossRatio:0.80}),
        mkTop7('workspaces',105,1710,242,2,{priority:1,preserveAspect:true,minSpan:420,minDepth:140}),
        mkLeft7('quickNotes',742,448,468,3,{priority:2,joinedEdge:'bottom',stackPolicy:'pyramid',minSpan:240,minDepth:180}),
        mkTop7('resources',10,430,160,4,{priority:0,joinedEdge:'left'}),
        mkTop7('weather',840,770,320,5,{priority:0}),
        mkTop7('clock',825,600,300,6,{priority:0}),
        mkTop7('media',680,400,330,7,{priority:0}),
    ];
    const meta7=[
        {id:'leftPanel',role:'featureSidebar',expandHorizontal:true,expandVertical:true},
        {id:'workspaces',role:'',expandHorizontal:true,expandVertical:false},
        {id:'quickNotes',role:'quickNotes',expandHorizontal:true,expandVertical:true},
        {id:'resources',role:'',expandHorizontal:true,expandVertical:false},
        {id:'weather',role:'',expandHorizontal:true,expandVertical:true},
        {id:'clock',role:'',expandHorizontal:true,expandVertical:true},
        {id:'media',role:'',expandHorizontal:true,expandVertical:true},
    ];
    const base7=arrange(reqs7,1920,1200,ins,18,[],16);
    const fin7=resolve(reqs7,meta7,base7,1920,1200,ins,18,[],16);
    for (const k of ['workspaces','resources','quickNotes','leftPanel','weather','clock','media']) {
        assert(fin7[k] && fin7[k].visible && !fin7[k].evicted, `7-popup mixed pyramid: ${k} must remain visible`);
    }
    assert.equal(Math.round(fin7.leftPanel.along + fin7.leftPanel.span),
        Math.round(ins.top + fin7.media.inward + fin7.media.depth),
        'leftPanel bottom must align flush with adjacent fused media bottom (zero U-pocket)');
    assert.equal(Math.round(fin7.resources.content.x + fin7.resources.content.width),
        Math.round(fin7.quickNotes.content.x + fin7.quickNotes.content.width),
        'resources right edge must align flush with quickNotes below it');
    assert.equal(Math.round(fin7.workspaces.along + fin7.workspaces.span),
        Math.round(fin7.weather.along + fin7.weather.span),
        'shrunk workspaces must trim unused empty overhang past weather right edge');

    // Explicit leftPanel (intentWeight=1) before quickNotes: top-edge resources must
    // shift laterally onto a supported same-edge tier (e.g. under clock) instead of
    // plunging past leftPanel to the bottom-left corner of the screen.
    const reqs7Explicit=[
        Object.assign(mkLeft7('leftPanel',206,750,450,1,{priority:2,padding:0,minSpan:320,minDepth:320,allowPerpendicularShift:true,maxCrossRatio:0.80}), {intentWeight:1}),
        mkTop7('workspaces',105,1710,200,2,{priority:2,preserveAspect:true,minSpan:480,minDepth:150}),
        mkLeft7('quickNotes',751,430,450,3,{priority:1,padding:0,joinedEdge:'bottom',stackPolicy:'pyramid',minSpan:240,minDepth:180}),
        mkTop7('resources',19,450,140,4,{priority:0,minSpan:340,minDepth:120}),
        mkTop7('weather',827,790,320,5,{priority:0,minSpan:560,minDepth:260}),
        mkTop7('clock',838,540,300,6,{priority:0,minSpan:420,minDepth:240}),
        mkTop7('media',662,405,340,7,{priority:0,minSpan:340,minDepth:260}),
    ];
    const base7Exp=arrange(reqs7Explicit,1920,1200,ins,0,[],24);
    const fin7Exp=resolve(reqs7Explicit,meta7,base7Exp,1920,1200,ins,0,[],24);
    assert(fin7Exp.resources && fin7Exp.resources.visible && !fin7Exp.resources.evicted,
        'explicit-leftPanel 7-body: resources must remain visible');
    assert(fin7Exp.resources.inward < fin7Exp.leftPanel.content.y + fin7Exp.leftPanel.content.height - 100,
        `resources must stay in the top pyramid (inward=${fin7Exp.resources.inward}), never plunging beneath leftPanel`);
    assert(Math.round(fin7Exp.leftPanel.content.y + fin7Exp.leftPanel.content.height) >= Math.round(fin7Exp.quickNotes.content.y + fin7Exp.quickNotes.content.height) - 2,
        'leftPanel must expand downward flush with adjacent quickNotes when resources no longer blocks below it');
    assert(fin7Exp.workspaces.along <= 115,
        `workspaces must remain supported over leftPanel without jagged left trim (along=${fin7Exp.workspaces.along})`);
    assert.equal(Math.round(fin7Exp.media.content.y + fin7Exp.media.content.height),
        Math.round(fin7Exp.quickNotes.content.y),
        'media must close the near-seam vertical pocket above overlapping quickNotes');
    assert.equal(Math.round(fin7Exp.media.along),
        Math.round(fin7Exp.leftPanel.content.x + fin7Exp.leftPanel.content.width),
        'media must fuse flush against leftPanel once quickNotes pocket closes');
    assert.equal(Math.round(fin7Exp.clock.along),
        Math.round(fin7Exp.leftPanel.content.x + fin7Exp.leftPanel.content.width),
        'clock must fuse flush against leftPanel above fused media');

    // preserveAspect trim must respect directly abutting perpendicular peers (leftPanel / rightPanel),
    // req.minSpan, and req.joinedEdge, and never emit bogus vacancyBorrowed metadata on trim-only.
    const reqsBridge=[
        mkLeft7('leftPanel',206,788,488,1,{priority:2,padding:14,minSpan:320,minDepth:320,allowPerpendicularShift:true,maxCrossRatio:0.80}),
        mkTop7('workspaces',105,1710,242,2,{priority:1,preserveAspect:true,minSpan:420,minDepth:140}),
        mkTop7('weather',1100,770,320,3,{priority:0}),
        mkTop7('clock',1100,600,300,4,{priority:0}),
        mkTop7('media',1100,400,330,5,{priority:0}),
    ];
    const finBridge=resolve(reqsBridge,meta7,arrange(reqsBridge,1920,1200,ins,18,[],16),1920,1200,ins,18,[],16);
    assert(finBridge.workspaces.along <= 115,
        `shrunk workspaces must not detach from perpendicular leftPanel beneath it (along=${finBridge.workspaces.along})`);

    // Right-edge mirror: rightPanel + notificationCenter + 5 top popups must not detach workspaces on right.
    const mkRight7=(id,along,span,depth,order,opts={}) => {
        const p=opts.padding ?? pad;
        const rec=panel(1920,1200,ins,'right',along,span,depth,1,p,[],false,opts.joinedEdge ?? '',opts.maxCrossRatio ?? 0);
        return {
            id,open:true,order,priority:opts.priority ?? 2,intentWeight:opts.intentWeight ?? 0,padding:p,
            allowInward:true,allowLateralShift:false,allowPerpendicularShift:Boolean(opts.allowPerpendicularShift),
            maxLateralShift:0,stackPolicy:opts.stackPolicy ?? '',pyramidAnchor:true,floatingPopup:false,
            edgeInsets:ins,joinedEdge:opts.joinedEdge ?? '',preserveAspect:false,
            minSpan:opts.minSpan ?? 320,minDepth:opts.minDepth ?? 260,record:rec
        };
    };
    const metaRight7=[
        {id:'rightPanel',role:'systemSidebar',expandHorizontal:true,expandVertical:true},
        {id:'workspaces',role:'',expandHorizontal:true,expandVertical:false},
        {id:'notificationCenter',role:'notificationCenter',expandHorizontal:true,expandVertical:true},
        {id:'battery',role:'',expandHorizontal:true,expandVertical:false},
        {id:'weather',role:'',expandHorizontal:true,expandVertical:true},
        {id:'clock',role:'',expandHorizontal:true,expandVertical:true},
        {id:'media',role:'',expandHorizontal:true,expandVertical:true},
    ];
    const reqsRight7=[
        mkRight7('rightPanel',206,750,450,1,{priority:2,padding:0,minSpan:320,minDepth:320,allowPerpendicularShift:true,maxCrossRatio:0.80,intentWeight:1}),
        mkTop7('workspaces',105,1710,200,2,{priority:2,preserveAspect:true,minSpan:480,minDepth:150}),
        mkRight7('notificationCenter',751,430,450,3,{priority:1,padding:0,joinedEdge:'bottom',stackPolicy:'pyramid',minSpan:240,minDepth:180}),
        mkTop7('battery',1450,450,140,4,{priority:0,minSpan:340,minDepth:120}),
        mkTop7('weather',300,790,320,5,{priority:0,minSpan:560,minDepth:260}),
        mkTop7('clock',500,540,300,6,{priority:0,minSpan:420,minDepth:240}),
        mkTop7('media',850,405,340,7,{priority:0,minSpan:340,minDepth:260}),
    ];
    const finRight7=resolve(reqsRight7,metaRight7,arrange(reqsRight7,1920,1200,ins,0,[],24),1920,1200,ins,0,[],24);
    assert(finRight7.workspaces.along + finRight7.workspaces.span >= 1800,
        `right-edge mirror: shrunk workspaces must remain bridged over rightPanel (end=${finRight7.workspaces.along + finRight7.workspaces.span})`);

    // Isolated preserveAspect trim invariants: respect minSpan, joinedEdge, and avoid empty vacancyBorrowed.
    const reqMinSpan=[
        mkTop7('workspaces',105,1710,242,1,{priority:1,preserveAspect:true,minSpan:1450,minDepth:140}),
        mkTop7('weather',900,600,320,2),
    ];
    const finMinSpan=resolve(reqMinSpan,meta7,{
        workspaces:{visible:true,evicted:false,along:105,inward:0,span:1710,depth:170,shrunk:true,lateralShift:0,content:{x:114,y:43,width:1692,height:152}},
        weather:{visible:true,evicted:false,along:900,inward:170,span:600,depth:320,shrunk:false,lateralShift:0,content:{x:909,y:213,width:582,height:302}},
    },1920,1200,ins,18,[],16);
    assert.equal(finMinSpan.workspaces.span, 1450, 'preserveAspect trim must never shrink below req.minSpan');
    assert(!finMinSpan.workspaces.vacancyBorrowed, 'trim-only must not emit vacancyBorrowed=true with empty direction');

    const reqJoined=[
        mkTop7('workspaces',10,1710,242,1,{priority:1,joinedEdge:'left',preserveAspect:true,minSpan:420,minDepth:140}),
        mkTop7('weather',900,600,320,2),
    ];
    const finJoined=resolve(reqJoined,meta7,{
        workspaces:{visible:true,evicted:false,along:10,inward:0,span:1710,depth:170,shrunk:true,lateralShift:0,content:{x:10,y:43,width:1701,height:152}},
        weather:{visible:true,evicted:false,along:900,inward:170,span:600,depth:320,shrunk:false,lateralShift:0,content:{x:909,y:213,width:582,height:302}},
    },1920,1200,ins,18,[],16);
    assert.equal(finJoined.workspaces.along, 10, 'preserveAspect trim must never detach joinedEdge="left"');
    assert.equal(finJoined.workspaces.along + finJoined.workspaces.span, 1500, 'preserveAspect trim must still trim unjoined right overhang');
    assert(!finJoined.workspaces.vacancyBorrowed, 'trim-only on joinedEdge must not emit vacancyBorrowed=true');
}

console.log('PASS: anchors retained, inward partitioning, readable reflow, cooperative shrinking, bounded lateral shift, edge-locked Dock eviction/restoration and exact geometry');
"""
raise SystemExit(subprocess.run(["node", "-"], input=program, text=True, cwd=root).returncode)
