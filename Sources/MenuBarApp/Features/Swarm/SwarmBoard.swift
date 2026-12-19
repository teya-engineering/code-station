import SwiftUI
import StationCore

// The swarm's board, hung from the band as a floating panel over the chat. It is drawn
// as a branch graph: each member is a lane, each post is a thread across lanes, and time
// runs down the page. It follows the session it is opened in, so a worker's board is the
// same one its coordinator reads.
struct SwarmBoard: View {
    // How long after it happened something still counts as having just happened, and
    // plays its arrival.
    static let fresh: TimeInterval = 2

    let sessionID: UUID
    // What the board was opened on: a post to bring into view, or a member whose rows
    // stay lit.
    let request: SwarmBandModel.Board
    // The most room the panel may take under the band.
    let maxHeight: CGFloat
    let show: (String?) -> Void
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // The posts opened to their full text. Every post starts folded to its first lines,
    // so the board reads as an overview of who said what to whom.
    @State private var unfolded: Set<Int> = []
    @State private var requestsOnly = false
    // The row under the pointer.
    @State private var hovered: String?
    @State private var atBottom = true
    @State private var missed = 0
    @State private var feedHeight: CGFloat = 0
    @State private var noticesHeight: CGFloat = 0
    @State private var peek: (tick: SwarmRecord.Tick, x: CGFloat)?
    // A repeat click on a tick still brings the row into view.
    @State private var shown: [String: Int] = [:]
    // The board has just been copied, which its copy button shows as a tick.
    @State private var copied = false
    @Namespace private var filter

