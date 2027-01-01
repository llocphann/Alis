#!/usr/bin/env python3
"""Local metadata, capability discovery, and prompt admission; owned protocol fixtures."""
import copy
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import sys
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts/ai'))
import local_provider as local
import importlib.util

spec_disc = importlib.util.spec_from_file_location(
    'discover_provider_models', ROOT / 'scripts/ai/discover-provider-models.py'
)
discover = importlib.util.module_from_spec(spec_disc)
spec_disc.loader.exec_module(discover)

row = {
    'id': 'fixture', 'type': 'vlm', 'compatibility_type': 'gguf', 'arch': 'qwen35',
    'quantization': 'Q5_K_XL', 'state': 'loaded', 'max_context_length': 4096,
}
ollama = {
    'details': {'format': 'gguf', 'quantization_level': 'Q4_K_M'},
    'model_info': {'general.architecture': 'fixture'},
}

for endpoint in (
    'https://example.test/v1', 'http://127.0.0.1.evil/v1', 'http://localhost@evil/v1',
    'http://127.00.0.1/v1', 'file:///etc/passwd', 'http://127.0.0.1:0/v1', 'http://@127.0.0.1/v1',
):
    try:
        local.origin(endpoint)
    except local.LocalProviderError:
        pass
    else:
        raise AssertionError('unverified origin accepted')

for patch in (
    {'type': 'cloud'}, {'compatibility_type': 'proxy'}, {'remote_host': 'example.test'},
    {'is_remote': True}, {'remote_model': False}, {'arch': None}, {'quantization': None},
    {'max_context_length': True}, {'state': 'unknown'},
):
    try:
        local.lmstudio_metadata({'data': [{**row, **patch}]}, 'fixture')
    except local.LocalProviderError:
        pass
    else:
        raise AssertionError('remote/malformed metadata accepted')

# v0 accepts dict{"name"} quantization, llm/vlm, and gguf/mlx/safetensors/onnx
for fmt in ('gguf', 'mlx', 'safetensors', 'onnx'):
    meta_dict_q = local.lmstudio_metadata(
        {'data': [{**row, 'compatibility_type': fmt, 'quantization': {'name': '4bit'}}]},
        'fixture',
    )
    assert meta_dict_q['format'] == fmt and meta_dict_q['quantization'] == '4bit'

for patch in ({'remote_model': 'cloud'}, {'remote_host': 'remote.test'}, {'details': None}, {'model_info': {}}):
    try:
        local.ollama_metadata({**ollama, **patch}, 'fixture')
    except local.LocalProviderError:
        pass
    else:
        raise AssertionError('Ollama relay accepted')

for fmt in ('gguf', 'mlx', 'safetensors'):
    assert local.ollama_metadata({**ollama, 'details': {**ollama['details'], 'format': fmt}}, 'fixture')['format'] == fmt

assert len(local.fingerprint(local.lmstudio_metadata({'data': [row]}, 'fixture'))) == 64
assert len(local.fingerprint(local.lmstudio_metadata({'data': [{**row, 'state': 'loading'}]}, 'fixture'))) == 64
assert (
    local.fingerprint(local.lmstudio_metadata({'data': [row]}, 'fixture'))
    == local.fingerprint(local.lmstudio_metadata({'data': [{**row, 'max_context_length': 8192}]}, 'fixture'))
)
assert local.ollama_metadata(ollama, 'fixture')['provider'] == 'ollama'

