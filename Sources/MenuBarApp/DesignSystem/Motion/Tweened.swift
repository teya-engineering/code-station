import SwiftUI
import StationCore

// Hands its content the in-between values of an animated progress. Plain modifiers only
// see the end value and tween their own output, which cannot express an effect that
// rises and falls within one run.
nonisolated struct Tweened<Content: View>: View, Animatable {
    var progress: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View { content(progress) }
}
