import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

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

    @Test func theSuggestionAvoidsANameAlreadyTaken() {
        #expect(ServerName.suggestion(for: "a.b", avoiding: ["a.b", "a-b"]) == "a-b-2")
        #expect(ServerName.suggestion(for: "a.b", avoiding: ["a.b", "a-b", "a-b-2"]) == "a-b-3")
        #expect(ServerName.suggestion(for: "a.b", avoiding: ["a.b", "other"]) == "a-b")
    }

    @Test func aPasteNamesTheSameRefusedKeyWhateverItsOrder() {
        let message = ServerName.firstProblem(in: ["z.one", "a.two", "plain"])

        #expect(message?.contains("\"a.two\" can't be used") == true)
        #expect(ServerName.firstProblem(in: ["a.two", "z.one"]) == message)
        #expect(ServerName.firstProblem(in: ["plain"]) == nil)
    }

    @Test func anImportOffersANameNoOtherServerHas() throws {
        let configs = try store(#"{ "mcpServers": { "a-b": { "command": "x" } } }"#)

        #expect {
            try configs.importJSON(#"{ "a.b": { "command": "y" } }"#)
        } throws: { error in
            error.localizedDescription.contains("Try \"a-b-2\"")
        }
    }

    @Test func aRenameKeepsTheServerSwitchedOffInASession() {
        var settings = SessionSettings(
            allowedMCPServerNames: ["prod-db", "docs"],
            disabledMCPServers: [DisabledMCPServer(name: "prod-db", transport: .stdio),
                                 DisabledMCPServer(name: "docs", transport: .streamableHTTP)],
            disabledMCPServerNames: ["prod-db"])

        settings.renameMCPServer("prod-db", to: "prod-db-ro")

        #expect(settings.allowedMCPServerNames == ["prod-db-ro", "docs"])
        #expect(settings.disabledMCPServers == [DisabledMCPServer(name: "prod-db-ro", transport: .stdio),
                                                DisabledMCPServer(name: "docs", transport: .streamableHTTP)])
        #expect(settings.disabledMCPServerNames == ["prod-db-ro"])
    }

    @Test func aRenameCarriesTheLogAndLeavesNothingUnderTheOldName() {
        let processes = ProcessManager()
        processes.clearLog("a.b")

        processes.rename("a.b", to: "a-b")

        #expect(processes.logs["a-b"] == "")
        #expect(processes.logs["a.b"] == nil)
    }

    @Test func aRefusedNameIsLeftOutOfAgentSync() {
        let codex = CodexCodeManager()
        let refused = Server(name: "a.b", command: "x", args: [], env: [], headers: [], disabled: false)
        let plain = Server(name: "a-b", command: "x", args: [], env: [], headers: [], disabled: false)

        #expect(codex.serversNeedingSync([refused, plain]).map(\.name) == ["a-b"])
    }
}
