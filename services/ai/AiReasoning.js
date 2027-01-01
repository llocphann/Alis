.pragma library

var _REASONING_FORMATS = ["gguf", "openai", "openai-response", "gemini", "anthropic"];
var _STANDARD_EFFORTS = ["low", "medium", "high", "xhigh", "max"];
var _KNOWN_EFFORT_LABELS = {
    off: { label: "Off", shortLabel: "Off" },
    none: { label: "None", shortLabel: "None" },
    on: { label: "On", shortLabel: "On" },
    auto: { label: "Auto", shortLabel: "Auto" },
    minimal: { label: "Minimal", shortLabel: "Min" },
    low: { label: "Low", shortLabel: "Low" },
    medium: { label: "Medium", shortLabel: "Med" },
    high: { label: "High", shortLabel: "High" },
    xhigh: { label: "Extra High", shortLabel: "XHigh" },
    max: { label: "Max", shortLabel: "Max" },
};

function _formatEffortToken(rawToken) {
    const value = String(rawToken ?? "").trim().toLowerCase();
    if (!value)
        return null;
    if (Object.prototype.hasOwnProperty.call(_KNOWN_EFFORT_LABELS, value)) {
        const known = _KNOWN_EFFORT_LABELS[value];
        return { value: value, label: known.label, shortLabel: known.shortLabel };
    }
    const words = value.split(/[_-]+/).filter(Boolean).map(
        part => part.charAt(0).toUpperCase() + part.slice(1)
    );
    const pretty = words.length > 0 ? words.join(" ") : (value.charAt(0).toUpperCase() + value.slice(1));
    return { value: value, label: pretty, shortLabel: pretty };
}

function _isListLike(raw) {
    if (!raw || typeof raw !== "object")
        return false;
    if (Array.isArray(raw))
        return true;
    const tag = Object.prototype.toString.call(raw);
    if (tag === "[object V4Sequence]" || tag === "[object QVariantList]")
        return true;
    return typeof raw.length === "number"
        && Number.isInteger(raw.length)
        && raw.length >= 0
        && !Object.prototype.hasOwnProperty.call(raw, "length");
}

function _declaredLevels(model) {
    const raw = model?.capabilities?.reasoningLevels;
    if (!_isListLike(raw) || raw.length === 0)
        return [];
    const seen = new Set();
    const levels = [];
    for (let i = 0; i < raw.length; i++) {
        const token = String(raw[i] ?? "").trim().toLowerCase();
        if (!token || seen.has(token))
            continue;
        seen.add(token);
        levels.push(token);
    }
    return levels;
}

function _geminiVersion(modelName) {
    const match = String(modelName ?? "").toLowerCase().match(/gemini-(\d+)(?:\.(\d+))?/);
    if (!match)
        return null;
    return { major: Number(match[1]), minor: Number(match[2] ?? 0) };
}

function _isAnthropicAdaptive(modelName) {
    const match = String(modelName ?? "").toLowerCase().match(/claude-(?:(?:opus|sonnet|haiku)-)?(\d+)(?:[.-](\d+))?/);
    if (!match)
        return false;
    const major = Number(match[1]);
    const minor = Number(match[2] ?? 0);
    return major > 4 || (major === 4 && minor >= 6);
}

// Strictly capability-driven: only advertise reasoning when the provider catalog
// or runtime declares reasoning, reasoningOff, reasoningLevels, or thinking.
function supported(model) {
    if (!model || model.capabilities?.reasoning === "unsupported")
        return false;
    const explicit = model.capabilities?.reasoning === "supported"
        || model.capabilities?.reasoningOff === "supported"
        || model.thinking === true
        || _declaredLevels(model).length > 0;
    if (!explicit)
        return false;
    return _REASONING_FORMATS.includes(model.api_format)
        && !(model.api_format === "gemini" && /image/i.test(String(model.model ?? "")));
}

function thinkingLevelsFor(model) {
    if (!supported(model))
        return [];
    const declared = _declaredLevels(model);
    const source = declared.length > 0
        ? declared
        : ((model.capabilities?.reasoning === "supported" || model.thinking === true)
            ? ["off", "low", "medium", "high"]
            : []);
    const out = [];
    for (let i = 0; i < source.length; i++) {
        const entry = _formatEffortToken(source[i]);
        if (entry)
            out.push(entry);
    }
    return out;
}

function temperatureRangeFor(model) {
    const rawMin = model?.capabilities?.temperatureMin;
    const rawMax = model?.capabilities?.temperatureMax;
    const parsedMin = Number(rawMin);
    const parsedMax = Number(rawMax);
    const min = (rawMin !== undefined && rawMin !== null && Number.isFinite(parsedMin) && parsedMin >= 0)
        ? parsedMin
        : 0.0;
    const defaultMax = model?.api_format === "anthropic" ? 1.0 : 2.0;
    const max = (rawMax !== undefined && rawMax !== null && Number.isFinite(parsedMax) && parsedMax > min)
        ? parsedMax
        : defaultMax;
    return { min: min, max: Math.max(min, max) };
}

