import SwiftUI
import StationCore

// A panel over the run for what does not belong to one row of the log: the brief, the
// file changes, the result, or one member's card.
struct SwarmInspector: View {
    let data: SwarmRunData
    var panel: SwarmPlayback.Panel = .inspect
    var close: (() -> Void)? = nil
    var end: (() -> Void)? = nil
    // The most height it may take when it hangs as a popover and is as tall as what it
    // holds. Nil for a card that fills the height it is given.
    var hugs: CGFloat? = nil
    // Opens a row of the log in place.
    let inspect: (SwarmActivity.Event) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var seat: SwarmCanvasSeat? { data.seats.first { $0.id == data.playback.member } }

    private var title: String {
        switch panel {
        case .result: "Swarm result"
        case .brief: "Swarm brief"
        case .changes: "File changes"
        case .team, .history: "Board"
        case .inspect: seat != nil ? "Team member" : data.swarm.isFinished ? "Swarm result" : "Activity"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text(title).font(Typography.title).accessibilityAddTraits(.isHeader)
                    .contentTransition(.opacity)
                Spacer(minLength: Space.sm)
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
                        if let seat {
                            profile(seat)
                            if let close {
                                ActionButton(title: "View activity", tone: .green, action: close)
                            }
                        } else if data.swarm.isFinished {
                            result
                        } else {
                            PaneMessage(icon: "hand.point.up.left", title: "Nothing picked",
                                        detail: "Pick a member to see it here.")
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
                .id(seat?.id)
                .transition(.headerPage(reduceMotion: reduceMotion))
            }
            .motion(Motion.reveal, value: seat?.id)
            .frame(maxHeight: hugs.map { max(0, $0 - Theme.subHeaderHeight) })
            .fixedSize(horizontal: false, vertical: hugs != nil)
        }
        .frame(maxWidth: .infinity, maxHeight: hugs == nil ? .infinity : nil)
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
        if data.swarm.host != nil, data.swarm.canHandBack, !data.playback.review.files.isEmpty {
            InlineLink(title: "View diff", icon: "plus.forwardslash.minus") {
                SwarmEvidence.diff().show(data, in: dialogs, settings: settings)
            }
        } else if items.isEmpty {
            PaneMessage(icon: "doc", title: "No file changes yet", detail: "Worker edits will appear here.")
        }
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

    @ViewBuilder private var result: some View {
        if data.swarm.host != nil, data.swarm.canHandBack {
            InlineLink(title: "View handover", icon: "flag") {
                data.playback.showingActivity = false
                close?()
            }
            if let report = data.swarm.report { SwarmReportBody(report: report) }
        }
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
                ActionButton(title: "View changes", tone: .green) { data.playback.panel = .changes }
            }
        }
    }
}

// What an open row of the log holds: the whole post, a command and what it printed, or
// what a merge came to, and under it when it happened on the wall clock.
struct SwarmEventDetail: View {
    let data: SwarmRunData
    let event: SwarmActivity.Event
    let inspect: (SwarmActivity.Event) -> Void
    @Environment(SessionRunner.self) private var runner
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            switch event.content {
            case .start:
                Text(data.swarm.task).font(Typography.body)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            case .message(let post):
                message(post)
            case .tool(let tool, let path):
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
            if data.swarm.host != nil, data.swarm.canHandBack, let evidence {
                InlineLink(title: evidence.title, icon: "arrow.up.right") {
                    evidence.show(data, in: dialogs, settings: settings)
                }
                .controlFocusRing()
            }
            footnote
        }
        .font(Typography.detail)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var evidence: SwarmEvidence? {
        switch event.content {
        case .start: return .brief
        case .change(let change) where change.kind == .reported: return .report
        case .change(let change) where change.kind == .merged: return .diff()
        case .message(let post) where post.kind == .brief: return .brief
        case .message, .change:
            return data.seats.first { $0.id == event.from }.map(SwarmEvidence.member)
        default: return nil
        }
    }

    // The wall clock, which the row itself leaves to the run's clock, and what can be
    // taken away from the row.
    private var footnote: some View {
        let time = event.date.formatted(date: .omitted, time: .standard)
        return HStack(spacing: Space.lg) {
            switch event.content {
            case .message(let post):
                Text("Posted at \(time)")
                CopyButton("Copy post") { post.text }
                if post.kind == .problem, let name = post.to.first, data.playback.member != name {
                    InlineLink(title: "Show only \(name)", size: Typography.Size.caption) { data.playback.pick(name) }
                }
            case .tool(let tool, _):
                if tool.startedAt == nil {
                    Text("Only the turn time was recorded, \(time)")
                } else if let duration = tool.duration {
                    Text("Ran at \(time) for \(SwarmActivity.span(duration))")
                } else {
                    Text("Started at \(time)")
                }
                if let result = tool.result, !result.isBlank {
                    CopyButton("Copy output") { result }
                }
            case .change(let change) where change.kind == .merged:
                Text("Merged at \(time)")
            default:
                Text("At \(time)")
            }
        }
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder private func message(_ post: Swarm.Post) -> some View {
        let following = data.log.following(post, through: data.index)
        Text(post.text).font(Typography.body)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        if let reply = following.message, let number = reply.post?.number {
            InlineLink(title: "Next post from @\(reply.from) · #\(number)") { inspect(reply) }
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
