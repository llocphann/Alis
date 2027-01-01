.pragma library
// Canonical multi-date Agenda policy. Pure, storage-compatible and non-destructive.
// An Event owns one stable id/todoLink and ordered occurrence ranges.
function valid(value) {
    var d = new Date(value);
    return Number.isFinite(d.getTime()) ? d : null;
}
function nameKey(value) {
    return String(value || "").trim().replace(/\s+/g, " ").toLocaleLowerCase();
}
function entry(start, end, notified, reminded) {
    var a = valid(start), b = valid(end);
    if (!a) return null;
    if (!b || b <= a) b = new Date(a.getTime() + 3600000);
    return {startDate:a.toISOString(),endDate:b.toISOString(),
        notified:notified===true,reminderNotified:reminded===true};
}
function entries(event) {
    var grouped = Array.isArray(event?.occurrences) && event.occurrences.length;
    var source = grouped ? event.occurrences : [event];
    return source.map(function(slot) {
        var normalized=entry(slot.startDate || slot.dateTime,slot.endDate,
            slot.notified,slot.reminderNotified);
        if (!normalized) return null;
        // Preserve the immutable scheduled time of an edited recurring
        // instance through due processing and its subsequent store() pass.
        if (slot.plannerSeriesStartDate && slot.plannerSeriesEndDate) {
            normalized.plannerSeriesStartDate=slot.plannerSeriesStartDate;
            normalized.plannerSeriesEndDate=slot.plannerSeriesEndDate;
        }
        if (slot.plannerBranchKey && Number.isInteger(slot.plannerScheduleCycle)) {
            normalized.plannerBranchKey=slot.plannerBranchKey;
            normalized.plannerScheduleCycle=slot.plannerScheduleCycle;
        }
        // Preserve extension fields and per-instance metadata through a
        // save/due/reload pass, including older schemas we do not own.
        return Object.assign({},grouped ? slot : {},normalized);
    }).filter(function(slot) {return slot !== null;});
}
function store(event, slots) {
    // Recurring indices are persistent identity and repeatCycleStart is an
    // index boundary. A moved instance may cross another slot chronologically;
    // sorting here would silently retarget later edits/exception keys.
    var ordered=slots.slice();
    if ((event.recurrence || "none")==="none") ordered.sort(function(a,b) {
        return new Date(a.startDate)-new Date(b.startDate);
    });
    if (!ordered.length) return event;
    // Compatibility consumers still expect the chronologically first range
    // at the top level, independently of the stable recurring slot indices.
    var first=ordered.reduce(function(a,b) {
        var start=valid(b.startDate);
        return start && (!valid(a.startDate) || start<valid(a.startDate)) ? b : a;
    },ordered[0]);
    return Object.assign({},event,{
        occurrences:ordered,
        startDate:first.startDate,dateTime:first.startDate,endDate:first.endDate,
        notified:first.notified,reminderNotified:first.reminderNotified
    });
}
function findByTitle(events, title, options) {
    var targetKey = nameKey(title);
    if (!targetKey || !Array.isArray(events)) return [];
    var excludeId = options && options.excludeId !== undefined ? options.excludeId : undefined;
    var filterAllDay = options && options.allDay !== undefined ? (options.allDay === true) : null;
    var matches = [];
    for (var i = 0; i < events.length; i++) {
        var ev = events[i];
        if (!ev || typeof ev !== "object" || Array.isArray(ev)) continue;
        if (excludeId !== undefined && ev.id === excludeId) continue;
        if (ev.todoLink && ev.todoLink.state === "detached") continue;
        if (nameKey(ev.title) !== targetKey) continue;
        if (filterAllDay !== null && (ev.allDay === true) !== filterAllDay) continue;
        matches.push(ev);
    }
    matches.sort(function(a, b) {
        return Number(b.id || 0) - Number(a.id || 0);
    });
    return matches;
}
function compatible(a,b) {
    return nameKey(a.title)!=="" && nameKey(a.title)===nameKey(b.title)
        && String(a.description || "").trim()===String(b.description || "").trim()
        && (a.category || "general")===(b.category || "general")
        && (a.priority || "normal")===(b.priority || "normal")
        && Number(a.reminderMinutes ?? 15)===Number(b.reminderMinutes ?? 15)
        && (a.allDay===true)===(b.allDay===true)
        && (a.recurrence || "none")==="none" && (b.recurrence || "none")==="none"
        && a.todoLink?.state !== "detached";
}
function append(existing, incoming) {
    if (!compatible(existing,incoming)) return null;
    var slot=entry(incoming.startDate || incoming.dateTime,incoming.endDate,false,false);
    if (!slot) return null;
    var slots=entries(existing);
    if (slots.length >= 512) return null;
    if (slots.some(function(s) {return s.startDate===slot.startDate && s.endDate===slot.endDate;}))
        return {event:existing,duplicate:true};
    return {event:store(existing,slots.concat([slot])),duplicate:false};
}
function appendRanges(existing, incomingRanges, repeatPolicy) {
    if (!existing || typeof existing !== "object" || !Array.isArray(incomingRanges) || !incomingRanges.length)
        return null;
    var currentSlots = entries(existing);
    if (!currentSlots.length) return null;
    var seen = new Set(currentSlots.map(function(s) {
        var isAllDay = s.allDay !== undefined ? s.allDay === true : existing.allDay === true;
        return s.startDate + "|" + s.endDate + "|" + String(isAllDay);
    }));
    var toAdd = [];
    for (var i = 0; i < incomingRanges.length; i++) {
        var r = incomingRanges[i];
        var sDt = valid(r?.startDate), eDt = valid(r?.endDate);
        if (!sDt || !eDt || eDt <= sDt) return null;
        var slot = entry(sDt, eDt, false, false);
        if (!slot) return null;
        if (r && r.allDay !== undefined && (r.allDay === true) !== (existing.allDay === true))
            slot.allDay = r.allDay === true;
        var slotIsAllDay = slot.allDay !== undefined ? slot.allDay === true : existing.allDay === true;
        var spanKey = slot.startDate + "|" + slot.endDate + "|" + String(slotIsAllDay);
        if (seen.has(spanKey)) continue;
        seen.add(spanKey);
        toAdd.push(slot);
    }
    if (!toAdd.length) return { event: existing, duplicate: true, addedCount: 0 };
    if (currentSlots.length + toAdd.length > 512) return null;

    var recMode = existing.recurrence || "none";
    if (recMode === "none") {
        var storedNone = store(existing, currentSlots.concat(toAdd));
        if (Array.isArray(existing.selectedTemplate) && existing.selectedTemplate.length > 0) {
            storedNone.selectedTemplate = existing.selectedTemplate.concat(toAdd.map(function(s) {
                return { startDate: s.startDate, endDate: s.endDate };
            }));
        }
        return { event: storedNone, duplicate: false, addedCount: toAdd.length };
    }

    var cycleStart = Math.max(0, Number(existing.repeatCycleStart || 0));
    var activeExisting = currentSlots.slice(cycleStart).filter(function(s) { return s.singleOccurrence !== true; });
    var baseTemplate = Array.isArray(existing.repeatTemplate) && existing.repeatTemplate.length > 0
        ? existing.repeatTemplate.slice()
        : activeExisting.map(function(s) {
            return {
                startDate: s.plannerSeriesStartDate || s.startDate,
                endDate: s.plannerSeriesEndDate || s.endDate
            };
        });
    var candidateTemplate = baseTemplate.concat(toAdd.map(function(s) {
        return { startDate: s.startDate, endDate: s.endDate };
    }));
    var fitsCycle = repeatPolicy && typeof repeatPolicy.templateAllowed === "function"
        && repeatPolicy.templateAllowed(candidateTemplate, recMode);

    var addedSlots = fitsCycle
        ? toAdd
        : toAdd.map(function(s) { return Object.assign({}, s, { singleOccurrence: true }); });
    var nextEvent = store(existing, currentSlots.concat(addedSlots));
    if (fitsCycle) {
        nextEvent.repeatTemplate = candidateTemplate;
        if (nextEvent.repeatCycleStart === undefined)
            nextEvent.repeatCycleStart = cycleStart;
    }
    return { event: nextEvent, duplicate: false, addedCount: addedSlots.length };
}
function reschedule(event,index,start,end,nowMs) {
    if ((event.recurrence || "none")!=="none") return null;
    var slots=entries(event);
    if (!Number.isInteger(index) || index<0 || index>=slots.length) return null;
    var a=valid(start),b=valid(end);
    if (!a || !b || b <= a) return null;
    var oldStart=valid(slots[index].startDate || slots[index].dateTime);
    var startChanged=!oldStart || oldStart.getTime()!==a.getTime();
    var isPast=Number.isFinite(nowMs) && a.getTime()<=nowMs;
    var nextNotified=startChanged ? isPast : (slots[index].notified===true);
    var nextReminded=startChanged ? isPast : (slots[index].reminderNotified===true);
    var newSlot=entry(start,end,nextNotified,nextReminded);
    if (!newSlot) return null;
    if (slots.some(function(s,i) {
        return i!==index && s.startDate===newSlot.startDate && s.endDate===newSlot.endDate;
    })) return null;
    slots[index]=Object.assign({},slots[index],newSlot);
    if (Object.prototype.hasOwnProperty.call(slots[index],"dateTime"))
        slots[index].dateTime=newSlot.startDate;
    return store(event,slots);
}
// Adjust exactly one already-persisted repeating occurrence. Do not touch
// the recurrence mode, immutable repeatTemplate, selectedTemplate, history,
// notified flags or stable slot indices. store() retains recurring indices
// while refreshing chronological top-level compatibility timestamps.
function rescheduleSavedRecurring(event,index,start,end) {
    if (!event || !["daily","weekly","monthly","yearly"].includes(event.recurrence)
            || !Number.isInteger(index) || index<0)
        return null;
    var a=valid(start),b=valid(end);
    if (!a || !b || b-a<15*60000) return null;
    var grouped=Array.isArray(event.occurrences) && event.occurrences.length>0;
    // Legacy Events used just startDate/dateTime + recurrence. A single
    // persisted occurrence is a real editable instance, not a virtual date.
    // Slot identity is sufficient even before repeatTemplate existed. Keep
    // every original slot/index and do not infer a cycle from old history.
    if (grouped && index>=event.occurrences.length)
        return null;
    if (!grouped && index!==0) return null;
    var slots=grouped ? event.occurrences : [event];
    var previous=slots[index];
    var prior=valid(previous?.startDate || previous?.dateTime);
    var priorEnd=valid(previous?.endDate);
    if (!prior) return null;
    if (!priorEnd || priorEnd<=prior)
        priorEnd=new Date(prior.getTime()+3600000);
    // store() keeps recurring indices stable, so crossing a neighboring day
    // no longer requires blocking an otherwise valid single-instance move.
    if (a.getTime()===prior.getTime() && b.getTime()===priorEnd.getTime())
        return null;
    var originalStart=previous.plannerSeriesStartDate
        || previous.startDate || previous.dateTime;
    var originalEnd=previous.plannerSeriesEndDate
        || previous.endDate || priorEnd.toISOString();
    var replacement=Object.assign({},previous,{
        startDate:a.toISOString(),endDate:b.toISOString(),
        plannerSeriesStartDate:originalStart,
        plannerSeriesEndDate:originalEnd
    });
    if (Object.prototype.hasOwnProperty.call(previous,"dateTime"))
        replacement.dateTime=replacement.startDate;
    if (!grouped) {
        // No automatic migration: keep the old top-level single-event shape,
        // original stable ID, notified history and unrelated custom fields.
        return Object.assign({},event,replacement,{dateTime:replacement.startDate});
    }
    var updated=slots.slice();
    updated[index]=replacement;
    var result=Object.assign({},event,{occurrences:updated});
    if (event.occurrences.length===1 && !event.repeatTemplate?.length) {
        // Safe, explicit promotion only when the owner edits this one slot.
        // The pre-edit time remains the repeat rule's immutable anchor.
        result.repeatTemplate=[{startDate:originalStart,endDate:originalEnd}];
        result.repeatCycleStart=0;
    }
    return store(result,updated);
}
// A projected recurring occurrence has no saved slot to reschedule. Store
// only an occurrence-keyed exception, never rewrite the template, history,
// stable Event ID or its generated future dates.
function recurringVirtualMatches(base,original,mode) {
    var from=valid(base),target=valid(original);
    if (!from || !target || target<=from
            || from.getHours()!==target.getHours()
            || from.getMinutes()!==target.getMinutes()
            || from.getSeconds()!==target.getSeconds()
            || from.getMilliseconds()!==target.getMilliseconds()) return false;
    var days=(Date.UTC(target.getFullYear(),target.getMonth(),target.getDate())
        -Date.UTC(from.getFullYear(),from.getMonth(),from.getDate()))/86400000;
    if (mode==="daily") return Number.isInteger(days) && days>=1;
    if (mode==="weekly") return Number.isInteger(days) && days>=7 && days%7===0;
    if (mode==="monthly") return target.getDate()===from.getDate()
        && 12*(target.getFullYear()-from.getFullYear())
            +target.getMonth()-from.getMonth()>=1;
    if (mode==="yearly") return target.getMonth()===from.getMonth()
        && target.getDate()===from.getDate()
        && target.getFullYear()>from.getFullYear();
    return false;
}
function rescheduleProjectedRecurring(event,index,originalIso,start,end) {
    if (!event || !["daily","weekly","monthly","yearly"].includes(event.recurrence)
            || !Number.isInteger(index) || index<0
            || event.plannerOverrides && !Array.isArray(event.plannerOverrides))
        return null;
    var grouped=Array.isArray(event.occurrences) && event.occurrences.length>0;
    if (grouped && index>=event.occurrences.length)
        return null;
    if (!grouped && index!==0) return null;
    var slot=grouped ? event.occurrences[index] : event;
    var base=valid(slot?.plannerSeriesStartDate || slot?.startDate || slot?.dateTime);
    var original=valid(originalIso),a=valid(start),b=valid(end);
    if (!base || !original || !a || !b || b-a<15*60000
            || !recurringVirtualMatches(base,original,event.recurrence))
        return null;
    // A single gesture is at most two civil weeks; do not allow arbitrary
    // time-warp, missing keys or unbounded custom metadata from the UI.
    if (Math.abs(a-original)>15*86400000) return null;
    var current=Array.isArray(event.plannerOverrides) ? event.plannerOverrides : [];
    var same=function(item) {
        return item.occurrenceIndex===index && item.originalStartDate===original.toISOString();
    };
    var existing=current.find(same);
    if (existing && (existing.materializedOccurrenceIndex!==undefined
            || existing.forwardedEventId!==undefined)) return null;
    if (!existing && current.length>=512) return null;
    if (existing && existing.startDate===a.toISOString()
            && existing.endDate===b.toISOString()) return null;
    var record=Object.assign({},existing || {},{
        occurrenceIndex:index,originalStartDate:original.toISOString(),
        startDate:a.toISOString(),endDate:b.toISOString()});
    var next=existing ? current.map(function(item){return same(item) ? record : item;})
        : current.concat([record]);
    return Object.assign({},event,{plannerOverrides:next});
}
// When the due handler materializes a projected cycle, apply its exceptions
// exactly once. Keep the original receipt/metadata with an additive destination
// marker; do not draw the historical virtual copy beside the real saved slot.
function materializeProjectedRecurring(event,future,startIndex,destinationId) {
    var records=Array.isArray(event.plannerOverrides) ? event.plannerOverrides : [];
    var slots=Array.isArray(event.occurrences) && event.occurrences.length
        ? event.occurrences : [event];
    var consumed=new Set();
    var result=future.map(function(slot,offset) {
        var matches=records.filter(function(item) {
            var source=slots[item.occurrenceIndex];
            var a=valid(item.startDate),b=valid(item.endDate);
            return item.materializedOccurrenceIndex===undefined
                && item.forwardedEventId===undefined
                && Number.isInteger(item.occurrenceIndex) && !!source
                && item.originalStartDate===(slot.plannerSeriesStartDate || slot.startDate)
                && a && b && b-a>=15*60000
                && recurringVirtualMatches(source.plannerSeriesStartDate
                    || source.startDate || source.dateTime,item.originalStartDate,event.recurrence);
        });
        // Ambiguous/corrupt records are retained verbatim, never guessed away.
        if (matches.length!==1) return slot;
        var record=matches[0];consumed.add(record);
        return Object.assign({},slot,{startDate:record.startDate,endDate:record.endDate,
            plannerSeriesStartDate:slot.plannerSeriesStartDate || slot.startDate,
            plannerSeriesEndDate:slot.plannerSeriesEndDate || slot.endDate});
    });
    var next=records.map(function(item) {
        if (!consumed.has(item)) return item;
        var offset=future.findIndex(function(slot){
            return (slot.plannerSeriesStartDate || slot.startDate)===item.originalStartDate;
        });
        return Object.assign({},item,{materializedOccurrenceIndex:startIndex+offset,
            materializedEventId:destinationId});
    });
    return {slots:result,overrides:next};
}
// Each saved time slot counts separately in calendar indicators, even when
// several compatible Agenda slots share one canonical Event ID.
function occurrencesForDay(event,date,includeNotified) {
    var begin=valid(date);
    if (!begin) return [];
    begin.setHours(0,0,0,0);
    var finish=new Date(begin);finish.setDate(finish.getDate()+1);
    return entries(event).filter(function(slot) {
        var slotAllDay = slot.allDay !== undefined ? slot.allDay === true : event.allDay === true;
        return (includeNotified || !slot.notified || slotAllDay)
            && valid(slot.startDate)<finish && valid(slot.endDate)>begin;
    });
}
function intersectsDay(event,date,includeNotified) {
    return occurrencesForDay(event,date,includeNotified).length > 0;
}
function upcoming(event,nowValue,throughValue) {
    var now=valid(nowValue),through=valid(throughValue);
    if (!now || !through) return null;
    return entries(event).filter(function(slot) {
        var a=valid(slot.startDate),b=valid(slot.endDate);
        var slotAllDay = slot.allDay !== undefined ? slot.allDay === true : event.allDay === true;
        return slotAllDay ? b>now && a<=through
            : a>=now && a<=through && !slot.notified;
    }).sort(function(a,b) {return valid(a.startDate)-valid(b.startDate);})[0] || null;
}