function supportsTemperature(model, activeEffort, sessionUnsupported) {
    if (!model)
        return false;
    if (model.capabilities?.temperature === "unsupported")
        return false;
    if (sessionUnsupported === true || sessionUnsupported?.temperature === true || model._sessionUnsupported?.temperature === true)
        return false;
    const effort = String(activeEffort ?? "off").trim().toLowerCase() || "off";
    const thinkingActive = supported(model)
        && effort !== "off"
        && effort !== "invalid"
        && effort !== "none"
        && effort !== "instant";
    if (model.api_format === "anthropic" && thinkingActive)
        return false;
    if ((model.api_format === "openai" || model.api_format === "openai-response")
            && thinkingActive
            && model.extraParams?.temperature === undefined) {
        return false;
    }
    return true;
}

// An explicit text-session option. Preserve the user's model and provider;
// only canonical, positively verified local LM Studio URLs can opt into its
// stateless Responses transport. The Python transport re-verifies weights
// and the provider's explicit off switch before releasing each prompt.
function instantEndpoint(model) {
    if (model?.local !== true || model.local_verified !== true || model.provider_id !== "lmstudio"
            || model.capabilities?.reasoningOff !== "supported"
            || !["openai", "openai-response"].includes(model.api_format)
            || !/^[0-9a-f]{64}$/.test(String(model.local_fingerprint ?? "")))
        return "";
    const endpoint = String(model.endpoint ?? "");
    const match = endpoint.match(/^https?:\/\/(?:127\.0\.0\.1|\[::1\])(?::([0-9]{1,5}))?\/v1\/(?:chat\/completions|responses)$/);
    if (!match || (match[1] !== undefined && (Number(match[1]) < 1 || Number(match[1]) > 65535)))
        return "";
    return endpoint.replace(/\/chat\/completions$/, "/responses");
}

function apply(model, input, effort) {
    if (effort === "instant" && model.api_format === "openai-response" && instantEndpoint(model))
        return Object.assign({}, input, { reasoning: { effort: "none" }, store: false, max_output_tokens: 256 });
    const effortStr = String(effort ?? "").trim().toLowerCase();
    if (!supported(model) || !effortStr || effortStr === "off" || effortStr === "invalid")
        return input;
    const declared = _declaredLevels(model);
    const isStandard = _STANDARD_EFFORTS.includes(effortStr);
    const isDeclared = declared.length > 0 && declared.includes(effortStr);
    if (!isStandard && !isDeclared)
        return input;
    const canonicalEffort = (effortStr === "xhigh" || effortStr === "max") ? "high" : effortStr;
    const resolvedEffort = isDeclared ? effortStr : canonicalEffort;
    const data = Object.assign({}, input);
    if (model.api_format === "openai") {
        data.reasoning_effort = resolvedEffort;
        // Reasoning protocols may reject sampling controls. The provider's
        // explicit extraParams remain authoritative for sampling support.
        if (model.extraParams?.temperature === undefined)
            delete data.temperature;
    } else if (model.api_format === "openai-response") {
        data.reasoning = Object.assign({}, data.reasoning ?? {}, { effort: resolvedEffort });
        if (model.extraParams?.temperature === undefined)
            delete data.temperature;
    } else if (model.api_format === "gemini") {
        data.generationConfig = Object.assign({}, data.generationConfig ?? {});
        const thinking = Object.assign({}, data.generationConfig.thinkingConfig ?? {});
        const ver = _geminiVersion(model.model);
        if ((ver && ver.major >= 3) || (!ver && model.capabilities?.reasoning === "supported")) {
            delete thinking.thinkingBudget;
            thinking.thinkingLevel = resolvedEffort;
        } else if (ver && ver.major === 2 && ver.minor >= 5) {
            thinking.thinkingBudget = { low: 1024, medium: 4096, high: 8192, xhigh: 16384, max: 24576, on: 4096, minimal: 1024 }[effortStr] ?? 4096;
        } else {
            return input;
        }
        data.generationConfig.thinkingConfig = thinking;
    } else if (model.api_format === "anthropic") {
        if (_isAnthropicAdaptive(model.model)) {
            data.thinking = { type: "adaptive" };
            data.output_config = Object.assign({}, data.output_config ?? {}, { effort: resolvedEffort });
            delete data.temperature;
        } else {
            const budget = { low: 1024, medium: 4096, high: 8192, xhigh: 16384, max: 24576, on: 4096, minimal: 1024 }[effortStr] ?? 4096;
            data.thinking = { type: "enabled", budget_tokens: budget };
            data.max_tokens = Math.max(Number(data.max_tokens) || 4096, budget + 1024);
            data.temperature = 1;
        }
    }
    return data;
}

