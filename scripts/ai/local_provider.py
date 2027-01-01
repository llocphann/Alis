"""Positive local-weight metadata checks shared by discovery and text I/O.

These checks trust the selected user's server, not a model's text or catalog
name. No inference, download, daemon startup, redirects or proxies are used.
"""
import hashlib
import ipaddress
import json
import math
import re
import urllib.error
import urllib.parse
import urllib.request

MAX_JSON = 1024 * 1024
_LMSTUDIO_V0_KEYS = ('type', 'compatibility_type', 'state', 'arch', 'max_context_length')
_LMSTUDIO_LOCAL_FORMATS = ('gguf', 'mlx', 'safetensors', 'onnx')
_OLLAMA_LOCAL_FORMATS = ('gguf', 'mlx', 'safetensors')
_REASONING_OPTION_RE = re.compile(r'^[a-z0-9][a-z0-9_-]{0,23}$')


class LocalProviderError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        raise LocalProviderError('redirect_blocked')


def origin(endpoint):
    try:
        url = urllib.parse.urlsplit(endpoint)
        port = url.port if url.port is not None else (443 if url.scheme == 'https' else 80)
        if (url.scheme not in ('http', 'https') or url.username is not None or url.password is not None
                or url.query or url.fragment or not ipaddress.ip_address(url.hostname).is_loopback
                or not 1 <= port <= 65535):
            raise ValueError()
    except (ValueError, TypeError):
        raise LocalProviderError('loopback_required') from None
    return urllib.parse.urlunsplit((url.scheme, url.netloc, '', '', ''))


def client():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())


def headers(key=''):
    if not isinstance(key, str) or any(c in key for c in '\r\n\x00'):
        raise LocalProviderError('invalid_credential')
    return {'Content-Type': 'application/json', **({'Authorization': 'Bearer '+key} if key else {})}


def request_json(url, key='', timeout=8, payload=None):
    origin(url)
    if not isinstance(timeout, (int, float)) or not math.isfinite(timeout) or timeout <= 0:
        raise LocalProviderError('invalid_timeout')
    request = urllib.request.Request(url, headers=headers(key),
        data=None if payload is None else json.dumps(payload).encode())
    try:
        with client().open(request, timeout=min(timeout, 8)) as response:
            raw = response.read(MAX_JSON+1)
        if len(raw) > MAX_JSON:
            raise LocalProviderError('metadata_too_large')
        return json.loads(raw)
    except (urllib.error.URLError, OSError, ValueError, UnicodeError):
        raise LocalProviderError('metadata_unavailable') from None


def text(value, maximum=160):
    return isinstance(value, str) and 0 < len(value) <= maximum and not any(ord(c) < 32 for c in value)


def _extract_quantization(raw):
    if text(raw, 40):
        return raw
    if isinstance(raw, dict):
        name = raw.get('name')
        if text(name, 40):
            return name
    return None


def remote(row):
    for key in ('remote_model', 'remote_host', 'remote', 'is_remote', 'device_identifier', 'deviceIdentifier'):
        if key not in row: continue
        value = row[key]
        if key in ('remote', 'is_remote'):
            if value is not False: return True
        elif value is not None and (not isinstance(value, str) or value != ''):
            return True
    return False


def _match_llamacpp_row(payload, model):
    rows = payload.get('data') if isinstance(payload, dict) else None
    if not isinstance(rows, list) or len(rows) > 2048:
        raise LocalProviderError('invalid_metadata')
    matches = [
        r for r in rows
        if isinstance(r, dict) and (
            r.get('id') == model
            or (isinstance(r.get('aliases'), list) and model in r['aliases'])
        )
    ]
    if len(matches) != 1:
        raise LocalProviderError('model_unverified')
    return matches[0]


def _has_llamacpp_v1_row(payload, model):
    try:
        row = _match_llamacpp_row(payload, model)
    except LocalProviderError:
        return False
    return (
        row.get('owned_by') == 'llamacpp'
        and isinstance(row.get('meta'), dict)
        and not any(k in row for k in _LMSTUDIO_V0_KEYS)
    )