function dayKey(value) {
    if (typeof value === "string") {
        var clean = value.trim();
        if (/^\d{4}-\d{2}-\d{2}$/.test(clean)) return clean;
    }
    var d = valid(value);
    if (!d) return "";
    return String(d.getFullYear()).padStart(4, "0") + "-"
        + String(d.getMonth() + 1).padStart(2, "0") + "-"
        + String(d.getDate()).padStart(2, "0");
}

function parseDayKey(isoDate) {
    if (typeof isoDate !== "string") return null;
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate.trim());
    if (!m) return null;
    var y = parseInt(m[1], 10), mo = parseInt(m[2], 10) - 1, d = parseInt(m[3], 10);
    var dt = new Date(y, mo, d, 0, 0, 0, 0);
    if (dt.getFullYear() !== y || dt.getMonth() !== mo || dt.getDate() !== d) return null;
    return dt;
}

function prevDayKey(dateOrIso) {
    var dk = dayKey(dateOrIso);
    var dt = parseDayKey(dk);
    if (!dt) return "";
    var prev = new Date(dt.getFullYear(), dt.getMonth(), dt.getDate() - 1, 12, 0, 0, 0);
    return dayKey(prev);
}

function repeatUntilKey(event) {
    if (!event || typeof event !== "object") return "";
    var raw = event.repeatUntil || event.repeatEndDate || event.until || "";
    if (!raw) return "";
    return dayKey(raw);
}

