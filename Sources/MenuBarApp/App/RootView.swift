import AppKit
import SwiftUI
import StationCore

// The whole window: one sidebar listing projects and their sessions. The detail pane
// belongs to the session being worked on; MCP servers are configured in a sheet on
// top of it, since that is a setup job rather than a place to sit.
struct RootView: View {
    @Environment(ConfigStore.self) private var configs
    @Environment(ProjectStore.self) private var store
    @Environment(DispatchStore.self) private var dispatch
    @Environment(DispatchAuthStore.self) private var dispatchAuth
    @Environment(AppSettings.self) private var settings
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(SessionRunner.self) private var runner
    @Environment(MobileAccessController.self) private var mobileAccess
    @Environment(EngineServer.self) private var engineServer: EngineServer?
    @Environment(RemoteEngineLink.self) private var remoteMac: RemoteEngineLink?
    @Environment(CleanupCoordinator.self) private var cleanup
    @Environment(PullRequestReviewStore.self) private var pullRequestReviews
    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(AccountUsageMonitor.self) private var accountUsage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var skills = SkillsManager()
    @State private var narrowWindow = false
    @State private var sidebarHiddenOverride: Bool?
    @State private var commandPalette = GlobalCommandPaletteController()
    // Only ever one at a time, and a second one asked for while the first is up would
    // replace it rather than stack, so which one is showing is a single choice.
    @State private var sheet: Sheet?
    @State private var settingsTarget: SettingsSearchTarget?
    @State private var settingsAgent: AgentKind?
    @State private var settingsOpensOnUpdates = false
    @State private var dismissedAttention: Attention?
    // Raised by the file being read in the detail pane while it holds Command-F.
    @State private var paneOwnsFindShortcut = false
    @State private var note = TransientNote()
    // Carries a tool's painting from its card in the library to the banner of its page.
    @State private var sceneTakeoff = ToolSceneTakeoff()

    var body: some View {
        window
            .background(keyboardShortcuts)
            .environment(skills)
            .environment(commandPalette)
            .environment(\.textScale, settings.textSize.scale)
            .appOverlays()
            // A sheet is a window of its own, so the layer under it cannot draw over it; each
            // sheet gets one of its own to ask its own questions in.
            .sheet(item: $sheet) { sheet in
                sheetContent(sheet).background(QuitConfirmation()).appOverlays()
            }
            .onChange(of: sheet) { _, now in
                if now != .settings { settingsTarget = nil; settingsAgent = nil; settingsOpensOnUpdates = false }
            }
            // Outermost, so the sheets see the person's keys as well.
            .environment(\.keyBindings, settings.keyBindings)
    }

    private var cursorEffectSessionID: UUID? {
        if case .session(let id) = store.selection { id } else { nil }
    }

    private var overviewOpen: Bool {
        switch store.selection {
        case .workspace: true
        case nil: store.selectedProject.map { $0.kind != .adHoc } ?? false
        default: false
        }
    }

    private var sidebarHidden: Bool { overviewOpen && (sidebarHiddenOverride ?? narrowWindow) }
    private var drawerOpen: Bool { overviewOpen && narrowWindow && !sidebarHidden }

    private func closeDrawer() {
        sidebarHiddenOverride = nil
    }

    private var sidebar: some View {
        HStack(spacing: 0) {
            AppSidebar(skills: skills,
                       tools: tools,
                       onReviewOldSessions: { sheet = .oldSessions },
                       onReviewCleanup: { line in
                           sheet = switch line {
                           case .goes: .cleanupGoing
                           case .deadline: .cleanupDeadline
                           case .waits: .cleanupWaiting
                           }
                       },
                       paneOwnsFindShortcut: paneOwnsFindShortcut,
                       hideSidebar: overviewOpen ? { sidebarHiddenOverride = true } : nil,
                       showSidebar: sidebarHidden ? { sidebarHiddenOverride = false } : nil,
                       isDrawer: drawerOpen)
            Divider().overlay(Theme.hairline)
        }
        .fixedSize(horizontal: true, vertical: false)
        .offset(x: sidebarHidden && !reduceMotion ? -SessionOverviewMetrics.sidebarWidth : 0)
        .opacity(sidebarHidden ? 0 : 1)
        .allowsHitTesting(!sidebarHidden)
        .accessibilityHidden(sidebarHidden)
        .frame(width: sidebarHidden || drawerOpen ? 0 : nil, alignment: .leading)
        .zIndex(1)
    }

