#!/usr/bin/env node
const fs = require('fs');
const vm = require('vm');
const assert = require('assert/strict');
const path = require('path');
const api = vm.createContext({});
vm.runInContext(fs.readFileSync(path.join(__dirname, '../services/ai/AiReasoning.js'), 'utf8')
    .replace(/^\.pragma library\s*/, ''), api);
const model = (format, name = 'fixture') => ({api_format:format, model:name,
    capabilities:{reasoning:'supported'}, extraParams:{}});
const base = Object.freeze({temperature:.6, tools:[], messages:[]});
for (const effort of ['off','invalid',undefined])
    assert.equal(api.apply(model('openai'),base,effort),base, 'default does not alter provider data');
assert.equal(api.apply({...model('openai'),capabilities:{reasoning:'unknown'}},base,'high'),base);
assert.equal(api.apply(model('mistral'),base,'high'),base);
for (const effort of ['low','medium','high']) {
    const chat = api.apply(model('openai'),base,effort);
    assert.equal(chat.reasoning_effort,effort);
    assert.equal(chat.temperature,undefined);
    assert.equal(api.apply(model('openai-response'),base,effort).reasoning.effort,effort);
    const gemini3 = api.apply(model('gemini','gemini-3.1-pro'),base,effort);
    assert.equal(gemini3.generationConfig.thinkingConfig.thinkingLevel,effort);
    const gemini25 = api.apply(model('gemini','gemini-2.5-flash'),base,effort);
    assert.equal(gemini25.generationConfig.thinkingConfig.thinkingBudget,{low:1024,medium:4096,high:8192}[effort]);
    const adaptive = api.apply(model('anthropic','claude-sonnet-4-6'),base,effort);
    assert.equal(adaptive.thinking.type,'adaptive');
    assert.equal(adaptive.output_config.effort,effort);
    const manual = api.apply(model('anthropic','claude-sonnet-4-5'),base,effort);
    assert(manual.max_tokens > manual.thinking.budget_tokens);
    assert.equal(manual.temperature,1);
}
assert(!api.supported(model('gemini','gemini-3.1-flash-lite-image')));
assert(api.supported(model('gguf')));
assert.equal(api.apply({...model('openai'),extraParams:{temperature:1}},base,'high').temperature,.6);
assert.equal(base.temperature,.6, 'request overrides never mutate the input');
const local={...model('openai'),provider_id:'lmstudio',local:true,local_verified:true,
    capabilities:{reasoning:'unknown',reasoningOff:'supported'},
    local_fingerprint:'a'.repeat(64),endpoint:'http://127.0.0.1:1234/v1/chat/completions'};
assert.equal(api.instantEndpoint(local),'http://127.0.0.1:1234/v1/responses');
assert.equal(api.instantEndpoint({...local,endpoint:'http://[::1]:1234/v1/responses'}),'http://[::1]:1234/v1/responses');
for(const patch of [{local:false},{local_verified:false},{provider_id:'custom'},{local_fingerprint:''},
        {capabilities:{reasoning:'supported'}},{capabilities:{reasoning:'supported',reasoningOff:'unknown'}},
        {capabilities:{reasoning:'supported',reasoningOff:'unsupported'}},
        {api_format:'gemini'},{endpoint:'https://remote.test/v1/chat/completions'},
        {endpoint:'http://127.0.0.1:0/v1/chat/completions'},
        {endpoint:'http://127.0.0.1:65536/v1/chat/completions'},
        {endpoint:'http://user@127.0.0.1/v1/chat/completions'},
        {endpoint:'http://127.0.0.1/v1/chat/completions?key=private'},
        {endpoint:'http://127.0.0.1/custom-route'}])assert.equal(api.instantEndpoint({...local,...patch}),'');
const instant=api.apply({...local,api_format:'openai-response'},base,'instant');
assert.equal(instant.reasoning.effort,'none');assert.equal(instant.store,false);
assert.equal(instant.max_output_tokens,256);assert.equal(base.reasoning,undefined);
assert.equal(api.apply(local,base,'off'),base,'explicit Instant must not change the provider-default option');

const plain = v => JSON.parse(JSON.stringify(v));

// Strictly capability-driven: hardcoded fine-tune names without capabilities are unsupported
for (const name of ['qwen3-8b', 'plusiq-7b', 'defiant-fable', 'heretic-v2', 'deepseek-r1']) {
    assert.equal(api.supported({api_format:'openai', model:name, capabilities:{reasoning:'unknown'}}), false, name);
    assert.deepEqual(plain(api.thinkingLevelsFor({api_format:'openai', model:name, capabilities:{reasoning:'unknown'}})), []);
}

// thinkingLevelsFor: provider-declared levels (>5 levels + custom tokens) and protocol defaults
const multiLevel = {
    api_format: 'openai',
    model: 'fixture-custom',
    capabilities: {reasoning:'supported', reasoningLevels:['off','low','medium','high','xhigh','max','ultra_deep']}
};
const levels = plain(api.thinkingLevelsFor(multiLevel));
assert.equal(levels.length, 7);
assert.deepEqual(levels[4], {value:'xhigh', label:'Extra High', shortLabel:'XHigh'});
assert.deepEqual(levels[6], {value:'ultra_deep', label:'Ultra Deep', shortLabel:'Ultra Deep'});
assert.notEqual(levels[6].label, 'Max');
assert.notEqual(levels[6].shortLabel, 'Max');