    var body: some View {
        if let swarms, let (swarm, member) = swarms.membership(of: sessionID) {
            let loom = Loom(swarm)
            let layout = LoomLayout(lanes: max(swarm.seats.count, loom.names.count))
            let heads = heads(of: swarm, viewer: member, loom: loom, swarms: swarms)
            let picked = request.member.flatMap { heads[$0] == nil ? nil : $0 }
            let shape = RoundedRectangle(cornerRadius: Radius.floating)
            VStack(spacing: 0) {
                header(swarm, picked: picked)
                timeline(swarm, viewer: member, heads: heads, picked: picked)
                    .zIndex(1)
                if let notices = swarm.notices, !notices.isEmpty {
                    SwarmNotices(notices: notices, faces: heads.mapValues(\.face),
                                 isWorking: { heads[$0]?.standing == .working || heads[$0]?.standing == .needsYou },
                                 takeDown: { swarms.takeDownNotice($0, in: swarm.id) })
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { noticesHeight = $0 }
                        .onDisappear { noticesHeight = 0 }
                        .transition(.fold)
                }
                feed(swarm, loom: loom, layout: layout, heads: heads, viewer: member,
                     focus: loom.focus(hovered: hovered, picked: picked),
                     lit: picked.map(loom.rows(with:)), swarms: swarms)
            }
            .background(Theme.background)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.border))
            .elevation(.floating)
            .motion(Motion.reveal, value: swarm.notices?.isEmpty ?? true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Board")
            .accessibilityIdentifier("swarm-board")
        }
    }

    // Every member that ever joined, with its face, where it stands and its lane.
    private func heads(of swarm: Swarm, viewer: Swarm.Member, loom: Loom,
                       swarms: SwarmStore) -> [String: SwarmHeads.Head] {
        Dictionary(swarm.members.map { member in
            (member.name, SwarmHeads.Head(
                member: member,
                face: SwarmFace(member, session: store.session(member.sessionID), avatars: appSettings.agentAvatars),
                standing: Swarm.Standing(state: swarms.state(of: member),
                                         asking: !member.removed && runner.question(member.sessionID) != nil),
                lane: loom.names.firstIndex(of: member.name) ?? 0,
                isViewer: member.sessionID == viewer.sessionID))
        }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Header

    private func header(_ swarm: Swarm, picked: String?) -> some View {
        HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
            SheetTitle(name: "Board", count: swarm.posts.count) {
                if let picked {
                    RemovableChip(text: "@\(picked)", removeLabel: "Show the whole board", onRemove: { show(nil) })
                        .transition(.opacity)
                }
                HStack(spacing: Space.xxs) {
                    ChoicePill(title: "All", selected: !requestsOnly, thumb: filter) { requestsOnly = false }
                    ChoicePill(title: "Requests", selected: requestsOnly, thumb: filter) { requestsOnly = true }
                }
                .padding(Space.xxs)
                .fieldSurface()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Filter")
                let allOpen = !swarm.posts.isEmpty && swarm.posts.allSatisfy { unfolded.contains($0.number) }
                GlyphButton(icon: allOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                            side: ControlHeight.sm, active: allOpen) {
                    unfolded = allOpen ? [] : Set(swarm.posts.map(\.number))
                }
                .appTooltip(allOpen ? "Fold every post" : "Open every post")
                .accessibilityLabel(allOpen ? "Fold every post" : "Open every post")
                .disabled(swarm.posts.isEmpty)
                .accessibilityIdentifier("swarm-fold-all")
                GlyphButton(icon: copied ? "checkmark" : "doc.on.doc", side: ControlHeight.sm,
                            tint: copied ? Theme.addition : nil) {
                    Pasteboard.copy(Swarm.transcript(of: swarm.posts))
                    copied = true
                    AccessibilityNotification.Announcement("Copied the board").post()
                }
                .appTooltip(copied ? "Copied" : "Copy the board as text")
                .accessibilityLabel("Copy the board as text")
                .disabled(swarm.posts.isEmpty)
                .accessibilityIdentifier("swarm-board-copy")
                .task(id: copied) {
                    guard copied else { return }
                    try? await Task.sleep(for: .seconds(Motion.doneHold))
                    copied = false
                }
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .appTooltip("Close the board")
                    .accessibilityLabel("Close the board")
                    .accessibilityIdentifier("swarm-board-close")
            }
        }
        .padding(.leading, Space.lg + Space.xxs)
        .padding(.trailing, Space.md + Space.xxs)
        .headerBand(height: Theme.subHeaderHeight)
        .motion(Motion.control, value: requestsOnly)
        .motion(Motion.reveal, value: picked)
    }

    private func timeline(_ swarm: Swarm, viewer: Swarm.Member, heads: [String: SwarmHeads.Head],
                          picked: String?) -> some View {
        TimelineView(.everyMinute) { context in
            SwarmRecordStrip(record: SwarmRecord(swarm, now: context.date), tints: heads.mapValues(\.face.colour),
                             finished: swarm.isFinished, lit: picked) { tick, x in
                peek = tick.map { ($0, x) }
            } open: { tick in
                peek = nil
                show(tick.id)
            }
        }
        .overlay(alignment: .topLeading) {
            if let peek, let item = swarm.feed.first(where: { $0.id == peek.tick.id }) {
                GeometryReader { geometry in
                    let width = min(SwarmMetrics.recordPeek, max(0, geometry.size.width - Space.md * 2))
                    Group {
                        switch item {
                        case .post(let post):
                            SwarmPostRow(post: post, viewer: viewer.name, isUnfolded: .constant(false),
                                         face: heads[post.from]?.face)
                                .padding(.horizontal, Space.sm)
                        case .event(let event):
                            SwarmEventRow(event: event, base: swarms?.baseBranch(of: swarm.id), face: heads[event.member]?.face)
                                .padding(.vertical, Space.xs)
                        }
                    }
                    .floatingCard(cornerRadius: Radius.floating)
                    .frame(width: width)
                    .offset(x: max(Space.md, min(peek.x - width / 2, geometry.size.width - width - Space.md)),
                            y: SwarmMetrics.record + Space.sm)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.fadeIn)
            }
        }
        .motion(Motion.hover, value: peek?.tick.id)
    }

    // MARK: - Feed

    // A request is a post that asks something of its reader: a brief, or a problem.
    private func rows(of loom: Loom) -> [Loom.Row] {
        guard requestsOnly else { return loom.rows }
        return loom.rows.filter { row in
            if case .post(let post) = row.content { post.kind == .brief || post.kind == .problem } else { false }
        }
    }

    private func feed(_ swarm: Swarm, loom: Loom, layout: LoomLayout, heads: [String: SwarmHeads.Head],
                      viewer: Swarm.Member, focus: Loom.Focus?, lit: Set<String>?,
                      swarms: SwarmStore) -> some View {
        let tints = loom.names.map { heads[$0]?.face.colour ?? Theme.dotOff }
        let standings = loom.names.map { heads[$0]?.standing ?? .stoodDown }
        let rows = rows(of: loom)
        let end = rows.last?.id
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        line(row, in: swarm, heads: heads, viewer: viewer, layout: layout, swarms: swarms,
                             dimmed: lit.map { !$0.contains(row.id) } ?? false)
                            .background(alignment: .topLeading) {
                                LoomGutter(row: row, layout: layout, tints: tints, anchor: Self.anchor(of: row),
                                           focus: focus, standings: standings, fresh: Self.isFresh(row))
                            }
                            .id(row.id)
                    }
                    if swarm.posts.isEmpty, !swarm.isFinished {
                        PaneMessage(icon: "text.bubble", title: "No posts yet",
                                    detail: "The coordinator is reading the code to split the task. "
                                        + "Its briefs and every report land here.") { EmptyView() }
                            .padding(.leading, requestsOnly ? 0 : layout.gutter)
                            .padding(.vertical, Space.xxxl)
                            .transition(.fadeIn)
                    } else if rows.isEmpty {
                        PaneMessage(icon: "text.bubble", title: "No requests",
                                    detail: "Briefs and reported problems appear here.") { EmptyView() }
                            .padding(.vertical, Space.xxxl)
                            .transition(.fadeIn)
                    }
                }
                .padding(.top, Space.sm)
                .padding(.bottom, Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { feedHeight = $0 }
            }
            // The panel is as tall as what it holds, up to the room under the band.
            .frame(height: max(0, min(feedHeight, maxHeight - Theme.subHeaderHeight - SwarmMetrics.record - noticesHeight)))
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - ControlHeight.xl
            } action: { _, bottom in
                atBottom = bottom
                if bottom { missed = 0 }
            }
            // A tick or the receipt asks for one line. Anything else opens the board
            // on its newest line.
            .task(id: request.serial) {
                await Task.yield()
                if let row = request.row {
                    requestsOnly = false
                    await Task.yield()
                    reader.scrollTo(row, anchor: .center)
                    shown[row, default: 0] += 1
                } else {
                    reader.scrollTo(end, anchor: .bottom)
                }
            }
            .onChange(of: rows.count) {
                // A reader who has scrolled up to read stays where they are, and is told
                // how much has arrived below.
                if atBottom {
                    reader.scrollTo(end, anchor: .bottom)
                } else if case .post = rows.dropLast().last?.content {
                    missed += 1
                }
            }
            .overlay(alignment: .bottom) {
                if missed > 0 {
                    Button {
                        missed = 0
                        withAnimation(reduceMotion ? nil : Motion.reveal) {
                            reader.scrollTo(end, anchor: .bottom)
                        }
                    } label: {
                        HStack(spacing: Space.sm) {
                            Image(systemName: "arrow.down").font(Typography.micro)
                            Text(missed == 1 ? "1 new post" : "\(missed) new posts")
                                .font(Typography.caption.weight(.semibold))
                                .contentTransition(.numericText(value: Double(missed)))
                        }
                        .foregroundStyle(Theme.onFill)
                        .padding(.horizontal, Space.lg)
                        .frame(height: ControlHeight.sm + Space.xxs)
                        .background(Theme.accentFill, in: Capsule())
                        .elevation(.floating)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .hoverLift()
                    .padding(.bottom, Space.lg)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: Space.md)))
                    .accessibilityIdentifier("swarm-new-posts")
                }
            }
            .motion(Motion.pop, value: missed > 0)
        }
    }

    // Where a row's mark sits, from the top of the row. Nil is mid height.
    private static func anchor(of row: Loom.Row) -> CGFloat? {
        switch row.content {
        case .post: SwarmPostRow.anchor
        case .event, .now, .receipt: nil
        }
    }

    private static func isFresh(_ row: Loom.Row) -> Bool {
        switch row.content {
        case .post(let post): Date().timeIntervalSince(post.date) < fresh
        case .event(let event): Date().timeIntervalSince(event.date) < fresh
        case .now, .receipt: false
        }
    }

    @ViewBuilder
    private func line(_ row: Loom.Row, in swarm: Swarm, heads: [String: SwarmHeads.Head], viewer: Swarm.Member,
                      layout: LoomLayout, swarms: SwarmStore, dimmed: Bool) -> some View {
        switch row.content {
        case .post(let post):
            SwarmPostRow(post: post, viewer: viewer.name, isUnfolded: unfoldedBinding(post.number),
                         face: heads[post.from]?.face, dimmed: dimmed, fresh: Self.isFresh(row),
                         hover: { hover(row.id, $0) })
            // The post a tick asked for is marked once where it is.
            .washes(on: shown[row.id] ?? 0, colour: heads[post.from]?.face.colour ?? Theme.accent,
                    strength: 0.3, cornerRadius: Radius.control, outset: 0)
            .padding(.leading, layout.gutter)
            .padding(.trailing, Space.md)
        case .event(let event):
            SwarmEventRow(event: event, base: swarms.baseBranch(of: swarm.id), face: heads[event.member]?.face,
                          dimmed: dimmed, fresh: Self.isFresh(row))
                .onPointerHover { hover(row.id, $0) }
                .padding(.leading, layout.gutter)
                .padding(.trailing, Space.md)
        case .now:
            SwarmNowRow()
                .padding(.leading, layout.gutter + Space.md)
                .padding(.trailing, Space.lg)
        case .receipt:
            if let total = swarm.mergedTotal {
                SwarmReceipt(merged: swarm.team.count { $0.merged != nil }, total: total,
                             base: swarms.baseBranch(of: swarm.id))
                    .padding(.leading, layout.x(0) + Space.xl)
                    .padding(.trailing, Space.lg)
                    .padding(.vertical, Space.lg)
                    .transition(.fadeIn)
            }
        }
    }

    private func hover(_ row: String, _ inside: Bool) {
        if inside {
            hovered = row
        } else if hovered == row {
            hovered = nil
        }
    }

    private func unfoldedBinding(_ number: Int) -> Binding<Bool> {
        Binding(get: { unfolded.contains(number) },
                set: { open in
                    if open { unfolded.insert(number) } else { unfolded.remove(number) }
                })
    }
}

