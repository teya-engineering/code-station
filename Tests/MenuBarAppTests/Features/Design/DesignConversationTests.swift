import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

struct FloatingConversationLayoutTests {
    @Test func panelFitsNarrowAndShortWorkspacesWithTheSameAnchor() {
        for workspace in [CGSize(width: 1200, height: 800), CGSize(width: 480, height: 600),
                          CGSize(width: 280, height: 120), .zero] {
            for expanded in [false, true] {
                for hidden in [false, true] {
                    let size = FloatingConversationLayout.size(in: workspace, expanded: expanded, minimized: hidden)
                    let inset = FloatingConversationLayout.inset(in: workspace)
                    #expect(size.width >= 0 && size.height >= 0)
                    #expect(size.width + inset * 2 <= workspace.width)
                    #expect(size.height + inset * 2 <= workspace.height)
                }
            }
        }
        let workspace = CGSize(width: 1200, height: 800)
        #expect(FloatingConversationLayout.size(in: workspace, expanded: true, minimized: true)
                == FloatingConversationLayout.minimizedSize)
        #expect(FloatingConversationLayout.size(in: CGSize(width: 180, height: 600), expanded: false, minimized: true)
                == CGSize(width: 156, height: 56))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: false)
                == CGSize(width: 880, height: 326))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: false, composerHeight: 167, transcriptHeight: 60)
                == CGSize(width: 880, height: 227))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: false, minimized: true, minimizedWidth: 260)
                == CGSize(width: 260, height: 56))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: false, minimized: true, minimizedWidth: 500)
                == CGSize(width: 320, height: 56))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: true, transcriptHeight: 60)
                == CGSize(width: 1156, height: 756))
        #expect(FloatingConversationLayout.size(in: workspace, expanded: true)
                == CGSize(width: 1156, height: 756))
        #expect(FloatingConversationLayout.size(in: CGSize(width: 600, height: 600), expanded: true)
                == CGSize(width: 576, height: 576))
    }

    // Running and waiting share a colour, so the words are what tell them apart.
    // The tab hugs what it holds, a list under the panel clears the tab, and a pointer
    // resting where the tab will land is told apart from one elsewhere on the panel.
    @Test func theTabsWidthGutterAndRestingPointer() {
        let bare = FloatingConversationLayout.tabWidth(line: 100)
        #expect(bare == Space.lg + FloatingConversationLayout.tabHead + Space.lg + 100 + Space.xl)
        #expect(FloatingConversationLayout.tabWidth(line: 100, trailing: 20) == bare + Space.lg + 20)
        #expect(FloatingConversationLayout.minimizedListGutter == 84)
        let panel = CGSize(width: 880, height: 326)
        #expect(FloatingConversationLayout.isOverTab(CGPoint(x: 440, y: 300), in: panel))
        #expect(FloatingConversationLayout.isOverTab(CGPoint(x: 300, y: 280), in: panel))
        #expect(!FloatingConversationLayout.isOverTab(CGPoint(x: 440, y: 200), in: panel))
        #expect(!FloatingConversationLayout.isOverTab(CGPoint(x: 100, y: 300), in: panel))
    }

    @Test func minimizedTabNamesEachStateInWords() {
        #expect(FloatingConversationLayout.minimizedLine(.running, word: "Putting the kettle on", waited: nil)
                == "Putting the kettle on…")
        #expect(FloatingConversationLayout.minimizedLine(.waiting, word: "Brewing", waited: "1m 12s")
                == "Waiting… 1m 12s")
        #expect(FloatingConversationLayout.minimizedLine(.needsYou, word: "Brewing", waited: nil) == "Needs you")
        #expect(FloatingConversationLayout.minimizedLine(.idle, word: "Brewing", waited: nil) == "Done. Hover to expand")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.running) == "Minimized, working")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.waiting) == "Minimized, waiting")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.needsYou) == "Minimized, needs you")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.idle) == "Minimized")
    }

    @Test func aRestingLineSpeaksOnlyWhileNoTurnRuns() {
        let line = FloatingConversationLayout.RestingLine(words: "Stopped by you")
        let loud = FloatingConversationLayout.RestingLine(words: "Ended with an error", tone: .failed)

        #expect(FloatingConversationLayout.minimizedLine(.idle, word: "Brewing", waited: nil, resting: line)
                == "Stopped by you")
        // A stopped or failed turn reads as needing the person, and the caller's line
        // still says which it is.
        #expect(FloatingConversationLayout.minimizedLine(.needsYou, word: "Brewing", waited: nil, resting: loud)
                == "Ended with an error")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.idle, resting: line)
                == "Minimized. Stopped by you")
        // A turn that runs or waits always speaks for itself.
        #expect(FloatingConversationLayout.minimizedLine(.running, word: "Brewing", waited: nil, resting: line)
                == "Brewing…")
        #expect(FloatingConversationLayout.minimizedLine(.waiting, word: "Brewing", waited: "12s", resting: line)
                == "Waiting… 12s")
        #expect(FloatingConversationLayout.minimizedAccessibilityValue(.running, resting: line)
                == "Minimized, working")
        #expect(FloatingConversationLayout.resting(line, for: .waiting) == nil)
    }
}

