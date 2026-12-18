import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct TerminalScrollbackSettingsTests {
    @Test(arguments: [false, true])
    func editingOnlyChangesHistoryWhenAValidLimitIsCommitted(reduceMotion: Bool) async throws {
        let (store, scratch) = TestStore.make()
        let preferences = scratch.preferences.store
        let settings = AppSettings(agentAvatarURL: scratch.path("avatar"), preferences: preferences)
        settings.terminalScrollback = 5_000
        let shell = TerminalSession(directory: scratch.url.path, name: "Terminal",
                                    registry: ShellRegistry(directory: scratch.path("shells")),
                                    scrollback: settings.terminalScrollback)
        shell.surface.feed(text: (0..<2_000).map { "line-\($0)\r\n" }.joined())
        #expect(await waitUntil { shell.screenText().contains("line-1999") })
        #expect(shell.screenText().contains("line-0\n"))
        follow(settings, shell: shell)

        let view = SettingsView(skills: SkillsManager(preferences: preferences, siteSkills: { nil }))
            .environment(store)
            .environment(SessionRunner(store: store, preferences: preferences,
                                       persistentAgentSessions: false, paths: [:]))
            .environment(settings)
            .environment(StatsStore(fileURL: scratch.path("stats.json"),
                                    transcripts: scratch.path("transcripts")))
            .environment(LoginItem())
            .environment(AppUpdateChecker(preferences: preferences))
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.appearance = NSAppearance(named: reduceMotion ? .darkAqua : .aqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        #expect(await waitUntil { field(in: hosting.view) != nil })
        let input = try #require(field(in: hosting.view))
        input.selectText(nil)
        let editor = try #require(input.currentEditor() as? NSTextView)
        try await type("10000", in: editor)
        #expect(settings.terminalScrollback == 5_000)
        #expect(Preferences.terminalScrollback.read(in: preferences) == 5_000)
        #expect(shell.screenText().contains("line-0\n"))
        try press("\r", keyCode: 36, in: window)
        #expect(await waitUntil { shell.surface.scrollbackLines == 10_000 })
        #expect(Preferences.terminalScrollback.read(in: preferences) == 10_000)
        #expect(shell.screenText().contains("line-0\n"))
        try snapshot(hosting.view, name: "saved", reduceMotion: reduceMotion)

        input.selectText(nil)
        try await type("1", in: editor)
        try press("\r", keyCode: 36, in: window)
        try pressArrow(up: true, in: window)
        try pressArrow(up: false, in: window)
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.string == "1")
        #expect(settings.terminalScrollback == 10_000)
        #expect(Preferences.terminalScrollback.read(in: preferences) == 10_000)
        #expect(shell.screenText().contains("line-0\n"))
        try snapshot(hosting.view, name: "invalid", reduceMotion: reduceMotion)
        try press("\u{1b}", keyCode: 53, in: window)
        #expect(await waitUntil { input.stringValue == "10000" })
        #expect(settings.terminalScrollback == 10_000)

        input.selectText(nil)
        let nextEditor = try #require(input.currentEditor() as? NSTextView)
        try await type("500", in: nextEditor)
        #expect(shell.screenText().contains("line-0\n"))
        window.makeFirstResponder(nil)
        #expect(await waitUntil { shell.surface.scrollbackLines == 500 })
        #expect(Preferences.terminalScrollback.read(in: preferences) == 500)
        #expect(!shell.screenText().contains("line-0\n"))
        #expect(shell.screenText().contains("line-1999"))
    }

    @Test func arrowsAndButtonsApplyOnlyTheSteppedLimit() async throws {
        var writes: [Int] = []
        let limit = Binding(get: { writes.last ?? 5_000 }, set: { writes.append($0) })
        let frame = NSRect(x: 0, y: 0, width: 240, height: 80)
        let view = NumberField(value: limit, range: TerminalScrollback.range, step: TerminalScrollback.step,
                               unit: ("line", "lines"), width: NumberFieldMetrics.wideWidth,
                               accessibilityLabel: "Terminal scrollback in lines", validatesEntry: true)
            // Leave room below the field so the correction never moves the click targets.
            .frame(height: frame.height, alignment: .top)
            .environment(\.accessibilityEnabled, true)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        try #require(await waitUntil { field(in: hosting.view) != nil })
        let input = try #require(field(in: hosting.view))

        func stepButton(up: Bool) -> AnyObject? {
            let suffix = up ? "more lines" : "fewer lines"
            return hosting.view.accessibilityChildren()?.map { $0 as AnyObject }.first {
                $0.accessibilityRole?() == .button && $0.accessibilityLabel?()?.hasSuffix(suffix) == true
            }
        }

        func enter(_ text: String, upEnabled: Bool = true, downEnabled: Bool = true) async throws {
            input.selectText(nil)
            let editor = try #require(input.currentEditor() as? NSTextView)
            editor.insertText(String(text.prefix(1)), replacementRange: editor.selectedRange())
            try #require(await waitUntil {
                stepButton(up: true)?.isAccessibilityEnabled?() == false &&
                stepButton(up: false)?.isAccessibilityEnabled?() == false
            })
            for digit in text.dropFirst() {
                editor.insertText(String(digit), replacementRange: editor.selectedRange())
            }
            try #require(await waitUntil {
                input.stringValue == text &&
                stepButton(up: true)?.isAccessibilityEnabled?() == upEnabled &&
                stepButton(up: false)?.isAccessibilityEnabled?() == downEnabled
            })
        }

        func clickStep(up: Bool) throws {
            let screenFrame = try #require(stepButton(up: up)?.accessibilityFrame?())
            let button = window.convertFromScreen(screenFrame)
            let point = CGPoint(x: button.midX, y: button.midY)
            let mouse = TestMouse()
            try mouse.send(.leftMouseDown, at: point, in: window)
            try mouse.send(.leftMouseUp, at: point, in: window)
        }

        try await enter("10000")
        try pressArrow(up: false, in: window)
        #expect(await waitUntil { input.stringValue == "9500" })
        try await enter("99999")
        try pressArrow(up: true, in: window)
        #expect(await waitUntil { input.stringValue == "100000" })
        #expect(writes == [9_500, 100_000])

        // A saved limit at one end must not disable a step from the other end.
        try await enter("500", downEnabled: false)
        try pressArrow(up: false, in: window)
        try clickStep(up: true)
        #expect(await waitUntil { input.stringValue == "1000" })
        try await enter("501")
        try pressArrow(up: false, in: window)
        #expect(await waitUntil { input.stringValue == "500" })
        try await enter("100000", upEnabled: false)
        try pressArrow(up: true, in: window)
        try clickStep(up: false)
        #expect(await waitUntil { input.stringValue == "99500" })
        #expect(writes == [9_500, 100_000, 1_000, 500, 99_500])
    }

    private func follow(_ settings: AppSettings, shell: TerminalSession) {
        withObservationTracking {
            shell.surface.setScrollback(settings.terminalScrollback)
        } onChange: { [weak settings, weak shell] in
            Task { @MainActor in
                guard let settings, let shell else { return }
                follow(settings, shell: shell)
            }
        }
    }

    private func field(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable,
           field.placeholderString == "Lines" {
            return field
        }
        return view.subviews.lazy.compactMap { field(in: $0) }.first
    }

    private func type(_ text: String, in editor: NSTextView) async throws {
        for character in text {
            editor.insertText(String(character), replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private func pressArrow(up: Bool, in window: NSWindow) throws {
        let arrow = try #require(UnicodeScalar(up ? NSUpArrowFunctionKey : NSDownArrowFunctionKey))
        try press(String(arrow), keyCode: up ? 126 : 125, modifiers: [.function, .numericPad], in: window)
    }

    private func press(_ text: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: keyCode))
        window.sendEvent(event)
    }

    private func snapshot(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SCROLLBACK_REVIEW_DIRECTORY"] else { return }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory)
            .appendingPathComponent("scrollback-\(name)-reduce-motion-\(reduceMotion).png"))
    }
}
