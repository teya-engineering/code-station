import SwiftUI
import StationCore

// A swarm's own room on the page of the session that owns it: the weave, then Activity
// across the whole width, with the talk with the swarm's coordinator floating over both.
// The rail above names the swarm, says how it stands and holds its commands, so the room
// has no header of its own.
struct SwarmRoom: View {
    let swarm: Swarm
    let model: SwarmBandModel
    let conversation: SwarmRoomConversation
    @Binding var composerFocused: Bool
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store

    var body: some View {
        if let swarms, let session = store.session(swarm.id) {
            SwarmCanvas(session: session, swarms: swarms, model: model, close: close, isRoom: true,
                        shared: model.roomPlayback, typing: composerFocused) { workspace in
                SwarmCoordinator(swarm: swarm, session: session, workspace: workspace, conversation: conversation,
                                 playback: model.roomPlayback, composerFocused: $composerFocused)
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

// The size of the talk with a coordinator. It is held by the session's page and not by a
// room, so it carries from one swarm to the next.
@MainActor @Observable
final class SwarmRoomConversation {
    var expanded = false
    var minimized = false
    // Whether the panel has lifted into a room yet. It does so once, not for every room.
    var shown = false
}

// How the coordinator stands, in words: beside its name in the composer, and on the small
// tab while the conversation is put away. The words are the coordinator's own, such as
// "Waiting for reports", because that is what a person checks the room for.
struct SwarmCoordinatorLine: Equatable {
    enum Tone: Equatable {
        case writing, waiting, needsYou, quiet

        var session: SessionTone {
            switch self {
            case .writing: .running
            case .waiting: .waiting
            case .needsYou: .needsYou
            case .quiet: .idle
            }
        }
    }

    let tone: Tone
    let words: String
    // An answer or a finished result is waiting, which a line just said does not cover up.
    private let holdsTab: Bool

    // A finished swarm that has not been handed back counts as waiting on the person.
    init(asking: Bool, busy: Bool, stopped: Bool, finished: Bool, handedBack: Bool, doing: String) {
        holdsTab = asking || busy
        if asking {
            (tone, words) = (.needsYou, "Needs you")
        } else if busy {
            (tone, words) = (.writing, "Writing…")
        } else if stopped && !finished {
            (tone, words) = (.quiet, "Stopped")
        } else if finished {
            (tone, words) = handedBack ? (.quiet, "Handed back") : (.needsYou, doing)
        } else {
            (tone, words) = (.waiting, doing)
        }
    }

    // The tab's one line. What the coordinator just said shows for a moment in place of
    // its state, unless it is writing or asking.
    func tab(said: String?) -> String {
        if let said, !holdsTab { return said }
        return tone == .quiet ? "\(words). Hover to open" : words
    }

    func showsSaid(_ said: String?) -> Bool { said != nil && !holdsTab }

    // The first line of a reply, as plain words for the tab.
    static func firstLine(of reply: String) -> String? {
        reply.split(whereSeparator: \.isNewline)
            .map { $0.replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }
}

// The person's talk with a swarm's coordinator, floating at the bottom centre of the
// room: what each said, the result once the swarm is done, and the composer. It has no
// header. The composer's bottom row names the coordinator and how it stands, and the tab
// does so while the panel is small.
struct SwarmCoordinator: View {
    let swarm: Swarm
    let session: ChatSession
    let workspace: CGSize
    let conversation: SwarmRoomConversation
    let playback: SwarmPlayback
    @Binding var composerFocused: Bool

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(Dictation.self) private var dictation: Dictation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var transcriptHeight: CGFloat = .infinity
    @State private var lineWidth: CGFloat = 0
    @State private var badgeWidth: CGFloat = 0
    // What the coordinator said while the panel was put away: how many replies, and the
    // first line of the last one for a moment.
    @State private var unread = 0
    @State private var said: String?
    @State private var settled = false
    @State private var fileDragOver = false
    @State private var promptSentAt: Date?

    private typealias Layout = FloatingConversationLayout
    private static let saidFor: Duration = .seconds(7)

    private var sessionID: UUID { swarm.id }

    private var replies: [ChatMessage] {
        store.messages(of: sessionID).filter { $0.role == .assistant && !$0.text.isBlank }
    }

    private var line: SwarmCoordinatorLine {
        guard let lead = swarm.coordinator else {
            return SwarmCoordinatorLine(asking: false, busy: false, stopped: false, finished: swarm.isFinished,
                                        handedBack: swarm.handedBackAt != nil, doing: "")
        }
        let log = SwarmActivity(swarm)
        return SwarmCoordinatorLine(asking: runner.question(lead.sessionID) != nil,
                                    busy: runner.state(lead.sessionID).isBusy,
                                    stopped: lead.stoppedAt != nil,
                                    finished: swarm.isFinished,
                                    handedBack: swarm.handedBackAt != nil,
                                    doing: log.doing(of: lead, through: log.events.count - 1, finished: swarm.isFinished))
    }

    var body: some View {
        @Bindable var conversation = conversation
        let line = line
        let small = conversation.minimized
        let blocked = !FileManager.default.fileExists(atPath: store.workingDirectory(for: session) ?? "")
            || !runner.catalog.isAvailable(session.agent)
        let inset = Layout.inset(in: workspace)
        let tabWidth = Layout.tabWidth(line: lineWidth, trailing: unread > 0 ? badgeWidth : 0)
        let count = replies.count
        ZStack(alignment: .bottom) {
            if conversation.shown {
                FloatingConversation(workspace: workspace,
                                     expanded: $conversation.expanded,
                                     minimized: $conversation.minimized,
                                     composerFocused: $composerFocused,
                                     transcriptHeight: transcriptHeight,
                                     tabWidth: tabWidth,
                                     label: "Conversation with the coordinator",
                                     tabValue: tabValue(line),
                                     // A press in a view hung from the rail is not a press on
                                     // the room, and while the app listens a key or a press
                                     // must not put the words away.
                                     dismisses: playback.panel == nil && dictation?.isListening(sessionID) != true,
                                     escapeMinimizes: true,
                                     opened: { byHover in
                                         if !byHover { composerFocused = true }
                                     }) { width in
                    SwarmRoomThread(swarm: swarm, session: session, width: width, sentAt: promptSentAt) {
                        transcriptHeight = $0
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 0) {
                        SwarmRoomComposer(swarm: swarm, session: session, blocked: blocked,
                                          whole: conversation.expanded, minimized: small,
                                          fileDragOver: fileDragOver, composerFocused: $composerFocused,
                                          readReport: { conversation.expanded = true },
                                          sent: { promptSentAt = .now })
                        nameRow(line)
                    }
                } tab: {
                    tab(line)
                }
                // Off while the panel is put away, so the small tab takes no drops.
                .fileDrop(enabled: !small && !blocked, isTargeted: $fileDragOver) { dropped in
                    runner.composer.attach(dropped, to: sessionID)
                    composerFocused = true
                }
                .accessibilityIdentifier("swarm-coordinator")
                .motion(Motion.reveal, value: tabWidth)
                .padding([.top, .horizontal], inset)
                .padding(.bottom, small ? min(inset, Layout.minimizedBottomInset) : inset)
                .motion(Motion.reveal, value: small)
                .transition(.popover(reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .motion(Motion.reveal, value: conversation.shown)
        .onAppear { conversation.shown = true }
        // Replies read from disk when the room opens are not news.
        .task(id: sessionID) {
            await store.transcriptReady(sessionID)
            await Task.yield()
            settled = true
        }
        .onChange(of: count) { old, new in
            if settled, small, new > old { unread += new - old }
        }
        .onChange(of: line.tone) { old, _ in
            guard old == .writing, small, unread > 0 else { return }
            said = replies.last.flatMap { SwarmCoordinatorLine.firstLine(of: $0.text) }
        }
        .onChange(of: small) { _, small in
            if !small { (unread, said) = (0, nil) }
        }
        .task(id: said) {
            guard said != nil else { return }
            try? await Task.sleep(for: Self.saidFor)
            if !Task.isCancelled { said = nil }
        }
    }

    private func tabValue(_ line: SwarmCoordinatorLine) -> String {
        let news = unread > 0 ? ", \(counted(unread, "new message"))" : ""
        return "Minimized, \(line.words)\(news)"
    }

    @ViewBuilder private func head(width: CGFloat) -> some View {
        if let lead = swarm.coordinator {
            let tint = Theme.RailTint.coordinator
            let face = SwarmFace(lead, session: store.session(lead.sessionID), avatars: appSettings.agentAvatars)
            let standing = Swarm.Standing(state: swarms?.state(of: lead) ?? lead.state(busy: false),
                                          asking: runner.question(lead.sessionID) != nil)
            BobbleHead(image: face.image, colour: tint.colour ?? tint.ink, role: Swarm.Role.coordinator.tile,
                       standing: SwarmHeads.Head(member: lead, face: face, standing: standing, lane: 0).tileStanding,
                       width: width)
                .accessibilityHidden(true)
        }
    }

    // The coordinator's head, name and state, where a session's composer keeps its run
    // settings.
    private func nameRow(_ line: SwarmCoordinatorLine) -> some View {
        HStack(spacing: Space.md) {
            head(width: ControlHeight.sm)
            Text("Coordinator").font(Typography.label)
            Text(line.words).font(Typography.caption)
                .foregroundStyle(line.tone == .needsYou ? Theme.attentionText : Color.secondary)
                .lineLimit(1)
                .contentTransition(.numericText())
                .motion(Motion.control, value: line.words)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.lg)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Coordinator, \(line.words)")
        .accessibilityIdentifier("swarm-coordinator-state")
    }

    // The small tab: the coordinator ringed in the colour of its state, the state in
    // words, and a count of what it said while the panel was away.
    private func tab(_ line: SwarmCoordinatorLine) -> some View {
        let text = line.tab(said: said)
        let quoting = line.showsSaid(said)
        let font: Font = !quoting && (line.tone == .writing || line.tone == .waiting)
            ? Typography.code.weight(.medium)
            : Typography.detail.weight(!quoting && line.tone == .needsYou ? .semibold : .regular)
        let ink: Color = quoting ? .primary : line.tone == .needsYou ? Theme.attentionText
            : line.tone == .quiet ? .secondary : .primary
        return HStack(spacing: Space.lg) {
            head(width: Layout.tabHead)
                .background(alignment: .top) { ring(line.tone) }
            Text(text)
                .font(font)
                .foregroundStyle(ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .motion(Motion.reveal, value: text)
                .background {
                    Text(text).font(font).fixedSize().hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lineWidth = $0 }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            if unread > 0 {
                CountBadge(count: unread, tint: Theme.accent)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { badgeWidth = $0 }
                    .accessibilityHidden(true)
                    .transition(.fadeIn)
            }
        }
        .motion(Motion.pop, value: unread > 0)
    }

    // The ring sits round the face, behind the hat, and breathes while a reply is written.
    private func ring(_ tone: SwarmCoordinatorLine.Tone) -> some View {
        let side = Layout.tabHead + Layout.tabRingGap * 2
        let centre = BobbleheadArt.headCentre.y * Layout.tabHead / BobbleheadArt.headBox.width
        return Breathing(active: tone == .writing) {
            Circle().stroke(tone == .quiet ? Color.clear : tone.session.colour, lineWidth: Layout.tabRing)
        }
        // A coordinator that only waits wears the ring quietly.
        .opacity(tone == .waiting ? SwarmCanvasMetrics.muted : 1)
        .frame(width: side, height: side)
        .offset(y: centre - side / 2)
        .motion(Motion.control, value: tone)
    }
}

// The thread with the coordinator: what the person wrote and what it said back. Posts
// the board woke it with are left out, since the board already shows them. The calls a
// reply made to the board fold into one line over it, since the board shows members
// joining and merging too.
struct SwarmRoomThread: View {
    let swarm: Swarm
    let session: ChatSession
    // The width of the panel the thread lies in. In the whole room its lines keep to a
    // column a person can read.
    let width: CGFloat
    // When a prompt last left the composer, so the bubble it becomes can lift into place.
    var sentAt: Date? = nil
    // How tall the whole thread is, which the folded panel hugs.
    let measured: (CGFloat) -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pinned = true
    @State private var drawn = false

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
        let projectPath = store.workingDirectory(for: session) ?? ""
        let busy = runner.state(sessionID).isBusy
        let last = entries.last?.message
        let prompt = entries.last { $0.message.role == .user }?.id
        let shape = Shape(messages: entries.count, characters: last?.text.count ?? 0,
                          tools: last?.tools.count ?? 0, busy: busy)
        let column = min(width, SwarmCanvasMetrics.thread)
        ScrollViewReader { proxy in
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
                                            availableWidth: column - Space.xl * 2,
                                            arriving: entry.message.isArriving(sentAt: sentAt),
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
                .padding(Space.xl)
                .frame(maxWidth: column, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background {
                    TranscriptScrollObserver(pinnedToBottom: pinned) { pinned = $0 }
                }
                .motion(Motion.reveal, value: shape.messages)
            }
            .defaultScrollAnchor(.bottom)
            .opacity(drawn ? 1 : 0)
            .task(id: sessionID) {
                await store.transcriptReady(sessionID)
                await Task.yield()
                proxy.scrollTo(Self.bottom, anchor: .bottom)
                withAnimation(reduceMotion ? nil : Motion.reveal) { drawn = true }
            }
            // Only a person scrolling unpins the thread. While it is pinned it follows its
            // end as replies grow and as the panel changes height around it.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in
                measured(height)
                if pinned { Task { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, _ in
                if pinned { Task { proxy.scrollTo(Self.bottom, anchor: .bottom) } }
            }
            .onChange(of: shape) { _, _ in
                guard pinned else { return }
                proxy.scrollTo(Self.bottom, anchor: .bottom)
            }
            // A new prompt always goes to the end, even when the person had scrolled back.
            .onChange(of: prompt) {
                pinned = true
                Task { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Thread with the coordinator")
        .accessibilityIdentifier("swarm-room-replies")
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
    let session: ChatSession
    // Whether the coordinator can run at all: its folder is there and its CLI is installed.
    let blocked: Bool
    // Whether the panel takes the whole room, which is where a report has room to be read.
    let whole: Bool
    let minimized: Bool
    let fileDragOver: Bool
    @Binding var composerFocused: Bool
    let readReport: () -> Void
    let sent: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.showExternalNote) private var showExternalNote
    @State private var handingBack = false

    private var sessionID: UUID { swarm.id }

    var body: some View {
        let state = runner.state(sessionID)
        VStack(alignment: .leading, spacing: 0) {
            if swarm.canHandBack {
                result
                    .padding(.horizontal, Space.lg)
                    .padding(.top, Space.lg)
                    .transition(.fadeIn)
            }
            Composer(sessionID: sessionID,
                     agent: session.agent,
                     blocked: blocked,
                     isFocused: $composerFocused,
                     placeholder: placeholder(state),
                     inset: Space.lg,
                     minimumLines: 3,
                     buttonAlignment: .center,
                     onOversizedPaste: { text in
                         guard let attachment = Attachments.fromPastedText(text) else { return }
                         runner.composer.attach([attachment], to: sessionID)
                         composerFocused = true
                     },
                     onRecallUp: { runner.recallEarlier(sessionID) },
                     onRecallDown: { runner.recallLater(sessionID) },
                     onSend: sent,
                     // A panel that is put away must not hear the dictation key.
                     dictates: !minimized,
                     fileDragOver: fileDragOver,
                     above: {
                         // The panel shares its height with the thread, so a few rows show
                         // and the rest scroll.
                         SessionQueueStrip(sessionID: sessionID, busy: state.isBusy, blocked: blocked,
                                           maxListHeight: SwarmMetrics.roomQueue) { composerFocused = true }
                     },
                     accessory: { EmptyView() })
                .motion(Motion.reveal, value: runner.queued(sessionID).isEmpty)
        }
        .motion(Motion.reveal, value: swarm.canHandBack)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Write to the coordinator")
        .accessibilityIdentifier("swarm-room-composer")
    }

    private func placeholder(_ state: SessionState) -> String {
        if state.isBusy { return "Tell the coordinator what comes next…" }
        return swarm.coordinator?.stoppedAt != nil ? "Write to the coordinator to set it going…"
            : "Write to the coordinator…"
    }

    // What a finished swarm came to, and the one way its result enters the chat of the
    // session that owns it: the coordinator's report, and Hand back.
    @ViewBuilder private var result: some View {
        let handedBack = swarm.handedBackAt != nil
        let wash = Theme.wash(NSColor(Theme.dotOn), light: SwarmMetrics.postWash.light, dark: SwarmMetrics.postWash.dark)
        VStack(alignment: .leading, spacing: Space.md) {
            if let report = swarm.report {
                // The folded panel is short, so it names the report and the whole room
                // shows it.
                if whole {
                    reportBlock(report)
                        .transition(.fadeIn)
                } else {
                    reportLine(report)
                        .transition(.fadeIn)
                }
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
        .motion(Motion.reveal, value: whole)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Result")
    }

    private func reportLine(_ report: Swarm.Report) -> some View {
        HStack(spacing: Space.sm) {
            Text("Report").capsText().foregroundStyle(Theme.secondaryTextOnWash)
            Text(report.date, format: .dateTime.hour().minute())
                .font(Typography.caption).foregroundStyle(Theme.secondaryTextOnWash)
                .contentTransition(.opacity)
            Spacer(minLength: Space.sm)
            InlineLink(title: "Read report", icon: "doc.text", action: readReport)
                .accessibilityIdentifier("swarm-read-report")
        }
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
