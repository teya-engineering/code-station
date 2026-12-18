import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct BrowserToolCallTests {
    @Test(arguments: ["cua_repl.js", "mcp__cua_repl__js"])
    func showsBrowserTitlesAndIcons(name: String) {
        let tool = ToolUse(id: "browser", name: name,
                          input: #"{"title":"Checking the mobile layout","code":"await cua.getState()"}"#)
        let presentation = ToolPresentation(tool: tool, projectPath: "/tmp")
        #expect(presentation.verb == "Browser")
        #expect(presentation.icon == "globe")
        #expect(presentation.argument == "Checking the mobile layout")
    }

    @Test func recognizesSavedGenericMCPCallsAndResetCalls() {
        let tool = ToolUse(id: "browser", name: "MCP", input: "cua_repl.js")
        #expect(ToolPresentation(tool: tool, projectPath: "/tmp").label == "Browser · Browser interaction")
        let reset = ToolUse(id: "reset", name: "mcp__cua_repl__js_reset", input: "{}")
        #expect(BrowserToolCall(tool: reset)?.title == "Reset browser session")
    }

    @Test func leavesUnrelatedCallsAlone() {
        for tool in [ToolUse(id: "shell", name: "Bash", input: "cua_repl.js"),
                     ToolUse(id: "other", name: "MCP", input: "some_server.js"),
                     ToolUse(id: "unknown", name: "cua_repl.unknown", input: "{}"),
                     ToolUse(id: "suffix", name: "mcp__cua_repl__js_extra", input: "{}")] {
            #expect(BrowserToolCall(tool: tool) == nil)
            #expect(ToolPresentation(tool: tool, projectPath: "/tmp").icon == nil)
        }
    }

    @Test func preservesBrowserArgumentsFromCodex() throws {
        let events = StreamEvent.codexEvents([
            "type": "item.started", "item": ["id": "browser", "type": "mcp_tool_call",
                "server": "cua_repl", "tool": "js",
                "arguments": ["title": "Checking settings", "code": "await cua.getState()"]]
        ])
        guard case .toolUse(let tool) = try #require(events.first) else {
            Issue.record("Expected a browser tool call")
            return
        }
        #expect(tool.id == "browser")
        #expect(ToolPresentation(tool: tool, projectPath: "/tmp").label == "Browser · Checking settings")
        #expect(tool.input.contains("await cua.getState()"))
    }

    @Test func keepsLegacyCallsAndTheirFailureState() throws {
        let started = StreamEvent.codexEvents([
            "type": "item.started", "item": ["id": "legacy", "type": "mcp_tool_call",
                "server": "cua_repl", "tool": "js"]
        ])
        guard case .toolUse(let tool) = try #require(started.first) else {
            Issue.record("Expected a legacy browser call")
            return
        }
        #expect(BrowserToolCall(tool: tool)?.title == "Browser interaction")
        #expect(ActivitySpine.summary([ToolNode(tool: tool)]) == "1 CALL · BROWSER")
        let completed = StreamEvent.codexEvents([
            "type": "item.completed", "item": ["id": "legacy", "type": "mcp_tool_call",
                "server": "cua_repl", "tool": "js", "status": "failed"]
        ])
        guard case .toolResult(let id, _, let isError, _) = try #require(completed.first) else {
            Issue.record("Expected the browser result")
            return
        }
        #expect(id == tool.id)
        #expect(isError)
    }
}