function detectRejectedOptionalParam(errorText, payload) {
    if (!payload || typeof payload !== "object")
        return null;
    const text = String(errorText ?? "");
    if (!text.trim())
        return null;
    if (/\b(?:unknown|invalid|unrecognized|missing)\s+model\b/i.test(text)
            || /\bmodel\s+['"][^'"]+['"]\s+(?:not\s+found|is\s+(?:invalid|unknown|missing|unavailable))\b/i.test(text)) {
        return null;
    }
    const scrubbed = text.replace(/\bmodel\s+['"][^'"]+['"]/gi, "model");
    const isRejection = /\b(?:parameter|param|field|argument|option|input|inputs|property|key|unsupported|support|supported|allow|allowed|permit|permitted|unknown|unrecognized|unexpected|invalid|cannot\s+find|default|forbidden|reject|rejected|disallowed|may\s+not|must\s+not|may\s+only|only\s+(?:be\s+)?set|not\s+enabled|not\s+valid|disabled)\b/i.test(scrubbed);
    if (!isRejection)
        return null;

    if (/\btemperature\b/i.test(scrubbed)
            && (payload.temperature !== undefined || payload.generationConfig?.temperature !== undefined)) {
        return { param: "temperature", capKey: "temperature" };
    }
    if (/\breasoning_effort\b/i.test(scrubbed) && payload.reasoning_effort !== undefined) {
        return { param: "reasoning_effort", capKey: "reasoning" };
    }
    if (/\bchat_template_kwargs\b/i.test(scrubbed) && payload.chat_template_kwargs !== undefined) {
        return { param: "chat_template_kwargs", capKey: "reasoning" };
    }
    if (/\b(?:thinkingConfig|thinking_config|thinkingLevel|thinking_level|thinkingBudget|thinking_budget|includeThoughts|include_thoughts)\b/i.test(scrubbed)
            && payload.generationConfig?.thinkingConfig !== undefined) {
        return { param: "thinkingConfig", capKey: "reasoning" };
    }
    if (/\boutput_config\b/i.test(scrubbed) && payload.output_config !== undefined) {
        return { param: "output_config", capKey: "reasoning" };
    }
    if (/\breasoning\b/i.test(scrubbed)
            && (payload.reasoning !== undefined || payload.reasoning_effort !== undefined)) {
        return { param: "reasoning", capKey: "reasoning" };
    }
    if (/\bthinking\b/i.test(scrubbed)
            && (payload.thinking !== undefined
                || payload.generationConfig?.thinkingConfig !== undefined
                || payload.thinking_budget_tokens !== undefined)) {
        return { param: "thinking", capKey: "reasoning" };
    }
    return null;
}

function stripOptionalParam(payload, match) {
    if (!payload || typeof payload !== "object" || !match)
        return null;
    const next = JSON.parse(JSON.stringify(payload));
    let changed = false;
    switch (match.param) {
    case "temperature":
        if (Object.prototype.hasOwnProperty.call(next, "temperature")) {
            delete next.temperature;
            changed = true;
        }
        if (next.generationConfig && Object.prototype.hasOwnProperty.call(next.generationConfig, "temperature")) {
            delete next.generationConfig.temperature;
            changed = true;
        }
        break;
    case "reasoning_effort":
        if (Object.prototype.hasOwnProperty.call(next, "reasoning_effort")) {
            delete next.reasoning_effort;
            changed = true;
        }
        break;
    case "chat_template_kwargs":
        if (Object.prototype.hasOwnProperty.call(next, "chat_template_kwargs")) {
            delete next.chat_template_kwargs;
            changed = true;
        }
        break;
    case "thinkingConfig":
        if (next.generationConfig && Object.prototype.hasOwnProperty.call(next.generationConfig, "thinkingConfig")) {
            delete next.generationConfig.thinkingConfig;
            changed = true;
        }
        break;
    case "output_config":
        if (Object.prototype.hasOwnProperty.call(next, "output_config")) {
            delete next.output_config;
            changed = true;
        }
        break;
    case "reasoning":
        if (Object.prototype.hasOwnProperty.call(next, "reasoning")) {
            delete next.reasoning;
            changed = true;
        }
        if (Object.prototype.hasOwnProperty.call(next, "reasoning_effort")) {
            delete next.reasoning_effort;
            changed = true;
        }
        break;
    case "thinking":
        if (Object.prototype.hasOwnProperty.call(next, "thinking")) {
            delete next.thinking;
            changed = true;
        }
        if (Object.prototype.hasOwnProperty.call(next, "thinking_budget_tokens")) {
            delete next.thinking_budget_tokens;
            changed = true;
        }
        if (next.generationConfig && Object.prototype.hasOwnProperty.call(next.generationConfig, "thinkingConfig")) {
            delete next.generationConfig.thinkingConfig;
            changed = true;
        }
        if (Object.prototype.hasOwnProperty.call(next, "output_config")) {
            delete next.output_config;
            changed = true;
        }
        break;
    }
    return changed ? next : null;
}
