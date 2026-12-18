import SwiftUI

// Where the person is in a short run of steps, such as a dialog that asks for one thing
// at a time. Each step is a numbered dot and its name, joined by a rule. A step behind
// the current one wears a tick, the current one is filled, and the ones ahead stay quiet.
struct StepTrack: View {
    let steps: [String]
    let current: Int

    var body: some View {
        HStack(spacing: Space.md) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, title in
                if index > 0 {
                    Capsule()
                        .fill(index <= current ? Theme.accent : Theme.border)
                        .frame(width: Space.xxxl, height: Space.xxs)
                }
                HStack(spacing: Space.sm) {
                    ZStack {
                        Circle().fill(index <= current ? Theme.accentFill : Theme.field)
                        Circle().strokeBorder(index <= current ? Color.clear : Theme.border)
                        Image(systemName: "checkmark")
                            .font(Typography.micro)
                            .foregroundStyle(Theme.onFill)
                            .opacity(index < current ? 1 : 0)
                        Text("\(index + 1)")
                            .font(Typography.micro)
                            .foregroundStyle(index == current ? Theme.onFill : Color.secondary)
                            .opacity(index < current ? 0 : 1)
                    }
                    .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                    Text(title)
                        .font(Typography.label)
                        .foregroundStyle(index == current ? Color.primary : Color.secondary)
                        .lineLimit(1)
                }
            }
        }
        .motion(Motion.control, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(steps.count)")
        .accessibilityValue(steps.indices.contains(current) ? steps[current] : "")
    }
}

// One step's page giving way to the next. The old page goes at once and the new one fades
// in from the side it is moving toward, so going back reads as going back. Under Reduce
// Motion it only fades.
extension AnyTransition {
    @MainActor
    static func stepPage(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        let insertion: AnyTransition = reduceMotion
            ? .opacity.animation(Motion.reveal)
            : .opacity.combined(with: .offset(x: forward ? Space.xxxl : -Space.xxxl)).animation(Motion.reveal)
        return .asymmetric(insertion: insertion, removal: .identity)
    }
}