function normalizedCompletedDates(event) {
    var list = Array.isArray(event?.completedDates) ? event.completedDates : [];
    var out = [];
    var seen = {};
    for (var i = 0; i < list.length; i++) {
        var dk = dayKey(list[i]);
        if (dk && !seen[dk]) {
            seen[dk] = true;
            out.push(dk);
        }
    }
    out.sort();
    return out;
}

function isOccurrenceCompleted(event, dateOrIso, occurrenceIndex) {
    if (!event || typeof event !== "object") return false;
    var rec = String(event.recurrence || "none");
    var slots = Array.isArray(event.occurrences) && event.occurrences.length ? event.occurrences : null;
    var dk = dayKey(dateOrIso || event.startDate || event.dateTime);
    var dates = normalizedCompletedDates(event);

    if (rec === "none") {
        if (slots && slots.length > 1) {
            if (Number.isInteger(occurrenceIndex) && occurrenceIndex >= 0 && occurrenceIndex < slots.length) {
                if (typeof slots[occurrenceIndex].done === "boolean")
                    return slots[occurrenceIndex].done === true;
            }
            if (dk) {
                for (var i = 0; i < slots.length; i++) {
                    if (dayKey(slots[i].startDate || slots[i].dateTime) === dk && typeof slots[i].done === "boolean")
                        return slots[i].done === true;
                }
                if (dates.indexOf(dk) >= 0) return true;
            }
            return event.done === true;
        }
        if (typeof event.done === "boolean") return event.done === true;
        if (slots && slots.length === 1 && typeof slots[0].done === "boolean")
            return slots[0].done === true;
        return dk ? dates.indexOf(dk) >= 0 : false;
    }

    // Recurring event: completion is per-occurrence date (independent per day)
    if (dk && dates.indexOf(dk) >= 0) return true;
    if (slots && Number.isInteger(occurrenceIndex) && occurrenceIndex >= 0 && occurrenceIndex < slots.length) {
        var slot = slots[occurrenceIndex];
        if (slot && (!dk || dayKey(slot.startDate || slot.dateTime) === dk) && slot.done === true)
            return true;
    }
    if (slots && dk) {
        for (var j = 0; j < slots.length; j++) {
            if (dayKey(slots[j].startDate || slots[j].dateTime) === dk && slots[j].done === true)
                return true;
        }
    }
    return false;
}

