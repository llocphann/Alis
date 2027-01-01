import QtQuick

ApiStrategy {
    property bool isReasoning: false
    // Streamed tool calls arrive as fragments (name in the first delta,
    // arguments split across many) — accumulate per index, flush on finish.
    property var pendingToolCalls: ({})
    property bool hasPendingToolCalls: false

    function buildEndpoint(model: AiModel): string {
        return model.endpoint;
    }

    function buildRequestData(model: AiModel, messages, systemPrompt: string, temperature, tools: list<var>, filePath: string) {
        let baseData = {
            "model": model.model,
            "messages": [
                ...(systemPrompt && systemPrompt.length > 0 ? [{role: "system", content: systemPrompt}] : []),
                ...messages.map(message => {
                    const isToolResult = (message.functionResponse?.length > 0) && (message.functionName?.length > 0);
                    if (isToolResult) {
                        return {
                            "role": "tool",
                            "content": message.functionResponse,
                            "tool_call_id": message.functionCall?.id ?? message.functionName,
                        };
                    }
                    const isMultiToolCall = message.role === "assistant"
                        && Array.isArray(message.functionCalls)
                        && message.functionCalls.length > 0;
                    if (isMultiToolCall) {
                        return {
                            "role": "assistant",
                            "content": message.rawContent,
                            "tool_calls": message.functionCalls.map(fc => ({
                                "id": fc.id ?? fc.name,
                                "type": "function",
                                "function": {
                                    "name": fc.name,
                                    "arguments": JSON.stringify(fc.args ?? {}),
                                }
                            })),
                        };
                    }
                    const isToolCall = message.role === "assistant"
                        && message.functionCall && typeof message.functionCall === "object"
                        && (message.functionCall.name?.length > 0);
                    if (isToolCall) {
                        return {
                            "role": "assistant",
                            "content": message.rawContent,
                            "tool_calls": [{
                                "id": message.functionCall.id ?? message.functionCall.name,
                                "type": "function",
                                "function": {
                                    "name": message.functionCall.name,
                                    "arguments": JSON.stringify(message.functionCall.args ?? {}),
                                }
                            }],
                        };
                    }
                    return {
                        "role": message.role,
                        "content": message.rawContent,
                    };
                }),
            ],
            "stream": true,
        };
        if (temperature !== undefined && temperature !== null && typeof temperature !== "boolean"
                && (typeof temperature === "number" || String(temperature).trim().length > 0)
                && Number.isFinite(Number(temperature)) && Number(temperature) >= 0) {
            baseData.temperature = Number(temperature);
        }
        // Some providers reject an empty tools array outright
        if (tools && tools.length > 0) baseData.tools = tools;
        return model.extraParams ? Object.assign({}, baseData, model.extraParams) : baseData;
    }

    function buildAuthorizationHeader(apiKeyEnvVarName: string): string {
        return `-H "Authorization: Bearer \$\{${apiKeyEnvVarName}\}"`;
    }

    function closeReasoning(message) {
        if (isReasoning) {
            isReasoning = false;
            const endBlock = "\n\n</think>\n\n";
            message.content += endBlock;
            message.rawContent += endBlock;
        }
    }

    function flushPendingToolCall(message) {
        const indices = Object.keys(pendingToolCalls).sort((a, b) => Number(a) - Number(b));
        if (indices.length === 0) return {};
        const callsToFlush = indices.map(idx => pendingToolCalls[idx]).filter(Boolean);
        pendingToolCalls = {};
        hasPendingToolCalls = false;
        if (callsToFlush.length === 0) return {};

        closeReasoning(message);
        const parsedCalls = [];
        for (const call of callsToFlush) {
            let args = {};
            try {
                args = (call.args && call.args.length > 0) ? JSON.parse(call.args) : {};
            } catch (e) {
                console.log("[AI] OpenAI: Could not parse tool call arguments: ", e);
            }
            const newContent = `\n\n[[ Function: ${call.name}(${JSON.stringify(args, null, 2)}) ]]\n`;
            message.rawContent += newContent;
            message.content += newContent;
            parsedCalls.push({ name: call.name, args: args, id: call.id ?? "" });
        }
        message.functionName = parsedCalls[0].name;
        return { functionCall: parsedCalls[0], functionCalls: parsedCalls };
    }

    function parseResponseLine(line, message) {
        // Remove 'data: ' prefix if present and trim whitespace
        let cleanData = line.trim();
        if (cleanData.startsWith("data:")) {
            cleanData = cleanData.slice(5).trim();
        }

        // Handle special cases
        if (!cleanData || cleanData.startsWith(":") || cleanData.startsWith("event:") || cleanData.startsWith("id:") || cleanData.startsWith("retry:")) return {};
        if (cleanData === "[DONE]") {
            closeReasoning(message);
            if (hasPendingToolCalls) return Object.assign({ finished: true }, flushPendingToolCall(message));
            return { finished: true };
        }

        // Real stuff
        try {
            const dataJson = JSON.parse(cleanData);

            // Error response handling
            if (dataJson.error) {
                closeReasoning(message);
                const errorMsg = `**Error**: ${dataJson.error.message || JSON.stringify(dataJson.error)}`;
                message.rawContent += errorMsg;
                message.content += errorMsg;
                return { finished: true };
            }

            const choice = dataJson.choices?.[0];
            let parsedResult = {};

            // Tool call fragments
            if (Array.isArray(choice?.delta?.tool_calls)) {
                closeReasoning(message);
                for (const toolCall of choice.delta.tool_calls) {
                    if (!toolCall) continue;
                    const idx = toolCall.index ?? 0;
                    if (!pendingToolCalls[idx]) pendingToolCalls[idx] = { id: "", name: "", args: "" };
                    if (toolCall.id) pendingToolCalls[idx].id = toolCall.id;
                    if (toolCall.function?.name) pendingToolCalls[idx].name += toolCall.function.name;
                    if (toolCall.function?.arguments) pendingToolCalls[idx].args += toolCall.function.arguments;
                }
                hasPendingToolCalls = true;
            }

            let newContent = "";

            const responseContent = choice?.delta?.content || dataJson.message?.content;
            const responseReasoning = choice?.delta?.reasoning || choice?.delta?.reasoning_content;

            if (responseContent && responseContent.length > 0) {
                closeReasoning(message);
                newContent = responseContent;
            } else if (responseReasoning && responseReasoning.length > 0) {
                if (!isReasoning) {
                    isReasoning = true;
                    const startBlock = "\n\n<think>\n\n";
                    message.rawContent += startBlock;
                    message.content += startBlock;
                }
                newContent = responseReasoning;
            }

            if (newContent.length > 0) {
                message.content += newContent;
                message.rawContent += newContent;
            }

            if (choice?.finish_reason) {
                closeReasoning(message);
                if (hasPendingToolCalls) {
                    Object.assign(parsedResult, flushPendingToolCall(message));
                }
            }

            // Usage metadata
            if (dataJson.usage) {
                parsedResult.tokenUsage = {
                    input: dataJson.usage.prompt_tokens ?? -1,
                    output: dataJson.usage.completion_tokens ?? -1,
                    total: dataJson.usage.total_tokens ?? -1
                };
            }

            if (dataJson.done) {
                closeReasoning(message);
                if (hasPendingToolCalls) {
                    Object.assign(parsedResult, flushPendingToolCall(message));
                }
                parsedResult.finished = true;
            }

            if (Object.keys(parsedResult).length > 0)
                return parsedResult;

        } catch (e) {
            console.log("[AI] OpenAI: Could not parse line: ", e);
            if (!cleanData.startsWith("{") || !cleanData.includes("\"choices\"")) {
                message.rawContent += line;
                message.content += line;
            }
        }

        return {};
    }

    function onRequestFinished(message) {
        closeReasoning(message);
        if (hasPendingToolCalls) return flushPendingToolCall(message);
        return {};
    }

    function reset() {
        isReasoning = false;
        pendingToolCalls = {};
        hasPendingToolCalls = false;
    }

}
