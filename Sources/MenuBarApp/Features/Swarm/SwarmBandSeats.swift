import SwiftUI
import StationCore

// Reserve room for a name and state together. A wider window stops adding seats
// once the team is too large to scan in one row.
struct SwarmBandLayout: Equatable {
    let width: CGFloat
    let seats: Int
    var finished = false
    var tucked = false

    var compactControls: Bool { width < SwarmMetrics.bandCompactWidth }

    var showsSeats: Bool {
        !tucked && !finished && seats > 0 && seats <= SwarmMetrics.seatLimit
            && seatWidth >= SwarmMetrics.seatMin
    }

    var height: CGFloat {
        if tucked { return SwarmMetrics.bandTucked }
        if finished { return SwarmMetrics.bandFinished }
        return showsSeats ? SwarmMetrics.band : SwarmMetrics.bandSummary
    }

    var seatWidth: CGFloat {
        min(SwarmMetrics.seatMax, max(0, width - Space.lg * 2) / CGFloat(max(1, seats)))
    }

    // Flights and cards share the same anchors as the head in each row.
    func headFrame(_ index: Int) -> CGRect {
        let side = SwarmMetrics.seatHead
        let height = BobbleheadArt.headHeight(for: side)
        return CGRect(x: Space.lg + seatWidth * CGFloat(index) + Space.md,
                      y: SwarmMetrics.bandSummary + (SwarmMetrics.bandTeam - height) / 2,
                      width: side, height: height)
    }
}

// The order here is also the reading order in Team. A live question or turn
// takes priority over a merge, since a worker can be called back after one.
enum SwarmSeatState: String, CaseIterable {
    case needsYou = "Needs you"
    case working = "Working"
    case standingBy = "Standing by"
    case finished = "Finished"
    case merged = "Merged"
    case removed = "Stood down"

    init(_ head: SwarmHeads.Head, finished: Bool) {
        switch head.standing {
        case .needsYou: self = .needsYou
        case .working: self = .working
        case .standingBy:
            if finished && head.member.role == .coordinator { self = .finished }
            else { self = head.member.merged == nil ? .standingBy : .merged }
        case .stoodDown: self = head.member.merged == nil ? .removed : .merged
        }
    }

    var word: String { rawValue.lowercased() }
}

struct SwarmBandSeat: View {
    let head: SwarmHeads.Head
    let isPicked: Bool
    let plays: HeadPlays
    let drops: Bool
    let hidesHead: Bool
    let pick: () -> Void

    @Environment(SessionRunner.self) private var runner
    @Environment(ProjectStore.self) private var store
    @FocusState private var focused: Bool

    var body: some View {
        let state = SwarmSeatState(head, finished: false)
        Button(action: pick) {
            HStack(spacing: Space.md) {
                BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                           standing: head.tileStanding, width: SwarmMetrics.seatHead)
                    .headActs(hops: plays.hops, shakes: plays.shakes, bobbles: plays.bobbles, leans: plays.leans,
                              ring: head.face.colour, drops: drops)
                    .swapsAtOnce(hidden: hidesHead)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(verbatim: "@\(head.member.name)").font(Typography.label)
                    Text(state == .working ? activity : state.rawValue)
                        .font(Typography.caption)
                        .foregroundStyle(state == .needsYou ? Theme.attentionText : Theme.secondaryTextOnWash)
                        .contentTransition(.opacity)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.md)
            .frame(height: SwarmMetrics.bandTeam - Space.md)
            .background(isPicked ? Theme.swarmPlate : state == .needsYou ? Theme.attentionWash : Color.clear,
                        in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.control))
        .hoverFill()
        .motion(Motion.control, value: state)
        .motion(Motion.control, value: isPicked)
        .accessibilityLabel("@\(head.member.name), \(head.member.role.rawValue), \(state.word)")
        .accessibilityHint(isPicked ? "Closes its card" : "Opens its card")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("swarm-head-\(head.member.name)")
    }

    private var activity: String {
        guard let tool = runner.runningTool(head.member.sessionID) else { return "Working" }
        let root = store.session(head.member.sessionID).flatMap { store.workingDirectory(for: $0) } ?? ""
        return ToolPresentationCache.presentation(for: tool, projectPath: root).label
    }
}

// The roster stays live while open. Members keep join order inside each group.
struct SwarmTeam: View {
    let members: SwarmBandMembers
    let maxHeight: CGFloat
    let pick: (String) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: "Team", count: members.heads.count) {
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .appTooltip("Close team")
                    .accessibilityLabel("Close team")
            }
            .padding(.horizontal, Space.lg)
            .headerBand(height: Theme.subHeaderHeight)
            MenuContentScrollView(maxHeight: max(0, maxHeight - Theme.subHeaderHeight), fade: Theme.card) {
                VStack(spacing: Space.md) {
                    ForEach(SwarmSeatState.allCases, id: \.self) { state in
                        if let group = members.groups[state] {
                            VStack(spacing: Space.xxs) {
                                SectionRule(title: state.rawValue) {
                                    CountBadge(count: group.count)
                                }
                                .padding(.horizontal, Space.xs)
                                ForEach(group, id: \.member.name) { head in
                                    row(head, state: state)
                                }
                            }
                        }
                    }
                }
                .padding(Space.md)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .floatingCard(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Team")
        .accessibilityIdentifier("swarm-team")
    }

    private func row(_ head: SwarmHeads.Head, state: SwarmSeatState) -> some View {
        Button { pick(head.member.name) } label: {
            HStack(spacing: Space.md) {
                BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                           standing: head.tileStanding, width: SwarmMetrics.postHead)
                Text(verbatim: "@\(head.member.name)").font(Typography.label)
                    .foregroundStyle(state == .needsYou ? Theme.attentionText : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text(head.member.role.rawValue.capitalized).font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Image(systemName: "chevron.right").font(Typography.micro).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.xl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill()
        .accessibilityLabel("@\(head.member.name), \(head.member.role.rawValue), \(state.word)")
        .accessibilityHint("Opens its card")
        .accessibilityIdentifier("swarm-team-\(head.member.name)")
    }
}
