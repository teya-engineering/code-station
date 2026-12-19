import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

@MainActor
@Suite(.serialized)
struct HoverRevealedMenuTests {
    @Test func aHiddenMenuButtonLetsTheClickThroughToItsRow() async throws {
        let model = RowModel()
        let (window, button) = mount(model)
        defer { window.close() }
        await settle(window)

        try click(try #require(button.frame()), in: window)
        await settle(window)

        #expect(model.rowClicks == 1)
        #expect(!model.presenter.isOpen)
    }

    @Test func aShownMenuButtonOpensItsMenuAndKeepsTheClickFromTheRow() async throws {
        let model = RowModel()
        model.hovering = true
        let (window, button) = mount(model)
        defer { window.close() }
        await settle(window)

        try click(try #require(button.frame()), in: window)
        await settle(window)

        #expect(model.rowClicks == 0)
        #expect(model.presenter.isOpen)
    }

    private func mount(_ model: RowModel) -> (NSWindow, FrameAnchor) {
        let button = FrameAnchor()
        let host = NSHostingController(rootView: RowFixture(model: model, button: button)
            .environment(model.presenter)
            .environment(DialogPresenter())
            .environment(TooltipPresenter()))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 400, height: 120))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return (window, button)
    }

    private func settle(_ window: NSWindow) async {
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(20))
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }

    private func click(_ frame: CGRect, in window: NSWindow) throws {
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
    }
}

@MainActor
@Observable
private final class RowModel {
    var hovering = false
    var rowClicks = 0
    let presenter = MenuPresenter()
}

private struct RowFixture: View {
    let model: RowModel
    let button: FrameAnchor

    // The row is a button under its content rather than a tap gesture, because a
    // click sent to the window in a test reaches buttons but not tap gestures.
    var body: some View {
        ZStack {
            Button { model.rowClicks += 1 } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack {
                Text("A run").frame(maxWidth: .infinity, alignment: .leading)
                    .allowsHitTesting(false)
                GlyphButton(icon: "ellipsis", side: ControlHeight.sm)
                    .appMenu(revealedOnHover: model.hovering) { [.item("Pin") {}] }
                    .background(FrameAnchorView(anchor: button))
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

