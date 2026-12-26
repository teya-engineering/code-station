import SwiftUI

// A short shake from side to side, for a field that was sent empty. Move the count on
// inside `withAnimation(Motion.shake)` to play it once.
private struct Shakes: ViewModifier {
    let count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        Tweened(progress: CGFloat(count)) { value in
            content.offset(x: reduceMotion ? 0 : TurnMotion.shake(TurnMotion.stage(value)))
        }
    }
}

extension View {
    func shakes(_ count: Int) -> some View { modifier(Shakes(count: count)) }
}
