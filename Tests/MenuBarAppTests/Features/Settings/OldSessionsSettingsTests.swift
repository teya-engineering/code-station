import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct OldSessionsSettingsTests {
    @Test(arguments: [CGFloat(769), 600])
    func everyChoiceKeepsTheCardOneHeight(width: CGFloat) async throws {
        let settings = AppSettings(preferences: scratchDefaults())
        let host = NSHostingController(rootView: OldSessionsSettings(review: {})
            .padding(Space.xxxl)
            .frame(width: width)
            .background(Theme.background)
            .environment(settings)
            .appOverlays())
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 760),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: width, height: 760))
        window.center()
        window.orderFront(nil)
        defer { window.close() }

        var heights: [OldSessionOutcome: CGFloat] = [:]
        for outcome in OldSessionOutcome.allCases {
            settings.oldSessionsDeleteOnTheirOwn = outcome == .delete
            settings.oldSessionAskReasons = outcome == .delete ? [] : Set(CleanupReason.allCases)
            for reason in CleanupRule.allRules {
                settings.oldSessionForceDelete[reason] = ForceDelete(isOn: outcome == .askThenDelete)
            }
            await waitForLayout(host.view)
            #expect(CleanupRule.allRules.allSatisfy {
                OldSessionOutcome(of: $0, in: settings.cleanupRule) == outcome
            })
            heights[outcome] = host.view.fittingSize.height
            try capture(host.view, named: "\(outcome)-\(Int(width))")
        }

        #expect(heights[.delete] == heights[.ask])
        #expect(heights[.ask] == heights[.askThenDelete])

        // One day reads "day", and the fields keep their width for it.
        let before = host.view.fittingSize
        settings.oldSessionDays = 1
        settings.oldSessionForceDelete[nil] = ForceDelete(isOn: true, extraDays: 1)
        await waitForLayout(host.view)
        #expect(host.view.fittingSize == before)

        window.appearance = NSAppearance(named: .darkAqua)
        settings.oldSessionAskReasons = [.uncommittedChanges, .unread]
        settings.oldSessionForceDelete[.unread] = ForceDelete(isOn: false)
        await waitForLayout(host.view)
        try capture(host.view, named: "mixed-dark-\(Int(width))")
        window.appearance = NSAppearance(named: .aqua)
        await waitForLayout(host.view)
        try capture(host.view, named: "mixed-light-\(Int(width))")
    }

    @Test func pickingFromTheMenuSetsBothSwitchesAndShowsTheDeadline() async throws {
        let settings = AppSettings(preferences: scratchDefaults())
        settings.oldSessionAskReasons = Set(CleanupReason.allCases)
        let footer = FooterStatus()
        let host = NSHostingController(rootView: OldSessionsSettings(review: {})
            .padding(Space.xxxl)
            .frame(width: 769)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
            .environment(settings)
            .onPreferenceChange(SettingsSaveStatus.Key.self) { footer.status = $0 }
            .appOverlays())
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 769, height: 760),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setContentSize(CGSize(width: 769, height: 760))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        #expect(await layoutSettles(host.view) { dayFields(in: host.view).count == CleanupRule.allRules.count })

        // One day field per rule while every rule asks first, and no deadline field.
        let fields = dayFields(in: host.view)
        #expect(fields.count == CleanupRule.allRules.count)
        #expect(OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) == .ask)

        // The menu button sits past the day field and its step buttons.
        let row = try #require(CleanupRule.allRules.firstIndex(of: .unpushedCommits))
        let field = fields[row]
        let button = CGPoint(x: field.maxX + 120, y: field.midY)
        try click(button, in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
        let menu = try #require(scrollView(in: host.view))
        let menuFrame = FrameAnchor.fromTop(menu.convert(menu.bounds, to: host.view), in: host.view)
        try capture(host.view, named: "menu-open")

        // Three rows of one height: the last is "Ask, then delete anyway".
        try click(CGPoint(x: menuFrame.midX, y: menuFrame.minY + menuFrame.height * 5 / 6), in: window)
        #expect(await layoutSettles(host.view) { dayFields(in: host.view).count == CleanupRule.allRules.count + 1 })
        #expect(OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) == .askThenDelete)
        #expect(settings.oldSessionAskReasons.contains(.unpushedCommits))
        #expect(settings.oldSessionForceDelete[.unpushedCommits]?.isOn == true)
        try capture(host.view, named: "after-pick")

        // The note that reports the change takes it back. Its button is at the end of
        // the note, which is as wide as its words, so the click walks in to find it.
        // It has to get there while the note is still up.
        for x in stride(from: CGFloat(620), to: 400, by: -10)
        where OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) != .ask {
            try click(CGPoint(x: x, y: noteMidY), in: window)
            await Task.yield()
        }
        #expect(await layoutSettles(host.view) { dayFields(in: host.view).count == CleanupRule.allRules.count })
        #expect(OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) == .ask)
        #expect(settings.oldSessionForceDelete[.unpushedCommits]?.isOn != true)
        try capture(host.view, named: "after-undo")

        // "Delete it" turns auto-delete on and leaves the stored deadline alone.
        settings.oldSessionForceDelete[.unpushedCommits] = ForceDelete(isOn: true, extraDays: 4)
        await waitForLayout(host.view)
        try click(button, in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) != nil })
        try click(CGPoint(x: menuFrame.midX, y: menuFrame.minY + menuFrame.height / 6), in: window)
        #expect(await layoutSettles(host.view) { scrollView(in: host.view) == nil })
        #expect(OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) == .delete)
        #expect(!settings.oldSessionAskReasons.contains(.unpushedCommits))
        #expect(settings.oldSessionForceDelete[.unpushedCommits] == ForceDelete(isOn: true, extraDays: 4))
        #expect(dayFields(in: host.view).count == CleanupRule.allRules.count)
        try capture(host.view, named: "after-delete")

        // The footer keeps the same way back after the note has gone.
        #expect(footer.status?.text == "All changes saved")
        let undo = try #require(footer.status?.undo)
        undo()
        #expect(await layoutSettles(host.view) { footer.status?.undo == nil })
        #expect(OldSessionOutcome(of: .unpushedCommits, in: settings.cleanupRule) == .askThenDelete)

        // Arrow keys step a focused day field, and focus brings the lifeline to its row.
        // Reply not read is the last rule and asks first, so its day field is the last one.
        window.makeFirstResponder(try #require(textFields(in: host.view).last))
        await waitForLayout(host.view)
        try capture(host.view, named: "after-focus")
        try press(126, in: window)
        await waitForLayout(host.view)
        #expect(settings.cleanupRule.age(for: .unread) == OldSessions.defaultDays + 1)
        try press(125, in: window)
        await waitForLayout(host.view)
        try press(125, in: window)
        await waitForLayout(host.view)
        #expect(settings.cleanupRule.age(for: .unread) == OldSessions.defaultDays - 1)
        try capture(host.view, named: "after-keys")
    }

    private func press(_ keyCode: UInt16, in window: NSWindow) throws {
        let arrow = keyCode == 126 ? NSUpArrowFunctionKey : NSDownArrowFunctionKey
        let characters = String(try #require(UnicodeScalar(arrow)))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)))
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        func walk(_ candidate: NSView) {
            if let field = candidate as? NSTextField { found.append(field) }
            candidate.subviews.forEach(walk)
        }
        walk(view)
        return found.sorted { top(of: $0, in: view) < top(of: $1, in: view) }
    }

    // The note drops in under the top of the block, inside the page's inset.
    private let noteMidY = Space.xxxl + Space.md + ControlHeight.lg / 2

    private func top(of field: NSView, in view: NSView) -> CGFloat {
        FrameAnchor.fromTop(field.convert(field.bounds, to: view), in: view).minY
    }

    // The frames of the day fields, top to bottom, measured from the top of the view.
    private func dayFields(in view: NSView) -> [CGRect] {
        textFields(in: view).map { FrameAnchor.fromTop($0.convert($0.bounds, to: view), in: view) }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func click(_ point: CGPoint, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        let location = content.convert(
            CGPoint(x: point.x, y: content.isFlipped ? point.y : content.bounds.height - point.y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
        }
    }

    private func capture(_ view: NSView, named name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["OLD_SESSIONS_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}

// Stands in for the settings sheet's footer, which reads the page's save status.
@MainActor
private final class FooterStatus {
    var status: SettingsSaveStatus?
}
