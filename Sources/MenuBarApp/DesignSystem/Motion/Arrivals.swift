import SwiftUI
import StationCore

// A row that arrives with the rows around it, each a step after the one before, so a
// list that opens reads top to bottom instead of landing as one block. The count stops
// at `Arrivals.limit`, so the last row of a long list is not kept waiting. Under Reduce
// Motion the row is simply there. With `active` off the row is there at once too, for a
// list whose rows should only take turns when the list itself has just landed.
fileprivate struct ArrivesInTurn: ViewModifier {
    let index: Int
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    func body(content: Content) -> some View {
        let shown = arrived || reduceMotion || !active
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : Space.xs)
            .onAppear {
                guard active, !arrived else { return }
                let wait = Motion.stagger * Double(min(index, Arrivals.limit) + 1)
                withAnimation(Motion.reveal.delay(wait)) { arrived = true }
            }
    }
}

// Words or a bar written out rather than shown: uncovered from the leading edge on the
// curve a line draws on, after `delay`. With `active` off they are simply there, for a
// part that only writes itself out when what holds it has just landed. Under Reduce
// Motion they are simply there too.
fileprivate struct WipesIn: ViewModifier {
    let active: Bool
    let delay: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var written = false

    func body(content: Content) -> some View {
        let shown = written || reduceMotion || !active
        content
            .mask(alignment: .leading) {
                Rectangle().frame(maxWidth: shown ? .infinity : 0)
            }
            .onAppear {
                guard active, !written else { return }
                withAnimation(Motion.ring.delay(delay)) { written = true }
            }
    }
}

// A wash of colour behind a reading that has just changed, fading off on
// `Motion.washDuration`, so the eye finds what moved. Nothing plays when the reading
// first appears, and nothing plays under Reduce Motion.
private struct ReadingWash<Value: Equatable>: ViewModifier {
    let value: Value
    let colour: Color
    let strength: Double
    let cornerRadius: CGFloat
    let outset: CGFloat
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if !reduceMotion && active {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(colour)
                    .padding(-outset)
                    .keyframeAnimator(initialValue: 0.0, trigger: value) { wash, level in
                        wash.opacity(level)
                    } keyframes: { _ in
                        MoveKeyframe(strength)
                        CubicKeyframe(0, duration: Motion.washDuration)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

enum Arrivals {
    static let limit = 8

    // How long a list that has just landed takes to bring in all its rows.
    static var window: TimeInterval {
        Motion.stagger * Double(limit + 1) + Motion.revealDuration
    }
}

extension View {
    func arrivesInTurn(_ index: Int, active: Bool = true) -> some View {
        modifier(ArrivesInTurn(index: index, active: active))
    }

    func wipesIn(active: Bool = true, after delay: TimeInterval = 0) -> some View {
        modifier(WipesIn(active: active, delay: delay))
    }

    func washes<Value: Equatable>(on value: Value, colour: Color = Theme.brand, strength: Double = 0.6,
                                  cornerRadius: CGFloat = Radius.tag,
                                  outset: CGFloat = Space.xxs, active: Bool = true) -> some View {
        modifier(ReadingWash(value: value, colour: colour, strength: strength,
                             cornerRadius: cornerRadius, outset: outset, active: active))
    }
}

extension AnyTransition {
    static func listRow(index: Int, from edge: Edge?, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let shift: AnyTransition = if let edge {
            .offset(x: edge == .trailing ? Space.lg : -Space.lg)
        } else {
            .offset(y: Space.md)
        }
        return .asymmetric(
            insertion: .opacity.combined(with: shift)
                .animation(Motion.reveal.delay(Motion.stagger * Double(min(index, Arrivals.limit)))),
            removal: .opacity.animation(Motion.leave))
    }
}

extension View {
    func followingContentHeight() -> some View {
        modifier(FollowContentHeight())
    }
}

private struct FollowContentHeight: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content.fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                withAnimation(height == nil || reduceMotion ? nil : Motion.flightAcross()) {
                    height = measured
                }
            }
            .frame(height: reduceMotion ? nil : height, alignment: .top)
            .clipped()
    }
}
