import Foundation
import Testing
@testable import MenuBarApp

// The advisor a Claude Code session consults: what each choice sends, how the app
// default is followed, and how a refused advisor is dropped without stranding the turn.
struct AdvisorLaunchTests {
    private func launch(_ session: String?, appDefault: String? = nil,
                        agent: AgentKind = .claudeCode,
                        withoutAdvisor: Bool = false) -> AgentLaunchConfiguration {
        AgentLaunchConfiguration(agent: agent,
                                 settings: SessionSettings(advisorModel: session),
                                 defaults: SessionSettings(advisorModel: appDefault),
                                 withoutAdvisor: withoutAdvisor)
    }

    private func flag(_ configuration: AgentLaunchConfiguration) -> String? {
        let arguments = configuration.arguments
        guard let index = arguments.firstIndex(of: "--advisor") else { return nil }
        return arguments[index + 1]
    }

    @Test func nothingIsSentWhenNothingWasPicked() {
        let configuration = launch(nil)
        #expect(flag(configuration) == nil)
        #expect(configuration.environmentChanges.set.isEmpty)
        #expect(configuration.environmentChanges.remove.isEmpty)
    }

    @Test func followingClaudeCodeLeavesTheLaunchAlone() {
        let configuration = launch(AdvisorChoice.claudeSetting)
        #expect(flag(configuration) == nil)
        #expect(configuration.environmentChanges.set.isEmpty)
        #expect(configuration.environmentChanges.remove.isEmpty)
    }

    @Test func aNamedModelIsAFlagAndClearsAnInheritedOff() {
        let configuration = launch("opus")
        #expect(flag(configuration) == "opus")
        #expect(configuration.environmentChanges.remove == [AdvisorChoice.disablingVariable])
        #expect(configuration.environmentChanges.set.isEmpty)
    }

    @Test func offIsTheVariableAndNoFlag() {
        let configuration = launch(AdvisorChoice.off)
        #expect(flag(configuration) == nil)
        #expect(configuration.environmentChanges.set == [AdvisorChoice.disablingVariable: "1"])
    }

    @Test func theSessionWinsOverTheAppDefault() {
        #expect(flag(launch("sonnet", appDefault: "opus")) == "sonnet")
        #expect(flag(launch(AdvisorChoice.off, appDefault: "opus")) == nil)
        #expect(flag(launch(AdvisorChoice.claudeSetting, appDefault: "opus")) == nil)
    }

