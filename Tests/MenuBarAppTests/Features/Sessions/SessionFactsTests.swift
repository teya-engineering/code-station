import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The chip is the branch, and behind it the rest of what a session is looked up by.
@MainActor
struct SessionFactsTests {
    @Test func namesTheBranchOnTheChip() {
        let request = PullRequest(number: 482, url: "https://github.com/a/b/pull/482")
        let facts = SessionFacts(branch: "lantern/billing-split", pullRequests: .init([request]),
                                 model: "Opus", context: 0.38)

        #expect(facts.summary == "lantern/billing-split")
    }

    // A session with no repository behind it has no branch to name, so the chip stands
    // for the card rather than for a fact it does not have.
    @Test func fallsBackToTheWordDetailsWithoutARepository() {
        #expect(SessionFacts(model: "Opus").summary == "Details")
        #expect(SessionFacts(cost: 12.5).summary == "Details")
        #expect(SessionFacts(branch: "", model: "Opus").summary == "Details")
    }

    // Everything the card can show is a reason to offer the card, including the counts
    // that now ride on the Changes tab.
    @Test func opensForAnyFactItCanCarry() {
        #expect(SessionFacts(branch: "main").summary == "main")
        #expect(SessionFacts(changes: .init(files: 3, added: 12, removed: 4)).summary == "Details")
        #expect(SessionFacts(context: 0.2).summary == "Details")
    }

    // Nothing to say means no chip at all, rather than an empty one.
    @Test func saysNothingAboutASessionThatHasDoneNothing() {
        #expect(SessionFacts().summary == nil)
        #expect(SessionFacts(branch: "").summary == nil)
    }

    // The window turns from a reading into a warning at the same points wherever it is
    // drawn - the card, and the hairline above the destination deck.
    @Test func warnsAsTheWindowFills() {
        #expect(SessionFacts.contextColour(0.4, agent: .claudeCode) == Theme.dotOn)
        #expect(SessionFacts.contextColour(0.72, agent: .claudeCode) == Theme.attention)
        #expect(SessionFacts.contextColour(0.9, agent: .claudeCode) == Theme.deletion)
        // Codex makes its own room as the window fills, so a full one is worth noticing
        // rather than a turn that will not start.
        #expect(SessionFacts.contextColour(0.9, agent: .codex) == Theme.attention)
    }

    @Test func lightsTheFuseAboveEightyPercent() {
        #expect(!ContextHairline.showsFuse(at: 0.8))
        #expect(ContextHairline.showsFuse(at: 0.801))
        #expect(ContextHairline.animatesFuse(at: 0.801, whileActive: true))
        #expect(!ContextHairline.animatesFuse(at: 0.801, whileActive: false))
        #expect(!ContextHairline.animatesFuse(at: 0.8, whileActive: true))
    }