llama_row = {
    'id': 'qwen4-fixture', 'aliases': ['qwen4-alias'], 'owned_by': 'llamacpp',
    'architecture': {'input_modalities': ['text'], 'output_modalities': ['text']},
    'meta': {'n_ctx': 16384, 'n_params': 56376690560, 'size': 35419213312, 'ftype': 'IQ4_XS - 4.25 bpw'},
}
llama_verified = local.llamacpp_metadata({'data': [llama_row]}, 'qwen4-fixture')
assert llama_verified['quantization'] == 'IQ4_XS' and llama_verified['contextTokens'] == 16384
assert llama_verified['architecture'] == 'llamacpp' and llama_verified['format'] == 'gguf'
assert local.llamacpp_metadata({'data': [{**llama_row, 'meta': {**llama_row['meta'], 'ftype': 15}}]}, 'qwen4-alias')['quantization'] == 'ftype_15'
for patch in (
    {'owned_by': 'openai'}, {'remote_host': 'cloud.test'}, {'is_remote': True}, {'type': 'cloud'},
    {'meta': None}, {'meta': {**llama_row['meta'], 'n_ctx': True}},
    {'meta': {**llama_row['meta'], 'n_params': 0}}, {'meta': {**llama_row['meta'], 'size': 0}},
    {'meta': {**llama_row['meta'], 'ftype': True}}, {'meta': {**llama_row['meta'], 'ftype': ''}},
):
    try:
        local.llamacpp_metadata({'data': [{**llama_row, **patch}]}, 'qwen4-fixture')
    except local.LocalProviderError:
        pass
    else:
        raise AssertionError(f'remote/malformed llamacpp metadata accepted: {patch}')

native = {
    'key': 'fixture', 'type': 'llm', 'format': 'gguf', 'architecture': 'qwen35',
    'quantization': {'name': 'Q5_K_XL'}, 'max_context_length': 4096,
    'loaded_instances': [{'id': 'fixture', 'config': {'context_length': 4096}}],
    'capabilities': {
        'vision': True,
        'trained_for_tool_use': True,
        'reasoning': {'allowed_options': ['off', 'on'], 'default': 'on'},
    },
}
verified = local.lmstudio_metadata({'data': [row]}, 'fixture')
verified_v1 = local.lmstudio_v1_metadata({'models': [native]}, 'fixture')
assert local.fingerprint(verified_v1) == local.fingerprint(verified)
assert local.lmstudio_reasoning_off({'models': [native]}, 'fixture', verified)
native_inst_ctx = {k: v for k, v in native.items() if k != 'max_context_length'}
verified_inst_ctx = local.lmstudio_v1_metadata({'models': [native_inst_ctx]}, 'fixture')
assert verified_inst_ctx['contextTokens'] == 4096
assert local.lmstudio_reasoning_off({'models': [native_inst_ctx]}, 'fixture', verified_inst_ctx)
alias = {**native, 'key': 'file-key', 'loaded_instances': [{'id': 'fixture'}]}
assert local.lmstudio_reasoning_off({'models': [alias]}, 'fixture', verified)

# Non-capped reasoning levels (>5 options and custom lowercase ASCII tokens)
extended_native = {
    **native,
    'type': 'vlm',
    'format': 'mlx',
    'quantization': '4bit',
    'capabilities': {
        'reasoning': {
            'allowed_options': ['none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max', 'high'],
            'default': 'medium',
        }
    },
}
extended_verified = local.lmstudio_v1_metadata({'models': [extended_native]}, 'fixture')
assert extended_verified['format'] == 'mlx' and extended_verified['quantization'] == '4bit'
assert local.lmstudio_reasoning_levels({'models': [extended_native]}, 'fixture', extended_verified) == [
    'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'
]
six_unique_native = {
    **native,
    'capabilities': {
        'reasoning': {'allowed_options': ['none', 'low', 'medium', 'high', 'xhigh', 'max'], 'default': 'none'}
    },
}
assert local.lmstudio_reasoning_off({'models': [six_unique_native]}, 'fixture', verified)

