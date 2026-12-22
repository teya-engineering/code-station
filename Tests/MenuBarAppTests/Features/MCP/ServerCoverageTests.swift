import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The MCP page reads each agent's copy of a server, what a paste holds and what a server
// printed, and the row marks, banner, overview and Add sheet all rest on these answers.
struct ServerCoverageTests {
    @Test func aCopyIsUpToDateOnlyWhenTheAgentHoldsTheServerAsItIsHere() {
        #expect(AgentCopy.of(available: true, supported: true, registered: true, outOfSync: false) == .upToDate)
        #expect(AgentCopy.of(available: true, supported: true, registered: true, outOfSync: true) == .outOfDate)
        #expect(AgentCopy.of(available: true, supported: true, registered: false, outOfSync: false) == .notAdded)
    }

    // An entry the agent can no longer take cannot be updated, so it must not count
    // toward the copies the overview offers to update.
    @Test func anUnsupportedServerIsNeverAnUpdateWaiting() {
        #expect(AgentCopy.of(available: true, supported: false, registered: true, outOfSync: true) == .unsupported)
        #expect(AgentCopy.of(available: false, supported: true, registered: true, outOfSync: true) == .unavailable)
    }

    @Test func thePreviewListsEachServerWithHowItIsReachedAndWhatStopsIt() throws {
        let preview = try #require(ImportPreview.read("""
        {
          "mcpServers": {
            "postgres": { "command": "npx", "args": ["-y", "server-postgres", "postgresql://localhost/db"] },
            "figma": { "type": "http", "url": "https://mcp.figma.com/mcp" },
            "github": { "url": "https://example.com/mcp" },
            "bad name": { "command": "x" }
          }
        }
        """, existing: ["github"]))

        #expect(preview.found.map(\.name) == ["bad name", "figma", "github", "postgres"])
        let postgres = try #require(preview.found.first { $0.name == "postgres" })
        #expect(!postgres.remote)
        #expect(postgres.reach == "npx -y server-postgres postgresql://localhost/db")
        #expect(postgres.note == .none)
        #expect(preview.found.first { $0.name == "figma" }?.remote == true)
        #expect(preview.found.first { $0.name == "github" }?.note == .replaces)
        #expect(preview.found.first { $0.name == "bad name" }?.note == .badName)
        #expect(preview.addable.map(\.name) == ["figma", "github", "postgres"])
    }

    @Test func thePreviewHasNothingToSayForBrokenJSONOrAnUnnamedServer() {
        #expect(ImportPreview.read(#"{ "a": { "command": "x" "#, existing: []) == nil)
        #expect(ImportPreview.read(#"{ "command": "npx", "args": [] }"#, existing: []) == nil)
        #expect(ImportPreview.read(#"{ "mcpServers": {} }"#, existing: []) == nil)
    }

    @Test func theFaultLineSkipsTraceFramesAndTheExitLine() {
        let log = """
        Starting filesystem server
        Error: ENOENT: no such file or directory, stat '/Users/me/Developmnt'
            at Object.statSync (node:fs:1658:3)
        Exited with code 1
        """
        #expect(ServerOutput.faultLine(in: log)
                == "Error: ENOENT: no such file or directory, stat '/Users/me/Developmnt'")
        #expect(ServerOutput.faultLine(in: "Serving at http://localhost:8000/mcp\n") == nil)
    }

    @Test func theLastLineIgnoresTrailingBlankLines() {
        #expect(ServerOutput.lastLine(in: "one\ntwo  \n\n   \n") == "two")
        #expect(ServerOutput.lastLine(in: "") == nil)
    }

    @Test func uptimeReadsInTheLargestUnitsThatFit() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(ServerOutput.uptime(from: start, to: start.addingTimeInterval(42)) == "for 42s")
        #expect(ServerOutput.uptime(from: start, to: start.addingTimeInterval(3 * 60 + 5)) == "for 3 min")
        #expect(ServerOutput.uptime(from: start, to: start.addingTimeInterval(2 * 3600 + 14 * 60)) == "for 2 h 14 min")
        #expect(ServerOutput.uptime(from: start, to: start.addingTimeInterval(3600)) == "for 1 h")
    }
}
