import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SessionFeedTests {
    private static let worksThenAsks = #"""
    printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Working."}]}}'
    wait_for "$folder/ask"
    printf '%s\n' '{"type":"control_request","request_id":"question","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"Which option?","header":"Choice","options":[{"label":"One","description":"First"},{"label":"Two","description":"Second"}]}]},"requires_user_interaction":true}}'
    wait_for "$folder/finish"
    """#

    // The timer is set far out so each test decides when the feed looks for changes.
    private func feed(_ fixture: RunnerHarness) -> SessionFeed {
        SessionFeed(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache(),
                    interval: .seconds(3600))
    }

    @Test func aWatchStartsWithTheWholeConversationBeforeItReturns() throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.worksThenAsks)
        defer { fixture.tearDown() }
        let feed = feed(fixture)
        var events: [SessionFeed.Event] = []

        let watch = feed.watch(fixture.session.id) { events.append($0) }

        #expect(watch != nil)
        guard case .snapshot(let snapshot)? = events.first, events.count == 1 else {
            Issue.record("expected one snapshot, got \(events)")
            return
        }
        #expect(snapshot.header.title == fixture.session.title)
        #expect(snapshot.messages.isEmpty)
        #expect(snapshot.permission == nil)
        #expect(feed.watch(UUID()) { _ in } == nil)
    }

    @Test func onlyWhatMovedIsSentAndAQuietSessionSendsNothing() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.worksThenAsks)
        defer { fixture.tearDown() }
        let feed = feed(fixture)
        let id = fixture.session.id
        var updates: [RemoteUpdate] = []
        let watch = try #require(feed.watch(id) { event in
            if case .update(let update) = event { updates.append(update) }
        })
        defer { feed.stopWatching(watch) }

        fixture.runner.send("Work", sessionID: id)
        #expect(await waitUntil {
            fixture.store.transcript(of: id).contains { $0.text.contains("Working.") }
        })
        feed.refresh()

        let update = try #require(updates.last)
        let changed = update.changed ?? []
        #expect(changed.contains { $0.text?.contains("Work") == true })
        #expect(changed.contains { $0.text?.contains("Working.") == true || $0.textAppend?.contains("Working.") == true })
        #expect(update.header?.isBusy == true)

        let sent = updates.count
        feed.refresh()
        #expect(updates.count == sent)
    }

    @Test func aQuestionIsSentWhenItIsAskedAndClearedWhenItIsAnswered() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.worksThenAsks)
        defer { fixture.tearDown() }
        let feed = feed(fixture)
        let id = fixture.session.id
        var updates: [RemoteUpdate] = []
        let watch = try #require(feed.watch(id) { event in
            if case .update(let update) = event { updates.append(update) }
        })
        defer { feed.stopWatching(watch) }

        fixture.runner.send("Work", sessionID: id)
        try Data().write(to: fixture.scratch.path("ask"))
        let request = try #require(await waitFor { fixture.runner.question(id) })
        feed.refresh()
        #expect(updates.last?.permission?.id == "question")
        #expect(updates.last?.permission?.kind == "question")

        fixture.runner.answer(request, with: .answers(["Which option?": "Two"]), sessionID: id)
        feed.refresh()
        #expect(updates.last?.permissionCleared == true)
    }

    @Test func aDeletedSessionEndsItsWatch() throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.worksThenAsks)
        defer { fixture.tearDown() }
        let feed = feed(fixture)
        var ended = 0
        let watch = try #require(feed.watch(fixture.session.id) { event in
            if case .ended = event { ended += 1 }
        })

        try fixture.store.removeSession(fixture.session.id).get()
        feed.refresh()
        feed.refresh()

        #expect(ended == 1)
        feed.resync(watch)
        #expect(ended == 1, "a watch that ended sends nothing more")
    }

    @Test func theTranscriptStaysInMemoryUntilTheLastWatcherLeaves() async throws {
        let fixture = try RunnerHarness(agent: .claudeCode, script: Self.worksThenAsks)
        defer { fixture.tearDown() }
        let feed = feed(fixture)
        let id = fixture.session.id
        // An open session is held for the window as well, which would hide the feed's own hold.
        fixture.store.selection = nil
        #expect(fixture.store.loadedTranscript(of: id) == nil)

        let first = try #require(feed.watch(id) { _ in })
        let second = try #require(feed.watch(id) { _ in })
        #expect(fixture.store.loadedTranscript(of: id) != nil)

        feed.stopWatching(first)
        #expect(fixture.store.loadedTranscript(of: id) != nil)

        feed.stopWatching(second)
        #expect(await waitUntil { fixture.store.loadedTranscript(of: id) == nil })
    }

    private func waitFor<Value>(_ read: @escaping () -> Value?) async -> Value? {
        var value: Value?
        _ = await waitUntil {
            value = read()
            return value != nil
        }
        return value
    }
}
