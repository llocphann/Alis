#!/usr/bin/env python3
"""Qualify finite, monotonic dimming, optical veil algebra, quantized floor math,
veil history lookup, hashed persistence, and title-change luminance memory."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
program = (root / "services/antiFlashbangPolicy.js").read_text() + r"""
const assert = require('node:assert/strict');
assert.equal(multiplier(0), 1, 'dark content cannot amplify the selected brightness');
assert.equal(multiplier(30), 1, 'the default threshold leaves dark content unchanged');
assert(multiplier(100) < .25, 'white content is strongly dimmed by default');
for (const options of [{}, {strength: 0}, {strength: 1, minMultiplier: .05},
    {threshold: .95}, {threshold: -100, strength: Infinity, minMultiplier: NaN}]) {
    let previous = 1;
    for (let lightness = 0; lightness <= 100; lightness++) {
        const gain = multiplier(lightness, options);
        assert(Number.isFinite(gain) && gain >= .05 && gain <= 1);
        assert(gain <= previous + 1e-12, 'brighter content never increases gain');
        previous = gain;
    }
}
for (const sample of [NaN, Infinity, -1, 101, 'invalid']) assert.equal(multiplier(sample), 1);
assert.equal(multiplier(100, {strength: 0}), 1);
assert(Math.abs(multiplier(100, {strength: 1, minMultiplier: .30}) - .30) < 1e-12);
assert(multiplier(60, {threshold: .10}) < multiplier(60, {threshold: .50}), 'threshold changes sensitivity');
assert(multiplier(80, {strength: 1}) < multiplier(80, {strength: .50}), 'strength changes dimming');
assert.equal(bounded(NaN, 500, 250, 3000), 500);
assert.equal(bounded(1, 500, 250, 3000), 250);

// Optical veil de-compensation: L_true = clamp(L_captured / (1 - alpha), 0, 100)
assert(Math.abs(compensateVeilLightness(28.5, 0.70) - 95.0) < 1e-9, 'exact veil inversion');
assert.equal(compensateVeilLightness(95, 0), 95, 'zero veil is identity');
assert.equal(compensateVeilLightness(80, 0.80), 100, 'clamped to 100 on pre-veil frame');
assert(Number.isNaN(compensateVeilLightness(NaN, 0.5)), 'invalid sample stays NaN');
assert(Number.isNaN(compensateVeilLightness(-1, 0.5)), 'negative sample stays NaN');

// Constant-luminance optical veil handoff: hw * (1 - veil) === target
for (const target of [0.15, 0.25, 0.50, 0.80]) {
    for (const hw of [1.0, 0.80, 0.50, 0.25, 0.15]) {
        const alpha = veilOpacityForTarget(target, hw, 0.85);
        assert(alpha >= 0 && alpha <= 0.85, 'veil opacity bounded');
        if (target >= hw - 0.004) {
            assert.equal(alpha, 0, 'no veil needed once hardware reaches target');
        } else {
            const combined = hw * (1 - alpha);
            const expectedFloor = hw * (1 - 0.85);
            assert(Math.abs(combined - Math.max(target, expectedFloor)) < 1e-6,
                `constant perceived luminance mismatch: target=${target} hw=${hw} alpha=${alpha} combined=${combined}`);
        }
    }
}

// Quantized hardware backlight floor math (night-time low brightness!)
assert(Math.abs(actualHardwareMultiplier(1, 100, 0.05) - 0.20) < 1e-9,
    '5% night brightness clamped at raw=1 achieves 0.20 hw multiplier');
assert(Math.abs(actualHardwareMultiplier(1, 100, 0.01) - 1.0) < 1e-9,
    '1% brightness already at raw=1 achieves 1.0 hw multiplier (veil covers 100%)');
assert(Math.abs(actualHardwareMultiplier(12, 100, 0.60) - 0.20) < 1e-9,
    '60% brightness writing raw=12 achieves 0.20 hw multiplier');
const nightFloorHw = actualHardwareMultiplier(1, 100, 0.05);
const nightVeil = veilOpacityForTarget(0.12, nightFloorHw, 0.85);
assert(Math.abs(nightFloorHw * (1 - nightVeil) - 0.12) < 1e-6,
    'night-time hw floor + veil must hit exact 0.12 target');

// Speculative veil-only micro-shield
assert.equal(speculativeShieldMultiplier({strength: 0}), 1.0, 'zero strength disables speculative shield');
const defaultSpec = speculativeShieldMultiplier({strength: 0.90, minMultiplier: 0.12});
assert(defaultSpec >= 0.45 && defaultSpec <= 0.55, `default speculative shield should be ~0.50, got ${defaultSpec}`);

