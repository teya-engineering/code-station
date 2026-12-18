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
            SwarmCanvas(session: session, swarms: swarms, model: model, close: close, showsHeader: false) {
                Hairline()
                SwarmRoomReplies(swarm: swarm)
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

// What the coordinator has said back, in a short panel over the composer. It keeps to a
// few lines' height so the board stays the room, and folds away when not wanted. Only
// the replies show: what the person wrote is already in their head, and the brief the
// coordinator started from is on the board.
struct SwarmRoomReplies: View {
    let swarm: Swarm

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = true
    @State private var pinned = true
    @State private var drawn = false
    @State private var contentHeight: CGFloat = 0

    private static let bottom = "swarm-replies-bottom"
    private var sessionID: UUID { swarm.id }

    private struct Shape: Equatable {
        var replies: Int
        var characters: Int
        var tools: Int
        var busy: Bool
    }

    var body: some View {
        let replies = store.messages(of: sessionID).filter { $0.role == .assistant }
        if let session = store.session(sessionID), !replies.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                header(count: replies.count)
                if open {
                    thread(replies, session: session)
                        .transition(.fold)
                }
            }
            .motion(open ? Motion.reveal : Motion.leave, value: open)
            .transition(.unfold(reduceMotion: reduceMotion))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Replies from the coordinator")
            .accessibilityIdentifier("swarm-room-replies")
        }
    }

    private func header(count: Int) -> some View {
        Button { open.toggle() } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(Typography.detail)
                    .contentTransition(.symbolEffect(.replace))
                Text("Coordinator").font(Typography.label)
                Text(count == 1 ? "1 reply" : "\(count) replies")
                    .font(Typography.detail)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, Space.pane)
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill()
        .accessibilityLabel(open ? "Hide replies" : "Show replies")
    }

    private func thread(_ replies: [ChatMessage], session: ChatSession) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let busy = runner.state(sessionID).isBusy
        let shape = Shape(replies: replies.count, characters: replies.last?.text.count ?? 0,
                          tools: replies.last?.tools.count ?? 0, busy: busy)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ForEach(replies) { message in
                        MessageView(message: message,
                                    projectPath: projectPath,
                                    textScale: appSettings.textSize.scale,
                                    timestamps: appSettings.transcriptTimestamps,
                                    showsFileReferences: !(busy && message.id == replies.last?.id))
                            .equatable()
                            .environment(\.runningAgents, runner.runningAgents(sessionID))
                            .environment(\.activeTranscriptTools, runner.runningTools(sessionID))
                            .transition(.fadeIn)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.horizontal, Space.pane)
                .padding(.bottom, Space.md)
                .background {
                    TranscriptScrollObserver(pinnedToBottom: pinned) { pinned = $0 }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                .motion(Motion.reveal, value: shape.replies)
            }
            .defaultScrollAnchor(.bottom)
            .frame(height: min(contentHeight, SwarmMetrics.roomReplies))
            .opacity(drawn ? 1 : 0)
            .task(id: sessionID) {
                await store.transcriptReady(sessionID)
                await Task.yield()
                proxy.scrollTo(Self.bottom, anchor: .bottom)
                withAnimation(reduceMotion ? nil : Motion.reveal) { drawn = true }
            }
            .onChange(of: shape) { _, _ in
                guard pinned else { return }
                proxy.scrollTo(Self.bottom, anchor: .bottom)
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
