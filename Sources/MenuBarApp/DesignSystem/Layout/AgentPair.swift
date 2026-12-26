import SwiftUI
import StationCore

// The person, as a tile in the fill their own messages wear. It stands beside an agent's
// `MemberTile` wherever the two are shown as a pair, and in a row that says the person
// did something. A small one keeps its glyph and corners in step with its side.
struct PersonTile: View {
    var side: CGFloat = ControlHeight.xl

    private var radius: CGFloat { min(Radius.control, side * 0.25) }

    var body: some View {
        Image(systemName: "person.fill")
            .font(.system(size: min(Typography.Size.body, side * 0.5), weight: .semibold))
            .foregroundStyle(Theme.workspaceTint.ink)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: radius).fill(Theme.userMessage))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.userMessageRing))
            .accessibilityHidden(true)
    }
}

// The person and one agent with a wire between them: what a session with no project is.
// A comet runs along the wire once when the pair arrives, and again for as long as the
// pointer rests on it. With a `menu` the agent's seat is a button that opens it, so the
// agent can be picked here. `framed` draws the dashed slot round the pair. Under Reduce
// Motion the wire holds still.
struct AgentPair: View {
    let agentName: String
    let agentColour: Color
    var framed = true
    var menu: (() -> [MenuEntry])? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var arriving = true

    private var tint: Color { Theme.workspaceTint.colour }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            seat("You") { PersonTile() }
            wire
            if let menu {
                agentSeat(picks: true)
                    .contentShape(Rectangle())
                    .hoverLift(amount: Motion.smallLift)
                    .appMenu(menu)
                    .appTooltip("Pick the agent")
                    .accessibilityLabel("Agent: \(agentName)")
            } else {
                agentSeat(picks: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PairFrame(framed: framed, tint: tint))
        .onPointerHover { hovering = $0 }
        .task {
            try? await Task.sleep(for: .seconds(CometLineView.period))
            arriving = false
        }
        .accessibilityElement(children: .contain)
    }

    private func agentSeat(picks: Bool) -> some View {
        seat(agentName, chevron: picks) {
            MemberTile(colour: agentColour, role: .worker, name: agentName, side: ControlHeight.xl)
                .motion(Motion.reveal, value: agentName)
        }
    }

    private func seat<Tile: View>(_ caption: String, chevron: Bool = false,
                                  @ViewBuilder tile: () -> Tile) -> some View {
        VStack(spacing: Space.sm) {
            tile()
            HStack(spacing: Space.xxs) {
                Text(caption)
                    .font(Typography.caption)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                if chevron {
                    Image(systemName: "chevron.down")
                        .font(Typography.micro)
                }
            }
            .foregroundStyle(.secondary)
        }
        .frame(width: ScratchMetrics.seat)
    }

    // A dashed line at the height of the tiles' middle, with the comet over it.
    private var wire: some View {
        Line()
            .stroke(tint.opacity(0.55), style: StrokeStyle(lineWidth: LoadingMetrics.rule, dash: [4, 4]))
            .frame(height: LoadingMetrics.rule)
            .overlay {
                if !reduceMotion, arriving || hovering {
                    CometLine(colour: tint)
                        .transition(.opacity)
                }
            }
            .frame(minWidth: Space.xxxl, maxWidth: ScratchMetrics.wire)
            .frame(height: ControlHeight.xl)
            .accessibilityHidden(true)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

private struct PairFrame: ViewModifier {
    let framed: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if framed {
            content.dashedSlot(tint, cornerRadius: Radius.card, filled: true)
        } else {
            content
        }
    }
}
