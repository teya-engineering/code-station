import SwiftUI
import StationCore

// A ring round the thing a link has just taken the person to, so the eye finds it after
// the list has scrolled. It comes up, holds for a moment and fades, once for each jump.
// Under Reduce Motion it is a still outline that is simply taken away again.
private struct JumpRing: ViewModifier {
    // Changes with every jump to this view. Nil while it is not the target.
    let trigger: Int?
    let cornerRadius: CGFloat

    private static let width: CGFloat = 2
    private static let gap: CGFloat = 2

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius + Self.gap)
                    .stroke(Theme.accent.opacity(0.5), lineWidth: Self.width)
                    .padding(-Self.gap - Self.width / 2)
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .task(id: trigger) {
                guard trigger != nil else {
                    shown = false
                    return
                }
                withAnimation(reduceMotion ? nil : Motion.reveal) { shown = true }
                try? await Task.sleep(for: .seconds(Motion.jumpHold))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : Motion.wash) { shown = false }
            }
    }
}

extension View {
    func jumpRing(_ trigger: Int?, cornerRadius: CGFloat) -> some View {
        modifier(JumpRing(trigger: trigger, cornerRadius: cornerRadius))
    }
}
