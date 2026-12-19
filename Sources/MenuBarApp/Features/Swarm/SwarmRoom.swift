import SwiftUI
import StationCore

// A swarm's own room on the page of the session that owns it: the weave, then Activity
// with the swarm's coordinator beside it. The rail above names the swarm, says how it
// stands and holds its commands, so the room has no header of its own.
struct SwarmRoom: View {
    let swarm: Swarm
    let model: SwarmBandModel
    @Binding var composerFocused: Bool
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store

    var body: some View {
        if let swarms, let session = store.session(swarm.id) {
            SwarmCanvas(session: session, swarms: swarms, model: model, close: close, isRoom: true,
                        shared: model.roomPlayback, typing: composerFocused) { column in
                SwarmCoordinator(swarm: swarm, column: column, composerFocused: $composerFocused)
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

// The person's talk with a swarm's coordinator: what each said, the result once the
// swarm is done, and the composer. Beside Activity it is a column with a heading. In a
// pane too narrow for that it lies under Activity as a short thread that folds away.
struct SwarmCoordinator: View {
    let swarm: Swarm
    let column: Bool
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings

    var body: some View {
        VStack(spacing: 0) {
            if column { heading } else { Hairline() }
            SwarmRoomThread(swarm: swarm, column: column)
            SwarmRoomComposer(swarm: swarm, column: column, composerFocused: $composerFocused)
        }
        .background(column ? Theme.card : Theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Coordinator")
        .accessibilityIdentifier("swarm-coordinator")
    }

    // What the coordinator is doing, in the words its lane uses.
    private var doing: String {
        guard let lead = swarm.coordinator else { return "" }
        if runner.question(lead.sessionID) != nil { return "Needs you" }
        if runner.state(lead.sessionID).isBusy { return "Writing…" }
        if lead.stoppedAt != nil && !swarm.isFinished { return "Stopped" }
        let log = SwarmActivity(swarm)
        return log.doing(of: lead, through: log.events.count - 1, finished: swarm.isFinished)
    }

    private var heading: some View {
        let tint = Theme.RailTint.coordinator
        return HStack(spacing: Space.md) {
            if let lead = swarm.coordinator {
                let face = SwarmFace(lead, session: store.session(lead.sessionID), avatars: appSettings.agentAvatars)
                let standing = Swarm.Standing(state: swarms?.state(of: lead) ?? lead.state(busy: false),
                                              asking: runner.question(lead.sessionID) != nil)
                BobbleHead(image: face.image, colour: tint.colour ?? tint.ink, role: Swarm.Role.coordinator.tile,
                           standing: SwarmHeads.Head(member: lead, face: face, standing: standing, lane: 0).tileStanding,
                           width: ControlHeight.md)
                    .accessibilityHidden(true)
            }
            Text("Coordinator").font(Typography.title).accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.sm)
            Text(doing).font(Typography.caption).foregroundStyle(.secondary).lineLimit(1)
                .contentTransition(.numericText())
                .motion(Motion.control, value: doing)
        }
        .padding(.horizontal, Space.xl)
        .frame(height: Theme.subHeaderHeight)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

// The thread with the coordinator: what the person wrote and what it said back. Posts
// the board woke it with are left out, since the board already shows them. The calls a
// reply made to the board fold into one line over it, since the board shows members
// joining and merging too.
struct SwarmRoomThread: View {
    let swarm: Swarm
    let column: Bool

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = true
    @State private var pinned = true
    @State private var drawn = false
    @State private var contentHeight: CGFloat = 0

    private static let bottom = "swarm-thread-bottom"
    private var sessionID: UUID { swarm.id }

    private struct Shape: Equatable {
        var messages: Int
        var characters: Int
        var tools: Int
        var busy: Bool
    }

    // One message of the thread, with a reply's board calls taken out of it.
    private struct Entry: Identifiable {
        let message: ChatMessage
        var calls: [SwarmToolCall] = []
        var id: UUID { message.id }
    }

    private var entries: [Entry] {
        store.messages(of: sessionID).compactMap { message in
            switch message.role {
            case .user: return Entry(message: message)
            case .assistant:
                var rest = message
                rest.tools = message.tools.filter { SwarmToolCall(tool: $0) == nil }
                return Entry(message: rest, calls: message.tools.compactMap(SwarmToolCall.init(tool:)))
            case .system, .instructions: return nil
            }
        }
    }

    var body: some View {
        let entries = entries
        let replies = entries.count { $0.message.role == .assistant }
        if let session = store.session(sessionID), column || replies > 0 {
            VStack(alignment: .leading, spacing: 0) {
                if !column { header(count: replies) }
                if column || open {
                    thread(entries, session: session)
                        .transition(.fold)
                }
            }
            .motion(open ? Motion.reveal : Motion.leave, value: open)
            .transition(.unfold(reduceMotion: reduceMotion))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Thread with the coordinator")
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
            .motion(Motion.control, value: open)
        }
        .buttonStyle(.plain)
        .hoverFill()
        .accessibilityLabel(open ? "Hide the thread" : "Show the thread")
    }

    private func thread(_ entries: [Entry], session: ChatSession) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let busy = runner.state(sessionID).isBusy
        let last = entries.last?.message
        let shape = Shape(messages: entries.count, characters: last?.text.count ?? 0,
                          tools: last?.tools.count ?? 0, busy: busy)
        let inset = column ? Space.xl : Space.pane
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: Space.sm) {
                            if entry.message.role == .assistant {
                                SwarmBoardCalls(calls: entry.calls,
                                                time: SwarmActivity.elapsed(entry.message.date, since: swarm.createdAt))
                            }
                            if !entry.message.isEmpty {
                                MessageView(message: entry.message,
                                            projectPath: projectPath,
                                            textScale: appSettings.textSize.scale,
                                            availableWidth: column ? SwarmCanvasMetrics.coordinator - inset * 2 : nil,
                                            timestamps: appSettings.transcriptTimestamps,
                                            showsFileReferences: !(busy && entry.id == last?.id))
                                    .equatable()
                                    .environment(\.runningAgents, runner.runningAgents(sessionID))
                                    .environment(\.activeTranscriptTools, runner.runningTools(sessionID))
                            }
                        }
                        .transition(.fadeIn)
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.horizontal, inset)
                .padding(.top, column ? Space.xl : 0)
                .padding(.bottom, Space.md)
                .background {
                    TranscriptScrollObserver(pinnedToBottom: pinned) { pinned = $0 }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                .motion(Motion.reveal, value: shape.messages)
            }
            .defaultScrollAnchor(.bottom)
            // A column takes what Activity leaves. Under Activity the thread keeps to a
            // few lines, so the board stays the room.
            .frame(height: column ? nil : min(contentHeight, SwarmMetrics.roomReplies))
            .frame(maxHeight: column ? .infinity : nil)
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

// The calls one reply made to the board, as one line over it: when the reply came on the
// run's clock, and what it did. More than one call counts them and opens to list each.
struct SwarmBoardCalls: View {
    let calls: [SwarmToolCall]
    let time: String

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.md) {
                Text(time).font(Typography.data).monospacedDigit().foregroundStyle(.tertiary)
                    .accessibilityLabel("At \(time) of the run")
                if calls.count == 1, let call = calls.first {
                    Text(call.argument).font(Typography.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                } else if !calls.isEmpty {
                    Button { open.toggle() } label: {
                        HStack(spacing: Space.xs) {
                            Image(systemName: open ? "chevron.down" : "chevron.right")
                                .font(Typography.micro)
                                .contentTransition(.symbolEffect(.replace))
                            Text("\(calls.count) board actions").font(Typography.caption)
                        }
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Space.xs)
                        .frame(height: ControlHeight.xs)
                        .contentShape(Rectangle())
                        .motion(Motion.control, value: open)
                    }
                    .buttonStyle(.plain)
                    .hoverFill(cornerRadius: Radius.inset)
                    .accessibilityValue(open ? "Open" : "Folded")
                }
            }
            if open {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(Array(calls.enumerated()), id: \.offset) { _, call in
                        HStack(spacing: Space.md) {
                            Circle().fill(Theme.dotOn).frame(width: Space.xs, height: Space.xs)
                            Text(call.argument).font(Typography.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                }
                .padding(.leading, Space.xs)
                .transition(.fold)
            }
        }
        .motion(open ? Motion.reveal : Motion.leave, value: open)
    }
}

// The composer that writes to a swarm's coordinator, and once the swarm is done, the one
// way its result enters the chat. What is written here stays in the room: it never
// reaches the chat of the session that owns the swarm.
struct SwarmRoomComposer: View {
    let swarm: Swarm
    // Whether it stands in the coordinator's own column, which is narrower than a pane.
    var column = false
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.showExternalNote) private var showExternalNote
    @State private var fileDragOver = false
    @State private var handingBack = false

    private var sessionID: UUID { swarm.id }

    var body: some View {
        if let session = store.session(sessionID) {
            let state = runner.state(sessionID)
            let blocked = !FileManager.default.fileExists(atPath: store.workingDirectory(for: session) ?? "")
                || !runner.catalog.isAvailable(session.agent)
            VStack(alignment: .leading, spacing: 0) {
                if swarm.canHandBack {
                    result
                        .padding(.horizontal, column ? Space.lg : Space.pane)
                        .padding(.top, Space.lg)
                        .transition(.fadeIn)
                }
                Composer(sessionID: sessionID,
                         agent: session.agent,
                         blocked: blocked,
                         isFocused: $composerFocused,
                         placeholder: placeholder(state),
                         inset: column ? Space.lg : Space.pane,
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
            .motion(Motion.reveal, value: swarm.canHandBack)
            .fileDrop(enabled: !blocked, isTargeted: $fileDragOver) { dropped in
                runner.composer.attach(dropped, to: sessionID)
                composerFocused = true
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Write to the coordinator")
            .accessibilityIdentifier("swarm-room-composer")
        }
    }

    // The column's heading already says who is written to, so its placeholder is short.
    private func placeholder(_ state: SessionState) -> String {
        let whom = column ? "the coordinator" : "the coordinator of \(swarm.label)"
        if state.isBusy { return "Tell \(whom) what comes next…" }
        return swarm.coordinator?.stoppedAt != nil ? "Write to \(whom) to set it going…" : "Write to \(whom)…"
    }

    // What a finished swarm came to, and the one way its result enters the chat of the
    // session that owns it: the coordinator's report, and Hand back.
    @ViewBuilder private var result: some View {
        let handedBack = swarm.handedBackAt != nil
        let wash = Theme.wash(NSColor(Theme.dotOn), light: SwarmMetrics.postWash.light, dark: SwarmMetrics.postWash.dark)
        VStack(alignment: .leading, spacing: Space.md) {
            if let report = swarm.report {
                reportBlock(report)
                    .transition(.fadeIn)
            } else if !handedBack {
                missingReport
                    .transition(.fadeIn)
            }
            FlowRow(spacing: Space.md) {
                if handedBack {
                    Label("Handed back", systemImage: "checkmark")
                        .font(Typography.label)
                        .foregroundStyle(Theme.accent)
                        .frame(height: ControlHeight.lg)
                        .transition(.fadeIn)
                } else {
                    ActionButton(title: handingBack ? "Handing back…" : "Hand back", tone: .green,
                                 icon: "arrow.turn.up.left", action: handBack)
                        .disabled(handingBack)
                        .appTooltip("Merges the swarm's work into this session's checkout and gives its agent the report")
                        .accessibilityIdentifier("swarm-hand-back")
                        .transition(.fadeIn)
                }
                ActionButton(title: "End swarm…", tone: .caution(marked: true), action: end)
                    .accessibilityIdentifier("swarm-room-end")
            }
            Text(handedBack ? "The board is kept until you end the swarm."
                 : "Nothing reaches the chat until you hand it back.")
                .font(Typography.detail)
                .foregroundStyle(Theme.secondaryTextOnWash)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wash, in: RoundedRectangle(cornerRadius: Radius.card))
        .motion(Motion.reveal, value: handedBack)
        .motion(Motion.reveal, value: swarm.report)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Result")
    }

    private func reportBlock(_ report: Swarm.Report) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text("Report").capsText().foregroundStyle(Theme.secondaryTextOnWash)
                Text(report.date, format: .dateTime.hour().minute())
                    .font(Typography.caption).foregroundStyle(Theme.secondaryTextOnWash)
                    .contentTransition(.opacity)
            }
            ScrollView {
                Text(report.text)
                    .font(Typography.detail)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
            }
            .frame(maxHeight: SwarmMetrics.reportHeight)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("The coordinator's report")
    }

    // A swarm can finish without a report. It can still be handed back, but the session
    // then gets only the diff.
    private var missingReport: some View {
        let busy = swarm.coordinator.map { runner.isBusy($0.sessionID) } ?? true
        return VStack(alignment: .leading, spacing: Space.sm) {
            Text("The coordinator wrote no report. Handed back now, this session gets only the diff.")
                .font(Typography.detail)
                .foregroundStyle(Theme.warningText)
                .fixedSize(horizontal: false, vertical: true)
            InlineLink(title: busy ? "Asking for a report…" : "Ask for a report", icon: "doc.text", action: askForReport)
                .disabled(busy)
                .contentTransition(.opacity)
                .accessibilityIdentifier("swarm-ask-report")
        }
    }

    private func askForReport() {
        guard let lead = swarm.coordinator, !runner.isBusy(lead.sessionID) else { return }
        runner.send("Write your report with swarm_report: what the swarm did, what was decided and why, "
            + "and what is left open. Then end your turn.", sessionID: lead.sessionID)
    }

    private func handBack() {
        guard let swarms, !handingBack else { return }
        handingBack = true
        Task {
            defer { handingBack = false }
            switch await swarms.handBack(swarm.id) {
            case .success:
                showExternalNote("Handed back to the chat", "checkmark")
                AccessibilityNotification.Announcement("Handed back to the chat").post()
            case .failure(let failure):
                dialogs.show(.notice("Could not hand back the swarm", message: failure.message))
            }
        }
    }

    private func end() {
        guard let swarms else { return }
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs)
    }
}
