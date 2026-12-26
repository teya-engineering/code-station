import SwiftUI
import StationCore

struct HomeLive: Identifiable {
    let session: ChatSession
    // The conversation the runner holds for this row: the Design one while Design is the
    // side working, which is also the one any question was asked from.
    let liveID: UUID
    let containerName: String
    let tint: Theme.ProjectTint
    let avatar: SidebarAvatar
    // The session's workspace holds no member, so its tile wears a ghost back.
    var emptyWorkspace = false
    let tone: SessionTone
    let activity: String
    let location: String
    let destination: SessionDestination
    let permission: PermissionRequest?
    var finished = false
    // Where the session stands on a message board, while it is using or waiting for one.
    var board: MessageBoardStanding? = nil

    var id: UUID { session.id }
    var containerID: UUID { session.containerID }
    var needsAttention: Bool { tone == .needsYou }

    var status: String {
        if let permission { return permission.isQuestion ? "Answer needed" : "Permission needed" }
        if finished { return "Ready to review" }
        if tone == .waiting, let board, board.isWaiting { return board.line }
        switch tone {
        case .running: return destination == .design ? "Designing" : "Working"
        case .waiting: return "Waiting on a task"
        case .needsYou: return "Needs your attention"
        case .idle: return session.hasStarted ? "Ready to resume" : "Not started"
        }
    }

    func primaryAction(hasChanges: Bool) -> (title: String, destination: SessionDestination) {
        if permission != nil { return ("View request", destination) }
        if destination == .design { return ("Open Design", .design) }
        if finished {
            return hasChanges ? ("Review changes", .changes) : ("Review result", destination)
        }
        return (tone == .idle ? "Resume session" : "Open session", destination)
    }

    // The answers that can be given from Home without reading more than its card shows.
    // A plan is a page to read and a question with many parts needs the full form, so
    // those are answered in the session.
    var quickAnswers: [(title: String, answer: PermissionAnswer)] {
        guard let permission else { return [] }
        if permission.isQuestion {
            guard permission.questions.count == 1, let question = permission.questions.first,
                  !question.multiSelect, question.options.count <= 3 else { return [] }
            return question.options.map { ($0.label, .answers([question.text: $0.label])) }
        }
        guard !permission.subjectIsMarkdown else { return [] }
        return [("Allow", .allowOnce), ("Deny", .deny)]
    }
}

struct HomeWorkMap {
    struct Group: Identifiable {
        let id: UUID
        let sessions: [HomeLive]
        var identity: HomeLive { sessions[0] }
    }

    // The shape the map takes. It changes as the work grows, so the map is only ever as
    // tall as what is on it.
    enum Layout: Equatable {
        // Nothing running: one line saying so.
        case quiet
        // Projects around a hub, each with its first sessions beside it.
        case orbit
        // Too much for the orbit, or too little width: what needs you first, then every
        // project as a small card.
        case board
    }

    let sessions: [HomeLive]

    var active: [HomeLive] { sessions.filter { $0.tone != .idle } }
    var waiting: [HomeLive] { active.filter(\.needsAttention) }
    var runningCount: Int { active.count { $0.tone == .running } }
    var backgroundWaitCount: Int { active.count { $0.tone == .waiting } }
    // What the ring counts. A session waiting on a task has not finished, so leaving it
    // out would show nothing in progress while a build or CI run is going.
    var inProgressCount: Int { runningCount + backgroundWaitCount }

    var progressSummary: String {
        let waits = backgroundWaitCount
        if waits == 0 { return "\(counted(runningCount, "session")) working" }
        if runningCount == 0 { return "\(counted(waits, "session")) waiting on a task" }
        return "\(counted(runningCount, "session")) working, \(waits) waiting on a task"
    }

    // Which cards and rows are on the map, so the home page can animate when that changes.
    var shape: [[UUID]] { groups.map { [$0.id] + $0.sessions.map(\.id) } }

    var containerSummary: String {
        let workspaces = groups.count { $0.identity.session.workspaceID != nil }
        let projects = groups.count - workspaces
        var parts: [String] = []
        if projects > 0 { parts.append(counted(projects, "project")) }
        if workspaces > 0 { parts.append(counted(workspaces, "workspace")) }
        return parts.joined(separator: " and ")
    }