const onOffModel = {api_format:'openai', model:'lm-onoff', capabilities:{reasoning:'supported', reasoningLevels:['off','on']}};
assert.deepEqual(plain(api.thinkingLevelsFor(onOffModel)), [
    {value:'off', label:'Off', shortLabel:'Off'},
    {value:'on', label:'On', shortLabel:'On'}
]);
assert.equal(api.apply(onOffModel, base, 'on').reasoning_effort, 'on');
// Qt QML stores nested capability arrays as sequence wrappers where Array.isArray() is false
// and .length lives on the prototype rather than as an own property.
const v4SequenceLike = Object.create({length: 2});
v4SequenceLike[0] = 'off';
v4SequenceLike[1] = 'on';
const qmlWrappedModel = {api_format:'openai', model:'qml-v4seq', capabilities:{reasoning:'supported', reasoningLevels: v4SequenceLike}};
assert.deepEqual(plain(api.thinkingLevelsFor(qmlWrappedModel)), [
    {value:'off', label:'Off', shortLabel:'Off'},
    {value:'on', label:'On', shortLabel:'On'}
]);
assert.equal(api.apply(qmlWrappedModel, base, 'on').reasoning_effort, 'on');
assert.deepEqual(plain(api.thinkingLevelsFor(model('openai'))).map(l => l.value), ['off','low','medium','high']);

// supportsTemperature and temperatureRangeFor
assert.equal(api.supportsTemperature({...model('openai'), capabilities:{temperature:'unsupported'}}, 'off'), false);
assert.equal(api.supportsTemperature(model('anthropic', 'claude-sonnet-4-6'), 'medium'), false);
assert.equal(api.supportsTemperature(model('anthropic', 'claude-sonnet-4-6'), 'off'), true);
assert.equal(api.supportsTemperature(model('openai'), 'high'), false);
assert.equal(api.supportsTemperature(model('openai'), 'off'), true);
assert.equal(api.supportsTemperature({...model('openai'), extraParams:{temperature:0.8}}, 'high'), true);
assert.equal(api.supportsTemperature(model('openai'), 'off', true), false);
assert.equal(api.supportsTemperature(model('openai'), 'off', {temperature:true}), false);
assert.deepEqual(plain(api.temperatureRangeFor(model('anthropic', 'claude-sonnet-4-6'))), {min:0, max:1});
assert.deepEqual(plain(api.temperatureRangeFor(model('openai'))), {min:0, max:2});
assert.deepEqual(plain(api.temperatureRangeFor({...model('gemini'), capabilities:{temperatureMin:0.2, temperatureMax:1.4}})), {min:0.2, max:1.4});

// Flexible semver checks (beyond gemini-3 and claude-4-[6-9])
assert.equal(api.apply(model('gemini', 'gemini-4.0-pro'), base, 'high').generationConfig.thinkingConfig.thinkingLevel, 'high');
for (const cname of ['claude-opus-4-10', 'claude-sonnet-5-0', 'claude-haiku-4-6']) {
    const out = api.apply(model('anthropic', cname), base, 'high');
    assert.equal(out.thinking.type, 'adaptive', cname);
    assert.equal(out.output_config.effort, 'high', cname);
    assert.equal(out.temperature, undefined, cname);
}

// 1-shot optional parameter rejection detection & stripping
const cases = [
    ["Unsupported value: 'temperature' is not supported", {model:'m', temperature:0.7}, 'temperature', 'temperature'],
    ['Extra inputs are not permitted: reasoning_effort', {model:'m', reasoning_effort:'high'}, 'reasoning_effort', 'reasoning'],
    ['Unrecognized request argument: reasoning', {model:'m', reasoning:{effort:'low'}}, 'reasoning', 'reasoning'],
    ['thinking is not supported for this model', {model:'m', thinking:{type:'adaptive'}, output_config:{effort:'high'}}, 'thinking', 'reasoning'],
    ['Unknown name "thinkingConfig" at generation_config', {generationConfig:{temperature:0.5, thinkingConfig:{thinkingLevel:'high'}}}, 'thinkingConfig', 'reasoning'],
    ['Invalid field output_config', {model:'m', output_config:{effort:'high'}}, 'output_config', 'reasoning'],
    ['Unknown field: chat_template_kwargs', {model:'m', chat_template_kwargs:{enable_thinking:true}}, 'chat_template_kwargs', 'reasoning'],
    ['`temperature` may only be set to 1 when thinking is enabled.', {model:'m', temperature:0.5}, 'temperature', 'temperature'],
    ["Model 'gpt-4' does not support 'reasoning_effort'", {model:'gpt-4', reasoning_effort:'high'}, 'reasoning_effort', 'reasoning'],
];
for (const [err, payload, expectedParam, expectedCap] of cases) {
    const m = api.detectRejectedOptionalParam(err, payload);
    assert(m && m.param === expectedParam && m.capKey === expectedCap, err);
    const stripped = api.stripOptionalParam(payload, m);
    assert(stripped !== null, err);
    if (expectedParam === 'thinkingConfig') assert.equal(stripped.generationConfig.thinkingConfig, undefined);
    else assert.equal(stripped[expectedParam], undefined);
}
assert.equal(api.detectRejectedOptionalParam("model 'thinking-v1' not found", {model:'thinking-v1', thinking:{type:'enabled'}}), null);
assert.equal(api.detectRejectedOptionalParam("Unknown model 'my-reasoning-v1'", {model:'my-reasoning-v1', reasoning:{effort:'high'}}), null);

console.log('AI_REASONING_PASS defaults capabilities chat responses Gemini Claude immutability levels temperatureRange semver downgrade');
