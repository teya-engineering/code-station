import SwiftUI
import StationCore

struct SwarmInspector: View {
    let data: SwarmRunData
    var panel: SwarmPlayback.Panel = .inspect
    var close: (() -> Void)? = nil
    var end: (() -> Void)? = nil
    let inspect: (SwarmActivity.Event) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        switch panel {
        case .result: return "Swarm result"
        case .brief: return "Swarm brief"
        case .changes: return "File changes"
        case .team, .history: return "Board"
        case .inspect:
            if data.resultInPlace { return "Swarm result" }
            switch data.selection?.content {
            case .message: return "Board message"
            case .request(let request): return request.isQuestion ? "Question" : "Approval required"
            case .change(let change) where change.kind == .merged: return "Merge details"
            case nil: return data.playback.member == nil ? "Activity" : "Team member"
            default: return "Action details"
            }
        }
    }

    var body: some View {
        let event = data.resultInPlace ? nil : data.selection
        let subject = data.resultInPlace ? "result" : event?.id ?? data.playback.member
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(title).font(Typography.title).accessibilityAddTraits(.isHeader)
                    .contentTransition(.opacity)
                Spacer(minLength: Space.sm)
                if panel == .inspect, let event {
                    let index = data.log.index(of: event.id)
                    GlyphButton(icon: "backward.end", side: ControlHeight.sm) {
                        if index > 0 { inspect(data.log.events[index - 1]) }
                    }
                    .disabled(index == 0)
                    .appTooltip("Earlier event").accessibilityLabel("Earlier event")
                    GlyphButton(icon: "forward.end", side: ControlHeight.sm) {
                        if index < data.index { inspect(data.log.events[index + 1]) }
                    }
                    .disabled(index >= data.index)
                    .appTooltip("Later event").accessibilityLabel("Later event")
                }
                if let close {
                    GlyphButton(icon: "xmark", action: close)
                        .appTooltip("Close").accessibilityLabel("Close")
                }
            }
            .padding(.horizontal, Space.pane)
            .headerBand(height: Theme.subHeaderHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    switch panel {
                    case .inspect:
                        if data.resultInPlace {
                            result
                        } else if let event {
                            HStack(spacing: Space.sm) {
                                SwarmByline(event: event, seat: data.seats.first { $0.id == event.from })
                                Spacer(minLength: 0)
                                Text(event.date, format: .dateTime.hour().minute().second())
                                    .font(Typography.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            SwarmEventDetail(data: data, event: event, inspect: inspect)
                        } else if let seat = data.seats.first(where: { $0.id == data.playback.member }) {
                            profile(seat)
                            if let close {
                                ActionButton(title: "View activity", tone: .green, action: close)
                            }
                        } else {
                            PaneMessage(icon: "hand.point.up.left", title: "Nothing picked",
                                        detail: "Pick a ribbon, a post or a member to see it here.")
                        }
                    case .brief:
                        Text(data.swarm.task).textSelection(.enabled)
                        if let session = store.session(data.swarm.id) { SwarmLocation(session: session) }
                        if let brief = store.messages(of: data.swarm.id).last(where: { $0.swarmTask == true }) {
                            if let team = brief.swarmTeam { Text(team).foregroundStyle(.secondary) }
                            ForEach(brief.attachments ?? [], id: \.self) { path in
                                Label((path as NSString).lastPathComponent, systemImage: "paperclip")
                            }
                        }
                    case .changes: changes
                    case .result: result
                    case .team, .history: EmptyView()
                    }
                }
                .font(Typography.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.pane)
                .id(subject)
                .transition(.headerPage(reduceMotion: reduceMotion))
            }
            .motion(Motion.reveal, value: subject)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("swarm-inspector")
    }

    @ViewBuilder private func profile(_ seat: SwarmCanvasSeat) -> some View {
        let events = data.log.events.prefix(data.index + 1).filter { $0.involves(seat.id) }
        let posts = events.compactMap(\.post)
        let branch = data.swarm.member(named: seat.id).flatMap { swarms?.branch(of: $0) }
        HStack(spacing: Space.lg) {
            seat.head(Theme.subHeaderHeight)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(seat.name).font(Typography.title)
                seat.detail
            }
        }
        .arrivesInTurn(0)
        Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.md) {
            GridRow { Text("Role").foregroundStyle(.secondary); Text(seat.role.rawValue.capitalized) }
            GridRow { Text("Agent").foregroundStyle(.secondary); Text(seat.agent.title) }
            if let branch {
                GridRow { Text("Branch").foregroundStyle(.secondary); Text(branch).font(Typography.data) }
            }
            GridRow { Text("Board").foregroundStyle(.secondary); Text(counted(posts.count, "post")) }
        }
        .font(Typography.detail)
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.control))
        .arrivesInTurn(1)
        if let request = events.first(where: { $0.request != nil }) {
            ActionButton(title: "Review request", tone: .attentionOutlined) { inspect(request) }
        }
        if let assignment = seat.role == .coordinator ? data.swarm.task :
            posts.first(where: { $0.kind == .brief && $0.to.contains(seat.id) })?.text {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Assignment").font(Typography.label)
                Text(assignment).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.arrivesInTurn(2)
        }
        if let last = events.last {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Latest activity").font(Typography.label)
                Text(last.label).foregroundStyle(.secondary).textSelection(.enabled)
            }.arrivesInTurn(3)
        }
        if let head = data.members.heads[seat.id], !head.isViewer, head.standing != .stoodDown {
            InlineLink(title: "Open session", icon: "arrow.right") {
                store.selectSession(head.member.sessionID)
            }
        }
    }

    @ViewBuilder private var changes: some View {
        let items = data.log.events.prefix(data.index + 1).filter { event in
            switch event.content {
            case .tool(let tool, _): return ToolUse.editTools.contains(tool.name) || tool.written != nil
            case .change(let change): return change.kind == .merged
            default: return false
            }
        }
        if items.isEmpty {
            PaneMessage(icon: "doc", title: "No file changes yet", detail: "Worker edits will appear here.")
        } else {
            ForEach(items) { event in
                Button { inspect(event) } label: {
                    HStack(spacing: Space.md) {
                        data.seats.first { $0.id == event.from }?.head(ControlHeight.sm)
                        Text("@\(event.from)").font(Typography.label)
                        Text(event.label).lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: Space.xs)
                        if let counts = event.counts { DiffPair(added: counts.added, removed: counts.removed) }
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(Space.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverFill()
            }
        }
    }

    @ViewBuilder private var result: some View {
        if let total = data.swarm.mergedTotal {
            SwarmReceipt(merged: data.members.merged.count, total: total, base: swarms?.baseBranch(of: data.swarm.id))
            ForEach(data.swarm.team) { member in
                if let merged = member.merged {
                    HStack(spacing: Space.md) {
                        data.seats.first { $0.id == member.name }?.head(ControlHeight.sm)
                        Text("@\(member.name)")
                        Spacer(minLength: 0)
                        Text(counted(merged.commits, "commit")).font(Typography.data)
                        DiffPair(added: merged.added, removed: merged.removed)
                    }
                }
            }
            Text("The board stays available until you end the swarm.").foregroundStyle(.secondary)
            FlowRow(spacing: Space.md) {
                if data.members.showsCommands, let end {
                    ActionButton(title: "End swarm…", tone: .caution(marked: true), action: end)
                }
                ActionButton(title: "Replay the run", tone: .outlined, icon: "backward.end") {
                    data.playback.panel = nil
                    data.playback.seek(0, in: data.log, automatic: true)
                }
                ActionButton(title: "View changes", tone: .green) { data.playback.panel = .changes }
            }
        }
    }
}

struct SwarmEventDetail: View {
    let data: SwarmRunData
    let event: SwarmActivity.Event
    let inspect: (SwarmActivity.Event) -> Void
    @Environment(SessionRunner.self) private var runner
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            if event.request == nil {
                Text(event.label).font(Typography.body)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            switch event.content {
            case .start:
                Text(data.swarm.task).textSelection(.enabled)
            case .message(let post):
                message(post)
            case .tool(let tool, let path):
                if tool.startedAt == nil {
                    Text("Only the turn time was recorded.").foregroundStyle(.secondary)
                } else if let duration = tool.duration {
                    Text(Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds])))
                        .foregroundStyle(.secondary)
                }
                if tool.isError {
                    Label("Failed", systemImage: "exclamationmark.circle").foregroundStyle(Theme.warningText)
                } else if tool.isRunning && data.members.heads[event.from]?.standing != .working {
                    Text("No result was recorded.").foregroundStyle(.secondary)
                }
                ToolCallExpandedDetail(tool: tool, projectPath: path,
                                       isRunning: tool.isRunning && data.members.heads[event.from]?.standing == .working)
            case .request(let request):
                if let member = data.swarm.member(named: event.from), let session = store.session(member.sessionID),
                   runner.question(session.id)?.instanceID == request.instanceID, data.playback.live {
                    PermissionCard(request: request, workingDirectories: store.workingDirectories(for: session),
                                   projectPath: store.workingDirectory(for: session) ?? "",
                                   allowTitle: "Allow once", wrapsActions: true) { answer in
                        guard runner.question(session.id)?.instanceID == request.instanceID else { return }
                        runner.answer(request, with: answer, sessionID: session.id)
                        data.playback.clear()
                        data.playback.panel = nil
                    }
                    .id(request.instanceID)
                } else {
                    Text("Go live to review pending requests.").foregroundStyle(.secondary)
                    if !data.playback.live {
                        ActionButton(title: "Go live", tone: .outlined, icon: "dot.radiowaves.left.and.right") {
                            data.playback.playing = false
                            data.playback.cursor = nil
                        }
                    }
                }
            case .decision(let decision):
                if !decision.allowed && data.swarm.mergesHeld == true {
                    Text("Merges are on hold. Resume to ask the team to request access again.")
                        .foregroundStyle(Theme.attentionText)
                }
            case .change(let change):
                if let merge = change.merge {
                    Grid(alignment: .leading, horizontalSpacing: Space.lg, verticalSpacing: Space.md) {
                        GridRow { Text("Branch").foregroundStyle(.secondary); Text("@\(event.from)") }
                        GridRow { Text("Commits").foregroundStyle(.secondary); Text("\(merge.commits)").font(Typography.data) }
                        GridRow {
                            Text("Changes").foregroundStyle(.secondary)
                            DiffPair(added: merge.added, removed: merge.removed)
                        }
                    }
                    .padding(Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.control))
                    if let signOff = data.log.events.prefix(data.log.index(of: event.id)).last(where: {
                        $0.post?.kind == .signOff && $0.involves(event.from)
                    }), let number = signOff.post?.number {
                        InlineLink(title: "Sign-off from @\(signOff.from) · #\(number)") { inspect(signOff) }
                    }
                }
            }
        }
        .font(Typography.detail)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func message(_ post: Swarm.Post) -> some View {
        let following = data.log.following(post, through: data.index)
        Text("Post #\(post.number) on the shared board").foregroundStyle(.secondary)
        Text("@\(post.from) → \(post.to.map { "@" + $0 }.joined(separator: ", "))").font(Typography.data)
            .textSelection(.enabled)
        FlowRow(spacing: Space.md) {
            if let reply = following.message, let number = reply.post?.number {
                InlineLink(title: "Next post from @\(reply.from) · #\(number)") { inspect(reply) }
            }
            InlineLink(title: "Replay handoff", icon: "play.fill") {
                data.playback.inspect(event, in: data.log)
                data.playback.panel = nil
                AccessibilityNotification.Announcement(event.description).post()
            }
        }
        if let action = following.action {
            Button { inspect(action) } label: {
                HStack(spacing: Space.md) {
                    Image(systemName: action.icon)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Next action by @\(action.from)").font(Typography.label)
                        Text(action.label).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                }
                .padding(Space.lg)
                .surface(Theme.sunken, cornerRadius: Radius.control)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverFill()
        }
    }
}