@MainActor
struct FloatingConversationDismissalTests {
    @Test func outsideClicksCollapseAndPassThroughWhileInsideClicksDoNothing() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let observer = FloatingConversationDismissal.ObserverView(frame: CGRect(x: 20, y: 20, width: 405, height: 144))
        window.contentView?.addSubview(observer)
        defer { observer.stop() }
        var collapses = [Bool]()
        observer.expanded = true
        observer.collapse = { collapses.append($0) }
        func click(_ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let inside = try click(CGPoint(x: 100, y: 100))
        #expect(observer.handle(inside, frontmost: window) === inside)
        #expect(collapses.isEmpty)
        let outside = try click(CGPoint(x: 600, y: 400))
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(collapses == [false])
        observer.expanded = false
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(collapses == [false, false])
        observer.minimized = true
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(observer.handle(inside, frontmost: window) === inside)
        #expect(collapses == [false, false])
        observer.minimized = false
        collapses = []
        observer.expanded = true
        observer.isHidden = true
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(collapses.isEmpty)
    }

    // Escape puts the folded panel away only where that is asked for, and only while the
    // keys are in one of its fields.
    @Test func escapeMinimizesTheFoldedPanelOnlyWhileTheKeysAreInIt() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let observer = FloatingConversationDismissal.ObserverView(frame: CGRect(x: 20, y: 20, width: 405, height: 144))
        let inside = NSTextView(frame: CGRect(x: 40, y: 40, width: 200, height: 40))
        let elsewhere = NSTextView(frame: CGRect(x: 500, y: 400, width: 200, height: 40))
        for view in [observer, inside, elsewhere] { window.contentView?.addSubview(view) }
        defer { observer.stop() }
        var collapses = [Bool]()
        observer.collapse = { collapses.append($0) }
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        window.makeFirstResponder(inside)
        #expect(observer.handle(escape, frontmost: window) === escape)
        #expect(collapses.isEmpty)
        observer.escapeMinimizes = true
        window.makeFirstResponder(elsewhere)
        #expect(observer.handle(escape, frontmost: window) === escape)
        window.makeFirstResponder(window.contentView)
        #expect(observer.handle(escape, frontmost: window) === escape)
        #expect(collapses.isEmpty)
        window.makeFirstResponder(inside)
        #expect(observer.handle(escape, frontmost: window) == nil)
        #expect(collapses == [true])
        // While the app listens the panel is not to be put away, so the key is left alone.
        observer.enabled = false
        #expect(observer.handle(escape, frontmost: window) === escape)
        #expect(collapses == [true])
    }

    @Test func pressesOnTheFoldedTranscriptExpandItButNotOnTheCornerButtonComposerOrOutside() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let observer = FloatingConversationDismissal.ObserverView(frame: CGRect(x: 20, y: 20, width: 405, height: 144))
        window.contentView?.addSubview(observer)
        defer { observer.stop() }
        var expands = 0
        observer.footerHeight = 50
        observer.expand = { expands += 1 }
        func click(_ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let corner = try click(CGPoint(x: 420, y: 160))
        #expect(observer.handle(corner, frontmost: window) === corner)
        _ = observer.handle(try click(CGPoint(x: 600, y: 400)), frontmost: window)
        let composer = try click(CGPoint(x: 100, y: 40))
        #expect(observer.handle(composer, frontmost: window) === composer)
        #expect(expands == 0)
        let body = try click(CGPoint(x: 100, y: 150))
        #expect(observer.handle(body, frontmost: window) === body)
        #expect(expands == 1)
        observer.enabled = false
        _ = observer.handle(body, frontmost: window)
        observer.enabled = true
        observer.expanded = true
        _ = observer.handle(body, frontmost: window)
        #expect(expands == 1)
    }

    @Test func pressesOnAControlInTheFoldedTranscriptLeaveThePanelFolded() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let observer = FloatingConversationDismissal.ObserverView(frame: CGRect(x: 20, y: 20, width: 405, height: 144))
        window.contentView?.addSubview(observer)
        defer { observer.stop() }
        var expands = 0
        var overControl = true
        observer.footerHeight = 50
        observer.expand = { expands += 1 }
        observer.pointerOverControl = { overControl }
        let body = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 100, y: 150),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(observer.handle(body, frontmost: window) === body)
        #expect(expands == 0)
        overControl = false
        _ = observer.handle(body, frontmost: window)
        #expect(expands == 1)
    }

    @Test(arguments: [false, true])
    func overlappingCornerClicksReachTheButtonWithoutChangingThePanel(expanded: Bool) throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let observer = FloatingConversationDismissal.ObserverView(frame: CGRect(x: 20, y: 20, width: 405, height: 144))
        window.contentView?.addSubview(observer)
        defer { observer.stop() }
        observer.expanded = expanded
        observer.footerHeight = 50
        var changes = 0
        observer.expand = { changes += 1 }
        observer.collapse = { _ in changes += 1 }
        for point in [CGPoint(x: 420, y: 160), CGPoint(x: 429, y: 160),
                      CGPoint(x: 420, y: 168), CGPoint(x: 427, y: 166)] {
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            #expect(observer.handle(event, frontmost: window) === event)
        }
        #expect(changes == 0)
    }
}

