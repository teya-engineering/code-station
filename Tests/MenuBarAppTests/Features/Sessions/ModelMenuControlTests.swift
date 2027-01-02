import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The menu behind the real model pill, opened and picked from in a window.
@MainActor
@Suite(.serialized)
struct ModelMenuControlTests {
    @Test func picksFromTheOpenMenuReachTheSessionAndCloseIt() async throws {
        _ = NSApplication.shared
        let harness = try RunnerHarness(agent: .claudeCode, script: "exit 0")
        defer { harness.tearDown() }
        let id = harness.session.id
        let host = NSHostingController(rootView: VStack(alignment: .leading) {
            Spacer()
            SessionRunSettingsControls(sessionID: id)
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .appOverlays()
        .environment(harness.store)
        .environment(harness.runner)
        .environment(AppSettings(preferences: harness.scratch.preferences.store)))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 900, height: 600))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func modelPill(in view: NSView) -> NSView? {
            if view.identifier?.rawValue.hasPrefix("The model this session will use") == true { return view }
            return view.subviews.lazy.compactMap { modelPill(in: $0) }.first
        }
        #expect(await layoutSettles(host.view) { modelPill(in: host.view) != nil })
        let pill = frame(of: try #require(modelPill(in: host.view)), in: host.view)
        let opener = CGPoint(x: pill.midX, y: pill.midY)
        try click(opener, in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
        let menu = frame(of: try #require(scrollView(in: host.view)), in: host.view)
        #expect(menu.width == TileMenuMetrics.width - 2 * Space.sm)
        func row(_ index: Int) -> CGPoint {
            CGPoint(x: menu.midX,
                    y: menu.minY + TileMenuMetrics.heading + (CGFloat(index) + 0.5) * TileMenuMetrics.row)
        }

        // Each pick closes the menu, so it is opened again for the next.
        func pick(_ index: Int, reopen: Bool = true) async throws {
            if reopen {
                try click(opener, in: window)
                #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
            }
            try click(row(index), in: window)
            #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        }

        // Sonnet, the third row, then Opus, the second.
        try await pick(2, reopen: false)
        #expect(harness.store.session(id)?.settings?.model == "sonnet")
        try await pick(1)
        #expect(harness.store.session(id)?.settings?.model == "opus")
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func frame(of view: NSView, in content: NSView) -> CGRect {
        FrameAnchor.fromTop(view.convert(view.bounds, to: content), in: content)
    }

    // A click at a point measured from the top left of the window's content.
    private func click(_ point: CGPoint, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        let location = content.convert(CGPoint(x: point.x,
                                              y: content.isFlipped ? point.y : content.bounds.height - point.y),
                                       to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
        }
    }
}