function setOccurrenceCompleted(event, dateOrIso, done, occurrenceIndex) {
    if (!event || typeof event !== "object") return null;
    var nextDone = done === true;
    var rec = String(event.recurrence || "none");
    var hasOccs = Array.isArray(event.occurrences) && event.occurrences.length > 0;
    var dk = dayKey(dateOrIso || event.startDate || event.dateTime);
    var dates = normalizedCompletedDates(event);
    var updated = Object.assign({}, event);

    if (rec === "none") {
        if (hasOccs && event.occurrences.length > 1) {
            var nextSlots = event.occurrences.map(function(slot, idx) {
                var sDk = dayKey(slot.startDate || slot.dateTime);
                var hit = (Number.isInteger(occurrenceIndex) && occurrenceIndex >= 0)
                    ? (idx === occurrenceIndex)
                    : (dk && sDk === dk);
                if (!hit) return slot;
                return Object.assign({}, slot, { done: nextDone });
            });
            updated.occurrences = nextSlots;
            updated.done = nextSlots.every(function(s) { return s.done === true; });
            var nextDateSet = {};
            nextSlots.forEach(function(s) {
                var sKey = dayKey(s.startDate || s.dateTime);
                if (sKey && s.done === true) nextDateSet[sKey] = true;
            });
            updated.completedDates = Object.keys(nextDateSet).sort();
            return updated;
        }
        updated.done = nextDone;
        if (hasOccs && event.occurrences.length === 1) {
            updated.occurrences = [Object.assign({}, event.occurrences[0], { done: nextDone })];
        }
        if (dk) {
            var filtered = dates.filter(function(d) { return d !== dk; });
            if (nextDone) filtered.push(dk);
            filtered.sort();
            updated.completedDates = filtered;
        }
        return updated;
    }

    // Recurring event: update completedDates for dk and mirror onto matching saved slot(s)
    if (!dk) return null;
    var nextDates = dates.filter(function(d) { return d !== dk; });
    if (nextDone) nextDates.push(dk);
    nextDates.sort();
    updated.completedDates = nextDates;
    if (hasOccs) {
        updated.occurrences = event.occurrences.map(function(slot, idx) {
            var sDk = dayKey(slot.startDate || slot.dateTime);
            var hit = (Number.isInteger(occurrenceIndex) && occurrenceIndex >= 0 && idx === occurrenceIndex && sDk === dk)
                || (sDk === dk);
            if (!hit) return slot;
            return Object.assign({}, slot, { done: nextDone });
        });
    } else if (dayKey(event.startDate || event.dateTime) === dk) {
        updated.done = nextDone;
    }
    return updated;
}

