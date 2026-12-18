import Testing
@testable import MenuBarApp
@testable import StationCore

// Each CLI prints its version in words of its own, and the Agents pane shows only the
// number.
@MainActor
struct AgentInfoTests {
    @Test func keepsTheNumberFromEachVersionLine() {
        #expect(AgentInfo.version(in: "2.1.220 (Claude Code)", of: .claudeCode) == "2.1.220")
        #expect(AgentInfo.version(in: "codex-cli 0.52.0", of: .codex) == "0.52.0")
        #expect(AgentInfo.version(in: "codex-cli 0.177.4\nAn update is available.", of: .codex) == "0.177.4")
        #expect(AgentInfo.version(in: "GitHub Copilot CLI 1.0.83.\nRun copilot update to check for updates.",
                                  of: .copilot) == "1.0.83")
        #expect(AgentInfo.version(in: "kiro-cli 3.5.0\nanother line", of: .kiro) == "3.5.0")
        #expect(AgentInfo.version(in: "v1.2.3", of: .opencode) == "1.2.3")
    }

    @Test func anAgentNotLookedUpYetSaysNothingAboutItsSignIn() {
        let info = AgentInfo(.copilot)
        #expect(info.path == nil)
        #expect(info.signedIn == nil)
        #expect(info.readiness == .notInstalled)
    }
}
