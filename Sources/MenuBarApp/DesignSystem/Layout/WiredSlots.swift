import SwiftUI
import StationCore

enum WiredSlotsMetrics {
    static let height: CGFloat = 92
    static let slot: CGFloat = 28
    static let reach: CGFloat = 78
}

// A tile wired to the empty places it could be joined by: the picture of a project that
// can become a workspace. It is only a picture, so assistive tech skips it.
struct WiredSlots<Tile: View>: View {
    var tint: Color = Theme.workspaceTint.ink
    @ViewBuilder let tile: Tile

    var body: some View {
        GeometryReader { geometry in
            let centre = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let slots = [
                CGPoint(x: centre.x - WiredSlotsMetrics.reach - WiredSlotsMetrics.slot / 2,
                        y: centre.y - WiredSlotsMetrics.slot * 0.7),
                CGPoint(x: centre.x + WiredSlotsMetrics.reach + WiredSlotsMetrics.slot / 2,
                        y: centre.y - WiredSlotsMetrics.slot * 0.7),
                CGPoint(x: centre.x + WiredSlotsMetrics.reach + WiredSlotsMetrics.slot / 2,
                        y: centre.y + WiredSlotsMetrics.slot * 0.85)
            ]
            ZStack {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                    SlotWire(from: centre, to: slot)
                        .stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                }
                ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                    Image(systemName: "plus")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: WiredSlotsMetrics.slot, height: WiredSlotsMetrics.slot)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.control))
                        .dashedSlot(tint.opacity(0.5))
                        .opacity(index == 2 ? 0.55 : 1)
                        .position(slot)
                }
                tile
                    .position(centre)
            }
        }
        .frame(height: WiredSlotsMetrics.height)
        .accessibilityHidden(true)
    }
}

private struct SlotWire: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: from)
            let bend = (to.x - from.x) * 0.45
            path.addCurve(to: to,
                          control1: CGPoint(x: from.x + bend, y: from.y),
                          control2: CGPoint(x: to.x - bend, y: to.y))
        }
    }
}
