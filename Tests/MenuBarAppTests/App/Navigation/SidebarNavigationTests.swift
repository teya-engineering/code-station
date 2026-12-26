import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct SidebarNavigationTests {
    @Test(arguments: [true, false], [true, false])
    func overviewDrawerClosesAndReturnsToTheSplitView(reduceMotion: Bool, standalone: Bool) async throws {
        let previous = Preferences.sidebarExpansion()
        defer { Preferences.setSidebarExpansion(previous) }
        let harness = try SidebarHarness()
        defer { harness.close() }
        let project = try TestStore.project(in: harness.store, named: "mobile")
        let workspace = try #require(harness.store.addWorkspace(name: "Mobile", projectIDs: [project.id],
                                                                leadProjectID: project.id))
        let actions = standalone ? "Project actions" : "Workspace actions"
        if standalone {
            harness.store.selectProject(project.id)
        } else {
            harness.store.selectWorkspace(workspace.id)
        }
        harness.mount(reduceMotion: reduceMotion, overviewWindow: true)
        let window = try #require(harness.window)
        let view = try #require(harness.hosting?.view)

        func find(_ label: String, in element: AnyObject) -> AnyObject? {
            if element.accessibilityLabel?() == label { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let hit = find(label, in: child as AnyObject) { return hit }
            }
            return nil
        }

        try #require(await layoutSettles(view) { find("Show sidebar", in: view) != nil })
        try harness.snapshot("\(standalone ? "project" : "workspace")-collapsed-\(reduceMotion)")
        try #require(find("Show sidebar", in: view)?.accessibilityPerformPress?() == true)
        try #require(await layoutSettles(view) { find("Hide sidebar", in: view) != nil })
        try await Task.sleep(for: .seconds(Motion.controlDuration + Motion.hoverDuration))
        try harness.snapshot("\(standalone ? "project" : "workspace")-drawer-\(reduceMotion)")
        let canActOnOverview = find(actions, in: view)?.isAccessibilityEnabled?() == true
        #expect(!canActOnOverview)
        let hide = try #require(find("Hide sidebar", in: view)?.accessibilityFrame?())
        #expect(window.convertFromScreen(hide).maxX <= SessionOverviewMetrics.sidebarWidth)
        try #require(find("Hide sidebar", in: view)?.accessibilityPerformPress?() == true)
        try #require(await waitUntil { find("Show sidebar", in: view) != nil })
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.center()
        try #require(await layoutSettles(view) {
            find("Hide sidebar", in: view) != nil && find(actions, in: view) != nil
        })
        try await Task.sleep(for: .seconds(Motion.controlDuration + Motion.hoverDuration))
        try harness.snapshot("\(standalone ? "project" : "workspace")-docked-\(reduceMotion)")
    }

    @Test func restoresRevealsAndCollapsesTheCurrentConversation() async throws {
        let expansion = Preferences.sidebarExpansion()
        let groups = Preferences.collapsedSidebarGroups()
        defer {
            Preferences.setSidebarExpansion(expansion)
            Preferences.setCollapsedSidebarGroups(groups)
        }
        let harness = try SidebarHarness()
        defer { harness.close() }
        let project = try TestStore.project(in: harness.store, named: "japan")
        harness.store.renameProject(project.id, to: "japan")
        let session = harness.store.newSession(in: project.id)
        let title = "fetch prices for today for taycan. then commit the changes"
        harness.store.renameSession(session.id, to: title)
        for index in 1...8 {
            let other = harness.store.newSession(in: project.id)
            harness.store.renameSession(other.id, to: "Other conversation \(index)")
        }
        harness.store.selection = .session(session.id)
        Preferences.setSidebarExpansion([project.id: false])
        Preferences.setCollapsedSidebarGroups([.projects])
        harness.mount()
        #expect(await layoutSettles(harness.hosting?.view) { Preferences.sidebarExpansion()[project.id] == true })

        #expect(!Preferences.collapsedSidebarGroups().contains(.projects))
        try harness.snapshot("expanded-light")

        try harness.click(x: 25, yFromTop: 179)
        #expect(await layoutSettles(harness.hosting?.view) { Preferences.sidebarExpansion()[project.id] == false })
        #expect(harness.store.selection == .session(session.id))
        try harness.snapshot("collapsed-light")

        try harness.click(x: 25, yFromTop: 179)
        #expect(await layoutSettles(harness.hosting?.view) { Preferences.sidebarExpansion()[project.id] == true })
        #expect(harness.store.selection == .session(session.id))
        try harness.click(x: 25, yFromTop: 179)
        #expect(await layoutSettles(harness.hosting?.view) { Preferences.sidebarExpansion()[project.id] == false })

        harness.store.append(ChatMessage(role: .assistant, text: "Streaming continues"), to: session.id)
        await waitForLayout(harness.hosting?.view)
        #expect(Preferences.sidebarExpansion()[project.id] == false)

        harness.store.selectSession(session.id)
        #expect(await layoutSettles(harness.hosting?.view) { Preferences.sidebarExpansion()[project.id] == true })
        harness.window?.appearance = NSAppearance(named: .darkAqua)
        await waitForLayout(harness.hosting?.view)
        try harness.snapshot("expanded-dark")

        try harness.click(x: 100, yFromTop: 194)
        #expect(await layoutSettles(harness.hosting?.view) { harness.store.selectedProjectID == project.id })
        #expect(harness.store.selection == nil)
        #expect(Preferences.sidebarExpansion()[project.id] == true)
        // A click on the row is already where the eye is, so nothing is pointed out.
        #expect(harness.store.navigation.sidebarHighlight == nil)
    }

    @Test func aWorkspaceOpenedFromElsewhereIsScrolledToAndPointedOut() async throws {
        let expansion = Preferences.sidebarExpansion()
        let groups = Preferences.collapsedSidebarGroups()
        defer {
            Preferences.setSidebarExpansion(expansion)
            Preferences.setCollapsedSidebarGroups(groups)
        }
        let harness = try SidebarHarness()
        defer { harness.close() }
        var projects: [Project] = []
        for index in 1...18 {
            projects.append(try TestStore.project(in: harness.store, named: "a-project-\(index)"))
        }
        let workspace = try #require(harness.store.addWorkspace(name: "z-workspace",
            projectIDs: [projects[0].id, projects[1].id], leadProjectID: projects[0].id))
        harness.settings.projectGrouping = .flat
        harness.store.selectHome()
        harness.mount()
        await waitForLayout(harness.hosting?.view)
        #expect(try #require(harness.scrollView).documentVisibleRect.minY == 0)

        // What the command palette does: the row is chosen from a screen of its own, so
        // the rail has to travel to it.
        harness.store.selectWorkspace(workspace.id)
        #expect(harness.store.navigation.sidebarHighlight == workspace.id)
        if ProcessInfo.processInfo.environment["SIDEBAR_SNAPSHOT_DIRECTORY"] != nil {
            // Capture the row during the blink.
            try await Task.sleep(for: .milliseconds(120))
            harness.hosting?.view.layoutSubtreeIfNeeded()
            try harness.snapshot("workspace-pointed-out")
        }

        await waitForLayout(harness.hosting?.view)
        let scroll = try #require(harness.scrollView)
        let document = try #require(scroll.documentView)
        // The workspace sorts last, so the rail has to travel to the bottom of the list.
        #expect(scroll.documentVisibleRect.maxY >= document.bounds.maxY - 14)
        #expect(await waitUntil { harness.store.navigation.sidebarHighlight == nil })
    }

    @Test func startingASessionLeavesTheRailWhereTheUserPutIt() async throws {
        let expansion = Preferences.sidebarExpansion()
        defer { Preferences.setSidebarExpansion(expansion) }
        let harness = try SidebarHarness()
        defer { harness.close() }
        var projects: [Project] = []
        for index in 1...18 {
            projects.append(try TestStore.project(in: harness.store, named: "a-project-\(index)"))
        }
        harness.settings.projectGrouping = .flat
        harness.store.selectHome()
        harness.mount()
        await waitForLayout(harness.hosting?.view)

        let project = projects[12]
        harness.store.selectProject(project.id)
        #expect(await layoutSettles(harness.hosting?.view) { (harness.scrollView?.documentVisibleRect.minY ?? 0) > 0 })
        let scroll = try #require(harness.scrollView)
        let landed = scroll.documentVisibleRect.minY
        #expect(landed > 0)

        // The new card is drawn right under the row that was just clicked, so the rail
        // has no reason to travel anywhere for it.
        let session = try harness.store.insertSession(in: project.id).get()
        await waitForLayout(harness.hosting?.view)
        #expect(harness.store.selection == .session(session.id))
        #expect(scroll.documentVisibleRect.minY == landed)
    }

    // Cards are built only as they near the screen, so one far down an unfolded list
    // does not exist yet when it is opened from elsewhere. The rail still has to travel
    // to it, past the row it hangs under.
    @Test func aCardFarDownAnUnfoldedListIsScrolledToWhenOpenedFromElsewhere() async throws {
        let expansion = Preferences.sidebarExpansion()
        defer { Preferences.setSidebarExpansion(expansion) }
        let harness = try SidebarHarness()
        defer { harness.close() }
        let project = try TestStore.project(in: harness.store, named: "big")
        for _ in 1...40 { _ = harness.store.newSession(in: project.id) }
        Preferences.setSidebarExpansion([project.id: true])
        harness.store.selectHome()
        harness.mount()
        await waitForLayout(harness.hosting?.view)

        // See-more is the last row of the list, so it sits just above the list's own
        // bottom padding.
        let scroll = try #require(harness.scrollView)
        let document = try #require(scroll.documentView)
        let listBottom = document.convert(NSPoint(x: document.bounds.midX,
                                                  y: document.isFlipped ? document.bounds.maxY : 0),
                                          to: nil)
        try harness.click(x: listBottom.x, yFromTop: 820 - listBottom.y - 24)
        #expect(await layoutSettles(harness.hosting?.view) {
            document.bounds.height > scroll.documentVisibleRect.height * 2
        })
        #expect(scroll.documentVisibleRect.minY == 0)

        // The oldest card is the last one in the list.
        let target = try #require(harness.store.standaloneSessions(for: project.id).last)
        harness.store.selectSession(target.id)
        #expect(await layoutSettles(harness.hosting?.view) {
            scroll.documentVisibleRect.maxY >= document.bounds.maxY - 14
        })
        #expect(harness.store.selection == .session(target.id))
        #expect(harness.store.navigation.sessionToReveal == nil)
    }

    @Test func aSwarmSharesItsOwnersCardOnlyInTheSameUnfilteredList() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (host, swarm) = try await fixture.hosted()
        let coordinator = try #require(fixture.store.session(swarm.id))
        let worker = try await fixture.add("parser", to: swarm.id)
        let other = fixture.store.newSession(in: host.projectID)

        let grouped = AppSidebar.sessionCards([worker, coordinator, other, host], selectedID: worker.id,
                                             swarms: fixture.swarms, filtering: false)
        #expect(grouped.cards.map(\.id) == [other.id, host.id])
        #expect(grouped.selectedCardID == host.id)

        let filtered = AppSidebar.sessionCards([worker, host], selectedID: worker.id,
                                              swarms: fixture.swarms, filtering: true)
        #expect(filtered.cards.map(\.id) == [worker.id, host.id])
        #expect(filtered.selectedCardID == worker.id)

        let separate = AppSidebar.sessionCards([worker, other], selectedID: worker.id,
                                              swarms: fixture.swarms, filtering: false)
        #expect(separate.cards.map(\.id) == [worker.id, other.id])
        #expect(separate.selectedCardID == worker.id)
    }

    // A swarm a session leads itself, saved by an older version, has no crew under its
    // card, so everyone in it keeps a card of their own.
    @Test func everyoneInASwarmASessionLeadsItselfKeepsACard() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, lead) = try fixture.coordinator()
        let worker = try await fixture.add("parser", to: lead.id)
        let grouped = AppSidebar.sessionCards([worker, lead], selectedID: worker.id,
                                             swarms: fixture.swarms, filtering: false)
        #expect(grouped.cards.map(\.id) == [worker.id, lead.id])
        #expect(grouped.selectedCardID == worker.id)
    }

    @Test func theHeadingCountsLiveSwarmsAndThoseWaitingOnThePerson() async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (first, swarm) = try await fixture.hosted()
        let worker = try await fixture.add("parser", to: swarm.id)
        let project = try #require(fixture.store.project(first.projectID))
        let (second, other) = try await fixture.hosted(task: "Second run", in: project)
        let plain = fixture.store.newSession(in: first.projectID)
        // A swarm a session leads itself is not counted, since it has no card line to flag.
        let (_, lead) = try fixture.coordinator()
        let sessions = [first, worker, second, plain, lead]

        #expect(AppSidebar.swarmTally(sessions, swarms: fixture.swarms) { _ in false }
                == SidebarSwarmTally(live: 2, asking: 0))
        // A member asking flags its swarm, even when the member has no card of its own.
        #expect(AppSidebar.swarmTally(sessions, swarms: fixture.swarms) { $0 == worker.id }
                == SidebarSwarmTally(live: 2, asking: 1))
        #expect(AppSidebar.swarmTally(sessions, swarms: fixture.swarms) { $0 == other.id || $0 == worker.id }
                == SidebarSwarmTally(live: 2, asking: 2))
        // A session outside every swarm asking is not a swarm waiting.
        #expect(AppSidebar.swarmTally(sessions, swarms: fixture.swarms) { $0 == plain.id || $0 == lead.id }.asking == 0)
        // Only the swarms owned from this list are counted.
        #expect(AppSidebar.swarmTally([plain], swarms: fixture.swarms) { _ in true } == .none)
        #expect(AppSidebar.swarmTally(sessions, swarms: nil) { _ in true } == .none)
    }

    @Test(arguments: [false, true])
    func groupedWorkerRevealsItsCoordinatorBelowTheSessionLimit(reduceMotion: Bool) async throws {
        let expansion = Preferences.sidebarExpansion()
        let groups = Preferences.collapsedSidebarGroups()
        defer {
            Preferences.setSidebarExpansion(expansion)
            Preferences.setCollapsedSidebarGroups(groups)
        }
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let harness = try SidebarHarness(swarm: fixture)
        defer { harness.close() }
        let (host, swarm) = try await fixture.hosted()
        let worker = try await fixture.add("parser", to: swarm.id)
        for _ in 0..<harness.settings.sidebarSessionLimit.rawValue {
            _ = harness.store.newSession(in: host.projectID)
        }
        harness.store.renameProject(host.projectID, to: "z-swarm")
        for index in 1...18 {
            _ = try TestStore.project(in: harness.store, named: "a-project-\(index)")
        }
        harness.settings.projectGrouping = .flat
        harness.store.selectHome()
        harness.mount(reduceMotion: reduceMotion)
        await waitForLayout(harness.hosting?.view)
        let scroll = try #require(harness.scrollView)
        #expect(scroll.documentVisibleRect.minY == 0)

        harness.store.selectSession(worker.id)
        #expect(await layoutSettles(harness.hosting?.view) { scroll.documentVisibleRect.minY > 0 })
        #expect(harness.store.selection == .session(worker.id))
        #expect(harness.store.navigation.sessionOpenRequest?.sessionID == worker.id)
        #expect(harness.store.navigation.sessionToReveal == nil)
        try harness.snapshot(reduceMotion ? "grouped-worker-reduced" : "grouped-worker")
    }

    @Test func externalWorkspaceNavigationRevealsItsParentAndRecoversFromAFilter() async throws {
        let expansion = Preferences.sidebarExpansion()
        let groups = Preferences.collapsedSidebarGroups()
        defer {
            Preferences.setSidebarExpansion(expansion)
            Preferences.setCollapsedSidebarGroups(groups)
        }
        let harness = try SidebarHarness()
        defer { harness.close() }
        var projects: [Project] = []
        for index in 1...18 {
            projects.append(try TestStore.project(in: harness.store, named: "a-project-\(index)"))
        }
        let workspace = try #require(harness.store.addWorkspace(name: "z-workspace",
            projectIDs: [projects[0].id, projects[1].id], leadProjectID: projects[0].id))
        let session = try #require(harness.store.newSession(in: workspace.id, projects: [
            SessionProject(projectID: projects[0].id, worktreePath: nil, worktreeBranch: nil),
            SessionProject(projectID: projects[1].id, worktreePath: nil, worktreeBranch: nil)
        ]))
        harness.store.renameSession(session.id, to: "Review frontend and platform changes")
        harness.settings.projectGrouping = .flat
        harness.store.selectHome()
        Preferences.setSidebarExpansion([workspace.id: false])
        harness.mount()
        await waitForLayout(harness.hosting?.view)

        harness.store.selectSession(session.id)
        #expect(await layoutSettles(harness.hosting?.view) { (harness.scrollView?.documentVisibleRect.minY ?? 0) > 0 })
        #expect(Preferences.sidebarExpansion()[workspace.id] == true)
        let scroll = try #require(harness.scrollView)
        #expect(scroll.documentVisibleRect.minY > 0)
        let document = try #require(scroll.documentView)
        // The card is the last row; only the rail's bottom padding can remain below it.
        #expect(scroll.documentVisibleRect.maxY >= document.bounds.maxY - 14)
        try harness.snapshot("workspace-revealed")

        harness.settings.projectSort = .lastUsed
        harness.settings.projectGrouping = .kind
        await waitForLayout(harness.hosting?.view)
        #expect(harness.store.sidebarDestination == SidebarDestination(containerID: workspace.id,
                                                                        sessionID: session.id))
        try harness.openFilter()
        #expect(await layoutSettles(harness.hosting?.view) { harness.window?.firstResponder is NSTextView })
        let editor = try #require(harness.window?.firstResponder as? NSTextView)
        editor.insertText("no-such-project", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(await layoutSettles(harness.hosting?.view) { harness.scrollView == nil })
        try harness.snapshot("filtered-out")

        try harness.click(x: 100, yFromTop: 172)
        #expect(await layoutSettles(harness.hosting?.view) { harness.scrollView != nil })
        #expect(harness.store.selection == .session(session.id))
        #expect(Preferences.sidebarExpansion()[workspace.id] == true)
    }

    // Holding a card down opens the selection. From then on a click ticks a row rather
    // than opening it, and Done puts the rail back the way it was.
    @Test(arguments: [false, true])
    func holdingACardPicksRowsInsteadOfOpeningThem(reduceMotion: Bool) async throws {
        let expansion = Preferences.sidebarExpansion()
        defer { Preferences.setSidebarExpansion(expansion) }
        let harness = try SidebarHarness()
        defer { harness.close() }
        let project = try TestStore.project(in: harness.store, named: "japan")
        harness.store.renameProject(project.id, to: "japan")
        let first = harness.store.newSession(in: project.id)
        harness.store.renameSession(first.id, to: "First conversation")
        let second = harness.store.newSession(in: project.id)
        harness.store.renameSession(second.id, to: "Second conversation")
        harness.store.selectProject(project.id)
        Preferences.setSidebarExpansion([project.id: true])
        harness.mount(reduceMotion: reduceMotion)
        await waitForLayout(harness.hosting?.view)
        try harness.snapshot("hold-before")

        try await harness.hold(x: 200, yFromTop: 240)
        #expect(await layoutSettles(harness.hosting?.view) { harness.picks.ids == [second.id] })
        try harness.snapshot("hold-after")
        #expect(harness.picks.ids == [second.id])
        #expect(harness.store.selection == nil)

        try harness.click(x: 200, yFromTop: 300)
        #expect(await layoutSettles(harness.hosting?.view) { harness.picks.ids == [first.id, second.id] })
        try harness.snapshot("hold-second")
        #expect(harness.picks.ids == [first.id, second.id])
        #expect(harness.store.selection == nil)

        try harness.click(x: 280, yFromTop: 128)
        #expect(await layoutSettles(harness.hosting?.view) { harness.picks.ids.isEmpty })
        try harness.click(x: 200, yFromTop: 300)
        await waitForLayout(harness.hosting?.view)
        #expect(harness.store.selection == .session(first.id))
    }
}