for patch in (
    {'capabilities': {}}, {'capabilities': {'reasoning': True}},
    {'capabilities': {'reasoning': {'allowed_options': ['on'], 'default': 'on'}}},
    {'capabilities': {'reasoning': {'allowed_options': ['off', 'off'], 'default': 'off'}}},
    {'capabilities': {'reasoning': {'allowed_options': ['off', True], 'default': 'off'}}},
    {'capabilities': {'reasoning': {'allowed_options': ['off'], 'default': 'on'}}},
    {'architecture': 'different'}, {'format': 'relay'}, {'quantization': {'name': 'Q8_0'}},
    {'max_context_length': True}, {'remote_host': 'remote.test'}, {'type': 'embedding'},
):
    assert not local.lmstudio_reasoning_off({'models': [{**native, **patch}]}, 'fixture', verified), patch
for payload in ({}, {'models': []}, {'models': [native, alias]}, {'models': [None]}):
    assert not local.lmstudio_reasoning_off(payload, 'fixture', verified)

for patch in (
    {'type': 'cloud'}, {'format': 'proxy'}, {'remote_host': 'cloud.test'},
    {'is_remote': True}, {'architecture': None}, {'quantization': None},
    {'max_context_length': None}, {'max_context_length': True},
):
    try:
        local.lmstudio_v1_metadata({'models': [{**native, **patch}]}, 'fixture')
    except local.LocalProviderError:
        pass
    else:
        raise AssertionError(f'malformed/remote v1 metadata accepted: {patch}')

# Cloud normalizer capability schema checks
gem_models = discover._normalize_gemini(
    {
        'models': [
            {
                'name': 'models/gemini-2.5-pro',
                'supportedGenerationMethods': ['generateContent'],
                'thinking': True,
                'maxTemperature': 2.0,
            },
            {
                'name': 'models/gemini-2.0-flash',
                'supportedGenerationMethods': ['generateContent'],
                'thinking': False,
                'maxTemperature': 1.5,
            },
        ]
    },
    'google-gemini',
    'https://generativelanguage.googleapis.com/v1beta/models/{model}:streamGenerateContent',
    'gemini',
    True,
    'gemini',
    False,
)
assert gem_models[0]['capabilities']['reasoning'] == 'supported'
assert gem_models[0]['capabilities']['temperature'] == 'supported'
assert gem_models[0]['capabilities']['temperatureMax'] == 2.0
assert gem_models[1]['capabilities']['reasoning'] == 'unsupported'
assert gem_models[1]['capabilities']['temperatureMax'] == 1.5

or_models = discover._normalize_openrouter(
    {
        'data': [
            {'id': 'or/reasoner', 'supported_parameters': ['temperature', 'reasoning']},
            {'id': 'or/fixed-temp', 'supported_parameters': ['tools']},
        ]
    },
    'openrouter',
    'https://openrouter.ai/api/v1/chat/completions',
    'openai',
    True,
    'openrouter',
    False,
)
assert or_models[0]['capabilities']['temperature'] == 'supported'
assert or_models[0]['capabilities']['reasoning'] == 'supported'
assert or_models[1]['capabilities']['temperature'] == 'unsupported'
assert or_models[1]['capabilities']['reasoning'] == 'unsupported'

ant_models = discover._normalize_anthropic(
    {'data': [{'id': 'claude-sonnet-4-6', 'display_name': 'Claude Sonnet 4.6'}]},
    'anthropic',
    'https://api.anthropic.com/v1/messages',
    'anthropic',
    True,
    'anthropic',
    False,
)
assert ant_models[0]['capabilities']['temperature'] == 'supported'
assert ant_models[0]['capabilities']['temperatureMax'] == 1.0
assert ant_models[0]['capabilities']['reasoning'] == 'supported'

oai_models = discover._normalize_generic(
    {'data': [{'id': 'gpt-4.1'}]},
    'openai',
    'https://api.openai.com/v1/chat/completions',
    'openai',
    True,
    'openai',
    False,
)
assert oai_models[0]['capabilities']['temperature'] == 'supported'
assert oai_models[0]['capabilities']['temperatureMax'] == 2.0

