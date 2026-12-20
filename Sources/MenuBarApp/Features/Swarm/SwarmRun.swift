import SwiftUI
import StationCore

// A swarm's run: the weave first, then Activity under it across the whole width. A room
// leads with the band of the swarm's track, keeps the weave over every page the track
// opens, and floats the talk with the coordinator over all of it.
struct SwarmRun<Side: View>: View {
    let swarm: Swarm
    let viewer: Swarm.Member
    let swarms: SwarmStore
    let model: SwarmBandModel
    let playback: SwarmPlayback
    let namespace: Namespace.ID
    // A room's rail names the swarm and holds its commands, so the room has no banner.
    var showsBanner = true
    // The person is writing, so the keys belong to the text.
    var typing = false
    var viewInChat: (() -> Void)? = nil
    // What floats over the run, told how much room the run has.
    @ViewBuilder let side: (_ workspace: CGSize) -> Side

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = TransientNote()
    @State private var bursts = 0
    @FocusState private var focused: Bool
    private typealias Metrics = SwarmCanvasMetrics

    var body: some View {
        let members = SwarmBandMembers(swarm, viewer: viewer, picked: nil,
                                       state: swarms.state, question: runner.question) { member in
            SwarmFace(member, session: store.session(member.sessionID), avatars: settings.agentAvatars)
        }
        let log = SwarmActivity(swarm, messages: store.messages, path: { id in
            store.session(id).flatMap { store.workingDirectory(for: $0) } ?? ""
        }, question: runner.question, now: playback.now)
        GeometryReader { geo in
            let seats = SwarmCanvasSeat.team(swarm, members: members, log: log, cursor: playback.cursor)
            let data = SwarmRunData(swarm: swarm, members: members, seats: seats, log: log, playback: playback)
            let compact = geo.size.width < Metrics.compact
            let panel = playback.panel
            // With no banner to lead back to a request, the strip stays through a replay.
            let pending = playback.live || !showsBanner ? members.questions.first : nil
            VStack(spacing: 0) {
                if showsBanner {
                    banner(data)
                } else {
                    SwarmTrackBand(data: data, swarms: swarms, viewInChat: viewInChat)
                }
                if let pending {
                    strip(pending, data: data)
                        .id(pending.request.instanceID)
                        .transition(.unfold(reduceMotion: reduceMotion))
                }
                activityPane(data, size: geo.size, compact: compact)
            }
            .overlay {
                if let panel {
                    Group {
                        if showsBanner {
                            floating(panel, data: data, size: geo.size)
                        } else {
                            hanging(panel, data: data, size: geo.size)
                        }
                    }
                    .transition(.popover(reduceMotion: reduceMotion))
                }
            }
            .overlay {
                if bursts > 0, !reduceMotion {
                    Confetti(origin: CGPoint(x: geo.size.width / 2, y: Theme.headerHeight * 2))
                        .id(bursts)
                }
            }
            .motion(panel == nil ? Motion.leave : Motion.reveal, value: panel)
            .motion(pending == nil ? Motion.leave : Motion.reveal, value: pending?.request.instanceID)
            .headerNote(note, top: Space.md, trailing: Space.pane)
        }
        // A room's playback is replaced as the room opens, after the first load has already
        // gone to the old one, so the review it holds is part of what the load is for.
        .task(id: ReviewLoad(review: ObjectIdentifier(playback.review), request: reviewRequest)) {
            guard let request = reviewRequest else { return }
            await playback.review.load(request)
        }
        .onChange(of: swarm.canHandBack) { _, ready in
            playback.followSwarm()
            if ready {
                playback.clear()
                playback.cursor = nil
            }
        }
        .onChange(of: swarm.report) { _, report in
            if swarm.canHandBack, report != nil { playback.followSwarm() }
        }
        .onChange(of: reduceMotion) { _, _ in playback.flight = nil }
        .task(id: running) {
            while running {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                playback.now = Date()
            }
        }
        // A board cheers when its team stands down. A room saves it for the moment the
        // result reaches the chat.
        .onChange(of: swarm.isFinished) { _, done in
            if done, showsBanner { bursts += 1 }
        }
        .onChange(of: swarm.handedBackAt != nil) { _, done in
            if done, !showsBanner { bursts += 1 }
        }
        .task(id: playback.flight) {
            guard playback.flight != nil else { return }
            try? await Task.sleep(for: .seconds(Motion.ringDuration))
            if !Task.isCancelled { playback.flight = nil }
        }
        .onChange(of: log.events.map(\.id), initial: true) { _, ids in
            if let selected = playback.selection, !ids.contains(selected) { playback.selection = nil }
            if let cursor = playback.cursor, !ids.contains(cursor) { playback.cursor = nil }
        }
    }

