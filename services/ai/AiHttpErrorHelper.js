.pragma library

function _cleanMessage(raw) {
    return String(raw ?? "").replace(/\s+/g, " ").trim()
}

function _unwrapErrorNode(node) {
    if (!node)
        return ""
    if (typeof node === "string")
        return _cleanMessage(node)
    if (Array.isArray(node)) {
        for (let i = 0; i < node.length; i++) {
            const nested = _unwrapErrorNode(node[i])
            if (nested)
                return nested
        }
        return ""
    }
    if (typeof node === "object") {
        if (node.error !== undefined && node.error !== null) {
            const nestedErr = _unwrapErrorNode(node.error)
            if (nestedErr)
                return nestedErr
        }
        for (const key of ["message", "detail", "error_description", "reason"]) {
            if (typeof node[key] === "string" && node[key].trim())
                return _cleanMessage(node[key])
        }
    }
    return ""
}

function _tryParseJson(text) {
    const trimmed = String(text ?? "").trim()
    if (!trimmed)
        return null
    try {
        return JSON.parse(trimmed)
    } catch (e) {
        return null
    }
}

function extractProviderError(rawText) {
    const text = String(rawText ?? "").trim()
    if (!text)
        return ""

    const direct = _unwrapErrorNode(_tryParseJson(text))
    if (direct)
        return direct

    const lines = text.split(/\r?\n/)
    for (let i = lines.length - 1; i >= 0; i--) {
        const line = lines[i].trim().replace(/^data:\s*/, "")
        if (!line || line === "[DONE]")
            continue
        const lineMsg = _unwrapErrorNode(_tryParseJson(line))
        if (lineMsg)
            return lineMsg
    }

    const firstObj = text.indexOf("{")
    const lastObj = text.lastIndexOf("}")
    if (firstObj >= 0 && lastObj > firstObj) {
        const sliced = _unwrapErrorNode(_tryParseJson(text.slice(firstObj, lastObj + 1)))
        if (sliced)
            return sliced
    }

    const firstArr = text.indexOf("[")
    const lastArr = text.lastIndexOf("]")
    if (firstArr >= 0 && lastArr > firstArr) {
        const slicedArr = _unwrapErrorNode(_tryParseJson(text.slice(firstArr, lastArr + 1)))
        if (slicedArr)
            return slicedArr
    }

    const msgMatch = text.match(/"message"\s*:\s*"((?:\\.|[^"\\])+)"/)
    if (msgMatch && msgMatch[1]) {
        try {
            return _cleanMessage(JSON.parse("\"" + msgMatch[1] + "\""))
        } catch (e) {
            return _cleanMessage(msgMatch[1])
        }
    }
    return ""
}

function formatHttpError(httpStatus, rawBody, fallbackError) {
    const status = Number(httpStatus || 0)
    const providerMsg = extractProviderError(rawBody)
    const fallback = _cleanMessage(fallbackError)
    const genericRejection = "The AI provider rejected this request. Check AI settings."
    const detail = providerMsg || (fallback && fallback !== genericRejection ? fallback : "")

    if (detail) {
        if (/insufficient system resources/i.test(detail) || /model loading guardrails/i.test(detail)) {
            const modelMatch = detail.match(/Failed to load model\s+"([^"]+)"/i)
            const memMatch = detail.match(/requires approximately\s+([0-9.]+\s*[GMK]i?B)/i)
            const statusSuffix = status >= 400 ? (" (HTTP " + status + ")") : ""
            if (modelMatch && memMatch) {
                return "LM Studio blocked \"" + modelMatch[1] + "\"" + statusSuffix
                    + ": needs ~" + memMatch[1] + " memory (guardrail). Choose a smaller model/quant or lower context."
            }
            if (memMatch) {
                return "LM Studio blocked model load" + statusSuffix
                    + ": needs ~" + memMatch[1] + " memory (guardrail). Choose a smaller model/quant or lower context."
            }
            return "LM Studio blocked model load due to memory guardrail" + statusSuffix
                + ". Choose a smaller model/quant or adjust LM Studio settings."
        }
        let out = detail
        if (status >= 400 && !/\bhttp\s*\d{3}\b/i.test(out) && !/^\d{3}\b/.test(out))
            out = "HTTP " + status + ": " + out
        if (out.length > 220)
            out = out.slice(0, 217).trimEnd() + "..."
        return out
    }

    if (status >= 400)
        return "AI request failed (HTTP " + status + "). Check AI settings."
    return fallback
}
