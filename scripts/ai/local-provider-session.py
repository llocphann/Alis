#!/usr/bin/env python3
"""One-shot host HTTP text transport, verifying local weights before a prompt."""
import json
import os
import re
import sys
import urllib.error
import urllib.request
from local_provider import LocalProviderError, client, headers, origin, verify, verify_reasoning_off

MAX_REQUEST_BYTES = 4 * 1024 * 1024
MAX_RESPONSE_BYTES = 16 * 1024 * 1024
MAX_RESPONSE_LINE_BYTES = 4 * 1024 * 1024

_LOCAL_ERROR_MESSAGES = {
    "request_too_large": "Request exceeded the 4 MiB local transport payload limit.",
    "response_too_large": "Local provider response exceeded the 16 MiB transport limit.",
    "metadata_changed": "Local model metadata changed since discovery. Refresh models in AI settings and retry.",
    "model_unverified": "Local model could not be verified on loopback (unloaded, missing, or remote relay).",
    "loopback_required": "Local provider endpoint must be a valid loopback address without credentials or query strings.",
    "redirect_blocked": "Local provider attempted an HTTP redirect, which is blocked.",
    "metadata_unavailable": "Local provider metadata endpoint is unavailable.",
    "metadata_too_large": "Local provider metadata exceeded size limits.",
    "invalid_metadata": "Local provider returned malformed model metadata.",
    "request_identity_mismatch": "Local request model identity did not match verified model.",
    "reasoning_off_unverified": "Local provider did not verify reasoning-off capability for this model.",
    "provider_unverified": "Unsupported local provider.",
    "invalid_model": "Invalid local model identifier.",
    "invalid_credential": "Invalid local provider credential header.",
    "invalid_timeout": "Invalid local provider timeout.",
}

_OPTIONAL_PARAMS = (
    "temperature",
    "reasoning_effort",
    "chat_template_kwargs",
    "thinkingConfig",
    "output_config",
    "reasoning",
    "thinking",
)


def _classify_http_error(code: int, raw_bytes: bytes) -> str:
    """Map known local provider failures to safe diagnostics without echoing arbitrary prose."""
    try:
        text = raw_bytes.decode("utf-8", errors="replace")
    except Exception:
        text = ""
    if re.search(r"insufficient system resources|model loading guardrails|overload your system", text, re.I):
        mem_match = re.search(r"requires approximately\s+(\d+(?:\.\d+)?\s*[GMK]i?B)", text, re.I)
        if mem_match:
            return (
                f"LM Studio blocked model load (HTTP {code}): needs ~{mem_match.group(1)} "
                f"memory (guardrail). Choose a smaller model/quant or lower context."
            )
        return (
            f"LM Studio blocked model load (HTTP {code}): insufficient system memory (guardrail). "
            f"Choose a smaller model/quant or lower context."
        )
    if re.search(r"context length|n_ctx|too many tokens|maximum context", text, re.I):
        return f"Prompt exceeded local model context limit (HTTP {code}). Start a new chat or raise context length in LM Studio."
    if re.search(
        r"no models? loaded|failed to load model|model.*not found|\b(?:unknown|invalid|unrecognized|missing)\s+model\b",
        text,
        re.I,
    ):
        return f"Local provider could not load the selected model (HTTP {code}). Load a compatible model in LM Studio or pick another in AI settings."
    scrubbed = re.sub(r"\bmodel\s+['\"][^'\"]+['\"]", "model", text, flags=re.I)
    if code in (400, 422) and re.search(
        r"unsupported|unknown|unrecognized|invalid|not\s+support(?:ed)?|not\s+(?:allowed|permitted|recognized|enabled|valid)|extra\s+inputs|cannot\s+find|unexpected|rejected|disallowed|forbidden|disabled|may\s+not|must\s+not|may\s+only|only\s+(?:be\s+)?set",
        scrubbed,
        re.I,
    ):
        for param in _OPTIONAL_PARAMS:
            if re.search(rf"\b{re.escape(param)}\b", scrubbed, re.I):
                return f"Local provider rejected optional parameter '{param}' (HTTP {code})."
    return "Local provider rejected this request."


