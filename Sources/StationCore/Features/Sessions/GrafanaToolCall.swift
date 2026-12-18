import Foundation

// A Grafana MCP query the agent made, read back from the call's own input. Claude names
// MCP tools "mcp__<server>__<tool>", and only servers following the "grafana-" naming the
// app uses for Grafana are treated as Grafana, so a look-alike tool elsewhere is left be.
package struct GrafanaToolCall: Equatable, Sendable {
    package enum Kind: Equatable, Sendable { case lokiLogs, prometheus }

    package let kind: Kind
    package let server: String
    package let environment: String?
    package let datasourceUID: String?
    package let query: String
    package let start: String?
    package let end: String?
    package let queryType: String?
    package let input: String
    package let toolName: String

    package init(kind: Kind, server: String, environment: String?, datasourceUID: String?, query: String, start: String?, end: String?, queryType: String?, input: String, toolName: String) {
        self.kind = kind
        self.server = server
        self.environment = environment
        self.datasourceUID = datasourceUID
        self.query = query
        self.start = start
        self.end = end
        self.queryType = queryType
        self.input = input
        self.toolName = toolName
    }

    package init?(tool: ToolUse) {
        let parts = tool.name.components(separatedBy: "__")
        guard parts.count == 3, parts[0] == "mcp",
              parts[1].hasPrefix(Grafana.namePrefix) else { return nil }
        let kind: Kind
        switch parts[2] {
        case "query_loki_logs": kind = .lokiLogs
        case "query_prometheus": kind = .prometheus
        default: return nil
        }
        guard let input = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8)))
                as? [String: Any] else { return nil }
        let queryKey = kind == .lokiLogs ? "logql" : "expr"
        guard let query = input[queryKey] as? String, !query.isEmpty else { return nil }

        self.kind = kind
        server = parts[1]
        environment = Grafana.environment(from: parts[1])
        datasourceUID = input["datasourceUid"] as? String
        self.query = query
        start = input[kind == .lokiLogs ? "startRfc3339" : "startTime"] as? String
        end = input[kind == .lokiLogs ? "endRfc3339" : "endTime"] as? String
        queryType = input["queryType"] as? String
        self.input = tool.input
        toolName = parts[2]
    }

    package var title: String {
        switch kind {
        case .lokiLogs: "Queried Loki"
        case .prometheus: "Queried Prometheus"
        }
    }

    // The instance rather than the bare environment: "cde-dev" and "platform-dev" are both
    // "dev", and which Grafana answered is what a reader needs.
    package var argument: String { String(server.dropFirst(Grafana.namePrefix.count)) }
}

package struct GrafanaRendering: Equatable, Sendable {
    package let call: GrafanaToolCall
    package let result: GrafanaToolResult

    package init(call: GrafanaToolCall, result: GrafanaToolResult) {
        self.call = call
        self.result = result
    }
}

extension GrafanaToolCall {
    package static func rendered(_ tool: ToolUse) -> GrafanaRendering? {
        guard !tool.isError, let text = tool.result,
              let call = GrafanaToolCall(tool: tool),
              let result = GrafanaToolResult.parse(text) else { return nil }
        return GrafanaRendering(call: call, result: result)
    }
}