def llamacpp_metadata(payload, model):
    row = _match_llamacpp_row(payload, model)
    if (remote(row) or row.get('owned_by') != 'llamacpp'
            or any(k in row for k in _LMSTUDIO_V0_KEYS)):
        raise LocalProviderError('model_unverified')
    meta = row.get('meta')
    if not isinstance(meta, dict):
        raise LocalProviderError('model_unverified')
    raw_ctx = meta.get('n_ctx') if 'n_ctx' in meta else meta.get('n_ctx_train')
    if (type(raw_ctx) is not int or not 1 <= raw_ctx <= 10**9
            or type(meta.get('n_params')) is not int or meta['n_params'] <= 0
            or type(meta.get('size')) is not int or meta['size'] <= 0):
        raise LocalProviderError('model_unverified')
    raw_ftype = meta.get('ftype')
    if text(raw_ftype, 64):
        parts = raw_ftype.split()
        quant = parts[0].strip()[:40] if parts else ''
        if not text(quant, 40):
            raise LocalProviderError('model_unverified')
    elif type(raw_ftype) is int and 0 <= raw_ftype <= 1024:
        quant = f'ftype_{raw_ftype}'
    else:
        raise LocalProviderError('model_unverified')
    return {
        'provider': 'lmstudio',
        'model': model,
        'format': 'gguf',
        'architecture': 'llamacpp',
        'quantization': quant,
        'contextTokens': raw_ctx,
    }


def _match_lmstudio_v1_row(payload, model):
    rows = payload.get('models') if isinstance(payload, dict) else None
    if not isinstance(rows, list) or len(rows) > 2048:
        return None, False
    matches = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        instances = row.get('loaded_instances', [])
        alias = isinstance(instances, list) and any(
            isinstance(item, dict) and item.get('id') == model for item in instances
        )
        if row.get('key') == model or row.get('id') == model or alias:
            matches.append(row)
    if len(matches) != 1:
        return None, len(matches) > 1
    return matches[0], False


def _lmstudio_v1_context_length(row):
    raw_ctx = row.get('max_context_length')
    if 'max_context_length' in row:
        if type(raw_ctx) is not int or not 1 <= raw_ctx <= 10**9:
            return None
        return raw_ctx
    instances = row.get('loaded_instances', [])
    if isinstance(instances, list):
        for inst in instances:
            cfg = inst.get('config') if isinstance(inst, dict) else None
            cval = cfg.get('context_length') if isinstance(cfg, dict) else None
            if type(cval) is int and 1 <= cval <= 10**9:
                return cval
    return None


def lmstudio_v1_metadata(payload, model):
    rows = payload.get('models') if isinstance(payload, dict) else None
    if not isinstance(rows, list) or len(rows) > 2048:
        raise LocalProviderError('invalid_metadata')
    row, _ = _match_lmstudio_v1_row(payload, model)
    if row is None:
        raise LocalProviderError('model_unverified')
    if remote(row) or row.get('type') not in ('llm', 'vlm'):
        raise LocalProviderError('model_unverified')
    instances = row.get('loaded_instances', [])
    if isinstance(instances, list) and any(isinstance(inst, dict) and remote(inst) for inst in instances):
        raise LocalProviderError('model_unverified')
    fmt = row.get('compatibility_type') if 'compatibility_type' in row else row.get('format')
    if fmt not in _LMSTUDIO_LOCAL_FORMATS:
        raise LocalProviderError('model_unverified')
    arch = row.get('architecture') if 'architecture' in row else row.get('arch')
    if not text(arch):
        raise LocalProviderError('model_unverified')
    raw_quant = row.get('quantization')
    quant = _extract_quantization(raw_quant)
    if quant is None:
        if raw_quant is None and fmt in ('safetensors', 'onnx'):
            quant = 'unquantized'
        else:
            raise LocalProviderError('model_unverified')
    ctx = _lmstudio_v1_context_length(row)
    if ctx is None:
        raise LocalProviderError('model_unverified')
    return {
        'provider': 'lmstudio',
        'model': model,
        'format': fmt,
        'architecture': arch,
        'quantization': quant,
        'contextTokens': ctx,
    }


