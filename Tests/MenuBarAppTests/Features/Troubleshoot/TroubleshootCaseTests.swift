import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The case board is read off the transcript, so these build replies the way an agent
// writes them and check what the board makes of them.
@MainActor
struct TroubleshootCaseTests {
    private static let rollout = 1_790_000_000.0

    private func reply(_ text: String, tools: [ToolUse] = []) -> ChatMessage {
        ChatMessage(role: .assistant, text: text, tools: tools)
    }

    private func lead(_ id: String, _ title: String?, _ state: String, why: String? = nil) -> String {
        var fields = [#""id":"\#(id)""#, #""state":"\#(state)""#]
        if let title { fields.append(#""title":"\#(title)""#) }
        if let why { fields.append(#""why":"\#(why)""#) }
        return "```lead\n{\(fields.joined(separator: ","))}\n```"
    }

    private func chart(ref: String? = nil, lead: String? = nil, reading: String? = nil,
                       title: String = "p99 latency") -> String {
        var fields = [
            #""kind":"line""#, #""time":true"#, #""title":"\#(title)""#,
            #""series":[{"label":"p99","unit":"ms","points":[[\#(Self.rollout),180],[\#(Self.rollout + 120),2100]]}]"#,
            #""rules":[{"axis":"x","value":\#(Self.rollout + 60),"label":"2.41.0 rolled out"}]"#,
        ]
        if let ref { fields.append(#""ref":"\#(ref)""#) }
        if let lead { fields.append(#""lead":"\#(lead)""#) }
        if let reading { fields.append(#""reading":"\#(reading)""#) }
        return "```chart\n{\(fields.joined(separator: ","))}\n```"
    }

    private static let logs = """
        ```logs
        {"server":"grafana-platform-prd","lead":"db","ref":"e2","lines":[{"time":"2026-10-23T14:02:11Z","message":"boom"}]}
        ```
        """

    private func diagnosis(_ body: String) -> String { "```diagnosis\n\(body)\n```" }

    // MARK: Leads

    @Test func theLatestWordOnALeadWins() {
        let found = TroubleshootCase.read([
            reply(lead("pool", "The pool is too small", "checking", why: "Timeouts follow the rollout.")),
            reply(lead("db", "A slow database", "checking")),
            reply(lead("pool", nil, "supported", why: "10 of 10 connections are in use.")
                  + "\n\n" + lead("db", "A slow database", "ruled_out", why: "Query times did not move.")),
        ])

        #expect(found.leads.map(\.id) == ["pool", "db"])
        #expect(found.lead("pool")?.title == "The pool is too small")
        #expect(found.lead("pool")?.state == .supported)
        #expect(found.lead("pool")?.why == "10 of 10 connections are in use.")
        #expect(found.standing.map(\.id) == ["pool"])
        #expect(found.ruledOut.map(\.id) == ["db"])
    }

    @Test func aLeadWithoutATitleGoesByItsId() {
        let found = TroubleshootCase.read([reply(lead("cache", nil, "checking"))])
        #expect(found.leads.first?.title == "cache")
    }

    @Test func aLeadStillArrivingOrWithoutAnIdIsNotALead() {
        let found = TroubleshootCase.read([
            reply("```lead\n{\"id\":\"pool\",\"title\":\"The po"),
            reply("```lead\n{\"title\":\"No id\",\"state\":\"checking\"}\n```"),
        ])
        #expect(found.leads.isEmpty)
        #expect(found.isEmpty)
    }

    // MARK: Evidence

    @Test func evidenceIsFiledUnderTheLeadItNames() {
        let found = TroubleshootCase.read([
            reply(lead("pool", "The pool is too small", "checking")),
            reply(chart(ref: "e1", lead: "pool", reading: "p99 jumps at the rollout")
                  + "\n\n" + chart(lead: "nowhere", title: "errors")
                  + "\n\n" + chart(title: "cpu")),
        ])

        #expect(found.evidence.map(\.number) == [1, 2, 3])
        #expect(found.evidence(under: "pool").map(\.number) == [1])
        // A lead the agent never wrote down, and no lead at all, both leave it unfiled.
        #expect(found.unfiled.map(\.number) == [2, 3])
        #expect(found.evidence[0].reading == "p99 jumps at the rollout")
        #expect(found.evidence[0].kindWord == "Chart")
        #expect(found.evidence[0].sparkline == [180, 2100])
    }

    @Test func aPieceIsFoundByItsNameOrItsNumber() {
        let found = TroubleshootCase.read([reply(chart(ref: "e1") + "\n\n" + chart(ref: "latency", title: "second"))])

        #expect(found.evidence(named: "E1")?.number == 1)
        #expect(found.evidence(named: "latency")?.number == 2)
        #expect(found.evidence(named: "#2")?.number == 2)
        #expect(found.evidence(named: "2")?.number == 2)
        #expect(found.evidence(named: "e9") == nil)
        #expect(found.evidence(named: nil) == nil)
    }

    @Test func aCallStillOutIsWhatTheAgentIsFetching() {
        var running = ToolUse(id: "t1", name: "mcp__grafana-edge-prd__tempo_get-trace", input: "{}")
        running.result = nil
        #expect(TroubleshootCase.fetching(in: [reply("Fetching.", tools: [running])])
                == .init(title: "Tempo get trace", server: "grafana-edge-prd"))

        running.result = "{}"
        #expect(TroubleshootCase.fetching(in: [reply("Fetched.", tools: [running])]) == nil)
        let shell = ToolUse(id: "t2", name: "Bash", input: "{}")
        #expect(TroubleshootCase.fetching(in: [reply("Running.", tools: [shell])]) == nil)
    }

    // MARK: Diagnosis

    @Test func theDiagnosisIsReadWithItsFigures() throws {
        let block = diagnosis("""
            {"cause":"The pool runs dry.","detail":"Each payment holds a connection.",
             "chain":[{"value":884,"label":"ms held","evidence":"e1"},{"value":"10 of 10","label":"in use","evidence":2},
                      {"value":"6.2 %","label":"fail","bad":true},{"value":"extra","label":"dropped"}],
             "ruled_out":[{"title":"A slow database","why":"Query times did not move.","evidence":"e2"}],
             "next_steps":[{"title":"Roll back","command":"kubectl rollout undo"},{"title":"Move the call","fix":true}],
             "confidence":"High","confidence_why":"Three readings agree."}
            """)
        let found = TroubleshootCase.read([reply(chart(ref: "e1") + "\n\n" + Self.logs + "\n\n" + block)])
        let spec = try #require(found.diagnosis)

        #expect(spec.cause == "The pool runs dry.")
        #expect(spec.chain.map(\.value) == ["884", "10 of 10", "6.2 %"])
        #expect(spec.chain.map(\.isBad) == [false, false, true])
        #expect(spec.references == ["e1", "2"])
        #expect(spec.nextSteps.map(\.isFix) == [false, true])
        #expect(spec.nextSteps[0].command == "kubectl rollout undo")
        #expect(spec.confidence == .high)
        #expect(found.restsOn.map(\.number) == [1, 2])
        #expect(found.diagnosedAt != nil)
    }

    @Test func aDiagnosisNeedsOnlyItsCause() {
        #expect(TroubleshootDiagnosisSpec.parse(#"{"cause":"The pool runs dry."}"#)?.chain.isEmpty == true)
        #expect(TroubleshootDiagnosisSpec.parse(#"{"detail":"No cause given."}"#) == nil)
        #expect(TroubleshootDiagnosisSpec.parse("not json") == nil)
    }

    // A diagnosis that names no evidence rests on what was filed under the leads that held.
    @Test func withoutNamedEvidenceItRestsOnTheSupportedLeads() {
        let found = TroubleshootCase.read([
            reply(lead("pool", "The pool is too small", "supported") + "\n\n" + lead("db", "A slow database", "ruled_out", why: "Flat.")),
            reply(chart(lead: "pool") + "\n\n" + Self.logs),
            reply(diagnosis(#"{"cause":"The pool runs dry.","ruled_out":[{"title":"The ledger got slower","why":"Its p99 is flat."}]}"#)),
        ])

        #expect(found.restsOn.map(\.number) == [1])
        // A lead ruled out on the way is said even when the diagnosis leaves it out.
        #expect(found.ruledOutRows.map(\.title) == ["The ledger got slower", "A slow database"])
    }

    // MARK: Timeline

    @Test func theTimelineIsBuiltFromTheEvidence() throws {
        let found = TroubleshootCase.read([
            reply(lead("pool", "The pool is too small", "checking")),
            reply(chart(lead: "pool") + "\n\n" + Self.logs),
        ])
        let timeline = TroubleshootTimeline(found.evidence)

        #expect(timeline.flags.map(\.label) == ["2.41.0 rolled out"])
        #expect(timeline.flags.first?.at == Date(timeIntervalSince1970: Self.rollout + 60))
        #expect(timeline.lanes.map(\.label) == ["p99 latency"])
        #expect(timeline.lanes.first?.unit == "ms")
        #expect(timeline.marks.map(\.number) == [1, 2])
        #expect(timeline.marks.map(\.leadID) == ["pool", nil])
        let range = try #require(timeline.range)
        #expect(range.lowerBound < range.upperBound)
    }

    @Test func nothingWithATimeLeavesTheTimelineEmpty() {
        let bar = "```chart\n{\"kind\":\"bar\",\"series\":[{\"label\":\"errors\",\"points\":[[\"api\",3]]}]}\n```"
        let timeline = TroubleshootTimeline(TroubleshootCase.read([reply(bar)]).evidence)
        #expect(timeline.isEmpty)
        #expect(timeline.range == nil)
    }

    @Test func theClockReadsShortSpansInPlainWords() {
        #expect(TroubleshootClock.elapsed(48) == "48s")
        #expect(TroubleshootClock.elapsed(401) == "6m 41s")
        #expect(TroubleshootClock.elapsed(4_320) == "1h 12m")
        #expect(TroubleshootClock.time(Date(timeIntervalSince1970: 14 * 3600 + 5 * 60),
                                       in: TimeZone(identifier: "UTC")!) == "14:05")
    }

    // MARK: Report

    @Test func theReportSaysTheCauseTheEvidenceAndTheNextStep() {
        let found = TroubleshootCase.read([
            reply(lead("db", "A slow database", "ruled_out", why: "Query times did not move.")),
            reply(chart(ref: "e1", reading: "p99 jumps at the rollout")),
            reply(diagnosis("""
                {"cause":"The pool runs dry.","chain":[{"value":"884 ms","label":"held per payment","evidence":"e1"}],
                 "next_steps":[{"title":"Roll back","detail":"Stops the errors.","command":"kubectl rollout undo"}],
                 "confidence":"high","confidence_why":"Three readings agree."}
                """)),
        ])
        let report = TroubleshootReport.markdown(title: "500s on card payments", place: "Production",
                                                 window: "Since 14:05 UTC", took: 401, found: found)

        #expect(report.hasPrefix("# Diagnosis: 500s on card payments\n"))
        #expect(report.contains("Where: Production · When: Since 14:05 UTC · Found in 6m 41s, from 1 piece of evidence"))
        #expect(report.contains("## Root cause\n\nThe pool runs dry."))
        #expect(report.contains("- **884 ms** held per payment (evidence 1)"))
        #expect(report.contains("1. Chart: p99 latency - p99 jumps at the rollout"))
        #expect(report.contains("- **A slow database**: Query times did not move."))
        #expect(report.contains("1. **Roll back** - Stops the errors."))
        #expect(report.contains("   kubectl rollout undo"))
        #expect(report.contains("How sure: high. Three readings agree."))
        #expect(!report.contains("\u{2014}"))
    }

    // The agent was told to only read, so the request that opens the fix says that is over.
    @Test func theFixRequestLiftsReadOnlyAndNamesTheFix() throws {
        let marked = try #require(TroubleshootDiagnosisSpec.parse(
            #"{"cause":"The pool runs dry.","next_steps":[{"title":"Roll back"},{"title":"Move the ledger call","detail":"Out of the transaction.","fix":true}]}"#))
        let request = TroubleshootReport.fixRequest(marked)
        #expect(request.hasPrefix("You no longer have to only read"))
        #expect(request.contains("Draft this fix: Move the ledger call. Out of the transaction."))

        let plain = try #require(TroubleshootDiagnosisSpec.parse(#"{"cause":"The pool runs dry."}"#))
        #expect(TroubleshootReport.fixRequest(plain).contains("Draft the fix for the cause you found: The pool runs dry."))
    }
}

// What the Brief step works out from the words and the kit before anything is sent.
struct TroubleshootBriefReadingTests {
    private static let dev = TroubleshootEnvironment(name: "dev", title: "Dev")
    private static let prod = TroubleshootEnvironment(name: "prd", title: "Production", isDangerous: true)
    private static let all = [dev, prod]

    private func brief(_ problem: String, _ change: (inout SessionComposerStore.TroubleshootBrief) -> Void = { _ in })
        -> SessionComposerStore.TroubleshootBrief {
        var brief = SessionComposerStore.TroubleshootBrief()
        brief.problem = problem
        change(&brief)
        return brief
    }

    @Test func whereAndWhenFollowTheText() {
        let reading = TroubleshootBriefReading(
            brief: brief("payments-api returns 500 in prod since 14:05 UTC"), kit: nil, environments: Self.all)
        #expect(reading.environment == Self.prod)
        #expect(reading.environmentFromText)
        #expect(reading.timeWindow == "Since 14:05 UTC")
        #expect(reading.timeFromText)
    }

    @Test func aPickMadeByHandStandsWhateverTheTextSays() {
        let reading = TroubleshootBriefReading(
            brief: brief("fails in production since 14:05") {
                $0.environment = Self.dev
                $0.environmentSetByHand = true
                $0.incidentTime = "Last 2 hours"
                $0.timeSetByHand = true
            }, kit: TroubleshootKit(environment: "prd"), environments: Self.all)
        #expect(reading.environment == Self.dev)
        #expect(!reading.environmentFromText)
        #expect(reading.timeWindow == "Last 2 hours")
        #expect(!reading.timeFromText)

        let any = TroubleshootBriefReading(
            brief: brief("fails in production") { $0.environmentSetByHand = true },
            kit: nil, environments: Self.all)
        #expect(any.environment == nil)
    }

    @Test func aProjectOpensWhereItWasLastDiagnosed() {
        let reading = TroubleshootBriefReading(brief: brief("checkout is slow"),
                                               kit: TroubleshootKit(environment: "prd"), environments: Self.all)
        #expect(reading.environment == Self.prod)
        #expect(!reading.environmentFromText)
        #expect(reading.timeWindow.isEmpty)

        let gone = TroubleshootBriefReading(brief: brief("checkout is slow"),
                                            kit: TroubleshootKit(environment: "removed"), environments: Self.all)
        #expect(gone.environment == nil)
    }

    @Test func anEnvironmentIsOnlyReadAsAWholeWord() {
        #expect(TroubleshootRecognised.environment(in: "the product page is slow", environments: Self.all) == nil)
        #expect(TroubleshootRecognised.environment(in: "a developer saw it", environments: Self.all) == nil)
        let found = TroubleshootRecognised.environment(in: "Seen on Staging? No, on PRD.", environments: Self.all)
        #expect(found?.environment == Self.prod)
        #expect(found?.range == NSRange(location: 24, length: 3))

        let details = TroubleshootRecognised.details(in: "500s in production", environments: Self.all)
        #expect(details.map(\.kind) == [.environment])
        #expect(details.first?.ranges == [NSRange(location: 8, length: 10)])
    }

    // MARK: What the agent is told

    private func told(environment: TroubleshootEnvironment? = nil, window: String = "", problem: String = "slow",
                      skills: [String] = [], sources: [TroubleshootSource] = [], managed: Bool = true,
                      mcp: Bool = true) -> [String] {
        TroubleshootTold.lines(environment: environment, timeWindow: window, problem: problem, skills: skills,
                               sources: sources, hasManagedServers: managed, mcpServersEnabled: mcp,
                               agent: .claudeCode).map(\.text)
    }

    @Test func theToldLinesFollowTheKit() {
        let lines = told(environment: Self.prod, window: "Since 14:05 UTC",
                         problem: "payments-api 2.41.0 fails, trace 4f9c2a7e1d3b4c5a6e7f8091a2b3c4d5",
                         skills: ["grafana-mcp", "java-specialist"],
                         sources: [.init(name: "grafana-platform-prd", state: .ready),
                                   .init(name: "grafana-edge-prd", state: .needsSignIn)])
        #expect(lines == [
            "Only read. Change nothing in Production.",
            "Look in Production first, since 14:05 UTC.",
            "Start from trace `4f9c2a7e…c4d5`.",
            "Compare `2.41.0` with the release before it.",
            "Load `grafana-mcp` and `java-specialist` before the first step each covers.",
            "Use 1 MCP server. Leave `grafana-edge-prd` behind until it is ready.",
            "Write each suspicion down as a lead, and file the evidence under it.",
        ])
    }

    // Servers the person leaves out are not passed in, so with every one left out the
    // agent is told it has none rather than that none is ready.
    @Test func leavingEveryServerOutIsSaidPlainly() {
        #expect(told(sources: []).contains("Use no MCP servers."))
        #expect(told(sources: [.init(name: "grafana-edge-prd", state: .needsSignIn)])
            .contains("No MCP server is ready. Leave `grafana-edge-prd` behind until it is ready."))
    }

    @Test func anEmptyKitIsSaidInWords() {
        #expect(told(mcp: false) == [
            "Only read. Work out which environment this is from the text and the evidence.",
            "No skills to load. Use what you already know.",
            "Use no MCP servers. Work from what is pasted here.",
            "Write each suspicion down as a lead, and file the evidence under it.",
        ])
        #expect(told(managed: false).contains("Use the MCP servers Claude Code already has."))
        #expect(told(window: "Last 2 hours").contains("Keep to this time window: last 2 hours."))
    }

    // MARK: Sources and readiness

    @Test func onlyAServerThatCanAnswerGoesAlong() {
        func goes(_ state: TroubleshootSource.State) -> Bool { TroubleshootSource(name: "s", state: state).goes }
        #expect(goes(.ready) && goes(.configured) && goes(.checking) && goes(.signingIn))
        #expect(!goes(.needsSignIn) && !goes(.cantConnect) && !goes(.off) && !goes(.notAdded))
        #expect(TroubleshootSource(name: "s", registration: nil).state == .notAdded)
        #expect(TroubleshootSource(name: "s", state: .off).word(for: .codex) == "Off in Codex")
    }

    private func readiness(_ change: (inout TroubleshootReadiness.Inputs) -> Void) -> TroubleshootReadiness {
        var inputs = TroubleshootReadiness.Inputs(agent: .claudeCode, hasProblem: true)
        change(&inputs)
        return TroubleshootReadiness(inputs)
    }

    @Test func theReadinessLineSaysWhatIsMissing() {
        let empty = readiness { $0.hasProblem = false }
        #expect(!empty.canStart)
        #expect(empty.text == "Describe the problem, or attach the evidence for it.")

        #expect(!readiness { $0.agentAvailable = false }.canStart)
        #expect(!readiness { $0.dictating = true }.canStart)
        #expect(!readiness { $0.starting = true }.canStart)

        let ready = readiness { $0.sources = [.init(name: "grafana", state: .ready)] }
        #expect(ready.canStart)
        #expect(ready.mood == .ready)
        #expect(readiness { $0.busy = true }.text.hasSuffix("The brief joins the queue after the running turn."))
    }

    // A source that is not ready never stops the start. The line names it instead.
    @Test func aSourceThatIsNotReadyNeverBlocksTheStart() {
        let signIn = readiness { $0.sources = [.init(name: "grafana-edge-prd", state: .needsSignIn)] }
        #expect(signIn.canStart)
        #expect(signIn.mood == .attention)
        #expect(signIn.text == "grafana-edge-prd needs sign-in. Start anyway and the agent works without it.")

        let two = readiness {
            $0.sources = [.init(name: "a", state: .off), .init(name: "b", state: .cantConnect)]
        }
        #expect(two.text == "a and 1 more are not ready. Start anyway and the agent works without them.")

        let signingIn = readiness { $0.sources = [.init(name: "grafana", state: .signingIn)] }
        #expect(signingIn.canStart)
        #expect(signingIn.mood == .working)

        // With MCP off the servers do not matter.
        let off = readiness {
            $0.mcpServersEnabled = false
            $0.sources = [.init(name: "a", state: .off)]
        }
        #expect(off.mood == .ready)
    }

    @Test func aSkillIsSuggestedForAReasonTheBriefGives() {
        #expect(TroubleshootSkillHint.reason(for: "grafana-mcp", description: nil,
                                             problem: "the grafana panel is red", sources: [])
                == "Your text names grafana")
        #expect(TroubleshootSkillHint.reason(for: "observability", description: "Reads Tempo traces",
                                             problem: "trace 4f9c2a7e1d3b4c5a6e7f8091a2b3c4d5", sources: [])
                == "Your text has a trace id")
        #expect(TroubleshootSkillHint.reason(for: "grafana-mcp", description: nil, problem: "slow",
                                             sources: ["grafana-platform-prd"])
                == "Matches your grafana servers")
        #expect(TroubleshootSkillHint.reason(for: "java-specialist", description: nil, problem: "slow",
                                             sources: []) == nil)
    }
}

