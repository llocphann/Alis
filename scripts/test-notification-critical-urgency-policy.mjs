#!/usr/bin/env node
// Actual source expression tests; no D-Bus, sound, desktop or notification use.
import {readFileSync, existsSync} from 'node:fs';
import assert from 'node:assert/strict';
const root=new URL('../',import.meta.url);
const service=readFileSync(new URL('services/Notifications.qml',root),'utf8');
assert.equal(existsSync(new URL('modules/waffle',root)),false,'retired modules/waffle must stay absent');
const groupBegin='    function _groupsForListOptimized(list) {';
const groupEnd='\n    }\n\n    function _appNameListForGroups';
assert.equal(service.split(groupBegin).length,2,'expected one grouping implementation');
const groupBody=service.split(groupBegin)[1].split(groupEnd)[0];
assert(groupBody.length>0,'group implementation missing');
const groupsForList=new Function('list','root','NotificationUrgency',groupBody);
let checks=0;
const enumValues={Critical:2};
const groupRoot={latestTimeForApp:{Recorder:10,Chat:11}};
function item(urgency,app='Recorder',id=1) {
 return {notificationId:id,appName:app,appIcon:'',time:10,urgency};
}
for(const value of ['critical','Critical','CRITICAL',enumValues.Critical]){
 const items=[item('normal'),item(value,'Recorder',2),item('normal','Chat',3)];
 const groups=groupsForList(items,groupRoot,enumValues);
 assert.equal(groups.Recorder.hasCritical,true,'group must flag '+value);checks++;
 assert.equal(groups.Chat.hasCritical,false,'other group must not inherit critical');checks++;
}
for(const value of ['normal','low','',null,undefined]){
 const items=[item(value),item('normal','Chat')];
 const groups=groupsForList(items,groupRoot,enumValues);
 assert.equal(groups.Recorder.hasCritical,false,'noncritical must not flag '+value);checks++;
}
console.log('NOTIFICATION_CRITICAL_URGENCY_PASS',checks,'source-executed checks');