# Ollama normalizer never guesses reasoning from fine-tune names without /api/show capabilities
ol_unit = discover._normalize_ollama(
    {'models': [{'name': 'plusiq-defiant-fable-heretic-qwen3:latest', 'details': {'format': 'gguf'}}]},
    'ollama',
    'http://127.0.0.1:11434/v1/chat/completions',
    'openai',
    False,
    'ollama',
    True,
)
assert ol_unit[0]['capabilities']['reasoning'] == 'unknown'
assert ol_unit[0]['capabilities']['temperature'] == 'supported'

state = {
    'row': copy.deepcopy(row),
    'native': copy.deepcopy(native),
    'show': copy.deepcopy(ollama),
    'tags': [{'name': 'fixture-ollama', 'details': {'format': 'gguf', 'quantization_level': 'Q4_K_M'}}],
    'requests': [],
    'mode': 'ok',
    'v0_enabled': True,
    'v1_rows': [{'id': 'fixture'}],
    'large_response': False,
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_json(self, value):
        raw = json.dumps(value).encode()
        self.send_response(200)
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        if state['mode'] == 'redirect':
            self.send_response(302)
            self.send_header('Location', 'http://127.0.0.1:1/never')
            self.end_headers()
            return
        if self.path == '/api/v0/models':
            if not state['v0_enabled']:
                return self.send_error(404)
            return self.send_json({'data': [state['row']]})
        if self.path == '/api/v1/models' and state['native'] is not None:
            return self.send_json({'models': [state['native']]})
        if self.path == '/v1/models':
            return self.send_json({'data': state['v1_rows']})
        if self.path == '/api/tags':
            return self.send_json({'models': state['tags']})
        self.send_error(404)

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/api/show':
            return self.send_json(state['show'])
        state['requests'].append((data, dict(self.headers)))
        if state['mode'] == 'rate-limited':
            self.send_response(429)
            self.end_headers()
            self.wfile.write(b'private provider prose')
            return
        if state['mode'] == 'bad-param':
            self.send_response(400)
            self.end_headers()
            self.wfile.write(b'{"error":{"message":"Unknown parameter: reasoning_effort (private provider prose)"}}')
            return
        self.send_response(200)
        self.end_headers()
        if state['large_response']:
            chunk = ('data: ' + json.dumps({'choices': [{'delta': {'content': 'x' * 2048}}]}) + '\n\n').encode()
            for _ in range(700):  # ~1.4 MiB > old 1 MiB cap, < 16 MiB cap
                self.wfile.write(chunk)
            self.wfile.write(b'data: [DONE]\n\n')
        else:
            self.wfile.write(b'data: {"choices":[{"delta":{"content":"fixture reply"}}]}\n\ndata: [DONE]\n\n')


server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = 'http://127.0.0.1:' + str(server.server_port)
body = {'model': 'fixture', 'stream': True, 'messages': [{'role': 'user', 'content': 'fixture private prompt'}]}

try:
    expected = local.verify('lmstudio', base + '/v1/chat/completions', 'fixture')['fingerprint']
    env = dict(
        os.environ,
        AI_ENDPOINT=base + '/v1/chat/completions',
        AI_LOCAL_MODEL='fixture',
        AI_LOCAL_PROVIDER='lmstudio',
        AI_LOCAL_FINGERPRINT=expected,
        AI_LOCAL_KEY='fixture-key',
        HTTP_PROXY='http://127.0.0.1:1',
        http_proxy='http://127.0.0.1:1',
        NO_PROXY='',
        no_proxy='',
    )

    def call(payload=body, environment=env):
        return subprocess.run(
            [sys.executable, str(ROOT / 'scripts/ai/local-provider-session.py')],
            input=json.dumps(payload) + '\n',
            env=environment,
            capture_output=True,
            text=True,
            timeout=12,
        )

    accepted = call()
    assert accepted.returncode == 0 and '__ALIS_HTTP_STATUS__:200' in accepted.stdout
    assert state['requests'][0][0] == body and state['requests'][0][1]['Authorization'] == 'Bearer fixture-key'
    assert 'fixture-key' not in accepted.stdout + accepted.stderr

    # Request >128 KiB (<4 MiB) succeeds and response >1 MiB (<16 MiB) succeeds
    state['large_response'] = True
    big_body = {**body, 'messages': [{'role': 'user', 'content': 'a' * (256 * 1024)}]}
    big_ok = call(big_body)
    assert big_ok.returncode == 0 and '__ALIS_HTTP_STATUS__:200' in big_ok.stdout
    state['large_response'] = False

    # Request >4 MiB fails with allowlisted diagnostic and zero secret/prompt leakage
    too_big = {**body, 'messages': [{'role': 'user', 'content': 'b' * (4 * 1024 * 1024 + 1024)}]}
    rejected_big = call(too_big)
    assert rejected_big.returncode == 1 and '4 MiB' in rejected_big.stdout
    assert 'fixture-key' not in rejected_big.stdout + rejected_big.stderr

    # Benign runtime context refresh (loaded_context_length / max_context_length reload) is tolerated
    before = len(state['requests'])
    state['native'] = {**native, 'max_context_length': 8192, 'loaded_context_length': 8192}
    assert call().returncode == 0 and len(state['requests']) == before + 1
    state['native'] = copy.deepcopy(native)

    # Primary /api/v1/models tampering is rejected with clear allowlisted diagnostics
    before = len(state['requests'])
    for patch in (
        {'remote_host': 'cloud.test'},
        {'quantization': {'name': 'Q8_0'}},
        {'type': 'cloud'},
        {'max_context_length': None},
    ):
        state['native'] = {**native, **patch}
        rejected = call()
        assert rejected.returncode == 1 and len(state['requests']) == before
        assert 'fixture private prompt' not in rejected.stdout + rejected.stderr
        assert 'fixture-key' not in rejected.stdout + rejected.stderr
    state['native'] = copy.deepcopy(native)

    # Fallback /api/v0/models tampering (when /api/v1/models is unavailable) is also rejected
    state['native'] = None
    for patch in (
        {'remote_host': 'cloud.test'},
        {'quantization': 'Q8_0'},
        {'type': 'cloud'},
        {'max_context_length': None},
    ):
        state['row'] = {**row, **patch}
        rejected = call()
        assert rejected.returncode == 1 and len(state['requests']) == before
        assert 'fixture private prompt' not in rejected.stdout + rejected.stderr
        assert 'fixture-key' not in rejected.stdout + rejected.stderr
    state['row'] = copy.deepcopy(row)
    state['native'] = copy.deepcopy(native)

    assert call({**body, 'model': 'cloud-alias'}).returncode == 1 and len(state['requests']) == before
    state['mode'] = 'redirect'
    assert call().returncode == 1 and len(state['requests']) == before
    state['mode'] = 'ok'

    # LM Studio discovery: /api/v1/models probed FIRST (works even if v0 is 404)
    state['v0_enabled'] = False
    disc_cmd = [
        sys.executable, str(ROOT / 'scripts/ai/discover-provider-models.py'),
        '--provider-id', 'lmstudio', '--kind', 'openai-compatible',
        '--models-url', base + '/v1/models',
        '--chat-endpoint', base + '/v1/chat/completions', '--local',
    ]
    result = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    item = json.loads(result.stdout)['models'][0]
    assert item['local'] and item['localVerified'] and item['localFingerprint'] == expected
    assert item['state'] == 'loaded'
    assert item['capabilities']['reasoning'] == 'supported'
    assert item['capabilities']['reasoningOff'] == 'supported'
    assert item['capabilities']['reasoningLevels'] == ['off', 'on']
    assert item['capabilities']['temperature'] == 'supported'
    assert item['capabilities']['vision'] == 'supported'
    assert item['capabilities']['toolCalling'] == 'supported'
    state['v0_enabled'] = True

    # v1 cloud row fails closed
    state['native'] = {**native, 'type': 'cloud'}
    result = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    item = json.loads(result.stdout)['models'][0]
    assert not item['local'] and not item['localVerified'] and not item['localFingerprint']

    # v0 fallback cloud row fails closed when v1 unavailable
    state['native'] = None
    state['row'] = {**row, 'type': 'cloud'}
    result = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    item = json.loads(result.stdout)['models'][0]
    assert not item['local'] and not item['localVerified'] and not item['localFingerprint']

    # Rate limit and optional-parameter 400 allowlisted diagnostics never echo raw prose
    state['native'] = copy.deepcopy(native)
    state['row'] = copy.deepcopy(row)
    state['mode'] = 'rate-limited'
    limited = call()
    assert limited.returncode == 1 and '__ALIS_HTTP_STATUS__:429' in limited.stdout
    assert 'private provider prose' not in limited.stdout + limited.stderr

    state['mode'] = 'bad-param'
    badp = call()
    assert badp.returncode == 1 and '__ALIS_HTTP_STATUS__:400' in badp.stdout
    assert 'reasoning_effort' in badp.stdout
    assert 'private provider prose' not in badp.stdout + badp.stderr

    # Verify _classify_http_error covers "does not support", "disallowed", and does not misclassify model names
    spec_sess = importlib.util.spec_from_file_location(
        'local_provider_session', ROOT / 'scripts/ai/local-provider-session.py'
    )
    sess_mod = importlib.util.module_from_spec(spec_sess)
    spec_sess.loader.exec_module(sess_mod)
    assert "optional parameter 'reasoning_effort'" in sess_mod._classify_http_error(
        400, b"Model 'gpt-4' does not support parameter 'reasoning_effort'"
    )
    assert "optional parameter 'temperature'" in sess_mod._classify_http_error(
        422, b"temperature is disallowed when reasoning is active"
    )
    assert "optional parameter" not in sess_mod._classify_http_error(
        400, b"Unknown model 'my-reasoning-v1'"
    )

    state['mode'] = 'ok'
    instant = {**body, 'reasoning': {'effort': 'none'}, 'store': False, 'max_output_tokens': 256}
    instant_env = {**env, 'AI_ENDPOINT': base + '/v1/responses'}
    before = len(state['requests'])
    assert call(instant, instant_env).returncode == 0 and len(state['requests']) == before + 1
    before = len(state['requests'])
    for replacement in (
        None,
        {**native, 'capabilities': {}},
        {**native, 'capabilities': {'reasoning': {'allowed_options': ['on'], 'default': 'on'}}},
        {**native, 'architecture': 'changed'},
    ):
        state['native'] = replacement
        rejected = call(instant, instant_env)
        assert rejected.returncode == 1 and len(state['requests']) == before, 'stale capability released the prompt'
        assert 'fixture private prompt' not in rejected.stdout + rejected.stderr
        assert 'fixture-key' not in rejected.stdout + rejected.stderr

    # Old servers still support ordinary local chat via v0 fallback, but cannot advertise Instant.
    state['native'] = None
    assert call().returncode == 0 and len(state['requests']) == before + 1
    catalog = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    item = json.loads(catalog.stdout)['models'][0]
    assert item['localVerified'] and item['capabilities']['reasoningOff'] == 'unknown'

    # Ollama live discovery reads native /api/show capabilities array
    state['show'] = {**ollama, 'capabilities': ['completion', 'thinking', 'vision', 'tools']}
    ol_cat = subprocess.run(
        [
            sys.executable, str(ROOT / 'scripts/ai/discover-provider-models.py'),
            '--provider-id', 'ollama', '--kind', 'ollama',
            '--models-url', base + '/api/tags',
            '--chat-endpoint', base + '/v1/chat/completions', '--local',
        ],
        capture_output=True, text=True, timeout=8,
    )
    ol_item = json.loads(ol_cat.stdout)['models'][0]
    assert ol_item['localVerified']
    assert ol_item['capabilities']['reasoning'] == 'supported'
    assert ol_item['capabilities']['reasoningLevels'] == ['off', 'on']
    assert ol_item['capabilities']['vision'] == 'supported'
    assert ol_item['capabilities']['toolCalling'] == 'supported'
    assert ol_item['capabilities']['temperature'] == 'supported'
    state['show'] = copy.deepcopy(ollama)

    # Standalone llama-server (/api/v1/models & /api/v0/models -> 404, /v1/models -> owned_by='llamacpp' + meta)
    llama_live_row = {
        'id': 'qwen4-fixture', 'aliases': ['qwen4-fixture'], 'owned_by': 'llamacpp',
        'architecture': {'input_modalities': ['text'], 'output_modalities': ['text']},
        'meta': {'n_ctx': 16384, 'n_params': 56376690560, 'size': 35419213312, 'ftype': 'IQ4_XS - 4.25 bpw'},
    }
    state['v0_enabled'] = False
    state['native'] = None
    state['v1_rows'] = [llama_live_row]
    llama_cat = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    llama_item = json.loads(llama_cat.stdout)['models'][0]
    llama_fp = local.verify('lmstudio', base + '/v1/chat/completions', 'qwen4-fixture')['fingerprint']
    assert llama_item['local'] and llama_item['localVerified'] and llama_item['localFingerprint'] == llama_fp
    assert llama_item.get('state') == 'loaded' and llama_item['quantization'] == 'IQ4_XS'
    assert llama_item['contextTokens'] == 16384
    assert llama_item['capabilities']['reasoning'] == 'supported'
    assert llama_item['capabilities']['vision'] == 'unsupported'
    assert llama_item['capabilities']['reasoningOff'] == 'unknown'

    llama_body = {**body, 'model': 'qwen4-fixture'}
    llama_env = {**env, 'AI_LOCAL_MODEL': 'qwen4-fixture', 'AI_LOCAL_FINGERPRINT': llama_fp}
    before = len(state['requests'])
    llama_ok = call(llama_body, llama_env)
    assert llama_ok.returncode == 0 and '__ALIS_HTTP_STATUS__:200' in llama_ok.stdout and len(state['requests']) == before + 1
    before = len(state['requests'])
    bad_fp = call(llama_body, {**llama_env, 'AI_LOCAL_FINGERPRINT': '0' * 64})
    assert bad_fp.returncode == 1 and 'metadata changed' in bad_fp.stdout.lower()
    assert call({**llama_body, 'reasoning': {'effort': 'none'}}, {**llama_env, 'AI_ENDPOINT': base + '/v1/responses'}).returncode == 1
    assert len(state['requests']) == before

    # Fail-closed precedence: /api/v0/models HTTP 200 cloud row MUST NOT fall back to /v1/models llamacpp row.
    state['v0_enabled'] = True
    state['row'] = {**row, 'id': 'qwen4-fixture', 'type': 'cloud'}
    cloud_cat = subprocess.run(disc_cmd, capture_output=True, text=True, timeout=8)
    cloud_item = json.loads(cloud_cat.stdout)['models'][0]
    assert not cloud_item['local'] and not cloud_item['localVerified'] and not cloud_item['localFingerprint']
    assert call(llama_body, llama_env).returncode == 1 and len(state['requests']) == before
finally:
    server.shutdown()
    server.server_close()

print(
    'AI_LOCAL_PROVIDER_PASS positiveWeights unknownRelayDeny freshBeforePrompt staleFingerprint '
    'modelOverride redirect proxy credentialPrivacy catalog v1First nativeOffBinding '
    'freshOffBeforePrompt oldServerFallback llamaServerFallback v0PrecedenceFailClosed '
    'ollamaShowCaps cloudCaps largePayloads allowlistedErrors'
)