// Where a case stands on its track, and which step it opens on.
struct TroubleshootTrackTests {
    private typealias Standing = TroubleshootTrack.Standing

    @Test func beforeTheBriefIsSentOnlyTheBriefOpens() {
        let stops = TroubleshootTrack.stops(Standing())
        #expect(stops.map(\.state) == [.live, .ahead, .ahead])
        #expect(stops[1].blocked == TroubleshootTrack.investigationAhead)
        #expect(stops[2].blocked == TroubleshootTrack.diagnosisAhead)
        #expect(TroubleshootTrack.shown(.diagnosis, Standing()) == .brief)
    }

    @Test func aRunningCaseWorksOnItsInvestigation() {
        let running = Standing(sent: true, busy: true, clock: "1m 02s")
        let stops = TroubleshootTrack.stops(running)
        #expect(stops.map(\.state) == [.done, .live, .ahead])
        #expect(stops[1].busy)
        #expect(stops[1].value == "1m 02s")
        #expect(stops[2].blocked == TroubleshootTrack.diagnosisWaiting)
        #expect(TroubleshootTrack.opening(running) == .investigation)
        // The diagnosis cannot be opened before there is one.
        #expect(TroubleshootTrack.shown(.diagnosis, running) == .investigation)

        let asking = TroubleshootTrack.stops(Standing(sent: true, busy: true, asking: true))
        #expect(asking[1].state == .needsYou)
        #expect(!asking[1].busy)
    }

