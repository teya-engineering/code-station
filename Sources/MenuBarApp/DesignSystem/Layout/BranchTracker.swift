import SwiftUI

// One branch of a run in a line: a bar for each step with the ones behind it filled in,
// then the step written out, so the bars never carry it alone. The step it is on
// breathes until the last one is done, and a finished branch turns its bars green. It
// sits under a member's name, so it draws no head, name or surface of its own.
struct BranchTracker: View {
    let stage: String
    let reached: Int
    var steps = 4
    let tint: Theme.RailTint

    var body: some View {
        let done = reached >= steps
        let colour = done ? Theme.dotOn : tint.colour ?? tint.ink
        HStack(spacing: Space.sm) {
            HStack(spacing: Space.xxs) {
                ForEach(0..<steps, id: \.self) { step in
                    Capsule().fill(Theme.field)
                        .overlay {
                            Breathing(active: step == reached - 1 && !done) {
                                Capsule().fill(colour)
                            }
                            .opacity(step < reached ? 1 : 0)
                        }
                        .frame(width: BranchTrackerMetrics.segment.width, height: BranchTrackerMetrics.segment.height)
                }
            }
            .accessibilityHidden(true)
            Text(stage)
                .font(Typography.caption)
                .foregroundStyle(done ? AnyShapeStyle(Theme.dotOnText) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .motion(Motion.control, value: reached)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage)
        .accessibilityValue("Step \(min(reached, steps)) of \(steps)")
    }
}
