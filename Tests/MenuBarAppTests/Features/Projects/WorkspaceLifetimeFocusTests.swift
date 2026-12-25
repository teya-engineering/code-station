import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The Lifetime card keeps its day controls laid out while the rule is off, so it can
// grow by their real height. Focus moving through the window, as it does whenever a
// menu opens or closes, must never reach them and turn the rule on.
@MainActor
@Suite(.serialized)
struct WorkspaceLifetimeFocusTests {
    private let testPreferences = TestPreferences()

    @Test func focusMovingThroughThePageLeavesTheRuleOff() async throws {
        let (store, scratch) = TestStore.make()
        let settings = AppSettings(agentAvatarURL: scratch.path("avatar.png"),
                                   preferences: scratchDefaults())
        let project = try TestStore.project(in: store, named: "code-station")
        let workspace = try #require(store.addWorkspace(name: "Kept", projectIDs: [project.id],
                                                        leadProjectID: project.id))
        let view = WorkspaceDetailView(workspaceID: workspace.id)
            .environment(store)
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(DialogPresenter())
            .environment(TerminalStore())
            .environment(WorkingTreeWatch(inspect: { _ in 0 }))
            .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
            .environment(settings)
            .appOverlays()
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = hosting
        window.setContentSize(CGSize(width: 1200, height: 900))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #expect(await layoutSettles(window.contentView) { window.contentView?.subviews.isEmpty == false })

        for _ in 0..<40 {
            window.selectNextKeyView(nil)
            try await Task.sleep(for: .milliseconds(20))
        }
        window.makeFirstResponder(nil)
        try await Task.sleep(for: .milliseconds(200))

        #expect(store.workspace(workspace.id)?.removeWhenEmptyAfterDays == nil)
    }
}
