import AppKit
import Observation
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The heading of a sheet that is typed over. It must not keep the sheet's own keys to
// itself, or lose a name when the sheet goes ahead.
@MainActor
@Suite(.serialized)
struct TypedTitleTests {
    @Observable
    final class Sheet {
        var name = ""
        var created: String?
        var cancelled = false
    }

    private struct Host: View {
        @Bindable var sheet: Sheet

        var body: some View {
            VStack {
                TypedTitle(heading: "New session", prompt: "Name this session",
                           note: "Or let your first prompt name it", text: $sheet.name)
                ActionButton(title: "Cancel", tone: .outlined, keyboardShortcut: .cancelAction) {
                    sheet.cancelled = true
                }
                ActionButton(title: "Create", tone: .green, keyboardShortcut: .defaultAction) {
                    sheet.created = sheet.name
                }
            }
            .frame(width: 500, height: 200)
            .environment(MenuPresenter())
            .environment(TooltipPresenter())
            .environment(\.accessibilityEnabled, true)
        }
    }

    private func press(_ characters: String, code: UInt16, in window: NSWindow) throws {
        NSApp.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
    }

    private func editing(_ sheet: Sheet, _ body: (NSWindow, NSTextView) async throws -> Void) async throws {
        let host = NSHostingController(rootView: Host(sheet: sheet))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        await waitForLayout(host.view)
        #expect(!(window.firstResponder is NSTextView))

        try #require(overviewControl("New session", in: host.view)?.accessibilityPerformPress?() == true)
        try #require(await waitUntil(timeout: .seconds(5)) { window.firstResponder is NSTextView })
        try await body(window, try #require(window.firstResponder as? NSTextView))
    }

    @Test func returnFinishesTheNameAndTheNextOneCreates() async throws {
        let sheet = Sheet()
        try await editing(sheet) { window, field in
            field.insertText("Refund retries", replacementRange: field.selectedRange())
            try press("\r", code: 36, in: window)
            #expect(await waitUntil(timeout: .seconds(5)) { !(window.firstResponder is NSTextView) })
            #expect(sheet.name == "Refund retries")
            #expect(sheet.created == nil)

            try press("\r", code: 36, in: window)
            #expect(await waitUntil(timeout: .seconds(5)) { sheet.created != nil })
            #expect(sheet.created == "Refund retries")
        }
    }

    // Backing out of a name must not throw away the rest of the sheet.
    @Test func escapePutsTheNameBackAndTheNextOneCancels() async throws {
        let sheet = Sheet()
        try await editing(sheet) { window, field in
            field.insertText("Refund retries", replacementRange: field.selectedRange())
            #expect(sheet.name == "Refund retries")
            try press("\u{1b}", code: 53, in: window)
            #expect(await waitUntil(timeout: .seconds(5)) { !(window.firstResponder is NSTextView) })
            #expect(sheet.name == "")
            #expect(!sheet.cancelled)

            try press("\u{1b}", code: 53, in: window)
            #expect(await waitUntil(timeout: .seconds(5)) { sheet.cancelled })
            #expect(sheet.created == nil)
        }
    }

    private struct Presenting: View {
        let sheet: Sheet
        @State private var open = true

        var body: some View {
            Color.clear.frame(width: 700, height: 400)
                .sheet(isPresented: $open) { Host(sheet: sheet) }
        }
    }

    @Test func takesTheFocusInsideASheet() async throws {
        let sheet = Sheet()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = NSHostingController(rootView: Presenting(sheet: sheet))
        window.center()
        window.makeKeyAndOrderFront(nil)
        try #require(await waitUntil(timeout: .seconds(5)) { window.attachedSheet?.contentView != nil })
        let panel = try #require(window.attachedSheet)
        let content = try #require(panel.contentView)
        await waitForLayout(content)

        try #require(overviewControl("New session", in: content)?.accessibilityPerformPress?() == true)
        #expect(await waitUntil(timeout: .seconds(5)) { panel.firstResponder is NSTextView })
        window.endSheet(panel)
    }

    @Test func arrivalWaitsForTheWindow() async throws {
        var arrivals = 0
        let probe = WindowArrival.Probe { arrivals += 1 }
        let parent = NSView()
        parent.addSubview(probe)
        try await Task.sleep(for: .milliseconds(100))
        #expect(arrivals == 0)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = parent
        #expect(arrivals == 0)
        #expect(await waitUntil(timeout: .seconds(5)) { arrivals == 1 })
    }
}
