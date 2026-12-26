import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct AddGrafanaServerTests {
    private let scratch = ScratchDirectory(prefix: "add-grafana-server")

    private func store(_ json: String = #"{ "mcpServers": {} }"#) throws -> (ConfigStore, URL) {
        let file = scratch.path("config.json")
        try Data(json.utf8).write(to: file)
        return (ConfigStore(configURL: file), file)
    }

    @Test func buildsTheSameLaunchForEveryInstance() throws {
        let (configs, file) = try store()

        let id = try configs.addGrafana(scope: " non-platform ", environment: "dev",
                                        url: "https://grafana.example.com", token: "secret")

        #expect(id == "grafana-non-platform-dev")
        let server = try #require(ConfigStore(configURL: file).servers.first)
        #expect(server.name == "grafana-non-platform-dev")
        #expect(server.command == "mcp-grafana")
        #expect(server.isGrafana)
        #expect(server.grafanaEnvironment == "dev")
        #expect(EnvVar.values(server.env) == ["GRAFANA_URL": "https://grafana.example.com",
                                              "GRAFANA_SERVICE_ACCOUNT_TOKEN": "secret"])
        #expect(configs.selectedID == id)
    }

    // The environment is read back as the part after the last hyphen, so one with a
    // hyphen of its own would come back as something else.
    @Test func refusesAnEnvironmentThatWouldNotReadBack() throws {
        let (configs, _) = try store()

        #expect(throws: ImportError.self) {
            try configs.addGrafana(scope: "edge", environment: "eu-prd",
                                   url: "https://grafana.example.com", token: "secret")
        }
        #expect(configs.servers.isEmpty)
    }

    @Test func refusesAMissingTokenOrAnAddressThatIsNotOne() throws {
        let (configs, _) = try store()

        #expect(throws: ImportError.self) {
            try configs.addGrafana(scope: "edge", environment: "prd",
                                   url: "grafana.example.com", token: "secret")
        }
        #expect(throws: ImportError.self) {
            try configs.addGrafana(scope: "edge", environment: "prd",
                                   url: "https://grafana.example.com", token: "  ")
        }
        #expect(configs.servers.isEmpty)
    }

    @Test func neverReplacesAServerYouAlreadyHave() throws {
        let (configs, _) = try store("""
        { "mcpServers": { "grafana-edge-prd": { "command": "mcp-grafana",
          "env": { "GRAFANA_URL": "https://old.example.com" } } } }
        """)

        #expect(throws: ImportError.self) {
            try configs.addGrafana(scope: "edge", environment: "prd",
                                   url: "https://new.example.com", token: "secret")
        }
        #expect(EnvVar.values(configs.servers[0].env)["GRAFANA_URL"] == "https://old.example.com")
    }

    // Older files tag each server with an environment the app no longer reads.
    @Test func anOldEnvironmentKeyLoadsAndIsDroppedOnSave() throws {
        let (configs, file) = try store("""
        { "mcpServers": { "docs": { "command": "docs-server", "environment": "prd" } } }
        """)

        #expect(configs.servers.map(\.name) == ["docs"])
        #expect(configs.save())
        let written = try String(contentsOf: file, encoding: .utf8)
        #expect(!written.contains("environment"))
    }
}