def lmstudio_metadata(payload, model):
    rows = payload.get('data') if isinstance(payload, dict) else None
    if not isinstance(rows, list) or len(rows) > 2048:
        raise LocalProviderError('invalid_metadata')
    matches = [r for r in rows if isinstance(r, dict) and r.get('id') == model]
    if len(matches) != 1:
        raise LocalProviderError('model_unverified')
    row = matches[0]
    fmt = row.get('compatibility_type') if 'compatibility_type' in row else row.get('format')
    quant = _extract_quantization(row.get('quantization'))
    if (remote(row) or row.get('type') not in ('llm', 'vlm')
            or fmt not in _LMSTUDIO_LOCAL_FORMATS
            or row.get('state') not in ('loaded', 'not-loaded', 'loading')
            or not text(row.get('arch')) or quant is None
            or type(row.get('max_context_length')) is not int or not 1 <= row['max_context_length'] <= 10**9):
        raise LocalProviderError('model_unverified')
    return {'provider': 'lmstudio', 'model': model, 'format': fmt,
        'architecture': row['arch'], 'quantization': quant, 'contextTokens': row['max_context_length']}


def ollama_metadata(payload, model):
    if not isinstance(payload, dict) or remote(payload):
        raise LocalProviderError('model_unverified')
    details, info = payload.get('details'), payload.get('model_info')
    if (not isinstance(details, dict) or not isinstance(info, dict)
            or details.get('format') not in _OLLAMA_LOCAL_FORMATS
            or not text(details.get('quantization_level'), 40) or not text(info.get('general.architecture'))):
        raise LocalProviderError('model_unverified')
    return {'provider': 'ollama', 'model': model, 'format': details['format'],
        'architecture': info['general.architecture'], 'quantization': details['quantization_level']}


