import SwiftUI

// A short track for a canvas zoom. The track is even in steps of doubling, so going from
// 25% to 50% takes as much travel as 100% to 200%. A notch marks actual size and catches
// the knob as it passes, so 100% is easy to land on by hand. The knob glides when the
// zoom changes from somewhere else, such as Fit, and follows the pointer at once while
// it is dragged. The arrow keys step it when it has focus.
struct ZoomSlider: View {
    let scale: CGFloat
    let range: ClosedRange<CGFloat>
    let onChange: (CGFloat) -> Void

    static let width: CGFloat = 96
    private static let knob: CGFloat = 10
    private static let grownKnob: CGFloat = 12
    private static let notchHeight: CGFloat = 10
    private static let track: CGFloat = 2
    // How near the notch, as a share of the track, the knob is caught.
    private static let catchReach: CGFloat = 0.045
    private static let keyStep: CGFloat = 1.25

    @State private var hovering = false
    @GestureState private var dragging = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func share(of scale: CGFloat) -> CGFloat {
        guard range.lowerBound > 0, range.upperBound > range.lowerBound, scale > 0 else { return 0 }
        return min(1, max(0, log(scale / range.lowerBound) / log(range.upperBound / range.lowerBound)))
    }

    private func scale(at share: CGFloat) -> CGFloat {
        range.lowerBound * pow(range.upperBound / range.lowerBound, min(1, max(0, share)))
    }

    var body: some View {
        let notch = share(of: 1)
        let grown = (hovering || dragging || focused) && !reduceMotion
        GeometryReader { geometry in
            let travel = max(1, geometry.size.width - Self.knob)
            let position = share(of: scale)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.settingsBorder)
                    .frame(height: Self.track)
                    .padding(.horizontal, Self.knob / 2)
                Capsule().fill(Theme.accent.opacity(0.55))
                    .frame(width: travel * position, height: Self.track)
                    .offset(x: Self.knob / 2)
                if range.contains(1) {
                    Capsule().fill(Color.secondary.opacity(0.7))
                        .frame(width: Self.track * 0.75, height: Self.notchHeight)
                        .offset(x: Self.knob / 2 + travel * notch - Self.track * 0.375)
                }
                Circle()
                    .fill(Theme.card)
                    .overlay(Circle().strokeBorder(Theme.accent, lineWidth: focused ? 2 : 1.5))
                    .elevation(.raised)
                    .frame(width: grown ? Self.grownKnob : Self.knob, height: grown ? Self.grownKnob : Self.knob)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: travel * position)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, dragging, _ in dragging = true }
                .onChanged { drag in
                    var share = (drag.location.x - Self.knob / 2) / travel
                    if range.contains(1), abs(share - notch) < Self.catchReach { share = notch }
                    onChange(scale(at: share))
                })
            .motion(dragging ? Motion.hover : Motion.control, value: position)
        }
        .frame(width: Self.width, height: ControlHeight.xs)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: grown)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .right || direction == .up { step(up: true) }
            if direction == .left || direction == .down { step(up: false) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Canvas zoom")
        .accessibilityValue("\(Int((scale * 100).rounded())) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(up: true)
            case .decrement: step(up: false)
            @unknown default: break
            }
        }
    }

    // A key step stops at actual size on the way past, the way the notch catches a drag.
    private func step(up: Bool) {
        var next = up ? scale * Self.keyStep : scale / Self.keyStep
        if range.contains(1), (scale < 1 && next > 1) || (scale > 1 && next < 1) { next = 1 }
        onChange(min(range.upperBound, max(range.lowerBound, next)))
    }
}
