import SwiftUI
import StationCore

// The library of the app's tools, each as a painted card with one reading of how it
// stands. Each tool opens as a page of its own in the detail pane, except Settings,
// which stays a sheet over the window.
struct ToolsView: View {
    let actions: ToolsActions
    let skills: SkillsManager

    @Environment(ConfigStore.self) private var configs
    @Environment(DockerService.self) private var docker
    @Environment(DispatchAuthStore.self) private var dispatchAuth
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(MessageBoardStore.self) private var boards

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: "Tools", icon: "square.grid.2x2", font: Typography.display) { EmptyView() }
                .padding(.horizontal, Space.xxxl)
                .headerBand()
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: ToolsMetrics.cardMinimumWidth),
                                             spacing: Space.xl, alignment: .top)],
                          spacing: Space.xl) {
                    ForEach(Array(cards.enumerated()), id: \.element.scene) { index, card in
                        ToolSceneCard(scene: card.scene, title: card.title, icon: card.icon,
                                      detail: card.detail, detailColour: card.colour,
                                      showsUpdate: card.showsUpdate, flies: card.flies, action: card.action)
                            .arrivesInTurn(index)
                    }
                }
                .frame(maxWidth: ToolsMetrics.libraryWidth)
                .padding(Space.xxxl)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.background)
        .task { await docker.refresh() }
    }

    private struct Card {
        let scene: ToolScene
        let title: String
        let icon: String
        let detail: String
        var colour: Color? = nil
        var showsUpdate = false
        var flies = false
        let action: () -> Void
    }

    private var cards: [Card] {
        let dockerReading = ToolReadings.docker(docker)
        let shortcutsReading = ToolReadings.shortcuts(shortcuts)
        let boardsReading = ToolReadings.boards(boards)
        let servers = configs.servers.count
        let hasUpdate = PendingUpdates.any(appUpdates, runner, settings)
        return [
            Card(scene: .mcp, title: "MCP servers", icon: "server.rack",
                 detail: servers == 1 ? "1 server" : "\(servers) servers",
                 action: actions.configureServers),
            Card(scene: .skills, title: "Skills", icon: "sparkles",
                 detail: skills.updateCount > 0 ? counted(skills.updateCount, "update") + " available" : "All agents",
                 colour: skills.updateCount > 0 ? Theme.attentionText : nil,
                 showsUpdate: skills.updateCount > 0, action: actions.openSkills),
            Card(scene: .docker, title: "Docker", icon: "shippingbox.fill",
                 detail: dockerReading.text, colour: dockerReading.colour, action: actions.openDocker),
            Card(scene: .dispatch, title: "Dispatch", icon: "paperplane.fill",
                 detail: dispatchAuth.active.name, colour: dispatchAuth.active.accent,
                 action: actions.openDispatch),
            Card(scene: .shortcuts, title: "Shortcuts", icon: "bolt.fill",
                 detail: shortcutsReading.text, colour: shortcutsReading.colour,
                 action: actions.openShortcuts),
            Card(scene: .boards, title: "Message boards", icon: BoardMetrics.glyph,
                 detail: boardsReading.text, colour: boardsReading.colour, flies: true,
                 action: actions.openBoards),
            Card(scene: .settings, title: "Settings", icon: "gearshape",
                 detail: hasUpdate ? "Update available" : "Preferences",
                 colour: hasUpdate ? Theme.attentionText : nil,
                 showsUpdate: hasUpdate, action: actions.openSettings)
        ]
    }
}