// One post beside its node, as a quiet card that wears its author: the author's head, a
// faint wash and a rail in the colour of its lane, who it reached, what it is for, its
// number and time, and what it said. Folded, it shows the first lines of what it said;
// open, all of it. A click or Return on the row opens it in place, and the text of an
// open post can be selected.
struct SwarmPostRow: View {
    static let foldedLines = 2
    // Where the post's node sits beside it: level with the middle of its author's head.
    static let anchor = SwarmMetrics.postGap / 2 + Space.md + SwarmMetrics.postHeading / 2

    let post: Swarm.Post
    // The member whose pane this is, whose name is picked out where it is addressed.
    let viewer: String
    @Binding var isUnfolded: Bool
    // The author's face. Its picture and hat say who wrote the post, so two members on
    // one agent, who share a colour, are still told apart.
    var face: SwarmFace? = nil
    // Faded while another member is picked.
    var dimmed = false
    var hover: (Bool) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var landed: Bool
    @State private var railDrawn: Bool
    @State private var arrived = 0
    @FocusState private var focused: Bool

    init(post: Swarm.Post, viewer: String, isUnfolded: Binding<Bool>, face: SwarmFace? = nil, dimmed: Bool = false,
         fresh: Bool = false,
         hover: @escaping (Bool) -> Void = { _ in }) {
        self.post = post
        self.viewer = viewer
        _isUnfolded = isUnfolded
        self.face = face
        self.dimmed = dimmed
        self.hover = hover
        _landed = State(initialValue: !fresh)
        _railDrawn = State(initialValue: !fresh)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Button(action: act) {
                heading
                    .frame(height: SwarmMetrics.postHeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focused)
            .accessibilityLabel(spoken)
            .accessibilityValue(isUnfolded ? "Open" : "Folded")
            .accessibilityHint(isUnfolded ? "Folds the post" : "Shows the whole post")
            words
        }
        .smoothlyResizes(when: isUnfolded)
        .padding(.top, Space.md)
        .padding(.bottom, Space.md + Space.xxs)
        .padding(.leading, SwarmMetrics.postRail + Space.md + Space.xxs)
        .padding(.trailing, Space.md + Space.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wash(hovering ? SwarmMetrics.postWashLit : SwarmMetrics.postWash))
        // A post that has just landed is marked once in its author's colour.
        .washes(on: arrived, colour: tint, strength: 0.2, cornerRadius: 0, outset: 0)
        .overlay(alignment: .leading) {
            PostRail(drawn: railDrawn ? 1 : 0)
                .fill(tint)
                .frame(width: hovering ? SwarmMetrics.postRailLit : SwarmMetrics.postRail)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(wash(SwarmMetrics.postEdge)).allowsHitTesting(false))
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.control))
        .opacity(dimmed ? LoomInk.row : 1)
        .offset(x: landed ? 0 : -Space.md)
        .opacity(landed ? 1 : 0)
        .onPointerHover { inside in
            hovering = inside
            hover(inside)
        }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.hover, value: dimmed)
        // Half the gap on each side, so two cards stand apart and the lanes run on past.
        .padding(.vertical, SwarmMetrics.postGap / 2)
        .onAppear {
            guard !landed else { return }
            guard !reduceMotion else {
                landed = true
                railDrawn = true
                return
            }
            arrived += 1
            withAnimation(Motion.reveal.delay(Motion.wireRunDuration)) { landed = true }
            withAnimation(Motion.draw.delay(Motion.wireRunDuration)) { railDrawn = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swarm-post-\(post.number)")
    }

    // The colour of the author's lane and node. A post by someone the board has no face
    // for takes the grey a lane without one takes.
    private var tint: Color { face?.colour ?? Theme.dotOff }

    private func wash(_ share: (light: CGFloat, dark: CGFloat)) -> Color {
        Theme.wash(NSColor(tint), light: share.light, dark: share.dark)
    }

    private func act() {
        isUnfolded.toggle()
    }

    private var folded: String {
        post.text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    private var spoken: String {
        let kind = post.kind.map { ", " + $0.title } ?? ""
        return "@\(post.from) to \(post.to.map { "@" + $0 }.joined(separator: ", "))\(kind), post \(post.number)"
    }

    // One text that gives up its line limit, rather than two swapped, so opening a post
    // grows the row in place. Folded, its line breaks become spaces, so the first lines
    // are words rather than the blank line under a heading. A problem keeps its warning
    // wash, so it stands out of a long board.
    private var words: some View {
        let isProblem = post.kind == .problem
        return Text(isUnfolded ? post.text : folded)
            .font(Typography.body)
            .foregroundStyle(isProblem ? AnyShapeStyle(Theme.warningText)
                : isUnfolded ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.secondaryTextOnWash))
            .lineLimit(isUnfolded ? nil : Self.foldedLines)
            .truncationMode(.tail)
            .contentTransition(.opacity)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // A folded post opens wherever it is clicked. An open one keeps its clicks
            // for selecting text.
            .overlay {
                if !isUnfolded {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: act)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, isProblem ? Space.md : 0)
            .padding(.vertical, isProblem ? Space.xs + 1 : 0)
            .background {
                if isProblem {
                    RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.warningBackground)
                }
            }
    }

    // The head, then two lines: who wrote it and what it is, and who it reached. The
    // recipients have a line of their own, so the chip and the time never cut them short.
    private var heading: some View {
        HStack(spacing: Space.md) {
            if let face {
                BobbleHead(image: face.image, colour: face.colour, role: face.role,
                           width: SwarmMetrics.receiptHead)
            }
            VStack(alignment: .leading, spacing: 0) {
                // In a narrow pane the kind's chip gives way first, since the node's shape
                // says the kind too, then the time. The author and the number stay.
                ViewThatFits(in: .horizontal) {
                    titleLine(chip: true, time: true)
                    titleLine(chip: false, time: true)
                    titleLine(chip: false, time: false)
                }
                HStack(spacing: Space.xs) {
                    Image(systemName: "arrow.right").font(Typography.caption).foregroundStyle(.tertiary)
                    recipients
                        .font(Typography.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }

    private func titleLine(chip: Bool, time: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Text("@\(post.from)").font(Typography.label)
                .lineLimit(1)
                .layoutPriority(1)
            if chip, let kind = post.kind {
                kindChip(kind)
                    // The chip stands taller than the name. It gives up the difference,
                    // so a post with a kind sits where one without does.
                    .padding(.vertical, -Space.xxs)
            }
            Spacer(minLength: Space.sm)
            Text("#\(post.number)").font(Typography.data).foregroundStyle(.tertiary)
                .fixedSize()
            if time {
                Text(post.date, format: .dateTime.hour().minute())
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
                    .fixedSize()
            }
        }
    }

    // The viewer's own name is picked out name by name, so a post to three members says
    // at a glance whether it is for the person reading.
    private var recipients: Text {
        post.to.enumerated().reduce(Text(verbatim: "")) { line, name in
            let isViewer = name.element == viewer
            return line
                + Text(verbatim: name.offset == 0 ? "" : ", ").foregroundStyle(Theme.secondaryTextOnWash)
                + Text(verbatim: "@\(name.element)")
                    .fontWeight(isViewer ? .semibold : .regular)
                    .foregroundStyle(isViewer ? Theme.accent : Theme.secondaryTextOnWash)
        }
    }

    // The kind is written out, so it never rests on the chip's colour.
    private func kindChip(_ kind: Swarm.Post.Kind) -> some View {
        let tint: Color? = switch kind {
        case .brief: nil
        case .problem: Theme.warningText
        case .signOff: Theme.addition
        }
        return MonoChip(text: kind.title.uppercased(), tint: tint)
            .fixedSize()
    }
}

// The rail down a post's leading edge, as far as it has drawn from the top.
private struct PostRail: Shape {
    var drawn: CGFloat

    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * drawn))
    }
}

