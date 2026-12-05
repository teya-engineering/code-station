import Foundation
import Testing
@testable import MenuBarApp

// Claude Code refuses a server name outside letters, numbers, hyphens and underscores,
// so the app holds every name to that before it reaches an agent.
@MainActor
struct ServerNameTests {
    private let scratch = ScratchDirectory(prefix: "server-name")

    private func store(_ json: String = #"{ "mcpServers": {} }"#) throws -> ConfigStore {
        let file = scratch.path("config.json")
        try Data(json.utf8).write(to: file)
        return ConfigStore(configURL: file)
    }

    @Test func plainNamesHoldAndOthersDoNot() {
        #expect(ServerName.isValid("grafana-edge-dev"))
        #expect(ServerName.isValid("glean_default"))
        #expect(ServerName.isValid("Docs2"))
        #expect(!ServerName.isValid(""))
        #expect(!ServerName.isValid("awslabs.aws-documentation-mcp-server"))
        #expect(!ServerName.isValid("my server"))
        #expect(!ServerName.isValid("café"))
    }

    @Test func theSuggestionTurnsEachRunOfOtherCharactersIntoOneHyphen() {
        #expect(ServerName.suggestion(for: "awslabs.aws-documentation-mcp-server")
                == "awslabs-aws-documentation-mcp-server")
        #expect(ServerName.suggestion(for: "@scope/my server!") == "scope-my-server")
        #expect(ServerName.suggestion(for: "...") == "server")
    }

    @Test func anImportWithARefusedNameAddsNothingAndSaysWhatToUse() throws {
        let configs = try store()

        #expect {
            try configs.importJSON("""
            {
              "docs": { "command": "docs-server" },
              "awslabs.aws-documentation-mcp-server": { "command": "uvx" }
            }
            """)
        } throws: { error in
            let message = error.localizedDescription
            return message.contains("\"awslabs.aws-documentation-mcp-server\" can't be used")
                && message.contains("Try \"awslabs-aws-documentation-mcp-server\"")
        }
        #expect(configs.servers.isEmpty)
    }

    @Test func aFileWithARefusedNameStillLoads() throws {
        let configs = try store(#"{ "mcpServers": { "a.b": { "command": "x" } } }"#)

        #expect(configs.servers.map(\.name) == ["a.b"])
        #expect(configs.servers.first?.hasValidName == false)
    }

    @Test func aRenameKeepsTheServerAndMovesTheSelection() throws {
        let configs = try store(#"{ "mcpServers": { "a.b": { "command": "x", "args": ["--y"] } } }"#)
        configs.selectedID = "a.b"

        try configs.rename("a.b", to: " a-b ")

        let server = try #require(configs.servers.first)
        #expect(configs.servers.count == 1)
        #expect(server.name == "a-b")
        #expect(server.command == "x")
        #expect(server.args == ["--y"])
        #expect(configs.selectedID == "a-b")
        let written = try String(contentsOf: configs.configURL, encoding: .utf8)
        #expect(written.contains("\"a-b\""))
        #expect(!written.contains("\"a.b\""))
    }

    @Test func aRenameToARefusedOrTakenNameIsRefused() throws {
        let configs = try store("""
        { "mcpServers": { "one": { "command": "x" }, "two": { "command": "y" } } }
        """)

        #expect(throws: ImportError.self) { try configs.rename("one", to: "one.v2") }
        #expect(throws: ImportError.self) { try configs.rename("one", to: "two") }
        #expect(configs.servers.map(\.name) == ["one", "two"])
    }

    @Test func aRefusedNameIsLeftOutOfAgentSync() {
        let codex = CodexCodeManager()
        let refused = Server(name: "a.b", command: "x", args: [], env: [], headers: [], disabled: false)
        let plain = Server(name: "a-b", command: "x", args: [], env: [], headers: [], disabled: false)

        #expect(codex.serversNeedingSync([refused, plain]).map(\.name) == ["a-b"])
    }
}