    private var revealSidebar: (() -> Void)? {
        guard sidebarHidden || drawerOpen else { return nil }
        return { sidebarHiddenOverride = false }
    }

    private var layout: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                sidebar
                detail
                    .overlay {
                        if drawerOpen {
                            Theme.scrim
                                .onTapGesture(perform: closeDrawer)
                                .transition(.fadeIn)
                                .background {
                                    Button("", action: closeDrawer)
                                        .buttonStyle(.plain)
                                        .keyboardShortcut(.cancelAction)
                                        .accessibilityHidden(true)
                                }
                        }
                    }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width <= SessionOverviewMetrics.drawerThreshold } action: {
                narrowWindow = $0
                sidebarHiddenOverride = nil
            }
            .onChange(of: store.selection) { sidebarHiddenOverride = nil }
            .onChange(of: store.selectedProjectID) { sidebarHiddenOverride = nil }
            .motion(sidebarHidden ? Motion.leave : Motion.control, value: sidebarHiddenOverride)
            .overlay {
                let id = cursorEffectSessionID
                if id != nil || settings.cursorEffects.schedule == .always {
                    CursorEffectOverlay(settings: settings.cursorEffects,
                                        activity: CursorEffectActivity(session: id.map(runner.state),
                                                                       needsInput: id.flatMap(runner.question) != nil,
                                                                       schedule: settings.cursorEffects.schedule),
                                        turnStarted: id.flatMap(runner.turnStarted),
                                        enabled: sheet == nil && !commandPalette.isPresented)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .id(id)
                }
            }
            .onPreferenceChange(PaneFindShortcutKey.self) { paneOwnsFindShortcut = $0 }
            ScheduledTaskConfirmation()
            SnoozeReminder()
            AppUpdateRestartPrompt()
            TitleFailureNotice()
            QuitConfirmation(isFront: sheet == nil)
            VStack(spacing: Space.md) {
                if let attention, attention != dismissedAttention {
                    AttentionBanner(title: attention.title,
                                    message: attention.message,
                                    onDismiss: { withAnimation(Motion.leave) { dismissedAttention = attention } })
                        .transition(.asymmetric(insertion: .fadeIn, removal: .fold))
                }
                if let release = appUpdates.bannerRelease {
                    AppUpdateBanner(release: release,
                                    state: appUpdates.installState,
                                    canInstallInPlace: appUpdates.canInstallInPlace,
                                    onInstall: appUpdates.installUpdate,
                                    onRestart: appUpdates.relaunch,
                                    onViewRelease: { withAnimation(Motion.leave) { appUpdates.openReleasePage() } },
                                    onReadNotes: appUpdates.openReleaseNotes,
                                    onDismiss: {
                                        withAnimation(reduceMotion ? nil : Motion.leave) {
                                            appUpdates.dismissBanner()
                                        }
                                    })
                        .transition(.asymmetric(insertion: .fadeIn,
                                                removal: reduceMotion ? .opacity : .fold))
                }
                if let text = note.text {
                    HeaderNote(icon: note.icon, text: text)
                        .transition(.asymmetric(
                            insertion: (reduceMotion ? AnyTransition.opacity : .opacity.combined(with: .offset(y: -6)))
                                .animation(Motion.reveal),
                            removal: .opacity.animation(Motion.leave)))
                }
            }
            .padding(.top, Space.lg)
            .motion(Motion.reveal, value: appUpdates.manualCheckAnnouncements)
            // The backdrop and the palette come and go as separate layers, the same way a
            // dialog does, so the dimming fades while only the palette rises into place.
            ZStack {
                if commandPalette.isPresented {
                    Color.black.opacity(0.17)
                        .contentShape(Rectangle())
                        .onTapGesture { commandPalette.dismiss() }
                        .ignoresSafeArea()
                        .transition(.dialogBackdrop(reduceMotion: reduceMotion))
                }
                if commandPalette.isPresented {
                    commandPaletteCard
                        .transition(.dialogCard(reduceMotion: reduceMotion))
                }
            }
            // The palette stays in the view tree until its fade has finished, and while
            // it is there the backdrop still takes the click that lands on it without
            // acting on it. A closed palette is made to take no clicks at all rather than
            // relying on it being gone.
            .allowsHitTesting(commandPalette.isPresented)
            .zIndex(10)
        }
        .background(Theme.background)
    }

    // The window and the work that runs for as long as it is up. Kept apart from `body`
    // because one chain of this many modifiers takes the type checker past its own
    // time limit on a slow machine.
    private var window: some View {
        layout
            .onChange(of: appUpdates.releasePageOpenings) { _, _ in
                showNote("Opened the release page in your browser")
            }
            .onChange(of: attention) { oldValue, newValue in
                if oldValue != newValue { dismissedAttention = nil }
            }
            .task {
                await engineServer?.setEnabled(settings.engineServerEnabled)
            }
            .onChange(of: settings.engineServerEnabled) { _, enabled in
                Task { await engineServer?.setEnabled(enabled) }
            }
            .onChange(of: settings.remoteMacEnabled) { _, enabled in
                guard !enabled else { return }
                remoteMac?.disconnect()
                if store.selection == .remote { store.selectHome() }
            }
            .onAppear {
                mobileAccess.setEnabled(settings.mobileAccessEnabled)
                mobileAccess.pairingLifetime = settings.mobilePairingLifetime
                let hasExistingWork = !store.projects.isEmpty
                    || !store.workspaces.isEmpty
                    || !store.sessions.isEmpty
                if settings.shouldShowOnboarding(hasExistingWork: hasExistingWork) {
                    sheet = .onboarding
                }
            }
            .onChange(of: settings.mobileAccessEnabled) { _, enabled in
                mobileAccess.setEnabled(enabled)
            }
            .onChange(of: settings.mobilePairingLifetime) { _, lifetime in
                mobileAccess.pairingLifetime = lifetime
            }
            // Opening a session answers whatever was posted about it while the app was in
            // the background.
            .onChange(of: store.selection) { _, selection in
                if case .session(let sessionID) = selection {
                    AppNotifier.shared.clear(sessionID: sessionID)
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.willResignActiveNotification)) { _ in
                store.applicationWillResignActive()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didBecomeActiveNotification)) { _ in
                store.applicationDidBecomeActive()
                // Claude Code updates itself, so an advisor greyed out for an old version
                // may have become usable while the app was in the background. Only a
                // greyed-out one is asked, as asking starts the CLI.
                // Claude Code's own advisor setting may have been changed outside it too.
                Task {
                    await runner.catalog.readAdvisorVersions(onlyGreyedOut: true)
                    await runner.catalog.readClaudeAdvisors()
                }
            }
            .task { await appUpdates.keepChecking() }
            .task {
                await runner.catalog.agentInfo.keepCheckingForUpdates { settings.checksForUpdates(for: $0) }
            }
            // Only Claude's own report counts: another agent's would merge Claude's older
            // windows back over a newer read of the account.
            .onChange(of: runner.rateLimitsUpdatedAt[.claudeCode]) { _, _ in
                if let limit = runner.latestRateLimit[.claudeCode] {
                    accountUsage.absorb(limit, for: .claudeCode)
                }
            }
            .task(id: skillsRefreshRule) { await refreshSkillsAutomatically() }
            .task { await pullRequestReviews.keepReading(store: store) }
    }

    // Keys the window answers wherever the focus is. They are drawn as buttons because a
    // key equivalent belongs to one, and kept invisible because the window says what it
    // does elsewhere.
    private var keyboardShortcuts: some View {
        ZStack {
            // Settings answers the shortcut every Mac app answers. The standard Settings
            // scene is deliberately empty, so the shortcut is caught here and opens the
            // same sheet the sidebar's menu does.
            Button("", action: { sheet = .settings })
                .keyboardShortcut(",", modifiers: .command)
            Button("") {
                guard sheet == nil else { return }
                commandPalette.open()
            }
            .appShortcut(.commandPalette)
            // Back and Forward start on Cmd+[ and Cmd+], as on the rest of the Mac, and retrace
            // the projects, workspaces and sessions already looked at. They are disabled
            // when the trail has no more to give, which leaves the key to anything that has
            // a better use for it.
            Button("") { store.goBack() }
                .appShortcut(.goBack)
                .disabled(!canNavigateHistory || !store.canGoBack)
            Button("") { store.goForward() }
                .appShortcut(.goForward)
                .disabled(!canNavigateHistory || !store.canGoForward)
            // Growing the text is Cmd+ in the View menu, which AppKit only matches on a
            // shifted key. The unshifted key most people actually press is the same command,
            // so it is answered here rather than as a second line in the menu saying the same
            // thing. The menu gets first refusal on a key equivalent, so Cmd+ still runs the
            // menu item and only Cmd= reaches this.
            Button("", action: { settings.textSize = settings.textSize.bigger })
                .keyboardShortcut("=", modifiers: .command)
        }
        .buttonStyle(.plain)
        .opacity(0)
    }

    // Moving the window behind a sheet or the palette would leave the person looking at
    // something that no longer belongs to what is underneath it.
    private var canNavigateHistory: Bool { sheet == nil && !commandPalette.isPresented }

    private var commandPaletteCard: some View {
        GeometryReader { geometry in
            GlobalCommandPalette(openSettings: {
                commandPalette.close()
                sheet = .settings
            })
            .frame(width: min(720, geometry.size.width - 64),
                   height: min(620, geometry.size.height - 64))
            .padding(.top, Space.xxxl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .ignoresSafeArea()
    }

    // What opens over the window. The tools are pages of their own in the detail pane;
    // settings and the cleanup reviews are setup jobs rather than places to sit.
    enum Sheet: Identifiable {
        case settings
        case oldSessions, cleanupGoing, cleanupDeadline, cleanupWaiting, onboarding

        var id: Self { self }
    }

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .settings: SettingsView(skills: skills, initialTarget: settingsTarget,
                                     initialAgent: settingsAgent,
                                     opensOnUpdates: settingsOpensOnUpdates)
        case .oldSessions:
            OldSessionsView(sessions: OldSessions.reviewable(rule: settings.cleanupRule,
                                                             store: store, runner: runner))
        // Each list links to the other, so splitting them hides nothing. Swapping the
        // item lets the old sheet go before the new one arrives.
        case .cleanupGoing:
            CleanupCountdownView(status: cleanup.status) { self.sheet = .cleanupWaiting }
        case .cleanupDeadline:
            CleanupReviewView(status: cleanup.status, line: .deadline) { self.sheet = .cleanupGoing }
        case .cleanupWaiting:
            CleanupReviewView(status: cleanup.status) { self.sheet = .cleanupGoing }
        case .onboarding:
            FirstRunWizard(initialAgent: runner.catalog.agent) {
                settings.completeOnboarding()
                self.sheet = nil
            }
            .environment(\.textScale, settings.textSize.scale)
        }
    }

    private var tools: ToolsActions {
        ToolsActions(configureServers: { store.selectTool(.mcp) },
                     openSkills: { store.selectTool(.skills) },
                     openDocker: { store.selectTool(.docker) },
                     openDispatch: { store.selectTool(.dispatch) },
                     openShortcuts: { store.selectTool(.shortcuts) },
                     openBoards: { store.selectTool(.boards) },
                     openSettings: {
                         settingsOpensOnUpdates = true
                         sheet = .settings
                     })
    }

    private var persistenceError: String? {
        [configs.loadError, configs.saveError,
         store.loadError, store.transcriptLoadErrors.values.first, store.saveError,
         runner.reviews.loadError, runner.reviews.saveError,
         runner.reviews.viewed.loadError, runner.reviews.viewed.saveError,
         dispatch.loadError, dispatch.saveError,
         dispatchAuth.loadError, dispatchAuth.saveError,
         shortcuts.loadError, shortcuts.saveError,
         swarms?.loadError, swarms?.saveError]
            .compactMap { $0 }
            .first
    }

    private var attention: Attention? {
        if let persistenceError {
            return Attention(title: "Storage needs attention", message: persistenceError)
        }
        if let sessionCleanupError = cleanup.sessionCleanupError {
            return Attention(title: "Session cleanup needs attention", message: sessionCleanupError)
        }
        if let orphanCleanupError = cleanup.orphanCleanupError {
            return Attention(title: "Worktree cleanup needs attention", message: orphanCleanupError)
        }
        return nil
    }

    private func showNote(_ text: String) {
        note.show(text, icon: "arrow.up.forward.app")
    }

    private struct SkillsRefreshRule: Equatable {
        let interval: SkillsRefreshInterval
        let onboardingComplete: Bool
    }

    private var skillsRefreshRule: SkillsRefreshRule {
        SkillsRefreshRule(interval: settings.skillsRefreshInterval,
                          onboardingComplete: settings.hasCompletedOnboarding)
    }

    private func refreshSkillsAutomatically() async {
        guard settings.hasCompletedOnboarding else { return }
        let interval = settings.skillsRefreshInterval
        await skills.loadForNotifications(every: interval)
        guard interval != .never else { return }

        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(3_600))
            } catch {
                return
            }
            await skills.refreshIfNeeded(every: interval)
        }
    }

    private var detail: some View {
        Group {
            switch store.selection {
            case .home:
                home
            case .remote:
                RemoteMacView()
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case .tools:
                ToolsView(actions: tools, skills: skills)
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case .tool(let page):
                toolPage(page)
                    .id(page)
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case .session(let id):
                let opening = store.sessionOpenRequest?.sessionID == id
                    ? store.sessionOpenRequest?.destination ?? .conversation
                    : .conversation
                SessionView(sessionID: id, opening: opening)
                    .id(SessionOpenRequest(sessionID: id, destination: opening))
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case .workspace(let id):
                WorkspaceDetailView(workspaceID: id, showSidebar: revealSidebar)
                    .disabled(drawerOpen)
                    .accessibilityElement(children: drawerOpen ? .ignore : .contain)
                    .accessibilityHidden(drawerOpen)
                    .id(id)
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case .board(let id):
                BoardPage(boardID: id)
                    .id(id)
                    .transition(.headerPage(reduceMotion: reduceMotion))
            case nil:
                if let project = store.selectedProject {
                    // A task's folder is an implementation detail; what it needs on screen
                    // is its prompt and its runs rather than a repository dashboard.
                    if project.kind == .adHoc {
                        TaskDetailView(projectID: project.id)
                            .id(project.id)
                            .transition(.headerPage(reduceMotion: reduceMotion))
                    } else {
                        ProjectDetailView(projectID: project.id, showSidebar: revealSidebar)
                            .disabled(drawerOpen)
                            .accessibilityElement(children: drawerOpen ? .ignore : .contain)
                            .accessibilityHidden(drawerOpen)
                            .id(project.id)
                            .transition(.headerPage(reduceMotion: reduceMotion))
                    }
                } else {
                    home
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { ToolSceneFlightLayer() }
        .environment(sceneTakeoff)
    }

    @ViewBuilder private func toolPage(_ page: ToolPage) -> some View {
        switch page {
        case .docker: DockerView()
        case .mcp: ConfigManagerView(presentation: .page)
        case .skills: SkillsView(manager: skills, presentation: .page)
        case .dispatch: DispatchView(presentation: .page)
        case .shortcuts: ShortcutsView(presentation: .page)
        case .boards: BoardsView()
        }
    }

    private var home: some View {
        HomeView(openStatsSettings: {
            settingsTarget = .generalStats
            sheet = .settings
        })
            .transition(.headerPage(reduceMotion: reduceMotion))
    }
}

private struct Attention: Equatable {
    let title: String
    let message: String
}

private struct AttentionBanner: View {
    let title: String
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(Typography.body.weight(.semibold))
                .foregroundStyle(Theme.deletion)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(Typography.label)
                Text(message)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.field))
                    .overlay(Circle().stroke(Theme.border))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .appTooltip("Dismiss")
            .accessibilityLabel("Dismiss \(title)")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: 720, alignment: .leading)
        .surface(Theme.card, cornerRadius: Radius.card, border: Theme.deletion.opacity(0.45))
        .elevation(.floating)
    }
}