@MainActor
private final class SidebarHarness {
    private let testPreferences = TestPreferences()
    let scratch: ScratchDirectory
    let store: ProjectStore
    let swarms: SwarmStore?
    lazy var runner = SessionRunner(store: store, preferences: testPreferences.store, paths: [:])
    let settings: AppSettings
    let preferences: UserDefaults
    let mouse = TestMouse()
    let picks = SidebarMultiSelection()
    var window: NSWindow?
    var hosting: NSHostingController<AnyView>?

    init(swarm: SwarmFixture? = nil) throws {
        _ = NSApplication.shared
        (store, scratch) = swarm.map { ($0.store, $0.scratch) } ?? TestStore.make()
        swarms = swarm?.swarms
        preferences = scratchDefaults()
        settings = AppSettings(agentAvatarURL: scratch.path("avatar.png"), preferences: preferences)
        settings.sidebarSessionLimit = .fixed(2)
        settings.projectGrouping = .kind
        settings.projectSort = .name
    }

    func mount(reduceMotion: Bool = true, overviewWindow: Bool = false) {
        let stats = GitStatsCache()
        let sidebar = AppSidebar(
            skills: SkillsManager(cacheURL: scratch.path("skills.json"), preferences: preferences),
            tools: ToolsActions(configureServers: {}, openSkills: {}, openDocker: {},
                                openDispatch: {}, openShortcuts: {}, openBoards: {},
                                openSettings: {}),
            onReviewOldSessions: {}, paneOwnsFindShortcut: false, picks: picks)
        let content: AnyView
        if overviewWindow {
            settings.skillsRefreshInterval = .never
            for agent in AgentKind.allCases { settings.setChecksForUpdates(false, for: agent) }
            content = AnyView(RootView()
                .environment(stats)
                .environment(DispatchStore(storeURL: scratch.path("dispatch.json")))
                .environment(TerminalStore())
                .environment(QuitGuard())
                .environment(AccountUsageMonitor(sources: []))
                .environment(ScheduledTaskService(store: store, runner: runner, agentAvatarName: { nil }))
                .environment(\.accessibilityEnabled, true))
        } else {
            content = AnyView(sidebar)
        }
        let view = content
            .environment(store)
            .environment(swarms)
            .environment(runner)
            .environment(settings)
            .environment(\.pressAndHoldMouseInput, mouse.input)
            .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
            .environment(AppUpdateChecker(installedVersion: nil, preferences: preferences))
            .environment(WorkingTreeWatch(inspect: { _ in 0 }))
            .environment(OrphanedWorktreeMonitor())
            .environment(CleanupCoordinator(store: store, runner: runner, settings: settings,
                                            orphanedWorktrees: OrphanedWorktreeMonitor()))
            .environment(PullRequestReviewStore())
            .environment(MobileAccessController(store: store, runner: runner, gitStats: stats))
            .environment(GlobalCommandPaletteController())
            .environment(ConfigStore(configURL: scratch.path("config.json")))
            .environment(DockerService())
            .environment(DispatchAuthStore(storeURL: scratch.path("dispatch-auth.json"),
                                           keychain: KeychainClient(read: { [:] }, write: { _ in })))
            // Explicit scroll animations bypass the view transaction and need AppKit's animation clock.
            .environment(\._accessibilityReduceMotion, reduceMotion)
            .transaction { $0.disablesAnimations = reduceMotion }
            .appOverlays()
        let hosting = NSHostingController(rootView: AnyView(view))
        hosting.sizingOptions = []
        let size = NSSize(width: overviewWindow ? 1000 : 318, height: 820)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = hosting
        window.setContentSize(size)
        hosting.view.frame = NSRect(origin: .zero, size: size)
        window.center()
        window.orderFront(nil)
        self.hosting = hosting
        self.window = window
    }

    func close() {
        window?.close()
        window?.contentViewController = nil
        hosting = nil
        window = nil
        runner.stopAll()
    }

    func click(x: CGFloat, yFromTop: CGFloat) throws {
        let window = try #require(window)
        let point = NSPoint(x: x, y: 820 - yFromTop)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            try mouse.send(type, at: point, in: window)
        }
    }

    func hold(x: CGFloat, yFromTop: CGFloat) async throws {
        let window = try #require(window)
        let point = NSPoint(x: x, y: 820 - yFromTop)
        try mouse.send(.leftMouseDown, at: point, in: window)
        try? await Task.sleep(for: .seconds(PressAndHold.duration + 0.3))
        try mouse.send(.leftMouseUp, at: point, in: window)
    }

    func openFilter() throws {
        let window = try #require(window)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: false,
            keyCode: 3))
        #expect(window.performKeyEquivalent(with: event))
    }

    var scrollView: NSScrollView? {
        func find(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        return hosting.flatMap { find(in: $0.view) }
    }

    func snapshot(_ name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["SIDEBAR_SNAPSHOT_DIRECTORY"],
              let view = hosting?.view else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
