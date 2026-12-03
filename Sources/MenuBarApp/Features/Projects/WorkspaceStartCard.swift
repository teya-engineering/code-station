import SwiftUI

// What a workspace with no project leads with: the person and the agent, and a field
// that starts a session with whatever is typed. There is nothing to choose first, so it
// skips the New session sheet. The agent is picked from its tile.
struct WorkspaceStartCard: View {
    let workspace: ProjectWorkspace

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs

    @State private var ask = ""
    @State private var selectedAgent: AgentKind?
    @State private var starting = false
    @FocusState private var askFocused: Bool

    private var agent: AgentKind? { runner.catalog.agentForNewSession(selected: selectedAgent) }
    private var canPickAgent: Bool { runner.catalog.availableAgents.count > 1 }

    var body: some View {
        HStack(spacing: Space.xxl) {
            pair
                .frame(width: ScratchMetrics.pairWidth)
                .frame(minHeight: ScratchMetrics.pairHeight)
            form
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(Theme.accent.opacity(0.45), lineWidth: 1.4))
        .onChange(of: store.navigation.workspaceStartFocus, initial: true) { _, id in
            guard id == workspace.id else { return }
            askFocused = true
            store.navigation.workspaceStartFocus = nil
        }
    }

    private var pair: AgentPair {
        let menu: (() -> [MenuEntry])? = canPickAgent ? { agentMenu() } : nil
        return AgentPair(agentName: agent?.title ?? "No agent",
                         agentColour: agent?.tint ?? Theme.dotOff, menu: menu)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("Start a session")
                .font(Typography.title)
            Text(agent == nil
                 ? "No agent is installed yet. Set one up in Settings to start a session."
                 : "Nothing to pick first. Type what you want and the agent starts in this workspace's own folder.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            AppTextEditor(text: $ask, placeholder: "What do you want to try?",
                          minHeight: ScratchMetrics.askHeight)
                .focused($askFocused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard !press.modifiers.contains(.shift) else { return .ignored }
                    start()
                    return .handled
                }
                .accessibilityLabel("First message")

            HStack(spacing: Space.md) {
                Text(canPickAgent
                     ? "Shift Return adds a line. Click the agent's tile to pick another."
                     : "Shift Return adds a line.")
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: Space.md)
                ActionButton(title: "Start session", tone: .green, height: ControlHeight.xl,
                             shortcut: "⏎", action: start)
                    .disabled(agent == nil || starting)
            }
        }
    }

    private func agentMenu() -> [MenuEntry] {
        var entries: [MenuEntry] = [.heading("AGENT")]
        for kind in runner.catalog.availableAgents {
            entries.append(.item(kind.title, checked: kind == agent) { selectedAgent = kind })
        }
        return entries
    }

    // With nothing typed the session opens empty, with the cursor in its message box.
    private func start() {
        guard let agent, !starting, let workspace = store.workspace(workspace.id) else { return }
        let first = ask.trimmed
        starting = true
        let choice = WorkspaceSessionChoice(
            sessionID: UUID(), projects: [], agent: agent,
            model: runner.catalog.defaults(for: agent).model,
            agentAvatarName: AgentAvatarSelection.defaultName, mode: .chat)
        Task {
            switch await SessionLifecycle.createWorkspaceSession(
                choice, in: workspace, store: store, composer: runner.composer) {
            case .success(let session):
                ask = ""
                store.navigation.sessionToReveal = session.id
                if !first.isEmpty { runner.send(first, sessionID: session.id) }
            case .failure(let failure):
                dialogs.show(.notice(failure.title, message: failure.message))
            }
            starting = false
        }
    }
}
