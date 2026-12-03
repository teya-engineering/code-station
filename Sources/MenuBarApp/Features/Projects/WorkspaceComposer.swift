import SwiftUI

// The prompt box a workspace with no project starts a session from. It shows only once
// the person asks for a new session, at the top of the session list, and folds away
// again on Escape or Cancel. There is no folder to choose, so it skips the New session
// sheet: the agent is picked from the chip in its footer.
struct WorkspaceComposer: View {
    let workspace: ProjectWorkspace
    // Where the header's New session pill lands. The Start button is the source, and it
    // stays hidden while the pill is still on its way.
    let flight: Namespace.ID
    let startHidden: Bool
    // Counts asks to put the cursor back in the field while the composer is already open.
    let focusRequest: Int
    let onClose: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var ask = ""
    @State private var selectedAgent: AgentKind?
    @State private var starting = false
    @State private var showsError = false
    @State private var shake: CGFloat = 0
    @FocusState private var askFocused: Bool

    static let flightTarget = "start"

    private var agent: AgentKind? { runner.catalog.agentForNewSession(selected: selectedAgent) }
    private var canPickAgent: Bool { runner.catalog.availableAgents.count > 1 }

    var body: some View {
        Tweened(progress: shake) { progress in
            card.offset(x: TurnMotion.shake(TurnMotion.stage(progress)))
        }
        .onAppear { askFocused = true }
        .onChange(of: focusRequest) { askFocused = true }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Text("NEW SESSION")
                    .font(Typography.caps)
                    .kerning(1.2)
                    .foregroundStyle(Theme.accent)
                Text(agent == nil
                     ? "No agent is installed yet. Set one up in Settings."
                     : "in this workspace's own folder")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            AppTextEditor(text: $ask, placeholder: "What do you want to try?",
                          minHeight: ScratchMetrics.askHeight)
                .focused($askFocused)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard !press.modifiers.contains(.shift) else { return .ignored }
                    start()
                    return .handled
                }
                .onKeyPress(.escape) {
                    onClose()
                    return .handled
                }
                .onChange(of: ask) { if showsError { showsError = false } }
                .accessibilityLabel("What do you want to try?")
                .accessibilityHint("Return starts the session. Shift Return adds a line. Escape cancels.")

            if showsError {
                Text("Type what you want the agent to do first.")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.deletion)
                    .transition(.fadeIn)
            }

            HStack(spacing: Space.md) {
                agentChip
                Text("⇧↩ new line · esc cancel")
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: Space.md)
                InlineLink(title: "Cancel", size: Typography.Size.detail, tint: Color.secondary, action: onClose)
                ActionButton(title: "Start session", tone: .green, shortcut: "↩", action: start)
                    .disabled(agent == nil || starting)
                    .matchedGeometryEffect(id: Self.flightTarget, in: flight, isSource: true)
                    .opacity(startHidden ? 0 : 1)
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(Theme.accent.opacity(0.45), lineWidth: 1.4))
        .motion(Motion.reveal, value: showsError)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New session")
    }

    @ViewBuilder private var agentChip: some View {
        if let agent {
            let chip = SeatPill {
                HStack(spacing: Space.sm) {
                    RoundedRectangle(cornerRadius: Radius.tag / 2)
                        .fill(agent.tint)
                        .frame(width: Space.md, height: Space.md)
                    Text(agent.title)
                }
            }
            if canPickAgent {
                chip
                    .appMenu { agentMenu() }
                    .accessibilityLabel("Agent: \(agent.title). Pick another.")
            } else {
                chip.accessibilityLabel("Agent: \(agent.title)")
            }
        }
    }

    private func agentMenu() -> [MenuEntry] {
        var entries: [MenuEntry] = [.heading("AGENT")]
        for kind in runner.catalog.availableAgents {
            entries.append(.item(kind.title, checked: kind == agent) {
                selectedAgent = kind
                askFocused = true
            })
        }
        return entries
    }

    private func start() {
        guard let agent, !starting, let workspace = store.workspace(workspace.id) else { return }
        let first = ask.trimmed
        guard !first.isEmpty else {
            showsError = true
            askFocused = true
            if !reduceMotion { withAnimation(Motion.shake) { shake += 1 } }
            return
        }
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
                runner.send(first, sessionID: session.id)
                onClose()
            case .failure(let failure):
                dialogs.show(.notice(failure.title, message: failure.message))
            }
            starting = false
        }
    }
}
