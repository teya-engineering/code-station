import SwiftUI

// One branch of a run as a chip: whose it is, the step it has reached, and a bar for
// each step with the ones behind it filled in. The step it is on breathes until the
// last one is done. The stage is written out, so the bars never carry it alone. With
// `compact` on it keeps the head and the bars and leaves the words to the tooltip and
// the screen reader.
struct BranchTracker<Head: View>: View {
    let name: String
    let stage: String
    let reached: Int
    var steps = 4
    let tint: Theme.RailTint
    var selected = false
    var compact = false
    let pick: () -> Void
    @ViewBuilder let head: Head

    @State private var hovering = false
    @State private var landings = 0
    @FocusState private var focused: Bool

    var body: some View {
        let colour = tint.colour ?? tint.ink
        let done = reached >= steps
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        Button(action: pick) {
            HStack(spacing: Space.md) {
                head
                VStack(alignment: .leading, spacing: Space.xs) {
                    if !compact {
                        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                            Text(name).font(Typography.label).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(stage)
                                .font(done ? Typography.caption.weight(.semibold) : Typography.caption)
                                .foregroundStyle(done ? AnyShapeStyle(Theme.dotOnText) : AnyShapeStyle(.secondary))
                                .lineLimit(1)
                                .fixedSize()
                                .contentTransition(.opacity)
                        }
                    }
                    HStack(spacing: Space.xxs) {
                        ForEach(0..<steps, id: \.self) { step in
                            Capsule().fill(Theme.field)
                                .overlay {
                                    GeometryReader { geometry in
                                        Breathing(active: step == reached - 1 && !done) {
                                            Capsule().fill(colour)
                                        }
                                        .frame(width: step < reached ? geometry.size.width : 0)
                                        .opacity(step < reached ? 1 : 0)
                                    }
                                }
                                .frame(height: BranchTrackerMetrics.segment)
                        }
                    }
                }
            }
            .padding(.leading, Space.md)
            .padding(.trailing, Space.md + Space.xxs)
            .frame(width: compact ? BranchTrackerMetrics.compactWidth : BranchTrackerMetrics.width,
                   height: BranchTrackerMetrics.height)
            .background(selected ? tint.wash : .clear, in: shape)
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(selected ? colour : hovering ? tint.edge : Theme.border,
                                        lineWidth: selected ? WeaveMetrics.route : 1))
            .contentShape(shape)
            .motion(Motion.control, value: selected)
            .motion(Motion.draw, value: reached)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.card))
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .landingRings(landings > 0 ? landings : nil, colour: colour, cornerRadius: Radius.card, reach: 1.12)
        .onChange(of: done) { _, now in
            if now { landings += 1 }
        }
        .accessibilityLabel("\(name), \(stage)")
        .accessibilityValue("Step \(min(reached, steps)) of \(steps)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
