import SwiftUI
import StationCore

// A surface with two sizes, such as the swarm band whole and tucked, draws many of its
// parts twice: once for each size. When the size changes, a part with a twin on the
// other size hands over to it. The old one fades as it sets off toward its twin and the
// new one comes in from where the old one stood, so the part reads as one thing that
// moved, not as two that swapped.
//
// The stage keeps where each part stands, in one named space. Both sizes have to be laid
// out at all times for that, with the one not showing left see-through.
@MainActor
@Observable
final class HandOverStage {
    let space: String
    fileprivate var frames: [String: CGRect] = [:]

    init(space: String) {
        self.space = space
    }

    // How far a part is from its twin, and how much bigger or smaller the twin is.
    fileprivate func way(from id: String, to twin: String, leading: Bool) -> (shift: CGSize, scale: CGFloat)? {
        guard let own = frames[id], let other = frames[twin], !own.isEmpty, !other.isEmpty else { return nil }
        return (CGSize(width: leading ? other.minX - own.minX : other.midX - own.midX,
                       height: other.midY - own.midY),
                min(max(other.height / own.height, 0.5), 2))
    }
}

// One of a pair of twins. While it is not showing it waits where its twin stands, so it
// has only to come home when its turn comes. Buttons and anything else backed by AppKit
// move by an offset alone. Only a plain drawing or plain text may ask to be scaled too.
// Under Reduce Motion nothing travels and the two cross-fade.
private struct HandOver: ViewModifier {
    let id: String
    let twin: String
    let shown: Bool
    let stage: HandOverStage
    let leading: Bool
    let scales: Bool
    let delay: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let away = shown || reduceMotion ? nil : stage.way(from: id, to: twin, leading: leading)
        sized(content, to: away?.scale ?? 1)
            .offset(away?.shift ?? .zero)
            .animation(reduceMotion ? nil : Motion.control.delay(shown ? delay : 0), value: shown)
            .opacity(shown ? 1 : 0)
            .animation(shown ? Motion.reveal.delay(reduceMotion ? 0 : delay) : Motion.leave, value: shown)
            .allowsHitTesting(shown)
            .onGeometryChange(for: CGRect.self) { [space = stage.space] in
                $0.frame(in: .named(space))
            } action: { frame in
                stage.frames[id] = frame
            }
            .onDisappear { stage.frames[id] = nil }
    }

    @ViewBuilder
    private func sized(_ content: Content, to scale: CGFloat) -> some View {
        if scales {
            content.scaleEffect(scale, anchor: leading ? .leading : .center)
        } else {
            content
        }
    }
}

// A part with no twin on the other size. It is put away on `Motion.leave` and comes back
// on `Motion.reveal`, each after its own wait, so a row of them goes and comes in turn.
// Under Reduce Motion it fades where it stands.
private struct StepsIn: ViewModifier {
    let shown: Bool
    let delay: TimeInterval
    let leaveDelay: TimeInterval
    let drop: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: shown || reduceMotion ? 0 : drop)
            .opacity(shown ? 1 : 0)
            .animation(shown ? Motion.reveal.delay(reduceMotion ? 0 : delay)
                       : Motion.leave.delay(reduceMotion ? 0 : leaveDelay), value: shown)
            .allowsHitTesting(shown)
    }
}

// A line that is written out from one end on `Motion.draw`, or drawn out from its middle,
// and wiped away the same way on `Motion.leave`. It is cut with a mask and never scaled,
// so it is safe on anything. Under Reduce Motion it fades.
private struct WritesOut: ViewModifier {
    let shown: Bool
    let from: Alignment
    let delay: TimeInterval
    let leaveDelay: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .mask(alignment: from) {
                GeometryReader { geometry in
                    Rectangle()
                        .frame(width: shown || reduceMotion ? geometry.size.width : 0)
                        .frame(maxWidth: .infinity, alignment: from)
                }
            }
            .animation(reduceMotion ? nil : shown ? Motion.draw.delay(delay) : Motion.leave.delay(leaveDelay),
                       value: shown)
            .opacity(shown ? 1 : 0)
            .animation(shown ? Motion.reveal.delay(reduceMotion ? 0 : delay)
                       : Motion.leave.delay(reduceMotion ? 0 : leaveDelay), value: shown)
            .allowsHitTesting(shown)
    }
}

// A card that rolls up into its first line and lifts toward where that line is shown on
// its own, then unrolls from it again. Under Reduce Motion it fades.
private struct RollsUp: ViewModifier {
    let rolled: Bool
    let line: CGFloat
    let lift: CGFloat
    let delay: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moves = rolled && !reduceMotion
        content
            .mask(alignment: .top) {
                GeometryReader { geometry in
                    Rectangle().frame(height: moves ? min(line, geometry.size.height) : geometry.size.height)
                }
            }
            .offset(y: moves ? lift : 0)
            .animation(reduceMotion ? nil : rolled ? Motion.leave : Motion.control.delay(delay), value: rolled)
            .opacity(rolled ? 0 : 1)
            .animation(rolled ? Motion.leave : Motion.reveal.delay(reduceMotion ? 0 : delay), value: rolled)
            .allowsHitTesting(!rolled)
    }
}

// Hidden or shown in one step, whatever is animating around it. For a view whose
// stand-in is flown over it, where a fade would show the two at once.
private struct SwapsAtOnce: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .animation(nil, value: hidden)
    }
}

extension View {
    // `id` names this part and `twin` the one it hands over to. Give both to the twin
    // the other way round. `delay` holds back the arrival, never the leaving.
    func handsOver(_ id: String, to twin: String, shown: Bool, on stage: HandOverStage,
                   leading: Bool = false, scales: Bool = false, delay: TimeInterval = 0) -> some View {
        modifier(HandOver(id: id, twin: twin, shown: shown, stage: stage, leading: leading, scales: scales,
                          delay: delay))
    }

    // `drop` is how far below its place the part rests while it is away. A negative
    // value puts it above.
    func stepsIn(_ shown: Bool, after delay: TimeInterval = 0, leavesAfter leaveDelay: TimeInterval = 0,
                 drop: CGFloat = -Space.xxs) -> some View {
        modifier(StepsIn(shown: shown, delay: delay, leaveDelay: leaveDelay, drop: drop))
    }

    func writesOut(_ shown: Bool, from: Alignment = .leading, after delay: TimeInterval = 0,
                   leavesAfter leaveDelay: TimeInterval = 0) -> some View {
        modifier(WritesOut(shown: shown, from: from, delay: delay, leaveDelay: leaveDelay))
    }

    func rollsUp(_ rolled: Bool, to line: CGFloat, lift: CGFloat = 0, unrollsAfter delay: TimeInterval = 0) -> some View {
        modifier(RollsUp(rolled: rolled, line: line, lift: lift, delay: delay))
    }

    func swapsAtOnce(hidden: Bool) -> some View {
        modifier(SwapsAtOnce(hidden: hidden))
    }
}
