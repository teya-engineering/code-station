import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The tag decides which diagnoses can reach a server, so what it survives matters as much
// as what it says.
@MainActor
struct ServerEnvironmentTests {
    private let scratch = ScratchDirectory(prefix: "server-environment")

    private func store(_ json: String) throws -> (ConfigStore, URL) {
        let file = scratch.path("config.json")
        try Data(json.utf8).write(to: file)
        return (ConfigStore(configURL: file), file)
    }

    @Test func aFileWrittenBeforeTagsReadsTheEnvironmentOutOfTheName() throws {
        let (configs, _) = try store("""
        {
          "mcpServers": {
            "grafana-platform-prd": { "command": "mcp-grafana" },
            "grafana-shared-shared": { "command": "mcp-grafana" },
            "node_repl": { "command": "node" }
          }
        }
        """)

        #expect(configs.servers.map(\.environmentTag) == ["prd", "shared", ""])
        #expect(configs.servers.map(\.deployEnvironment) == ["prd", "shared", nil])
    }

    // "Any" is an answer rather than a missing one, so a Grafana server deliberately left
    // open must not have the naming convention put it back in one environment.
    @Test func anEmptyTagSurvivesBeingWrittenAndReadBack() throws {
        let (configs, file) = try store(#"{ "mcpServers": { "grafana-cde-prd": { "command": "mcp-grafana" } } }"#)

        configs.setEnvironment("", for: "grafana-cde-prd")

        #expect(ConfigStore(configURL: file).servers.map(\.environmentTag) == [""])
    }

    @Test func aTaggedFileIsTheOnlyThingThatDecides() throws {
        let (configs, _) = try store("""
        {
          "mcpServers": {
            "grafana-platform-prd": { "command": "mcp-grafana", "environment": "dev" }
          }
        }
        """)

        #expect(configs.servers.map(\.environmentTag) == ["dev"])
    }

    @Test func pastedServersTakeTheChosenEnvironmentUnlessTheyNameOne() throws {
        let (configs, _) = try store(#"{ "mcpServers": {} }"#)

        try configs.importJSON("""
        {
          "docs": { "command": "docs-server" },
          "grafana-edge-dev": { "command": "mcp-grafana" },
          "billing": { "command": "billing", "environment": "prd" }
        }
        """, environment: "")

        let tags = Dictionary(uniqueKeysWithValues:
            configs.servers.map { ($0.name, $0.environmentTag) })
        #expect(tags == ["docs": "", "grafana-edge-dev": "", "billing": "prd"])
    }

    @Test func thePickerOffersEveryEnvironmentAndAnAnyChoice() {
        #expect(ServerEnvironmentChoice.all().map(\.title) == ["Any", "Staging", "Production"])
        #expect(ServerEnvironmentChoice.all().map(\.tag) == ["", "staging", "production"])
        #expect(ServerEnvironmentChoice.title(for: "production") == "Production")
        #expect(ServerEnvironmentChoice.title(for: "") == "Any")
    }

    // A server tagged for something the app does not name has to keep saying so, or the
    // picker would quietly report it as belonging everywhere.
    @Test func aTagNothingNamesStaysOnThePicker() {
        #expect(ServerEnvironmentChoice.all(including: "sbx").map(\.tag)
            == ["", "staging", "production", "sbx"])
        #expect(ServerEnvironmentChoice.title(for: "sbx") == "sbx")
    }
}