    private var reviewRequest: SwarmReview.Request? {
        guard !showsBanner, swarm.canHandBack, let lead = store.session(swarm.id),
              let host = store.session(swarm.owner) else { return nil }
        return SwarmReview.Request(pairs: swarms.pairs(worker: lead, coordinator: host),
                                   saved: swarm.handBackRanges, delivered: swarm.handedBackAt != nil,
                                   busy: swarms.isAtWork(swarm) || runner.isBusy(host.id),
                                   refresh: playback.review.refresh)
    }

    private func activityPane(_ data: SwarmRunData, size: CGSize, compact: Bool) -> some View {
        let log = data.log
        let panel = playback.panel
        // A board has one page. A room turns between the pages of its track.
        let page = showsBanner ? SwarmPlayback.Page.run : playback.page(for: swarm)
        return VStack(spacing: 0) {
            // The weave shows a few lanes and scrolls the rest, so the page under it
            // keeps most of the pane whatever the size of the team.
            let lanes = CGFloat(min(max(1, data.seats.count), Metrics.lanesShown))
            SwarmTimeline(log: log, seats: data.seats, playback: playback, namespace: namespace,
                          status: showsBanner ? data.liveLabel : data.runLabel, finished: swarm.finishedAt,
                          pick: pick,
                          inspect: { reveal($0, in: log) },
                          result: showResult,
                          ends: showsBanner ? nil : .init(ready: swarm.canHandBack,
                                                          delivered: swarm.handedBackAt != nil,
                                                          merge: { show(.diff(), data) },
                                                          chat: { chat(data) }))
                .frame(height: min(Theme.subHeaderHeight + Metrics.lane * lanes,
                                   max(Theme.subHeaderHeight + Metrics.lane * 2, size.height * Metrics.weaveShare)))
            // The old page goes at once and the new one moves in from the side of the
            // track its stop lies on.
            ZStack {
                Group {
                    switch page {
                    case .brief: SwarmBriefPage(data: data)
                    case .team: SwarmTeamPage(data: data, swarms: swarms, pick: pick)
                    case .run: activity(data, compact: compact)
                    case .handover: SwarmHandover(data: data, swarms: swarms, end: end)
                    }
                }
                .id(page)
                .transition(.stepPage(forward: playback.pageForward, reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // A room's panel hangs from the rail and leaves the room in use behind it.
        .disabled(panel != nil && showsBanner)
        .accessibilityHidden(panel != nil && showsBanner)
        .focusable(panel == nil)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
            guard !menus.isOpen, dialogs.current == nil, panel == nil, !playback.searching, !typing,
                  key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .ignored }
            switch key.key {
            case .upArrow, .downArrow:
                // The rows belong to the run, so the other pages keep the keys to scroll.
                guard page == .run else { return .ignored }
                let rows = data.visible
                guard !rows.isEmpty else { return .ignored }
                let step = key.key == .downArrow ? 1 : -1
                let next = rows.firstIndex { $0.id == playback.selection }
                    .map { min(max($0 + step, 0), rows.count - 1) } ?? 0
                if rows[next].id != playback.selection { reveal(rows[next], in: log) }
            default:
                playback.seek(data.index + (key.key == .leftArrow ? -1 : 1), in: log)
            }
            return .handled
        }
        .overlay(alignment: .bottom) { side(size) }
        .onAppear { focused = !typing }
    }

    // A stopped or finished run has a fixed end, so only an open one needs the clock.
    private var running: Bool { !swarm.canHandBack && swarm.coordinator?.stoppedAt == nil }

    private func activity(_ data: SwarmRunData, compact: Bool) -> some View {
        // Under a floating conversation the list keeps room at its end, so its last row
        // scrolls clear of the small tab.
        SwarmActivityList(data: data, compact: compact,
                          endRoom: Side.self == EmptyView.self ? Space.xl : FloatingConversationLayout.minimizedListGutter,
                          inspect: { reveal($0, in: data.log) })
    }

    private func pick(_ member: String) {
        playback.pick(member)
        AccessibilityNotification.Announcement(playback.member.map { "Activity for @\($0)" } ?? "All activity").post()
    }

    // A mark on the weave opens its row, and closes it when it is the one already open.
    // The row is on the run's page, so a room turns to it.
    private func reveal(_ event: SwarmActivity.Event, in log: SwarmActivity) {
        if playback.selection == event.id, showsBanner || playback.page(for: swarm) == .run {
            playback.toggle(event, in: log)
        } else {
            if !showsBanner { playback.showRun() }
            playback.inspect(event, in: log)
        }
        playback.panel = nil
    }

    // What the swarm came to: a panel over a board, and the Handover page in a room.
    private func showResult() {
        playback.clear()
        playback.cursor = nil
        if !showsBanner, swarm.canHandBack { playback.followSwarm() } else { playback.panel = .result }
    }

    private func show(_ evidence: SwarmEvidence, _ data: SwarmRunData) {
        evidence.show(data, in: dialogs, settings: settings)
    }

    // The chat's hub leads to the handover's line once there is one, and until then
    // shows what the chat will be given.
    private func chat(_ data: SwarmRunData) {
        if swarm.handedBackAt != nil, let viewInChat { viewInChat() } else { show(.chat, data) }
    }

    // The request that waits on the person, said once across the pane. A plain approval
    // is answered here. A question or a plan needs reading first, so it opens in full.
    private func strip(_ ask: SwarmBandMembers.Question, data: SwarmRunData) -> some View {
        let request = ask.request
        let name = ask.head.member.name
        let others = data.members.questions.count - 1
        let plain = !request.isQuestion && !request.isPlanApproval
        let what = request.isQuestion ? "has a question" : request.isPlanApproval ? "has a plan to approve" : "needs approval"
        let detail = request.isQuestion ? request.questions.first?.text ?? request.title : request.title
        let answer: (PermissionAnswer) -> Void = { answer in
            let session = ask.head.member.sessionID
            guard runner.question(session)?.instanceID == request.instanceID else { return }
            runner.answer(request, with: answer, sessionID: session)
            playback.clear()
        }
        return DecisionStrip(title: "@\(name) \(what)",
                             detail: others > 0 ? "\(detail) · +\(others) more" : detail,
                             code: plain && !request.subject.isBlank ? request.subject : nil,
                             note: plain ? "Deny holds merges until you resume." : nil) {
            data.seats.first { $0.id == name }?.head(ControlHeight.md)
        } actions: {
            HStack(spacing: Space.sm) {
                if plain {
                    ActionButton(title: "Deny", tone: .outlined) { answer(.deny) }
                        .accessibilityIdentifier("swarm-strip-deny")
                    ActionButton(title: "Allow once", tone: .attention) { answer(.allowOnce) }
                        .accessibilityIdentifier("swarm-strip-allow")
                } else {
                    ActionButton(title: "Review", tone: .attention, trailingIcon: "arrow.right") {
                        if let event = data.log.events.first(where: { $0.id == request.instanceID.uuidString }) {
                            reveal(event, in: data.log)
                        }
                    }
                    .accessibilityIdentifier("swarm-strip-review")
                }
            }
        }
        .accessibilityIdentifier("swarm-decision-strip")
    }

    // The head of a board opened from a member's chat, which has no rail: the swarm, how
    // it stands and what it can be told to do.
    private func banner(_ data: SwarmRunData) -> some View {
        let lead = store.session(swarm.id)
        let state = playback.live ? data.runState : "Replay"
        let requests = data.members.questions
        return HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    Text(swarm.label).font(Typography.display).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .appTooltip(swarm.title)
                    MonoChip(text: state, tint: swarm.mergesHeld == true ? Theme.attentionText : Theme.accent, mono: false)
                        .fixedSize()
                        .contentTransition(.opacity)
                }
                HStack(spacing: Space.lg) {
                    if let lead { SwarmLocation(session: lead) }
                    if let total = data.totals {
                        Button { playback.panel = .changes } label: {
                            DiffPair(added: total.added, removed: total.removed)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverLift()
                        .appTooltip("View file changes")
                        .accessibilityLabel("View file changes, \(total.added) added, \(total.removed) removed")
                    }
                }
            }
            .layoutPriority(1)
            Spacer(minLength: Space.md)
            // The strip answers a request while the run is live. In replay it is the way back.
            if !requests.isEmpty && !playback.live {
                ActionButton(title: counted(requests.count, "request"), tone: .attentionOutlined,
                             icon: "exclamationmark.shield") {
                    if let event = data.log.events.first(where: { $0.request != nil }) {
                        playback.cursor = nil
                        reveal(event, in: data.log)
                    }
                }
                .accessibilityIdentifier("swarm-review")
            }
            if playback.live && swarm.isFinished {
                ActionButton(title: "Result", tone: .outlined, icon: "flag", action: showResult)
            }
            SwarmCommands(swarm: swarm, sessionID: viewer.sessionID, playback: playback, model: model,
                          commands: data.members.showsCommands) { text, icon in note.show(text, icon: icon) }
        }
        .padding(.horizontal, Space.pane)
        .padding(.vertical, Space.xl)
        .motion(Motion.control, value: state)
        .motion(Motion.pop, value: requests.count)
    }

