import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The line under a session's title must never call a session that has started
// "not started", and must only say "finished" once the agent has actually answered.
struct SessionActivityLineTests {

    private func line(busy: Bool = false, failed: Bool = false, replied: Bool = false,
                      finished: Bool = false, lastTool: String? = nil) -> String {
        SessionActivity.line(permission: nil, runningTool: nil, root: "/tmp", lastTool: lastTool,
                             finished: finished, busy: busy, failed: failed, replied: replied)
    }

    @Test func aSessionNobodyWroteInHasNotStarted() {
        #expect(line() == SessionActivity.notStarted)
    }

    @Test func anAnsweredChatWithNoToolsIsFinished() {
        #expect(line(replied: true) == "finished")
    }

    // A follow-up that only writes text has no call to name while it runs.
    @Test func aTurnWithNoToolYetIsWorking() {
        #expect(line(busy: true) == "working")
        #expect(line(busy: true, replied: true) == "working")
    }

    @Test func aFailedTurnSaysSo() {
        #expect(line(failed: true, replied: true) == "failed")
    }

    @Test func aBusyTurnAfterAToolStillNamesTheLastOne() {
        #expect(line(busy: true, lastTool: "Bash · ls") == "last: Bash · ls")
    }

    // MARK: - Whether the agent answered

    @Test func aReplyCountsAsAnswered() {
        let summary = SessionSummary.of([ChatMessage(role: .user, text: "Hi"),
                                         ChatMessage(role: .assistant, text: "Hello")],
                                        projectPath: "/tmp")
        #expect(summary.replied == true)
    }

    // A turn that could not start takes its empty reply back, leaving the prompt last.
    @Test func aPromptWithNoReplyIsNotAnswered() {
        let summary = SessionSummary.of([ChatMessage(role: .user, text: "Hi")], projectPath: "/tmp")
        #expect(summary.replied == false)
    }

    // A stop before the agent said anything leaves an empty reply and the app's note.
    @Test func aReplyStoppedBeforeAnyOutputIsNotAnswered() {
        let summary = SessionSummary.of([ChatMessage(role: .user, text: "Hi"),
                                         ChatMessage(role: .assistant),
                                         ChatMessage(role: .system, text: "Stopped.")],
                                        projectPath: "/tmp")
        #expect(summary.replied == false)
    }

    @Test func anAppNoteAfterAReplyKeepsItAnswered() {
        let summary = SessionSummary.of([ChatMessage(role: .user, text: "Hi"),
                                         ChatMessage(role: .assistant, text: "Hello"),
                                         ChatMessage(role: .system, text: "Context cleared.")],
                                        projectPath: "/tmp")
        #expect(summary.replied == true)
    }

    // An index saved before replies were tracked only knows that someone wrote.
    @Test func anOlderSummaryFallsBackToHavingMessages() {
        #expect(SessionSummary(lastMessageAt: Date()).hasReply)
        #expect(!SessionSummary().hasReply)
    }
}
