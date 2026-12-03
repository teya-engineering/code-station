import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

// The launch panel sets the team on the team card itself: the worker tiles are the
// count, and the verifier is said in two words.
@MainActor
struct SwarmLaunchPanelTests {
    private func draft(lead: AgentKind = .claudeCode, installed: [AgentKind] = [.claudeCode, .codex],
                       task: String = "") -> SwarmLaunchDraft {
        SwarmLaunchDraft(lead: lead, installed: installed, composer: .init(text: task))
    }

    @Test func theSlotPickedIsTheLastWorker() {
        var draft = draft()
        #expect(draft.workers == nil)
        draft.pickSlot(4)
        #expect(draft.workers == 4)
        #expect(draft.hints.sessions == 6)
        // A team of one is not offered, so the first slot gives the smallest team.
        draft.pickSlot(1)
        #expect(draft.workers == 2)
        draft.pickSlot(6)
        #expect(draft.workers == 6)
    }

    @Test func arrowsWalkTheSlotsAndStepBackToAuto() {
        var draft = draft()
        draft.stepWorkers(-1)
        #expect(draft.workers == nil)
        draft.stepWorkers(1)
        #expect(draft.workers == 2)
        draft.stepWorkers(1)
        #expect(draft.workers == 3)
        draft.stepWorkers(-1)
        draft.stepWorkers(-1)
        #expect(draft.workers == nil)
        for _ in 0..<9 { draft.stepWorkers(1) }
        #expect(draft.workers == 6)
    }

    @Test func autoHandsTheCountBackAndGivesItUp() {
        var draft = draft()
        draft.toggleAuto()
        #expect(draft.workers == 3)
        draft.pickSlot(5)
        draft.toggleAuto()
        #expect(draft.workers == nil)
        #expect(draft.hints.sessions == nil)
    }

    @Test func theVerifierIsSaidInTwoWords() {
        var draft = draft()
        #expect(draft.verifierAgent == .codex)
        #expect(draft.verifierCaption == "fresh eyes")
        #expect(!draft.verifierRepeatsWorkers)

        draft.verifierAgent = draft.agent
        #expect(draft.verifierCaption == "same as workers")
        #expect(draft.verifierRepeatsWorkers)

        draft.verifies = false
        #expect(draft.verifierCaption == "off")
        #expect(!draft.verifierRepeatsWorkers)
        #expect(draft.hints.verifierAgent == nil)
    }

    @Test func aWireRunsFromOneTileToTheNext() {
        let wire = Wire(from: CGPoint(x: 108, y: 37), to: CGPoint(x: 15, y: 74))
        #expect(wire.point(at: 0) == wire.from)
        #expect(wire.point(at: 1) == wire.to)
        // It leaves straight down, so early on it has dropped but not yet moved across.
        let early = wire.point(at: 0.1)
        #expect(early.y > wire.from.y)
        #expect(abs(early.x - wire.from.x) < 3)
        #expect(wire.path(in: .zero).boundingRect.height == 37)
    }

    @Test func breathingContentCanTrailTheSharedBeat() throws {
        let first = BreathingCopyView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        let second = BreathingCopyView(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        first.show(AnyView(Color.red), period: Breath.period, depth: 0.45)
        second.show(AnyView(Color.red), period: Breath.period, depth: 0.45, delay: 0.4)
        let lead = try #require(first.breathOffset)
        let trail = try #require(second.breathOffset)
        let behind = (lead - trail + Breath.period).truncatingRemainder(dividingBy: Breath.period)
        #expect(abs(behind - 0.4) < 0.05)
    }

    private func panel(_ draft: SwarmLaunchDraft, branch: String? = "code-station/7c41b2cd",
                       nonGit: String? = nil) -> NSHostingView<some View> {
        let host = NSHostingView(rootView: SwarmLaunchPanel(
            draft: .constant(draft), lead: .claudeCode, installed: [.claudeCode, .codex],
            baseBranch: branch, nonGitProject: nonGit, queued: false, start: { true }, close: {})
            .environment(DialogPresenter())
            .environment(MenuPresenter())
            .environment(TooltipPresenter())
            .fixedSize())
        host.layoutSubtreeIfNeeded()
        return host
    }

    // The team card holds its rows in place, so shaping the team never moves the footer.
    @Test func thePanelKeepsItsSizeWhateverTheTeam() {
        var auto = draft(task: "Move the settings screens onto the shared form rows.")
        let resting = panel(auto).fittingSize
        #expect(resting.width == SwarmMetrics.launchWidth)

        auto.pickSlot(6)
        #expect(panel(auto).fittingSize == resting)
        auto.verifies = false
        #expect(panel(auto).fittingSize == resting)
        #expect(panel(draft()).fittingSize == resting)
        #expect(panel(auto, branch: nil).fittingSize == resting)
        // The warning is the one thing that adds a row.
        #expect(panel(auto, nonGit: "notes").fittingSize.height > resting.height)
    }
}
