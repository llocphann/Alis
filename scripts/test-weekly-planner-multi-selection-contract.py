#!/usr/bin/env python3
"""Weekly Planner hidden scrollbars, multi-select UI and atomic persistence contract."""
import os
from pathlib import Path
root=Path(__file__).resolve().parents[1]
intergration=Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(root.parent / "Alis-Intergration"))).resolve()
planner_dir=intergration/"plugins/planner/modules/planner"
ui=(planner_dir/"PlannerWorkspace.qml").read_text()
policies=(planner_dir/"PlannerPolicies.js").read_text()
policy=policies
gesture=policies
backend=(root/"services/Events.qml").read_text()
batch=(root/"services/EventBatchPolicy.js").read_text()
assert "flickableDirection:Flickable.HorizontalAndVerticalFlick" in ui
assert "ScrollBar.vertical: ScrollBar {policy:ScrollBar.AlwaysOff}" in ui
assert "ScrollBar.horizontal: ScrollBar {policy:ScrollBar.AlwaysOff}" in ui
assert "ScrollBar.AsNeeded" not in ui
assert 'import "PlannerPolicies.js" as Policies' in ui
assert "Policies.Selection.choose(root.selectableEventRows" in ui
assert "root.selectedEventKeys=result.keys" in ui
assert ui.count("root.activeGroupGesture={keys:targets.map(row=>Policies.Selection.gestureKey(row))") == 2
assert 'includes(Policies.Selection.gestureKey(modelData))' in ui
assert 'function gestureKey(row)' in policy
assert "root.isEventSelected(modelData) ? 2" in ui
assert "root.clickPlannerEvent(timedButton.modelData,mouse.modifiers)" in ui
assert "root.clickPlannerEvent(allDayButton.modelData,mouse.modifiers)" in ui
# RippleButton derives from QtQuick.Controls.Button; pressX/pressY are FINAL.
# Redeclaring them makes the entire DashboardWeeklyPlanner type unavailable.
all_day=ui.split('delegate: RippleButton {',1)[1].split('StyledToolTip {text:parent.Accessible.name}',1)[0]
assert 'property real pressX:' not in all_day, "cannot override Button FINAL pressX"
assert 'property real pressY:' not in all_day, "cannot override Button FINAL pressY"
assert 'property real dragOriginContentX:0' in all_day
assert 'allDayButton.dragOriginContentX=point.x' in all_day
assert 'point.x-allDayButton.dragOriginContentX' in all_day
assert 'objectName:"plannerDeleteSelected"' in ui
assert "root.confirmOrDeleteSelected()" in ui
assert "event.key===Qt.Key_Delete || event.key===Qt.Key_Backspace" in ui
# Only the confirmed non-recurring deletion action is displayed.
# Never reintroduce the misleading "Edit to delete" shortcut for repeaters.
assert 'visible:root.canDeleteSelection' in ui
assert 'enabled:root.canDeleteSelection' in ui
assert 'Edit to delete' not in ui
assert 'function openSelectedRecurringEditor' not in ui
assert '&& root.selectedEventRows.every(row=>Policies.Selection.canDelete(row))' in ui
assert 'if (!root.canDeleteSelection) return' in ui
# Real ID-group selection and its visual outline have the same membership.
assert 'function groupKeys(rows,target)' in policy
assert 'function selectEventId(row): void {' in ui
assert 'Policies.Selection.groupKeys(root.selectableEventRows,row)' in ui
assert 'root.selectEventId(row)' in ui
assert 'property bool explicitGridSelection: false' in ui
assert 'if (root.explicitGridSelection) return false' in ui
assert 'root.selectedEventKeys=result.keys' in ui
assert 'root.isEventSelected(row) && root.selectedEventRows.length>1' in ui
assert 'root.localBackend.applyPlannerOccurrenceBatch(changes)' in ui
assert 'if (!root.isEventSelected(modelData))' in ui
assert 'root.selectEventId(modelData)' in ui
assert 'root.selectEventId(allDayButton.modelData)' in ui
# Keep two-step confirmation and non-recurring-only atomic batch behavior.
assert 'root.localBackend.applyPlannerOccurrenceBatch(actions)' in ui
assert 'id:row.event.id,occurrenceIndex:row.occurrenceIndex,remove:true' in ui
assert "if (!root.deleteConfirmation) {root.deleteConfirmation=true;return}" in ui
assert "root.localBackend.applyPlannerOccurrenceBatch(actions)" in ui
assert "root.localBackend.applyPlannerOccurrenceBatch(changes)" in ui
assert 'function rangeForSelection(row,mode,dx,dy,dayWidth,hourHeight)' in gesture
assert "function ordered(days)" in policy and "function choose(rows,selected,anchor,target,ctrl,shift)" in policy
assert "function applyPlannerOccurrenceBatch(operations)" in backend
assert "const result=EventBatch.apply(root.list,operations,Occurrences,FutureSchedule,Date.now())" in backend
batch_method=backend.split("function applyPlannerOccurrenceBatch(operations)",1)[1].split("function removeOccurrence",1)[0]
assert batch_method.count("root.saveToFile()")==1
assert "root.list=result.list" in batch_method
assert "function apply(events,operations,occurrences,futureSchedule,nowValue)" in batch
assert "future:repeating" in ui and "FutureSchedule.has(event)" in backend
assert "const distinct=new Set" in batch
assert "if (distinct.size!==next.length) return null" in batch
# Qt's embedded QML JavaScript parser rejects object-rest/spread in
# imported service scripts. Node/V8 tests alone will not catch this.
assert "..." not in batch, "QML script parser rejects spread in EventBatchPolicy.js"
assert "..." not in policy, "QML script parser rejects spread in PlannerSelection.js"
future=(root / "services/EventFutureSchedule.js").read_text()
assert "..." not in future, "QML script parser rejects spread in EventFutureSchedule.js"
assert "Object.assign({},slots[i]," in batch, "preserve slot metadata without object spread"
assert "(day.allDay || []).concat(day.timed || [])" in policy
assert "Array.from(new Set(merged))" in policy
print("WEEKLY_PLANNER_MULTISELECT_CONTRACT_PASS: scroll preserved, select + handles + atomic delete/move")
