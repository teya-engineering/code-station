import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

@MainActor
@Observable
private final class ClickCount {
    var value = 0
}

// A tool's painting fills its frame and is cut to it. On a wide page the uncut image is
// much taller than the banner, and it must not take the clicks meant for the header above.
@MainActor
@Suite(.serialized)
struct ToolBannerClickTests {
    @Test func aWideBannerLeavesTheButtonAboveItClickable() async throws {
        let clicks = ClickCount()
        let button = FrameAnchor()
        let view = VStack(spacing: Space.lg) {
            HStack {
                Spacer()
                Button { clicks.value += 1 } label: {
                    Color.clear.frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(FrameAnchorView(anchor: button))
            }
            ToolBanner(scene: .mcp, title: "MCP servers", subtitle: "A wide banner.")
            Spacer()
        }
        .padding(Space.xxxl)

        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1700, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 1700, height: 600))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        defer { window.close() }
        #expect(await layoutSettles(window.contentView) { button.frame() != nil })

        let frame = try #require(button.frame())
        let content = try #require(window.contentView)
        let point = content.convert(CGPoint(x: frame.midX,
                                           y: content.isFlipped ? frame.midY : content.bounds.height - frame.midY),
                                    to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
        }
        #expect(await layoutSettles(window.contentView) { clicks.value == 1 })
    }
}