    @Test func aSessionWithNoChoiceFollowsTheAppDefault() {
        #expect(flag(launch(nil, appDefault: "fable")) == "fable")
        #expect(launch(nil, appDefault: AdvisorChoice.off).environmentChanges.set
            == [AdvisorChoice.disablingVariable: "1"])
    }

    @Test func otherAgentsGetNeitherFlagNorVariable() {
        for agent in AgentKind.allCases where !agent.takesAdvisor {
            let configuration = launch("opus", appDefault: AdvisorChoice.off, agent: agent)
            #expect(!configuration.arguments.contains("--advisor"))
            #expect(configuration.environmentChanges.set.isEmpty)
            #expect(configuration.environmentChanges.remove.isEmpty)
        }
    }

    // Leaving the flag off alone would let Claude Code fall back to the advisor saved in
    // its own settings, which may be the very one that was refused.
    @Test func goingWithoutANamedAdvisorSwitchesItOff() {
        let configuration = launch("fable", withoutAdvisor: true)
        #expect(flag(configuration) == nil)
        #expect(configuration.environmentChanges.set == [AdvisorChoice.disablingVariable: "1"])
        #expect(configuration.droppedAdvisor == "fable")
    }

    @Test func goingWithoutLeavesTheOtherChoicesAlone() {
        #expect(launch(AdvisorChoice.claudeSetting, withoutAdvisor: true).environmentChanges.set.isEmpty)
        #expect(launch(nil, withoutAdvisor: true).droppedAdvisor == nil)
    }

    @Test func aPickMadeBeforeTheModelChangedIsStillSent() {
        let configuration = AgentLaunchConfiguration(
            settings: SessionSettings(model: "opus", advisorModel: "sonnet"), defaults: SessionSettings())
        #expect(AdvisorChoice.isNeverAttached(advisor: "sonnet", to: "opus"))
        #expect(flag(configuration) == "sonnet")
    }

    @Test func anAdvisorBelowTheSessionsModelIsNeverAttached() {
        #expect(AdvisorChoice.isNeverAttached(advisor: "sonnet", to: "fable"))
        #expect(AdvisorChoice.isNeverAttached(advisor: "opus", to: "fable"))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "fable", to: "fable"))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "fable", to: "opus"))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "sonnet", to: "sonnet"))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "opus", to: "haiku"))
    }

    @Test func aFullModelIdRanksLikeItsAlias() {
        #expect(AdvisorChoice.isNeverAttached(advisor: "sonnet", to: "claude-fable-5-2"))
        #expect(AdvisorChoice.isNeverAttached(advisor: "claude-sonnet-5-5", to: "claude-opus-5-5[1m]"))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "claude-opus-5-5", to: "claude-sonnet-5-5"))
    }

    @Test func aModelThatIsNotKnownIsNeverJudged() {
        #expect(!AdvisorChoice.isNeverAttached(advisor: "sonnet", to: nil))
        #expect(!AdvisorChoice.isNeverAttached(advisor: "sonnet", to: "some-new-model"))
    }

    @Test func claudeCodesWarningNamesThePair() throws {
        let line = #""sonnet" cannot advise "claude-fable-5-2" (the advisor must be at least as capable as the main model). The advisor will not be used for the main model."#
        let pair = try #require(AdvisorChoice.unusedPair(in: "something else\n" + line))
        #expect(pair.advisor == "sonnet")
        #expect(pair.model == "claude-fable-5-2")
        #expect(AdvisorChoice.unusedPair(in: "Warning: slow network") == nil)
    }

    @Test func unknownWordsAreNotChoices() {
        #expect(AdvisorChoice.valid("haiku") == nil)
        #expect(AdvisorChoice.valid("") == nil)
        #expect(AdvisorChoice.valid("claude-opus-5-5") == "claude-opus-5-5")
        #expect(AdvisorChoice.resolved("nonsense") == .claudeSetting)
    }

    @Test func refusalsAreReadOffWhatClaudeCodePrints() {
        #expect(AdvisorChoice.Refusal(in: #"Error: The model "claude-haiku-4-5" cannot be used as an advisor."#) == .advisor)
        #expect(AdvisorChoice.Refusal(in: #"Error: The model "claude-3-5-haiku" does not support the advisor tool."#) == .mainModel)
        #expect(AdvisorChoice.Refusal(in: "error: unknown option '--advisor'") == .unknownFlag)
        #expect(AdvisorChoice.Refusal(in: "error: unknown option '--prompt-suggestions'") == nil)
        #expect(AdvisorChoice.Refusal(in: "the CLI fell over") == nil)
    }

    @Test func theAdvisorVersionIsKeptApartFromTheMinimum() {
        #expect(AgentKind.claudeCode.isTooOldForAdvisor("2.1.259") == true)
        #expect(AgentKind.claudeCode.isTooOldForAdvisor("2.1.260") == false)
        #expect(AgentKind.claudeCode.isTooOldForAdvisor("2.1.336") == false)
        #expect(AgentKind.claudeCode.isTooOldForAdvisor("unknown") == nil)
        #expect(AgentKind.claudeCode.isOutdated("2.1.200") == false)
        #expect(AgentKind.codex.isTooOldForAdvisor("0.1.0") == nil)
    }

    // MARK: - Saving

    @Test func sessionsSavedBeforeTheAdvisorStillDecode() throws {
        let settings = try JSONDecoder().decode(SessionSettings.self,
                                                from: Data(#"{"model":"sonnet"}"#.utf8))
        #expect(settings.advisorModel == nil)
    }

    @Test func theChoiceRoundTrips() throws {
        for value in ["opus", AdvisorChoice.off, AdvisorChoice.claudeSetting] {
            let settings = SessionSettings(advisorModel: value)
            let decoded = try JSONDecoder().decode(SessionSettings.self,
                                                   from: JSONEncoder().encode(settings))
            #expect(decoded.advisorModel == value)
        }
    }

    @Test func theAppDefaultRoundTrips() {
        let preferences = TestPreferences()
        for value in ["fable", AdvisorChoice.off, AdvisorChoice.claudeSetting] {
            Preferences.setSessionDefaults(SessionSettings(advisorModel: value), for: .claudeCode,
                                           in: preferences.store)
            #expect(Preferences.sessionDefaults(for: .claudeCode, in: preferences.store).advisorModel == value)
        }
    }
}

// A one-off question has nowhere to show a consultation, so it goes without one, and
// keeps the rest of the environment, the login included.
struct AdvisorOneShotTests {
    @Test func aOneOffRunSwitchesTheAdvisorOffAndKeepsTheRest() async throws {
        let scratch = ScratchDirectory(prefix: "advisor-one-shot")
        defer { try? FileManager.default.removeItem(at: scratch.url) }
        let executable = scratch.path("claude-fixture")
        try FixtureCLI.write("""
        printf '{"type":"result","is_error":false,"result":"%s %s %s"}\\n' "$HOME" "$KEPT" "${CLAUDE_CODE_DISABLE_ADVISOR_TOOL-unset}"
        """, to: executable)
        let answer = await OneShotAgent.ask(
            agent: .claudeCode, at: executable.path, searchPath: "/usr/bin:/bin",
            workingDirectory: scratch.url.path, prompt: "Suggest the next step",
            environment: ["HOME": "/home-placeholder", "KEPT": "yes"],
            timeout: .seconds(20), purpose: "test")
        #expect(answer == "/home-placeholder yes 1")
    }
}

// What the app remembers about which advisors Claude Code will take.
@MainActor
struct AdvisorCatalogTests {
    private let preferences = TestPreferences()

    private func catalog(version: String? = nil, reads: String? = nil) -> AgentCatalog {
        AgentCatalog(paths: [.claudeCode: "/claude"],
                     versions: version.map { [.claudeCode: $0] } ?? [:],
                     preferences: preferences.store,
                     readsVersion: { _, _ in reads.map { "\($0) (Claude Code)" } })
    }

    @Test func anUnreadVersionCountsAsSupported() {
        #expect(catalog().advisorSupport(for: .claudeCode) == .supported)
        #expect(catalog().advisorTooOldNote(for: .claudeCode) == nil)
    }

    @Test func anOldVersionIsTooOldAndSaysSo() throws {
        let old = catalog(version: "2.1.154")
        #expect(old.advisorSupport(for: .claudeCode) == .tooOld(installed: "2.1.154"))
        let note = try #require(old.advisorTooOldNote(for: .claudeCode))
        #expect(note.contains("2.1.260"))
        #expect(note.contains("2.1.154"))
    }

    @Test func readingANewerVersionUngreysTheAdvisor() async {
        let updated = catalog(version: "2.1.154", reads: "2.1.336")
        await updated.readVersion(of: .claudeCode, force: true)
        #expect(updated.installedVersion(of: .claudeCode) == "2.1.336")
        #expect(updated.advisorSupport(for: .claudeCode) == .supported)
    }

    @Test func aRefusalIsRememberedForItsConfigFolderOnly() {
        let memory = catalog()
        memory.noteAdvisorRefused(.advisor, advisor: "fable", mainModel: "sonnet",
                                  configFolder: nil, agent: .claudeCode)
        #expect(memory.advisorRefusal("fable", mainModel: nil, configFolder: nil) == .advisor)
        #expect(memory.advisorRefusal("fable", mainModel: "opus", configFolder: nil) == .advisor)
        #expect(memory.advisorRefusal("fable", mainModel: nil, configFolder: "/other") == nil)
        #expect(memory.advisorRefusal("opus", mainModel: nil, configFolder: nil) == nil)
    }

    @Test func aRefusalOfTheMainModelKeepsTheAdvisorForOtherModels() {
        let memory = catalog()
        memory.noteAdvisorRefused(.mainModel, advisor: "sonnet", mainModel: "opus",
                                  configFolder: nil, agent: .claudeCode)
        #expect(memory.advisorRefusal("sonnet", mainModel: "opus", configFolder: nil) == .mainModel)
        #expect(memory.advisorRefusal("sonnet", mainModel: "sonnet", configFolder: nil) == nil)
    }

    @Test func anUnknownFlagMakesTheCLITooOldForEveryAdvisor() {
        let memory = catalog(version: "2.1.300")
        memory.noteAdvisorRefused(.unknownFlag, advisor: "opus", mainModel: nil,
                                  configFolder: nil, agent: .claudeCode)
        #expect(memory.advisorSupport(for: .claudeCode) == .tooOld(installed: "2.1.300"))
    }

    @Test func anUnknownFlagNotedBeforeTheVersionOutlastsReadingIt() async {
        let memory = catalog(reads: "2.1.200")
        memory.noteAdvisorRefused(.unknownFlag, advisor: "opus", mainModel: nil,
                                  configFolder: nil, agent: .claudeCode)
        await memory.readVersion(of: .claudeCode, force: true)
        #expect(memory.advisorSupport(for: .claudeCode) == .tooOld(installed: "2.1.200"))
    }

    @Test func comingToTheFrontOnlyAsksAGreyedOutCLI() async {
        let reads = ReadCount()
        let supported = AgentCatalog(paths: [.claudeCode: "/claude"],
                                     versions: [.claudeCode: "2.1.336"],
                                     preferences: preferences.store,
                                     readsVersion: { _, _ in reads.add(); return "2.1.336 (Claude Code)" })
        await supported.readAdvisorVersions(onlyGreyedOut: true)
        #expect(reads.value == 0)

        let old = AgentCatalog(paths: [.claudeCode: "/claude"],
                               versions: [.claudeCode: "2.1.154"],
                               preferences: preferences.store,
                               readsVersion: { _, _ in reads.add(); return "2.1.336 (Claude Code)" })
        await old.readAdvisorVersions(onlyGreyedOut: true)
        #expect(reads.value == 1)
        #expect(old.advisorSupport(for: .claudeCode) == .supported)
    }

    @Test func aPickOrANewVersionForgetsRefusals() async {
        let memory = catalog(reads: "2.1.400")
        memory.noteAdvisorRefused(.advisor, advisor: "fable", mainModel: nil,
                                  configFolder: nil, agent: .claudeCode)
        memory.forgetAdvisorRefusals()
        #expect(memory.advisorRefusal("fable", mainModel: nil, configFolder: nil) == nil)

        memory.noteAdvisorRefused(.advisor, advisor: "fable", mainModel: nil,
                                  configFolder: nil, agent: .claudeCode)
        await memory.readVersion(of: .claudeCode, force: true)
        #expect(memory.advisorRefusal("fable", mainModel: nil, configFolder: nil) == nil)
    }
}

// A refused advisor, the version check and /advisor, run through a fake Claude Code.
@MainActor
struct AdvisorRunnerTests {
    // Logs each launch's advisor ("none" without one) and the disabling variable, then
    // refuses an advisor it is handed when `refuses` is set, or answers. The arguments
    // carry the multi-line system prompt, so only the one value is written down.
    private static func script(refuses: String? = nil, answersFirst: Bool = false,
                               version: String = "2.1.336") -> String {
        let refusal = refuses.map { words in
            """
            if [ "$advisor" != none ]; then
                \(answersFirst ? #"printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Started"}]}}'"# : "")
                cat >&2 <<'REFUSAL'
            \(words)
            REFUSAL
                exit 1
            fi
            """
        } ?? ""
        return """
        if [ "$1" = "--version" ]; then printf '%s\\n' '\(version) (Claude Code)'; exit 0; fi
        IFS= read -r input
        advisor=none
        previous=
        for argument in "$@"; do
            [ "$previous" = "--advisor" ] && advisor="$argument"
            previous="$argument"
        done
        printf '%s\\n' "$advisor" >> "$folder/launches"
        printf '%s\\n' "${CLAUDE_CODE_DISABLE_ADVISOR_TOOL-unset}" >> "$folder/variables"
        \(refusal)
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1"}'
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Done"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Done"}'
        """
    }

    private func lines(_ harness: RunnerHarness, _ name: String) -> [String] {
        ((try? String(contentsOf: harness.scratch.path(name), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private func notes(_ harness: RunnerHarness) -> [String] {
        harness.store.transcript(of: harness.session.id).filter { $0.role == .system }.map(\.text)
    }

    private func pick(_ advisor: String, in harness: RunnerHarness) {
        var settings = harness.store.session(harness.session.id)?.settings ?? SessionSettings()
        settings.advisorModel = advisor
        harness.store.setSettings(settings, for: harness.session.id)
    }

    @Test func aRefusedAdvisorIsDroppedAndTheTurnRunsAgain() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(
            refuses: #"Error: The model "claude-haiku-4-5" cannot be used as an advisor."#))
        defer { harness.tearDown() }
        pick("claude-haiku-4-5", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })

        let launches = lines(harness, "launches")
        #expect(launches.count == 2)
        #expect(launches == ["claude-haiku-4-5", "none"])
        #expect(lines(harness, "variables").last == "1")
        #expect(notes(harness).filter { $0.contains("Running without") }.count == 1)
        #expect(harness.store.transcript(of: harness.session.id).filter { $0.role == .user }.count == 1)

        // The next prompt goes without it from the start, and says nothing more.
        harness.runner.send("And the test", sessionID: harness.session.id)
        #expect(await waitUntil { lines(harness, "launches").count == 3 })
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches").last == "none")
        #expect(lines(harness, "variables").last == "1")
        #expect(notes(harness).filter { $0.contains("Running without") }.count == 1)

        // Picking it again, even unchanged, lets it be tried once more.
        harness.runner.setAdvisor("claude-haiku-4-5", sessionID: harness.session.id)
        harness.runner.send("Once more", sessionID: harness.session.id)
        #expect(await waitUntil { lines(harness, "launches").count == 5 })
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches")[3] == "claude-haiku-4-5")
        #expect(notes(harness).contains { $0.contains("again from your next prompt") })
    }

    @Test func claudesSettingsSwitchingTheAdvisorOffDropsAPickedOne() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(),
                                        claudeAdvisor: .disabled)
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches") == ["none"])
        #expect(lines(harness, "variables") == ["1"])
        #expect(notes(harness).contains { $0.contains(AdvisorChoice.disablingVariable) })
    }

    @Test func anotherSessionLearnsFromTheRefusal() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(
            refuses: #"Error: The model "fable" cannot be used as an advisor."#))
        defer { harness.tearDown() }
        harness.runner.catalog.setDefaults(SessionSettings(advisorModel: "fable"), for: .claudeCode)

        harness.runner.send("First", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches").count == 2)

        let other = try harness.store.insertSession(in: harness.session.projectID,
                                                    seed: .init(agent: .claudeCode)).get()
        harness.runner.send("Second", sessionID: other.id)
        #expect(await waitUntil { lines(harness, "launches").count == 3 })
        #expect(await waitUntil { harness.runner.state(other.id) == .idle })
        #expect(lines(harness, "launches").last == "none")
        #expect(harness.store.transcript(of: other.id)
            .contains { $0.role == .system && $0.text.contains("Running without") })
    }

    @Test func aRefusalAfterWorkStartedIsNotRunAgain() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(
            refuses: #"Error: The model "opus" cannot be used as an advisor."#, answersFirst: true))
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { !harness.runner.state(harness.session.id).isBusy })
        guard case .failed(let message) = harness.runner.state(harness.session.id) else {
            Issue.record("expected the turn to fail")
            return
        }
        #expect(message.contains(AgentKind.advisorMinimumVersion))
        #expect(lines(harness, "launches").count == 1)
    }

    @Test func anotherUnknownFlagIsNotTakenForTheAdvisor() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(
            refuses: "error: unknown option '--prompt-suggestions'"))
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { !harness.runner.state(harness.session.id).isBusy })
        guard case .failed(let message) = harness.runner.state(harness.session.id) else {
            Issue.record("expected the turn to fail")
            return
        }
        #expect(message.contains(AgentKind.claudeCode.minimumVersion))
        #expect(lines(harness, "launches").count == 1)
        #expect(harness.runner.catalog.advisorRefusal("opus", mainModel: nil, configFolder: nil) == nil)
    }

    @Test func aCLITooOldForTheAdvisorRunsWithItOff() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script(version: "2.1.200"))
        defer { harness.tearDown() }
        await harness.runner.catalog.readVersion(of: .claudeCode, force: true)
        #expect(harness.runner.catalog.advisorSupport(for: .claudeCode) == .tooOld(installed: "2.1.200"))
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches").count == 1)
        #expect(lines(harness, "launches") == ["none"])
        #expect(lines(harness, "variables") == ["1"])
        #expect(notes(harness).contains { $0.contains(AgentKind.advisorMinimumVersion) })
    }

    @Test func aNamedAdvisorClearsAnInheritedOff() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script())
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        #expect(lines(harness, "launches") == ["opus"])
        #expect(lines(harness, "variables") == ["unset"])
    }

    @Test func aConsultationShowsAsACallNamingItsAdvisor() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        IFS= read -r input
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1","model":"claude-sonnet-5-5"}'
        printf '%s\\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"server_tool_use","id":"srvtoolu_1","name":"advisor","input":{}}]}}'
        printf '%s\\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_1","content":{"type":"advisor_redacted_result","encrypted_content":"opaque"}}]}}'
        printf '%s\\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"Done"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Done"}'
        """)
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        let tool = try #require(harness.store.transcript(of: harness.session.id)
            .flatMap(\.tools).first { $0.isAdvisor })
        #expect(tool.input.contains("opus"))
        #expect(tool.advisorOutcome == .reviewed(guidance: nil))
        #expect(harness.runner.runningTools(harness.session.id).isEmpty)
    }

    // MARK: - An advisor ranked below the model

    private static let unusedWarning = #""sonnet" cannot advise "claude-fable-5-2" (the advisor must be at least as capable as the main model). The advisor will not be used for the main model."#

    @Test func aConsultationWhoseAnswerWasNotReadDoesNotClaimAReview() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        IFS= read -r input
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1","model":"claude-sonnet-5-5"}'
        printf '%s\\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"server_tool_use","id":"srvtoolu_1","name":"advisor","input":{}}]}}'
        printf '%s\\n' '{"type":"assistant","message":{"model":"claude-sonnet-5-5","content":[{"type":"text","text":"Done"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Done"}'
        """)
        defer { harness.tearDown() }
        pick("opus", in: harness)

        harness.runner.send("Fix the retry", sessionID: harness.session.id)
        #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        let tool = try #require(harness.store.transcript(of: harness.session.id)
            .flatMap(\.tools).first { $0.isAdvisor })
        #expect(tool.advisorOutcome == .unread)
        #expect(harness.runner.runningTools(harness.session.id).isEmpty)
    }

    @Test func claudeCodesWarningIsNotedOnceAfterTheTurn() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        IFS= read -r input
        printf '%s\\n' '\(Self.unusedWarning)' >&2
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1"}'
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Done"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"Done"}'
        """)
        defer { harness.tearDown() }
        pick("sonnet", in: harness)

        for prompt in ["Fix the retry", "And the timeout"] {
            harness.runner.send(prompt, sessionID: harness.session.id)
            #expect(await waitUntil { harness.runner.state(harness.session.id) == .idle })
        }
        let said = notes(harness).filter { $0.contains("can't advise") }
        #expect(said == ["Sonnet can't advise Fable 5.2, so this turn ran without an advisor. An advisor has to be at least as capable as the session's model."])
        // After the reply, not inside it.
        let transcript = harness.store.transcript(of: harness.session.id)
        let noteIndex = try #require(transcript.firstIndex { $0.text.contains("can't advise") })
        #expect(transcript[noteIndex - 1].role == .assistant)
    }

    @Test func theCommandWillNotPickAnAdvisorBelowTheModel() throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script())
        defer { harness.tearDown() }
        var settings = SessionSettings()
        settings.model = "fable"
        harness.store.setSettings(settings, for: harness.session.id)

        harness.runner.send("/advisor sonnet", sessionID: harness.session.id)
        #expect(notes(harness).last?.hasPrefix("Sonnet can't advise Fable") == true)
        #expect(harness.store.session(harness.session.id)?.settings?.advisorModel == nil)

        harness.runner.send("/advisor fable", sessionID: harness.session.id)
        #expect(harness.store.session(harness.session.id)?.settings?.advisorModel == "fable")
    }

    // MARK: - /advisor

    @Test func theCommandIsAnsweredHereAndNeverSent() async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script())
        defer { harness.tearDown() }
        let id = harness.session.id

        harness.runner.send("/advisor", sessionID: id)
        harness.runner.send("/advisor opus", sessionID: id)
        harness.runner.send("/advisor opus", sessionID: id)
        harness.runner.send("/advisor nonsense", sessionID: id)
        harness.runner.send("/advisor default", sessionID: id)

        let said = notes(harness)
        #expect(said.count == 5)
        #expect(said[0].hasPrefix("The advisor is the Code Station default"))
        #expect(said[1] == "Advisor changed to Opus.")
        #expect(said[2] == "The advisor is already Opus.")
        #expect(said[3].contains("is not an advisor"))
        #expect(said[4].hasPrefix("Advisor changed to the Code Station default"))
        #expect(harness.store.session(id)?.settings?.advisorModel == nil)
        #expect(lines(harness, "launches").isEmpty)
    }

    @Test func aPickInAnEmptySessionLeavesNoNote() throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: Self.script())
        defer { harness.tearDown() }
        #expect(harness.runner.setAdvisor("opus", sessionID: harness.session.id))
        #expect(!harness.runner.setAdvisor("opus", sessionID: harness.session.id))
        #expect(harness.store.transcript(of: harness.session.id).isEmpty)
        #expect(harness.store.session(harness.session.id)?.settings?.advisorModel == "opus")
    }

    @Test func otherAgentsSendTheCommandOn() {
        #expect(AgentCommands.appCommands(for: .claudeCode).contains { $0.name == "advisor" })
        #expect(!AgentCommands.appCommands(for: .codex).contains { $0.name == "advisor" })
        #expect(SessionRunner.advisorCommandArgument("/advisor  opus ") == "opus")
        #expect(SessionRunner.advisorCommandArgument("/advisors") == nil)
        #expect(SessionRunner.advisorCommandArgument("please /advisor") == nil)
    }

    @Test(arguments: ["/advisor opus", "/advisor", "/plan", "/clear"])
    func aSessionOpenedWithACommandIsStillTitled(command: String) async throws {
        let harness = try RunnerHarness(agent: .claudeCode, script: """
        IFS= read -r input
        kind=work
        answer='Work complete'
        case "$input" in
            *'Return only the title.'*) kind=title; answer='Fix login retries' ;;
        esac
        printf '%s\\n' "$kind" >> "$folder/starts"
        printf '%s\\n' '{"type":"system","subtype":"init","session_id":"claude-1"}'
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"'"$answer"'"}]}}'
        printf '%s\\n' '{"type":"result","is_error":false,"result":"'"$answer"'"}'
        """, automaticTitlesEnabled: { true })
        defer { harness.tearDown() }

        harness.runner.send(command, sessionID: harness.session.id)
        harness.runner.send("Please fix the login retry logic", sessionID: harness.session.id)
        #expect(await waitUntil { harness.store.session(harness.session.id)?.title == "Fix login retries" })
    }
}

// What following Claude Code's own setting resolves to, read off its settings files, and
// how that reads on the pill and in the menu.
struct ClaudeSavedAdvisorTests {
    private func write(_ json: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try json.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func nothingSavedIsNone() {
        let scratch = ScratchDirectory(prefix: "claude-saved")
        #expect(AdvisorChoice.claudeSaved(configDirectory: scratch.path("config"),
                                          lead: scratch.path("project").path) == .none)
    }

    @Test func thePersonsOwnSettingIsRead() throws {
        let scratch = ScratchDirectory(prefix: "claude-saved")
        try write(#"{"advisorModel":"opus"}"#, to: scratch.path("config/settings.json"))
        #expect(AdvisorChoice.claudeSaved(configDirectory: scratch.path("config"), lead: nil) == .model("opus"))
    }

    @Test func theNearestFileWins() throws {
        let scratch = ScratchDirectory(prefix: "claude-saved")
        try write(#"{"advisorModel":"opus"}"#, to: scratch.path("config/settings.json"))
        try write(#"{"advisorModel":"fable"}"#, to: scratch.path("project/.claude/settings.json"))
        try write(#"{"theme":"dark"}"#, to: scratch.path("project/.claude/settings.local.json"))
        #expect(AdvisorChoice.claudeSaved(configDirectory: scratch.path("config"),
                                          lead: scratch.path("project").path) == .model("fable"))
    }

    @Test func theDisablingVariableInAnyFileSwitchesItOff() throws {
        let scratch = ScratchDirectory(prefix: "claude-saved")
        try write(#"{"advisorModel":"opus"}"#, to: scratch.path("project/.claude/settings.json"))
        try write(#"{"env":{"CLAUDE_CODE_DISABLE_ADVISOR_TOOL":"1"}}"#,
                  to: scratch.path("config/settings.json"))
        #expect(AdvisorChoice.claudeSaved(configDirectory: scratch.path("config"),
                                          lead: scratch.path("project").path) == .disabled)
    }

    @Test func aFileClaudeCannotReadIsSkipped() throws {
        let scratch = ScratchDirectory(prefix: "claude-saved")
        try write(#"{"advisorModel":"sonnet"}"#, to: scratch.path("config/settings.json"))
        try write("{ not json", to: scratch.path("project/.claude/settings.json"))
        #expect(AdvisorChoice.claudeSaved(configDirectory: scratch.path("config"),
                                          lead: scratch.path("project").path) == .model("sonnet"))
    }

    @Test func thePillSaysWhatClaudesSettingNames() {
        #expect(SessionRunSettingsControls.advisorPillTitle(.claudeSetting) == "Claude's advisor")
        #expect(SessionRunSettingsControls.advisorPillTitle(.claudeSetting, saved: .none) == "Claude's advisor · none")
        #expect(SessionRunSettingsControls.advisorPillTitle(.claudeSetting, saved: .model("opus"))
                == "Claude's advisor · Opus")
        // A named pick or Off does not depend on Claude's setting.
        #expect(SessionRunSettingsControls.advisorPillTitle(.model("fable"), saved: .model("opus")) == "Fable advisor")
        #expect(SessionRunSettingsControls.advisorPillTitle(.off, saved: .model("opus")) == "No advisor")
    }

    @Test func thePillSaysWhenClaudesSettingsSwitchItOff() {
        #expect(SessionRunSettingsControls.advisorPillTitle(.model("opus"), saved: .disabled) == "Opus advisor · off")
        #expect(SessionRunSettingsControls.advisorPillTitle(.claudeSetting, saved: .disabled) == "Claude's advisor · off")
        #expect(SessionRunSettingsControls.advisorPillTitle(.off, saved: .disabled) == "No advisor")
    }

    @Test func thePillSaysWhenItsAdvisorIsUnused() {
        #expect(SessionRunSettingsControls.advisorPillTitle(.model("sonnet"), unused: true) == "Sonnet advisor · unused")
        #expect(SessionRunSettingsControls.advisorPillTitle(.claudeSetting, saved: .model("sonnet"), unused: true)
                == "Claude's advisor · unused")
        #expect(SessionRunSettingsControls.advisorPillTitle(.off, unused: true) == "No advisor")
    }

    @Test func aSentenceSpellsOutWhatClaudesSettingNames() {
        #expect(AdvisorChoice.title(of: .claudeSetting, saved: .none) == "Claude Code's setting, which names no advisor")
        #expect(AdvisorChoice.title(of: .claudeSetting, saved: .model("opus")) == "Claude Code's setting, which names Opus")
        #expect(AdvisorChoice.title(of: .claudeSetting, saved: .unknown) == "Claude Code's setting")
        #expect(AdvisorChoice.title(of: .off, saved: .model("opus")) == "Off")
    }
}

// Counts reads made from a closure the catalog may call off the main actor.
private final class ReadCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}

// A value the reader closure sees change between reads.
private final class SavedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AdvisorChoice.Saved
    init(_ value: AdvisorChoice.Saved) { stored = value }
    var value: AdvisorChoice.Saved {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@MainActor
struct ClaudeSavedAdvisorCatalogTests {
    private let preferences = TestPreferences()
    private let place = AgentCatalog.ClaudeSettingsPlace(configDirectory: "/config", lead: "/project")

    @Test func aPlaceIsUnknownUntilRead() async {
        let catalog = AgentCatalog(paths: [.claudeCode: "/claude"], preferences: preferences.store,
                                   readsClaudeAdvisor: { _ in .model("opus") })
        #expect(catalog.claudeSavedAdvisor(at: place) == .unknown)
        await catalog.readClaudeAdvisor(at: place)
        #expect(catalog.claudeSavedAdvisor(at: place) == .model("opus"))
        #expect(catalog.claudeSavedAdvisor(at: .init(configDirectory: "/config", lead: nil)) == .unknown)
    }

    @Test func readingAgainPicksUpAChange() async {
        let saved = SavedBox(.model("opus"))
        let catalog = AgentCatalog(paths: [.claudeCode: "/claude"], preferences: preferences.store,
                                   readsClaudeAdvisor: { _ in saved.value })
        await catalog.readClaudeAdvisor(at: place)
        saved.value = .none
        await catalog.readClaudeAdvisors()
        #expect(catalog.claudeSavedAdvisor(at: place) == .none)
    }
}

// What an advisor's row opens to.
struct AdvisorRowTests {
    private func node(result: String?, input: String = #"{"model":"opus"}"#) -> (ToolNode, ToolPresentation) {
        let tool = ToolUse(id: "srvtoolu_1", name: ToolUse.advisorName, input: input, result: result)
        return (ToolNode(tool: tool), ToolPresentation(tool: tool, projectPath: "/tmp"))
    }

    @Test func encryptedGuidanceOpensToANoteNamingTheAdvisor() {
        let (node, presentation) = node(result: "")
        #expect(CallDetail.hasContent(node: node, presentation: presentation))
        let note = CallDetail.privateGuidanceNote(advisor: presentation.argument)
        #expect(note.hasPrefix("Opus reviewed"))
        #expect(note.contains("encrypted"))
    }

    @Test func anUnnamedAdvisorIsStillExplained() {
        let (_, presentation) = node(result: "", input: "{}")
        #expect(CallDetail.privateGuidanceNote(advisor: presentation.argument).hasPrefix("The advisor reviewed"))
    }

    @Test func readableGuidanceStillOpens() {
        let (node, presentation) = node(result: "Check the retry path first.")
        #expect(CallDetail.hasContent(node: node, presentation: presentation))
    }

    @Test func aRunningOrUnreachableAdvisorHasNothingToOpen() {
        let (running, runningPresentation) = node(result: nil)
        #expect(!CallDetail.hasContent(node: running, presentation: runningPresentation))
        let (declined, declinedPresentation) = node(result: StreamEvent.advisorDeclined)
        #expect(!CallDetail.hasContent(node: declined, presentation: declinedPresentation))
    }

    @Test func anAnswerTheAppCouldNotReadIsNotAReview() {
        let (unread, presentation) = node(result: StreamEvent.advisorUnread)
        #expect(unread.tool.advisorOutcome == .unread)
        #expect(!CallDetail.hasContent(node: unread, presentation: presentation))
        #expect(ToolUse.AdvisorOutcome.unread.note == "answer not read")
    }
}
