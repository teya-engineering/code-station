import SwiftUI

// The swarm a session belongs to, beside its chat: the board every member talks on, and
// who the members are. It follows the session it sits in, so a worker's pane shows the
// same board with that worker's unread posts under the New line.
struct SwarmPane: View {
    enum Page: String, CaseIterable {
        case board, members

        var title: String { self == .board ? "Board" : "Members" }
        var icon: String { self == .board ? "text.bubble" : "person.3" }
    }

    let sessionID: UUID
    let close: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page: Page = .board
    // Where this member had read up to when the pane opened, which is where the New line
    // stays while the pane is open, even as the member reads on.
    @State private var seenThrough: Int?
    // The posts opened to their full text. Every post starts folded to its first lines,
    // so the board reads as an overview of who said what to whom.
    @State private var unfolded: Set<Int> = []
    @Namespace private var track

    var body: some View {
        if let swarms, let (swarm, member) = swarms.membership(of: sessionID) {
            VStack(spacing: 0) {
                header(swarm)
                Group {
                    switch page {
                    case .board: board(swarm, viewer: member)
                    case .members: members(swarm, swarms: swarms)
                    }
                }
                .transition(.headerPage(reduceMotion: reduceMotion))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .motion(Motion.reveal, value: page)
            .background(Theme.background)
            .onAppear { if seenThrough == nil { seenThrough = member.readThrough } }
        }
    }

    // MARK: - Header

    private func header(_ swarm: Swarm) -> some View {
        VStack(spacing: 0) {
            SheetTitle(name: swarm.title, icon: "person.3", count: swarm.live.count) {
                if page == .board, !swarm.posts.isEmpty {
                    let allOpen = swarm.posts.allSatisfy { unfolded.contains($0.number) }
                    GlyphButton(icon: allOpen ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                                side: ControlHeight.sm) {
                        unfolded = allOpen ? [] : Set(swarm.posts.map(\.number))
                    }
                    .appTooltip(allOpen ? "Fold every post" : "Open every post")
                    .transition(.opacity)
                    .accessibilityIdentifier("swarm-fold-all")
                }
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .appTooltip("Close the swarm pane")
            }
            .padding(.horizontal, Space.lg)
            .headerBand(height: Theme.subHeaderHeight)
            HStack(spacing: Space.xs) {
                ForEach(Page.allCases, id: \.self) { choice in
                    ChoicePill(title: choice.title, selected: page == choice, thumb: track,
                               fills: true, icon: choice.icon) {
                        page = choice
                    }
                    .accessibilityIdentifier("swarm-tab-\(choice.rawValue)")
                }
            }
            .padding(Space.xxs)
            .surface(Theme.field, cornerRadius: Radius.control)
            .padding(Space.md)
            .motion(Motion.control, value: page)
        }
    }

    // MARK: - Board

    private func board(_ swarm: Swarm, viewer: Swarm.Member) -> some View {
        Group {
            if swarm.posts.isEmpty {
                PaneMessage(icon: "text.bubble", title: "No posts yet",
                            detail: "The coordinator's briefs and every report land here.") { EmptyView() }
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Space.md) {
                            ForEach(swarm.posts) { post in
                                if post.number == firstNew(in: swarm) {
                                    newLine
                                }
                                SwarmPostRow(post: post, viewer: viewer.name,
                                             isUnfolded: unfoldedBinding(post.number))
                                    .id(post.number)
                                    .transition(.fadeIn)
                            }
                        }
                        .padding(Space.md)
                    }
                    .motion(Motion.reveal, value: swarm.posts.count)
                    .onAppear { reader.scrollTo(swarm.posts.last?.number, anchor: .bottom) }
                    .onChange(of: swarm.posts.count) {
                        reader.scrollTo(swarm.posts.last?.number, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func unfoldedBinding(_ number: Int) -> Binding<Bool> {
        Binding(get: { unfolded.contains(number) },
                set: { open in
                    if open { unfolded.insert(number) } else { unfolded.remove(number) }
                })
    }

    private func firstNew(in swarm: Swarm) -> Int? {
        guard let seenThrough else { return nil }
        return swarm.posts.first { $0.number > seenThrough }?.number
    }

    private var newLine: some View {
        SectionRule("NEW", tint: Theme.accent)
            .accessibilityLabel("New posts")
    }

    // MARK: - Members

    private func members(_ swarm: Swarm, swarms: SwarmStore) -> some View {
        let others = swarm.members.filter { $0.role != .coordinator }
        let active = others.filter { swarms.state(of: $0) == .active }
        let waiting = others.filter { swarms.state(of: $0) == .waiting }
        let retired = others.filter { swarms.state(of: $0) == .killed }
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                if let coordinator = swarm.coordinator {
                    memberRow(coordinator, in: swarm, state: swarms.state(of: coordinator), index: 0)
                }
                group("Active", active, in: swarm, state: .active)
                group("Standing by", waiting, in: swarm, state: .waiting)
                group("Retired", retired, in: swarm, state: .killed)
                if others.isEmpty {
                    Text("The coordinator adds workers and a verifier once it has split the task.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Space.md)
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ members: [Swarm.Member], in swarm: Swarm,
                       state: Swarm.MemberState) -> some View {
        if !members.isEmpty {
            VStack(alignment: .leading, spacing: Space.sm) {
                SectionRule(title: title.uppercased(), pulses: state == .active) {
                    CountBadge(count: members.count)
                }
                ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
                    memberRow(member, in: swarm, state: state, index: index + 1)
                }
            }
            .transition(.fadeIn)
        }
    }

    private func memberRow(_ member: Swarm.Member, in swarm: Swarm, state: Swarm.MemberState,
                           index: Int) -> some View {
        Button {
            store.selectSession(member.sessionID)
        } label: {
            SwarmMemberRow(member: member, state: state, latest: swarm.latestPost(by: member.name),
                           isViewer: member.sessionID == sessionID)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state == .killed)
        .hoverFill()
        .arrivesInTurn(index)
        .motion(Motion.control, value: state)
        .accessibilityIdentifier("swarm-member-\(member.name)")
    }
}

// One post: its number, who wrote it, who it reached, when, and what it said. Folded, it
// shows the first lines of what it said; open, all of it.
struct SwarmPostRow: View {
    static let foldedLines = 2

    let post: Swarm.Post
    // The member whose pane this is, whose name is picked out where it is addressed.
    let viewer: String
    @Binding var isUnfolded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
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
        .cardSurface()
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
            Text("#\(post.number)").font(Typography.data).foregroundStyle(.tertiary)
                .fixedSize()
            Text("@\(post.from)").font(Typography.label)
                .lineLimit(1)
                .layoutPriority(1)
            Image(systemName: "arrow.right").font(Typography.caption).foregroundStyle(.tertiary)
            Text(post.to.map { "@\($0)" }.joined(separator: ", "))
                .font(Typography.caption)
                .foregroundStyle(post.to.contains(viewer) ? Theme.accent : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Space.sm)
            Text(post.date, format: .dateTime.hour().minute())
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
    }
}

// One member: whether it is working, its name and role, the agent it runs on, and the
// last thing it posted.
struct SwarmMemberRow: View {
    let member: Swarm.Member
    let state: Swarm.MemberState
    let latest: Swarm.Post?
    var isViewer = false

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Group {
                if state == .active {
                    PulsingDot()
                } else {
                    Circle().fill(state == .waiting ? Theme.dotOff : Theme.dotOff.opacity(0.4))
                        .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                }
            }
            .frame(height: Typography.Size.body + Space.xs)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    Text("@\(member.name)").font(Typography.label)
                        .foregroundStyle(state == .killed ? .secondary : .primary)
                        .lineLimit(1)
                    MonoChip(text: member.role.rawValue.uppercased(),
                             tint: member.role == .coordinator ? Theme.accent : nil)
                    if isViewer {
                        MonoChip(text: "YOU", bordered: true)
                    }
                    Spacer(minLength: Space.sm)
                    Text(stateWord).font(Typography.caps).kerning(1.3).foregroundStyle(.tertiary)
                        .fixedSize()
                }
                Text([member.agent.title, member.model].compactMap { $0 }.joined(separator: " · "))
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                if let latest {
                    Text("#\(latest.number) · " + (latest.text.split(separator: "\n").first.map(String.init) ?? ""))
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.sm)
        .accessibilityElement(children: .combine)
    }

    private var stateWord: String {
        switch state {
        case .active: "WORKING"
        case .waiting: "WAITING"
        case .killed: "REMOVED"
        }
    }
}
