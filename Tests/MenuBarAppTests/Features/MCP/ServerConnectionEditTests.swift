import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// A remote server's address and headers are edited in place, so what reaches the file
// has to be something an agent can use, and an edit must land on the right list.
@MainActor
struct ServerConnectionEditTests {
    private let scratch = ScratchDirectory(prefix: "server-connection-edit")

    private func store(_ json: String, files: PersistentFileClient = .live) throws -> (ConfigStore, URL) {
        let file = scratch.path("config.json")
        try Data(json.utf8).write(to: file)
        return (ConfigStore(configURL: file, files: files), file)
    }

    private func headers(of configs: ConfigStore) -> [EnvVar] {
        configs.servers.first?.headers ?? []
    }

    private let remote = #"{ "mcpServers": { "cloud": { "type": "http", "url": "http://127.0.0.1:8080" } } }"#

    @Test func aNewAddressIsWrittenAndReadBack() throws {
        let (configs, file) = try store(remote)

        try configs.setConnection(url: "  https://mcp.example.com/  ", variables: [], for: "cloud")

        #expect(ConfigStore(configURL: file).servers.first?.url == "https://mcp.example.com/")
    }

    @Test(arguments: ["", "mcp.example.com", "ftp://mcp.example.com", "https://", "https://mcp example.com"])
    func anAddressNoAgentCouldReachIsTurnedAway(_ text: String) throws {
        let (configs, file) = try store(remote)
        let before = try Data(contentsOf: file)

        #expect(throws: ImportError.self) {
            try configs.setConnection(url: text, variables: [EnvVar(key: "X-Team", value: "platform")],
                                      for: "cloud")
        }

        #expect(configs.servers.first?.url == "http://127.0.0.1:8080")
        #expect(headers(of: configs).isEmpty)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func aLocalServerHasNoAddressToSet() throws {
        let (configs, _) = try store(#"{ "mcpServers": { "local": { "command": "node" } } }"#)

        try configs.setConnection(url: "https://mcp.example.com",
                                  variables: [EnvVar(key: "LOG_LEVEL", value: "debug")], for: "local")

        #expect(configs.servers.first?.url == nil)
        #expect(configs.servers.first?.isRemote == false)
        #expect(EnvVar.values(configs.servers.first?.env ?? []) == ["LOG_LEVEL": "debug"])
    }

    @Test func aRemoteServersVariablesAreItsHeaders() throws {
        let (configs, file) = try store(remote)

        try configs.setConnection(url: nil, variables: [EnvVar(key: "X-Team", value: "platform"),
                                                        EnvVar(key: "", value: "never named")],
                                  for: "cloud")

        let reread = try #require(ConfigStore(configURL: file).servers.first)
        #expect(EnvVar.values(reread.headers) == ["X-Team": "platform"])
        #expect(reread.url == "http://127.0.0.1:8080")
        #expect(reread.env.isEmpty)

        let header = try #require(headers(of: configs).first)
        configs.removeVar(header.id, from: "cloud")
        #expect(ConfigStore(configURL: file).servers.first?.headers.isEmpty == true)
    }

    // The edit stays open when the write fails, so what is on screen must still match
    // the file rather than show a change that was never saved.
    @Test func aFailedWriteIsRolledBackAndReported() throws {
        let files = PersistentFileClient(readIfPresent: { try PersistentFile.readIfPresent($0) },
                                         write: { _, _ in throw CocoaError(.fileWriteNoPermission) },
                                         removeIfPresent: { try PersistentFile.removeIfPresent($0) })
        let (configs, _) = try store(remote, files: files)

        #expect(throws: ImportError.self) {
            try configs.setConnection(url: "https://mcp.example.com/",
                                      variables: [EnvVar(key: "Authorization", value: "Bearer x")],
                                      for: "cloud")
        }

        #expect(configs.servers.first?.url == "http://127.0.0.1:8080")
        #expect(headers(of: configs).isEmpty)
        #expect(configs.saveError == nil)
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