function hasEarlierOccurrence(event, cutoffDateOrIso) {
    if (!event || typeof event !== "object") return false;
    var rec = String(event.recurrence || "none");
    if (rec === "none") return false;
    var cutoffDk = dayKey(cutoffDateOrIso);
    if (!cutoffDk) return false;
    var slots = entries(event);
    for (var i = 0; i < slots.length; i++) {
        var sDk = dayKey(slots[i].startDate || slots[i].dateTime);
        if (sDk && sDk < cutoffDk) return true;
    }
    return false;
}

// Smart past-preserving recurring delete:
// Truncate the series inclusively at (cutoffDate - 1 day), preserving all saved
// occurrences before cutoffDate and pruning clicked + future occurrences,
// overrides, and completedDates >= cutoffDate. Returns null if no earlier
// occurrence exists (caller should remove the entire event).
function truncateRecurringFrom(event, cutoffDateOrIso) {
    if (!event || typeof event !== "object") return null;
    var rec = String(event.recurrence || "none");
    if (rec === "none") return null;
    var cutoffDk = dayKey(cutoffDateOrIso);
    if (!cutoffDk) return null;
    var untilDk = prevDayKey(cutoffDk);
    if (!untilDk) return null;
    if (!hasEarlierOccurrence(event, cutoffDk)) return null;

    var existingUntil = repeatUntilKey(event);
    var effectiveUntil = (existingUntil && existingUntil < untilDk) ? existingUntil : untilDk;

    var grouped = Array.isArray(event.occurrences) && event.occurrences.length > 0;
    var updated = Object.assign({}, event, { repeatUntil: effectiveUntil });
    delete updated.repeatEndDate;
    delete updated.until;

    if (Array.isArray(event.plannerOverrides)) {
        updated.plannerOverrides = event.plannerOverrides.filter(function(item) {
            if (!item || typeof item !== "object") return false;
            var origDk = dayKey(item.originalStartDate);
            var startDk = dayKey(item.startDate);
            if (origDk && origDk >= cutoffDk) return false;
            if (startDk && startDk >= cutoffDk) return false;
            return true;
        });
    }

    if (Array.isArray(event.completedDates)) {
        updated.completedDates = normalizedCompletedDates(event).filter(function(d) {
            return d < cutoffDk;
        });
    }

    if (!grouped) {
        // Legacy single-slot recurring event whose saved anchor is < cutoffDk
        return updated;
    }

    var rawSlots = entries(event);
    var keptSlots = [];
    var oldCycleStart = Math.max(0, Number(event.repeatCycleStart || 0));
    var newCycleStart = -1;
    for (var i = 0; i < rawSlots.length; i++) {
        var sDk = dayKey(rawSlots[i].startDate || rawSlots[i].dateTime);
        if (sDk && sDk < cutoffDk) {
            if (i >= oldCycleStart && newCycleStart < 0)
                newCycleStart = keptSlots.length;
            keptSlots.push(rawSlots[i]);
        }
    }
    if (!keptSlots.length) return null;

    // If any kept slots belong to the active cycle, keep cycleStart pointing at
    // the earliest kept active slot so intermediate cycles before repeatUntil
    // can still project; otherwise mark all kept slots archived.
    if (newCycleStart < 0)
        newCycleStart = keptSlots.length;
    updated.repeatCycleStart = newCycleStart;
    return store(updated, keptSlots);
}

