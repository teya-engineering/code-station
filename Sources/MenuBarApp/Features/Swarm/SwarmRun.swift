import SwiftUI
import StationCore

struct SwarmRun: View {
    let swarm: Swarm
    let viewer: Swarm.Member
    let swarms: SwarmStore
    let model: SwarmBandModel
    let playback: SwarmPlayback
    let namespace: Namespace.ID
    let map: Bool
    let new: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = TransientNote()
    @State private var history = SwarmBandModel.Board()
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
            Group {
                if map && wide {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            banner(data)
                            teamMap(data)
                        }
                        Hairline(axis: .vertical)
                        activity(data, compact: true, stacked: false)
                            .frame(width: min(Metrics.side, max(Metrics.inspector, geo.size.width / 3)))
                    }
                    .transition(.headerPage(reduceMotion: reduceMotion))
                } else {
                    VStack(spacing: 0) {
                        banner(data)
                        let height = min(Metrics.trackMax, geo.size.height * Metrics.trackShare)
                        if map {
                            teamMap(data, stacked: true).frame(height: max(height, Metrics.mapMin))
                        } else {
                            SwarmTimeline(log: log, seats: seats, playback: playback, namespace: namespace,
                                          status: data.liveLabel, pick: { pick($0, stacked: !wide) },
                                          inspect: { inspect($0, in: data.log, stacked: !wide) })
                                .frame(height: max(Theme.headerHeight * 2, height))
                        }
                        HStack(spacing: 0) {
                            activity(data, compact: !wide || geo.size.width < Metrics.planner + Metrics.inspector,
                                     stacked: !wide)
                            if wide {
                                Hairline(axis: .vertical)
                                SwarmInspector(data: data, inspect: { inspect($0, in: data.log, stacked: false) })
                                    .frame(width: max(Metrics.inspector, geo.size.width * Metrics.inspectorShare))
                            }
                        }
                    }
                    .transition(.headerPage(reduceMotion: reduceMotion))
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
            .motion(panel == nil ? Motion.leave : Motion.reveal, value: panel)
            .headerNote(note, top: Space.md, trailing: Space.pane)
        }
        .onAppear { focused = true }
        .onChange(of: reduceMotion) { _, _ in playback.flight = nil }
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

    private func teamMap(_ data: SwarmRunData, stacked: Bool = false) -> some View {
        VStack(spacing: 0) {
            SwarmTeamMap(seats: data.seats, namespace: namespace, playback: playback,
                         routes: data.log.routes.filter { data.log.index(of: $0.id) <= data.index },
                         chosen: data.selection?.id, pick: { pick($0, stacked: stacked) },
                         inspect: { inspect($0, in: data.log, stacked: stacked) })
            SwarmMapTransport(log: data.log, playback: playback, seats: data.seats, status: data.liveLabel)
        }
    }

    private func activity(_ data: SwarmRunData, compact: Bool, stacked: Bool) -> some View {
        SwarmActivityList(data: data, compact: compact, inline: map && !stacked,
                          inspect: { inspect($0, in: data.log, stacked: stacked) })
    }

    private func pick(_ member: String, stacked: Bool) {
        playback.pick(member)
        if stacked && playback.member != nil { playback.panel = .inspect }
        AccessibilityNotification.Announcement(playback.member.map { "Activity for @\($0)" } ?? "All activity").post()
    }

    private func inspect(_ event: SwarmActivity.Event, in log: SwarmActivity, stacked: Bool) {
        playback.inspect(event, in: log)
        playback.panel = stacked || (map && event.request != nil) ? .inspect : nil
    }

    private func banner(_ data: SwarmRunData) -> some View {
        let lead = store.session(swarm.id)
        let state = playback.live ? data.runState : "Replay"
        let requests = data.members.questions
        return HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(spacing: Space.md) {
                    HStack(spacing: Space.sm) {
                        Text(swarm.title).font(Typography.display).lineLimit(1)
                        MenuChevron()
                    }
                    .contentShape(Rectangle())
                    .hoverLift()
                    .appMenu(showsFocusRing: true) {
                        let runs = swarms.swarms.filter {
                            store.session($0.id)?.containerID == lead?.containerID
                        }
                        return [.heading("Swarms")] + runs.map { run in
                            .item(run.title, icon: "point.3.connected.trianglepath.dotted", checked: run.id == swarm.id) {
                                guard run.id != swarm.id, swarms.swarm(run.id) != nil else { return }
                                swarms.pendingBoard = run.id
                                store.selectSession(run.id)
                            }
                        } + [.separator, .item("New swarm", icon: "plus", action: new)]
                    }
                    .accessibilityLabel("Switch swarm, \(swarm.title)")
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
            Spacer(minLength: 0)
            if !requests.isEmpty {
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
                    ActionButton(title: "Result", tone: .outlined, icon: "flag") { playback.panel = .result }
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
