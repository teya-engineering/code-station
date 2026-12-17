import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@Suite("Global command search")
struct GlobalCommandPaletteTests {
    private let testPreferences = TestPreferences()
    @MainActor
    @Test func escapeClearsTheSearchBeforeReturningToTheSidebar() async throws {
        let (store, _) = TestStore.make()
        let controller = GlobalCommandPaletteController()
        controller.open()
        let host = NSHostingController(rootView: GlobalCommandPalette(openSettings: {})
            .environment(store)
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(controller)
            .appOverlays())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        defer { window.contentViewController = nil }
        window.layoutIfNeeded()
        #expect(await waitUntil { window.firstResponder is NSTextView })
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.insertText("no-such-destination", replacementRange: NSRange(location: NSNotFound, length: 0))
        await Task.yield()

        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        window.sendEvent(escape)
        #expect(await waitUntil { editor.string.isEmpty })
        #expect(controller.isPresented)
        #expect(controller.sidebarFocusRequest == 0)

        #expect(window.performKeyEquivalent(with: escape))
        #expect(await waitUntil { !controller.isPresented })
        #expect(controller.sidebarFocusRequest == 1)
    }

    @Test func ranksAttentionBeforeRecentWorkAndNavigation() {
        let recent = item(.session(UUID()), category: .sessions, group: .recent,
                          title: "Recent session", priority: 2)
        let action = item(.settings, category: .actions, group: .actions,
                          title: "Open Settings", priority: 5)
        let attention = item(.session(UUID()), category: .sessions, group: .needsYou,
                             title: "Needs review", priority: 0)
        let project = item(.project(UUID()), category: .projects, group: .projects,
                           title: "Payments", priority: 3)

        let results = GlobalCommandSearch.results(
            in: [recent, action, attention, project], query: "", category: .all)

        #expect(results.map(\.title)
                == ["Needs review", "Recent session", "Payments", "Open Settings"])
    }

    @Test func everyQueryWordCanMatchAcrossTheRow() {
        let match = GlobalCommandItem(
            destination: .session(UUID()),
            category: .sessions,
            group: .recent,
            title: "Fix command palette",
            subtitle: "Code Station · Waiting for review",
            keywords: "sidebar navigation",
            priority: 2)
        let other = item(.project(UUID()), category: .projects, group: .projects,
                         title: "Command tools", priority: 3)

        let results = GlobalCommandSearch.results(
            in: [other, match], query: "command station navigation", category: .all)

        #expect(results.map(\.id) == [match.id])
    }

    @Test func categoryKeepsOnlyItsOwnResults() {
        let session = item(.session(UUID()), category: .sessions, group: .recent,
                           title: "Fix checkout", priority: 2)
        let project = item(.project(UUID()), category: .projects, group: .projects,
                           title: "Checkout", priority: 3)

        let results = GlobalCommandSearch.results(
            in: [project, session], query: "checkout", category: .projects)

        #expect(results.map(\.id) == [project.id])
    }

    @Test func aWorkspaceKeepsOnlyWhatBelongsToItAndTheActions() {
        let workspace = UUID()
        let other = UUID()
        var inside = item(.session(UUID()), category: .sessions, group: .recent,
                          title: "Read the logs", priority: 2)
        inside.workspaces = [workspace]
        var elsewhere = item(.session(UUID()), category: .sessions, group: .recent,
                             title: "Read the docs", priority: 2)
        elsewhere.workspaces = [other]
        let standalone = item(.session(UUID()), category: .sessions, group: .recent,
                              title: "Read the code", priority: 2)
        var shared = item(.project(UUID()), category: .projects, group: .projects,
                          title: "Reader", priority: 3)
        shared.workspaces = [workspace, other]
        let action = item(.settings, category: .actions, group: .actions,
                          title: "Open Settings", priority: 5)
        let all = [inside, elsewhere, standalone, shared, action]

        let scoped = GlobalCommandSearch.results(in: all, query: "", category: .all,
                                                 workspace: workspace)
        #expect(scoped.map(\.title) == ["Read the logs", "Reader", "Open Settings"])

        let searched = GlobalCommandSearch.results(in: all, query: "read", category: .sessions,
                                                   workspace: workspace)
        #expect(searched.map(\.title) == ["Read the logs"])

        let everywhere = GlobalCommandSearch.results(in: all, query: "read", category: .all)
        #expect(everywhere.count == 4)
    }

    @MainActor
    @Test func theWorkspaceInViewIsTheOpenPageOrTheOpenSessionsOwn() throws {
        let (store, _) = TestStore.make()
        let project = try TestStore.project(in: store, named: "api")
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        let inside = try #require(store.newSession(in: workspace.id, projects: []))
        let standalone = store.newSession(in: project.id)

        store.selectWorkspace(workspace.id)
        #expect(store.workspaceInView?.id == workspace.id)

        store.selectSession(inside.id)
        #expect(store.workspaceInView?.id == workspace.id)

        store.selectSession(standalone.id)
        #expect(store.workspaceInView == nil)

        store.selectProject(project.id, revealingInSidebar: false)
        #expect(store.workspaceInView == nil)
    }

    @MainActor
    @Test func aLongWorkspaceNameIsCutOnTheFilterChip() {
        #expect(GlobalCommandPalette.shortName("Logs") == "Logs")
        let long = GlobalCommandPalette.shortName("Production incident follow up for payments")
        #expect(long == "Production incident follow…")
        #expect(long.count <= 28)
    }

    @Test func anExactTitleWinsInsideTheSamePriority() {
        let containing = item(.project(UUID()), category: .projects, group: .projects,
                              title: "Payments API", priority: 3)
        let exact = item(.project(UUID()), category: .projects, group: .projects,
                         title: "Payments", priority: 3)

        let results = GlobalCommandSearch.results(
            in: [containing, exact], query: "payments", category: .all)

        #expect(results.map(\.id) == [exact.id, containing.id])
    }

    @Test func resultWindowLoadsBoundedPages() {
        var window = GlobalCommandResultWindow(openingPage: 3, step: 2)
        let results = Array(0..<8)

        #expect(Array(window.visibleResults(in: results)) == [0, 1, 2])
        #expect(window.hasMore(totalCount: results.count))

        window.loadMore(totalCount: results.count)
        #expect(Array(window.visibleResults(in: results)) == [0, 1, 2, 3, 4])

        window.loadMore(totalCount: results.count)
        window.loadMore(totalCount: results.count)
        #expect(Array(window.visibleResults(in: results)) == results)
        #expect(!window.hasMore(totalCount: results.count))
    }

    @Test func resultWindowResetsToItsOpeningPage() {
        var window = GlobalCommandResultWindow(openingPage: 2, step: 3)
        let results = Array(0..<6)

        window.loadMore(totalCount: results.count)
        window.reset()

        #expect(Array(window.visibleResults(in: results)) == [0, 1])
    }

    private func item(_ destination: GlobalCommandDestination,
                      category: GlobalCommandCategory,
                      group: GlobalCommandGroup,
                      title: String,
                      priority: Int) -> GlobalCommandItem {
        GlobalCommandItem(destination: destination,
                          category: category,
                          group: group,
                          title: title,
                          subtitle: "",
                          priority: priority)
    }
}
