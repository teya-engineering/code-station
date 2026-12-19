import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct PairedMenuTests {
    private static let states: [(name: String, model: String?, advisor: ModelMenu.Advisor)] = [
        ("none", "opus", ModelMenu.Advisor(saved: .none)),
        ("named", "sonnet", ModelMenu.Advisor(saved: .model("opus"))),
        ("unused", "opus", ModelMenu.Advisor(override: "sonnet", saved: .none)),
        ("disabled", "sonnet", ModelMenu.Advisor(override: "opus", saved: .disabled)),
        ("refused", "sonnet", ModelMenu.Advisor(saved: .none, refused: ["opus"])),
        ("refused-pick", "sonnet", ModelMenu.Advisor(override: "opus", saved: .none, refusal: .advisor)),
        ("main-model", nil, ModelMenu.Advisor(override: "opus", saved: .none, refusal: .mainModel)),
        ("old", "opus", ModelMenu.Advisor(tooOld: "The advisor needs Claude Code 2.1.260 or newer. You have 2.1.200. Update Claude Code to use it.")),
        ("default-model", nil, ModelMenu.Advisor(saved: .model("opus"))),
        ("default-model-disabled", nil, ModelMenu.Advisor(override: "opus", saved: .disabled)),
    ]

    private func menu(_ model: String?, _ advisor: ModelMenu.Advisor?, agent: AgentKind = .claudeCode) -> PairedMenu {
        ModelMenu(agent: agent, options: ModelChoice.options(for: agent), model: model,
                  hasTurns: true, advisor: advisor).menu()
    }

    private func size(of menu: PairedMenu) async -> CGSize {
        let host = NSHostingView(rootView: PairedMenuView(menu: menu, maxHeight: 700, dismiss: {})
            .environment(TooltipPresenter()))
        // The list measures its rows on the first pass and takes their height on the next.
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        #expect(await layoutSettles(host) { host.fittingSize.height < 700 })
        return host.fittingSize
    }

    private func height(of line: PairedMenu.Line, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: Text(PairedMenuView.attributed(line))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width)).fittingSize.height
    }

    @Test func fiveRowsASideStayUnderTheHeightTheDesignAllows() async {
        let size = await size(of: menu("opus", ModelMenu.Advisor(saved: .none)))
        #expect(size.width == PairedMenuMetrics.width)
        #expect(size.height <= 340)
    }

    @Test func rowsAreAsTallAsTheDesignAsks() async {
        let five = await size(of: menu("opus", ModelMenu.Advisor(saved: .none)))
        let six = await size(of: menu("sonnet", ModelMenu.Advisor(appDefault: "opus", saved: .none)))
        #expect(six.height - five.height == PairedMenuMetrics.row)
    }

    @Test func aLongCaptionIsCutShortAndNeverWidensTheMenu() async {
        let long = String(repeating: "A caption that runs on and on. ", count: 8)
        for partner in [false, true] {
            var plain = menu("opus", partner ? ModelMenu.Advisor(saved: .none) : nil, agent: partner ? .claudeCode : .codex)
            let before = await size(of: plain)
            plain.lead.rows[1].caption = long
            plain.lead.rows[1].label = long
            #expect(await size(of: plain) == before)
        }
    }

    @Test func everyMarkIsASymbolTheSystemHas() {
        let ids: [String?] = [nil, "fable", "opus", "sonnet", "haiku", "gpt-5.6-sol", "gpt-5.6-terra",
                              "gpt-5.6-luna", "gpt-5.4"]
        for name in ids.map(ModelChoice.symbol(of:)) + [AdvisorChoice.offSymbol, "lock"] {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    @Test func everyStateIsTheSameSize() async {
        var sizes: [CGSize] = []
        for state in Self.states {
            sizes.append(await size(of: menu(state.model, state.advisor)))
        }
        #expect(Set(sizes.map(\.height)).count == 1)
        #expect(Set(sizes.map(\.width)).count == 1)
    }

    // The foot holds two lines and never grows, so a sentence that needs a third would
    // be cut short.
    @Test func everySentenceFitsTheTwoLinesOfTheFoot() {
        let width = PairedMenuMetrics.width - 2 * (Space.sm + Space.md)
        let twoLines = height(of: PairedMenu.Line("one\ntwo"), width: width)
        for state in Self.states {
            let menu = menu(state.model, state.advisor)
            let lines = [menu.summary, PairedMenu.Line(menu.lead.hint)]
                + [menu.partner.map { PairedMenu.Line($0.hint) }].compactMap { $0 }
                + menu.lead.rows.map(\.hint) + (menu.partner?.rows.map(\.hint) ?? [])
            for line in lines {
                #expect(height(of: line, width: width) <= twoLines, "\(state.name): \(line.text)")
            }
        }
    }

    @Test func aLoneColumnIsHalfAsWideAndItsSentencesFitItsFoot() async {
        let width = PairedMenuMetrics.width / 2 - 2 * (Space.sm + Space.md)
        let fourLines = height(of: PairedMenu.Line("1\n2\n3\n4"), width: width)
        for agent in AgentKind.allCases where !agent.takesAdvisor {
            let menu = menu(nil, nil, agent: agent)
            #expect(await size(of: menu).width == PairedMenuMetrics.width / 2)
            for line in [menu.summary] + menu.lead.rows.map(\.hint) {
                #expect(height(of: line, width: width) <= fourLines, "\(agent.title): \(line.text)")
            }
        }
    }

    @Test func arrowsStayInAColumnAndWrap() {
        let menu = menu("opus", ModelMenu.Advisor(saved: .none))
        typealias Slot = PairedMenu.Slot
        #expect(menu.slot(.down, from: Slot(side: .lead, index: 2)) == Slot(side: .lead, index: 3))
        #expect(menu.slot(.down, from: Slot(side: .lead, index: 4)) == Slot(side: .lead, index: 0))
        #expect(menu.slot(.up, from: Slot(side: .partner, index: 0)) == Slot(side: .partner, index: 4))
    }

    @Test func leftAndRightCrossToTheSameRowAndTabToTheOtherPick() {
        let menu = menu("opus", ModelMenu.Advisor(saved: .none))
        typealias Slot = PairedMenu.Slot
        #expect(menu.slot(.right, from: Slot(side: .lead, index: 3)) == Slot(side: .partner, index: 3))
        #expect(menu.slot(.left, from: Slot(side: .partner, index: 3)) == Slot(side: .lead, index: 3))
        // Nothing lies further out on either side.
        #expect(menu.slot(.left, from: Slot(side: .lead, index: 3)) == Slot(side: .lead, index: 3))
        #expect(menu.slot(.right, from: Slot(side: .partner, index: 1)) == Slot(side: .partner, index: 1))
        #expect(menu.slot(.swap, from: Slot(side: .lead, index: 4)) == Slot(side: .partner, index: 0))
        #expect(menu.slot(.swap, from: Slot(side: .partner, index: 3)) == Slot(side: .lead, index: 2))
    }

    @Test func aLongerColumnsLastRowCrossesToTheShorterOnesLastRow() {
        let menu = menu("sonnet", ModelMenu.Advisor(appDefault: "opus", saved: .none))
        typealias Slot = PairedMenu.Slot
        #expect(menu.slot(.left, from: Slot(side: .partner, index: 5)) == Slot(side: .lead, index: 4))
    }

    @Test func focusStaysInTheModelsWhileTheAdvisorsGiveWayToANote() {
        let menu = menu("opus", ModelMenu.Advisor(tooOld: "Too old."))
        typealias Slot = PairedMenu.Slot
        #expect(menu.slot(.right, from: Slot(side: .lead, index: 1)) == Slot(side: .lead, index: 1))
        #expect(menu.slot(.swap, from: Slot(side: .lead, index: 1)) == Slot(side: .lead, index: 1))
    }

    @Test(arguments: [false, true])
    func aPickClosesTheMenuAndADimmedRowCannotBePicked(reduceMotion: Bool) async throws {
        _ = NSApplication.shared
        let model = PickedPair()
        let button = FrameAnchor()
        let host = NSHostingController(rootView: PairFixture(model: model, button: button)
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

        func open() async throws -> (Int, Bool) -> CGPoint {
            try click(try #require(button.frame()).center, in: window)
            #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
            let list = frame(of: try #require(scrollView(in: host.view)), in: host.view)
            let column = (list.width - PairedMenuMetrics.wireGap) / 2
            return { index, partner in
                CGPoint(x: list.minX + (partner ? column + PairedMenuMetrics.wireGap : 0) + column / 2,
                        y: list.minY + PairedMenuMetrics.heading + (CGFloat(index) + 0.5) * PairedMenuMetrics.row)
            }
        }

        // Sonnet on the left lands and closes the menu.
        #expect(await layoutSettles(host.view) { button.frame() != nil })
        var row = try await open()
        try click(row(3, false), in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        #expect(model.model == "sonnet")

        // So does Fable on the right.
        row = try await open()
        try click(row(1, true), in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        #expect(model.advisor == "fable")

        // Under Opus the Sonnet advisor is dimmed, so a click on it changes nothing and
        // the menu stays.
        model.model = "opus"
        await waitForLayout(host.view)
        row = try await open()
        try click(row(3, true), in: window)
        await waitForLayout(host.view)
        #expect(model.advisor == "fable")
        #expect(scrollView(in: host.view) != nil)

        // Escape closes it.
        try press("\u{1b}", code: 53, in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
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

    // Writes each state as a picture when asked, light and dark, for a look by eye.
    @Test func reviewPictures() async throws {
        guard let directory = ProcessInfo.processInfo.environment["PAIRED_MENU_REVIEW_DIRECTORY"] else { return }
        _ = NSApplication.shared
        let pictures = Self.states.map { ($0.name, menu($0.model, $0.advisor)) }
            + [("codex", menu("gpt-5.6-terra", nil, agent: .codex))]
        for (name, menu) in pictures {
            for dark in [false, true] {
                let view = PairedMenuView(menu: menu, maxHeight: 700, dismiss: {})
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
private final class PickedPair {
    var model: String? = "opus"
    var advisor: String?
}

private struct PairFixture: View {
    let model: PickedPair
    let button: FrameAnchor

    var body: some View {
        VStack {
            Spacer()
            Text("Model")
                .padding(Space.md)
                .appMenu(edge: .top) {
                    [.paired {
                        ModelMenu(agent: .claudeCode, options: ModelChoice.claude, model: model.model,
                                  advisor: ModelMenu.Advisor(override: model.advisor, saved: .none))
                            .menu(pickModel: { model.model = $0 }, pickAdvisor: { model.advisor = $0 })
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