// Something that happened to the team, as one quiet line beside its mark on the graph.
struct SwarmEventRow: View {
    let event: Swarm.Event
    // The branch a merge went into, where the coordinator has one.
    var base: String? = nil
    // The member's face, for the bot it joined as.
    var face: SwarmFace? = nil
    var dimmed = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed: Bool

    init(event: Swarm.Event, base: String? = nil, face: SwarmFace? = nil, dimmed: Bool = false,
         fresh: Bool = false) {
        self.event = event
        self.base = base
        self.face = face
        self.dimmed = dimmed
        _landed = State(initialValue: !fresh)
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: icon)
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(iconColour)
                .frame(width: Space.lg)
            words
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let merge = event.merge, merge.added + merge.removed > 0 {
                DiffPair(added: merge.added, removed: merge.removed)
                    .fixedSize()
            }
            Spacer(minLength: Space.sm)
            Text(event.date, format: .dateTime.hour().minute())
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
        .padding(.horizontal, Space.md)
        .frame(height: SwarmMetrics.eventRow)
        .contentShape(Rectangle())
        .opacity(dimmed ? LoomInk.row : 1)
        .offset(x: landed ? 0 : -Space.md)
        .opacity(landed ? 1 : 0)
        .motion(Motion.hover, value: dimmed)
        .onAppear {
            guard !landed else { return }
            guard !reduceMotion else { return landed = true }
            withAnimation(Motion.reveal.delay(Motion.wireRunDuration)) { landed = true }
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch event.kind {
        case .joined: "plus"
        case .merged: "arrow.triangle.merge"
        case .removed: "minus"
        case .stopped: "stop.fill"
        case .reported: "doc.text"
        }
    }

