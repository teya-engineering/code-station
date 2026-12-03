import SwiftUI

// The swarm a session belongs to, beside its chat: who is on the team and what each is
// doing, the board every member talks on, and the members one by one. It follows the
// session it sits in, so a worker's pane shows the same board as its coordinator's.
struct SwarmPane: View {
    enum Page: String, CaseIterable {
        case board, team

        var title: String { self == .board ? "Board" : "Team" }
        var icon: String { self == .board ? "text.bubble" : "person.3" }
    }

    let sessionID: UUID
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .board
    // The newest post when the pane was last closed, which is where the New line stays
    // while the pane is open.
    @State private var seenThrough: Int?
    // The posts opened to their full text. Every post starts folded to its first lines,
    // so the board reads as an overview of who said what to whom.
    @State private var unfolded: Set<Int> = []
    // The member whose posts are the only ones shown, picked on the floor.
    @State private var filter: String?
    @State private var pulse: FloorPulse?
    @State private var floorFolded = false
    // Counts the merges carried across the floor, so each has a number no post has.
    @State private var merges = 0
    @State private var progress: [String: SwarmGit.Progress] = [:]
    @State private var atBottom = true
    @State private var missed = 0
    @State private var note = TransientNote()
    @Namespace private var track

    var body: some View {
        if let swarms, let (swarm, member) = swarms.membership(of: sessionID) {
            let asking = swarm.live.filter { runner.question($0.sessionID) != nil }
            VStack(spacing: 0) {
                header(swarm, viewer: member, swarms: swarms)
                status(swarm, asking: asking.count, swarms: swarms)
                let faces = faces(of: swarm)
                floor(swarm, swarms: swarms, faces: faces)
                Divider().overlay(Theme.hairline)
                pages(asking: asking.count)
                Group {
                    switch page {
                    case .board: board(swarm, viewer: member, asking: asking.first, faces: faces)
                    case .team: team(swarm, swarms: swarms, faces: faces)
                    }
                }
                .transition(.headerPage(reduceMotion: reduceMotion))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .motion(Motion.reveal, value: page)
            .background(Theme.background)
            .headerNote(note, top: Theme.subHeaderHeight + Space.sm, trailing: Space.md)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Swarm")
            .onAppear { if seenThrough == nil { seenThrough = swarms.seenPosts[sessionID] } }
            .onChange(of: swarm.posts.count) { old, new in
                guard new > old, let post = swarm.posts.last else { return }
                pulse = FloorPulse(id: post.number, from: post.from, to: post.to, kind: Self.pulseKind(post.kind))
            }
            // A merge is carried from the worker to the coordinator, the way its work was.
            .onChange(of: swarm.team.filter { $0.merged != nil }.map(\.name)) { old, new in
                guard let name = new.last(where: { !old.contains($0) }),
                      let lead = swarm.coordinator else { return }
                merges += 1
                pulse = FloorPulse(id: -merges, from: name, to: [lead.name], kind: .merge)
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

    private func tileStanding(_ member: Swarm.Member, swarms: SwarmStore) -> MemberTile.Standing {
        switch standing(member, swarms: swarms) {
        case .needsYou: .needsYou
        case .working: .working
        case .standingBy: member.merged == nil ? .waiting : .merged
        case .stoodDown: .gone(merged: member.merged != nil)
        }
    }

    // Git is asked again whenever a member starts or stops, since a turn is what moves
    // a branch.
    private func progressKey(_ swarm: Swarm, swarms: SwarmStore) -> String {
        swarm.team.map { "\($0.name):\(swarms.state(of: $0).rawValue):\($0.merged?.commits ?? 0)" }
            .joined(separator: ",")
    }

    // MARK: - Header

    private func header(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> some View {
        HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
            SheetTitle(name: swarm.title, count: swarm.live.count) {
                if page == .board, !swarm.posts.isEmpty {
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
                Button { page = .team } label: {
                    reading(asking, asking == 1 ? "needs you" : "need you", dot: Theme.attention,
                            ink: Theme.attentionText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverLift()
                .transition(.fadeIn)
                .accessibilityHint("Shows the team")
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

    // MARK: - Floor

    private func faces(of swarm: Swarm) -> [String: SwarmFace] {
        Dictionary(swarm.members.map { member in
            (member.name, SwarmFace(member, session: store.session(member.sessionID),
                                    avatars: appSettings.agentAvatars))
        }, uniquingKeysWith: { first, _ in first })
    }

    private func floor(_ swarm: Swarm, swarms: SwarmStore, faces: [String: SwarmFace]) -> some View {
        // A member removed with nothing merged leaves the floor; one whose work stayed
        // keeps its place and its tick.
        let shown = swarm.team.filter { !$0.removed || $0.merged != nil }
        let lead = swarm.coordinator ?? swarm.members[0]
        return TeamFloor(
            lead: floorMember(lead, swarms: swarms, faces: faces),
            leadDetail: [lead.agent.title, lead.model].compactMap { $0 }.joined(separator: " · "),
            members: shown.map { floorMember($0, swarms: swarms, faces: faces) },
            selection: filter,
            pulse: pulse,
            finished: swarm.isFinished,
            waitingNote: "Reading the code to split the task",
            folded: $floorFolded) { name in
                filter = name
                if name != nil { page = .board }
            }
    }

    private func floorMember(_ member: Swarm.Member, swarms: SwarmStore,
                             faces: [String: SwarmFace]) -> FloorMember {
        let face = faces[member.name] ?? SwarmFace(member, session: nil, avatars: [])
        return FloorMember(id: member.name, image: face.image, colour: face.colour, role: face.role,
                           standing: tileStanding(member, swarms: swarms),
                           detail: "\(member.role.rawValue) on \(member.agent.title)",
                           bot: face.personality.title, lines: face.personality.workingWords)
    }

    static func tileRole(_ role: Swarm.Role) -> MemberTile.Role {
        switch role {
        case .coordinator: .lead
        case .worker: .worker
        case .verifier: .checker
        }
    }

    private static func pulseKind(_ kind: Swarm.Post.Kind?) -> FloorPulse.Kind {
        switch kind {
        case .problem: .problem
        case .signOff: .signOff
        case .brief, nil: .post
        }
    }

    // MARK: - Pages

    private func pages(asking: Int) -> some View {
        HStack(spacing: Space.xs) {
            ForEach(Page.allCases, id: \.self) { choice in
                ChoicePill(title: choice.title, selected: page == choice, thumb: track,
                           fills: true, icon: choice.icon,
                           count: choice == .team && asking > 0 ? asking : nil) {
                    page = choice
                }
                .accessibilityIdentifier("swarm-tab-\(choice.rawValue)")
            }
        }
        .padding(Space.xxs)
        .surface(Theme.field, cornerRadius: Radius.control, border: .clear)
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.md + Space.xxs)
        .padding(.bottom, Space.xxs)
        .motion(Motion.control, value: page)
    }

    // MARK: - Board

    private func board(_ swarm: Swarm, viewer: Swarm.Member, asking: Swarm.Member?,
                       faces: [String: SwarmFace]) -> some View {
        let feed = swarm.feed.filter { item in filter.map(item.involves) ?? true }
        return VStack(spacing: 0) {
            if let asking {
                HStack(spacing: Space.md) {
                    Circle().fill(Theme.attention)
                        .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                    (Text("@\(asking.name)").fontWeight(.semibold) + Text(" is waiting for you before it goes on."))
                        .font(Typography.detail)
                        .foregroundStyle(Theme.attentionText)
                        .lineLimit(2)
                    Spacer(minLength: Space.sm)
                    ActionButton(title: "Review", tone: .outlined, height: ControlHeight.sm) { page = .team }
                }
                .padding(.leading, Space.md + Space.xxs)
                .padding(.trailing, Space.md)
                .padding(.vertical, Space.sm + 1)
                .washSurface(tint: Theme.attention)
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.md)
                .transition(.fadeIn)
            }
            if let filter {
                HStack(spacing: Space.md) {
                    if let face = faces[filter] {
                        BobbleHead(image: face.image, colour: face.colour, role: face.role)
                    }
                    (Text(feed.isEmpty ? "No posts with " : "Only posts with ").foregroundStyle(.secondary)
                        + Text("@\(filter)").fontWeight(.semibold))
                        .font(Typography.detail)
                        .lineLimit(1)
                    Spacer(minLength: Space.sm)
                    InlineLink(title: "Show the whole board") { self.filter = nil }
                }
                .padding(.horizontal, Space.lg + Space.xxs)
                .padding(.top, Space.md + Space.xxs)
                .transition(.fadeIn)
                .accessibilityIdentifier("swarm-filter")
            }
            if feed.isEmpty {
                PaneMessage(icon: "text.bubble",
                            title: filter == nil ? "No posts yet" : "No posts with @\(filter ?? "")",
                            detail: filter == nil ? "The coordinator's briefs and every report land here."
                                : "Pick the figure again to see the whole board.") { EmptyView() }
            } else {
                feedList(feed, in: swarm, viewer: viewer, faces: faces)
            }
        }
        .motion(Motion.reveal, value: asking?.name)
        .motion(Motion.reveal, value: filter)
    }

    private func feedList(_ feed: [Swarm.FeedItem], in swarm: Swarm, viewer: Swarm.Member,
                          faces: [String: SwarmFace]) -> some View {
        let firstNew = seenThrough.flatMap { seen in
            seen > 0 ? swarm.posts.first { $0.number > seen }?.number : nil
        }
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.md) {
                    ForEach(feed) { item in
                        switch item {
                        case .post(let post):
                            if post.number == firstNew {
                                SectionRule("NEW", tint: Theme.accent)
                                    .accessibilityLabel("New posts")
                            }
                            SwarmPostRow(post: post, viewer: viewer.name,
                                         isUnfolded: unfoldedBinding(post.number),
                                         face: faces[post.from])
                                .id(item.id)
                                .transition(.fadeIn)
                        case .event(let event):
                            SwarmEventRow(event: event, base: swarms?.baseBranch(of: swarm.id),
                                          face: faces[event.member])
                                .id(item.id)
                                .transition(.fadeIn)
                        }
                    }
                    if swarm.isFinished, filter == nil, let total = swarm.mergedTotal {
                        SwarmReceipt(merged: swarm.team.count { $0.merged != nil }, total: total,
                                     base: swarms?.baseBranch(of: swarm.id),
                                     crew: swarm.team.filter { $0.merged != nil }.compactMap { faces[$0.name] })
                            .id(Self.receiptID)
                            .transition(.fadeIn)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.md + Space.xxs)
                .padding(.bottom, Space.xl)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - ControlHeight.xl
            } action: { _, bottom in
                atBottom = bottom
                if bottom { missed = 0 }
            }
            .motion(Motion.reveal, value: feed.count)
            .onAppear { reader.scrollTo(feed.last?.id, anchor: .bottom) }
            .onChange(of: feed.last?.id) {
                // A reader who has scrolled up to read stays where they are, and is told
                // how much has arrived below.
                if atBottom {
                    reader.scrollTo(swarm.isFinished ? Self.receiptID : feed.last?.id, anchor: .bottom)
                } else if case .post = feed.last {
                    missed += 1
                }
            }
            .overlay(alignment: .bottom) {
                if missed > 0 {
                    Button {
                        missed = 0
                        withAnimation(reduceMotion ? nil : Motion.reveal) {
                            reader.scrollTo(feed.last?.id, anchor: .bottom)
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

    private static let receiptID = "receipt"

    private func unfoldedBinding(_ number: Int) -> Binding<Bool> {
        Binding(get: { unfolded.contains(number) },
                set: { open in
                    if open { unfolded.insert(number) } else { unfolded.remove(number) }
                })
    }

    // MARK: - Team

    private func team(_ swarm: Swarm, swarms: SwarmStore, faces: [String: SwarmFace]) -> some View {
        let grouped = Dictionary(grouping: swarm.team) { standing($0, swarms: swarms) }
        var index = 0
        func next() -> Int { index += 1; return index }
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.md) {
                if let coordinator = swarm.coordinator {
                    memberRow(coordinator, in: swarm, swarms: swarms, face: faces[coordinator.name], index: 0)
                }
                ForEach(Swarm.Standing.allCases, id: \.self) { standing in
                    if let members = grouped[standing], !members.isEmpty {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            SectionRule(title: standing.title.uppercased(),
                                        dot: standing == .needsYou ? Theme.attention : nil,
                                        pulses: standing == .working,
                                        tint: standing == .needsYou ? Theme.attentionText : nil) {
                                CountBadge(count: members.count)
                            }
                            .padding(.horizontal, Space.sm)
                            .padding(.bottom, Space.xs)
                            ForEach(members) { member in
                                memberRow(member, in: swarm, swarms: swarms, face: faces[member.name],
                                          index: next())
                            }
                        }
                        .transition(.fadeIn)
                    }
                }
                if swarm.team.isEmpty {
                    Text("The coordinator adds workers and a verifier once it has split the task.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.md)
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.top, Space.md + Space.xxs)
            .padding(.bottom, Space.xl)
        }
    }

    @ViewBuilder
    private func memberRow(_ member: Swarm.Member, in swarm: Swarm, swarms: SwarmStore,
                           face: SwarmFace?, index: Int) -> some View {
        let standing = standing(member, swarms: swarms)
        let isViewer = member.sessionID == sessionID
        SwarmMemberRow(member: member, standing: standing, face: face,
                       // The line changes when a post lands, not on a clock.
                       turn: swarm.posts.count,
                       latest: swarm.latestPost(by: member.name),
                       isViewer: isViewer,
                       branch: swarms.branch(of: member),
                       progress: member.merged.map {
                           SwarmGit.Progress(commits: $0.commits, added: $0.added, removed: $0.removed)
                       } ?? progress[member.name],
                       open: standing == .stoodDown || isViewer ? nil : { store.selectSession(member.sessionID) })
            .arrivesInTurn(index)
            .motion(Motion.control, value: standing)
            .accessibilityIdentifier("swarm-member-\(member.name)")
        if standing == .needsYou, let request = runner.question(member.sessionID) {
            ask(request, from: member)
        }
    }

    // A waiting member's question, answered where the team is read, so the person does
    // not have to open the member's session to let it go on.
    private func ask(_ request: PermissionRequest, from member: Swarm.Member) -> some View {
        let session = store.session(member.sessionID)
        return VStack(alignment: .leading, spacing: Space.sm) {
            PermissionCard(request: request,
                           workingDirectories: session.map(store.workingDirectories(for:)) ?? [],
                           projectPath: session.flatMap { store.workingDirectory(for: $0) } ?? "") { answer in
                runner.answer(request, with: answer, sessionID: member.sessionID)
            }
            .id(request.id)
            InlineLink(title: "Open its session", icon: "arrow.right") {
                store.selectSession(member.sessionID)
            }
            .padding(.leading, Space.sm)
        }
        .padding(.leading, SwarmMetrics.teamFigure + Space.md + Space.sm)
        .padding(.trailing, Space.sm)
        .padding(.bottom, Space.sm)
        .transition(.fadeIn)
        .accessibilityIdentifier("swarm-ask-\(member.name)")
    }
}

// One post: who wrote it, who it reached, what it is for, its number and time, and what
// it said. Folded, it shows the first lines of what it said; open, all of it.
struct SwarmPostRow: View {
    static let foldedLines = 2
    // How long after it was posted a post still counts as having just arrived.
    private static let fresh: TimeInterval = 2

    let post: Swarm.Post
    // The member whose pane this is, whose name is picked out where it is addressed.
    let viewer: String
    @Binding var isUnfolded: Bool
    // Who wrote the post, for the head that leads it. Nil draws the row without one.
    var face: SwarmFace? = nil

    @State private var arrived = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs + Space.xxs) {
            DisclosureHeader(isExpanded: $isUnfolded, show: "Show the whole post", hide: "Fold the post") {
                headerLine
            }
            // One text that gives up its line limit, rather than two swapped, so opening
            // a post grows the card in place. Folded, its line breaks become spaces, so
            // the first lines are words rather than the blank line under a heading.
            Text(isUnfolded ? post.text : folded)
                .font(Typography.body)
                .foregroundStyle(isUnfolded ? .primary : .secondary)
                .lineLimit(isUnfolded ? nil : Self.foldedLines)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .smoothlyResizes(when: isUnfolded)
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A post that has just landed is marked once in its author's colour.
        .washes(on: arrived, colour: face?.colour ?? Theme.brand, strength: 0.16,
                cornerRadius: Radius.card, outset: 0)
        .cardSurface()
        .onAppear {
            if Date().timeIntervalSince(post.date) < Self.fresh { arrived += 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swarm-post-\(post.number)")
    }

    private var folded: String {
        post.text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    // In a narrow pane the recipients give way first, then the author; the number and the
    // time stay whole.
    private var headerLine: some View {
        HStack(spacing: Space.sm) {
            if let face {
                BobbleHead(image: face.image, colour: face.colour, role: face.role)
                    .padding(.vertical, -Space.xs)
            }
            Text("@\(post.from)").font(Typography.label)
                .lineLimit(1)
                .layoutPriority(1)
            Image(systemName: "arrow.right").font(Typography.caption).foregroundStyle(.tertiary)
            Text(post.to.map { "@\($0)" }.joined(separator: ", "))
                .font(Typography.caption.weight(post.to.contains(viewer) ? .semibold : .regular))
                .foregroundStyle(post.to.contains(viewer) ? Theme.accent : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let kind = post.kind {
                kindChip(kind)
            }
            Spacer(minLength: Space.sm)
            Text("#\(post.number)").font(Typography.data).foregroundStyle(.tertiary)
                .fixedSize()
            Text(post.date, format: .dateTime.hour().minute())
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .fixedSize()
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

// Something that happened to the team, as a quiet line between the posts around it.
struct SwarmEventRow: View {
    let event: Swarm.Event
    // The branch a merge went into, where the coordinator has one.
    var base: String? = nil
    var face: SwarmFace? = nil

    var body: some View {
        HStack(spacing: Space.sm + 1) {
            Image(systemName: icon)
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(event.kind == .merged ? Theme.addition : Color(nsColor: .tertiaryLabelColor))
                .frame(width: Space.lg)
            if let face {
                BobbleHead(image: face.image, colour: face.colour, role: face.role,
                           standing: event.kind == .removed ? .gone(merged: false) : nil,
                           width: SwarmMetrics.eventHead)
            }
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
        .padding(.horizontal, Space.xs)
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
                    Tick()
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

    private struct Tick: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.12))
            return path
        }
    }
}

// One member: its bobblehead, name and role, what it is doing, the agent it runs on, its
// bot and a line that bot says, where its work stands and the last thing it posted. The
// row opens the member's session.
struct SwarmMemberRow: View {
    let member: Swarm.Member
    let standing: Swarm.Standing
    // Nil draws the member's plain tile, for a row with no bot to show.
    var face: SwarmFace? = nil
    // Picks which of the bot's lines a working member says.
    var turn = 0
    let latest: Swarm.Post?
    var isViewer = false
    var branch: String? = nil
    var progress: SwarmGit.Progress? = nil
    // Nil for a member with no session to open: one that is gone, or the one being read.
    var open: (() -> Void)? = nil

    @State private var hovering = false

    var body: some View {
        Group {
            if let open {
                Button(action: open) { label }
                    .buttonStyle(.plain)
                    .hoverFill()
                    .accessibilityHint("Opens its session")
            } else {
                label
            }
        }
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
    }

    private var label: some View {
        HStack(alignment: .top, spacing: Space.md + Space.xxs) {
            if let face {
                Bobblehead(image: face.image, colour: face.colour, role: face.role, standing: tileStanding,
                           width: SwarmMetrics.teamFigure, surface: Theme.background)
            } else {
                MemberTile(colour: member.agent.tint, role: SwarmPane.tileRole(member.role), name: member.name,
                           standing: tileStanding, side: SwarmMetrics.tile, surface: Theme.background)
                    .frame(width: SwarmMetrics.teamFigure)
            }
            VStack(alignment: .leading, spacing: Space.xxs + 1) {
                // In a narrow pane the role's chip gives way before the name does. The
                // tile's shape still says the role.
                ViewThatFits(in: .horizontal) {
                    topLine(showsRole: true)
                    topLine(showsRole: false)
                }
                Text([member.agent.title, member.model].compactMap { $0 }.joined(separator: " · "))
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let face {
                    persona(face.personality)
                }
                work
                if let latest {
                    Text("#\(latest.number) " + (latest.text.split(separator: "\n").first.map(String.init) ?? ""))
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(Space.md)
        .opacity(standing == .stoodDown ? 0.6 : 1)
        .overlay(alignment: .bottom) {
            if standing == .working {
                CometLine(colour: Theme.dotOn)
                    .frame(height: LoadingMetrics.rule)
                    .padding(.leading, SwarmMetrics.teamFigure + Space.md * 2 + Space.xxs)
                    .padding(.trailing, Space.md)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func topLine(showsRole: Bool) -> some View {
        HStack(spacing: Space.sm) {
            Text("@\(member.name)").font(Typography.label)
                .foregroundStyle(standing == .stoodDown ? .secondary : .primary)
                .lineLimit(1)
                .fixedSize(horizontal: showsRole, vertical: false)
            if showsRole {
                MonoChip(text: member.role.rawValue.uppercased(),
                         tint: member.role == .coordinator ? Theme.accent : nil)
            }
            if isViewer {
                MonoChip(text: "YOU", bordered: true)
            }
            Spacer(minLength: Space.sm)
            if hovering, open != nil {
                HStack(spacing: Space.xxs) {
                    Text("Open session").font(Typography.caption.weight(.semibold))
                    Image(systemName: "chevron.right").font(Typography.micro)
                }
                .foregroundStyle(Theme.accent)
                .fixedSize()
                .transition(.opacity)
            } else {
                Text(stateWord).capsText().foregroundStyle(stateInk)
                    .fixedSize()
                    .contentTransition(.opacity)
                    .transition(.opacity)
            }
        }
    }

    // The member's bot and what it has to say: a line it says while it works, or the
    // sentence that describes it.
    private func persona(_ personality: AgentPersonality) -> some View {
        let words = personality.workingWords
        let line = standing == .working && !words.isEmpty
            ? words[(member.name.count + turn) % words.count] + "\u{2026}" : personality.detail
        return HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Text(personality.title).font(Typography.caption.weight(.semibold)).fixedSize()
            Text(line)
                .font(.serif(Typography.Size.detail, .regular))
                .italic()
                .foregroundStyle(.secondary)
                .truncationMode(.tail)
                .contentTransition(.opacity)
        }
        .lineLimit(1)
    }

    // Where the member's work stands: a worker's branch and how far it has got, and for
    // a verifier that it only reads.
    @ViewBuilder private var work: some View {
        switch member.role {
        case .coordinator:
            EmptyView()
        case .verifier:
            Text("reads every worker's branch, writes nothing")
                .font(Typography.data)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .worker:
            HStack(spacing: Space.sm) {
                if let branch {
                    Text(branch)
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                if let progress, progress.commits > 0 {
                    DiffPair(added: progress.added, removed: progress.removed)
                        .fixedSize()
                    Text(counted(progress.commits, "commit"))
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                } else if standing != .stoodDown {
                    Text("no commits yet")
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
        }
    }

    private var tileStanding: MemberTile.Standing {
        switch standing {
        case .needsYou: .needsYou
        case .working: .working
        case .standingBy: member.merged == nil ? .waiting : .merged
        case .stoodDown: .gone(merged: member.merged != nil)
        }
    }

    private var stateWord: String {
        switch standing {
        case .needsYou: "NEEDS YOU"
        case .working: "WORKING"
        case .standingBy: member.merged == nil ? "WAITING" : "MERGED"
        case .stoodDown: member.merged == nil ? "REMOVED" : "MERGED"
        }
    }

    private var stateInk: Color {
        switch standing {
        case .needsYou: Theme.attentionText
        case .working: Theme.addition
        case .standingBy, .stoodDown: Color(nsColor: .tertiaryLabelColor)
        }
    }
}
