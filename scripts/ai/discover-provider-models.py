#!/usr/bin/env python3
"""Discover and normalize AI models without exposing provider secrets in argv."""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from typing import Any
from local_provider import (
    LocalProviderError,
    _extract_quantization,
    _match_lmstudio_v1_row,
    lmstudio_reasoning,
    lmstudio_reasoning_levels,
    lmstudio_reasoning_off,
    origin as local_origin,
    remote,
    request_json as local_json,
    verify as verify_local,
)

UNKNOWN = "unknown"
SUPPORTED = "supported"
UNSUPPORTED = "unsupported"


def _request_json(url: str, headers: dict[str, str], timeout: float) -> Any:
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read().decode("utf-8"))


def _capabilities(**overrides: Any) -> dict[str, Any]:
    result: dict[str, Any] = {
        "chat": SUPPORTED,
        "vision": UNKNOWN,
        "audioInput": UNKNOWN,
        "toolCalling": UNKNOWN,
        "webSearch": UNKNOWN,
        "structuredOutput": UNKNOWN,
        "reasoning": UNKNOWN,
        "reasoningOff": UNKNOWN,
        "reasoningLevels": [],
        "temperature": UNKNOWN,
        "temperatureMin": 0.0,
        "temperatureMax": 2.0,
    }
    result.update(overrides)
    return result


def _modalities(raw: Any) -> list[str]:
    if not isinstance(raw, list):
        return []
    normalized: list[str] = []
    for item in raw:
        value = str(item).strip().lower()
        aliases = {
            "image_url": "image",
            "images": "image",
            "audio_url": "audio",
        }
        value = aliases.get(value, value)
        if value and value not in normalized:
            normalized.append(value)
    return normalized