// Draws nothing. It is here to ask about restarting the moment an update finishes
// installing, wherever in the app the person happens to be and whether or not the banner
// that started it is still on screen.
private struct AppUpdateRestartPrompt: View {
    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: appUpdates.installState) { _, state in
                guard state == .ready, let release = appUpdates.availableRelease else { return }
                dialogs.show(.confirm("Teya Code Station \(release.version) is ready",
                                      message: message,
                                      action: "Restart now",
                                      kind: .primary,
                                      cancel: "Later",
                                      handler: appUpdates.relaunch))
            }
    }

    private var message: String {
        let busy = runner.runningSessions().count
        guard busy > 0 else { return "Restarting the app finishes the update." }
        return "Restarting the app finishes the update and stops "
            + "\(counted(busy, "session")) still running."
    }
}

// Draws nothing. A title the person asked for is generated in the background, so when it
// fails there is nothing on screen to say so unless it is said here.
private struct TitleFailureNotice: View {
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(SessionRunner.self) private var runner

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: runner.titleFailure) { _, failure in
                guard let failure else { return }
                dialogs.show(.notice("Could not generate a session title",
                                     message: "\(failure.reason)\n\nYou can still rename “\(failure.sessionTitle)” by hand."))
            }
    }
}

// One banner for the whole life of an update: the offer, the download, and the restart
// that finishes it. They are the same piece of news at different stages, so a person who
// clicks Update watches the row they clicked rather than losing it and hunting for
// progress somewhere else.
private struct AppUpdateBanner: View {
    let release: AppUpdateRelease
    let state: AppUpdateInstallState
    let canInstallInPlace: Bool
    let onInstall: () -> Void
    let onRestart: () -> Void
    let onViewRelease: () -> Void
    let onReadNotes: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.md) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(Typography.label)
                if case .downloading(let fraction) = state {
                    progress(fraction)
                } else {
                    Text(message)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Theme.field))
                    .overlay(Circle().stroke(Theme.border))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .appTooltip("Dismiss")
            .accessibilityLabel("Dismiss update \(release.version)")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: 720, alignment: .leading)
        .surface(Theme.card, cornerRadius: Radius.card, border: tint.opacity(0.42))
        .elevation(.floating)
    }

    @ViewBuilder
    private var buttons: some View {
        switch state {
        case .idle:
            if canInstallInPlace {
                ActionButton(title: "Update", tone: .green, height: ControlHeight.md, size: Typography.Size.caption,
                             action: onInstall)
                ActionButton(title: "Notes", tone: .outlined, height: ControlHeight.md, size: Typography.Size.caption,
                             action: onReadNotes)
            } else {
                ActionButton(title: "View release", tone: .outlined, height: ControlHeight.md, size: Typography.Size.caption,
                             action: onViewRelease)
            }
        case .downloading:
            EmptyView()
        case .installing:
            LoopSpinner(size: 14)
        case .ready:
            ActionButton(title: "Restart now", tone: .green, height: ControlHeight.md, size: Typography.Size.caption,
                         action: onRestart)
        case .failed:
            ActionButton(title: "Try again", tone: .outlined, height: ControlHeight.md, size: Typography.Size.caption,
                         action: onInstall)
            ActionButton(title: "Download", tone: .outlined, height: ControlHeight.md, size: Typography.Size.caption,
                         action: onViewRelease)
        }
    }

    private func progress(_ fraction: Double) -> some View {
        HStack(spacing: Space.sm) {
            GeometryReader { proxy in
                Capsule().fill(Theme.field)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Theme.accent)
                            .frame(width: proxy.size.width * max(0.02, min(1, fraction)))
                    }
                    .overlay(Capsule().stroke(Theme.border))
            }
            .frame(width: 160, height: 5)
            Text("\(Int(fraction * 100))%")
                .font(Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(height: 13)
    }

    private var icon: String {
        switch state {
        case .ready: "arrow.clockwise.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .idle, .downloading, .installing: "arrow.down.circle.fill"
        }
    }

    private var tint: Color {
        if case .failed = state { return Theme.deletion }
        return Theme.accent
    }

    private var title: String {
        switch state {
        case .idle: "Teya Code Station \(release.version) is available"
        case .downloading: "Downloading Teya Code Station \(release.version)"
        case .installing: "Installing Teya Code Station \(release.version)"
        case .ready: "Teya Code Station \(release.version) is ready"
        case .failed: "The update could not be installed"
        }
    }

    private var message: String {
        switch state {
        case .idle where canInstallInPlace:
            "Download and install it here, then restart when it suits you."
        case .idle:
            "View the release notes and download the signed update from GitHub."
        case .downloading:
            ""
        case .installing:
            "Checking the signature and swapping the app."
        case .ready:
            "Restart to finish. Anything still running will be stopped."
        case .failed(let reason):
            reason
        }
    }
}