def main(argv=None):
    try:
        use_envelope = '--stdin-envelope' in (sys.argv[1:] if argv is None else argv)
        if use_envelope:
            raw = sys.stdin.buffer.readline(MAX_REQUEST_BYTES + 16384 + 1)
            if len(raw) > MAX_REQUEST_BYTES + 16384:
                raise LocalProviderError('request_too_large')
            envelope = json.loads(raw)
            if not isinstance(envelope, dict) or not isinstance(envelope.get('payload'), dict):
                raise LocalProviderError('request_identity_mismatch')
            env_map = envelope.get('env') if isinstance(envelope.get('env'), dict) else {}
            body = envelope['payload']
            if len(json.dumps(body).encode('utf-8')) > MAX_REQUEST_BYTES:
                raise LocalProviderError('request_too_large')
            endpoint = str(env_map.get('AI_ENDPOINT') or '')
            model = str(env_map.get('AI_LOCAL_MODEL') or '')
            provider = str(env_map.get('AI_LOCAL_PROVIDER') or '')
            expected = str(env_map.get('AI_LOCAL_FINGERPRINT') or '')
            key = str(env_map.get('AI_LOCAL_KEY') or '')
        else:
            raw = sys.stdin.buffer.readline(MAX_REQUEST_BYTES + 1)
            if len(raw) > MAX_REQUEST_BYTES:
                raise LocalProviderError('request_too_large')
            body = json.loads(raw)
            endpoint = os.environ.get('AI_ENDPOINT', '')
            model = os.environ.get('AI_LOCAL_MODEL', '')
            provider = os.environ.get('AI_LOCAL_PROVIDER', '')
            expected = os.environ.get('AI_LOCAL_FINGERPRINT', '')
            key = os.environ.get('AI_LOCAL_KEY', '')
        origin(endpoint)
        if not isinstance(body, dict) or body.get('model') != model or body.get('stream') is not True:
            raise LocalProviderError('request_identity_mismatch')
        metadata = verify(provider, endpoint, model, key)
        if expected and (not re.fullmatch('[0-9a-f]{64}', expected) or expected != metadata['fingerprint']):
            raise LocalProviderError('metadata_changed')
        if isinstance(body.get('reasoning'), dict) and body['reasoning'].get('effort') == 'none':
            verify_reasoning_off(provider, endpoint, model, metadata, key)
        # The prompt is held in this process until the fresh metadata check.
        request = urllib.request.Request(endpoint, data=json.dumps(body).encode(), headers=headers(key))
        with client().open(request, timeout=120) as response:
            count = 0
            while True:
                line = response.readline(MAX_RESPONSE_LINE_BYTES + 2)
                if not line:
                    break
                count += len(line)
                if len(line) > MAX_RESPONSE_LINE_BYTES or count > MAX_RESPONSE_BYTES:
                    raise LocalProviderError('response_too_large')
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
            print('\n__ALIS_HTTP_STATUS__:' + str(response.status), flush=True)
        return 0
    except urllib.error.HTTPError as error:
        # Preserve status handling via allowlisted diagnostics without echoing arbitrary provider prose.
        raw_err = b''
        try:
            raw_err = error.read(16384)
        except Exception:
            raw_err = b''
        print(json.dumps({'error': {'message': _classify_http_error(error.code, raw_err)}}))
        print('__ALIS_HTTP_STATUS__:' + str(error.code), flush=True)
        return 1
    except LocalProviderError as error:
        code = str(error)
        message = _LOCAL_ERROR_MESSAGES.get(code, 'Local inference could not be verified or completed.')
        print(json.dumps({'error': {'message': message}}))
        print('__ALIS_HTTP_STATUS__:502', flush=True)
        return 1
    except (urllib.error.URLError, OSError, ValueError, TypeError):
        # No provider prose, URL, model text or credentials enter diagnostics.
        print(json.dumps({'error': {'message': 'Local inference could not be verified or completed.'}}))
        print('__ALIS_HTTP_STATUS__:502', flush=True)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
