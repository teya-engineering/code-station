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
        let harness = try RunnerHarness(agent: .claudeCode, script: "exit 0", claudeAdvisor: .none)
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
        await settle(host.view)

        // The pills sit in a row along the bottom. Each is tried in turn until the one
        // that opens the two columns is found.
        let barY = host.view.bounds.height - Space.xxl - ControlHeight.md / 2
        var list: CGRect?
        var pill: CGPoint?
        for x in stride(from: Space.xxl + Space.lg, to: 600, by: 20) {
            try click(CGPoint(x: x, y: barY), in: window)
            await settle(host.view)
            if let scroll = scrollView(in: host.view) {
                let frame = frame(of: scroll, in: host.view)
                if frame.width == PairedMenuMetrics.width - 2 * Space.sm {
                    list = frame
                    pill = CGPoint(x: x, y: barY)
                    break
                }
            }
            try escape(in: window)
            await settle(host.view)
        }
        let menu = try #require(list)
        let opener = try #require(pill)
        let column = (menu.width - PairedMenuMetrics.wireGap) / 2
        func row(_ index: Int, partner: Bool) -> CGPoint {
            CGPoint(x: menu.minX + (partner ? column + PairedMenuMetrics.wireGap : 0) + column / 2,
                    y: menu.minY + PairedMenuMetrics.heading + (CGFloat(index) + 0.5) * PairedMenuMetrics.row)
        }

        // Each pick closes the menu, so it is opened again for the next.
        func pick(_ index: Int, partner: Bool, reopen: Bool = true) async throws {
            if reopen {
                try click(opener, in: window)
                await settle(host.view)
                #expect(scrollView(in: host.view) != nil)
            }
            try click(row(index, partner: partner), in: window)
            await settle(host.view)
            #expect(scrollView(in: host.view) == nil)
        }

        // Sonnet, the fourth model, then Opus, the third advisor.
        try await pick(3, partner: false, reopen: false)
        #expect(harness.store.session(id)?.settings?.model == "sonnet")
        try await pick(2, partner: true)
        #expect(harness.store.session(id)?.settings?.advisorModel == "opus")

        // Opus as the model outranks nothing picked, but dims Sonnet as an advisor.
        try await pick(2, partner: false)
        #expect(harness.store.session(id)?.settings?.model == "opus")
        try click(opener, in: window)
        await settle(host.view)
        try click(row(3, partner: true), in: window)
        await settle(host.view)
        #expect(harness.store.session(id)?.settings?.advisorModel == "opus")
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func frame(of view: NSView, in content: NSView) -> CGRect {
        FrameAnchor.fromTop(view.convert(view.bounds, to: content), in: content)
    }

    private func escape(in window: NSWindow) throws {
        _ = window.performKeyEquivalent(with: try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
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
