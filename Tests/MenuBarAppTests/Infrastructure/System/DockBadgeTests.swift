import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The Dock badge is how someone in another app learns a session is waiting on them, so it
// has to follow each question as it arrives and clear as soon as it is answered.
@MainActor
struct DockBadgeTests {
    @Test func theBadgeFollowsQuestionsAsTheyArriveAndAreAnswered() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: #"""
        printf '%s\n' '{"type":"control_request","request_id":"first","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"npm test"}}}'
        wait_for "$folder/next"
        printf '%s\n' '{"type":"control_request","request_id":"second","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"npm run lint"}}}'
        wait_for "$folder/finish"
        """#)
        defer { fixture.tearDown() }
        let id = fixture.session.id
        var shown: [String?] = []
        let badge = DockBadge(store: fixture.store, runner: fixture.runner) { shown.append($0) }

        badge.start()
        #expect(shown.isEmpty)

        fixture.runner.send("go", sessionID: id)
        #expect(await waitUntil { shown.last == "1" })

        fixture.runner.answer(try #require(fixture.runner.question(id)), with: .allowOnce, sessionID: id)
        #expect(await waitUntil { shown.last == .some(nil) })

        try Data().write(to: fixture.scratch.path("next"))
        #expect(await waitUntil { shown.last == "1" })
        #expect(shown == ["1", nil, "1"])
    }
}
