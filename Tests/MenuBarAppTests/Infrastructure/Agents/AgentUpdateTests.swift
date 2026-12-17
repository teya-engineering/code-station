import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct AgentUpdatePlanTests {
    @Test(arguments: AgentKind.allCases)
    func nativeUpdatesUseTheSameExecutable(agent: AgentKind) throws {
        let path = "/Users/test/Tools With Spaces/\(agent.command)"
        let plan = try #require(AgentUpdatePlan.make(for: agent, path: path, resolvedPath: path))
        #expect(plan.executable == path)
        #expect(plan.arguments == [agent == .opencode ? "upgrade" : "update"])
        #expect(plan.command.contains(path.shellQuoted))
        #expect(plan.releaseURL.scheme == "https")
    }

    @Test func homebrewUsesTheOwningPrefixAndPackage() throws {
        let fixtures: [(AgentKind, String, String, String)] = [
            (.claudeCode, "Caskroom", "claude-code@latest", "cask"),
            (.codex, "Caskroom", "codex", "cask"),
            (.copilot, "Caskroom", "copilot-cli", "cask"),
            (.kiro, "Caskroom", "kiro-cli", "cask"),
            (.opencode, "Cellar", "opencode-v2", "formula"),
        ]
        for (agent, directory, package, kind) in fixtures {
            let plan = try #require(AgentUpdatePlan.make(
                for: agent, path: "/opt/homebrew/bin/\(agent.command)",
                resolvedPath: "/opt/homebrew/\(directory)/\(package)/1.0/bin/\(agent.command)",
                resolve: { $0 == "/opt/homebrew/bin/brew" ? $0 : nil }))
            #expect(plan.executable == "/opt/homebrew/bin/brew")
            #expect(plan.arguments == ["upgrade", "--\(kind)", package])
            #expect(plan.method == "Homebrew")
        }
    }

    @Test func npmKeepsTheInstalledPrefixAndPackage() throws {
        let plan = try #require(AgentUpdatePlan.make(
            for: .codex, path: "/custom/bin/codex",
            resolvedPath: "/custom/lib/node_modules/@openai/codex/bin/codex.js",
            resolve: { $0 == "/custom/bin/npm" ? $0 : nil }))
        #expect(plan.executable == "/custom/bin/npm")
        #expect(plan.arguments == ["install", "--global", "--prefix", "/custom", "@openai/codex@latest"])
        #expect(plan.releaseURL.absoluteString == "https://registry.npmjs.org/@openai/codex/latest")
    }

    @Test func claudeStableChannelIsPreserved() throws {
        let plan = try #require(AgentUpdatePlan.make(
            for: .claudeCode, path: "/bin/claude", resolvedPath: "/native/claude", claudeChannel: "stable"))
        #expect(plan.releaseURL.lastPathComponent == "stable")
    }

    @Test func homebrewCanUpdateAnAgentInsideItsOwnCaskBundle() throws {
        let plan = try #require(AgentUpdatePlan.make(
            for: .kiro, path: "/opt/homebrew/bin/kiro-cli",
            resolvedPath: "/opt/homebrew/Caskroom/kiro-cli/3.5.0/Kiro.app/Contents/MacOS/kiro-cli",
            resolve: { $0 }))
        #expect(plan.arguments == ["upgrade", "--cask", "kiro-cli"])
    }

    @Test func aBundledOrUnrecognisedPackageIsNotOverwritten() {
        for path in ["/Applications/ChatGPT.app/Contents/Resources/codex",
                     "/custom/node_modules/@openai/codex/bin/codex",
                     "/opt/homebrew/Cellar/unrelated/1/bin/codex"] {
            #expect(AgentUpdatePlan.make(for: .codex, path: path, resolvedPath: path, resolve: { $0 }) == nil)
        }
    }

    @Test func releaseFormatsAreReadWithoutOfferingDraftsOrPrereleases() {
        for json in [#"{"tag_name":"rust-v0.177.4","draft":false,"prerelease":false}"#,
                     #"{"version":"0.177.4"}"#,
                     #"{"versions":{"stable":"0.177.4"}}"#] {
            #expect(AgentReleaseReader.version(from: Data(json.utf8)) == "0.177.4")
        }
        for json in [#"{"tag_name":"v0.178.0","prerelease":true}"#,
                     #"{"version":"0.178.0","draft":true}"#,
                     #"{"version":"latest"}"#, "{}", "not json"] {
            #expect(AgentReleaseReader.version(from: Data(json.utf8)) == nil)
        }
    }
}

@MainActor
struct AgentUpdateTests {
    private let path = "/test/codex"

    private func plan(_ agent: AgentKind, _ path: String) -> AgentUpdatePlan? {
        AgentUpdatePlan.make(for: agent, path: path, resolvedPath: path)
    }

    @Test func aNewerReleaseMarksTheCLIOutOfDateEvenWhenItMeetsTheSessionMinimum() async {
        let update = AgentUpdate(.codex, release: { _ in "0.177.4" }, makePlan: plan)
        await update.check(path: path, installedVersion: "0.153.4")
        #expect(!update.isUnsupported)
        #expect(update.hasUpdate)
        #expect(update.isOutOfDate)
        #expect(update.announcements == 0)
    }

    @Test func currentAndNewerDevelopmentVersionsAreNeverDowngraded() async {
        for installed in ["0.177.4", "0.178.0-alpha.1"] {
            let update = AgentUpdate(.codex, release: { _ in "0.177.4" }, makePlan: plan)
            await update.check(path: path, installedVersion: installed)
            #expect(!update.hasUpdate)
            #expect(!update.isOutOfDate)
        }
    }

    @Test func successfulChecksWaitUntilForcedOrTheInstallationChanges() async {
        let calls = Counter()
        let update = AgentUpdate(.codex, release: { _ in await calls.increment(); return "0.177.4" }, makePlan: plan)
        await update.check(path: path, installedVersion: "0.153.4")
        await update.check(path: path, installedVersion: "0.153.4")
        #expect(await calls.value == 1)
        await update.check(path: path, installedVersion: "0.153.4", force: true)
        #expect(await calls.value == 2)
        #expect(update.announcements == 1)
        await update.check(path: "/other/codex", installedVersion: "0.177.4")
        #expect(await calls.value == 3)
        #expect(!update.hasUpdate)
    }

    @Test func anOfflineCheckDoesNotClaimTheCLIIsCurrent() async {
        let update = AgentUpdate(.codex, release: { _ in throw URLError(.notConnectedToInternet) }, makePlan: plan)
        await update.check(path: path, installedVersion: "0.153.4")
        #expect(update.phase == .failed)
        #expect(update.latestVersion == nil)
        #expect(update.checkedAt == nil)
        #expect(update.problem != nil)
        #expect(!update.isOutOfDate)
    }

    @Test func anUnreadableInstalledVersionDoesNotLookCurrent() async {
        let update = AgentUpdate(.codex, release: { _ in "0.177.4" }, makePlan: plan)
        await update.check(path: path, installedVersion: nil)
        #expect(update.phase == .failed)
        #expect(update.latestVersion == nil)
        #expect(!update.isOutOfDate)
    }

    @Test func anUnsupportedCLIIsOutOfDateEvenWhenTheReleaseServiceIsDown() async {
        let update = AgentUpdate(.codex, release: { _ in throw URLError(.notConnectedToInternet) }, makePlan: plan)
        await update.check(path: path, installedVersion: "0.140.0")
        #expect(update.isUnsupported)
        #expect(update.isOutOfDate)
    }

    private actor Counter {
        var value = 0
        func increment() { value += 1 }
    }
}
