import SwiftUI

// The swarm a session belongs to, beside its chat, drawn as a branch graph: each member
// is a lane, each post is a thread across lanes, and time runs down the page. It says at
// a glance who is stuck or needs the person, what was said, and how far the work is from
// merged. It follows the session it sits in, so a worker's pane shows the same board as
// its coordinator's.
struct SwarmPane: View {
    // How long after it happened something still counts as having just happened, and
    // plays its arrival.
    static let fresh: TimeInterval = 2

    let sessionID: UUID
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // The posts opened to their full text. Every post starts folded to its first lines,
    // so the board reads as an overview of who said what to whom.
    @State private var unfolded: Set<Int> = []
    // The member whose lane and posts stay lit while the rest dim, picked by its head.
    @State private var picked: String?
    // The row under the pointer.
    @State private var hovered: String?
    @State private var plays: [String: HeadPlays] = [:]
    @State private var bursts = 0
    @State private var progress: [String: SwarmGit.Progress] = [:]
    @State private var atBottom = true
    @State private var missed = 0
    @State private var width = SwarmMetrics.paneWidth
    @State private var dockHeight: CGFloat = 0
    @State private var note = TransientNote()
    @FocusState private var cardFocused: Bool

    var body: some View {
        if let swarms, let (swarm, member) = swarms.membership(of: sessionID) {
            let asking = swarm.live.filter { runner.question($0.sessionID) != nil }
            let loom = Loom(swarm)
            let seats = swarm.seats
            let layout = LoomLayout(lanes: max(seats.count, loom.names.count))
            let heads = heads(of: swarm, viewer: member, loom: loom, swarms: swarms)
            let picked = picked.flatMap { heads[$0] == nil ? nil : $0 }
            let focus = loom.focus(hovered: hovered, picked: picked)
            VStack(spacing: 0) {
                header(swarm, viewer: member, swarms: swarms)
                status(swarm, asking: asking.count, swarms: swarms)
                VStack(spacing: 0) {
                    SwarmHeads(seats: seats, heads: heads, layout: layout, picked: picked, focus: focus,
                               plays: plays) { name in
                        self.picked = picked == name ? nil : name
                    }
                    feed(swarm, loom: loom, layout: layout, heads: heads, viewer: member,
                         focus: focus, lit: picked.map(loom.rows(with:)), swarms: swarms)
                }
                .overlay(alignment: .topLeading) {
                    if let picked, let head = heads[picked],
                       let seat = seats.firstIndex(where: { $0.member == picked }) {
                        card(head, in: swarm, swarms: swarms,
                             centre: SwarmHeads.centre(of: seat, among: seats.count, width: width))
                            .transition(.popover(reduceMotion: reduceMotion))
                            .id(picked)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let first = asking.first, let request = runner.question(first.sessionID) {
                        dock(request, from: first, face: heads[first.name]?.face, others: asking.count - 1)
                            .transition(.drawer(from: .bottom, reduceMotion: reduceMotion))
                    }
                }
                .overlay {
                    if bursts > 0, !reduceMotion {
                        Confetti(origin: CGPoint(x: SwarmHeads.centre(of: 0, among: seats.count, width: width),
                                                 y: Space.md + SwarmMetrics.seatHead / 2))
                            .id(bursts)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .clipped()
            }
            .motion(Motion.reveal, value: picked)
            .motion(Motion.arrive, value: asking.first?.name)
            .background(Theme.background)
            .headerNote(note, top: Theme.subHeaderHeight + Space.sm, trailing: Space.md)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Swarm")
            .onChange(of: swarm.posts.count) { old, new in
                guard new > old, let post = swarm.posts.last else { return }
                land(post)
            }
            // A merge runs from the worker's lane into the coordinator's, which answers it.
            .onChange(of: swarm.team.filter { $0.merged != nil }.map(\.name)) { old, new in
                guard new.contains(where: { !old.contains($0) }), let lead = swarm.coordinator else { return }
                play(after: Motion.wireRunDuration) { plays[lead.name, default: HeadPlays()].hops += 1 }
            }
            .onChange(of: swarm.isFinished) { _, finished in
                if finished { bursts += 1 }
            }
            .onChange(of: asking.isEmpty) { _, none in
                if none { dockHeight = 0 }
            }
            .task(id: progressKey(swarm, swarms: swarms)) {
                progress = await swarms.progress(in: swarm.id)
            }
        }
    }

    // MARK: - Standing

    private func standing(_ member: Swarm.Member, swarms: SwarmStore) -> Swarm.Standing {
        Swarm.Standing(state: swarms.state(of: member),
                       asking: !member.removed && runner.question(member.sessionID) != nil)
    }

    // Every member that ever joined, with its face, where it stands and its lane.
    private func heads(of swarm: Swarm, viewer: Swarm.Member, loom: Loom,
                       swarms: SwarmStore) -> [String: SwarmHeads.Head] {
        Dictionary(swarm.members.map { member in
            (member.name, SwarmHeads.Head(
                member: member,
                face: SwarmFace(member, session: store.session(member.sessionID), avatars: appSettings.agentAvatars),
                standing: standing(member, swarms: swarms),
                lane: loom.names.firstIndex(of: member.name) ?? 0,
                isViewer: member.sessionID == viewer.sessionID))
        }, uniquingKeysWith: { first, _ in first })
    }

    // Git is asked again whenever a member starts or stops, since a turn is what moves
    // a branch.
    private func progressKey(_ swarm: Swarm, swarms: SwarmStore) -> String {
        swarm.team.map { "\($0.name):\(swarms.state(of: $0).rawValue):\($0.merged?.commits ?? 0)" }
            .joined(separator: ",")
    }

    static func tileRole(_ role: Swarm.Role) -> MemberTile.Role {
        switch role {
        case .coordinator: .lead
        case .worker: .worker
        case .verifier: .checker
        }
    }

    // MARK: - What a post sets off

    // A post that lands while the pane is watched: its author's head hops as the bead
    // sets off, and each head it reached hops once the thread has got there, or shakes
    // for a problem. The board is a log, so the post is read out too.
    private func land(_ post: Swarm.Post) {
        plays[post.from, default: HeadPlays()].hops += 1
        play(after: Motion.wireRunDuration * 2) {
            for name in post.to {
                if post.kind == .problem {
                    plays[name, default: HeadPlays()].shakes += 1
                } else {
                    plays[name, default: HeadPlays()].hops += 1
                }
            }
        }
        let line = post.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let kind = post.kind.map { $0.title + ". " } ?? ""
        AccessibilityNotification.Announcement(
            "\(kind)@\(post.from) to \(post.to.map { "@" + $0 }.joined(separator: ", ")): \(line)").post()
    }

    private func play(after delay: TimeInterval, _ act: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            act()
        }
    }

    // MARK: - Header

    private func header(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> some View {
        HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
            SheetTitle(name: swarm.title, count: swarm.live.count) {
                if !swarm.posts.isEmpty {
                    let allOpen = swarm.posts.allSatisfy { unfolded.contains($0.number) }
                    GlyphButton(icon: allOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                                side: ControlHeight.sm, active: allOpen) {
                        unfolded = allOpen ? [] : Set(swarm.posts.map(\.number))
                    }
                    .appTooltip(allOpen ? "Fold every post" : "Open every post")
                    .transition(.opacity)
                    .accessibilityIdentifier("swarm-fold-all")
                }
                GlyphButton(icon: "ellipsis", side: ControlHeight.sm)
                    .appTooltip("Swarm actions")
                    .appMenu { menu(swarm, viewer: viewer, swarms: swarms) }
                    .accessibilityLabel("Swarm actions")
                    .accessibilityIdentifier("swarm-actions")
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .appTooltip("Close the swarm pane")
            }
        }
        .padding(.leading, Space.lg + Space.xxs)
        .padding(.trailing, Space.md + Space.xxs)
        .headerBand(height: Theme.subHeaderHeight)
    }

    private func menu(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("Copy the board as text", icon: "doc.on.doc", disabled: swarm.posts.isEmpty) {
                Pasteboard.copy(Swarm.transcript(of: swarm.posts))
                note.show("Copied the board", icon: "doc.on.doc")
            }]
        // Only the session that leads the swarm can stop it or end it.
        guard viewer.role == .coordinator else { return entries }
        let running = swarm.live.count { swarms.state(of: $0) == .active }
        if running > 0 {
            entries.append(.item("Stop every member's turn", icon: "stop.circle") {
                let stopped = swarms.stopAll(swarm.id)
                note.show("Stopped \(counted(stopped, "turn"))", icon: "stop.circle")
            })
        }
        entries.append(.separator)
        entries.append(.item("End swarm…", kind: .destructive, icon: "xmark") { confirmEnd(swarm, swarms: swarms) })
        return entries
    }

    // Ending takes the members, their worktrees and the board. The dialog is built once
    // git has said whether any member still holds work that was never merged, since that
    // work is the one thing that cannot be had back.
    private func confirmEnd(_ swarm: Swarm, swarms: SwarmStore) {
        let session = store.session(sessionID)
        let workspace = session?.workspaceID.flatMap { store.workspace($0) }
        let subject = workspace.map { Dialog.Impact.Subject(name: $0.name, kind: .workspace, empty: $0.projectIDs.isEmpty) }
            ?? session.flatMap { store.project($0.projectID) }.map { Dialog.Impact.Subject(name: $0.name) }
        let members = swarm.team.filter { !$0.removed }
        let base = swarms.baseBranch(of: swarm.id)
        Task {
            let unmerged = await swarms.unmerged(in: swarm.id)
            var rows: [Dialog.Impact.Row] = []
            if !members.isEmpty {
                let names = members.prefix(2).map { "@\($0.name)" }.joined(separator: " ")
                    + (members.count > 2 ? " +\(members.count - 2)" : "")
                rows.append(.init(title: "\(counted(members.count, "member session")) and their worktrees",
                                  detail: names))
            }
            rows.append(.init(title: "The board and its \(counted(swarm.posts.count, "post"))", detail: ""))
            rows.append(.init(title: "This session and its conversation", detail: "", kept: true))
            rows.append(.init(title: "Everything already merged into \(base ?? "this session's checkout")",
                              detail: "", kept: true))
            let warning = unmerged.isEmpty ? nil
                : "\(unmerged.map { "@" + $0 }.joined(separator: ", ")) "
                    + (unmerged.count == 1 ? "has" : "have")
                    + " work that is not merged. It is deleted with the worktree and cannot be restored."
            dialogs.show(.impact("End this swarm?",
                                 message: "The coordinator goes back to being an ordinary session.",
                                 subject: subject, rows: rows, warning: warning, action: "End swarm") {
                Task {
                    if case .failure(let failure) = await swarms.end(swarm.id) {
                        dialogs.show(.notice("Could not end the swarm", message: failure.message))
                    }
                }
            })
        }
    }

    // MARK: - Status

    private func status(_ swarm: Swarm, asking: Int, swarms: SwarmStore) -> some View {
        let standings = swarm.members.map { standing($0, swarms: swarms) }
        let working = standings.count { $0 == .working }
        let standingBy = standings.count { $0 == .standingBy }
        return HStack(spacing: Space.lg) {
            if asking > 0 {
                reading(asking, asking == 1 ? "needs you" : "need you", dot: Theme.attention,
                        ink: Theme.attentionText)
                    .transition(.fadeIn)
            }
            if swarm.isFinished {
                reading(swarm.team.count { $0.merged != nil }, "merged", dot: Theme.dotOn)
            } else {
                HStack(spacing: Space.xs + 1) {
                    if working > 0 { PulsingDot() } else { Circle().fill(Theme.dotOff).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot) }
                    reading(working, "working")
                }
                reading(standingBy, "standing by")
            }
            reading(swarm.posts.count, swarm.posts.count == 1 ? "post" : "posts")
            Spacer(minLength: 0)
            if let finished = swarm.finishedAt {
                StatusValue(text: "Finished in " + ElapsedTime.reading(finished.timeIntervalSince(swarm.createdAt)))
                    .fixedSize()
            } else {
                ElapsedTime(since: swarm.createdAt, size: Typography.Size.caption)
                    .accessibilityLabel("Time since the swarm started")
            }
        }
        .lineLimit(1)
        .statusBand(padding: Space.lg + Space.xxs)
        .motion(Motion.control, value: standings)
        .motion(Motion.reveal, value: asking)
    }