    var groups: [Group] {
        let grouped = Dictionary(grouping: active, by: \.containerID)
        return grouped.map { Group(id: $0.key, sessions: $0.value.sorted(by: Self.comesFirst)) }
            .sorted {
                let order = $0.identity.containerName.localizedStandardCompare($1.identity.containerName)
                return order == .orderedSame
                    ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
    }

    // Projects and sessions are counted together, because one project with many sessions
    // overflows a layout just as many projects do.
    func layout(width: CGFloat) -> Layout {
        let projects = groups.count
        let count = active.count
        if count == 0 { return .quiet }
        if projects <= OrbitLayout.maxProjects && count <= OrbitLayout.maxSessions
            && width >= OrbitLayout.minWidth { return .orbit }
        return .board
    }

    static let boardShownPerProject = 4
    static let boardColumnWidth: CGFloat = 220
    static let boardGap: CGFloat = 10

    // The board's project cards split into columns of about the same height. Each card
    // goes to the shortest column so far, which keeps the order readable left to right.
    func boardColumns(width: CGFloat) -> [[Group]] {
        let groups = groups
        let fits = Int((width + Self.boardGap) / (Self.boardColumnWidth + Self.boardGap))
        let count = min(max(1, fits), max(1, groups.count))
        var columns = Array(repeating: [Group](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for group in groups {
            let rows = min(group.sessions.count, Self.boardShownPerProject)
                + (group.sessions.count > Self.boardShownPerProject ? 1 : 0)
            let index = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[index].append(group)
            heights[index] += 41 + 30 * CGFloat(rows) + Self.boardGap
        }
        return columns
    }

    private static func comesFirst(_ first: HomeLive, _ second: HomeLive) -> Bool {
        if (first.permission != nil) != (second.permission != nil) { return first.permission != nil }
        if first.needsAttention != second.needsAttention { return first.needsAttention }
        if (first.tone == .running) != (second.tone == .running) { return first.tone == .running }
        if first.session.lastActivity != second.session.lastActivity {
            return first.session.lastActivity > second.session.lastActivity
        }
        return first.id.uuidString < second.id.uuidString
    }
}

struct HomeWorkMapView: View {
    let map: HomeWorkMap
    // The room the map has inside its card.
    let width: CGFloat
    let hasChanges: (HomeLive) -> Bool
    // How long a session has spent working, across every turn it has taken.
    let workTime: (HomeLive) -> TimeInterval
    let open: (HomeLive, SessionDestination) -> Void
    let answer: (HomeLive, PermissionAnswer) -> Void
    // Shows a project or workspace in the sidebar, where all of its sessions are listed.
    let reveal: (HomeWorkMap.Group) -> Void
    // Whether the orbit builds itself up as it appears. It does once each time Home opens,
    // and the map reports when that has been used up.
    let opening: Bool
    let onOpened: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Each replay builds the orbit again from nothing, so it plays its opening once more.
    @State private var replays = 0

    static let reflow = Animation.smooth(duration: 0.3)

    var body: some View {
        let layout = map.layout(width: width)
        VStack(alignment: .leading, spacing: Space.lg) {
            heading(layout)
            // Only the work or the window's width changes the layout, never a click, so a
            // new layout takes its place without any motion.
            ZStack(alignment: .topLeading) {
                switch layout {
                case .quiet:
                    quiet
                case .orbit:
                    OrbitMap(map: map, width: width, hasChanges: hasChanges, workTime: workTime,
                             open: open, answer: answer, reveal: reveal,
                             opening: opening || replays > 0, onOpened: onOpened)
                        .id(replays)
                case .board:
                    HomeBoard(map: map, width: width, hasChanges: hasChanges, open: open,
                              answer: answer, reveal: reveal)
                }
            }
            .id(layout)
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Canvas { context, size in
                for x in stride(from: 0.0, to: size.width, by: 16) {
                    for y in stride(from: 0.0, to: size.height, by: 16) {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)),
                                     with: .color(Theme.border))
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .cardSurface(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Work map")
    }

    private func heading(_ layout: HomeWorkMap.Layout) -> some View {
        HStack(spacing: Space.lg) {
            // Under Reduce Motion the orbit has no opening to play, so there is nothing to replay.
            if layout == .orbit && !reduceMotion {
                GlyphButton(icon: "arrow.counterclockwise", side: ControlHeight.sm) { replays += 1 }
                    .appTooltip("Replay the map")
                    .accessibilityLabel("Replay the map")
            }
            Spacer(minLength: 12)
            if map.active.isEmpty {
                Text("Nothing running")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            } else {
                let needs = map.waiting.count
                if needs > 0 {
                    HStack(spacing: Space.sm) {
                        MapLight(tone: .needsYou)
                        Text("\(needs) need\(needs == 1 ? "s" : "") you")
                    }
                }
                let waits = map.backgroundWaitCount
                if waits > 0 {
                    HStack(spacing: Space.sm) {
                        MapLight(tone: .waiting)
                        Text("\(waits) waiting")
                    }
                }
                Text("\(counted(map.active.count, "session")) across \(map.containerSummary)")
            }
        }
        .font(Typography.detail)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    // The same ring the orbit is drawn around, empty, so a quiet day still reads as the map.
    // It is drawn smaller than the orbit's hub, since there is nothing around it to balance.
    private static let quietScale: CGFloat = 0.7

    private var quiet: some View {
        let scale = Self.quietScale
        return VStack(spacing: Space.lg) {
            ZStack {
                Circle()
                    .stroke(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .frame(width: 2 * OrbitLayout.orbitRadius * scale,
                           height: 2 * OrbitLayout.orbitRadius * scale)
                Circle()
                    .stroke(Theme.hairline, lineWidth: OrbitLayout.ringWidth * scale)
                    .frame(width: 2 * OrbitLayout.ringRadius * scale,
                           height: 2 * OrbitLayout.ringRadius * scale)
                Circle()
                    .stroke(Theme.border, style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                    .frame(width: 2 * OrbitLayout.projectRingRadius * scale,
                           height: 2 * OrbitLayout.projectRingRadius * scale)
                VStack(spacing: Space.xxs) {
                    Text("0")
                        .font(.serif(36, .medium))
                        .foregroundStyle(.tertiary)
                    Text("working")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: OrbitLayout.hubSide * scale, height: OrbitLayout.hubSide * scale)
            .accessibilityHidden(true)

            VStack(spacing: Space.xs) {
                Text("Room for your next idea").font(Typography.title)
                Text("Nothing is running.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
    }
}

// The map for a busy day or a narrow window. A band sums up the day, every session that
// needs you is listed first with its buttons, and then each project is a small card. No
// wires: at this size they would cross each other and stop meaning anything.
private struct HomeBoard: View {
    let map: HomeWorkMap
    let width: CGFloat
    let hasChanges: (HomeLive) -> Bool
    let open: (HomeLive, SessionDestination) -> Void
    let answer: (HomeLive, PermissionAnswer) -> Void
    let reveal: (HomeWorkMap.Group) -> Void

    var body: some View {
        let groups = map.groups
        // Listed here and again in their project's card, so each card's count stays true.
        let needsYou = groups.flatMap(\.sessions).filter(\.needsAttention)
        let columns = map.boardColumns(width: width)
        VStack(alignment: .leading, spacing: Space.lg) {
            band
            if !needsYou.isEmpty {
                VStack(spacing: Space.sm) {
                    ForEach(needsYou) { live in
                        HomeMapActionRow(live: live, hasChanges: hasChanges(live),
                                         open: { open(live, $0) }, answer: { answer(live, $0) })
                            .frame(height: HomeMapActionRow.height)
                    }
                }
            }
            HStack(alignment: .top, spacing: HomeWorkMap.boardGap) {
                ForEach(columns.indices, id: \.self) { index in
                    VStack(spacing: HomeWorkMap.boardGap) {
                        ForEach(columns[index]) { card($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
        }
    }

    private var band: some View {
        HStack(spacing: Space.xl) {
            OrbitHub(map: map, side: 64, ringWidth: 5, numberSize: 22)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(counted(map.inProgressCount, "session")) in progress")
                    .font(Typography.title)
                HStack(spacing: Space.lg) {
                    let needs = map.waiting.count
                    if needs > 0 {
                        Label { Text("\(needs) need\(needs == 1 ? "s" : "") you") } icon: {
                            MapLight(tone: .needsYou)
                        }
                    }
                    let waits = map.backgroundWaitCount
                    if waits > 0 {
                        Label { Text("\(waits) waiting on a task") } icon: { MapLight(tone: .waiting) }
                    }
                }
                .labelStyle(BandTallyStyle())
                .font(Typography.detail)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func card(_ group: HomeWorkMap.Group) -> some View {
        let identity = group.identity
        let shown = group.sessions.prefix(HomeWorkMap.boardShownPerProject)
        let hidden = group.sessions.count - shown.count
        return VStack(spacing: 0) {
            HStack(spacing: Space.md) {
                SidebarIdentityTile(avatar: identity.avatar, name: identity.containerName,
                                    tint: identity.tint,
                                    stacked: identity.session.workspaceID != nil,
                                    ghostBack: identity.emptyWorkspace, side: 22)
                    .accessibilityHidden(true)
                Text(identity.containerName)
                    .font(Typography.label)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(group.sessions.count)").font(Font.mono(Typography.Size.micro)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            Hairline()
            ForEach(shown) { live in
                BoardSessionItem(live: live) {
                    open(live, live.primaryAction(hasChanges: hasChanges(live)).destination)
                }
            }
            if hidden > 0 {
                BoardMoreItem(count: hidden, name: identity.containerName) { reveal(group) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .cardSurface(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(identity.containerName)
    }
}

private struct BandTallyStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Space.sm) {
            configuration.icon
            configuration.title
        }
    }
}

private struct BoardSessionItem: View {
    let live: HomeLive
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.md) {
                MapLight(tone: live.tone)
                Text(live.session.title)
                    .font(Typography.detail.weight(live.needsAttention ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let board = live.board {
                    BoardPillChip(standing: board)
                } else {
                    Text(RelativeTime.short(live.session.lastActivity))
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, Space.lg)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: 0)
        .accessibilityLabel("\(live.session.title), \(live.status), \(live.containerName)")
        .accessibilityHint("Opens this session")
    }
}

private struct BoardMoreItem: View {
    let count: Int
    let name: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("+\(count) more")
                .font(Typography.detail)
                .foregroundStyle(hovering ? .primary : .secondary)
                .padding(.horizontal, Space.lg)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: 0)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .accessibilityHint("Shows \(name) in the sidebar")
    }
}

struct MapConnector: Shape {
    var start: CGPoint
    var control1: CGPoint
    var control2: CGPoint
    var end: CGPoint

    init(start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
    }

    // Bends halfway across, so the line leaves and arrives level.
    init(start: CGPoint, end: CGPoint) {
        let middle = (start.x + end.x) / 2
        self.init(start: start, control1: CGPoint(x: middle, y: start.y),
                  control2: CGPoint(x: middle, y: end.y), end: end)
    }

    var animatableData: AnimatablePair<AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>,
                                       AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>> {
        get {
            AnimatablePair(AnimatablePair(start.animatableData, control1.animatableData),
                           AnimatablePair(control2.animatableData, end.animatableData))
        }
        set {
            start.animatableData = newValue.first.first
            control1.animatableData = newValue.first.second
            control2.animatableData = newValue.second.first
            end.animatableData = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        return path
    }
}

// A session as a full row with its buttons on it, for the board's list of what needs you. A short request is answered right here; anything else opens the
// session.
struct HomeMapActionRow: View {
    let live: HomeLive
    let hasChanges: Bool
    let open: (SessionDestination) -> Void
    let answer: (PermissionAnswer) -> Void

    // Tall enough for the title and its request line, and the same on every row, so the
    // action buttons line up down the list.
    static let height: CGFloat = 46
    // A fixed project column keeps every session title starting on one line.
    static let projectWidth: CGFloat = 150

    @State private var hovering = false

    var body: some View {
        let needs = live.needsAttention
        let shape = RoundedRectangle(cornerRadius: Radius.floating)
        HStack(spacing: Space.lg) {
            // The board lists sessions from every project in one place, so each row names its own.
            HStack(spacing: Space.sm) {
                SidebarIdentityTile(avatar: live.avatar, name: live.containerName, tint: live.tint,
                                    stacked: live.session.workspaceID != nil,
                                    ghostBack: live.emptyWorkspace, side: ControlHeight.xs)
                    .accessibilityHidden(true)
                Text(live.containerName)
                    .font(Typography.label)
                    .lineLimit(1)
            }
            .frame(width: Self.projectWidth, alignment: .leading)
            MapLight(tone: live.tone)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(live.session.title)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                if let request {
                    request
                        .font(Typography.detail)
                        .foregroundStyle(needs ? Theme.attentionText : .secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(age)
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
            actions
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(Theme.card)
            if needs { shape.fill(Theme.attention.opacity(0.08)) }
        }
        .overlay(shape.stroke(needs ? Theme.attention.opacity(0.55)
                              : hovering ? Theme.accent.opacity(0.4) : Theme.border))
        .shadow(color: .black.opacity(0.05), radius: 4.5, y: 3)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(live.session.title), \(live.status), \(live.containerName)")
    }

    private var age: String { RelativeTime.short(live.session.lastActivity) }

    // What the session is asking for. A row with nothing to ask shows only its title.
    private var request: Text? {
        guard let permission = live.permission else { return nil }
        if let question = permission.questions.first { return Text(question.text) }
        let subject = permission.subject.components(separatedBy: .newlines).first ?? ""
        guard !permission.subjectIsMarkdown, !subject.isEmpty else { return Text(permission.title) }
        return Text("\(permission.title) ")
            + Text(subject).font(Typography.data).foregroundStyle(Color.primary)
    }

    @ViewBuilder private var actions: some View {
        let quick = live.quickAnswers
        let primary = live.primaryAction(hasChanges: hasChanges)
        HStack(spacing: Space.sm) {
            if !quick.isEmpty {
                ForEach(quick.indices, id: \.self) { index in
                    ActionButton(title: quick[index].title, tone: index == 0 ? .green : .outlined,
                                 height: ControlHeight.sm, size: Typography.Size.detail) { answer(quick[index].answer) }
                }
            } else {
                let title = live.permission?.isQuestion == true ? "Answer" : primary.title
                ActionButton(title: title, tone: live.needsAttention ? .green : .outlined,
                             height: ControlHeight.sm, size: Typography.Size.detail) { open(primary.destination) }
            }
        }
    }
}