@MainActor
@Suite(.serialized)
struct DesignConversationViewTests {
    private let testPreferences = TestPreferences()
    @Test(arguments: [false, true])
    func foldingKeepsTheComposerTranscriptAndReadingPosition(reduceMotion: Bool) async throws {
        let (store, scratch) = TestStore.make()
        let project = try TestStore.project(in: store)
        let session = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        let artifact = try #require(store.designArtifactURL(for: session))
        try FileManager.default.createDirectory(at: artifact.deletingLastPathComponent(), withIntermediateDirectories: true)
        try """
            <!doctype html><html><style>
            html, body { margin: 0; width: 1440px; height: 1400px; overflow: hidden; }
            </style>
            <body><h1>Design canvas</h1><input value='Keep canvas state'></body></html>
            """
            .write(to: artifact, atomically: true, encoding: .utf8)
        for index in 0..<20 {
            store.append(ChatMessage(role: .assistant, text: "Message \(index)\n\n" +
                String(repeating: "Keep the reader's place in this conversation. ", count: 12)), to: session.id)
        }
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [.codex: "/usr/bin/true"])
        runner.composer.editDraft(session.id) { $0.text = "Keep this draft" }
        let preferences = scratchDefaults()
        let hosting = NSHostingController(rootView:
            DesignView(sessionID: session.id)
                .environment(\._accessibilityReduceMotion, reduceMotion)
                .environment(store)
                .environment(runner)
                .environment(SessionEngine(store: store, runner: runner, gitStats: GitStatsCache()))
                .environment(AppSettings(agentAvatarURL: scratch.path("avatar.png"), preferences: preferences))
                .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
                .environment(GlobalCommandPaletteController())
                .background(Theme.background)
                .appOverlays())
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 1000, height: 800))
        hosting.view.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer {
            window.close()
            window.contentViewController = nil
            runner.stopAll()
        }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(descendants)
        }
        func click(_ point: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: point,
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
        }
        await waitForLayout(hosting.view)
        let observer = try #require(descendants(hosting.view).compactMap {
            $0 as? FloatingConversationDismissal.ObserverView
        }.first)
        #expect(observer.minimized)
        let openingTab = observer.convert(observer.bounds, to: nil)
        let viewport = try #require(descendants(hosting.view).compactMap { $0 as? DesignCanvasViewport }.first)
        #expect(await waitUntil {
            viewport.layoutSubtreeIfNeeded()
            return viewport.viewport.contentSize.height == 1400
        })
        let canvasFrame = viewport.convert(viewport.bounds, to: nil)
        let artboardFrame = viewport.convert(viewport.viewport.contentFrame, to: nil)
        #expect(abs(openingTab.minY - canvasFrame.minY - 12) < 1)
        // The sheet keeps a strip of desk below it for the small tab, so the tab never covers it.
        #expect(abs(artboardFrame.minY - canvasFrame.minY - DeskMargins.desk.bottom) < 1)
        #expect(openingTab.maxY <= artboardFrame.minY)
        #expect(abs(canvasFrame.minY - DesignWebView.toolbarHeight) < 1)
        viewport.zoom(by: 1.5, at: CGPoint(x: 400, y: 300))
        viewport.pan(by: CGSize(width: 40, height: 20))
        let manualFrame = viewport.viewport.contentFrame
        try click(CGPoint(x: openingTab.midX, y: openingTab.midY))
        #expect(await layoutSettles(hosting.view) { !observer.minimized && observer.bounds.height == 326 })
        #expect(!observer.expanded)
        #expect(observer.bounds.size == CGSize(width: 880, height: 326))
        #expect(viewport.viewport.contentFrame == manualFrame)
        #expect(viewport.viewport.fitBottomInset == 0)
        let composer = try #require(descendants(hosting.view).compactMap { $0 as? NSTextView }.first { $0.isEditable })
        // The text view sits in its own scroll view, inside the panel's composer area. While
        // the panel resizes, SwiftUI nudges that area's scroll offset by up to half a pixel to
        // keep it sharp, and the last nudge can be left behind. So the composer's place is read
        // from the area itself, which is laid out on whole points.
        let composerArea = try #require(composer.enclosingScrollView?.enclosingScrollView)
        func composerAreaFrame() -> CGRect { composerArea.convert(composerArea.bounds, to: nil) }
        // The area is sized to its content, so it never needs a scroll bar.
        func composerAreaFits() -> Bool {
            (composerArea.documentView?.frame.height ?? .infinity) <= composerArea.contentView.bounds.height
        }
        #expect(composerAreaFits())
        let composerFrame = composerAreaFrame()
        let transcript = try #require(descendants(hosting.view).compactMap { $0 as? NSScrollView }.first {
            !($0.documentView is NSTextView) && $0.contentView.documentRect.height > 1000
        })
        let compactFrame = observer.convert(observer.bounds, to: nil)
        let transcriptPress = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
            location: CGPoint(x: compactFrame.midX, y: compactFrame.maxY - 26),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(observer.handle(transcriptPress, frontmost: window) === transcriptPress)
        #expect(await layoutSettles(hosting.view) { observer.expanded })
        #expect(viewport.viewport.contentFrame == manualFrame)
        #expect(await waitUntil {
            hosting.view.layoutSubtreeIfNeeded()
            return abs(composerAreaFrame().minY - composerFrame.minY) < 1
        })
        #expect(composerAreaFits())
        #expect(viewport.convert(viewport.bounds, to: nil) == canvasFrame)
        let selectedText = try #require(descendants(transcript).compactMap { $0 as? NSTextView }.first)
        selectedText.setSelectedRange(NSRange(location: 2, length: 4))
        transcript.contentView.scroll(to: CGPoint(x: 0, y: 200))
        transcript.reflectScrolledClipView(transcript.contentView)
        // Only a person's scroll unpins the transcript from its end. Left pinned, it is sent
        // back to the end as the panel grows, racing the restore of the reading position.
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: transcript)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: transcript)
        await waitForLayout(hosting.view)
        let readingPosition = transcript.documentVisibleRect
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        #expect(observer.handle(escape, frontmost: window) == nil)
        #expect(await layoutSettles(hosting.view) { !observer.expanded && window.firstResponder !== composer })
        store.append(ChatMessage(role: .assistant, text: "A response while the panel is folded."), to: session.id)
        await waitForLayout(hosting.view)
        #expect(!observer.expanded)
        #expect(runner.composer.draft(session.id).text == "Keep this draft")
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let space = try #require(NSEvent.keyEvent(with: type, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: " ", charactersIgnoringModifiers: " ",
                isARepeat: false, keyCode: 49))
            window.sendEvent(space)
        }
        #expect(await layoutSettles(hosting.view) { observer.expanded })
        // The position comes back once the panel has finished growing, which takes longer
        // on a slow machine.
        #expect(await waitUntil { abs(transcript.documentVisibleRect.minY - readingPosition.minY) < 1 })
        #expect(transcript.documentVisibleRect.size == readingPosition.size)
        #expect(descendants(hosting.view).contains { $0 === composer })
        #expect(descendants(hosting.view).contains { $0 === transcript })
        #expect(descendants(hosting.view).contains { $0 === viewport })
        #expect(selectedText.selectedRange() == NSRange(location: 2, length: 4))
        let attachment = Attachment(url: scratch.path("reference.png"))
        runner.composer.attach([attachment], to: session.id)
        await waitForLayout(hosting.view)
        let expandedFrame = observer.convert(observer.bounds, to: nil)
        try click(CGPoint(x: expandedFrame.maxX + 2, y: expandedFrame.maxY + 2))
        #expect(await layoutSettles(hosting.view) { !observer.expanded && observer.bounds.height == 326 })
        let outside = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
            location: CGPoint(x: canvasFrame.minX + 20, y: canvasFrame.maxY - 20),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(await layoutSettles(hosting.view) {
            observer.minimized && observer.bounds.height == FloatingConversationLayout.minimizedSize.height
        })
        #expect(!observer.expanded)
        #expect(observer.minimized)
        #expect(viewport.viewport.contentFrame == manualFrame)
        #expect(observer.bounds.height == FloatingConversationLayout.minimizedSize.height)
        #expect((FloatingConversationLayout.minimizedSize.width...FloatingConversationLayout.minimizedMaxWidth)
                .contains(observer.bounds.width))
        #expect(window.firstResponder !== composer)
        #expect(descendants(hosting.view).contains { $0 === composer })
        let tab = observer.convert(observer.bounds, to: nil)
        #expect(abs(tab.minY - canvasFrame.minY - 12) < 1)
        viewport.fit()
        #expect(abs(viewport.viewport.contentFrame.maxY
                    - viewport.bounds.height + DeskMargins.desk.bottom) < 1)
        try click(CGPoint(x: tab.midX, y: tab.midY))
        #expect(await layoutSettles(hosting.view) { !observer.minimized && observer.bounds.height == 326 })
        #expect(!observer.expanded)
        #expect(observer.bounds.height == 326)
        #expect(runner.composer.draft(session.id).text == "Keep this draft")
        #expect(runner.composer.draft(session.id).attachments == [attachment])
        for width: CGFloat in [480, 700, 1000] {
            window.setContentSize(CGSize(width: width, height: 800))
            await waitForLayout(hosting.view)
            let panel = observer.convert(observer.bounds, to: nil)
            let canvas = viewport.convert(viewport.bounds, to: nil)
            #expect(panel.minX >= canvas.minX && panel.maxX <= canvas.maxX)
            #expect(panel.minY >= canvas.minY && panel.maxY <= canvas.maxY)
            let outside = try #require(NSEvent.mouseEvent(with: .leftMouseDown,
                location: CGPoint(x: canvas.minX + 10, y: canvas.maxY - 10),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            _ = observer.handle(outside, frontmost: window)
            #expect(await layoutSettles(hosting.view) { observer.minimized })
            let pill = observer.convert(observer.bounds, to: nil)
            #expect(abs(pill.minY - canvas.minY - 12) < 1)
            #expect(pill.minX >= canvas.minX && pill.maxX <= canvas.maxX)
            try click(CGPoint(x: pill.midX, y: pill.midY))
            #expect(await layoutSettles(hosting.view) { !observer.minimized })
        }
    }

    @Test(arguments: [false, true])
    func anEmptyDesignKeepsTheConversationOpenUntilTheFirstDesignArrives(hasNotes: Bool) async throws {
        let (store, scratch) = TestStore.make()
        let project = try TestStore.project(in: store)
        let session = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        let artifact = try #require(store.designArtifactURL(for: session))
        let directory = artifact.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if hasNotes {
            try "Design notes".write(to: directory.appendingPathComponent("handoff.md"),
                                     atomically: true, encoding: .utf8)
        }
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [.codex: "/usr/bin/true"])
        let preferences = scratchDefaults()
        let hosting = NSHostingController(rootView:
            DesignView(sessionID: session.id)
                .environment(store)
                .environment(runner)
                .environment(SessionEngine(store: store, runner: runner, gitStats: GitStatsCache()))
                .environment(AppSettings(agentAvatarURL: scratch.path("avatar.png"), preferences: preferences))
                .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
                .environment(GlobalCommandPaletteController())
                .background(Theme.background)
                .appOverlays())
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 1000, height: 800))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer {
            window.close()
            window.contentViewController = nil
            runner.stopAll()
        }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(descendants)
        }
        await waitForLayout(hosting.view)
        let observer = try #require(descendants(hosting.view).compactMap {
            $0 as? FloatingConversationDismissal.ObserverView
        }.first)
        #expect(observer.expanded)
        #expect(!observer.minimized)
        #expect(!observer.enabled)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        #expect(observer.handle(escape, frontmost: window) === escape)
        await waitForLayout(hosting.view)
        #expect(observer.expanded)

        try "body { color: black; }".write(to: directory.appendingPathComponent("style.css"),
                                           atomically: true, encoding: .utf8)
        let screen = hasNotes ? directory.appendingPathComponent("home.html") : artifact
        try """
            {"screens":[{"id":"home","title":"Home","path":"\(screen.lastPathComponent)"}]}
            """.write(to: directory.appendingPathComponent("design.json"),
                      atomically: true, encoding: .utf8)
        // The watcher polls every 400 ms. A manifest alone must leave the panel open
        // through a scan before the HTML file arrives.
        let changed = await waitUntil(timeout: .milliseconds(800)) {
            !observer.expanded || observer.minimized || observer.enabled
        }
        #expect(!changed)

        try "<!doctype html><html><body><h1>First design</h1></body></html>"
            .write(to: screen, atomically: true, encoding: .utf8)
        #expect(await layoutSettles(hosting.view) { observer.enabled && !observer.expanded })
        #expect(!observer.minimized)

        try FileManager.default.removeItem(at: screen)
        #expect(await layoutSettles(hosting.view) { !observer.enabled && observer.expanded })
        #expect(!observer.minimized)
    }

    // Starting a turn swaps the empty canvas for a "Building" one. The panel over it has to
    // stay the same views, or the composer is built twice and both copies fight over focus.
    @Test func startingATurnKeepsTheConversationPanel() async throws {
        let (store, scratch) = TestStore.make()
        let project = try TestStore.project(in: store)
        let session = store.newSession(in: project.id, seed: .init(agent: .codex, mode: .design))
        let agent = scratch.path("slow-agent")
        try "#!/bin/sh\nsleep 5\n".write(to: agent, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: agent.path)
        let runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [.codex: agent.path])
        let preferences = scratchDefaults()
        let hosting = NSHostingController(rootView:
            DesignView(sessionID: session.id)
                .environment(store)
                .environment(runner)
                .environment(SessionEngine(store: store, runner: runner, gitStats: GitStatsCache()))
                .environment(AppSettings(agentAvatarURL: scratch.path("avatar.png"), preferences: preferences))
                .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
                .environment(GlobalCommandPaletteController())
                .background(Theme.background)
                .appOverlays())
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 1000, height: 800))
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer {
            window.close()
            window.contentViewController = nil
            runner.stopAll()
        }
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(descendants)
        }
        func composers() -> [NSTextView] {
            descendants(hosting.view).compactMap { $0 as? NSTextView }.filter(\.isEditable)
        }
        #expect(await layoutSettles(hosting.view) { !composers().isEmpty })
        let composer = try #require(composers().first)
        let panel = try #require(descendants(hosting.view).compactMap {
            $0 as? FloatingConversationDismissal.ObserverView
        }.first)

        runner.send("Improve this screen", sessionID: session.id)
        #expect(await layoutSettles(hosting.view) { runner.state(session.id).isBusy })

        #expect(composers().map(ObjectIdentifier.init) == [ObjectIdentifier(composer)])
        #expect(descendants(hosting.view).contains { $0 === panel })
    }
}
