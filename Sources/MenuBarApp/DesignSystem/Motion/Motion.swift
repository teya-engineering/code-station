import AppKit
import SwiftUI

// MARK: - Motion

// The pace everything interactive moves at. A switch, a pill, a menu and a pane all move
// on one of these curves, so the window reads as a single surface reacting rather
// than a set of parts each keeping its own time.
enum Motion {
    static let hoverDuration: TimeInterval = 0.12
    static let revealDuration: TimeInterval = 0.18
    static let controlDuration: TimeInterval = 0.26
    static let popDuration: TimeInterval = 0.3
    static let leaveDuration: TimeInterval = 0.12
    static let popDamping = 0.66

    // A colour settling under the pointer: over almost before it is noticed.
    static let hover = Animation.easeOut(duration: hoverDuration)
    // A control taking a new state. The spring overshoots by a hair, which is what makes
    // a switch feel thrown rather than redrawn.
    static let control = Animation.spring(response: controlDuration, dampingFraction: 0.78)
    // Something arriving or leaving: a menu unfolding, a pane swapped for another.
    static let reveal = Animation.easeOut(duration: revealDuration)
    // A dialog's card rising into place. A touch softer than a control, so a large
    // surface settles rather than snaps.
    static let arrive = Animation.spring(response: 0.3, dampingFraction: 0.85)
    // A small mark landing, such as the badge on a dialog row. It bounces more than a
    // control, since on something this small a firmer spring reads as no motion at all.
    static let pop = Animation.spring(response: popDuration, dampingFraction: popDamping)
    // A line drawing itself: quick out of the gate, then a long gentle finish.
    static let drawDuration: TimeInterval = 0.28
    static let draw = drawAnimation(duration: drawDuration)
    // Anything put away. Leaving is always quicker than arriving, so closing never
    // feels like waiting.
    static let leave = Animation.easeIn(duration: leaveDuration)

    // Something carried across the window to where it lands. It moves across on an
    // ease-out and down on an ease-in, and the two together bend its path into a curve.
    // Going home is quicker, since that is a thing being put away.
    static let flightDuration: TimeInterval = 0.36
    static let flightHomeDuration: TimeInterval = 0.24
    static func flightAcross(_ duration: TimeInterval = flightDuration) -> Animation {
        .easeOut(duration: duration)
    }
    static func flightDown(_ duration: TimeInterval = flightDuration) -> Animation {
        .easeIn(duration: duration)
    }
    // A ring spreading out from a mark that has just landed and fading as it goes. It
    // starts on the curve a line draws on, held long enough to be seen spreading.
    static let ringDuration: TimeInterval = 0.52
    static let ringGap: TimeInterval = 0.09
    static let ring = drawAnimation(duration: ringDuration)
    // A wash fading off words that have just been put into a field. It runs on the curve
    // a line draws on, held long enough for the eye to find where the words went.
    static let washDuration: TimeInterval = 0.7
    static let wash = drawAnimation(duration: washDuration)
    // A refusal: something shaking once and settling where it was, such as a form sent
    // with nothing in it. Drive `TurnMotion.shake` with it through a counter.
    static let shake = Animation.easeOut(duration: shakeDuration)

    // A dot running the length of a wire between two tiles, and the step between wires
    // that each carry one, so a team is reached one member after another.
    static let wireRunDuration: TimeInterval = 0.3
    static let wireRun = Animation.easeInOut(duration: wireRunDuration)
    static let wireStep: TimeInterval = 0.04
    // A bobblehead's acts and loops, played by Core Animation. A hop answers a post, a
    // drop is how a member joins, and the head wobbles on its spring after either. The
    // loops are what a member does while it works, waits or asks.
    static let shakeDuration: TimeInterval = 0.42
    static let figureHopDuration: TimeInterval = 0.46
    static let figureDropDuration: TimeInterval = 0.6
    static let figureWobbleDuration: TimeInterval = 1
    static let figureLeanDuration: TimeInterval = 0.28
    static let figureNodPeriod: TimeInterval = 1.1
    static let figureIdlePeriod: TimeInterval = 4.2
    static let figureBreathPeriod: TimeInterval = 3.4
    static let figureTypePeriod: TimeInterval = 0.6
    static let figureConductPeriod: TimeInterval = 1.4
    static let figureSweepPeriod: TimeInterval = 3
    static let figureWavePeriod: TimeInterval = 1
    static let figureBlinkPeriod: TimeInterval = 0.7
    static let figureHaloPeriod: TimeInterval = 1.2
    static let figureDozePeriod: TimeInterval = 3.2
    // How long a member's line stays up when nobody pointed at it, and the pause before
    // another working member says one.
    static let figureLineHold: TimeInterval = 2.6
    static let figureLineGap: TimeInterval = 4.6
    // One burst of confetti: out fast, then falling as it fades.
    static let confettiDuration: TimeInterval = 1.3
    static let confetti = Animation.timingCurve(0.1, 0.7, 0.3, 1, duration: confettiDuration)
    // How long a button keeps the words that say its work is done before its panel closes.
    static let doneHold: TimeInterval = 0.85

