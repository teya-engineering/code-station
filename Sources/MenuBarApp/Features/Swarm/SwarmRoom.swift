import SwiftUI
import StationCore

// A swarm's own room on the page of the session that owns it: the swarm's board, with a
// composer at its foot that writes to the swarm's coordinator.
struct SwarmRoom: View {
    let swarm: Swarm
    let model: SwarmBandModel
    @Binding var composerFocused: Bool
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store

    var body: some View {
        if let swarms, let session = store.session(swarm.id) {
            SwarmCanvas(session: session, swarms: swarms, model: model, close: close) {
                Hairline()
                SwarmRoomComposer(swarm: swarm, composerFocused: $composerFocused)
            }
            // A member picked on the sidebar card is lit on the board once the room is here.
            .onChange(of: swarms.pendingMember, initial: true) { _, pending in
                guard let pending, pending.swarm == swarm.id else { return }
                swarms.pendingMember = nil
                model.openBoard(member: pending.name)
            }
        }
    }
}

// The composer that writes to a swarm's coordinator, and once the swarm is done, the one
// way its result enters the chat. What is written here stays in the room: it never
// reaches the chat of the session that owns the swarm.
struct SwarmRoomComposer: View {
    let swarm: Swarm
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.showExternalNote) private var showExternalNote
    @State private var fileDragOver = false
    @State private var sharing = false

    private var sessionID: UUID { swarm.id }

    var body: some View {
        if let session = store.session(sessionID) {
            let state = runner.state(sessionID)
            let blocked = !FileManager.default.fileExists(atPath: store.workingDirectory(for: session) ?? "")
                || !runner.catalog.isAvailable(session.agent)
            VStack(alignment: .leading, spacing: 0) {
                if swarm.isFinished {
                    result
                        .padding(.horizontal, Space.pane)
                        .padding(.top, Space.lg)
                        .transition(.fadeIn)
                }
                Composer(sessionID: sessionID,
                         agent: session.agent,
                         blocked: blocked,
                         isFocused: $composerFocused,
                         placeholder: placeholder(state),
                         onOversizedPaste: { text in
                             guard let attachment = Attachments.fromPastedText(text) else { return }
                             runner.composer.attach([attachment], to: sessionID)
                         },
                         onRecallUp: { runner.recallEarlier(sessionID) },
                         onRecallDown: { runner.recallLater(sessionID) },
                         onSend: {},
                         fileDragOver: fileDragOver,
                         above: {
                             SessionQueueStrip(sessionID: sessionID, busy: state.isBusy,
                                               blocked: blocked) { composerFocused = true }
                         },
                         accessory: { EmptyView() })
                    .motion(Motion.reveal, value: runner.queued(sessionID).isEmpty)
            }
            .motion(Motion.reveal, value: swarm.isFinished)
            .fileDrop(enabled: !blocked, isTargeted: $fileDragOver) { dropped in
                runner.composer.attach(dropped, to: sessionID)
                composerFocused = true
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Write to the coordinator")
            .accessibilityIdentifier("swarm-room-composer")
        }
    }

    private func placeholder(_ state: SessionState) -> String {
        if state.isBusy { return "Tell the coordinator of \(swarm.label) what comes next…" }
        return swarm.coordinator?.stoppedAt != nil
            ? "Write to the coordinator of \(swarm.label) to set it going…"
            : "Write to the coordinator of \(swarm.label)…"
    }

    // What a finished swarm came to, and the one way its result enters the chat of the
    // session that owns it.
    @ViewBuilder private var result: some View {
        let shared = swarm.sharedAt != nil
        HStack(spacing: Space.md) {
                if shared {
                    Label("Shared with chat", systemImage: "checkmark")
                        .font(Typography.label)
                        .foregroundStyle(Theme.accent)
                        .transition(.fadeIn)
                } else {
                    ActionButton(title: sharing ? "Sharing…" : "Share result with chat", tone: .green,
                                 icon: "arrow.turn.up.left", action: share)
                        .disabled(sharing)
                        .appTooltip("Merges the swarm's work into this session's checkout and tells its agent")
                        .accessibilityIdentifier("swarm-share")
                        .transition(.fadeIn)
                }
                ActionButton(title: "End swarm…", tone: .caution(marked: true), action: end)
                    .accessibilityIdentifier("swarm-room-end")
                Spacer(minLength: 0)
                Text(shared ? "The board is kept until you end the swarm."
                     : "Nothing reaches the chat until you share it.")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .contentTransition(.opacity)
        }
        .motion(Motion.reveal, value: shared)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Result")
    }

    private func share() {
        guard let swarms, !sharing else { return }
        sharing = true
        Task {
            defer { sharing = false }
            switch await swarms.shareResult(swarm.id) {
            case .success:
                showExternalNote("Result shared with chat", "checkmark")
                AccessibilityNotification.Announcement("Result shared with chat").post()
            case .failure(let failure):
                dialogs.show(.notice("Could not share the result", message: failure.message))
            }
        }
    }

    private func end() {
        guard let swarms else { return }
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs)
    }
}
