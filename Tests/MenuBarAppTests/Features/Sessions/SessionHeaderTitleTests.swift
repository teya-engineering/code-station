import AppKit
import Observation
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct SessionHeaderTitleTests {
    @Observable
    final class Header {
        var draft: SessionTitleDraft?
        var renamed: String?
        var titleWidth: CGFloat = -1
    }

    private struct Host: View {
        @Bindable var header: Header
        let title: String
        let room: CGFloat

        var body: some View {
            HStack(spacing: 0) {
                SessionHeaderTitle(title: title, idealWidth: 110, draft: $header.draft) { header.renamed = $0 }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { header.titleWidth = $0 }
                Spacer(minLength: 0)
            }
            .frame(width: room)
            .padding(20)
            .environment(MenuPresenter())
            .environment(TooltipPresenter())
            .environment(\.accessibilityEnabled, true)
        }
    }

    private func showing(_ header: Header, title: String, room: CGFloat,
                         _ body: (NSWindow, NSView) async throws -> Void) async throws {
        let host = NSHostingView(rootView: Host(header: header, title: title, room: room))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: room + 40, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        await waitForLayout(host)
        try await body(window, host)
    }

    @Test func oneClickOpensTheTitleForRenaming() async throws {
        let header = Header()
        try await showing(header, title: "Refund retries", room: 400) { window, host in
            try #require(overviewControl("Refund retries", in: host)?.accessibilityPerformPress?() == true)
            #expect(header.draft?.text == "Refund retries")
            #expect(await waitUntil(timeout: .seconds(5)) { window.firstResponder is NSTextView })
        }
        #expect(header.renamed == nil)
    }

    private struct Pane: View {
        @Bindable var header: Header
        @State private var prompt = ""
        @State private var promptFocused = true

        var body: some View {
            VStack {
                Host(header: header, title: "Refund retries", room: 400)
                ComposerField(text: $prompt, isFocused: $promptFocused, placeholder: "",
                              isEnabled: true, onSubmit: {}, onOversizedPaste: { _ in }) { EmptyView() }
            }
            .environment(MenuPresenter())
        }
    }

    // The message box usually has the keyboard when the title is clicked. In the running
    // app a focus asked for in `onAppear` was dropped here and the typing stayed in the
    // message box. This passed with `onAppear` too, so it does not stand in for trying
    // the rename in the app after a change to how the field takes its focus.
    @Test func takesTheKeyboardFromTheMessageBox() async throws {
        let header = Header()
        let host = NSHostingView(rootView: Pane(header: header))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        await waitForLayout(host)
        try #require(await waitUntil(timeout: .seconds(5)) {
            (window.firstResponder as? NSTextView)?.isFieldEditor == false
        })

        try #require(overviewControl("Refund retries", in: host)?.accessibilityPerformPress?() == true)
        #expect(await waitUntil(timeout: .seconds(5)) {
            (window.firstResponder as? NSTextView)?.isFieldEditor == true
        })
    }

    // The title is the first thing the header gives up, so its pencil must not hold it open.
    @Test(arguments: [300, 60, 8, 0] as [CGFloat])
    func neverAsksForMoreThanTheHeaderHasLeft(room: CGFloat) async throws {
        let header = Header()
        let title = "Work out why refunds are retried twice when the acquirer times out"
        try await showing(header, title: title, room: room) { _, host in
            #expect(await waitUntil(timeout: .seconds(5)) { header.titleWidth >= 0 })
            #expect(header.titleWidth <= room)
        }
    }
}
