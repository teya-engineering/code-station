import SwiftUI

// The setup and utility screens folded behind one control, so the screens that offer it
// keep belonging to the work rather than to the app. Each card carries its state under
// the name - the count, the environment, whether the model server is up - so folding them
// away costs a click but not the glance.
//
// Two places offer it: the cog closing the sidebar, and Home. They wear different labels
// around the same menu, which is why the entries are built here instead of in either.
struct ToolsMenuActions {
    let configureServers: () -> Void
    let openSkills: () -> Void
    let openDocker: () -> Void
    let openDispatch: () -> Void
    let openShortcuts: () -> Void
    let openSettings: () -> Void
    let openAgentUpdate: (AgentKind) -> Void
}

extension View {
    func toolsMenu(_ actions: ToolsMenuActions,
                   skills: SkillsManager,
                   edge: VerticalEdge = .bottom) -> some View {
        modifier(ToolsMenuModifier(actions: actions, skills: skills, edge: edge))
    }
}

private struct ToolsMenuModifier: ViewModifier {
    let actions: ToolsMenuActions
    let skills: SkillsManager
    let edge: VerticalEdge

    @Environment(ConfigStore.self) private var configs
    @Environment(DockerService.self) private var docker
    @Environment(DispatchAuthStore.self) private var dispatchAuth
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(SessionRunner.self) private var runner

    func body(content: Content) -> some View {
        content.appMenu(edge: edge, refreshOnOpen: { await docker.refresh() }) { entries }
    }

    private var entries: [MenuEntry] {
        var entries: [MenuEntry] = [
            .cards([
                MenuCardItem(label: "MCP servers", icon: "server.rack",
                             detail: "\(configs.servers.count)",
                             handler: actions.configureServers),
                MenuCardItem(label: "Skills", icon: "sparkles",
                             showsUpdate: skills.updateCount > 0,
                             detail: "All agents", handler: actions.openSkills),
                MenuCardItem(label: "Docker", icon: "shippingbox.fill",
                             detail: dockerDetail.text, detailColour: dockerDetail.colour,
                             handler: actions.openDocker),
                MenuCardItem(label: "Dispatch", icon: "paperplane.fill",
                             detail: dispatchAuth.active.name,
                             detailColour: dispatchAuth.active.accent,
                             handler: actions.openDispatch),
                MenuCardItem(label: "Shortcuts", icon: "bolt.fill",
                             detail: shortcutsDetail.text, detailColour: shortcutsDetail.colour,
                             handler: actions.openShortcuts)
            ])
        ]
        let outdatedAgents = runner.catalog.agentInfo.outdated
        if appUpdates.availableRelease != nil || !outdatedAgents.isEmpty {
            entries.append(.separator)
        }
        if let release = appUpdates.availableRelease {
            entries.append(.item("Teya Code Station \(release.version)",
                                 icon: updateIcon,
                                 showsUpdate: true,
                                 subtitle: updateSubtitle,
                                 action: takeUpdate))
        }
        for update in outdatedAgents {
            entries.append(agentUpdateItem(update))
        }
        entries.append(.separator)
        entries.append(.item("Settings", detail: "⌘,", action: actions.openSettings))
        return entries
    }

    // The menu closes on the click, so the download it starts reports on the banner in
    // the window rather than here.
    private func takeUpdate() {
        switch appUpdates.installState {
        case .idle, .failed:
            if appUpdates.canInstallInPlace {
                appUpdates.installUpdate()
            } else {
                appUpdates.openReleasePage()
            }
        case .ready:
            appUpdates.relaunch()
        case .downloading, .installing:
            break
        }
    }

    private var updateIcon: String {
        switch appUpdates.installState {
        case .ready: "arrow.clockwise.circle"
        case .failed: "exclamationmark.triangle"
        case .idle, .downloading, .installing: "arrow.down.circle"
        }
    }

    private var updateSubtitle: String {
        switch appUpdates.installState {
        case .idle where appUpdates.canInstallInPlace: "Install the new version"
        case .idle: "A new version is available"
        case .downloading(let fraction): "Downloading… \(Int(fraction * 100))%"
        case .installing: "Installing…"
        case .ready: "Restart to finish"
        case .failed: "The update failed - try again"
        }
    }

    // Updating runs in Settings, where the card shows its progress and output, so the row
    // only takes the person there.
    private func agentUpdateItem(_ update: AgentUpdate) -> MenuEntry {
        let agent = update.agent
        let label = [agent.title, update.hasUpdate ? update.latestVersion : nil]
            .compactMap { $0 }.joined(separator: " ")
        let subtitle: String = if update.isWorking {
            "Updating…"
        } else if update.isUnsupported {
            "Too old for Code Station - update it"
        } else if let installed = update.installedVersion {
            "Update from \(installed)"
        } else {
            "Update the CLI"
        }
        return .item(label,
                     icon: update.isUnsupported ? "exclamationmark.triangle" : "arrow.down.circle",
                     iconTint: update.isUnsupported ? Theme.warningText : nil,
                     showsUpdate: true,
                     subtitle: subtitle,
                     action: { actions.openAgentUpdate(agent) })
    }

    private var dockerDetail: (text: String, colour: Color?) {
        let containers = docker.containers
        guard containers.hasLoaded else { return ("checking…", nil) }
        guard containers.failure == nil else { return ("unavailable", Theme.deletion) }
        let running = docker.runningCount
        guard running > 0 else { return ("none running", nil) }
        return ("\(running) running", Theme.addition)
    }

    // The card speaks for the screen it opens, which is the Mac's own list. A project's
    // shortcuts report on the strip inside its sessions instead.
    private var shortcutsDetail: (text: String, colour: Color?) {
        let mac = shortcuts.macShortcuts
        let running = shortcuts.runningCount(of: mac)
        if running > 0 { return ("\(running) running", Theme.addition) }
        let failed = shortcuts.failureCount(of: mac)
        if failed > 0 { return ("\(failed) failed", Theme.deletion) }
        return ("\(mac.count) saved", nil)
    }
}