    @Test func aStoppedCaseWaitsOnThePerson() {
        let stops = TroubleshootTrack.stops(Standing(sent: true))
        #expect(stops.map(\.state) == [.done, .needsYou, .ahead])
    }

    @Test func aFinishedCaseOpensOnItsDiagnosis() {
        let done = Standing(sent: true, diagnosed: true)
        #expect(TroubleshootTrack.stops(done).map(\.state) == [.done, .done, .done])
        #expect(TroubleshootTrack.stops(done)[2].blocked == nil)
        #expect(TroubleshootTrack.opening(done) == .diagnosis)
        // A step the person picked stays, even once the diagnosis is there.
        #expect(TroubleshootTrack.shown(.investigation, done) == .investigation)
        #expect(TroubleshootTrack.shown(.brief, done) == .brief)

        let handedOff = Standing(sent: true, diagnosed: true, handedOff: true)
        #expect(TroubleshootTrack.stops(handedOff).map(\.state) == [.done, .done, .done])
    }

    @Test func aDiagnosisSaysItIsReadyUntilItsReportIsOpened() {
        let unread = TroubleshootTrack.stops(Standing(sent: true, diagnosed: true))
        #expect(unread[2].news == "Ready")
        // A follow-up that runs leaves the word where it is.
        #expect(TroubleshootTrack.stops(Standing(sent: true, busy: true, diagnosed: true))[2].news == "Ready")

        let read = TroubleshootTrack.stops(Standing(sent: true, diagnosed: true, read: true))
        #expect(read[2].state == .done)
        #expect(read[2].news == nil)
        // There is nothing to be ready before there is a diagnosis.
        #expect(TroubleshootTrack.stops(Standing(sent: true, busy: true)).allSatisfy { $0.news == nil })
        #expect(TroubleshootTrack.stops(Standing(sent: true)).allSatisfy { $0.news == nil })
    }
}

