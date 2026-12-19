import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SessionScrollTests {
    @Test(arguments: [false, true])
    func restoringTheTerminalPreservesTheTranscriptReadingPosition(reduceMotion: Bool) async throws {
        let pane = try Pane(reduceMotion: reduceMotion)
        defer { pane.close() }
        let scope = TerminalScope.session(pane.harness.session.id)
        pane.terminals.reveal(scope, directory: pane.harness.scratch.url.path)
        let scroll = try await pane.transcript()
        pane.scroll(scroll, awayFromBottom: 500)
        await waitForLayout(pane.view)
        #expect(pane.distanceFromBottom(scroll) > 100)
        let distance = pane.distanceFromBottom(scroll)
        let size = scroll.frame.size
        pane.terminals.setMaximized(true, for: scope)
        await waitForLayout(pane.view)
        #expect(scroll.frame.size == size)
        pane.terminals.setMaximized(false, for: scope)
        await waitForLayout(pane.view)
        let restored = try #require(pane.views.compactMap { $0 as? NSScrollView }.first {
            !($0.documentView is NSTextView)
                && $0.contentView.documentRect.height > $0.documentVisibleRect.height + 1000
        })
        #expect(restored === scroll)
        #expect(abs(pane.distanceFromBottom(restored) - distance) < 1)
    }

    @Test func findRefreshesWhenTextStreamsIntoAnExistingMessage() async throws {
        let find = TranscriptFind()
        let pane = try Pane(find: find)
        defer { pane.close() }
        _ = try await pane.transcript()
        let sessionID = pane.harness.session.id
        let messages = pane.harness.store.transcript(of: sessionID)
        let message = try #require(messages.last)
        let state = pane.harness.runner.state(sessionID)
        find.open(query: "parser", in: messages)
        #expect(await layoutSettles(pane.view) { find.summary == "No matches" })
        let jump = find.jumpRequest

        pane.harness.store.updateMessage(message.id, in: sessionID) {
            $0.text += "\n\nThe **parser** is ready."
        }
        #expect(await layoutSettles(pane.view) { find.summary == "1 of 1" })
        #expect(find.currentMatch?.messageID == message.id)
        #expect(find.jumpRequest == jump + 1)

        let selected = find.currentMatch
        let firstJump = find.jumpRequest
        pane.harness.store.updateMessage(message.id, in: sessionID) {
            $0.text += " The parser tests pass."
        }
        #expect(await layoutSettles(pane.view) { find.summary == "1 of 2" })
        #expect(find.currentMatch == selected)
        #expect(find.jumpRequest == firstJump)
        find.move(by: 1)
        #expect(find.currentMatch?.occurrence == 1)
        #expect(pane.harness.store.transcript(of: sessionID).count == messages.count)
        #expect(pane.harness.runner.state(sessionID) == state)
    }

    // The bar takes height from the top of the transcript. The end of the conversation
    // must not drop out of sight for even one pass before it is scrolled back.
    @Test func openingAndClosingFindKeepsAPinnedTranscriptStill() async throws {
        let find = TranscriptFind()
        let pane = try Pane(find: find)
        defer { pane.close() }
        let scroll = try await pane.transcript()
        let documentView = try #require(scroll.documentView)
        func endInWindow() -> CGFloat {
            let end = documentView.isFlipped ? documentView.bounds.maxY : documentView.bounds.minY
            return documentView.convert(NSPoint(x: 0, y: end), to: nil).y
        }
        let resting = endInWindow()
        let height = scroll.frame.height

        find.open(in: pane.harness.store.transcript(of: pane.harness.session.id))
        pane.view.layoutSubtreeIfNeeded()
        #expect(scroll.frame.height < height)
        #expect(endInWindow() == resting)

        find.close()
        pane.view.layoutSubtreeIfNeeded()
        #expect(scroll.frame.height == height)
        #expect(endInWindow() == resting)
    }

    @Test(arguments: [CGFloat(760), CGFloat(1000)])
    func theAgentIndicatorRevealsDelegationOutsideTheLoadedMessages(width: CGFloat) async throws {
        let pane = try Pane(includesAgent: true, width: width)
        defer { pane.close() }
        pane.window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        pane.window.orderFront(nil)
        let scroll = try await pane.transcript()
        let indicator = try #require(pane.views.first {
            $0.identifier?.rawValue == "Show agents in the transcript"
                && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty
        })
        let frame = indicator.convert(indicator.bounds, to: nil)
        let point = NSPoint(x: frame.midX, y: frame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: pane.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            pane.window.sendEvent(event)
        }
        #expect(await layoutSettles(pane.view) { pane.distanceFromBottom(scroll) > 1000 })
    }

    @Test(arguments: [false, true])
    func submittingAndQueuingPromptsResumeFollowingALongTranscript(multiline: Bool) async throws {
        let pane = try Pane()
        defer { pane.close() }
        // Claude takes prompts as soon as it starts, so only this setting holds the second one back.
        pane.settings.midTurnPromptDelivery = .afterTurn
        let scroll = try await pane.transcript()
        let editor = try #require(pane.views.compactMap { $0 as? NSTextView }
            .first { $0.isEditable })

        let firstPrompt = multiline
            ? "Start the next turn\nKeep the changes focused.\nRun the tests before finishing."
            : "Start the next turn"
        for prompt in [firstPrompt, "Queue another prompt"] {
            pane.scroll(scroll, awayFromBottom: 300)
            await waitForLayout(pane.view)
            #expect(pane.distanceFromBottom(scroll) > 100)

            pane.harness.runner.composer.editDraft(pane.harness.session.id) { $0.text = prompt }
            #expect(await layoutSettles(pane.view) { editor.string == prompt })
            #expect(editor.delegate?.textView?(
                editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
            #expect(await layoutSettles(pane.view) { abs(pane.distanceFromBottom(scroll)) < 2 })

            #expect(pane.harness.runner.composer.draft(pane.harness.session.id).isEmpty)
        }

        #expect(pane.harness.store.transcript(of: pane.harness.session.id)
            .contains { $0.role == .user && $0.text == firstPrompt })
        #expect(pane.harness.runner.queued(pane.harness.session.id).map(\.text)
            == ["Queue another prompt"])
    }

    @Test func incomingTextRespectsReadingEarlierMessagesAndFollowsNearTheBottom() async throws {
        let pane = try Pane()
        defer { pane.close() }
        let scroll = try await pane.transcript()
        let message = try #require(pane.harness.store.transcript(of: pane.harness.session.id).last)

        pane.scroll(scroll, awayFromBottom: 300)
        await waitForLayout(pane.view)
        pane.harness.store.updateMessage(message.id, in: pane.harness.session.id) {
            $0.text += "\n\nMore text while reading an earlier message."
        }
        await waitForLayout(pane.view)
        #expect(pane.distanceFromBottom(scroll) > 100)

        pane.scroll(scroll, awayFromBottom: 12)
        await waitForLayout(pane.view)
        pane.harness.store.updateMessage(message.id, in: pane.harness.session.id) {
            $0.text += "\n\nMore text while following the conversation."
        }
        #expect(await layoutSettles(pane.view) { abs(pane.distanceFromBottom(scroll)) < 2 })
    }

    // A mouse wheel moves the transcript without any live-scroll notification, and must
    // still stop it following the conversation.
    @Test func aMouseWheelScrollKeepsItsPlaceWhenRowsChangeHeight() async throws {
        let pane = try Pane()
        defer { pane.close() }
        let scroll = try await pane.transcript()
        let message = try #require(pane.harness.store.transcript(of: pane.harness.session.id).last)

        let document = scroll.contentView.documentRect
        let visible = scroll.documentVisibleRect
        scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: document.maxY - visible.height - 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        // The test host has no window server to route a real wheel event, so the
        // observer is asked to read the position the way a wheel event would ask it.
        let observer = try #require(pane.views.compactMap { $0 as? TranscriptScrollObserverView }.first)
        observer.readPosition()
        await waitForLayout(pane.view)

        pane.harness.store.updateMessage(message.id, in: pane.harness.session.id) {
            $0.text += "\n\nMore text while reading an earlier message."
        }
        await waitForLayout(pane.view)
        #expect(pane.distanceFromBottom(scroll) > 100)
    }

    @MainActor
    private final class Pane {
        let harness: RunnerHarness
        let terminals = TerminalStore(registry: ShellRegistry(directory: ShellNotes.scratch()))
        let settings: AppSettings
        let window: NSWindow
        let view: NSView

        init(includesAgent: Bool = false, find: TranscriptFind = TranscriptFind(),
             width: CGFloat = 1000, reduceMotion: Bool = false) throws {
            harness = try RunnerHarness(agent: .claudeCode, script: """
            IFS= read -r input
            printf '%s\n' '{"type":"system","subtype":"init","session_id":"scroll-fixture"}'
            wait_for "$folder/finish"
            """)
            harness.store.selection = .session(harness.session.id)
            if includesAgent {
                harness.store.append(ChatMessage(role: .assistant, tools: [
                    ToolUse(id: "reviewer", name: "Agent",
                            input: #"{"name":"reviewer","description":"Review the diff"}"#,
                            result: "Could not read the diff.", isError: true)
                ]), to: harness.session.id)
            }
            for index in 0..<40 {
                harness.store.append(ChatMessage(role: .assistant, text:
                    "Message \(index)\n\n" + String(repeating:
                        "A long conversation needs room to read earlier messages. ", count: 8)),
                    to: harness.session.id)
            }
            let preferences = scratchDefaults()
            let settings = AppSettings(agentAvatarURL: harness.scratch.path("avatar.png"),
                                       preferences: preferences)
            self.settings = settings
            let hosting = NSHostingController(rootView:
                SessionView(sessionID: harness.session.id, transcriptFind: find)
                    .environment(\._accessibilityReduceMotion, reduceMotion)
                    .environment(harness.store)
                    .environment(harness.runner)
                    .environment(SessionEngine(store: harness.store, runner: harness.runner,
                                               gitStats: GitStatsCache()))
                    .environment(terminals)
                    .environment(settings)
                    .environment(GitStatsCache())
                    .environment(PullRequestReviewStore())
                    .environment(MobileAccessController(store: harness.store,
                                                        runner: harness.runner,
                                                        gitStats: GitStatsCache()))
                    .environment(ShortcutStore(storageURL: harness.scratch.path("shortcuts.json")))
                    .environment(GlobalCommandPaletteController())
                    .appOverlays())
            hosting.sizingOptions = []
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = hosting
            window.setContentSize(NSSize(width: width, height: 700))
            hosting.view.frame = NSRect(x: 0, y: 0, width: width, height: 700)
            view = hosting.view
        }

        func close() {
            terminals.stopEverything()
            window.close()
            window.contentViewController = nil
            harness.tearDown()
        }

        var views: [NSView] {
            func descendants(_ view: NSView) -> [NSView] {
                view.subviews + view.subviews.flatMap(descendants)
            }
            return descendants(view)
        }

        func transcript() async throws -> NSScrollView {
            func transcriptView() -> NSScrollView? {
                views.compactMap { $0 as? NSScrollView }.first {
                    !($0.documentView is NSTextView)
                        && $0.contentView.documentRect.height > $0.documentVisibleRect.height + 1000
                }
            }
            #expect(await layoutSettles(view) {
                guard let scroll = transcriptView() else { return false }
                return abs(distanceFromBottom(scroll)) < 2
            })
            let scroll = try #require(transcriptView())
            #expect(abs(distanceFromBottom(scroll)) < 2)
            return scroll
        }

        func distanceFromBottom(_ scroll: NSScrollView) -> CGFloat {
            let document = scroll.contentView.documentRect
            let visible = scroll.documentVisibleRect
            return scroll.documentView?.isFlipped == true
                ? document.maxY - visible.maxY
                : visible.minY - document.minY
        }

        func scroll(_ scroll: NSScrollView, awayFromBottom distance: CGFloat) {
            let document = scroll.contentView.documentRect
            let visible = scroll.documentVisibleRect
            let y = scroll.documentView?.isFlipped == true
                ? document.maxY - visible.height - distance
                : document.minY + distance
            scroll.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification,
                                            object: scroll)
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification,
                                            object: scroll)
        }
    }
}
