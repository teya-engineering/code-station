import SwiftUI
import StationCore

// How much room a page of the room has, and how its cards sit in it.
struct SwarmPageFit {
    let width: CGFloat
    let height: CGFloat
    let compact: Bool
    let short: Bool
    // Too narrow for a side column, so the cards stand one under another.
    let stacked: Bool
    let gap: CGFloat

    var columns: AnyLayout {
        stacked ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(alignment: .top, spacing: gap))
    }
    var side: CGFloat? {
        stacked ? nil : max(HandoverMetrics.details, (width - gap) * HandoverMetrics.detailsShare)
    }
}

// The frame every page of a swarm's room shares: it scrolls under the weave, keeps to a
// readable width, and tells its content how much room there is. The last of a page
// scrolls clear of the talk with the coordinator, which floats over its foot.
struct SwarmPageFrame<Content: View>: View {
    @ViewBuilder let content: (SwarmPageFit) -> Content

    private typealias M = HandoverMetrics

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < M.compact
            let short = geo.size.height < M.shortPane
            let stacked = geo.size.width < M.columns
            let inset = stacked ? Space.xl : M.gutter
            let width = max(0, min(M.width, geo.size.width - inset * 2))
            let top = short ? Space.xl : Space.pane
            let fit = SwarmPageFit(width: width, height: max(0, geo.size.height - top * 2), compact: compact, short: short,
                          stacked: stacked, gap: compact ? Space.lg : short ? Space.xl : Space.pane)
            ScrollView {
                content(fit)
                    .frame(width: width)
                    .padding(.top, top)
                    .padding(.bottom, top + FloatingConversationLayout.minimizedListGutter)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

// A card on a page of the room: a serif title with a note beside it, what the card offers
// at the far end of its header, and its content under a rule. The brief and the
// coordinator's report are the two ends of one piece of work, so they wear the same card.
struct SwarmPageCard<Lead: View, Tools: View, Content: View>: View {
    let title: String
    var note: String? = nil
    var compact = false
    var short = false
    @ViewBuilder let lead: Lead
    @ViewBuilder let tools: Tools
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                lead
                Text(title).font(Typography.title).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let note, !compact {
                    Text(note).font(Typography.detail).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                tools
            }
            .frame(minHeight: short ? Theme.subHeaderHeight : Theme.headerHeight)
            Hairline()
            content
                .padding(.top, short ? Space.lg : Space.pane)
        }
        .padding(.horizontal, compact ? Space.xl : Space.xxxl)
        .padding(.bottom, short ? Space.xl : Space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardSurface(cornerRadius: Radius.floating)
    }
}

// A titled part of a page's side column.
struct SwarmPageSection<Tools: View, Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let tools: Tools
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Image(systemName: icon).foregroundStyle(Theme.accent)
                Text(title).font(Typography.title).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                tools
            }
            .frame(height: Theme.subHeaderHeight)
            content
        }
        .padding(.horizontal, Space.pane)
        .padding(.bottom, Space.xl)
    }
}

// The Brief stop of a room: what the person sent, the files that went with it, where the
// swarm started from and the team that was asked for. Nothing here can be changed.
struct SwarmBriefPage: View {
    let data: SwarmRunData

    @Environment(ProjectStore.self) private var store
    @Environment(\.showExternalNote) private var note

    private var swarm: Swarm { data.swarm }
    private var sent: ChatMessage? { store.messages(of: swarm.id).last { $0.swarmTask == true } }