// What a diagnosis keeps on its session and its project.
@MainActor
struct TroubleshootKitTests {
    @Test func aProjectKeepsItsOwnKit() {
        let store = scratchDefaults()
        let payments = UUID(), ledger = UUID()

        #expect(Preferences.troubleshootKit(for: payments, in: store) == nil)
        let kit = TroubleshootKit(skills: ["grafana-mcp"], mcpServersEnabled: false, environment: "prd")
        Preferences.setTroubleshootKit(kit, for: payments, in: store)

        #expect(Preferences.troubleshootKit(for: payments, in: store) == kit)
        #expect(Preferences.troubleshootKit(for: ledger, in: store) == nil)
    }

    @Test func aKitKeepsTheServersLeftOut() {
        let store = scratchDefaults()
        let payments = UUID()
        let kit = TroubleshootKit(leftOutServers: ["grafana-platform-dev"])
        Preferences.setTroubleshootKit(kit, for: payments, in: store)
        #expect(Preferences.troubleshootKit(for: payments, in: store)?.leftOutServers == ["grafana-platform-dev"])
    }

    // A kit saved before servers could be left out still loads, and takes every server.
    @Test func anOlderKitTakesEveryServer() throws {
        let json = #"{"skills":["grafana-mcp"],"mcpServersEnabled":true,"environment":"prd"}"#
        let kit = try JSONDecoder().decode(TroubleshootKit.self, from: Data(json.utf8))
        #expect(kit == TroubleshootKit(skills: ["grafana-mcp"], environment: "prd"))
    }