    // The pill is one button for the state and the branch, so VoiceOver hears both halves
    // in one go, state first.
    @Test func speaksTheStateThenTheBranch() {
        let state = SessionStateReading(tone: .running, since: Date().addingTimeInterval(-312),
                                        ticks: true)
        let facts = SessionFacts(branch: "code-station/6318e9ff")
        #expect(SessionFactsChip.accessibilityLabel(state: state, facts: facts, showsBranch: true)
                    == "Running for 5m, branch code-station/6318e9ff, session details")
        // The Changes tab names the branch itself, so the pill leaves it out there.
        #expect(SessionFactsChip.accessibilityLabel(state: state, facts: facts, showsBranch: false)
                    == "Running for 5m, session details")
    }

    @Test func speaksTheWindowAndASessionWithNoTime() {
        let state = SessionStateReading(tone: .needsYou)
        let facts = SessionFacts(context: 0.42, agent: .claudeCode)
        #expect(SessionFactsChip.accessibilityLabel(state: state, facts: facts, showsBranch: true)
                    == "Needs you, session details, context 42% full")
    }

    @Test func namesADiagnosisOnlyWhileItRuns() {
        #expect(SessionStateReading(tone: .running, diagnosing: true).word == "DIAGNOSING")
        #expect(SessionStateReading(tone: .idle, diagnosing: true).word == "IDLE")
        #expect(SessionStateReading(tone: .running, diagnosing: true).spokenWord == "Diagnosing")
    }

    @Test func namesACaseAtRestWithItsDiagnosis() {
        let diagnosed = SessionStateReading(tone: .idle, diagnosing: true, diagnosed: true)
        #expect(diagnosed.word == "DIAGNOSED")
        #expect(diagnosed.spokenWord == "Diagnosed")
        // A follow-up that runs, or one that needs the person, says so instead.
        #expect(SessionStateReading(tone: .running, diagnosing: true, diagnosed: true).word == "DIAGNOSING")
        #expect(SessionStateReading(tone: .needsYou, diagnosing: true, diagnosed: true).word == "NEEDS YOU")
        #expect(SessionStateReading(tone: .waiting, diagnosing: true, diagnosed: true).word == "WAITING")
    }

    @Test func namesCompletionWorkWithoutHidingAttentionOrWaiting() {
        for activity in [SessionCompletionActivity.title, .recap, .finishing] {
            let running = SessionStateReading(tone: .running, diagnosing: true,
                                              completionActivity: activity)
            #expect(running.spokenWord == activity.label)
            for tone in [SessionTone.needsYou, .waiting, .idle] {
                #expect(SessionStateReading(tone: tone, completionActivity: activity).word == tone.word)
            }
        }
    }

    // The card carries the count the pill rounds off.
    @Test func countsPreciselyOnTheCard() {
        #expect(SessionStateReading.preciseElapsed(4) == "0m 04s")
        #expect(SessionStateReading.preciseElapsed(312) == "5m 12s")
        #expect(SessionStateReading.preciseElapsed(2 * 3_600 + 14 * 60 + 9) == "2h 14m")
        #expect(SessionStateReading.preciseElapsed(27 * 3_600) == "1d 3h")
        #expect(SessionStateReading.preciseElapsed(-5) == "0m 00s")
    }

    @Test func saysWhenALiveStateBeganAndWhenAnIdleOneLastMoved() {
        let now = Date()
        let clock = now.formatted(date: .omitted, time: .shortened)
        #expect(SessionStateReading.sinceLine(now, tone: .running) == "since \(clock)")
        #expect(SessionStateReading.sinceLine(now, tone: .idle) == "last active \(clock)")
        let lastWeek = now.addingTimeInterval(-7 * 86_400)
        #expect(SessionStateReading.sinceLine(lastWeek, tone: .idle)
                    == "last active \(RelativeTime.stamp(lastWeek))")
    }

    @Test func countsOpenPullRequestsIncludingDraftsByRepositoryURL() {
        let first = PullRequest(number: 3, url: "https://github.com/team/first/pull/3")
        let second = PullRequest(number: 3, url: "https://github.com/team/second/pull/3")
        let draft = PullRequestStatus(state: .open, title: "First", headBranch: "topic", isDraft: true)
        let merged = PullRequestStatus(state: .merged, title: "Second", headBranch: "topic")
        let partial = SessionFacts.PullRequests([first, second], statuses: [second.url: merged])
        #expect(partial.countLabel == "2 linked")
        #expect(partial.besideLead == 1)
        #expect(partial.lead?.request == second)
        #expect(partial.spokenStates == "1 merged, 1 linked")

        let complete = SessionFacts.PullRequests([first, second], statuses: [first.url: draft, second.url: merged])
        #expect(complete.countLabel == "1 open")
        #expect(complete.besideLead == 0)
        #expect(complete.linked.map(\.tone.word) == ["Draft", "Merged"])
        #expect(SessionFactsChip.accessibilityLabel(state: .init(tone: .idle),
            facts: SessionFacts(pullRequests: complete), showsBranch: true).contains("pull requests: 1 draft, 1 merged"))
    }

    @Test func namesTheMostPressingPullRequestOnTheChip() {
        let merged = PullRequest(number: 1777, url: "https://github.com/team/a/pull/1777")
        let approved = PullRequest(number: 412, url: "https://github.com/team/b/pull/412")
        let review = PullRequest(number: 1809, url: "https://github.com/team/a/pull/1809")
        let changes = PullRequest(number: 1812, url: "https://github.com/team/a/pull/1812")
        let links = [merged, approved, review, changes]
        let unread = SessionFacts.PullRequests(links)
        #expect(unread.lead?.request == changes)
        #expect(unread.lead?.tone.word == "Linked")
        #expect(unread.spokenStates == "4 linked")
        #expect(unread.countLabel == "4 linked")
        #expect(unread.besideLead == 3)

        let statuses = [
            merged.url: PullRequestStatus(state: .merged, title: "", headBranch: "a"),
            approved.url: PullRequestStatus(state: .open, title: "", headBranch: "b", reviewDecision: .approved),
            review.url: PullRequestStatus(state: .open, title: "", headBranch: "c", reviewDecision: .reviewRequired),
            changes.url: PullRequestStatus(state: .open, title: "", headBranch: "d", reviewDecision: .changesRequested)
        ]
        let all = SessionFacts.PullRequests(links, statuses: statuses)
        #expect(all.lead?.request == changes)
        #expect(all.spokenStates == "1 changes requested, 1 in review, 1 approved, 1 merged")
        #expect(all.countLabel == "3 open")
        #expect(all.besideLead == 2)

        let oneOpen = SessionFacts.PullRequests([merged, approved], statuses: statuses)
        #expect(oneOpen.lead?.request == approved)
        #expect(oneOpen.besideLead == 0)
        let settled = SessionFacts.PullRequests([merged], statuses: statuses)
        #expect(settled.lead?.request == merged)
        #expect(settled.countLabel == "0 open")
        #expect(settled.besideLead == 0)
        #expect(settled.lead?.tone.symbol == .merge)
        #expect(SessionFacts.PullRequests().lead == nil)
    }

    // Closed sorts under merged, and one not read yet waits under both.
    @Test func ranksPullRequestStatesByHowMuchTheyNeedThePerson() {
        let ranked: [PullRequestStatus.Readiness?] = [.changesRequested, .inReview, .approved, .draft, .merged, .closed, nil]
        let tones = ranked.map { PullRequestTone($0.map(PullRequestStatus.init(readiness:))) }
        #expect(tones.map(\.readiness) == ranked)
        #expect(tones.map(\.urgency) == Array(0..<ranked.count))
        #expect(tones.map(\.word) == ["Changes requested", "In review", "Approved", "Draft", "Merged", "Closed", "Linked"])
        #expect(tones.map(\.symbol) == [.pull, .pull, .pull, .draft, .merge, .closed, .pull])
        #expect(tones.map(\.dotIsRing) == [false, false, false, false, false, false, true])
    }

    // What may still need the person leads, newest first, and the merged and closed ones
    // follow, newest first too. A state not known yet counts as one that may need them.
    @Test func listsOpenPullRequestsFirstAndNewestFirstWithinEach() {
        let merged = PullRequest(number: 1, url: "https://github.com/team/a/pull/1")
        let open = PullRequest(number: 2, url: "https://github.com/team/a/pull/2")
        let unknown = PullRequest(number: 3, url: "https://github.com/team/b/pull/3")
        let closed = PullRequest(number: 4, url: "https://github.com/team/b/pull/4")
        let draft = PullRequest(number: 5, url: "https://github.com/team/c/pull/5")
        let requests = SessionFacts.PullRequests([merged, open, unknown, closed, draft], statuses: [
            merged.url: .init(state: .merged, title: "", headBranch: ""),
            open.url: .init(state: .open, title: "", headBranch: ""),
            closed.url: .init(state: .closed, title: "", headBranch: ""),
            draft.url: .init(state: .open, title: "", headBranch: "", isDraft: true)
        ])

        #expect(requests.ordered().map(\.request.number) == [5, 3, 2, 4, 1])
    }

    @Test func holdsTheOrderAnOpenCardStartedWith() {
        let first = PullRequest(number: 1, url: "https://github.com/team/a/pull/1")
        let second = PullRequest(number: 2, url: "https://github.com/team/a/pull/2")
        let third = PullRequest(number: 3, url: "https://github.com/team/a/pull/3")
        let held = SessionFacts.PullRequests([first, second]).ordered().map(\.id)
        #expect(held == [second.url, first.url])

        let statuses = [second.url: PullRequestStatus(state: .merged, title: "", headBranch: "")]
        let updated = SessionFacts.PullRequests([first, second], statuses: statuses)
        #expect(updated.ordered().map(\.request.number) == [1, 2])
        #expect(updated.ordered(holding: held).map(\.request.number) == [2, 1])
        #expect(updated.ordered(holding: held).first?.tone.word == "Merged")

        let added = SessionFacts.PullRequests([first, second, third], statuses: statuses)
        #expect(added.ordered(holding: held).map(\.request.number) == [3, 2, 1])

        let removed = SessionFacts.PullRequests([first, third], statuses: statuses)
        #expect(removed.ordered(holding: held).map(\.request.number) == [3, 1])
    }

    @Test func putsSettledArrivalsBelowHeldRowsAndOthersAbove() {
        let links = (1...6).map { PullRequest(number: $0, url: "https://github.com/team/a/pull/\($0)") }
        let held = SessionFacts.PullRequests(Array(links.prefix(2))).ordered().map(\.id)
        let requests = SessionFacts.PullRequests(links, statuses: [
            links[2].url: .init(state: .merged, title: "", headBranch: ""),
            links[4].url: .init(state: .closed, title: "", headBranch: ""),
            links[5].url: .init(state: .open, title: "", headBranch: "")
        ])
        #expect(requests.ordered(holding: held).map(\.request.number) == [6, 4, 2, 1, 5, 3])
    }

    @Test func ordersByWhenGitHubSaysEachWasOpened() {
        let fromTranscript = PullRequest(number: 9, url: "https://github.com/team/a/pull/9")
        let fromBranch = PullRequest(number: 4, url: "https://github.com/team/b/pull/4")
        let unread = PullRequest(number: 12, url: "https://github.com/team/c/pull/12")
        let day: TimeInterval = 86_400
        let requests = SessionFacts.PullRequests([fromTranscript, unread, fromBranch], statuses: [
            fromTranscript.url: .init(state: .open, title: "", headBranch: "",
                                      createdAt: Date(timeIntervalSince1970: 3 * day)),
            fromBranch.url: .init(state: .open, title: "", headBranch: "",
                                  createdAt: Date(timeIntervalSince1970: day))
        ])
        #expect(requests.ordered().map(\.request.number) == [12, 9, 4])
        #expect(requests.lead?.request == fromTranscript)
    }

    @Test func breaksTiesByLastLinkOnTheChipAndInTheCard() {
        let links = (1...3).map { PullRequest(number: $0, url: "https://github.com/team/a/pull/\($0)") }
        let latest = PullRequestStatus(state: .open, title: "", headBranch: "", createdAt: .now)
        let requests = SessionFacts.PullRequests(links, statuses: [
            links[0].url: latest, links[1].url: latest,
            links[2].url: .init(state: .open, title: "", headBranch: "", createdAt: .distantPast)
        ])
        #expect(requests.ordered().map(\.request.number) == [2, 1, 3])
        #expect(requests.lead?.request == links[1])
    }

    private func snapshot(branch: String, files: [(added: Int, removed: Int)] = []) -> GitSnapshot {
        var snapshot = GitSnapshot(state: .ready, branch: branch)
        snapshot.files = files.enumerated().map { index, counts in
            GitChange(path: "file-\(index).swift", kind: .modified, isStaged: false, isUnstaged: true,
                      added: counts.added, removed: counts.removed, isBinary: false)
        }
        return snapshot
    }

    // The transcript's running total stands in only until git has answered.
    @Test func countsTheTreeOnceGitHasAnswered() {
        var summary = SessionSummary()
        #expect(SessionFacts.Changes(snapshots: [], summary: summary) == nil)

        summary.added = 7
        summary.removed = 2
        #expect(SessionFacts.Changes(snapshots: [], summary: summary)
            == .init(files: 0, added: 7, removed: 2))

        #expect(SessionFacts.Changes(snapshots: [snapshot(branch: "main")], summary: summary) == nil)
        let trees = [snapshot(branch: "main", files: [(3, 1), (4, 0)]),
                     snapshot(branch: "other", files: [(1, 5)])]
        #expect(SessionFacts.Changes(snapshots: trees, summary: summary)
            == .init(files: 3, added: 8, removed: 6))
    }

    @Test func readsASessionsFactsFromItsLeadCheckout() {
        var session = ChatSession(projectID: UUID(), agent: .codex)
        session.worktreeBranch = "made/at-creation"
        let request = PullRequest(number: 7, url: "https://github.com/a/b/pull/7")
        session.pullRequests = [request]
        let status = PullRequestStatus(state: .open, title: "Seven", headBranch: "made/at-creation")
        let reviews = [PullRequestReviewStore.Loaded(pullRequest: request, status: status, reviews: [])]

        // Git has answered for neither folder: the branch the session was made on stands in.
        let waiting = SessionFacts(session: session, snapshots: [nil, nil], reviews: reviews,
                                   modelTitle: { $0 }, showsCost: true)
        #expect(waiting.branch == "made/at-creation")
        #expect(waiting.changes == nil)
        #expect(waiting.pullRequests.lead?.request == request)
        #expect(waiting.pullRequests.lead?.tone.readiness == .inReview)
        #expect(waiting.agent == .codex)

        // A clean tree is known to be clean only once every folder has answered.
        let partial = SessionFacts(session: session, snapshots: [snapshot(branch: "lead"), nil],
                                   reviews: [], modelTitle: { $0 }, showsCost: true)
        #expect(partial.branch == "lead")
        #expect(partial.changes == nil)
        let clean = SessionFacts(session: session,
                                 snapshots: [snapshot(branch: "lead"), snapshot(branch: "second")],
                                 reviews: [], modelTitle: { $0 }, showsCost: true)
        #expect(clean.changes == .init(files: 0, added: 0, removed: 0))
        #expect(SessionFacts(session: session, snapshots: [], reviews: [], modelTitle: { $0 },
                             showsCost: true).changes == nil)
    }

    // Each project answers for its own tree: which checkout it is, the branch that
    // checkout is on, and what it has changed.
    @Test func readsEachProjectFromItsOwnCheckout() {
        let leadID = UUID(), secondID = UUID(), folderID = UUID()
        let lead = SessionFacts.Checkout(
            SessionProject(projectID: leadID, worktreePath: "/tmp/lead", worktreeBranch: "made/at-creation"),
            project: Project(id: leadID, name: "code-station", path: "/tmp/code-station"), isLead: true,
            snapshot: nil)
        #expect(lead.kind == .lead)
        #expect(lead.name == "code-station")
        // A worktree knows its branch before git has answered, and nothing about its changes.
        #expect(lead.branch == "made/at-creation")
        #expect(lead.changes == nil)

        let second = SessionFacts.Checkout(
            SessionProject(projectID: secondID, worktreePath: "/tmp/second", worktreeBranch: "made/at-creation"),
            project: Project(id: secondID, name: "engineering", path: "/tmp/engineering"), isLead: false,
            snapshot: snapshot(branch: "topic", files: [(3, 1), (4, 0)]))
        #expect(second.kind == .worktree)
        #expect(second.branch == "topic")
        #expect(second.changes == .init(files: 2, added: 7, removed: 1))

        let folder = SessionFacts.Checkout(
            SessionProject(projectID: folderID), project: nil, isLead: false,
            snapshot: snapshot(branch: ""))
        #expect(folder.kind == .folder)
        #expect(folder.name == "Unknown project")
        #expect(folder.branch == nil)
        // A clean tree is a known answer, which is not the same as no answer yet.
        #expect(folder.changes == .init(files: 0, added: 0, removed: 0))
        #expect([lead, second, folder].map(\.kind.word) == ["LEAD", "WORKTREE", "FOLDER"])
    }

    @Test func countsTheProjectsOnTheChipOnlyFromTwo() {
        let state = SessionStateReading(tone: .idle, isNew: true)
        let one = SessionFacts.Checkout(id: UUID(), name: "code-station", kind: .lead, branch: "main")
        let two = SessionFacts.Checkout(id: UUID(), name: "engineering", kind: .worktree, branch: "main")
        #expect(SessionFactsChip.accessibilityLabel(
            state: state, facts: SessionFacts(branch: "main", projects: [one]), showsBranch: true)
                == "New session, branch main, session details")
        #expect(SessionFactsChip.accessibilityLabel(
            state: state, facts: SessionFacts(branch: "main", projects: [one, two]), showsBranch: true)
                == "New session, branch main, 2 projects, session details")
    }

    @Test func distinguishesNewSessionsFromFinishedAndRunningOnes() {
        #expect(SessionStateReading(tone: .idle, isNew: true).spokenWord == "New session")
        #expect(SessionStateReading(tone: .running, isNew: true).spokenWord == "Running")
    }

    @Test func constrainsPreviewToTheWindowBelowItsShortcut() {
        let layout = SessionFactsLayout(anchor: CGRect(x: 700, y: 40, width: 240, height: 36),
                                        bounds: CGSize(width: 960, height: 640))
        #expect(layout.width == 430)
        #expect(layout.height == 549)
        let narrow = SessionFactsLayout(anchor: CGRect(x: 80, y: 40, width: 240, height: 36),
                                        bounds: CGSize(width: 340, height: 400))
        #expect(narrow.width == 312)
        #expect(narrow.height == 309)
    }

}
