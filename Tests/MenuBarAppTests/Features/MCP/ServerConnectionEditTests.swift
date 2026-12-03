import Foundation
import Testing
@testable import MenuBarApp

// A remote server's address and headers are edited in place, so what reaches the file
// has to be something an agent can use, and an edit must land on the right list.
@MainActor
struct ServerConnectionEditTests {
    private let scratch = ScratchDirectory(prefix: "server-connection-edit")

    private func store(_ json: String) throws -> (ConfigStore, URL) {
        let file = scratch.path("config.json")
        try Data(json.utf8).write(to: file)
        return (ConfigStore(configURL: file), file)
    }

    private let remote = #"{ "mcpServers": { "cloud": { "type": "http", "url": "http://127.0.0.1:8080" } } }"#

    @Test func aNewAddressIsWrittenAndReadBack() throws {
        let (configs, file) = try store(remote)

        try configs.setURL("  https://mcp.example.com/  ", for: "cloud")

        #expect(ConfigStore(configURL: file).servers.first?.url == "https://mcp.example.com/")
    }

    @Test(arguments: ["", "mcp.example.com", "ftp://mcp.example.com", "https://", "https://mcp example.com"])
    func anAddressNoAgentCouldReachIsTurnedAway(_ text: String) throws {
        let (configs, file) = try store(remote)
        let before = try Data(contentsOf: file)

        #expect(throws: ImportError.self) { try configs.setURL(text, for: "cloud") }

        #expect(configs.servers.first?.url == "http://127.0.0.1:8080")
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func aLocalServerHasNoAddressToSet() throws {
        let (configs, _) = try store(#"{ "mcpServers": { "local": { "command": "node" } } }"#)

        try configs.setURL("https://mcp.example.com", for: "local")

        #expect(configs.servers.first?.url == nil)
        #expect(configs.servers.first?.isRemote == false)
    }

    @Test func aRemoteServersVariablesAreItsHeaders() throws {
        let (configs, file) = try store(remote)

        configs.addBlankVar(to: "cloud")
        let added = try #require(configs.servers.first?.headers.first)
        configs.keyBinding(added.id, in: "cloud").wrappedValue = "X-Team"
        configs.valueBinding(added.id, in: "cloud").wrappedValue = "platform"
        configs.flushPendingSave()

        let reread = try #require(ConfigStore(configURL: file).servers.first)
        #expect(EnvVar.values(reread.headers) == ["X-Team": "platform"])
        #expect(reread.env.isEmpty)

        let header = try #require(configs.servers.first?.headers.first)
        configs.removeVar(header.id, from: "cloud")
        #expect(ConfigStore(configURL: file).servers.first?.headers.isEmpty == true)
    }

    // The sheet reads the file again when it opens, which only helps if a load takes a
    // change made by something else.
    @Test func loadingAgainTakesAChangeMadeOutsideTheApp() throws {
        let (configs, file) = try store(remote)

        try Data(#"{ "mcpServers": { "cloud": { "type": "http", "url": "https://mcp.example.com/" } } }"#.utf8)
            .write(to: file)
        configs.load()

        #expect(configs.servers.first?.url == "https://mcp.example.com/")
    }
}
