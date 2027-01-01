#!/usr/bin/env node
// Regression for Qt QML's missing Array.prototype.flatMap on Events.list and
// Dashboard Agenda startup before the async Events store has loaded.
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";

const read=(name)=>fs.readFileSync(new URL("../"+name,import.meta.url),"utf8").replace(/^\.pragma\s+library\s*$/m, "");
const events=read("services/Events.qml");
const policy=vm.runInNewContext(read("services/EventOccurrences.js")+";({entries})",{});
function body(source,start,end,label) {
    const a=source.indexOf(start),b=source.indexOf(end,a+start.length);
    assert.ok(a>=0 && b>a,label+" body unavailable");
    return source.slice(a,b);
}
const method=body(events,"    function getUpcomingEvents(days) {",
    "    function markAsNotified(id) {","Events.getUpcomingEvents");
assert.doesNotMatch(method,/\.flatMap\s*\(/,"unsupported Array.flatMap reintroduced");
const offset=hours=>new Date(Date.now()+hours*3600000).toISOString();
const group={id:101,title:"Two days",allDay:false,occurrences:[
    {startDate:offset(4),endDate:offset(5),notified:false},
    {startDate:offset(2),endDate:offset(3),notified:false},
    {startDate:offset(6),endDate:offset(7),notified:true},
    {startDate:offset(600),endDate:offset(601),notified:false}
]};
const overlappingDay={id:102,title:"All day",allDay:true,
    startDate:offset(-2),endDate:offset(20),notified:true};
const pastTimed={id:103,title:"Past",allDay:false,
    startDate:offset(-4),endDate:offset(-3),notified:false};
const list=[group,overlappingDay,pastTimed];
// Simulate QML-provided array-like value without flatMap, but with iterator.
list.flatMap=undefined;
const root={list};
const upcoming=new Function("root","Occurrences","return "+method)(root,policy);
const result=upcoming(7);
assert.ok(Array.isArray(result));
assert.equal(result.length,3,"expected two future slots and one overlapping all-day");
assert.deepEqual(result.map(e=>e.id),[102,101,101],"chronological sort changed");
assert.deepEqual(result.filter(e=>e.id===101).map(e=>e._canonicalEvent._editOccurrenceIndex),[1,0],
    "individual occurrences no longer retain the selected index");
assert.ok(result.every(e=>e.startDate===e.dateTime && e._canonicalEvent.id===e.id));
assert.ok(!result.some(e=>e.id===103),"past timed events must be excluded");
assert.ok(!result.some(e=>e.id===101 && e._canonicalEvent._editOccurrenceIndex===2),
    "previously notified timed occurrence must be excluded");
assert.deepEqual(upcoming(0).map(e=>e.id),[102,101,101],
    "default lookahead changed");

assert.equal(fs.existsSync(new URL("../modules/dashboard/DashAgenda.qml",import.meta.url)),false,
    "Retired DashAgenda.qml module must stay removed (unified into To-Do & Events)");
console.log("AGENDA_UPCOMING_COMPAT_PASS: QML array compatibility, occurrence order, and DashAgenda retirement");