    private func end() {
        SwarmActions.confirmEnd(swarm, sessionID: viewer.sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(nil) }, failed: { model.cancelEnding() })
    }

    // A panel over a board opened from a member's chat: a card in the middle, with the
    // board set back behind it.
    private func floating(_ panel: SwarmPlayback.Panel, data: SwarmRunData, size: CGSize) -> some View {
        let height = max(0, size.height - Space.pane * 2)
        let width = max(0, size.width - Space.lg * 2)
        let close = { playback.panel = nil }
        return ZStack {
            Theme.background.opacity(0.75).contentShape(Rectangle()).onTapGesture(perform: close)
                .accessibilityHidden(true)
            Group {
                switch panel {
                case .history:
                    SwarmBoard(sessionID: viewer.sessionID, request: playback.history, maxHeight: height, show: { row in
                        playback.history = .init(row: row, serial: playback.history.serial + 1)
                    }, close: close)
                    .frame(width: min(SwarmMetrics.boardWidth, width))
                case .team:
                    SwarmTeam(members: data.members, maxHeight: height, pick: { name in
                        playback.clear()
                        playback.pick(name)
                        playback.panel = .inspect
                    }, close: close)
                    .frame(width: min(SwarmMetrics.teamWidth, width))
                default:
                    SwarmInspector(data: data, panel: panel, close: close, end: end) { reveal($0, in: data.log) }
                    .frame(width: min(width, FormMetrics.sheetWidth), height: height)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                    .floatingCard(cornerRadius: Radius.floating)
                }
            }
            .focusBoundary(active: !menus.isOpen && dialogs.current == nil)
        }
    }

    // A panel in a room: it hangs from the rail under the tools that open it and is as
    // tall as what it holds, so the room stays readable behind it. Nothing is laid over
    // the room, so a press outside the panel closes it and still lands where it was aimed.
    private func hanging(_ panel: SwarmPlayback.Panel, data: SwarmRunData, size: CGSize) -> some View {
        let height = max(0, size.height - Space.md - Space.pane)
        let width = max(0, size.width - Space.lg * 2)
        let close = { playback.panel = nil }
        return Group {
            switch panel {
            case .history:
                SwarmBoard(sessionID: viewer.sessionID, request: playback.history, maxHeight: height, show: { row in
                    playback.history = .init(row: row, serial: playback.history.serial + 1)
                }, close: close)
                .frame(width: min(SwarmMetrics.boardWidth, width))
            default:
                SwarmInspector(data: data, panel: panel, close: close, end: end, hugs: height) {
                    reveal($0, in: data.log)
                }
                .frame(width: min(width, panel == .changes ? FormMetrics.sheetWidth : SwarmMetrics.boardWidth))
                .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                .floatingCard(cornerRadius: Radius.floating)
            }
        }
        // One view swaps for another from the side its tool lies on.
        .id(panel)
        .transition(.stepPage(forward: playback.panelForward, reduceMotion: reduceMotion))
        .focusBoundary(active: !menus.isOpen && dialogs.current == nil)
        .clickAway(playback.panelZone) {
            // A press in a menu or a dialog is not a press on the room.
            if !menus.isOpen, dialogs.current == nil { close() }
        }
        .padding(.top, Space.md)
        .padding(.trailing, Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

private struct ReviewLoad: Equatable {
    let review: ObjectIdentifier
    let request: SwarmReview.Request?
}

extension SwarmRun where Side == EmptyView {
    init(swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore, model: SwarmBandModel,
         playback: SwarmPlayback, namespace: Namespace.ID) {
        self.init(swarm: swarm, viewer: viewer, swarms: swarms, model: model, playback: playback,
                  namespace: namespace) { _ in EmptyView() }
    }
}

struct SwarmRunData {
    let swarm: Swarm
    let members: SwarmBandMembers
    let seats: [SwarmCanvasSeat]
    let log: SwarmActivity
    let playback: SwarmPlayback

    @MainActor var index: Int { log.index(of: playback.cursor) }
    // The row the person opened.
    @MainActor var opened: SwarmActivity.Event? { playback.opened(in: log) }
    // The rows of the log as filtered and searched, newest first. Picking a member dims
    // the other rows and leaves them in place.
    @MainActor var visible: [SwarmActivity.Event] {
        log.visible(through: index, member: nil, filter: playback.filter, query: playback.query)
    }
    var liveLabel: String {
        if swarm.isFinished { return "End" }
        return swarm.coordinator?.stoppedAt != nil ? "Stopped" : "Live"
    }

    // How the run stands, said beside the clock of a room's weave.
    var runLabel: String {
        if swarm.isFinished || swarm.canHandBack { return "Finished" }
        return swarm.coordinator?.stoppedAt != nil ? "Stopped" : "Live"
    }

    var runState: String {
        if swarm.isFinished { return "Finished" }
        if swarm.mergesHeld == true { return "Merges on hold" }
        if swarm.coordinator?.stoppedAt != nil { return "Stopped" }
        return members.working > 0 || !members.questions.isEmpty ? "Running" : "Waiting"
    }

    @MainActor var totals: (added: Int, removed: Int)? {
        if playback.live, swarm.isFinished, let merge = swarm.mergedTotal { return (merge.added, merge.removed) }
        return log.totals(through: index)
    }
}
