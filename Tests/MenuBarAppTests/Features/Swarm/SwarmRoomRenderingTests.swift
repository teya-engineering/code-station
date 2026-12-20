import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The rail, a swarm's room and the lines on the sidebar card, drawn in a real window so
// their layout is checked at the widths and team sizes a person can reach.
@MainActor
@Suite(.serialized)
struct SwarmRoomRenderingTests {
    private static let names = ["Outbox relay", "Flaky checkout test", "Docs sweep",
                                "Move every payment retry onto the transactional outbox", "Tidy"]

    private func stops(_ count: Int) -> [SwarmStop] {
        let standings = [SwarmStanding(words: "3 working", tone: .working),
                         SwarmStanding(words: "1 needs you", tone: .needsYou),
                         SwarmStanding(words: "Finished", tone: .finished),
                         SwarmStanding(words: "Standing by", tone: .quiet),
                         SwarmStanding(words: "Stopped", tone: .quiet)]
        return (0..<count).map { SwarmStop(id: UUID(), name: Self.names[$0], standing: standings[$0]) }
    }

    private func window(_ view: some View, size: CGSize, dark: Bool) -> (NSWindow, NSView) {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentViewController = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return (window, host.view)
    }

    // A rail with five swarms and a long name keeps one height at every width: names give
    // way before the row wraps or grows.
    @Test(arguments: [false, true])
    func theRailKeepsOneHeightWithFiveSwarms(reduceMotion: Bool) async throws {
        let stops = stops(5)
        let frame = Frame()
        func rail(_ stops: [SwarmStop], selected: UUID?) -> some View {
            VStack(spacing: 0) {
                SwarmRail(stops: stops, selected: selected,
                          addBlocked: stops.count == 5 ? "A session leads up to 5 swarms. End one to start another." : nil,
                          select: { _ in }, add: {}) { _ in
                    // The open swarm's commands take their room from the stops.
                    ActionButton(title: "Stop", tone: .outlined, height: ControlHeight.md, icon: "stop.fill") {}
                    GlyphButton(icon: "ellipsis", side: ControlHeight.md) {}
                }
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
                Theme.background
            }
            .environment(TooltipPresenter()).environment(MenuPresenter())
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion)
        }
        let (window, view) = window(rail(stops, selected: stops[3].id), size: CGSize(width: 1200, height: 200),
                                    dark: reduceMotion)
        defer { window.close() }
        for width in [1200.0, 860.0, 620.0, 480.0] {
            window.setContentSize(CGSize(width: width, height: 200))
            #expect(await layoutSettles(view) { abs(frame.size.width - width) < 1 })
            #expect(abs(frame.size.width - width) < 1, "width \(width)")
            #expect(abs(frame.size.height - SwarmMetrics.rail) <= 1, "width \(width)")
            try capture(view, name: "rail-\(Int(width))", reduceMotion: reduceMotion)
        }
    }

    // The open swarm's tools stand on the rail while they fit and step down as it narrows:
    // the copies and End swarm go behind the more menu first, then the views. The rail
    // keeps one height throughout.
    @Test(arguments: [false, true])
    func theToolsGiveWayAsTheRailNarrows(reduceMotion: Bool) async throws {
        let stops = stops(2)
        let frame = Frame()
        let shown = Shown()
        let rail = VStack(spacing: 0) {
            SwarmRail(stops: stops, selected: stops[0].id, select: { _ in }, add: {}) { size in
                if size != .menu {
                    RailToolStrip {
                        RailToolSeat(icon: "doc.text", name: "View brief", word: "Brief", isOpen: true) {}
                        RailToolSeat(icon: "person.2", name: "Team", word: "Team", isOpen: false) {}
                        RailToolSeat(icon: "plus.forwardslash.minus", name: "File changes", word: "File changes",
                                     isOpen: false) {}
                        RailToolSeat(icon: "text.bubble", name: "Board history", word: "Board history",
                                     isOpen: false) {}
                    }
                }
                if size == .all {
                    RailToolGlyph(icon: "doc.on.doc", name: "Copy the board's posts",
                                  blocked: "No posts on the board yet") {}
                    RailToolGlyph(icon: "arrow.triangle.branch", name: "Copy branch name", done: true) {}
                }
                ActionButton(title: "Stop", tone: .outlined, height: ControlHeight.md, icon: "stop.fill") {}
                if size == .all {
                    RailToolGlyph(icon: "trash", name: "End swarm…", tint: .deletion, marked: true) {}
                } else {
                    GlyphButton(icon: "ellipsis", side: ControlHeight.md) {}
                }
                Color.clear.frame(width: 0, height: 0).onAppear { shown.size = size }
            }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            Theme.background
        }
        .environment(TooltipPresenter()).environment(MenuPresenter())
        .appOverlays()
        .environment(\._accessibilityReduceMotion, reduceMotion)
        let (window, view) = window(rail, size: CGSize(width: 1200, height: 200), dark: reduceMotion)
        defer { window.close() }
        for (width, size) in [(1200.0, RailToolSize.all), (920.0, .views), (760.0, .menu), (360.0, .menu)] {
            window.setContentSize(CGSize(width: width, height: 200))
            #expect(await layoutSettles(view) { abs(frame.size.width - width) < 1 && shown.size == size })
            #expect(shown.size == size, "width \(width)")
            #expect(abs(frame.size.width - width) < 1, "width \(width)")
            #expect(abs(frame.size.height - SwarmMetrics.rail) <= 1, "width \(width)")
            try capture(view, name: "rail-tools-\(Int(width))", reduceMotion: reduceMotion)
        }
    }

    // A tool opens its view, closes it on a second click, and a swap knows which side the
    // new view's tool lies on.
    @Test func aToolOpensSwapsAndClosesItsView() {
        let playback = SwarmPlayback()
        playback.toggle(.team)
        #expect(playback.panel == .team)
        playback.toggle(.history)
        #expect(playback.panel == .history && playback.panelForward)
        playback.toggle(.brief)
        #expect(playback.panel == .brief && !playback.panelForward)
        playback.toggle(.brief)
        #expect(playback.panel == nil)
        playback.member = "relay"
        playback.toggle(.history)
        #expect(playback.history.member == "relay")
    }

    // The room keeps to the pane at any width: the weave, then Activity across it, with the
    // talk with the coordinator floating at the bottom centre. A row opens in place.
    @Test(arguments: [false, true])
    func aRoomShowsTheWeaveOverActivityAndTheCoordinator(reduceMotion: Bool) async throws {
        // The composer takes no typing while the coordinator's CLI is missing, so the test
        // names one rather than rely on what the machine has installed.
        let fixture = SwarmFixture(paths: [.claudeCode: "/claude"])
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let host = try fixture.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get()
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.editDraft(host.id) { $0.task = "Move payment retries onto the outbox" }
        let started = await fixture.swarms.startHosted(host.id)
        try #require(started)
        let swarm = try #require(fixture.swarms.hosted(by: host.id).first)
        let worker = try await fixture.add("relay", to: swarm.id)
        _ = try await fixture.add("verifier", role: .verifier, to: swarm.id)
        fixture.busy = [worker.id]
        let brief = try fixture.swarms.post(from: "coordinator", in: swarm.id, text: "Move the retries onto the "
            + "outbox, commit, then report to @verifier.", to: ["relay"], kind: .brief).get()
        try fixture.swarms.post(from: "relay", in: swarm.id, text: "Ready for check. One commit on my branch.",
                                to: ["verifier"]).get()
        try fixture.swarms.post(from: "verifier", in: swarm.id, text: "The build fails in `OutboxRelay.swift:41`.",
                                to: ["relay"], kind: .problem).get()
        let command = ToolUse(id: "build", name: "Bash", input: #"{"command":"swift build"}"#, result: "Build complete!",
                              startedAt: Date().addingTimeInterval(-40), finishedAt: Date().addingTimeInterval(-2))
        fixture.store.append(ChatMessage(role: .assistant, tools: [command]), to: worker.id)
        fixture.store.append(ChatMessage(role: .user, text: "Keep the old retry path until the relay is proven."),
                             to: swarm.id)
        fixture.store.append(ChatMessage(role: .assistant, text: "I split the work in two and briefed @relay."),
                             to: swarm.id)
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let focus = Focus()
        let model = SwarmBandModel()
        let conversation = SwarmRoomConversation()
        let frame = Frame()
        let live = try #require(fixture.swarms.swarm(swarm.id))
        let room = SwarmRoom(swarm: live, model: model, conversation: conversation,
                             composerFocused: Bindable(focus).on, close: {})
            .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms!)
            .environment(SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache()))
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion)
        // AppKit shortens a window that does not fit the screen, and CI runners have a small
        // one, so the room is held to the pane it was given rather than to the size asked for.
        let (window, view) = window(room, size: CGSize(width: 1060, height: 720), dark: reduceMotion)
        defer { window.close() }

        for width in [1144.0, 520.0] {
            window.setContentSize(CGSize(width: width, height: 720))
            #expect(await layoutSettles(view) { abs(frame.size.width - width) < 1 })
            #expect(abs(frame.size.width - width) < 1, "width \(width)")
            #expect(abs(frame.size.height - view.bounds.height) < 1, "width \(width)")
            try capture(view, name: "room-\(Int(width))", reduceMotion: reduceMotion)
        }

        // The conversation opens folded at the bottom centre of the room, with the sizes
        // the conversation over a design has, and takes no width from Activity.
        window.setContentSize(CGSize(width: 1144, height: 720))
        #expect(await layoutSettles(view) { abs(frame.size.width - 1144) < 1 })
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        func press(_ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        #expect(await waitUntil {
            descendants(view).contains { $0 is FloatingConversationDismissal.ObserverView }
        })
        let observer = try #require(descendants(view).compactMap {
            $0 as? FloatingConversationDismissal.ObserverView
        }.first)
        let pane = view.bounds.size
        let inset = FloatingConversationLayout.inset(in: pane)
        #expect(await layoutSettles(view) { observer.bounds.width == 880 && observer.bounds.height <= 326 })
        #expect(!conversation.minimized && !conversation.expanded)
        let folded = observer.convert(observer.bounds, to: nil)
        #expect(abs(folded.midX - pane.width / 2) < 1)
        #expect(abs(folded.minY - inset) < 1)
        let composer = try #require(descendants(view).compactMap { $0 as? NSTextView }.first { $0.isEditable })
        #expect(folded.contains(composer.convert(composer.bounds, to: nil)))

        // A press on the folded transcript opens the whole room, and Escape steps back.
        _ = observer.handle(try press(CGPoint(x: folded.midX, y: folded.maxY - 12)), frontmost: window)
        #expect(await layoutSettles(view) { conversation.expanded && observer.bounds.height > 326 })
        #expect(abs(observer.bounds.width - (pane.width - inset * 2)) < 1)
        #expect(abs(observer.bounds.height - (pane.height - inset * 2)) < 1)
        try capture(view, name: "room-conversation-whole", reduceMotion: reduceMotion)
        #expect(observer.handle(escape, frontmost: window) == nil)
        #expect(await layoutSettles(view) { !conversation.expanded && observer.bounds.height <= 326 })
        #expect(!conversation.minimized)

        // A press outside puts it away as the small tab and is left for what it was aimed
        // at. The draft and the composer stay.
        fixture.runner.composer.editDraft(swarm.id) { $0.text = "Keep this draft" }
        let outside = try press(CGPoint(x: 40, y: pane.height - 200))
        #expect(observer.handle(outside, frontmost: window) === outside)
        #expect(await layoutSettles(view) {
            conversation.minimized && observer.bounds.height == FloatingConversationLayout.minimizedSize.height
        })
        let tab = observer.convert(observer.bounds, to: nil)
        #expect((FloatingConversationLayout.minimizedSize.width...FloatingConversationLayout.minimizedMaxWidth)
            .contains(tab.width))
        #expect(abs(tab.midX - pane.width / 2) < 1)
        #expect(abs(tab.minY - FloatingConversationLayout.minimizedBottomInset) < 1)
        #expect(fixture.runner.composer.draft(swarm.id).text == "Keep this draft")
        #expect(descendants(view).contains { $0 === composer })
        try capture(view, name: "room-conversation-tab", reduceMotion: reduceMotion)

        // A reply that lands while the panel is away does not open it.
        fixture.store.append(ChatMessage(role: .assistant, text: "Both branches are in check."), to: swarm.id)
        await waitForLayout(view)
        #expect(conversation.minimized)
        try capture(view, name: "room-conversation-tab-news", reduceMotion: reduceMotion)

        // The size is held outside the room, so the next room opens the way this one was left.
        conversation.minimized = false
        #expect(await layoutSettles(view) { observer.bounds.width == 880 })
        fixture.runner.composer.editDraft(swarm.id) { $0.text = "" }

        // The rail's commands and the room read one replay state, and a picked row opens
        // without pushing the room out of the pane.
        window.setContentSize(CGSize(width: 1144, height: 720))
        let log = SwarmActivity(live, messages: { fixture.store.messages(of: $0) })
        let event = log.events[log.index(of: Swarm.FeedItem.postID(brief.number))]
        model.roomPlayback.toggle(event, in: log)
        #expect(await layoutSettles(view) { abs(frame.size.width - 1144) < 1 })
        #expect(model.roomPlayback.opened(in: log)?.post == brief)
        #expect(abs(frame.size.height - view.bounds.height) < 1)
        try capture(view, name: "room-row-open", reduceMotion: reduceMotion)
        model.roomPlayback.pick("relay")
        await waitForLayout(view)
        #expect(model.roomPlayback.member == "relay" && model.roomPlayback.selection == nil)
        try capture(view, name: "room-member", reduceMotion: reduceMotion)

        // A view opened from the rail hangs over the room and takes no room from it.
        for panel in [SwarmPlayback.Panel.changes, .history] {
            model.roomPlayback.toggle(panel)
            await waitForLayout(view)
            #expect(model.roomPlayback.panel == panel)
            #expect(abs(frame.size.height - view.bounds.height) < 1, "\(panel)")
            try capture(view, name: "room-panel-\(panel)", reduceMotion: reduceMotion)
        }
        model.roomPlayback.toggle(.history)
        #expect(model.roomPlayback.panel == nil)

        // The brief and the team are pages of the room now, opened from its track. The
        // weave stays over each one, and the talk with the coordinator is put away while
        // a page is read and comes back with the run.
        func anchor(_ label: String) -> NSView? { descendants(view).first { $0.identifier?.rawValue == label } }
        func click(_ label: String) throws {
            let target = try #require(anchor(label))
            let rect = target.convert(target.bounds, to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            let mouse = TestMouse()
            try mouse.send(.leftMouseDown, at: point, in: window)
            try mouse.send(.leftMouseUp, at: point, in: window)
        }
        model.roomPlayback.clear()
        #expect(model.roomPlayback.page(for: live) == .run && !conversation.minimized)
        #expect(anchor(SwarmTrack.handoverAhead) != nil)
        for (hint, page) in [("What the team was asked to do", SwarmPlayback.Page.brief),
                             ("Everyone in the swarm and what each one is doing", .team)] {
            try click(hint)
            #expect(await layoutSettles(view) { model.roomPlayback.page(for: live) == page && conversation.minimized })
            #expect(abs(frame.size.height - view.bounds.height) < 1, "\(page)")
            try await capture(view, name: "room-page-\(page)", reduceMotion: reduceMotion, after: .milliseconds(500))
        }
        // A stop that lies ahead says why and opens nothing.
        try click(SwarmTrack.handoverAhead)
        await waitForLayout(view)
        #expect(model.roomPlayback.page(for: live) == .team)
        try click("Activity and the talk with the coordinator")
        #expect(await layoutSettles(view) { model.roomPlayback.page(for: live) == .run && !conversation.minimized })
    }

    @Test(arguments: [false, true])
    func aFinishedRoomOpensOnHandoverAndKeepsTheCoordinatorDraft(reduceMotion: Bool) async throws {
        let fixture = SwarmFixture(paths: [.claudeCode: "/claude"])
        defer { fixture.tearDown() }
        let (repo, project) = try fixture.repository(named: "app")
        let first = "SwarmRoomRenderingTests.swift"
        let second = "SwarmStoreTests.swift"
        try repo.write(first, "old\n")
        try repo.write(second, "old\nlines\n")
        try repo.commit("Set up the test files")
        let (host, swarm) = try await fixture.hosted(in: project)
        let worker = try await fixture.add("room-test", to: swarm.id)
        _ = try await fixture.add("verifier", role: .verifier, agent: .codex, to: swarm.id)
        let path = URL(fileURLWithPath: try #require(worker.worktreePath))
        try "one\ntwo\nthree\n".write(to: path.appendingPathComponent(first), atomically: true, encoding: .utf8)
        try "four\nfive\nsix\nseven\n".write(to: path.appendingPathComponent(second), atomically: true, encoding: .utf8)
        try GitRepo.run(["commit", "-qam", "Fix the fixture"], in: path)
        let hash = try GitRepo.run(["rev-parse", "HEAD"], in: path)
        _ = try fixture.swarms.post(from: "room-test", in: swarm.id, text: "Ready for review.", to: ["verifier"]).get()
        _ = try fixture.swarms.post(from: "verifier", in: swarm.id,
                                    text: "Swarm room and design conversation tests passed with Reduce Motion on and off.\nDesign rules passed.\nFull suite not run.",
                                    to: ["coordinator"], kind: .signOff).get()
        _ = try await fixture.swarms.merge("room-test", in: swarm.id).get()
        for name in ["room-test", "verifier"] {
            _ = try await fixture.swarms.removeMember(name, from: swarm.id, force: false).get()
        }
        _ = try await fixture.swarms.call("swarm_report", arguments: SwarmJSON([
            "summary": "Fixed the swarm room test on CI\n\nThe test expected an editable composer. CI runners do not have the CLI installed, so the app made the composer read-only.",
            "decisions": "The fixture now accepts explicit tool paths. The rendering test passes a path so it behaves the same locally and on CI. Only test code changed.",
            "open": "Check other tests using this fixture without tool paths. They may need an available agent.",
        ]), from: Swarm.coordinatorName, in: swarm.id).get()
        let live = try #require(fixture.swarms.swarm(swarm.id))
        let log = SwarmActivity(live)
        #expect(log.events.count == 11)
        #expect(log.visible(through: 10, member: nil, filter: .messages, query: "").count == 4)
        #expect(log.visible(through: 10, member: nil, filter: .actions, query: "").count == 7)
        #expect(log.visible(through: 10, member: nil, filter: .messages, query: "not run").count == 1)
        #expect(live.mergedTotal?.commits == 1)
        #expect(live.mergedTotal?.added == 7 && live.mergedTotal?.removed == 3)
        #expect(live.verdict(from: "verifier")?.kind == .signOff)
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let focus = Focus()
        let frame = Frame()
        let model = SwarmBandModel()
        let review = model.roomPlayback.review
        fixture.swarms.setOpenRoom(swarm.id, for: host.id)
        let conversation = SwarmRoomConversation()
        fixture.runner.composer.editDraft(swarm.id) { $0.text = "Keep this draft" }
        let room = SwarmRoom(swarm: live, model: model, conversation: conversation,
                             composerFocused: Bindable(focus).on,
                             close: { fixture.swarms.setOpenRoom(nil, for: host.id) })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms!)
            .environment(SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache()))
            .environment(settings)
            .appOverlays()
            .environment(\.accessibilityEnabled, true)
            .environment(\._accessibilityReduceMotion, reduceMotion)
        let pane = CGSize(width: 1160, height: 750)
        let (window, view) = window(room, size: pane, dark: reduceMotion)
        defer { window.close() }
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        func hasComposer() -> Bool {
            descendants(view).contains { $0 is FloatingConversationDismissal.ObserverView }
        }
        try #require(await layoutSettles(view) { !review.loading })
        #expect(review.readFailure == nil)
        #expect(review.projects.first?.range.singleCommit == hash)
        #expect(review.files.map(\.added) == [3, 4])
        #expect(review.files.map(\.removed) == [1, 2])
        #expect(review.blocker(for: live, in: fixture.swarms) == nil)
        // The handover is read, so the talk with the coordinator waits as its tab.
        #expect(model.roomPlayback.page(for: live) == .handover)
        #expect(await layoutSettles(view) { hasComposer() && conversation.minimized })
        for width in [1160.0, 810.0, 520.0, 360.0] {
            window.setContentSize(CGSize(width: width, height: pane.height))
            #expect(await layoutSettles(view) { abs(frame.size.width - width) < 1 })
            #expect(abs(frame.size.height - view.bounds.height) < 1)
            try capture(view, name: "handover-ready-\(Int(width))", reduceMotion: reduceMotion)
        }
        window.setContentSize(pane)
        try #require(await layoutSettles(view) { abs(frame.size.width - pane.width) < 1 })
        func anchor(_ label: String) -> NSView? {
            descendants(view).first { $0.identifier?.rawValue == label }
        }
        func click(_ label: String) throws {
            let button = try #require(anchor(label))
            // CI's small screen caps the window's height, which can leave the handover's
            // footer below the fold, so bring the target into view the way a person would.
            button.scrollToVisible(button.bounds)
            view.layoutSubtreeIfNeeded()
            let rect = button.convert(button.bounds, to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            let mouse = TestMouse()
            try mouse.send(.leftMouseDown, at: point, in: window)
            try mouse.send(.leftMouseUp, at: point, in: window)
        }
        func pressEscape() throws {
            let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
            #expect(window.performKeyEquivalent(with: escape))
        }
        for label in ["Expand report", "View verification evidence", second, "View full diff"] {
            try click(label)
            try #require(await layoutSettles(view) { anchor("Close") != nil })
            let boundaries = descendants(view).compactMap { $0 as? FocusBoundary.BoundaryView }
            let dialog = try #require(boundaries.first { $0.active })
            #expect(boundaries.count { $0.active } == 1)
            window.recalculateKeyViewLoop()
            #expect(dialog.move(backward: false))
            #expect(dialog.move(backward: true))
            if label == second || label == "View full diff" {
                let count = label == second ? 1 : 2
                #expect(await layoutSettles(view) {
                    descendants(view).compactMap { $0 as? NSTextView }.count {
                        $0.string.contains("+four") || $0.string.contains("+one")
                    } == count
                })
            }
            try capture(view, name: "handover-\(label)", reduceMotion: reduceMotion)
            try pressEscape()
            try #require(await layoutSettles(view) { anchor("Close") == nil })
            #expect(fixture.swarms.openRoom(of: host.id)?.id == swarm.id)
        }
        try click("Review what ending this swarm removes")
        try #require(await layoutSettles(view) {
            descendants(view).compactMap { $0 as? FocusBoundary.BoundaryView }.allSatisfy { !$0.active }
        })
        try pressEscape()
        try #require(await layoutSettles(view) {
            descendants(view).compactMap { $0 as? FocusBoundary.BoundaryView }.contains { $0.active }
        })
        #expect(fixture.swarms.swarm(swarm.id)?.report == live.report)
        try click("Activity and the talk with the coordinator")
        try #require(await layoutSettles(view) {
            model.roomPlayback.page(for: live) == .run && !conversation.minimized
        })
        #expect(fixture.runner.composer.draft(swarm.id).text == "Keep this draft")
        try pressEscape()
        try #require(await layoutSettles(view) {
            model.roomPlayback.page(for: live) == .handover && conversation.minimized
        })
        // The weave ends at the merge node and the chat's hub, and the band hands back.
        #expect(anchor("View what the swarm merged") != nil)
        #expect(anchor("The session's chat, where the result goes") != nil)
        try click(review.impact(of: live))
        try #require(await layoutSettles(view) { anchor("Show the handover in chat") != nil })
        fixture.busy = [host.id]
        let sent = try #require(fixture.swarms.swarm(swarm.id))
        #expect(sent.handBackRanges?.first?.singleCommit == hash)
        try #require(await layoutSettles(view) { !review.loading && review.files.count == 2 })
        try capture(view, name: "handover-delivered", reduceMotion: reduceMotion)
    }

    // Opening a room draws it once on the session's old band, and the session then gives
    // the room a new one. The new band's review must still be checked.
    @Test func aRoomChecksItsHandoverAgainOnANewBand() async throws {
        let fixture = SwarmFixture(paths: [.claudeCode: "/claude"])
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let (host, swarm) = try await fixture.hosted(in: project)
        _ = try await fixture.swarms.call("swarm_report", arguments: SwarmJSON([
            "summary": "Nothing changed", "decisions": "None", "open": "Nothing",
        ]), from: Swarm.coordinatorName, in: swarm.id).get()
        let live = try #require(fixture.swarms.swarm(swarm.id))
        #expect(live.canHandBack)
        fixture.swarms.setOpenRoom(swarm.id, for: host.id)
        let band = Band()
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let room = BandedRoom(swarm: live, band: band)
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms!)
            .environment(SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache()))
            .environment(settings)
            .appOverlays()
        let (window, view) = window(room, size: CGSize(width: 1160, height: 750), dark: false)
        defer { window.close() }
        try #require(await layoutSettles(view) { !band.model.roomPlayback.review.loading })
        band.model = SwarmBandModel()
        let replaced = band.model.roomPlayback.review
        #expect(replaced.loading)
        #expect(await layoutSettles(view) { !replaced.loading })
        #expect(replaced.blocker(for: live, in: fixture.swarms) == nil)
    }

    @Test func viewInChatRevealsAReceiptOutsideTheOpeningPage() async throws {
        let fixture = SwarmFixture(paths: [.claudeCode: "/claude"])
        defer { fixture.tearDown() }
        let (host, swarm) = try await fixture.hosted()
        _ = try await fixture.swarms.call("swarm_report", arguments: SwarmJSON([
            "summary": "Reviewed the parser",
            "findings": "The parser handles both formats.",
        ]), from: Swarm.coordinatorName, in: swarm.id).get()
        _ = try await fixture.swarms.handBack(swarm.id).get()
        for index in 0..<40 {
            fixture.store.append(ChatMessage(role: .assistant, text: "Later message \(index)\n\nMore details."), to: host.id)
        }
        fixture.store.selection = .session(host.id)
        fixture.swarms.setOpenRoom(swarm.id, for: host.id)
        let terminals = TerminalStore(registry: ShellRegistry(directory: ShellNotes.scratch()))
        defer { terminals.stopEverything() }
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let stats = GitStatsCache()
        let page = SessionView(sessionID: host.id)
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms!)
            .environment(SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: stats))
            .environment(terminals).environment(settings).environment(stats)
            .environment(PullRequestReviewStore())
            .environment(MobileAccessController(store: fixture.store, runner: fixture.runner, gitStats: stats))
            .environment(ShortcutStore(storageURL: fixture.scratch.path("shortcuts.json")))
            .environment(GlobalCommandPaletteController())
            .appOverlays()
            .environment(\._accessibilityReduceMotion, true)
            .onDisappear(perform: fixture.tearDown)
        let (window, view) = window(page, size: CGSize(width: 1160, height: 820), dark: false)
        defer {
            window.close()
            window.contentViewController = nil
        }
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        func link() -> NSView? {
            descendants(view).first { $0.identifier?.rawValue == "Show the handover in chat" }
        }
        try #require(await layoutSettles(view) { link() != nil })
        let button = try #require(link())
        let rect = button.convert(button.bounds, to: nil)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let mouse = TestMouse()
        try mouse.send(.leftMouseDown, at: point, in: window)
        try mouse.send(.leftMouseUp, at: point, in: window)
        try #require(await layoutSettles(view) {
            guard fixture.swarms.openRoom(of: host.id) == nil else { return false }
            return descendants(view).compactMap { $0 as? NSScrollView }.contains { scroll in
                guard !(scroll.documentView is NSTextView) else { return false }
                let document = scroll.contentView.documentRect
                let visible = scroll.documentVisibleRect
                let distance = scroll.documentView?.isFlipped == true
                    ? document.maxY - visible.maxY : visible.minY - document.minY
                return distance > 1000
            }
        })
        try capture(view, name: "handover-chat", reduceMotion: true)
    }

    // The coordinator's state in words, beside its name and on the small tab.
    @Test func theCoordinatorsLineNamesItsStateInWords() {
        func line(asking: Bool = false, busy: Bool = false, stopped: Bool = false, finished: Bool = false,
                  handedBack: Bool = false, doing: String = "Waiting for reports") -> SwarmCoordinatorLine {
            SwarmCoordinatorLine(asking: asking, busy: busy, stopped: stopped, finished: finished,
                                 handedBack: handedBack, doing: doing)
        }
        let waiting = line()
        #expect(waiting.tone == .waiting && waiting.words == "Waiting for reports")
        #expect(waiting.tab(said: nil) == "Waiting for reports")
        // What it just said stands in for its state for a moment.
        #expect(waiting.tab(said: "Both branches are merged.") == "Both branches are merged.")
        #expect(waiting.showsSaid("Both branches are merged."))

        let writing = line(busy: true)
        #expect(writing.tone == .writing && writing.tab(said: "An older line") == "Writing…")
        #expect(!writing.showsSaid("An older line"))
        let asking = line(asking: true, busy: true)
        #expect(asking.tone == .needsYou && asking.tab(said: "An older line") == "Needs you")

        let stopped = line(stopped: true)
        #expect(stopped.tone == .quiet && stopped.words == "Stopped")
        #expect(stopped.tab(said: nil) == "Stopped. Hover to open")

        // A finished swarm that has not been handed back waits on the person.
        let finished = line(stopped: true, finished: true, doing: "Reported to you")
        #expect(finished.tone == .needsYou && finished.tab(said: nil) == "Reported to you")
        let handedBack = line(finished: true, handedBack: true, doing: "Reported to you")
        #expect(handedBack.tone == .quiet && handedBack.tab(said: nil) == "Handed back. Hover to open")

        #expect(SwarmCoordinatorLine.firstLine(of: "\n  `settings-2` is merged.\nOnly Keys is left.")
                == "settings-2 is merged.")
        #expect(SwarmCoordinatorLine.firstLine(of: " \n") == nil)
    }

    // The handback's line in the chat keeps one row with its totals beside the name.
    @Test(arguments: [false, true])
    func aHandBackLineKeepsOneRow(reduceMotion: Bool) async throws {
        let frame = Frame()
        let line = VStack(spacing: 0) {
            SwarmHandoffLine(title: "Handed back Swarm 2", date: Date(), text: "The coordinator's report:\n\nSummary:\nDone.",
                             working: false) {
                Text("3 branches merged, 5 commits, +120 -30").font(Typography.detail).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            SwarmHandoffLine(title: "Drafting a brief for a swarm", date: Date(), text: nil, working: true) { EmptyView() }
            Spacer(minLength: 0)
        }
        .padding(Space.pane)
        .background(Theme.background)
        .environment(TooltipPresenter()).environment(MenuPresenter())
        .appOverlays()
        .environment(\._accessibilityReduceMotion, reduceMotion)
        let (window, view) = window(line, size: CGSize(width: 640, height: 160), dark: reduceMotion)
        defer { window.close() }
        #expect(await layoutSettles(view) { frame.size.height > 0 })

        #expect(abs(frame.size.height - ControlHeight.xl) <= 1)
        try capture(view, name: "hand-back-line", reduceMotion: reduceMotion)
    }

    // With five lanes on show, a room in a 1440 by 900 window keeps at least ten rows of
    // Activity under the weave.
    @Test func fiveLanesLeaveRoomForTenRows() {
        let pane = 900 - Theme.headerHeight - Theme.subHeaderHeight - SwarmMetrics.rail
        let weave = Theme.subHeaderHeight + SwarmCanvasMetrics.lane * CGFloat(SwarmCanvasMetrics.lanesShown)
        let rows = (pane - weave - Theme.subHeaderHeight) / (SwarmCanvasMetrics.row + Space.xxs)
        #expect(rows >= 10)
        #expect(weave <= pane * SwarmCanvasMetrics.weaveShare)
    }

    // Five swarms on a card: three lines, then one row for the rest, at one height each.
    @Test(arguments: [false, true])
    func aCardShowsThreeLinesAndFoldsTheRest(reduceMotion: Bool) async throws {
        func rows(_ count: Int, _ standing: Swarm.Standing) -> [SidebarCrew.Row] {
            (0..<count).map {
                SidebarCrew.Row(id: UUID(), name: "fix-\($0 + 1)", agent: .claudeCode, role: .worker,
                                standing: standing, selected: false)
            }
        }
        let stops = stops(5)
        let teams = [rows(3, .working), rows(9, .needsYou), [], rows(2, .standingBy), rows(1, .standingBy)]
        let lines = zip(stops, teams).map { stop, team in
            SidebarSwarmLines.Line(id: stop.id, name: stop.name, rows: team, standing: stop.standing,
                                   finished: stop.standing.tone == .finished ? .init(merged: 2) : nil)
        }
        let frame = Frame()
        let card = VStack(spacing: 0) {
            SidebarSwarmLines(lines: lines, picked: lines[0].id, openSwarm: { _ in }, openMember: { _, _ in })
                .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            Spacer(minLength: 0)
        }
        .frame(width: 266)
        .environment(TooltipPresenter()).environment(MenuPresenter())
        .appOverlays()
        .environment(\._accessibilityReduceMotion, reduceMotion)
        let (window, view) = window(card, size: CGSize(width: 266, height: 260), dark: reduceMotion)
        defer { window.close() }
        #expect(await layoutSettles(view) { frame.size.height > 0 })

        let line = SwarmMetrics.crewStrip + 1
        #expect(frame.size.height > line * CGFloat(SwarmMetrics.cardLines))
        #expect(frame.size.height < line * CGFloat(SwarmMetrics.cardLines + 2))
        try capture(view, name: "card-lines", reduceMotion: reduceMotion)
    }

    @Observable final class Frame { var size = CGSize.zero }
    @Observable final class Focus { var on = false }
    @MainActor @Observable final class Band { var model = SwarmBandModel() }

    private struct BandedRoom: View {
        let swarm: Swarm
        let band: Band
        @State private var focused = false

        var body: some View {
            SwarmRoom(swarm: swarm, model: band.model, conversation: SwarmRoomConversation(),
                      composerFocused: $focused, close: {})
        }
    }
    final class Shown { var size: RailToolSize? }

    // A page that has just been turned to is pictured once it has finished arriving.
    private func capture(_ view: NSView, name: String, reduceMotion: Bool, after wait: Duration) async throws {
        guard ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] != nil else { return }
        try await Task.sleep(for: wait)
        try capture(view, name: name, reduceMotion: reduceMotion)
    }

    private func capture(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-reduce-\(reduceMotion).png"))
    }
}
