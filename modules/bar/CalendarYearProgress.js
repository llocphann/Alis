// Pure civil-calendar math and 12-month quarter-grouped capsule geometry
// for CalendarYearProgress. Uses UTC midnight deltas to remain immune to DST.

function isLeapYear(year) {
    const y = Math.floor(Number(year));
    if (!Number.isFinite(y)) return false;
    return (y % 4 === 0 && y % 100 !== 0) || (y % 400 === 0);
}

function daysInMonth(year, monthIndex) {
    const y = Math.floor(Number(year));
    const m = Math.floor(Number(monthIndex));
    if (!Number.isFinite(y) || !Number.isFinite(m)) return 30;
    return new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
}

function isoWeekNumber(year, monthIndex, day) {
    const date = new Date(Date.UTC(year, monthIndex, day));
    if (!Number.isFinite(date.getTime())) return 1;
    const dow = date.getUTCDay() || 7;
    date.setUTCDate(date.getUTCDate() + 4 - dow);
    const yearStart = new Date(Date.UTC(date.getUTCFullYear(), 0, 1));
    return Math.ceil((((date - yearStart) / 86400000) + 1) / 7);
}

function computeYearProgress(todayValue, minuteValue) {
    let base = todayValue instanceof Date ? todayValue : new Date(todayValue);
    if (!Number.isFinite(base.getTime())) {
        base = minuteValue instanceof Date ? minuteValue : new Date(minuteValue);
    }
    if (!Number.isFinite(base.getTime())) {
        base = new Date(2026, 0, 1, 12, 0, 0, 0);
    }

    const year = base.getFullYear();
    const monthIndex = base.getMonth();
    const dayOfMonth = base.getDate();
    const leap = isLeapYear(year);
    const totalDays = leap ? 366 : 365;

    const startUtc = Date.UTC(year, 0, 1);
    const todayUtc = Date.UTC(year, monthIndex, dayOfMonth);
    const dayOfYear = Math.max(1, Math.min(totalDays, Math.floor((todayUtc - startUtc) / 86400000) + 1));
    const daysRemaining = Math.max(0, totalDays - dayOfYear);

    // Derive fractional intra-day progress from minuteDate when on the same civil day;
    // fallback cleanly to 0.5 when only a date-only value is supplied.
    let timeFraction = 0.5;
    if (minuteValue !== undefined && minuteValue !== null) {
        const minDate = minuteValue instanceof Date ? minuteValue : new Date(minuteValue);
        if (Number.isFinite(minDate.getTime())
                && minDate.getFullYear() === year
                && minDate.getMonth() === monthIndex
                && minDate.getDate() === dayOfMonth) {
            timeFraction = Math.max(0, Math.min(1,
                (minDate.getHours() * 60 + minDate.getMinutes()) / 1440));
        }
    }

    const progress = Math.max(0, Math.min(1, (dayOfYear - 1 + timeFraction) / totalDays));
    const percentValue = progress * 100;
    // Never prematurely display 100.0% while time still remains on Dec 31.
    const displayPercent = progress >= 1.0 ? 100.0 : Math.min(99.9, Math.round(percentValue * 10) / 10);
    const percentText = displayPercent.toFixed(1) + "%";
    const quarter = Math.floor(monthIndex / 3) + 1;
    const isoWeek = isoWeekNumber(year, monthIndex, dayOfMonth);
    const currentMonthDays = daysInMonth(year, monthIndex);
    const currentMonthProgress = Math.max(0, Math.min(1,
        (dayOfMonth - 1 + timeFraction) / currentMonthDays));

    const months = [];
    for (let i = 0; i < 12; ++i) {
        const mDays = daysInMonth(year, i);
        const state = i < monthIndex ? "past" : (i === monthIndex ? "current" : "future");
        const fill = i < monthIndex ? 1 : (i > monthIndex ? 0 : currentMonthProgress);
        months.push({
            index: i,
            days: mDays,
            quarter: Math.floor(i / 3) + 1,
            state: state,
            fill: fill,
        });
    }

    return {
        year: year,
        isLeap: leap,
        totalDays: totalDays,
        dayOfYear: dayOfYear,
        daysRemaining: daysRemaining,
        monthIndex: monthIndex,
        dayOfMonth: dayOfMonth,
        currentMonthDays: currentMonthDays,
        currentMonthProgress: currentMonthProgress,
        quarter: quarter,
        isoWeek: isoWeek,
        timeFraction: timeFraction,
        progress: progress,
        percentValue: percentValue,
        percentText: percentText,
        months: months,
    };
}

function computeMonthRects(totalWidth) {
    const w = Math.max(0, Number(totalWidth) || 0);
    if (w <= 0) return [];
    const innerGap = w >= 200 ? 2.0 : 1.5;
    const quarterGap = w >= 200 ? 7.0 : 4.5;
    const totalGaps = 8 * innerGap + 3 * quarterGap;
    const capW = Math.max(2, (w - totalGaps) / 12);
    const rects = [];
    let x = 0;
    for (let i = 0; i < 12; ++i) {
        rects.push({ index: i, x: x, width: capW });
        x += capW;
        if (i < 11) {
            x += ((i + 1) % 3 === 0) ? quarterGap : innerGap;
        }
    }
    return rects;
}

function monthIndexAtX(x, totalWidth) {
    const rects = computeMonthRects(totalWidth);
    if (!rects.length) return -1;
    const px = Number(x);
    if (!Number.isFinite(px) || px < 0 || px > totalWidth) return -1;
    for (let i = 0; i < rects.length; ++i) {
        const r = rects[i];
        const nextLeft = i + 1 < rects.length ? rects[i + 1].x : totalWidth;
        const leftBound = i === 0 ? 0 : (rects[i - 1].x + rects[i - 1].width + r.x) * 0.5;
        const rightBound = i === rects.length - 1 ? totalWidth : (r.x + r.width + nextLeft) * 0.5;
        if (px >= leftBound && px <= rightBound)
            return r.index;
    }
    return -1;
}
