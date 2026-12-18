import SwiftUI
import StationCore

struct SwarmRun: View {
    let swarm: Swarm
    let viewer: Swarm.Member
    let swarms: SwarmStore
    let model: SwarmBandModel
    let playback: SwarmPlayback
    let namespace: Namespace.ID
    let new: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = TransientNote()
    @State private var history = SwarmBandModel.Board()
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
        }, question: runner.question, now: playback.openedAt)
        GeometryReader { geo in
            let seats = SwarmCanvasSeat.team(swarm, members: members, log: log, cursor: playback.cursor)
            let data = SwarmRunData(swarm: swarm, members: members, seats: seats, log: log, playback: playback)
            let wide = geo.size.width > Metrics.stacked
            let panel = playback.panel
            let pending = playback.live ? members.questions.first : nil
            VStack(spacing: 0) {
                banner(data, stacked: !wide)
                if let pending {
                    strip(pending, data: data, stacked: !wide)
                        .id(pending.request.instanceID)
                        .transition(.unfold(reduceMotion: reduceMotion))
                }
                let height = min(Metrics.trackMax, geo.size.height * Metrics.trackShare)
                SwarmTimeline(log: log, seats: seats, playback: playback, namespace: namespace,
                              status: data.liveLabel, finished: swarm.finishedAt,
                              pick: { pick($0, stacked: !wide) },
                              inspect: { inspect($0, in: data.log, stacked: !wide) },
                              result: { showResult(stacked: !wide) })
                    .frame(height: max(Theme.headerHeight * 2, height))
                HStack(spacing: 0) {
                    activity(data, compact: !wide || geo.size.width < Metrics.planner + Metrics.inspector,
                             stacked: !wide)
                    if wide {
                        Hairline(axis: .vertical)
                        SwarmInspector(data: data, end: end, inspect: { inspect($0, in: data.log, stacked: false) })
                            .frame(width: max(Metrics.inspector, geo.size.width * Metrics.inspectorShare))
                    }
                }
            }
            .disabled(panel != nil)
            .accessibilityHidden(panel != nil)
            .focusable(panel == nil)
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .space]) { key in
                guard !menus.isOpen, dialogs.current == nil, panel == nil, !playback.searching,
                      key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else { return .ignored }
                if key.key == .space {
                    if !focused { return .ignored }
                    if playback.playing { playback.playing = false }
                    else { playback.seek(playback.live ? 0 : data.index + 1, in: log, automatic: true) }
                } else {
                    playback.seek(data.index + (key.key == .leftArrow ? -1 : 1), in: log)
                }
                return .handled
            }
            .overlay {
                if let panel {
                    floating(panel, data: data, size: geo.size)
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
        .onAppear { focused = true }
        .onChange(of: reduceMotion) { _, _ in playback.flight = nil }
        .onChange(of: swarm.isFinished) { _, done in
            if done { bursts += 1 }
        }
        .task(id: playback.flight) {
            guard playback.flight != nil else { return }
            try? await Task.sleep(for: .seconds(Motion.ringDuration))
            if !Task.isCancelled { playback.flight = nil }
        }
        .onChange(of: log.events.map(\.id), initial: true) { _, ids in
            if let selected = playback.selection, !ids.contains(selected) { playback.selection = nil }
            if let cursor = playback.cursor, !ids.contains(cursor) {
                playback.cursor = nil
                playback.playing = false
            }
        }
        .onChange(of: playback.panel) { _, panel in
            if panel != nil { playback.playing = false }
        }
        .task(id: playback.playing ? playback.cursor : nil) {
            guard playback.playing else { return }
            let index = log.index(of: playback.cursor)
            let delay = log.events[index].post == nil ? Motion.doneHold : Motion.replayBeat
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, playback.playing else { return }
            playback.seek(index + 1, in: log, automatic: true)
        }
    }

    private func activity(_ data: SwarmRunData, compact: Bool, stacked: Bool) -> some View {
        SwarmActivityList(data: data, compact: compact,
                          inspect: { inspect($0, in: data.log, stacked: stacked) })
    }

    private func pick(_ member: String, stacked: Bool) {
        playback.pick(member)
        if stacked && playback.member != nil { playback.panel = .inspect }
        AccessibilityNotification.Announcement(playback.member.map { "Activity for @\($0)" } ?? "All activity").post()
    }

    private func inspect(_ event: SwarmActivity.Event, in log: SwarmActivity, stacked: Bool) {
        playback.inspect(event, in: log)
        playback.panel = stacked ? .inspect : nil
    }

    private func showResult(stacked: Bool) {
        playback.clear()
        playback.cursor = nil
        playback.panel = stacked ? .result : nil
    }

    // The request that waits on the person, said once across the pane. A plain approval
    // is answered here. A question or a plan needs reading first, so it opens in full.
    private func strip(_ ask: SwarmBandMembers.Question, data: SwarmRunData, stacked: Bool) -> some View {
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
                            inspect(event, in: data.log, stacked: stacked)
                        }
                    }
                    .accessibilityIdentifier("swarm-strip-review")
                }
            }
        }
        .accessibilityIdentifier("swarm-decision-strip")
    }

    // One chip for each worker's branch. They give up their words, then the row itself,
    // before the title or a command is pushed out of the banner.
    private func trackers(_ data: SwarmRunData, compact: Bool, stacked: Bool) -> some View {
        HStack(spacing: Space.sm) {
            ForEach(data.seats.filter { $0.role == .worker }) { seat in
                let stage = data.swarm.member(named: seat.id).map { data.log.stage(of: $0, through: data.index) }
                    ?? .notJoined
                BranchTracker(name: seat.name, stage: stage.title, reached: stage.rawValue, tint: seat.tint,
                              selected: playback.member == seat.id, compact: compact,
                              pick: { pick(seat.id, stacked: stacked) }) {
                    seat.head(ControlHeight.md)
                }
                .appTooltip(compact ? "\(seat.name), \(stage.title)" : nil)
                .accessibilityIdentifier("swarm-tracker-\(seat.id)")
            }
        }
    }

    private func banner(_ data: SwarmRunData, stacked: Bool) -> some View {
        let lead = store.session(swarm.id)
        let state = playback.live ? data.runState : "Replay"
        let requests = data.members.questions
        let switcher = switcher(lead: lead)
        let mark = switcher.markLabel
        return HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        Text(swarm.title).font(Typography.display).lineLimit(1)
                        if mark != nil {
                            Circle()
                                .fill(Theme.attention)
                                .frame(width: Space.sm, height: Space.sm)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                                .accessibilityHidden(true)
                        }
                        MenuChevron()
                    }
                    .contentShape(Rectangle())
                    .hoverLift()
                    .motion(mark == nil ? Motion.leave : Motion.pop, value: mark)
                    .appMenu(showsFocusRing: true) {
                        // Read again on open, so each row says how its run is doing now.
                        self.switcher(lead: lead).entries(select: { id in
                            guard swarms.swarm(id) != nil else { return }
                            swarms.pendingBoard = id
                            store.selectSession(id)
                        }, new: new)
                    }
                    .appTooltip(mark)
                    .accessibilityLabel("Switch swarm, \(swarm.title)\(mark.map { ". \($0)" } ?? "")")
                    .accessibilityIdentifier("swarm-switcher")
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
            ViewThatFits(in: .horizontal) {
                trackers(data, compact: false, stacked: stacked)
                trackers(data, compact: true, stacked: stacked)
                Color.clear.frame(width: 0, height: 0)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Branches")
            // The strip answers a request while the run is live. In replay it is the way back.
            if !requests.isEmpty && !playback.live {
                ActionButton(title: counted(requests.count, "request"), tone: .attentionOutlined,
                             icon: "exclamationmark.shield") {
                    if let event = data.log.events.first(where: { $0.request != nil }) {
                        playback.cursor = nil
                        playback.inspect(event, in: data.log)
                        playback.panel = .inspect
                    }
                }
                .accessibilityIdentifier("swarm-review")
            }
            if playback.live {
                if swarm.isFinished {
                    ActionButton(title: "Result", tone: .outlined, icon: "flag") { showResult(stacked: stacked) }
                } else if data.members.showsCommands {
                    if swarm.mergesHeld == true || swarm.coordinator?.stoppedAt != nil {
                        ActionButton(title: "Resume", tone: .outlined, icon: "play.fill") {
                            if swarms.resume(swarm.id) {
                                note.show("Asked the coordinator to resume", icon: "play.fill")
                            } else {
                                dialogs.show(.notice("Could not resume", message: "Check the coordinator's session."))
                            }
                        }
                        .appTooltip("Ask the coordinator to continue. This grants no permissions.")
                    }
                    if data.members.canStop {
                        GlyphButton(icon: "pause.fill", side: ControlHeight.lg, circular: true, raised: true) {
                            dialogs.show(.confirm("Stop all turns?", message: "The board, worktrees and merged changes stay here. Resume asks the coordinator to pick up where the team stopped.",
                                                  action: "Stop turns", kind: .primary) {
                                let stopped = swarms.stopAll(swarm.id)
                                note.show("Stopped \(counted(stopped, "turn"))", icon: "pause.fill")
                            })
                        }
                        .appTooltip("Stop all turns").accessibilityLabel("Stop all turns")
                    }
                }
            }
            GlyphButton(icon: "ellipsis", side: ControlHeight.lg, circular: true, raised: true)
                .appMenu(showsFocusRing: true) { options(data) }
                .appTooltip("Swarm options").accessibilityLabel("Swarm options")
        }
        .padding(.horizontal, Space.pane)
        .padding(.vertical, Space.xl)
        .motion(Motion.control, value: state)
        .motion(Motion.pop, value: requests.count)
    }

    private func switcher(lead: ChatSession?) -> SwarmRunSwitcher {
        SwarmRunSwitcher(current: swarm.id,
                         swarms: swarms.swarms.filter { store.session($0.id)?.containerID == lead?.containerID },
                         state: swarms.state, question: runner.question)
    }

    private func options(_ data: SwarmRunData) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("View brief", icon: "doc.text") { playback.panel = .brief },
            .item("Team", icon: "person.2") { playback.panel = .team },
            .item("File changes", icon: "plus.forwardslash.minus") { playback.panel = .changes },
            .item("Board history", icon: "text.bubble") {
                history = .init(row: data.selection?.id, member: playback.member)
                playback.panel = .history
            },
            .item("Replay from start", icon: "backward.end") { playback.seek(0, in: data.log, automatic: true) }
        ]
        if swarm.isFinished {
            entries.append(.item("View result", icon: "flag") { playback.panel = .result })
        }
        if data.members.showsCommands {
            entries += [.separator, .item("End swarm…", icon: "trash", iconTint: Theme.deletion) {
                end()
            }]
        }
        return entries
    }

    private func end() {
        playback.playing = false
        SwarmActions.confirmEnd(swarm, sessionID: viewer.sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(nil) }, failed: { model.cancelEnding() })
    }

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
                    SwarmBoard(sessionID: viewer.sessionID, request: history, maxHeight: height, show: { row in
                        history = .init(row: row, serial: history.serial + 1)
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
                    SwarmInspector(data: data, panel: panel, close: close, end: end) { event in
                        playback.inspect(event, in: data.log)
                        playback.panel = .inspect
                    }
                    .frame(width: min(width, FormMetrics.sheetWidth), height: height)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
                    .floatingCard(cornerRadius: Radius.floating)
                }
            }
            .focusBoundary(active: !menus.isOpen && dialogs.current == nil)
        }
    }
}

struct SwarmRunData {
    let swarm: Swarm
    let members: SwarmBandMembers
    let seats: [SwarmCanvasSeat]
    let log: SwarmActivity
    let playback: SwarmPlayback

    @MainActor var index: Int { log.index(of: playback.cursor) }
    @MainActor var selection: SwarmActivity.Event? { playback.chosen(in: log) }
    // A finished run with nothing picked shows what it came to in place of an event.
    @MainActor var resultInPlace: Bool {
        swarm.isFinished && playback.live && playback.selection == nil && playback.member == nil
    }
    var liveLabel: String {
        if swarm.isFinished { return "End" }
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
