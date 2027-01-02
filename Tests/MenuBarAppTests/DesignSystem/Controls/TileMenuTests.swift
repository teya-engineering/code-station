import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct TileMenuTests {
    private func menu(_ model: String?, agent: AgentKind = .claudeCode) -> TileMenu {
        ModelMenu(agent: agent, options: ModelChoice.options(for: agent), model: model, hasTurns: true).menu()
    }

    private func size(of menu: TileMenu) async -> CGSize {
        let host = NSHostingView(rootView: TileMenuView(menu: menu, maxHeight: 700, dismiss: {})
            .environment(TooltipPresenter()))
        // The list measures its rows on the first pass and takes their height on the next.
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        #expect(await layoutSettles(host) { host.fittingSize.height < 700 })
        return host.fittingSize
    }

    private func height(of line: TileMenu.Line, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: Text(TileMenuView.attributed(line))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)).fittingSize.height
    }

    @Test func rowsAreAsTallAsTheDesignAsksAndTheWidthHolds() async {
        let five = await size(of: menu("opus"))
        // A model named by its full id adds a row of its own.
        let six = await size(of: menu("claude-opus-5-5"))
        #expect(five.width == TileMenuMetrics.width)
        #expect(six.width == TileMenuMetrics.width)
        #expect(six.height - five.height == TileMenuMetrics.row)
    }

    @Test func aLongCaptionIsCutShortAndNeverWidensTheMenu() async {
        let long = String(repeating: "A caption that runs on and on. ", count: 8)
        var plain = menu("opus")
        let before = await size(of: plain)
        plain.rows[1].caption = long
        plain.rows[1].label = long
        #expect(await size(of: plain) == before)
    }

    @Test func everyMarkIsASymbolTheSystemHas() {
        let ids: [String?] = [nil, "fable", "opus", "sonnet", "haiku", "gpt-5.6-sol", "gpt-5.6-terra",
                              "gpt-5.6-luna", "gpt-5.4"]
        for name in ids.map(ModelChoice.symbol(of:)) {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    // The foot never grows, so a sentence longer than it holds would be cut short.
    @Test func everySentenceFitsTheFoot() {
        let width = TileMenuMetrics.width - 2 * (Space.sm + Space.md)
        let foot = height(of: TileMenu.Line((1...TileMenuMetrics.footLines).map(String.init).joined(separator: "\n")),
                          width: width)
        for agent in AgentKind.allCases {
            let menu = menu(nil, agent: agent)
            for line in [menu.summary, TileMenu.Line(menu.hint)] + menu.rows.map(\.hint) {
                #expect(height(of: line, width: width) <= foot, "\(agent.title): \(line.text)")
            }
        }
    }

    @Test func arrowsWrapAtBothEnds() {
        let menu = menu("opus")
        let last = menu.rows.count - 1
        #expect(menu.index(after: 2, down: true) == 3)
        #expect(menu.index(after: last, down: true) == 0)
        #expect(menu.index(after: 0, down: false) == last)
    }

    @Test(arguments: [false, true])
    func aPickClosesTheMenu(reduceMotion: Bool) async throws {
        _ = NSApplication.shared
        let model = PickedModel()
        let button = FrameAnchor()
        let host = NSHostingController(rootView: ModelFixture(model: model, button: button)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 900, height: 600))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        defer { window.close() }

        func open() async throws -> (Int) -> CGPoint {
            try click(try #require(button.frame()).center, in: window)
            #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
            let list = frame(of: try #require(scrollView(in: host.view)), in: host.view)
            return { index in
                CGPoint(x: list.midX,
                        y: list.minY + TileMenuMetrics.heading + (CGFloat(index) + 0.5) * TileMenuMetrics.row)
            }
        }

        // Sonnet lands and closes the menu.
        #expect(await layoutSettles(host.view) { button.frame() != nil })
        let row = try await open()
        try click(row(2), in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        #expect(model.model == "sonnet")

        // Escape closes it without a pick.
        _ = try await open()
        try press("\u{1b}", code: 53, in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        #expect(model.model == "sonnet")
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func frame(of view: NSView, in content: NSView) -> CGRect {
        FrameAnchor.fromTop(view.convert(view.bounds, to: content), in: content)
    }

    private func press(_ characters: String, code: UInt16, in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        _ = window.performKeyEquivalent(with: event)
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

    // Writes the menu as a picture when asked, light and dark, for a look by eye.
    @Test func reviewPictures() async throws {
        guard let directory = ProcessInfo.processInfo.environment["TILE_MENU_REVIEW_DIRECTORY"] else { return }
        _ = NSApplication.shared
        let pictures = [("claude", menu("sonnet")), ("codex", menu("gpt-5.6-terra", agent: .codex))]
        for (name, menu) in pictures {
            for dark in [false, true] {
                let view = TileMenuView(menu: menu, maxHeight: 700, dismiss: {})
                    .floatingCard(cornerRadius: Radius.floating)
                    .padding(Space.xl)
                    .background(Theme.background)
                    .environment(\._accessibilityReduceMotion, true)
                    .environment(TooltipPresenter())
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                      styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.center()
                window.orderFront(nil)
                await waitForLayout(host)
                let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try #require(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory)
                        .appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
                window.close()
            }
        }
    }
}

@MainActor
@Observable
private final class PickedModel {
    var model: String? = "opus"
}

private struct ModelFixture: View {
    let model: PickedModel
    let button: FrameAnchor

    var body: some View {
        VStack {
            Spacer()
            Text("Model")
                .padding(Space.md)
                .appMenu(edge: .top) {
                    [.tiles {
                        ModelMenu(agent: .claudeCode, options: ModelChoice.claude, model: model.model)
                            .menu(pickModel: { model.model = $0 })
                    }]
                }
                .background(FrameAnchorView(anchor: button))
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}
