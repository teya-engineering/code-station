import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct TooltipTests {
    @Test func noHintComesUpWhileSomethingIsDragged() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Before"), from: .zero, owner: owner)

        presenter.hold(true)
        #expect(presenter.current == nil)
        presenter.show(Tooltip(title: "During"), from: .zero, owner: owner)
        #expect(presenter.current == nil)

        presenter.hold(false)
        presenter.show(Tooltip(title: "After"), from: .zero, owner: owner)
        #expect(presenter.current?.title == "After")
    }

    // Along the header rail the hint slides from one shortcut to the next. Leaving one
    // shortcut waits a moment for the next to take over, so the card never goes out in
    // between, and the next one knows where the card set off from.
    @Test func aGlidingHintWaitsForTheNextSource() async throws {
        let presenter = TooltipPresenter()
        let find = UUID(), preview = UUID()
        let findFrame = CGRect(x: 100, y: 10, width: 28, height: 28)
        let previewFrame = CGRect(x: 140, y: 10, width: 28, height: 28)
        presenter.show(Tooltip(title: "Find", glides: true), from: findFrame, owner: find)

        presenter.hide(owner: find)
        #expect(presenter.current?.title == "Find")
        presenter.show(Tooltip(title: "Preview", glides: true), from: previewFrame, owner: preview)
        try await Task.sleep(for: .seconds(Motion.railHandoff * 3))
        #expect(presenter.current?.title == "Preview")
        #expect(presenter.previousAnchor == findFrame)
        #expect(presenter.anchor == previewFrame)

        // Leaving the rail altogether still takes it away. A busy machine can run the
        // delayed hide late, so wait for it rather than for a fixed time.
        presenter.hide(owner: preview)
        #expect(await waitUntil(timeout: .seconds(5)) { presenter.current == nil })
    }

    @Test func aPlainHintStillGoesAtOnce() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Plain"), from: .zero, owner: owner)
        presenter.hide(owner: owner)
        #expect(presenter.current == nil)
    }

    @Test func focusedTooltipUpdatesWithContentAndHidesOnBlur() async {
        let presenter = TooltipPresenter()
        func source(_ text: String, focused: Bool) -> some View {
            Text("Design")
                .appTooltip(text, isFocused: focused)
                .environment(presenter)
        }
        let hosting = NSHostingController(rootView: source("Design has content", focused: false))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = hosting
        await settle(hosting.view)

        hosting.rootView = source("Design has content", focused: true)
        await settle(hosting.view)
        #expect(presenter.current?.title == "Design has content")

        hosting.rootView = source("No design content", focused: true)
        await settle(hosting.view)
        #expect(presenter.current?.title == "No design content")

        hosting.rootView = source("No design content", focused: false)
        await settle(hosting.view)
        #expect(presenter.current == nil)
    }

    @Test func descriptionCanBeReopenedByActivationWithoutChangingFocus() async {
        let presenter = TooltipPresenter()
        func source(activation: Int) -> some View {
            Text("Info")
                .appTooltip("Full description", persistsOnHover: true, activation: activation)
                .environment(presenter)
        }
        let hosting = NSHostingController(rootView: source(activation: 0))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = hosting
        await settle(hosting.view)

        hosting.rootView = source(activation: 1)
        await settle(hosting.view)
        #expect(presenter.current?.title == "Full description")
        presenter.hideAll()
        hosting.rootView = source(activation: 2)
        await settle(hosting.view)
        #expect(presenter.current?.title == "Full description")
        presenter.hideAll()
    }

    // A chart hands one card along its bars, so a source has to tell its own card from
    // one another source put up, and a card with only a layout still counts as a hint.
    @Test func hangingCardBelongsToTheSourceThatShowedIt() {
        let presenter = TooltipPresenter()
        let chart = UUID()
        let card = Tooltip(title: "", hanging: Tooltip.Hanging(width: 290, edges: 0...600,
                                                               content: AnyView(Text("Slot"))))
        #expect(!card.isEmpty)
        #expect(!card.isPlain)
        #expect(!card.acceptsHover)

        presenter.show(card, from: CGRect(x: 10, y: 10, width: 4, height: 54), owner: chart)
        #expect(presenter.isShowing(owner: chart))
        #expect(!presenter.isShowing(owner: UUID()))

        presenter.hide(owner: chart)
        #expect(!presenter.isShowing(owner: chart))
        #expect(presenter.current == nil)
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    @Test func plainTooltipHidesAsSoonAsItsSourceIsExited() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Refresh"), from: .zero, owner: owner)

        presenter.hide(owner: owner)

        #expect(presenter.current == nil)
    }

    @Test func descriptionTooltipStaysVisibleWhileHovered() async {
        let presenter = TooltipPresenter()
        let owner = UUID()
        let description = String(repeating: "Full package description. ", count: 30)
        presenter.show(Tooltip(title: description, persistsOnHover: true), from: .zero, owner: owner)

        presenter.hide(owner: owner)
        presenter.keepInteractiveTooltipVisible()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(presenter.current?.title == description)

        presenter.hideInteractiveTooltip()
        #expect(presenter.current == nil)
    }

    @Test func descriptionTooltipDismissesOnBlurAndIgnoresOtherOwners() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Description", persistsOnHover: true), from: .zero, owner: owner)

        presenter.hide(owner: UUID(), immediately: true)
        #expect(presenter.current != nil)
        presenter.hide(owner: owner, immediately: true)
        #expect(presenter.current == nil)
    }

    @Test func interactiveTooltipSurvivesTheMoveFromItsSource() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Open in Finder", action: {}),
                       from: .zero,
                       owner: owner)

        presenter.hide(owner: owner)
        #expect(presenter.current?.title == "Open in Finder")

        presenter.keepInteractiveTooltipVisible()

        #expect(presenter.current?.title == "Open in Finder")
    }

    @Test func interactiveTooltipHidesAfterThePointerLeavesIt() {
        let presenter = TooltipPresenter()
        let owner = UUID()
        presenter.show(Tooltip(title: "Open in Finder", action: {}),
                       from: .zero,
                       owner: owner)

        presenter.keepInteractiveTooltipVisible()
        presenter.hideInteractiveTooltip()

        #expect(presenter.current == nil)
    }
}
