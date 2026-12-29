import AppKit
import SwiftUI
import StationCore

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
    // A floor draining back to where it flooded from. It gathers pace as it goes and is
    // over far sooner than the flood, since it is being put away.
    static let drain = Animation.easeIn(duration: controlDuration)
    // A refusal: something shaking once and settling where it was, such as a form sent
    // with nothing in it. Drive `TurnMotion.shake` with it through a counter.
    static let shake = Animation.easeOut(duration: shakeDuration)

    // A dot running the length of a wire between two tiles, and the step between wires
    // that each carry one, so a team is reached one member after another.
    static let wireRunDuration: TimeInterval = 0.3
    static let wireRun = Animation.easeInOut(duration: wireRunDuration)
    static let wireStep: TimeInterval = 0.04
    // A post thrown over the heads from its author to someone it reached. A longer throw
    // takes longer, within limits, so a short one is not a blink and a long one is not
    // a wait.
    static func postFlightDuration(over distance: CGFloat) -> TimeInterval {
        min(max(0.3 + Double(distance) * 0.00042, 0.32), 0.64)
    }
    static func postFlight(over distance: CGFloat) -> Animation {
        .easeInOut(duration: postFlightDuration(over: distance))
    }
    // What a bobblehead's head does when something happens to its member: it shakes
    // for a problem, hops for a post, and drops into place when its member joins.
    static let shakeDuration: TimeInterval = 0.42
    static let figureHopDuration: TimeInterval = 0.46
    static let figureDropDuration: TimeInterval = 0.6
    // One step of the dashes that run down a line while its owner works.
    static let flowPeriod: TimeInterval = 0.8
    // One burst of confetti: out fast, then falling as it fades.
    static let confettiDuration: TimeInterval = 1.3
    static let confetti = Animation.timingCurve(0.1, 0.7, 0.3, 1, duration: confettiDuration)
    // A surface going up in smoke: how long the front takes to burn across it, and how
    // long the last of the smoke hangs over where it was.
    static let smokeSweepDuration: TimeInterval = 0.95
    static let smokeLife: TimeInterval = 1.1
    // How long a button keeps the words that say its work is done before its panel closes.
    static let doneHold: TimeInterval = 0.85
    // How long the ring round the target of a jump stays before it fades.
    static let jumpHold: TimeInterval = 0.6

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

    // The pairing stage: the app mark unfolding into a phone's code and folding back. The
    // unfold runs on an even clock, since each square has its own easing inside it, and
    // the fold starts slow and ends fast, as something put away does.
    static let codeUnfoldDuration: TimeInterval = 0.82
    static let codeFoldDuration: TimeInterval = 0.46
    static let codeUnfold = Animation.linear(duration: codeUnfoldDuration)
    static let codeFold = Animation.timingCurve(1 / 3, 0, 2 / 3, 1 / 3, duration: codeFoldDuration)
    // The picture behind the code settling back while the code is out.
    static let stageSettle = drawAnimation(duration: 0.9)
    // The time ring around the code takes a moment to land after the code does.
    static let codeRingDelay: TimeInterval = 0.55
    static let codeChipDelay: TimeInterval = 0.5
    // A phone joining: the ring draws round the mark once the code has folded, the badge
    // lands on its corner, one ring spreads out and fades, then the chip rises.
    static let haloDelay: TimeInterval = 0.42
    static let halo = drawAnimation(duration: 0.5)
    static let badgeDelay: TimeInterval = 0.78
    static let echoDelay: TimeInterval = 0.8
    static let echo = drawAnimation(duration: 0.9)
    static let stageNoteDelay: TimeInterval = 0.9
    // A reading that runs down once a second, such as the ring of time left on a code.
    static let tick = Animation.linear(duration: 1)
    // The rows of a pane that has just swapped in follow one another this far apart.
    static let paneStagger: TimeInterval = 0.05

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
