import SwiftUI
import StationCore

// A swarm's own room on the page of the session that owns it: the team row, the thread
// with the swarm's coordinator, a composer that writes to that coordinator, and the
// board. The pane takes a faint wash of the swarm's colour and its rail runs down the
// edge, so a room is never taken for the chat.
struct SwarmRoom: View {
    let swarm: Swarm
    let model: SwarmBandModel
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    nonisolated private static let space = "swarm-room"

    var body: some View {
        SwarmBandHost(sessionID: swarm.id, model: model, seat: .zero, seatSpace: Self.space) {
            SwarmThread(swarm: swarm, composerFocused: $composerFocused)
        }
        .background(Theme.swarmRoom)
        .overlay(alignment: .topLeading) {
            GeometryReader { geometry in
                Rectangle()
                    .fill(Theme.swarmRail)
                    .frame(width: SwarmMetrics.bandRail, height: drawn ? geometry.size.height : 0)
                    .motion(Motion.draw, value: drawn)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .coordinateSpace(.named(Self.space))
        .onAppear { drawn = true }
        // A member picked on the sidebar card opens under its head once the room is here.
        .onChange(of: swarms?.pendingMember, initial: true) { _, pending in
            guard let pending, pending.swarm == swarm.id else { return }
            swarms?.pendingMember = nil
            if model.picked != pending.name { model.toggleMember(pending.name) }
        }
        .onChange(of: model.board != nil) { _, showing in
            composerFocused = !showing
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarm \(swarm.label)")
        .accessibilityIdentifier("swarm-room")
    }
}

// The thread with a swarm's coordinator, and the composer that writes to it. What is
// written here stays in the room: it never reaches the chat of the session that owns
// the swarm.
struct SwarmThread: View {
    let swarm: Swarm
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.showExternalNote) private var showExternalNote
    @State private var transcriptWindow = TranscriptWindow()
    @State private var pinned = true
    @State private var opened = false
    @State private var promptSentAt: Date?
    @State private var fileDragOver = false
    @State private var sharing = false

    private static let bottom = "swarm-thread-bottom"
    private var sessionID: UUID { swarm.id }

    private struct Shape: Equatable {
        var messages: Int
        var characters: Int
        var tools: Int
        var question: String?
        var state: SessionState
        var finished: Bool
    }

    var body: some View {
        if let session = store.session(sessionID) {
            let state = runner.state(sessionID)
            let blocked = !FileManager.default.fileExists(atPath: store.workingDirectory(for: session) ?? "")
                || !runner.catalog.isAvailable(session.agent)
            VStack(spacing: 0) {
                transcript(session, state: state)
                Divider().overlay(Theme.hairline)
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
                         onSend: {
                             promptSentAt = .now
                             pinned = true
                         },
                         fileDragOver: fileDragOver,
                         above: {
                             SessionQueueStrip(sessionID: sessionID, busy: state.isBusy,
                                               blocked: blocked) { composerFocused = true }
                         },
                         accessory: { EmptyView() })
                    .motion(Motion.reveal, value: runner.queued(sessionID).isEmpty)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .fileDrop(enabled: !blocked, isTargeted: $fileDragOver) { dropped in
                runner.composer.attach(dropped, to: sessionID)
                composerFocused = true
            }
            .onAppear { composerFocused = true }
        }
    }

    private func placeholder(_ state: SessionState) -> String {
        if state.isBusy { return "Tell the coordinator of \(swarm.label) what comes next…" }
        return swarm.coordinator?.stoppedAt != nil
            ? "Write to the coordinator of \(swarm.label) to set it going…"
            : "Write to the coordinator of \(swarm.label)…"
    }

    private func transcript(_ session: ChatSession, state: SessionState) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let bubble = appSettings.userMessageStyle(for: session, in: store)
        let all = store.messages(of: sessionID)
        let messages = transcriptWindow.visibleMessages(in: all)
        let shape = Shape(messages: all.count, characters: all.last?.text.count ?? 0,
                          tools: all.last?.tools.count ?? 0, question: runner.question(sessionID)?.id,
                          state: state, finished: swarm.isFinished)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if messages.startIndex > 0 {
                        LoadEarlierMessages {
                            pinned = false
                            transcriptWindow.loadEarlier(in: store.messages(of: sessionID))
                        }
                    }
                    ForEach(messages) { message in
                        MessageView(message: message,
                                    projectPath: projectPath,
                                    textScale: appSettings.textSize.scale,
                                    openChange: { _ in },
                                    runInShell: { _ in },
                                    showInExplorer: { _ in false },
                                    openPreview: { _ in false },
                                    arriving: message.isArriving(sentAt: promptSentAt),
                                    bubble: bubble,
                                    timestamps: appSettings.transcriptTimestamps,
                                    showsFileReferences: !(state.isBusy && message.id == messages.last?.id))
                            .equatable()
                            .environment(\.runningAgents, runner.runningAgents(sessionID))
                            .environment(\.activeTranscriptTools, runner.runningTools(sessionID))
                            .transition(.fadeIn)
                    }
                    if !state.isBusy, let ending = runner.lastTurnEnding(sessionID),
                       let receipt = TurnReceipt(lastTurnIn: all, projectPath: projectPath) {
                        TurnSeal(ending: ending, receipt: receipt, arriving: ending.isFresh())
                            .id(ending.ended)
                            .transition(.fadeIn)
                    }
                    if let request = runner.question(sessionID) {
                        PermissionCard(request: request,
                                       workingDirectories: store.workingDirectories(for: session),
                                       projectPath: projectPath) { answer in
                            runner.answer(request, with: answer, sessionID: sessionID)
                        }
                        .id(request.id)
                        .transition(.popover(reduceMotion: reduceMotion))
                    } else if state.isBusy {
                        WorkingRow(since: runner.lastActivity(sessionID) ?? Date(),
                                   sessionID: sessionID,
                                   avatarName: session.agentAvatarName,
                                   agentTitle: session.agent.title,
                                   spinnerVerbs: runner.spinnerVerbs(sessionID),
                                   completionActivity: runner.completionActivity(sessionID),
                                   tasks: runner.backgroundTasks(sessionID),
                                   waitingSince: runner.waitingSince(sessionID),
                                   swarmFace: swarm.coordinator.map {
                                       SwarmFace($0, session: session, avatars: appSettings.agentAvatars)
                                   })
                            .transition(.fadeIn)
                    }
                    TurnEndActions(sessionID: sessionID, agent: session.agent, state: state)
                    if swarm.isFinished {
                        result
                            .transition(.popover(reduceMotion: reduceMotion))
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.horizontal, Space.xxxl)
                .padding(.vertical, Space.xxl)
                .frame(maxWidth: SwarmMetrics.roomThread, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background {
                    TranscriptScrollObserver(pinnedToBottom: pinned) { pinned = $0 }
                }
                .motion(Motion.reveal, value: shape.messages)
                .motion(Motion.reveal, value: shape.finished)
            }
            .defaultScrollAnchor(.bottom)
            .opacity(opened ? 1 : 0)
            .accessibilityHidden(!opened)
            .task(id: sessionID) {
                await store.transcriptReady(sessionID)
                transcriptWindow.settle(in: store.messages(of: sessionID))
                await Task.yield()
                proxy.scrollTo(Self.bottom, anchor: .bottom)
                withAnimation(reduceMotion ? nil : Motion.reveal) { opened = true }
            }
            .onChange(of: shape) { _, _ in
                guard pinned else { return }
                proxy.scrollTo(Self.bottom, anchor: .bottom)
            }
        }
    }

    // What a finished swarm came to, and the one way its result enters the chat of the
    // session that owns it.
    @ViewBuilder private var result: some View {
        let shared = swarm.sharedAt != nil
        VStack(alignment: .leading, spacing: Space.lg) {
            if let total = swarm.mergedTotal {
                SwarmReceipt(merged: swarm.team.count { $0.merged != nil }, total: total,
                             base: swarms?.baseBranch(of: swarm.id))
            }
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
                    .foregroundStyle(Theme.secondaryTextOnWash)
                    .lineLimit(2)
                    .contentTransition(.opacity)
            }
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