    private var iconColour: Color {
        switch event.kind {
        case .merged: Theme.addition
        case .stopped: Theme.deletion
        case .reported: Theme.accent
        case .joined, .removed: Color(nsColor: .tertiaryLabelColor)
        }
    }

    private var words: Text {
        let name = Text("@\(event.member)").fontWeight(.semibold).foregroundStyle(.primary)
        switch event.kind {
        case .joined:
            return name + Text(" joined on \(event.agent.title)")
                + Text(face.map { " as \($0.personality.title)" } ?? "")
        case .merged:
            let commits = event.merge.map { ", " + counted($0.commits, "commit") } ?? ""
            return Text("Merged ") + name + Text(base.map { " into \($0)" } ?? "") + Text(commits)
        case .removed:
            return name + Text(" stood down")
        case .stopped:
            let names = event.stopped.map { Text("@\($0)").fontWeight(.semibold).foregroundStyle(.primary) }
            let list = names.enumerated().reduce(Text("")) { line, next in
                line + Text(next.offset == 0 ? "" : ", ") + next.element
            }
            return Text("You stopped ") + list
        case .reported:
            return name + Text(" wrote the report")
        }
    }
}

// The line that closes a board still at work: the present moment, where every open lane
// ends in the mark for what its member is doing.
struct SwarmNowRow: View {
    var body: some View {
        HStack(spacing: Space.md) {
            Text("NOW").capsText().foregroundStyle(Theme.accent)
            Hairline()
            TimelineView(.everyMinute) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
            }
            .fixedSize()
        }
        .frame(height: SwarmMetrics.nowRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now")
    }
}

