import Foundation

package struct BrowserToolCall: Equatable, Sendable {
    package let action: String
    package let title: String

    package init(action: String, title: String) {
        self.action = action
        self.title = title
    }

    package init?(tool: ToolUse) {
        let name: String
        if tool.name == "MCP" {
            name = tool.input
        } else {
            name = tool.name
        }
        let actions = ["js", "js_reset"]
        guard let action = actions.first(where: {
            name == "cua_repl.\($0)" || name == "mcp__cua_repl__\($0)"
        }) else { return nil }
        self.action = action
        let fields = (try? JSONSerialization.jsonObject(with: Data(tool.input.utf8))) as? [String: Any]
        title = (fields?["title"] as? String)?.trimmed.nilIfBlank
            ?? (action == "js_reset" ? "Reset browser session" : "Browser interaction")
    }
}