    var body: some View {
        let sent = sent
        SwarmPageFrame { fit in
            fit.columns {
                SwarmPageCard(title: "Brief", note: "as you sent it", compact: fit.compact, short: fit.short) {
                    Image(systemName: "doc.text").foregroundStyle(Theme.accent)
                } tools: {
                    CopyButton(size: Typography.Size.body, onCopy: { note("Brief copied", "checkmark") }) { swarm.task }
                        .padding(Space.sm).controlFocusRing()
                        .appTooltip("Copy brief").accessibilityLabel("Copy brief")
                } content: {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        Text(verbatim: swarm.task).scaledText(Typography.Size.body).textSelection(.enabled)
                            .lineSpacing(Space.xs).fixedSize(horizontal: false, vertical: true)
                        let files = sent?.attachments ?? []
                        if !files.isEmpty {
                            VStack(alignment: .leading, spacing: Space.md) {
                                Text(counted(files.count, "file")).font(Typography.label).foregroundStyle(.secondary)
                                ForEach(files, id: \.self) { path in
                                    AttachmentChip(url: URL(fileURLWithPath: path))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                side(asked: sent?.swarmTeam)
                    .frame(width: fit.side)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Brief for \(swarm.label)")
        .accessibilityIdentifier("swarm-brief-page")
    }

    private func side(asked: String?) -> some View {
        let seats = data.seats
        return VStack(alignment: .leading, spacing: 0) {
            SwarmPageSection(title: "Started from", icon: "arrow.triangle.branch") { EmptyView() } content: {
                if let lead = store.session(swarm.id) { SwarmLocation(session: lead) }
                Text("Started \(swarm.createdAt, format: .dateTime.hour().minute())")
                    .font(Typography.detail).foregroundStyle(.secondary)
                Text("The coordinator works in a worktree of its own. This chat stayed free the whole time.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Hairline()
            SwarmPageSection(title: "Team", icon: "person.2") {
                InlineLink(title: "Open", icon: "chevron.right") { data.playback.open(.team, in: swarm) }
                    .controlFocusRing().appTooltip("Open the team")
            } content: {
                HStack(spacing: Space.xs) {
                    ForEach(seats) { $0.head(ControlHeight.md) }
                }
                Text(Self.teamLine(seats)).font(Typography.detail)
                    .fixedSize(horizontal: false, vertical: true)
                if let asked {
                    Text("Asked for: \(asked)").font(Typography.detail).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    // The team in one line, such as "5 sessions: a coordinator, 3 workers and a verifier."
    static func teamLine(_ seats: [SwarmCanvasSeat]) -> String {
        let workers = seats.count { $0.role == .worker }
        let verifiers = seats.count { $0.role == .verifier }
        var parts = ["a coordinator"]
        if workers > 0 { parts.append(workers == 1 ? "a worker" : "\(workers) workers") }
        if verifiers > 0 { parts.append(verifiers == 1 ? "a verifier" : "\(verifiers) verifiers") }
        let list = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
            : parts[0]
        return "\(counted(seats.count, "session")): \(list)."
    }
}

// The Team stop of a room: everyone in the swarm as they stand now, with the agent each
// runs on, how far its branch has come and the branch itself. Picking a member follows
// it on the weave above.
struct SwarmTeamPage: View {
    let data: SwarmRunData
    let swarms: SwarmStore
    let pick: (String) -> Void

    @Environment(ProjectStore.self) private var store
    @FocusState private var focused: String?

    private typealias M = SwarmCanvasMetrics

    var body: some View {
        let seats = data.seats
        SwarmPageFrame { fit in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.md) {
                    Image(systemName: "person.2").foregroundStyle(Theme.accent)
                    Text("Team").font(Typography.title).accessibilityAddTraits(.isHeader)
                    Text("\(counted(seats.count, "session")), each in its own worktree")
                        .font(Typography.detail).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, fit.compact ? Space.xl : Space.xxxl)
                .frame(minHeight: fit.short ? Theme.subHeaderHeight : Theme.headerHeight)
                ForEach(seats) { seat in
                    Hairline()
                    row(seat, wide: !fit.stacked, compact: fit.compact)
                }
            }
            .cardSurface(cornerRadius: Radius.floating)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team of \(data.swarm.label)")
        .accessibilityIdentifier("swarm-team-page")
    }

    private func row(_ seat: SwarmCanvasSeat, wide: Bool, compact: Bool) -> some View {
        let selected = data.playback.member == seat.id
        let head = data.members.heads[seat.id]
        let branch = data.swarm.member(named: seat.id).flatMap { swarms.branch(of: $0) }
        return HStack(spacing: Space.lg) {
            Button { pick(seat.id) } label: {
                HStack(spacing: Space.lg) {
                    seat.head(ControlHeight.lg)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(seat.name).font(Typography.body.weight(.semibold)).lineLimit(1)
                            .foregroundStyle(selected ? seat.tint.ink : Color.primary)
                        Text(seat.role.rawValue.capitalized).font(Typography.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: wide ? M.rosterAgent : nil, alignment: .leading)
                    if !compact {
                        HStack(spacing: Space.sm) {
                            AgentSquare(colour: seat.agent.tint)
                            Text(seat.agent.title).font(Typography.detail).lineLimit(1)
                        }
                        .frame(width: M.rosterAgent, alignment: .leading)
                    }
                    seat.lane
                    Spacer(minLength: 0)
                    if wide, let branch {
                        Text(branch).font(Typography.data).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .padding(.leading, compact ? Space.xl : Space.xxxl)
                .frame(minHeight: M.rosterRow)
                .contentShape(Rectangle())
                .motion(Motion.control, value: selected)
            }
            .buttonStyle(.plain)
            .focused($focused, equals: seat.id)
            .overlay(FocusRingStroke(focused: focused == seat.id).padding(Space.xs))
            .accessibilityLabel("\(seat.name), \(seat.role.rawValue), \(seat.agent.title), \(seat.hold ?? seat.doing)")
            .accessibilityHint(selected ? "Shows everyone on the weave" : "Follows \(seat.name) on the weave")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("swarm-team-page-\(seat.id)")
            if let head, !head.isViewer, head.standing != .stoodDown {
                InlineLink(title: "Open session", icon: "arrow.right") {
                    store.selectSession(head.member.sessionID)
                }
                .controlFocusRing()
            }
        }
        .padding(.trailing, compact ? Space.xl : Space.xxxl)
        .background(selected ? seat.tint.wash : Color.clear)
        .hoverFill(cornerRadius: 0)
    }
}
