import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

@MainActor
@Suite(.serialized)
struct HypeCaptionLayoutTests {
    private let longAnswer = (0..<30).map { "Paragraph \($0). " + String(repeating: "The retry keeps its original key. ", count: 6) }
        .joined(separator: "\n\n") + "\n\n```swift\n" + String(repeating: "let key = request.idempotencyKey\n", count: 40) + "```"

    @Test func longMarkdownAndCodeStayCappedAtNarrowWidthsAndLargeText() {
        for width: CGFloat in [320, 600, 720] {
            for scale: CGFloat in [1, 1.5] {
                let turn = HypeTurnTests.turn(answer: longAnswer)
                let host = NSHostingController(rootView:
                    HypeCaption(turn: turn, state: HypeStageState(), agent: "Codex", projectPath: "/repo",
                                textScale: scale, trouble: nil, canReview: true, reviewChanges: {}, notices: nil) { EmptyView() }
                        .environment(\.textScale, scale)
                        .environment(TooltipPresenter())
                        .environment(DialogPresenter())
                        .environment(MenuPresenter()))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 4000))
                #expect(size.width <= width)
                #expect(size.height < ScrollCap.short * scale + 260)
                #expect(size.height > ScrollCap.short * scale)
            }
        }
    }

    @Test func stageFitsAcrossAppearancesAndReadingStates() async throws {
        for dark in [false, true] {
            for width: CGFloat in [500, 1200] {
                for phase in [HypeTurn.Phase.running, .asking, .done, .failed, .empty] {
                    let state = HypeStageState()
                    var turn = phase == .empty ? HypeTurn() : HypeTurnTests.turn(
                        answer: phase == .done ? longAnswer : "The guard is in place. I am checking that a timed-out payment can retry without creating a second charge.",
                        live: .init(busy: phase == .running || phase == .asking))
                    turn.phase = phase
                    let shift = Date().timeIntervalSince(HypeTurnTests.start) - 138
                    turn.started = turn.started.addingTimeInterval(shift)
                    turn.ended = turn.ended?.addingTimeInterval(shift)
                    let request = PermissionRequest(id: "tests", toolName: "Bash", title: "Run the integration tests?",
                                                    subject: "./mvnw verify -Pintegration-tests", detail: "Starts a local test container.",
                                                    input: Data(), suggestions: nil, alwaysTitle: nil, questions: [])
                    let view = HypeStage(turn: turn, state: state, agent: "Codex", contextFraction: 0.25,
                                         projectPath: "/repo", textScale: 1, diff: { _, _ in [] }, reviewChanges: {},
                                         openChange: { _ in }, showInExplorer: { _ in }, allowsReturn: false, allow: nil) {
                        PermissionCard(request: request, workingDirectories: ["/repo"], projectPath: "/repo", wrapsActions: true) { _ in }
                    }
                    .with(trouble: phase == .failed ? .stalled : nil, canReview: true,
                          notices: AnyView(Text("Connection interrupted. Retry is available in the session.")))
                    .appOverlays()
                    .environment(\.colorScheme, dark ? .dark : .light)
                    let host = NSHostingController(rootView: view)
                    host.sizingOptions = []
                    let size = CGSize(width: width, height: 700)
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                          styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.contentViewController = host
                    window.setContentSize(size)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.center()
                    let folder = ProcessInfo.processInfo.environment["HYPE_CAPTION_PREVIEWS"]
                    if folder != nil { window.makeKeyAndOrderFront(nil) }
                    window.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(300))
                    host.view.layoutSubtreeIfNeeded()
                    let measured = host.sizeThatFits(in: size)
                    #expect(host.view.bounds.size == size)
                    #expect(measured.width <= size.width)
                    #expect(measured.height <= size.height)
                    if phase != .empty {
                        #expect(state.requestFrame.width > 0)
                    }
                    if let folder {
                        try capture(host.view, folder: folder, name: "\(phase)-\(dark ? "dark" : "light")-\(Int(width))")
                        if width == 1200 && phase == .running {
                            state.historyOpen = true
                            try await Task.sleep(for: .milliseconds(300))
                            try capture(host.view, folder: folder, name: "history-\(dark ? "dark" : "light")")
                            state.escape()
                            state.pinned = "src/api/retry.ts"
                            try await Task.sleep(for: .milliseconds(300))
                            try capture(host.view, folder: folder, name: "file-\(dark ? "dark" : "light")")
                            state.escape()
                            state.pick(1, in: turn)
                            try await Task.sleep(for: .milliseconds(300))
                            try capture(host.view, folder: folder, name: "replay-\(dark ? "dark" : "light")")
                            state.escape()
                            #expect(!state.claimsEscape)
                        }
                    }
                    window.close()
                    window.contentViewController = nil
                }
            }
        }
    }

    private func capture(_ view: NSView, folder: String, name: String) throws {
        view.layoutSubtreeIfNeeded()
        let rendered = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        let bitmap = try #require(rendered)
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
