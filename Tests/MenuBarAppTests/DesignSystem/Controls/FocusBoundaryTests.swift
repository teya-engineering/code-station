import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct FocusBoundaryTests {
    @Test(arguments: [false, true])
    func tabStaysInsideTheOpenSurfaceAndReturnsToItsOpeningControl(scrolling: Bool) async throws {
        let model = FocusFixtureModel()
        let host = NSHostingController(rootView: FocusFixture(model: model, scrolling: scrolling))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 500, height: 400))
        host.view.frame = CGRect(x: 0, y: 0, width: 500, height: 400)
        window.center()
        defer { window.close() }
        await waitForLayout(host.view)
        model.requested = .outside
        #expect(await layoutSettles(host.view) { model.focused == .outside })
        model.open = true
        #expect(await layoutSettles(host.view) { boundary(in: host.view) != nil })
        let boundary = try #require(boundary(in: host.view))
        model.requested = .first
        #expect(await layoutSettles(host.view) { model.focused == .first })
        window.recalculateKeyViewLoop()
        #expect(boundary.move(backward: false))
        #expect(await layoutSettles(host.view) { model.focused == .second })
        #expect(boundary.move(backward: false))
        #expect(await layoutSettles(host.view) { model.focused == .first })
        #expect(boundary.move(backward: true))
        #expect(await layoutSettles(host.view) { model.focused == .second })
        model.open = false
        #expect(await layoutSettles(host.view) { model.focused == .outside })
    }

    private func boundary(in view: NSView) -> FocusBoundary.BoundaryView? {
        if let boundary = view as? FocusBoundary.BoundaryView { return boundary }
        return view.subviews.lazy.compactMap { boundary(in: $0) }.first
    }
}

@MainActor
@Observable
private final class FocusFixtureModel {
    enum Field: Hashable { case outside, first, second }
    var open = false
    var focused: Field?
    var requested: Field?
}

private struct FocusFixture: View {
    let model: FocusFixtureModel
    let scrolling: Bool
    @FocusState private var focus: FocusFixtureModel.Field?

    var body: some View {
        VStack(spacing: 20) {
            TextField("Opening control", text: .constant("")).focused($focus, equals: .outside)
            if model.open {
                Group {
                    if scrolling {
                        ScrollView { fields }.frame(height: 24)
                    } else {
                        fields
                    }
                }
                .padding(20)
                .focusBoundary()
            }
        }
        .textFieldStyle(.plain)
        .padding(20)
        .onChange(of: model.requested) { _, requested in focus = requested }
        .onChange(of: focus) { _, value in model.focused = value }
    }

    private var fields: some View {
        VStack(spacing: scrolling ? 100 : 20) {
            TextField("First field", text: .constant("")).focused($focus, equals: .first)
            TextField("Second field", text: .constant("")).focused($focus, equals: .second)
        }
    }
}