// Chronological veil history lookup (prevents timer starvation during smooth ramps)
const hist = [{t: 1000, alpha: 0.0}, {t: 1016, alpha: 0.75}, {t: 1036, alpha: 0.40}, {t: 1056, alpha: 0.0}];
assert.equal(lookupVeilAlphaAt(hist, 995, 0.0), 0.0, 'pre-history timestamp uses fallback');
assert.equal(lookupVeilAlphaAt(hist, 1005, 0.5), 0.0, 'before commit timestamp returns pre-jump alpha');
assert.equal(lookupVeilAlphaAt(hist, 1020, 0.0), 0.75, 'after jump commit returns veiled alpha');
assert.equal(lookupVeilAlphaAt(hist, 1040, 0.0), 0.40, 'mid-ramp returns exact ramp step');
assert.equal(lookupVeilAlphaAt(hist, 1080, 0.0), 0.0, 'post-handoff returns 0');

// Pre-emptive Luminance Memory: titleKey > hashedTitle > windowId > appId;
// title-change NEVER falls back to stale byWindowId; bright-capable detection; hashed persistence
const mem = createLuminanceMemory(16);
assert(Number.isNaN(mem.lookupWindow(1, 'firefox', 'Blank')));
mem.record(10, 'zen', 'Google Docs', 'ws1', 94);
mem.record(10, 'zen', 'GitHub Dark', 'ws1', 9);
assert.equal(mem.lookupWindow(10, 'zen', 'GitHub Dark'), 9, 'dark tab remembered separately');
assert.equal(mem.lookupWindow(10, 'zen', 'Google Docs'), 94, 'bright tab remembered separately');
assert(Number.isNaN(mem.lookupForTitleChange('zen', 'Brand New White Page')),
    'unseen title change must NOT inherit stale dark byWindowId from previous tab');
assert.equal(mem.lookupForTitleChange('zen', 'Google Docs'), 94,
    'seen title change hits exact tab memory');
assert.equal(mem.isAppBrightCapable('zen', 0.30), true,
    'browser that previously showed a 94% page is flagged bright-capable');
mem.record(20, 'kitty', 'fish', 'ws2', 8);
assert.equal(mem.isAppBrightCapable('kitty', 0.30), false,
    'dark-only terminal is NOT flagged bright-capable');
assert(mem.lookupWindow(99, 'zen', 'New Tab') > 30, 'new window of app inherits EMA app memory');
assert.equal(mem.lookupWorkspace('ws1', null), 9);
assert.equal(mem.lookupWorkspace('ws1', {id: 10, app_id: 'zen', title: 'Google Docs'}), 94,
    'active window lookup overrides workspace average');
mem.pruneWindow(10);
assert.equal(mem.lookupWindow(10, 'zen', 'Google Docs'), 94, 'title cache survives window prune');

// Privacy-preserving hashed persistence round-trip: ZERO plaintext window titles in JSON!
const exported = mem.exportPersistent();
const serialized = JSON.stringify(exported);
assert(!serialized.includes('Google Docs') && !serialized.includes('GitHub Dark'),
    'persisted luminance memory must NEVER contain plaintext window titles');
const mem2 = createLuminanceMemory(16);
mem2.importPersistent(JSON.parse(serialized));
assert.equal(mem2.lookupForTitleChange('zen', 'Google Docs'), 94,
    'reloaded hashed memory recovers bright tab across restarts');
assert.equal(mem2.lookupForTitleChange('zen', 'GitHub Dark'), 9,
    'reloaded hashed memory recovers dark tab across restarts');
assert.equal(mem2.isAppBrightCapable('zen', 0.30), true,
    'reloaded app peak preserves bright-capable flag across restarts');
assert.equal(mem2.isAppBrightCapable('kitty', 0.30), false);

// LRU eviction bound & invalid-input immunity
for (let i = 0; i < 40; i++) mem.record(1000 + i, '', '', '', 50);
assert(Number.isNaN(mem.lookupWindow(1000, '', '')), 'oldest window entry evicted by LRU');
assert.equal(mem.lookupWindow(1039, '', ''), 50, 'newest window entry retained');
mem.record(2000, 'unseen-app', 'Shell', 'ws2', NaN);
assert(Number.isNaN(mem.lookupWindow(2000, 'unseen-app', 'Shell')));

console.log('PASS: finite dim-only response, veil compensation/handoff, hw floor, speculative shield, veil history, title-change isolation & hashed persistence');
"""
subprocess.run(["node", "-e", program], check=True)
