import Foundation

// What an ACP agent (Kiro or OpenCode) said on its stream, folded onto the events the rest
// of the app already reads. The Agent Client Protocol sends every change to the session as
// a `session/update` notification, the text in small chunks, and every tool as a call
// followed by updates that carry its result. Each chunk is handed on as it arrives, so
// the reply is written out as the agent writes it. A chunk says whether it carries on the
// block before it; a tool call or a turn boundary ends the block.
//
// Kiro opens a resumed session by replaying its whole history, each update marked as a
// replay. The app already holds that conversation, so a replay is dropped. OpenCode is
// resumed without a replay, so it has nothing to drop.
package final class ACPStream: @unchecked Sendable {
    package struct Call: Equatable {
        package var name: String
        package var input: String
        package var kind: String?
    }

    private let lock = NSLock()
    private let agent: AgentKind
    // Importing a past session reads its replay on purpose; a live session drops it.
    private let acceptsReplay: Bool
    // What OpenCode's running cost total stood at when this process took the
    // conversation over. Its reports count from the conversation's first turn, and only
    // what grew after this belongs to this process.
    private let costBaseline: Double

    package init(agent: AgentKind = .kiro, acceptsReplay: Bool = false, costBaseline: Double = 0) {
        self.agent = agent
        self.acceptsReplay = acceptsReplay
        self.costBaseline = costBaseline
    }
    // Whether the last piece said was text or thinking, so the next piece of the same
    // kind carries on that block rather than opening a new one.
    private var textOpen = false
    private var thoughtOpen = false
    private var calls: [String: Call] = [:]
    private var finishedCalls: Set<String> = []
    // Kiro's own bookkeeping, such as loading an MCP tool before using it. Not work worth
    // a row, so its result is not worth one either.
    private var ignoredCalls: Set<String> = []
    // OpenCode announces a call before the model has finished writing its input, and
    // sends the input with a later update. The row waits for it, so it never shows an
    // empty command.
    private var pendingCalls: [String: [String: Any]] = [:]
    // OpenCode says nothing when a turn starts, so the first thing it says after a
    // prompt goes out opens the turn.
    private var turnPending = false
    // What this process has spent, reported as a running total the way the runner
    // reads every usage report: it records what has grown since the one before.
    private var usage = TurnUsage()

    // A prompt has gone out. Only OpenCode needs telling, since Kiro marks its own turns.
    package func beginTurn() {
        guard agent == .opencode else { return }
        lock.withLock {
            closeBlocks()
            turnPending = true
        }
    }

    package func events(_ update: [String: Any]) -> [StreamEvent] {
        lock.withLock {
            let events = updateEvents(update)
            guard turnPending, !events.isEmpty else { return events }
            turnPending = false
            return [.turnStarted] + events
        }
    }

    private func updateEvents(_ update: [String: Any]) -> [StreamEvent] {
        let meta = (update["_meta"] as? [String: Any])?["kiro"] as? [String: Any]
        if meta?["replay"] as? Bool == true, !acceptsReplay { return [] }
        switch update["sessionUpdate"] as? String {
        case "agent_message_chunk":
            let text = Self.chunkText(update)
            guard !text.isEmpty else { return [] }
            thoughtOpen = false
            defer { textOpen = true }
            return [.textChunk(text, continuing: textOpen)]
        case "agent_thought_chunk":
            let text = Self.chunkText(update)
            guard !text.isEmpty else { return [] }
            textOpen = false
            defer { thoughtOpen = true }
            return [.thinkingChunk(text, continuing: thoughtOpen)]
        case "tool_call":
            closeBlocks()
            return toolCall(update)
        case "tool_call_update":
            closeBlocks()
            return toolCallUpdate(update)
        case "session_info_update":
            switch meta?["kind"] as? String {
            case "turn_start":
                closeBlocks()
                return [.turnStarted]
            case "turn_end":
                closeBlocks()
                return []
            case "turn_completion":
                // What the turn cost, one summary per model request it made.
                let spent = (meta?["promptTurnSummaries"] as? [[String: Any]] ?? [])
                    .filter { ($0["unit"] as? String ?? "credit") == "credit" }
                    .compactMap { ($0["usage"] as? NSNumber)?.doubleValue }
                    .reduce(0, +)
                guard spent > 0 else { return [] }
                usage.credits += spent
                return [.usage(usage)]
            default: return []
            }
        case "usage_update" where agent == .opencode:
            // How full the context window is, and what the conversation has cost so
            // far, counted from its first turn.
            var events: [StreamEvent] = []
            if let size = (update["size"] as? NSNumber)?.intValue, size > 0 { usage.contextWindow = size }
            if let total = ((update["cost"] as? [String: Any])?["amount"] as? NSNumber)?.doubleValue,
               (update["cost"] as? [String: Any])?["currency"] as? String ?? "USD" == "USD" {
                usage.costUSD = max(0, total - costBaseline)
                usage.reportedCostTotal = total
                events.append(.usage(usage))
            }
            if let used = (update["used"] as? NSNumber)?.intValue, used > 0 {
                events.append(.context(tokens: used))
            }
            return events
        default:
            return []
        }
    }

    // The turn is over: whatever comes next starts a block of its own. The prompt's
    // answer carries the tokens the turn used, which are added to the running total.
    package func finish(result: [String: Any] = [:]) -> [StreamEvent] {
        lock.withLock {
            closeBlocks()
            turnPending = false
            pendingCalls = [:]
            // Kiro counts in credits, which it reports on its own.
            guard agent == .opencode, let tokens = result["usage"] as? [String: Any] else { return [] }
            func count(_ key: String) -> Int { (tokens[key] as? NSNumber)?.intValue ?? 0 }
            usage.inputTokens += count("inputTokens")
            usage.outputTokens += count("outputTokens")
            usage.cacheReadTokens += count("cachedReadTokens")
            usage.cacheWriteTokens += count("cachedWriteTokens")
            return [.usage(usage)]
        }
    }

    // The call a permission request is about, as the stream described it.
    package func call(_ id: String) -> Call? { lock.withLock { calls[id] } }

    // MARK: - Private

    private func closeBlocks() {
        textOpen = false
        thoughtOpen = false
    }

    private func toolCall(_ update: [String: Any]) -> [StreamEvent] {
        guard let id = update["toolCallId"] as? String, !id.isEmpty,
              !ignoredCalls.contains(id) else { return [] }
        if calls[id] == nil, Self.isBookkeeping(title: update["title"] as? String,
                                                input: update["rawInput"] as? [String: Any] ?? [:]) {
            ignoredCalls.insert(id)
            return []
        }
        var update = update
        if agent == .opencode, calls[id] == nil {
            // The first sight of a call names the tool; a later one brings its input.
            var known = pendingCalls[id] ?? [:]
            for (key, value) in update { known[key] = value }
            let input = known["rawInput"] as? [String: Any] ?? [:]
            let status = known["status"] as? String
            guard !input.isEmpty || status == "completed" || status == "failed" else {
                pendingCalls[id] = known
                return []
            }
            pendingCalls[id] = nil
            update = known
        }
        var events: [StreamEvent] = []
        if calls[id] == nil {
            // OpenCode titles a call with what it does, such as the command it runs, and
            // names the tool separately.
            let title = agent == .opencode ? update["name"] as? String ?? update["title"] as? String
                : update["title"] as? String
            let call = Self.call(kind: update["kind"] as? String,
                                 title: title,
                                 input: update["rawInput"] as? [String: Any] ?? [:])
            calls[id] = call
            events.append(.toolUse(ToolUse(id: id, name: call.name, input: call.input)))
        }
        return events + result(of: id, update)
    }

    private func toolCallUpdate(_ update: [String: Any]) -> [StreamEvent] {
        guard let id = update["toolCallId"] as? String, !id.isEmpty,
              !ignoredCalls.contains(id) else { return [] }
        // An update for a call the stream never announced still has to show up, or its
        // result would have nowhere to land.
        if calls[id] == nil { return toolCall(update) }
        return result(of: id, update)
    }

    private func result(of id: String, _ update: [String: Any]) -> [StreamEvent] {
        let status = update["status"] as? String
        guard status == "completed" || status == "failed",
              finishedCalls.insert(id).inserted else { return [] }
        let raw = update["rawOutput"]
        let fields = raw as? [String: Any]
        let output = (fields?["output"] as? String)
            ?? (fields?["message"] as? String)
            ?? (raw as? String)
            ?? Self.contentText(update["content"])
        let exitCode = (fields?["exitCode"] as? NSNumber)?.intValue
            ?? ((fields?["metadata"] as? [String: Any])?["exit"] as? NSNumber)?.intValue
        return [.toolResult(id: id, output: StreamEvent.truncated(output),
                            isError: status == "failed", exitCode: exitCode)]
    }

    private static func chunkText(_ update: [String: Any]) -> String {
        (update["content"] as? [String: Any])?["text"] as? String ?? ""
    }

    // ACP's own way of carrying a result: a list of content blocks.
    private static func contentText(_ value: Any?) -> String {
        (value as? [[String: Any]] ?? []).compactMap { block in
            ((block["content"] as? [String: Any])?["text"] as? String) ?? block["text"] as? String
        }.joined(separator: "\n")
    }

    // What Kiro did, said in the words the rest of the app already uses for it. ACP names
    // a call's kind and Kiro's tools take arguments under names of their own, so the ones
    // the app reads are renamed onto the names Claude Code sends. Anything else keeps
    // Kiro's own title and shows its arguments as they came.
    package static func call(kind: String?, title: String?, input: [String: Any]) -> Call {
        // An MCP tool is titled "@server/tool"; it reads the way other agents' MCP calls do.
        if let title, title.hasPrefix("@"), let slash = title.firstIndex(of: "/") {
            let server = title[title.index(after: title.startIndex)..<slash]
            return mcpCall(server: String(server), tool: String(title[title.index(after: slash)...]))
        }
        let path = input["path"] ?? input["file_path"] ?? input["filePath"]
        if let command = input["command"] as? String, kind == "execute" || kind == nil {
            return Call(name: "Bash", input: json(["command": command]), kind: kind)
        }
        switch kind {
        case "edit":
            if let old = input["oldStr"] ?? input["old_str"] ?? input["old_string"] ?? input["oldString"] {
                return Call(name: "Edit", input: json([
                    "file_path": path, "old_string": old,
                    "new_string": input["newStr"] ?? input["new_str"] ?? input["new_string"] ?? input["newString"],
                ]), kind: kind)
            }
            return Call(name: "Write", input: json([
                "file_path": path,
                "content": input["text"] ?? input["content"] ?? input["file_text"],
            ]), kind: kind)
        case "read" where path != nil:
            return Call(name: "Read", input: json(["file_path": path]), kind: kind)
        case "search":
            return Call(name: "Grep", input: json([
                "pattern": input["pattern"] ?? input["query"], "path": path,
            ]), kind: kind)
        case "fetch":
            if let url = input["url"] {
                return Call(name: "WebFetch", input: json(["url": url]), kind: kind)
            }
            return Call(name: "WebSearch", input: json(["query": input["query"]]), kind: kind)
        default:
            let name = title.flatMap { $0.isBlank ? nil : $0 } ?? kind ?? "Tool"
            return Call(name: name, input: json(input), kind: kind)
        }
    }

    package static func mcpCall(server: String, tool: String) -> Call {
        Call(name: "MCP", input: "\(server).\(tool)", kind: "mcp")
    }

    // A permission request for an MCP tool can arrive before its call does; the request
    // names it as "server/tool".
    package static func mcpCall(resource: String) -> Call? {
        guard let slash = resource.firstIndex(of: "/") else { return nil }
        return mcpCall(server: String(resource[..<slash]),
                       tool: String(resource[resource.index(after: slash)...]))
    }

    // Kiro loads an MCP tool with a call of its own before using it.
    package static func isBookkeeping(title: String?, input: [String: Any]) -> Bool {
        title == "Tool Load" || (input["id"] as? String)?.hasPrefix("tool::") == true
    }

    // The call's input as the JSON object the app reads every call's input as. Fields
    // without a value are left out rather than sent as null.
    private static func json(_ fields: [String: Any?]) -> String {
        let present = fields.compactMapValues { $0 }.filter { !($0.value is NSNull) }
        guard JSONSerialization.isValidJSONObject(present),
              let data = try? JSONSerialization.data(
                withJSONObject: present,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }
}