// The last line of a finished board: what the team's work came to. It wears the accent,
// not the merge purple, which only a pull request wears.
struct SwarmReceipt: View {
    let merged: Int
    let total: Swarm.Merge
    var base: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        HStack(spacing: Space.lg) {
            Circle()
                .fill(Theme.accentFill)
                .frame(width: ControlHeight.xl, height: ControlHeight.xl)
                .overlay {
                    SwarmTick()
                        .trim(from: 0, to: drawn ? 1 : 0)
                        .stroke(Theme.onFill, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .padding(Space.md + Space.xxs)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("\(counted(merged, "branch", plural: "branches")) merged" + (base.map { " into \($0)" } ?? ""))
                    .font(Typography.label)
                    .lineLimit(2)
                // In a narrow pane the last fact gives way before any of them is cut short.
                ViewThatFits(in: .horizontal) {
                    facts(stoodDown: true)
                    facts(stoodDown: false)
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.card)
        .surface(Theme.card, cornerRadius: Radius.card, border: Theme.dotOn.opacity(0.4))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("swarm-receipt")
        .onAppear {
            guard !reduceMotion else { return drawn = true }
            withAnimation(Motion.draw.delay(Motion.revealDuration)) { drawn = true }
        }
    }

    private func facts(stoodDown: Bool) -> some View {
        HStack(spacing: Space.sm) {
            DiffPair(added: total.added, removed: total.removed)
            StatusDot()
            Text(counted(total.commits, "commit")).font(Typography.data).foregroundStyle(.secondary)
            if stoodDown {
                StatusDot()
                Text("team stood down").font(Typography.data).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
    }
}