    private func reading(_ count: Int, _ word: String, dot: Color? = nil, ink: Color? = nil) -> some View {
        HStack(spacing: Space.xs + 1) {
            if let dot {
                Circle().fill(dot).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
            }
            Text(verbatim: "\(count)")
                .font(Typography.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(ink ?? Color.primary)
                .contentTransition(.numericText(value: Double(count)))
            Text(word)
                .font(Typography.caption)
                .foregroundStyle(ink ?? Color.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Feed

    private func feed(_ swarm: Swarm, loom: Loom, layout: LoomLayout, heads: [String: SwarmHeads.Head],
                      viewer: Swarm.Member, focus: Loom.Focus?, lit: Set<String>?,
                      swarms: SwarmStore) -> some View {
        let tints = loom.names.map { heads[$0]?.face.colour ?? Theme.dotOff }
        let standings = loom.names.map { heads[$0]?.standing ?? .stoodDown }
        let end = loom.rows.last?.id
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(loom.rows) { row in
                        line(row, in: swarm, heads: heads, viewer: viewer, layout: layout, swarms: swarms,
                             dimmed: lit.map { !$0.contains(row.id) } ?? false)
                            .background(alignment: .topLeading) {
                                LoomGutter(row: row, layout: layout, tints: tints, anchor: Self.anchor(of: row),
                                           focus: focus, standings: standings, fresh: Self.isFresh(row))
                            }
                            .id(row.id)
                    }
                    if loom.rows.count == 1, !swarm.isFinished {
                        PaneMessage(icon: "text.bubble", title: "No posts yet",
                                    detail: "The coordinator is reading the code to split the task. "
                                        + "Its briefs and every report land here.") { EmptyView() }
                            .padding(.leading, layout.gutter)
                            .padding(.top, Space.xxxl)
                            .transition(.fadeIn)
                    }
                }
                .padding(.bottom, Space.xl + dockHeight)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - ControlHeight.xl
            } action: { _, bottom in
                atBottom = bottom
                if bottom { missed = 0 }
            }
            .onAppear { reader.scrollTo(end, anchor: .bottom) }
            .onChange(of: loom.rows.count) {
                // A reader who has scrolled up to read stays where they are, and is told
                // how much has arrived below.
                if atBottom {
                    reader.scrollTo(end, anchor: .bottom)
                } else if case .post = loom.rows.dropLast().last?.content {
                    missed += 1
                }
            }
            // The dock covers the foot of the feed, so a reader at the end is kept there.
            .onChange(of: dockHeight) {
                if atBottom { reader.scrollTo(end, anchor: .bottom) }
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
                    .padding(.bottom, Space.lg + dockHeight)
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
                         face: heads[post.from]?.face, dimmed: dimmed, fresh: Self.isFresh(row)) { inside in
                hover(row.id, inside)
            }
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
                             base: swarms.baseBranch(of: swarm.id),
                             crew: swarm.team.filter { $0.merged != nil }.compactMap { heads[$0.name]?.face })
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

    // MARK: - A member's card

    // The card drops from the head that opened it and points back at it. In a narrow
    // pane it gives up width before it leaves the pane.
    private func card(_ head: SwarmHeads.Head, in swarm: Swarm, swarms: SwarmStore, centre: CGFloat) -> some View {
        let member = head.member
        let cardWidth = min(SwarmMetrics.memberCard, width - Space.md * 2)
        let leading = max(Space.md, min(centre - cardWidth / 2, width - cardWidth - Space.md))
        return SwarmMemberCard(
            head: head,
            // The line changes when a post lands, not on a clock.
            turn: swarm.posts.count,
            branch: member.role == .coordinator ? swarms.baseBranch(of: swarm.id) : swarms.branch(of: member),
            progress: member.merged.map {
                SwarmGit.Progress(commits: $0.commits, added: $0.added, removed: $0.removed)
            } ?? progress[member.name],
            width: cardWidth,
            open: head.standing == .stoodDown || head.isViewer ? nil : { store.selectSession(member.sessionID) },
            close: { picked = nil })
            .overlay(alignment: .topLeading) {
                SwarmCardNotch()
                    .fill(Theme.card)
                    .overlay(SwarmCardNotch().stroke(Theme.border))
                    .frame(width: SwarmMetrics.cardNotch.width, height: SwarmMetrics.cardNotch.height)
                    .offset(x: centre - leading - SwarmMetrics.cardNotch.width / 2,
                            y: 1 - SwarmMetrics.cardNotch.height)
                    .accessibilityHidden(true)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($cardFocused)
            // The card takes the keys while it is open, so Escape puts it away.
            .onAppear { cardFocused = true }
            .onExitCommand { picked = nil }
            .offset(x: leading, y: SwarmMetrics.headsRow - Space.xs)
    }

    // MARK: - Needs you

    // A waiting member's question, answered where the board is read, so the person does
    // not have to open the member's session to let it go on. It rises over the foot of
    // the feed and leaves once it is answered.
    private func dock(_ request: PermissionRequest, from member: Swarm.Member, face: SwarmFace?,
                      others: Int) -> some View {
        let session = store.session(member.sessionID)
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                if let face {
                    BobbleHead(image: face.image, colour: face.colour, role: face.role, standing: .needsYou)
                }
                (Text("@\(member.name)").fontWeight(.semibold) + Text(" is waiting for you before it goes on."))
                    .font(Typography.detail)
                    .foregroundStyle(Theme.attentionText)
                    .lineLimit(2)
                Spacer(minLength: Space.sm)
                if others > 0 {
                    MonoChip(text: "+\(others) MORE", tint: Theme.attentionText)
                        .fixedSize()
                        .accessibilityLabel("\(counted(others, "more member")) waiting")
                }
            }
            ScrollView {
                PermissionCard(request: request,
                               workingDirectories: session.map(store.workingDirectories(for:)) ?? [],
                               projectPath: session.flatMap { store.workingDirectory(for: $0) } ?? "") { answer in
                    runner.answer(request, with: answer, sessionID: member.sessionID)
                }
                .id(request.id)
            }
            .scrollCap(ScrollCap.short)
            InlineLink(title: "Open its session", icon: "arrow.right") {
                store.selectSession(member.sessionID)
            }
        }
        .padding(Space.card)
        .floatingCard()
        .padding(Space.md)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swarm-ask-\(member.name)")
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
         fresh: Bool = false, hover: @escaping (Bool) -> Void = { _ in }) {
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
            Button { isUnfolded.toggle() } label: {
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
                        .onTapGesture { isUnfolded = true }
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
                .foregroundStyle(event.kind == .merged ? Theme.addition : Color(nsColor: .tertiaryLabelColor))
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
        }
    }
}

// The line that closes a board still at work: the present moment, where every open lane
// ends in the mark for what its member is doing.
struct SwarmNowRow: View {
    var body: some View {
        HStack(spacing: Space.md) {
            Text("NOW").capsText().foregroundStyle(Theme.accent)
            Rectangle().fill(Theme.hairline).frame(height: 1)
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
    // The members whose work was merged, as a row of heads.
    var crew: [SwarmFace] = []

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
            HStack(spacing: -Space.sm) {
                ForEach(Array(crew.enumerated()), id: \.offset) { index, face in
                    BobbleHead(image: face.image, colour: face.colour, role: face.role, standing: .merged,
                               width: SwarmMetrics.receiptHead)
                        .arrivesInTurn(index)
                }
            }
            .layoutPriority(-1)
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
