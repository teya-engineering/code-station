import SwiftUI

// The members of a swarm, listed under their coordinator's card. A member is a session
// like any other, but it is one part of the coordinator's piece of work, so it is shown
// as a line under that card rather than as a card of its own beside it.
struct SidebarCrew: View {
    struct Row: Identifiable, Equatable {
        let id: UUID
        var name: String
        var agent: AgentKind
        var standing: Swarm.Standing
        var selected: Bool
        // The member's head, which leads its line.
        var face: SwarmFace
    }

    let rows: [Row]
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                SwarmMark(colour: RailTool.swarm.mark, side: Typography.Size.detail)
                Text("SWARM").capsText()
            }
            .foregroundStyle(RailTool.swarm.mark)
            .padding(.horizontal, Space.sm)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xxs)
            .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                SidebarCrewRow(row: row) { open(row.id) }
                    .transition(.fold)
            }
        }
        .padding(.leading, Space.md + Space.xxs)
        // A dashed line ties the members to the card above them.
        .background(alignment: .leading) {
            Line()
                .stroke(RailTool.swarm.tint.edge, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: 1)
                .padding(.leading, Space.md)
                .padding(.vertical, Space.xs)
        }
        .motion(Motion.reveal, value: rows.map(\.id))
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            return path
        }
    }
}

private struct SidebarCrewRow: View {
    let row: SidebarCrew.Row
    let open: () -> Void

    // The hat light repeats the dot at the end of the line.
    private var light: MemberTile.Standing {
        switch row.standing {
        case .working: .working
        case .needsYou: .needsYou
        case .standingBy: .waiting
        case .stoodDown: .gone(merged: false)
        }
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.sm + 1) {
                BobbleHead(image: row.face.image, colour: row.face.colour, role: row.face.role,
                           standing: light, width: SwarmMetrics.crewHead)
                Text("@\(row.name)")
                    .font(Typography.detail.weight(row.selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Space.sm)
                Text(row.standing == .needsYou ? "Needs you" : row.agent.title)
                    .font(Typography.micro)
                    .foregroundStyle(row.standing == .needsYou ? Theme.attentionText
                                     : Color(nsColor: .tertiaryLabelColor))
                    .lineLimit(1)
                    .fixedSize()
                Group {
                    switch row.standing {
                    case .working:
                        PulsingDot(size: SwarmMetrics.stateDot)
                    case .needsYou:
                        Circle().fill(Theme.attention)
                    case .standingBy, .stoodDown:
                        Circle().fill(Theme.dotOff)
                    }
                }
                .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
            }
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.sm)
            .background {
                if row.selected {
                    RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.field)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset)
        .motion(Motion.control, value: row.standing)
        .accessibilityLabel("@\(row.name), \(row.standing.title.lowercased()), on \(row.agent.title)")
        .accessibilityAddTraits(row.selected ? .isSelected : [])
        .accessibilityIdentifier("sidebar-crew-\(row.name)")
    }
}