    @Test func theSentBriefAndTheHandOffSurvivePersistence() throws {
        var session = ChatSession(projectID: UUID())
        session.isTroubleshooting = true
        session.troubleshootBrief = TroubleshootSentBrief(
            problem: "500s on card payments", sentAt: Date(timeIntervalSince1970: 1_790_000_000),
            timeWindow: "Since 14:05 UTC", skills: ["grafana-mcp"], sources: ["grafana-platform-prd"],
            sourcesLeftBehind: ["grafana-edge-prd"], attachments: ["trace.json"],
            told: ["Only read. Change nothing in Production."])
        session.troubleshootHandedOffAt = Date(timeIntervalSince1970: 1_790_000_600)

        let decoded = try JSONDecoder().decode(ChatSession.self, from: JSONEncoder().encode(session))
        #expect(decoded.troubleshootBrief == session.troubleshootBrief)
        #expect(decoded.troubleshootHandedOffAt == session.troubleshootHandedOffAt)

        let plain = try JSONDecoder().decode(ChatSession.self,
                                             from: JSONEncoder().encode(ChatSession(projectID: UUID())))
        #expect(plain.troubleshootBrief == nil)
        #expect(plain.troubleshootHandedOffAt == nil)
    }

    // Leaving read-only happens once. Asking again keeps the moment Chat first opened.
    @Test func aDiagnosisIsHandedOffOnce() throws {
        let (store, scratch) = TestStore.make()
        defer { withExtendedLifetime(scratch) {} }
        let project = try TestStore.project(in: store, named: "payments-api")
        let session = store.newSession(in: project.id)
        let first = Date(timeIntervalSince1970: 1_790_000_000)

        // Only a diagnosis has read-only to leave.
        store.handOffTroubleshooting(session.id, at: first)
        #expect(store.session(session.id)?.troubleshootHandedOffAt == nil)

        let brief = TroubleshootSentBrief(problem: "500s", sentAt: first, skills: ["grafana-mcp"])
        store.markTroubleshooting(session.id, environment: "prd", timeWindow: "Today", brief: brief)
        #expect(store.session(session.id)?.troubleshootBrief == brief)

        store.handOffTroubleshooting(session.id, at: first)
        store.handOffTroubleshooting(session.id, at: first.addingTimeInterval(60))
        #expect(store.session(session.id)?.troubleshootHandedOffAt == first)
    }
}