def _base_model(
    provider_id: str,
    remote_id: str,
    display_name: str,
    description: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> dict[str, Any]:
    return {
        "providerId": provider_id,
        "remoteId": remote_id,
        "displayName": display_name or remote_id,
        "description": description or "",
        "endpoint": chat_endpoint,
        "apiFormat": api_format,
        "authScheme": "strategy",
        "requiresKey": requires_key,
        "keyId": key_id,
        "local": local,
        "free": local,
        "inputModalities": ["text"],
        "outputModalities": ["text"],
        "capabilities": _capabilities(),
        "contextTokens": 0,
        "maxOutputTokens": 0,
        "pricing": {},
        "expiresAt": "",
        "status": "available",
        "source": "live",
    }


def _normalize_openrouter(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    rows = payload.get("data", []) if isinstance(payload, dict) else []
    models: list[dict[str, Any]] = []
    for row in rows:
        remote_id = str(row.get("id", "")).strip()
        if not remote_id:
            continue
        item = _base_model(
            provider_id,
            remote_id,
            str(row.get("name") or remote_id),
            str(row.get("description") or ""),
            chat_endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        architecture = row.get("architecture") or {}
        input_modalities = _modalities(
            architecture.get("input_modalities") or architecture.get("modality", "").split("->")[0:1]
        )
        output_modalities = _modalities(architecture.get("output_modalities"))
        if input_modalities:
            item["inputModalities"] = input_modalities
        if output_modalities:
            item["outputModalities"] = output_modalities
        supported_parameters = {
            str(value).lower() for value in (row.get("supported_parameters") or [])
        }
        input_set = set(item["inputModalities"])
        if "temperature" in supported_parameters:
            temp_cap = SUPPORTED
        elif supported_parameters:
            temp_cap = UNSUPPORTED
        else:
            temp_cap = UNKNOWN
        if {"reasoning", "include_reasoning"} & supported_parameters:
            reasoning_cap = SUPPORTED
        elif supported_parameters:
            reasoning_cap = UNSUPPORTED
        else:
            reasoning_cap = UNKNOWN
        capabilities = _capabilities(
            vision=SUPPORTED if "image" in input_set else UNSUPPORTED,
            audioInput=SUPPORTED if "audio" in input_set else UNSUPPORTED,
            toolCalling=SUPPORTED
            if {"tools", "tool_choice"} & supported_parameters
            else UNKNOWN,
            webSearch=SUPPORTED
            if {"web_search", "web_search_options"} & supported_parameters
            else UNKNOWN,
            structuredOutput=SUPPORTED
            if {"response_format", "structured_outputs"} & supported_parameters
            else UNKNOWN,
            reasoning=reasoning_cap,
            temperature=temp_cap,
            temperatureMin=0.0,
            temperatureMax=2.0,
        )
        item["capabilities"] = capabilities
        item["contextTokens"] = int(row.get("context_length") or 0)
        top_provider = row.get("top_provider") or {}
        item["maxOutputTokens"] = int(top_provider.get("max_completion_tokens") or 0)
        pricing = row.get("pricing") or {}
        item["pricing"] = pricing
        item["free"] = (
            str(pricing.get("prompt", "")).strip() == "0"
            and str(pricing.get("completion", "")).strip() == "0"
        )
        item["expiresAt"] = str(row.get("expiration_date") or "")
        models.append(item)
    return models


def _apply_ollama_show_capabilities(item: dict[str, Any], show_payload: Any) -> None:
    if not isinstance(show_payload, dict):
        return
    raw_caps = show_payload.get("capabilities")
    if not isinstance(raw_caps, list):
        return
    cap_set = {str(value).strip().lower() for value in raw_caps if isinstance(value, str) and value.strip()}
    has_thinking = "thinking" in cap_set
    item["capabilities"]["vision"] = SUPPORTED if "vision" in cap_set else UNSUPPORTED
    item["capabilities"]["toolCalling"] = SUPPORTED if "tools" in cap_set else UNSUPPORTED
    item["capabilities"]["reasoning"] = SUPPORTED if has_thinking else UNSUPPORTED
    item["capabilities"]["reasoningOff"] = SUPPORTED if has_thinking else UNSUPPORTED
    item["capabilities"]["reasoningLevels"] = ["off", "on"] if has_thinking else []
    if "vision" in cap_set and "image" not in item["inputModalities"]:
        item["inputModalities"] = [*item["inputModalities"], "image"]


def _normalize_ollama(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    rows = payload.get("models", []) if isinstance(payload, dict) else []
    models: list[dict[str, Any]] = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        remote_id = str(row.get("model") or row.get("name") or "").strip()
        if not remote_id:
            continue
        details = row.get("details") or {}
        parameter_size = str(details.get("parameter_size") or "")
        quantization = str(details.get("quantization_level") or "")
        description_parts = [value for value in (parameter_size, quantization) if value]
        item = _base_model(
            provider_id,
            remote_id,
            remote_id,
            " · ".join(description_parts),
            chat_endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        item["capabilities"] = _capabilities(
            temperature=SUPPORTED,
            temperatureMin=0.0,
            temperatureMax=2.0,
        )
        _apply_ollama_show_capabilities(item, row)
        item["free"] = True
        item["sizeBytes"] = int(row.get("size") or 0)
        item["parameterSize"] = parameter_size
        item["quantization"] = quantization
        models.append(item)
    return models


def _normalize_gemini(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    rows = payload.get("models", []) if isinstance(payload, dict) else []
    models: list[dict[str, Any]] = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        full_name = str(row.get("name") or "")
        remote_id = full_name.removeprefix("models/").strip()
        methods = {str(value) for value in (row.get("supportedGenerationMethods") or [])}
        if not remote_id or not ({"generateContent", "streamGenerateContent"} & methods):
            continue
        endpoint = chat_endpoint.replace("{model}", remote_id)
        item = _base_model(
            provider_id,
            remote_id,
            str(row.get("displayName") or remote_id),
            str(row.get("description") or ""),
            endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        item["contextTokens"] = int(row.get("inputTokenLimit") or 0)
        item["maxOutputTokens"] = int(row.get("outputTokenLimit") or 0)

        thinking_raw = row.get("thinking")
        if thinking_raw is True:
            reasoning_cap = SUPPORTED
        elif thinking_raw is False:
            reasoning_cap = UNSUPPORTED
        else:
            reasoning_cap = UNKNOWN

        raw_max_temp = row.get("maxTemperature")
        if (
            isinstance(raw_max_temp, (int, float))
            and not isinstance(raw_max_temp, bool)
            and math.isfinite(float(raw_max_temp))
        ):
            temp_max = max(0.0, float(raw_max_temp))
            temp_cap = SUPPORTED if temp_max > 0 else UNSUPPORTED
        else:
            temp_max = 2.0
            temp_cap = SUPPORTED

        item["capabilities"] = _capabilities(
            toolCalling=SUPPORTED,
            webSearch=SUPPORTED,
            structuredOutput=SUPPORTED,
            reasoning=reasoning_cap,
            temperature=temp_cap,
            temperatureMin=0.0,
            temperatureMax=temp_max,
        )
        models.append(item)
    return models


def _normalize_anthropic(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    if isinstance(payload, dict):
        rows = payload.get("data") or payload.get("models") or []
    elif isinstance(payload, list):
        rows = payload
    else:
        rows = []
    models: list[dict[str, Any]] = []
    for row in rows:
        if isinstance(row, str):
            remote_id = row.strip()
            display_name = remote_id
            description = ""
            row_dict: dict[str, Any] = {}
        elif isinstance(row, dict):
            remote_id = str(row.get("id") or row.get("name") or row.get("model") or "").strip()
            display_name = str(row.get("display_name") or row.get("name") or remote_id)
            description = str(row.get("description") or "")
            row_dict = row
        else:
            continue
        if not remote_id:
            continue
        item = _base_model(
            provider_id,
            remote_id,
            display_name,
            description,
            chat_endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        item["contextTokens"] = int(
            row_dict.get("context_length") or row_dict.get("max_context_length") or 0
        )
        item["maxOutputTokens"] = int(row_dict.get("max_tokens") or 0)

        caps = row_dict.get("capabilities")
        reasoning_cap = UNKNOWN
        vision_cap = SUPPORTED
        tool_cap = SUPPORTED
        structured_cap = UNKNOWN
        if isinstance(caps, dict):
            if isinstance(caps.get("vision"), bool):
                vision_cap = SUPPORTED if caps["vision"] else UNSUPPORTED
            if any(k in caps for k in ("function_calling", "tools", "trained_for_tool_use")):
                tool_cap = (
                    SUPPORTED
                    if (caps.get("function_calling") or caps.get("tools") or caps.get("trained_for_tool_use"))
                    else UNSUPPORTED
                )
            if any(k in caps for k in ("json_schema", "structured_outputs")):
                structured_cap = (
                    SUPPORTED
                    if (caps.get("json_schema") or caps.get("structured_outputs"))
                    else UNSUPPORTED
                )
            r_raw = caps.get("thinking") if "thinking" in caps else caps.get("reasoning")
            if isinstance(r_raw, bool):
                reasoning_cap = SUPPORTED if r_raw else UNSUPPORTED
            elif isinstance(r_raw, dict):
                reasoning_cap = SUPPORTED if (r_raw.get("supported") or r_raw.get("enabled") or r_raw.get("allowed_options")) else UNSUPPORTED
        if reasoning_cap == UNKNOWN:
            match = re.search(r"claude-(?:(?:opus|sonnet|haiku)-)?(\d+)(?:[.-](\d+))?", remote_id.lower())
            if match:
                major = int(match.group(1))
                minor = int(match.group(2) or 0)
                if major > 3 or (major == 3 and minor >= 7):
                    reasoning_cap = SUPPORTED
                elif major == 3:
                    reasoning_cap = UNSUPPORTED

        item["capabilities"] = _capabilities(
            vision=vision_cap,
            toolCalling=tool_cap,
            structuredOutput=structured_cap,
            reasoning=reasoning_cap,
            temperature=SUPPORTED,
            temperatureMin=0.0,
            temperatureMax=1.0,
        )
        models.append(item)
    return models


def _friendly_model_name(remote_id: str) -> str:
    words = remote_id.replace("/", " ").replace("-", " ").split()
    acronyms = {"gpt", "glm", "kimi", "qwen", "mimo", "hy", "ai"}
    return " ".join(word.upper() if word.lower() in acronyms else word.capitalize() for word in words)


def _normalize_opencode(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    rows = payload.get("data", []) if isinstance(payload, dict) else []
    is_go = provider_id == "opencode-go"
    base = "https://opencode.ai/zen/go/v1" if is_go else "https://opencode.ai/zen/v1"
    models: list[dict[str, Any]] = []

    for row in rows:
        remote_id = str(row.get("id") if isinstance(row, dict) else row or "").strip()
        if not remote_id:
            continue
        lowered = remote_id.lower()

        if is_go:
            if lowered.startswith(("minimax-", "qwen")):
                endpoint = f"{base}/messages"
                resolved_format = "anthropic"
            else:
                endpoint = f"{base}/chat/completions"
                resolved_format = "openai"
        else:
            if lowered.startswith("gpt-"):
                endpoint = f"{base}/responses"
                resolved_format = "openai-response"
            elif lowered.startswith(("claude-", "qwen")):
                endpoint = f"{base}/messages"
                resolved_format = "anthropic"
            elif lowered.startswith("gemini-"):
                endpoint = f"{base}/models/{remote_id}:streamGenerateContent"
                resolved_format = "gemini"
            else:
                endpoint = f"{base}/chat/completions"
                resolved_format = "openai"

        item = _base_model(
            provider_id,
            remote_id,
            _friendly_model_name(remote_id),
            "",
            endpoint,
            resolved_format,
            requires_key,
            key_id,
            local,
        )
        if resolved_format == "anthropic":
            item["authScheme"] = "anthropic"
        elif resolved_format == "gemini":
            item["authScheme"] = "gemini-header"
        else:
            item["authScheme"] = "bearer"
        item["free"] = (not is_go) and lowered.endswith("-free")
        item["capabilities"] = _capabilities(
            toolCalling=SUPPORTED,
            reasoning=SUPPORTED if any(token in lowered for token in ("gpt-5", "claude-", "deepseek", "glm-5", "kimi-")) else UNKNOWN,
            structuredOutput=SUPPORTED if resolved_format in ("openai", "openai-response") else UNKNOWN,
            temperature=SUPPORTED,
            temperatureMin=0.0,
            temperatureMax=1.0 if resolved_format == "anthropic" else 2.0,
        )
        models.append(item)
    return models


def _normalize_generic(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    if isinstance(payload, dict):
        rows = payload.get("data") or payload.get("models") or []
    elif isinstance(payload, list):
        rows = payload
    else:
        rows = []
    models: list[dict[str, Any]] = []
    for row in rows:
        if isinstance(row, str):
            remote_id = row
            display_name = row
            description = ""
        elif isinstance(row, dict):
            remote_id = str(row.get("id") or row.get("name") or row.get("model") or "")
            display_name = str(row.get("display_name") or row.get("name") or remote_id)
            description = str(row.get("description") or "")
        else:
            continue
        remote_id = remote_id.strip()
        if not remote_id:
            continue
        item = _base_model(
            provider_id,
            remote_id,
            display_name,
            description,
            chat_endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        if isinstance(row, dict):
            item["contextTokens"] = int(
                row.get("context_length") or row.get("max_context_length") or 0
            )
            capabilities = row.get("capabilities") or {}
            supported_parameters = {
                str(v).lower() for v in (row.get("supported_parameters") or [])
            } if isinstance(row.get("supported_parameters"), list) else set()
            temp_cap = SUPPORTED
            if isinstance(capabilities, dict):
                raw_temp_cap = capabilities.get("temperature")
                if raw_temp_cap is False or raw_temp_cap == UNSUPPORTED or (
                    isinstance(raw_temp_cap, dict) and raw_temp_cap.get("supported") is False
                ):
                    temp_cap = UNSUPPORTED
            if temp_cap == SUPPORTED and supported_parameters and "temperature" not in supported_parameters:
                temp_cap = UNSUPPORTED

            vision_cap = UNKNOWN
            tool_cap = UNKNOWN
            structured_cap = UNKNOWN
            reasoning_cap = UNKNOWN
            if isinstance(capabilities, dict):
                if isinstance(capabilities.get("vision"), bool):
                    vision_cap = SUPPORTED if capabilities["vision"] else UNSUPPORTED
                if capabilities.get("function_calling") or capabilities.get("tools") or capabilities.get("trained_for_tool_use"):
                    tool_cap = SUPPORTED
                if capabilities.get("json_schema") or capabilities.get("structured_outputs"):
                    structured_cap = SUPPORTED
                raw_reasoning = capabilities.get("reasoning")
                if isinstance(raw_reasoning, bool):
                    reasoning_cap = SUPPORTED if raw_reasoning else UNSUPPORTED
                elif isinstance(raw_reasoning, dict):
                    if raw_reasoning.get("supported") or raw_reasoning.get("enabled") or raw_reasoning.get("allowed_options"):
                        reasoning_cap = SUPPORTED
            if reasoning_cap == UNKNOWN and ({"reasoning", "include_reasoning", "reasoning_effort"} & supported_parameters):
                reasoning_cap = SUPPORTED
            if reasoning_cap == UNKNOWN and not local and provider_id == "openai":
                if re.match(r"^(?:o[134](?:$|-)|gpt-5(?!-chat))", remote_id.lower()):
                    reasoning_cap = SUPPORTED

            item["capabilities"] = _capabilities(
                vision=vision_cap,
                toolCalling=tool_cap,
                structuredOutput=structured_cap,
                reasoning=reasoning_cap,
                temperature=temp_cap,
                temperatureMin=0.0,
                temperatureMax=1.0 if api_format == "anthropic" else 2.0,
            )
        else:
            item["capabilities"] = _capabilities(
                temperature=SUPPORTED,
                temperatureMin=0.0,
                temperatureMax=1.0 if api_format == "anthropic" else 2.0,
            )
        models.append(item)
    return models


def _normalize_lmstudio_v1(
    payload: Any,
    provider_id: str,
    chat_endpoint: str,
    api_format: str,
    requires_key: bool,
    key_id: str,
    local: bool,
) -> list[dict[str, Any]]:
    rows = payload.get("models", []) if isinstance(payload, dict) else []
    models: list[dict[str, Any]] = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        if row.get("type") in ("embeddings", "embedding"):
            continue
        instances = row.get("loaded_instances")
        loaded_id = ""
        if isinstance(instances, list):
            for inst in instances:
                if isinstance(inst, dict) and isinstance(inst.get("id"), str) and inst["id"].strip():
                    loaded_id = inst["id"].strip()
                    break
        remote_id = loaded_id or str(row.get("key") or row.get("id") or "").strip()
        if not remote_id or remote_id.startswith("text-embedding-"):
            continue
        display_name = str(row.get("display_name") or row.get("key") or remote_id)
        description = str(row.get("description") or "")
        item = _base_model(
            provider_id,
            remote_id,
            display_name,
            description,
            chat_endpoint,
            api_format,
            requires_key,
            key_id,
            local,
        )
        item["state"] = "loaded" if (isinstance(instances, list) and len(instances) > 0) else "not-loaded"
        item["contextTokens"] = int(row.get("max_context_length") or 0)
        quant = _extract_quantization(row.get("quantization"))
        if quant:
            item["quantization"] = quant
        item["capabilities"] = _capabilities(
            temperature=SUPPORTED,
            temperatureMin=0.0,
            temperatureMax=2.0,
        )
        models.append(item)
    return models


def _headers(kind: str, key: str) -> dict[str, str]:
    headers = {"Accept": "application/json", "User-Agent": "Alis/AI-Catalog"}
    if not key:
        return headers
    if kind == "anthropic":
        headers["x-api-key"] = key
        headers["anthropic-version"] = "2023-06-01"
    elif kind == "gemini":
        headers["x-goog-api-key"] = key
    else:
        headers["Authorization"] = f"Bearer {key}"
    return headers


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--provider-id", required=True)
    parser.add_argument("--kind", required=True)
    parser.add_argument("--models-url", required=True)
    parser.add_argument("--chat-endpoint", required=True)
    parser.add_argument("--api-format", default="openai")
    parser.add_argument("--key-id", default="")
    parser.add_argument("--requires-key", action="store_true")
    parser.add_argument("--public-catalog", action="store_true")
    parser.add_argument("--auth-scheme", default="strategy")
    parser.add_argument("--local", action="store_true")
    parser.add_argument("--timeout", type=float, default=8.0)
    parser.add_argument("--api-key-stdin", action="store_true", default=False)
    args = parser.parse_args()

    key = os.environ.get("ALIS_AI_PROVIDER_KEY", "")
    if not key and args.api_key_stdin:
        key = sys.stdin.readline().strip()
    result: dict[str, Any] = {
        "providerId": args.provider_id,
        "ok": False,
        "models": [],
        "error": "",
        "fetchedAt": int(time.time()),
    }

    if args.requires_key and not key and not args.public_catalog:
        result["error"] = "missing-key"
        print(json.dumps(result, separators=(",", ":")))
        return 0

    url = args.models_url
    if args.kind == "gemini" and key and "key=" not in url:
        delimiter = "&" if "?" in url else "?"
        url = f"{url}{delimiter}key={urllib.parse.quote(key)}"

    try:
        v1_native_payload = None
        v0_metadata = None
        v0_available = False
        v1_openai_payload = None
        lmstudio_source = ""
        models: list[dict[str, Any]] = []

        if args.local and args.provider_id == "lmstudio":
            local_origin(args.models_url)
            base_origin = local_origin(args.chat_endpoint)
            # 1. Probe /api/v1/models FIRST (modern LM Studio native catalog)
            try:
                candidate_v1 = local_json(base_origin + "/api/v1/models", key, min(args.timeout, 4))
                if isinstance(candidate_v1, dict) and isinstance(candidate_v1.get("models"), list):
                    v1_native_payload = candidate_v1
                    lmstudio_source = "v1_native"
            except LocalProviderError as err:
                if str(err) != "metadata_unavailable":
                    raise

            if v1_native_payload is not None:
                models = _normalize_lmstudio_v1(
                    v1_native_payload,
                    args.provider_id,
                    args.chat_endpoint,
                    args.api_format,
                    args.requires_key,
                    args.key_id,
                    args.local,
                )
            else:
                # 2. Fall back to /api/v0/models (and /v1/models if v0 unavailable)
                try:
                    v0_metadata = local_json(base_origin + "/api/v0/models", key, args.timeout)
                    v0_available = True
                    lmstudio_source = "v0"
                except LocalProviderError as err:
                    if str(err) != "metadata_unavailable":
                        raise

                try:
                    v1_openai_payload = local_json(url, key, args.timeout)
                except LocalProviderError as err:
                    if str(err) != "metadata_unavailable" or not v0_available:
                        raise
                    v1_openai_payload = {}

                if v0_available and isinstance(v0_metadata, dict):
                    models = _normalize_generic(
                        v0_metadata,
                        args.provider_id,
                        args.chat_endpoint,
                        args.api_format,
                        args.requires_key,
                        args.key_id,
                        args.local,
                    )
                    existing_ids = {str(m.get("remoteId") or "") for m in models}
                    for extra in _normalize_generic(
                        v1_openai_payload,
                        args.provider_id,
                        args.chat_endpoint,
                        args.api_format,
                        args.requires_key,
                        args.key_id,
                        args.local,
                    ):
                        rid = str(extra.get("remoteId") or "")
                        if rid and rid not in existing_ids:
                            models.append(extra)
                            existing_ids.add(rid)
                else:
                    lmstudio_source = "llamacpp"
                    models = _normalize_generic(
                        v1_openai_payload,
                        args.provider_id,
                        args.chat_endpoint,
                        args.api_format,
                        args.requires_key,
                        args.key_id,
                        args.local,
                    )
        else:
            payload = (
                local_json(url, key, args.timeout)
                if args.local
                else _request_json(url, _headers(args.kind, key), args.timeout)
            )
            normalizer = {
                "openrouter": _normalize_openrouter,
                "ollama": _normalize_ollama,
                "gemini": _normalize_gemini,
                "anthropic": _normalize_anthropic,
                "opencode-zen": _normalize_opencode,
                "opencode-go": _normalize_opencode,
            }.get(args.kind, _normalize_generic)
            models = normalizer(
                payload,
                args.provider_id,
                args.chat_endpoint,
                args.api_format,
                args.requires_key,
                args.key_id,
                args.local,
            )

        verification_deadline = time.monotonic() + min(args.timeout, 8)
        v0_types: dict[str, str] = {}
        v0_states: dict[str, str] = {}
        v1_modalities: dict[str, list[str]] = {}
        if args.local and args.provider_id == "lmstudio":
            if v0_available and isinstance(v0_metadata, dict):
                for r in v0_metadata.get("data") or []:
                    if isinstance(r, dict) and isinstance(r.get("id"), str):
                        v0_types[r["id"]] = str(r.get("type") or "")
                        v0_states[r["id"]] = str(r.get("state") or "").strip().lower()
            elif lmstudio_source == "llamacpp" and isinstance(v1_openai_payload, dict):
                for r in v1_openai_payload.get("data") or []:
                    if not isinstance(r, dict):
                        continue
                    arch_info = r.get("architecture")
                    mods = _modalities(arch_info.get("input_modalities")) if isinstance(arch_info, dict) else []
                    if not mods:
                        continue
                    if isinstance(r.get("id"), str) and r["id"]:
                        v1_modalities[r["id"]] = mods
                    for alias in r.get("aliases") or []:
                        if isinstance(alias, str) and alias:
                            v1_modalities[alias] = mods

        filtered_models = []
        for index, model in enumerate(models):
            if args.local and args.provider_id == "lmstudio":
                rid = str(model.get("remoteId") or "")
                if v0_types.get(rid) in ("embeddings", "embedding") or rid.startswith("text-embedding-"):
                    continue
                if rid in v0_states:
                    model["state"] = v0_states[rid]
            if args.local:
                model.update(local=False, free=False, localVerified=False, localFingerprint="")
                try:
                    if index >= 128 or time.monotonic() >= verification_deadline:
                        raise LocalProviderError("verification_budget")
                    rem_timeout = max(.1, min(2.0, verification_deadline - time.monotonic()))
                    if args.provider_id == "ollama":
                        show_payload = local_json(
                            local_origin(args.chat_endpoint) + "/api/show",
                            key,
                            timeout=rem_timeout,
                            payload={"model": model["remoteId"]},
                        )
                        verified = verify_local(
                            args.provider_id,
                            args.chat_endpoint,
                            model["remoteId"],
                            key,
                            timeout=rem_timeout,
                            payload=show_payload,
                        )
                    elif args.provider_id == "lmstudio":
                        verify_payload = (
                            v1_native_payload
                            if lmstudio_source == "v1_native"
                            else (v0_metadata if lmstudio_source == "v0" else v1_openai_payload)
                        )
                        verified = verify_local(
                            args.provider_id,
                            args.chat_endpoint,
                            model["remoteId"],
                            key,
                            timeout=rem_timeout,
                            payload=verify_payload,
                        )
                    else:
                        verified = verify_local(
                            args.provider_id,
                            args.chat_endpoint,
                            model["remoteId"],
                            key,
                            timeout=rem_timeout,
                        )

                    model.update(
                        local=True,
                        free=True,
                        localVerified=True,
                        localFingerprint=verified["fingerprint"],
                    )
                    model["quantization"] = verified["quantization"]
                    if verified.get("contextTokens"):
                        model["contextTokens"] = int(verified["contextTokens"])

                    if args.provider_id == "ollama":
                        _apply_ollama_show_capabilities(model, show_payload)
                        if isinstance(show_payload, dict) and not model.get("contextTokens"):
                            info = show_payload.get("model_info") or {}
                            arch = verified.get("architecture") or ""
                            ctx = info.get(f"{arch}.context_length") if isinstance(info, dict) and arch else None
                            if type(ctx) is int and ctx > 0:
                                model["contextTokens"] = ctx
                    elif args.provider_id == "lmstudio":
                        model["capabilities"]["temperature"] = SUPPORTED
                        model["capabilities"]["temperatureMin"] = 0.0
                        model["capabilities"]["temperatureMax"] = 2.0
                        if lmstudio_source == "llamacpp" and verified.get("architecture") == "llamacpp":
                            model["state"] = "loaded"
                            mods = v1_modalities.get(model["remoteId"])
                            if mods:
                                model["inputModalities"] = mods
                                model["capabilities"]["vision"] = SUPPORTED if "image" in mods else UNSUPPORTED
                            if lmstudio_reasoning(v1_native_payload, model["remoteId"], verified):
                                model["capabilities"]["reasoning"] = SUPPORTED
                        elif lmstudio_source == "v1_native" and isinstance(v1_native_payload, dict):
                            v1_row, _ = _match_lmstudio_v1_row(v1_native_payload, model["remoteId"])
                            if isinstance(v1_row, dict) and not remote(v1_row):
                                caps = v1_row.get("capabilities")
                                if isinstance(caps, dict):
                                    if isinstance(caps.get("vision"), bool):
                                        model["capabilities"]["vision"] = SUPPORTED if caps["vision"] else UNSUPPORTED
                                        if caps["vision"] and "image" not in model["inputModalities"]:
                                            model["inputModalities"] = [*model["inputModalities"], "image"]
                                    if isinstance(caps.get("trained_for_tool_use"), bool):
                                        model["capabilities"]["toolCalling"] = (
                                            SUPPORTED if caps["trained_for_tool_use"] else UNSUPPORTED
                                        )
                                levels = lmstudio_reasoning_levels(v1_native_payload, model["remoteId"], verified)
                                model["capabilities"]["reasoningLevels"] = levels
                                if levels or lmstudio_reasoning(v1_native_payload, model["remoteId"], verified):
                                    model["capabilities"]["reasoning"] = SUPPORTED
                                elif isinstance(caps, dict) and "reasoning" in caps:
                                    model["capabilities"]["reasoning"] = UNSUPPORTED
                                if "off" in levels or "none" in levels or lmstudio_reasoning_off(
                                    v1_native_payload, model["remoteId"], verified
                                ):
                                    model["capabilities"]["reasoningOff"] = SUPPORTED
                                elif levels:
                                    model["capabilities"]["reasoningOff"] = UNSUPPORTED
                except LocalProviderError:
                    pass
            if model.get("authScheme") in (None, "", "strategy"):
                model["authScheme"] = args.auth_scheme
            filtered_models.append(model)
        if args.local and args.provider_id == "lmstudio":
            state_rank = {"loaded": 0, "loading": 1}
            filtered_models.sort(key=lambda m: state_rank.get(str(m.get("state") or ""), 2))
        result["ok"] = True
        result["models"] = filtered_models
    except LocalProviderError:
        result["error"] = "local-verification-unavailable"
    except urllib.error.HTTPError as error:
        result["error"] = f"http-{error.code}"
    except urllib.error.URLError as error:
        result["error"] = f"network-{getattr(error, 'reason', 'unavailable')}"
    except (json.JSONDecodeError, TypeError, ValueError) as error:
        result["error"] = f"invalid-response-{error}"
    except Exception as error:  # Defensive boundary for provider-specific payloads.
        result["error"] = f"unexpected-{type(error).__name__}-{error}"

    print(json.dumps(result, separators=(",", ":"), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
