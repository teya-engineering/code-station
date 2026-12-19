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
        for panel in [SwarmPlayback.Panel.brief, .team, .changes, .history] {
            model.roomPlayback.toggle(panel)
            await waitForLayout(view)
            #expect(model.roomPlayback.panel == panel)
            #expect(abs(frame.size.height - view.bounds.height) < 1, "\(panel)")
            try capture(view, name: "room-panel-\(panel)", reduceMotion: reduceMotion)
        }
        model.roomPlayback.toggle(.history)
        #expect(model.roomPlayback.panel == nil)
    }

    // A finished swarm puts its result over the composer. The folded panel names the
    // report and stays within its cap, and the whole room shows the report, which scrolls
    // inside its block. The room stays in the pane at any width.
    @Test(arguments: [false, true])
    func aFinishedRoomShowsTheReportOverHandBack(reduceMotion: Bool) async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, project) = try fixture.repository(named: "app")
        let host = try fixture.store.insertSession(in: project.id, seed: .init(agent: .claudeCode)).get()
        fixture.swarms.openSetup(for: host.id)
        fixture.swarms.editDraft(host.id) { $0.task = "Move payment retries onto the outbox" }
        try #require(await fixture.swarms.startHosted(host.id))
        let swarm = try #require(fixture.swarms.hosted(by: host.id).first)
        _ = try await fixture.add("relay", to: swarm.id)
        _ = try await fixture.swarms.removeMember("relay", from: swarm.id, force: true).get()
        _ = try await fixture.swarms.call("swarm_report", arguments: SwarmJSON([
            "summary": "Moved every payment retry onto the transactional outbox. The relay sends them in order.",
            "decisions": String(repeating: "Kept the old table for reads until the relay is proven. ", count: 12),
            "open": "The verifier noted the backoff is not tuned for 429 responses.",
        ]), from: Swarm.coordinatorName, in: swarm.id).get()
        let live = try #require(fixture.swarms.swarm(swarm.id))
        #expect(live.canHandBack)

        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let focus = Focus()
        let frame = Frame()
        let conversation = SwarmRoomConversation()
        let room = SwarmRoom(swarm: live, model: SwarmBandModel(), conversation: conversation,
                             composerFocused: Bindable(focus).on, close: {})
            .onGeometryChange(for: CGSize.self) { $0.size } action: { frame.size = $0 }
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms!)
            .environment(SessionEngine(store: fixture.store, runner: fixture.runner, gitStats: GitStatsCache()))
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion)
        let (window, view) = window(room, size: CGSize(width: 1060, height: 720), dark: reduceMotion)
        defer { window.close() }

        for width in [1144.0, 520.0] {
            window.setContentSize(CGSize(width: width, height: 720))
            #expect(await layoutSettles(view) { abs(frame.size.width - width) < 1 })
            #expect(abs(frame.size.width - width) < 1, "width \(width)")
            #expect(abs(frame.size.height - view.bounds.height) < 1, "width \(width)")
            try capture(view, name: "room-report-\(Int(width))", reduceMotion: reduceMotion)
        }
        func descendants(_ view: NSView) -> [NSView] { view.subviews + view.subviews.flatMap(descendants) }
        #expect(await waitUntil {
            descendants(view).contains { $0 is FloatingConversationDismissal.ObserverView }
        })
        let observer = try #require(descendants(view).compactMap {
            $0 as? FloatingConversationDismissal.ObserverView
        }.first)
        #expect(await layoutSettles(view) { observer.bounds.height > 0 && observer.bounds.height <= 326 })
        conversation.expanded = true
        #expect(await layoutSettles(view) { observer.bounds.height > 326 })
        #expect(abs(frame.size.height - view.bounds.height) < 1)
        try capture(view, name: "room-report-whole", reduceMotion: reduceMotion)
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
    final class Shown { var size: RailToolSize? }

    private func capture(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-reduce-\(reduceMotion).png"))
    }
}
