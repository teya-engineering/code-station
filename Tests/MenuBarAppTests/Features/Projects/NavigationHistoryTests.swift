import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct NavigationHistoryTests {
    private let store: ProjectStore
    private let scratch: ScratchDirectory

    init() {
        (store, scratch) = TestStore.make()
    }

    @Test func retracesTheTrailAndGoesForwardAgain() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let session = store.newSession(in: first.id)

        store.selectProject(first.id)
        store.selectSession(session.id)
        store.selectProject(second.id)

        #expect(store.canGoBack)
        #expect(!store.canGoForward)

        #expect(store.goBack())
        #expect(store.selection == .session(session.id))
        #expect(store.goBack())
        #expect(store.selection == nil)
        #expect(store.selectedProjectID == first.id)

        #expect(store.canGoForward)
        #expect(store.goForward())
        #expect(store.selection == .session(session.id))
        #expect(store.goForward())
        #expect(store.selectedProjectID == second.id)
        #expect(!store.canGoForward)
    }

    // Docker is reached through the library, so Back from it must land on the library
    // and then on the session the person came from.
    @Test func theToolsLibraryAndDockerAreStopsOnTheTrail() throws {
        let project = try TestStore.project(in: store, named: "api")
        let session = store.newSession(in: project.id)

        store.selectSession(session.id)
        store.selectTools()
        store.selectTool(.docker)

        #expect(store.selectedProject == nil)
        #expect(store.goBack())
        #expect(store.selection == .tools)
        #expect(store.goBack())
        #expect(store.selection == .session(session.id))
        #expect(store.goForward())
        #expect(store.goForward())
        #expect(store.selection == .tool(.docker))
    }

    @Test func arrivingSomewhereNewDropsWhatWasAhead() throws {
        let project = try TestStore.project(in: store, named: "api")
        let first = store.newSession(in: project.id)
        let second = store.newSession(in: project.id)
        let third = store.newSession(in: project.id)

        store.selectSession(first.id)
        store.selectSession(second.id)
        #expect(store.goBack())
        #expect(store.selection == .session(first.id))

        store.selectSession(third.id)
        #expect(!store.canGoForward)
        #expect(store.goBack())
        #expect(store.selection == .session(first.id))
    }

    // Opening what is already open is not a move, so the trail must not fill with copies
    // of it and swallow the way back.
    @Test func openingTheSamePlaceTwiceIsNotAMove() throws {
        let project = try TestStore.project(in: store, named: "api")
        let first = store.newSession(in: project.id)
        let second = store.newSession(in: project.id)

        store.selectSession(first.id)
        store.selectSession(second.id)
        store.selectSession(second.id)
        store.selectSession(second.id)

        #expect(store.goBack())
        #expect(store.selection == .session(first.id))
    }

    @Test func walksPastPlacesThatHaveLeftTheApp() throws {
        let project = try TestStore.project(in: store, named: "api")
        let kept = store.newSession(in: project.id)
        let deleted = store.newSession(in: project.id)
        let latest = store.newSession(in: project.id)

        store.selectSession(kept.id)
        store.selectSession(deleted.id)
        store.selectSession(latest.id)
        _ = store.removeSession(deleted.id)
        #expect(store.session(deleted.id) == nil)

        #expect(store.goBack())
        #expect(store.selection == .session(kept.id))
    }

    @Test func aTrailWithNothingLeftInItGoesNowhere() throws {
        let project = try TestStore.project(in: store, named: "api")
        let session = store.newSession(in: project.id)

        store.selectSession(session.id)
        #expect(!store.goBack())
        #expect(!store.goForward())
        #expect(store.selection == .session(session.id))
    }

    @Test func walkingBackReopensTheTabTheSessionWasLeftOn() throws {
        let project = try TestStore.project(in: store, named: "api")
        let first = store.newSession(in: project.id)
        let second = store.newSession(in: project.id)

        store.selectSession(first.id)
        store.noteSessionTab(.explorer, for: first.id)
        store.selectSession(second.id)
        store.noteSessionTab(.troubleshoot, for: second.id)

        #expect(store.goBack())
        #expect(store.sessionOpenRequest == SessionOpenRequest(sessionID: first.id,
                                                               destination: .explorer))
        #expect(store.goForward())
        #expect(store.sessionOpenRequest == SessionOpenRequest(sessionID: second.id,
                                                               destination: .troubleshoot))
    }

    // Opening the Design tab with no board behind it starts a new Design, which walking
    // the trail must never do.
    @Test func walkingBackToARemovedDesignOpensTheConversation() throws {
        let project = try TestStore.project(in: store, named: "api")
        let first = store.newSession(in: project.id)
        let second = store.newSession(in: project.id)

        store.selectSession(first.id)
        store.noteSessionTab(.design, for: first.id)
        store.selectSession(second.id)

        #expect(store.goBack())
        #expect(store.sessionOpenRequest == SessionOpenRequest(sessionID: first.id,
                                                               destination: .conversation))
    }

    @Test func aSessionNeverLeftOnATabOpensItsConversation() throws {
        let project = try TestStore.project(in: store, named: "api")
        let opened = store.newSession(in: project.id)
        let untouched = store.newSession(in: project.id)

        store.noteSessionTab(.changes, for: opened.id)

        #expect(store.lastTab(of: opened.id) == .changes)
        #expect(store.lastTab(of: untouched.id) == .conversation)
    }

    @Test func theTrailIsCappedAtItsLimit() {
        var history = NavigationHistory()
        for _ in 0..<(NavigationHistory.limit + 50) {
            history.visit(.session(UUID()))
        }
        #expect(history.back.count == NavigationHistory.limit)
    }
}
