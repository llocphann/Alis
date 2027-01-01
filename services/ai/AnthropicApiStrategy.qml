import QtQuick

ApiStrategy {
    property string currentEvent: ""
    property bool isThinking: false
    // tool_use input streams as input_json_delta fragments — accumulate
    // per block index so parallel tool calls stay intact.
    property var pendingToolCalls: ({})
    property bool hasPendingToolCalls: false

    function buildEndpoint(model: AiModel): string {
        let ep = model.endpoint;
        if (!ep.includes("/v1/messages")) {
            ep = ep.replace(/\/+$/, "") + "/v1/messages";
        }
        return ep;
    }

    function buildRequestData(model: AiModel, messages, systemPrompt: string, temperature, tools: list<var>, filePath: string) {
        const rawMessages = messages.map(message => {
            const isToolResult = (message.functionResponse?.length > 0) && (message.functionName?.length > 0);
            if (isToolResult) {
                return {
                    "role": "user",
                    "content": [{
                        "type": "tool_result",
                        "tool_use_id": (typeof message.functionCall === "object" ? message.functionCall?.id : null) ?? message.functionName,
                        "content": message.functionResponse,
                    }],
                };
            }
            const isMultiToolCall = message.role === "assistant"
                && Array.isArray(message.functionCalls)
                && message.functionCalls.length > 0;
            if (isMultiToolCall) {
                return {
                    "role": "assistant",
                    "content": message.functionCalls.map(fc => ({
                        "type": "tool_use",
                        "id": fc.id ?? fc.name,
                        "name": fc.name,
                        "input": fc.args ?? {},
                    })),
                };
            }
            const isToolCall = message.role === "assistant"
                && message.functionCall && typeof message.functionCall === "object"
                && (message.functionCall.name?.length > 0);
            if (isToolCall) {
                return {
                    "role": "assistant",
                    "content": [{
                        "type": "tool_use",
                        "id": message.functionCall.id ?? message.functionCall.name,
                        "name": message.functionCall.name,
                        "input": message.functionCall.args ?? {},
                    }],
                };
            }
            return {
                "role": message.role,
                "content": message.rawContent,
            };
        });
        const mergedMessages = [];
        for (const msg of rawMessages) {
            const prev = mergedMessages.length > 0 ? mergedMessages[mergedMessages.length - 1] : null;
            if (prev && prev.role === "user" && msg.role === "user"
                    && Array.isArray(prev.content) && Array.isArray(msg.content)) {
                prev.content = prev.content.concat(msg.content);
            } else {
                mergedMessages.push(msg);
            }
        }
        let data = {
            "model": model.model,
            "max_tokens": model.extraParams?.max_tokens ?? 4096,
            "messages": mergedMessages,
            "stream": true,
        };

        if (systemPrompt && systemPrompt.length > 0) {
            data.system = systemPrompt;
        }

        if (temperature !== undefined && temperature !== null && typeof temperature !== "boolean"
                && (typeof temperature === "number" || String(temperature).trim().length > 0)
                && Number.isFinite(Number(temperature)) && Number(temperature) >= 0) {
            data.temperature = Number(temperature);
        }

        if (tools && tools.length > 0) {
            data.tools = tools;
        }

        return model.extraParams ? Object.assign({}, data, model.extraParams) : data;
    }

    function buildAuthorizationHeader(apiKeyEnvVarName: string): string {
        return `-H "x-api-key: \$\{${apiKeyEnvVarName}\}" -H "anthropic-version: 2023-06-01"`;
    }

    function closeThinking(message) {
        if (isThinking) {
            isThinking = false;
            message.content += "\n\n</think>\n\n";
            message.rawContent += "\n\n</think>\n\n";
        }
    }

    function flushPendingToolCall(message) {
        const indices = Object.keys(pendingToolCalls).sort((a, b) => Number(a) - Number(b));
        if (indices.length === 0) return {};
        const callsToFlush = indices.map(idx => pendingToolCalls[idx]).filter(Boolean);
        pendingToolCalls = {};
        hasPendingToolCalls = false;
        if (callsToFlush.length === 0) return {};

        closeThinking(message);
        const parsedCalls = [];
        for (const call of callsToFlush) {
            let args = {};
            try {
                args = (call.args && call.args.length > 0) ? JSON.parse(call.args) : {};
            } catch (e) {
                console.log("[AI] Anthropic: Could not parse tool_use input: ", e);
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
        let cleanLine = line.trim();

        if (cleanLine.startsWith("event:")) {
            currentEvent = cleanLine.slice(6).trim();
            return {};
        }

        if (cleanLine.startsWith("data:")) {
            let cleanData = cleanLine.slice(5).trim();

            if (!cleanData) return {};

            try {
                const dataJson = JSON.parse(cleanData);

                switch (dataJson.type) {
                    case "message_start":
                        if (dataJson.message?.usage) {
                            return {
                                tokenUsage: {
                                    input: dataJson.message.usage.input_tokens ?? -1,
                                    output: -1,
                                    total: -1
                                }
                            };
                        }
                        break;

                    case "content_block_start":
                        if (dataJson.content_block?.type !== "thinking") {
                            closeThinking(message);
                        }
                        if (dataJson.content_block?.type === "tool_use") {
                            const blockIdx = dataJson.index ?? Object.keys(pendingToolCalls).length;
                            pendingToolCalls[blockIdx] = {
                                id: dataJson.content_block.id ?? "",
                                name: dataJson.content_block.name ?? "",
                                args: "",
                            };
                            hasPendingToolCalls = true;
                        }
                        break;

                    case "content_block_delta":
                        const delta = dataJson.delta;
                        if (delta?.type === "text_delta" && delta.text) {
                            closeThinking(message);
                            message.content += delta.text;
                            message.rawContent += delta.text;
                        } else if (delta?.type === "thinking_delta" && delta.thinking) {
                            if (!isThinking) {
                                isThinking = true;
                                message.rawContent += "\n\n<think>\n\n";
                                message.content += "\n\n<think>\n\n";
                            }
                            message.rawContent += delta.thinking;
                            message.content += delta.thinking;
                        } else if (delta?.type === "input_json_delta" && hasPendingToolCalls) {
                            const deltaIdx = dataJson.index ?? Object.keys(pendingToolCalls).slice(-1)[0];
                            if (deltaIdx !== undefined && pendingToolCalls[deltaIdx]) {
                                pendingToolCalls[deltaIdx].args += delta.partial_json ?? "";
                            }
                        }
                        break;

                    case "content_block_stop":
                        closeThinking(message);
                        break;

                    case "message_delta":
                        closeThinking(message);
                        let deltaResult = {};
                        if (dataJson.delta?.stop_reason && hasPendingToolCalls) {
                            deltaResult = flushPendingToolCall(message);
                        }
                        if (dataJson.usage) {
                            deltaResult.tokenUsage = {
                                input: -1,
                                output: dataJson.usage.output_tokens ?? -1,
                                total: -1
                            };
                        }
                        if (Object.keys(deltaResult).length > 0)
                            return deltaResult;
                        break;

                    case "message_stop":
                        closeThinking(message);
                        if (hasPendingToolCalls) {
                            return Object.assign(flushPendingToolCall(message), { finished: true });
                        }
                        return { finished: true };

                    case "error":
                        closeThinking(message);
                        const errorMsg = `**Error**: ${dataJson.error?.message || JSON.stringify(dataJson.error)}`;
                        message.rawContent += errorMsg;
                        message.content += errorMsg;
                        return { finished: true };
                }

            } catch (e) {
                console.log("[AI] Anthropic: Could not parse line: ", e);
                message.rawContent += cleanData;
                message.content += cleanData;
            }
        }

        return {};
    }

    function onRequestFinished(message) {
        closeThinking(message);
        if (hasPendingToolCalls) return flushPendingToolCall(message);
        return {};
    }

    function reset() {
        currentEvent = "";
        isThinking = false;
        pendingToolCalls = {};
        hasPendingToolCalls = false;
    }
}