def fingerprint(metadata):
    # Exclude dynamic/runtime contextTokens so benign loaded_context_length refreshes
    # across model reloads do not spuriously invalidate pinned weight identity.
    identity = {k: v for k, v in metadata.items() if k != 'contextTokens'} if isinstance(metadata, dict) else metadata
    return hashlib.sha256(json.dumps(identity, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def lmstudio_reasoning_levels(payload, model, metadata=None):
    """Return deduplicated short lowercase ASCII reasoning options from native v1 capabilities."""
    row, _ = _match_lmstudio_v1_row(payload, model)
    if row is None or remote(row) or row.get('type') not in ('llm', 'vlm'):
        return []
    if isinstance(metadata, dict):
        fmt = row.get('compatibility_type') if 'compatibility_type' in row else row.get('format')
        arch = row.get('architecture') if 'architecture' in row else row.get('arch')
        quant = _extract_quantization(row.get('quantization'))
        if (fmt != metadata.get('format') or arch != metadata.get('architecture')
                or (quant is not None and quant != metadata.get('quantization'))):
            return []
    capabilities = row.get('capabilities')
    if not isinstance(capabilities, dict):
        return []
    reasoning = capabilities.get('reasoning')
    if not isinstance(reasoning, dict):
        return []
    options = reasoning.get('allowed_options')
    if not isinstance(options, list):
        return []
    levels = []
    for option in options:
        if not isinstance(option, str):
            continue
        normalized = option.strip().lower()
        if _REASONING_OPTION_RE.fullmatch(normalized) and normalized not in levels:
            levels.append(normalized)
    return levels


def lmstudio_reasoning_off(payload, model, metadata):
    """Match native v1 reasoning options to the positively verified weights.

    General reasoning support does not imply an off switch. Missing/older v1
    metadata leaves Instant unavailable without blocking ordinary local chat.
    """
    row, _ = _match_lmstudio_v1_row(payload, model)
    if row is None:
        return False
    fmt = row.get('compatibility_type') if 'compatibility_type' in row else row.get('format')
    arch = row.get('architecture') if 'architecture' in row else row.get('arch')
    quant = _extract_quantization(row.get('quantization'))
    capabilities = row.get('capabilities')
    ctx = _lmstudio_v1_context_length(row)
    if (remote(row) or row.get('type') not in ('llm', 'vlm') or quant is None
            or fmt != metadata.get('format')
            or arch != metadata.get('architecture')
            or quant != metadata.get('quantization')
            or ctx is None
            or ctx != metadata.get('contextTokens')
            or not isinstance(capabilities, dict)):
        return False
    reasoning = capabilities.get('reasoning')
    if not isinstance(reasoning, dict):
        return False
    options = reasoning.get('allowed_options')
    return (isinstance(options, list) and len(options) > 0
        and all(isinstance(option, str) and bool(_REASONING_OPTION_RE.fullmatch(option)) for option in options)
        and len(set(options)) == len(options) and ('off' in options or 'none' in options)
        and isinstance(reasoning.get('default'), str) and reasoning['default'] in options)


def lmstudio_reasoning(payload, model, metadata):
    """Return True when native v1 capabilities (or llamacpp fallback) indicate reasoning support."""
    row, _ = _match_lmstudio_v1_row(payload, model)
    if row is not None:
        if remote(row) or row.get('type') not in ('llm', 'vlm'):
            return False
        capabilities = row.get('capabilities')
        if not isinstance(capabilities, dict):
            return False
        reasoning = capabilities.get('reasoning')
        if reasoning is True:
            return True
        if not isinstance(reasoning, dict):
            return False
        levels = lmstudio_reasoning_levels(payload, model, metadata)
        if levels:
            return True
        return bool(reasoning.get('supported') or reasoning.get('enabled'))
    arch = str((metadata or {}).get('architecture') or '').lower()
    if arch == 'llamacpp':
        mdl = str(model or (metadata or {}).get('model') or '').lower()
        if any(k in mdl for k in ('qwen4', 'qwen3', 'qwq', 'deepseek-r1', 'deepseek_r1', 'gpt-oss', 'gpt_oss')):
            return True
    return False


def verify_reasoning_off(provider, endpoint, model, metadata, key=''):
    if (provider != 'lmstudio' or not lmstudio_reasoning_off(
            request_json(origin(endpoint)+'/api/v1/models', key), model, metadata)):
        raise LocalProviderError('reasoning_off_unverified')


def verify(provider, endpoint, model, key='', timeout=8, payload=None):
    base = origin(endpoint)
    if not text(model):
        raise LocalProviderError('invalid_model')
    if provider == 'lmstudio':
        if payload is not None:
            if isinstance(payload, dict) and isinstance(payload.get('models'), list):
                metadata = lmstudio_v1_metadata(payload, model)
            else:
                try:
                    metadata = lmstudio_metadata(payload, model)
                except LocalProviderError:
                    if _has_llamacpp_v1_row(payload, model):
                        metadata = llamacpp_metadata(payload, model)
                    else:
                        raise
        else:
            v1_payload = None
            try:
                v1_payload = request_json(base+'/api/v1/models', key, timeout)
            except LocalProviderError as err:
                if str(err) != 'metadata_unavailable':
                    raise
            if isinstance(v1_payload, dict) and isinstance(v1_payload.get('models'), list):
                matched, ambiguous = _match_lmstudio_v1_row(v1_payload, model)
                if matched is not None or ambiguous:
                    metadata = lmstudio_v1_metadata(v1_payload, model)
                    return {**metadata, 'fingerprint': fingerprint(metadata)}
            try:
                v0_payload = request_json(base+'/api/v0/models', key, timeout)
            except LocalProviderError as err:
                if str(err) != 'metadata_unavailable':
                    raise
                if isinstance(v1_payload, dict) and isinstance(v1_payload.get('models'), list):
                    raise LocalProviderError('model_unverified')
                metadata = llamacpp_metadata(request_json(base+'/v1/models', key, timeout), model)
            else:
                metadata = lmstudio_metadata(v0_payload, model)
    elif provider == 'ollama':
        metadata = ollama_metadata(payload if payload is not None else request_json(base+'/api/show', key, timeout, {'model': model}), model)
    else:
        raise LocalProviderError('provider_unverified')
    return {**metadata, 'fingerprint': fingerprint(metadata)}