// Single-day projection matching WeeklyPlannerPolicy.project + FutureSchedule + repeatUntil.
// Used by Events.getTasksForDate() and Events.hasEventsForDate() so To-Do, Nexus
// Daily Note auto-creation, and Weekly/Yearly Planner never drift.
function projectOccurrencesForDate(event, dateOrIso, futureSchedule) {
    if (!event || typeof event !== "object") return [];
    var dk = dayKey(dateOrIso);
    var dayStart = parseDayKey(dk);
    if (!dayStart) return [];
    var dayEnd = new Date(dayStart.getFullYear(), dayStart.getMonth(), dayStart.getDate() + 1, 0, 0, 0, 0);
    var cutoff = repeatUntilKey(event);
    var out = [];

    if (futureSchedule && typeof futureSchedule.has === "function" && futureSchedule.has(event)) {
        var ranges = futureSchedule.project(event, dayStart, dayEnd) || [];
        for (var fi = 0; fi < ranges.length; fi++) {
            var r = ranges[fi];
            var fs = valid(r.startDate), fe = valid(r.endDate);
            if (!fs || !fe || fs >= dayEnd || fe <= dayStart) continue;
            if (r.virtual && cutoff && dayKey(fs) > cutoff) continue;
            out.push({
                startDate: fs,
                endDate: fe,
                occurrenceIndex: r.occurrenceIndex,
                virtual: !!r.virtual,
                allDay: event.allDay === true,
                dateKey: dk
            });
        }
        return out;
    }

    var grouped = Array.isArray(event.occurrences) && event.occurrences.length > 0;
    var slots = grouped ? event.occurrences : [event];
    var repeatingGroup = Array.isArray(event.repeatTemplate)
        && event.repeatTemplate.length > 0
        && (event.recurrence || "none") !== "none";
    var cycleBoundary = Math.max(0, Number(event.repeatCycleStart || 0));

    function civilIdx(d) {
        return Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()) / 86400000;
    }
    function addDaysDate(d, n) {
        var next = new Date(d);
        next.setDate(next.getDate() + n);
        return next;
    }

    for (var slotIndex = 0; slotIndex < slots.length; slotIndex++) {
        var slot = slots[slotIndex];
        if (!slot) continue;
        var base = valid(slot.startDate || slot.dateTime);
        if (!base) continue;
        var baseEnd = valid(slot.endDate);
        var slotAllDay = slot.allDay !== undefined ? slot.allDay === true : event.allDay === true;
        var duration = baseEnd && baseEnd > base ? (baseEnd.getTime() - base.getTime()) : 3600000;
        var allDaySpan = slotAllDay && baseEnd && baseEnd > base
            ? Math.max(1, civilIdx(baseEnd) - civilIdx(base)) : 1;
        var activeGroup = repeatingGroup && slotIndex >= cycleBoundary;
        var recurring = (event.recurrence || "none") !== "none" && slot.singleOccurrence !== true;
        var anchor = (recurring && valid(slot.plannerSeriesStartDate)) || base;
        var anchorEnd = (recurring && valid(slot.plannerSeriesEndDate)) || baseEnd;
        var seriesDuration = anchorEnd && anchorEnd > anchor ? (anchorEnd.getTime() - anchor.getTime()) : duration;
        var canProject = recurring && !((repeatingGroup && !activeGroup) || (slot.notified === true && !activeGroup));

        var candidates = [anchor];
        if (canProject) {
            var spanMs = slotAllDay ? allDaySpan * 86400000 : seriesDuration;
            var earliest = new Date(dayStart.getTime() - spanMs - 2 * 86400000);
            var recMode = event.recurrence;
            if (recMode === "daily" || recMode === "weekly") {
                var step = recMode === "daily" ? 1 : 7;
                var first = Math.max(1, Math.floor((civilIdx(earliest) - civilIdx(anchor)) / step) - 1);
                var last = Math.ceil((civilIdx(dayEnd) - civilIdx(anchor)) / step);
                if (last - first + 1 > 1024) first = last - 1023;
                for (var n = first; n <= last; n++) candidates.push(addDaysDate(anchor, n * step));
            } else if (recMode === "monthly") {
                var firstM = (earliest.getFullYear() - anchor.getFullYear()) * 12 + earliest.getMonth() - anchor.getMonth();
                var lastM = (dayEnd.getFullYear() - anchor.getFullYear()) * 12 + dayEnd.getMonth() - anchor.getMonth();
                for (var m = Math.max(1, firstM - 1); m <= lastM + 1; m++) {
                    var mo = new Date(anchor.getFullYear(), anchor.getMonth() + m, 1, 12);
                    var monthly = new Date(mo.getFullYear(), mo.getMonth(), anchor.getDate(),
                        anchor.getHours(), anchor.getMinutes(), anchor.getSeconds(), anchor.getMilliseconds());
                    if (monthly.getMonth() === mo.getMonth()) candidates.push(monthly);
                }
            } else if (recMode === "yearly") {
                var firstY = Math.max(1, earliest.getFullYear() - anchor.getFullYear() - 1);
                var lastY = dayEnd.getFullYear() - anchor.getFullYear() + 1;
                for (var y = firstY; y <= lastY; y++) {
                    var yearly = new Date(anchor.getFullYear() + y, anchor.getMonth(), anchor.getDate(),
                        anchor.getHours(), anchor.getMinutes(), anchor.getSeconds(), anchor.getMilliseconds());
                    if (yearly.getMonth() === anchor.getMonth()) candidates.push(yearly);
                }
            }
        }

        var overrides = recurring && Array.isArray(event.plannerOverrides)
            ? event.plannerOverrides.filter(function(ov) {
                return ov.occurrenceIndex === slotIndex
                    && ov.materializedOccurrenceIndex === undefined
                    && ov.forwardedEventId === undefined;
            }) : [];
        function findOv(occDt) {
            var iso = occDt.toISOString();
            for (var oi = 0; oi < overrides.length; oi++) {
                if (overrides[oi].originalStartDate === iso) return overrides[oi];
            }
            return null;
        }
        function emit(occDt, saved, correction) {
            if (!saved && cutoff && dayKey(occDt) > cutoff) return;
            var actS = correction && valid(correction.startDate);
            var actE = correction && valid(correction.endDate);
            if (!actS || !actE || actE <= actS) correction = null;
            var s = correction ? actS : (slotAllDay ? new Date(saved ? base.getFullYear() : occDt.getFullYear(), saved ? base.getMonth() : occDt.getMonth(), saved ? base.getDate() : occDt.getDate(), 0, 0, 0, 0) : (saved ? base : occDt));
            var e = correction ? actE : (slotAllDay ? addDaysDate(s, allDaySpan) : new Date(s.getTime() + (saved ? duration : seriesDuration)));
            if (!saved && cutoff && dayKey(s) > cutoff) return;
            if (s >= dayEnd || e <= dayStart) return;
            out.push({
                startDate: s,
                endDate: e,
                occurrenceIndex: slotIndex,
                virtual: !saved,
                allDay: slotAllDay,
                dateKey: dk
            });
        }

        var sawAnchor = false;
        var seenVirtual = {};
        for (var ci = 0; ci < candidates.length; ci++) {
            var cand = candidates[ci];
            if (!cand) continue;
            var saved = cand.getTime() === anchor.getTime();
            if (saved) sawAnchor = true;
            if (!saved) seenVirtual[cand.toISOString()] = true;
            if (!saved && cand.getTime() === base.getTime() && base.getTime() !== anchor.getTime()) continue;
            emit(cand, saved, saved ? null : findOv(cand));
        }
        for (var vi = 0; vi < overrides.length; vi++) {
            var ov = overrides[vi];
            if (seenVirtual[ov.originalStartDate]) continue;
            var origDt = valid(ov.originalStartDate);
            if (origDt) emit(origDt, false, ov);
        }
        if (!sawAnchor && anchor.getTime() !== base.getTime())
            emit(base, true, null);
    }
    return out;
}