    // The step between rows that arrive together, such as a folder's files, so they
    // read as a list unfolding rather than a block appearing.
    static let stagger: TimeInterval = 0.02

    // How long a read may take before the screen says it is reading. A read that lands
    // sooner shows no placeholder at all, so a quick or cached one never flashes.
    static let waitNoticed: TimeInterval = 0.15
    // How long a read may take before the screen says it is slow, and counts the seconds.
    static let waitSlow: TimeInterval = 3
    // How far each ghost bar's breath trails the one above it.
    static let ghostStep: TimeInterval = 0.07

    // The header rail's signatures: what each shortcut's glyph plays while it is pointed
    // at. An act plays once on arrival; a loop then runs for as long as the pointer stays.
    static let railHopDuration: TimeInterval = 0.3
    // The second opinion's reviewers fanning out: slower than a hover and landing just past
    // its mark, so the tiles read as stepping forward rather than snapping apart.
    static let railFanDuration: TimeInterval = 0.34
    static let railFan = Animation.timingCurve(0.2, 0.9, 0.3, 1.12, duration: railFanDuration)
    static let railFindDuration: TimeInterval = 1.14
    static let railZipDuration: TimeInterval = 0.76
    static let railBulbDuration: TimeInterval = 0.4
    static let railGlobePeriod: TimeInterval = 3.2
    static let railCaretPeriod: TimeInterval = 1.0
    static let railBulbPeriod: TimeInterval = 3.6
    static let railTypingPeriod: TimeInterval = 1.1
    static let railOrbitPeriod: TimeInterval = 3.2
    // The swarm's dots lighting in turn while its members work.
    static let railBeatPeriod: TimeInterval = 1.2
    // `railFan`'s curve for Core Animation.
    static var railFanCurve: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.12)
    }
    // How long the wash waits for the pointer to land on the next shortcut before it
    // leaves. Short enough that leaving the rail still feels immediate, long enough to
    // carry the wash across the gap between two groups.
    static let railHandoff: TimeInterval = 0.06
    // The wash flooding out from where the pointer came in: as long as a reveal, on the
    // curve a line draws on.
    static let flood = drawAnimation(duration: revealDuration)

    static let brandOrbitDuration: TimeInterval = 1.12
    static let brandGleamDuration: TimeInterval = 1.6
    static let wordmarkPeriod: TimeInterval = 2.2

    // The curve a line draws on. Kept in one place so the SwiftUI marks and the ones
    // Core Animation plays in AppKit views move the same way.
    private static let drawPoints: (Double, Double, Double, Double) = (0.2, 0.7, 0.1, 1)

    static func drawAnimation(duration: TimeInterval) -> Animation {
        .timingCurve(drawPoints.0, drawPoints.1, drawPoints.2, drawPoints.3, duration: duration)
    }

    static var drawCurve: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: Float(drawPoints.0), Float(drawPoints.1),
                              Float(drawPoints.2), Float(drawPoints.3))
    }

    // `pop` and `control` as Core Animation curves, for marks drawn in layers. A bezier
    // that overshoots stands in for each spring, landing in the same time.
    static var popCurve: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.34, 1.56, 0.64, 1)
    }

    static var controlCurve: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1)
    }

    // How far a control swells under the pointer. Kept this small on purpose: at this
    // size the lift is felt as the control waking up, and much past it the window starts
    // to twitch as the mouse crosses a row of buttons.
    static let lift: CGFloat = 1.02
    // A small control needs a larger share to show the same movement. Two percent of a
    // sixteen point checkbox is a third of a point, which nobody sees.
    static let smallLift: CGFloat = 1.08
}

extension View {
    // Runs one of the shared curves when `value` changes, and stands still for anyone who
    // has asked the system for less motion.
    func motion<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(MotionModifier(animation: animation, value: value))
    }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
