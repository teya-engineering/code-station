import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// Reports the height a view asks for when it is offered one, which is how a sheet that
// cannot be made shorter gives itself away.
private struct HeightProbe: Layout {
    let report: @Sendable (CGFloat) -> Void

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(proposal)
        report(size.height)
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
                       cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
    }
}

@MainActor
private final class MeasuredHeight {
    var value: CGFloat = 0
}

// A sheet that asks for more height than the window it opens over is clipped rather than
// shrunk, and it is clipped from the middle out, so both of its ends go: the header at
// the top and the footer, with the Create button in it, at the bottom. The new session
// sheet grows once the branch check comes back, so it has to be able to give that height
// up again when the window is short.
struct NewSessionSheetSizeTests {
    private let testPreferences = TestPreferences()

    @MainActor
    @Test(arguments: [0, 200])
    func importKeepsItsActionsWithinAShortWindow(sessionCount: Int) throws {
        let (store, scratch) = TestStore.make()
        defer { withExtendedLifetime(scratch) {} }
        let project = try TestStore.project(in: store)
        let candidates = (0..<sessionCount).map { i in
            ExternalSessionCandidate(sessionID: "session-\(i)", agent: AgentKind.allCases[i % 3],
                file: scratch.path("history"), cwd: project.path, title: "Session \(i)",
                firstPrompt: "Hello", startedAt: nil, lastActivity: Date(), gitBranch: "main", bytes: 0)
        }
        let request = SessionImportRequest(folder: project.path, projectID: project.id,
                                           roots: [:], candidates: candidates)
        let measured = MeasuredHeight()
        let host = NSHostingView(rootView: HeightProbe(report: { height in
            MainActor.assumeIsolated { measured.value = height }
        }) {
            ImportSessionsView(request: request) { _ in }
                .environment(store)
                .environment(MenuPresenter())
                .environment(TooltipPresenter())
        })
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 800)
        host.layoutSubtreeIfNeeded()
        #expect(measured.value > 200)
        host.frame = NSRect(x: 0, y: 0, width: 620, height: 200)
        host.layoutSubtreeIfNeeded()
        #expect(measured.value <= 200)
    }

    @MainActor
    @Test func theSheetGivesUpHeightToAShortWindow() throws {
        let settings = AppSettings(
            agentAvatarURL: URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("avatar.png"),
            preferences: scratchDefaults())
        let measured = MeasuredHeight()
        let host = NSHostingView(rootView: HeightProbe(report: { height in MainActor.assumeIsolated { measured.value = height } }) {
            NewSessionView(project: Project(name: "probe", path: NSTemporaryDirectory())) { _ in }
                .environment(SessionRunner(store: TestStore.make().store, preferences: testPreferences.store, paths: [:]))
                .environment(DialogPresenter())
                .environment(MenuPresenter())
                .environment(TooltipPresenter())
                .environment(settings)
        })

        host.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
        host.layoutSubtreeIfNeeded()
        let asked = measured.value
        #expect(asked > 200)

        host.frame = NSRect(x: 0, y: 0, width: 560, height: 200)
        host.layoutSubtreeIfNeeded()
        #expect(measured.value <= 200)
    }

    // A workspace with many projects folds the ready ones to a line each, and the strip
    // above them is pinned, so the sheet still has to give its height up to a short window.
    @MainActor
    @Test func theWorkspaceSheetGivesUpHeightToAShortWindow() throws {
        let (store, scratch) = TestStore.make()
        defer { withExtendedLifetime(scratch) {} }
        let projects = try (0..<9).map { try TestStore.project(in: store, named: "member-\($0)") }
        let workspace = ProjectWorkspace(name: "Retention", projectIDs: projects.map(\.id),
                                         leadProjectID: projects[0].id)
        let settings = AppSettings(
            agentAvatarURL: URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("avatar.png"),
            preferences: scratchDefaults())
        let measured = MeasuredHeight()
        let host = NSHostingView(rootView: HeightProbe(report: { height in MainActor.assumeIsolated { measured.value = height } }) {
            NewWorkspaceSessionView(workspace: workspace) { _ in }
                .environment(store)
                .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
                .environment(DialogPresenter())
                .environment(MenuPresenter())
                .environment(TooltipPresenter())
                .environment(settings)
        })

        host.frame = NSRect(x: 0, y: 0, width: 780, height: 900)
        host.layoutSubtreeIfNeeded()
        #expect(measured.value > 400)

        host.frame = NSRect(x: 0, y: 0, width: 780, height: 240)
        host.layoutSubtreeIfNeeded()
        #expect(measured.value <= 240)
    }
}
