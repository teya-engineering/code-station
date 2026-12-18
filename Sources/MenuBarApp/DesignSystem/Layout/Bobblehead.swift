import AppKit
import SwiftUI
import StationCore

// MARK: - The drawing

// A bobblehead's head in parts, on a grid with y running down: the round frame the
// picture is cut into, the hat that says the role and the light on it.
enum BobbleheadArt {
    enum Paint: Hashable {
        // The agent's colour, a darker and a paler step of it.
        case tint, deep, lite
        case ink, paper, crown, crownEdge
        case white(Double)
        // The hat light, which is the state light.
        case light
    }

    struct Part {
        var path: CGPath
        var fill: Paint? = nil
        var stroke: Paint? = nil
        var lineWidth: CGFloat = 0
    }

    // The part of the grid the head and its hat take.
    static let headBox = CGRect(x: 8, y: 0, width: 56, height: 63)
    static let headCentre = CGPoint(x: 36, y: 36)
    static let faceRadius: CGFloat = 21.5
    static var faceBox: CGRect {
        CGRect(x: headCentre.x - faceRadius, y: headCentre.y - faceRadius,
               width: faceRadius * 2, height: faceRadius * 2)
    }
    static let lightRadius: CGFloat = 2.6
    // The dashed ring that stands where a head will be.
    static var ghostRing: CGPath { circle(headCentre, 23.4) }

    static func headHeight(for width: CGFloat) -> CGFloat { width * headBox.height / headBox.width }
    // Where a head turns when it leans or bobbles: low on the face, as if on a spring.
    static let neck = UnitPoint(x: 0.5, y: 0.82)

    static func lightCentre(_ role: MemberTile.Role) -> CGPoint {
        CGPoint(x: 36, y: role == .lead ? 10.5 : 8)
    }

    private static func circle(_ centre: CGPoint, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                 width: radius * 2, height: radius * 2), transform: nil)
    }

    private static func pill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                             _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
               cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func line(_ points: [(CGFloat, CGFloat)], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        if closed { path.closeSubpath() }
        return path
    }

    // The round frame the picture is cut into: a paper edge, then a ring of the agent's
    // colour.
    static var headFrame: [Part] { [
        Part(path: circle(headCentre, 26.2), fill: .paper),
        Part(path: circle(headCentre, 24.2), fill: .tint),
        Part(path: circle(headCentre, faceRadius), fill: .ink),
    ] }

    // The hat carries the role, so the role never rests on colour: a crown for the
    // coordinator, a hard hat for a worker, a peaked cap for the one that checks.
    static func hat(_ role: MemberTile.Role) -> [Part] {
        switch role {
        case .lead:
            return [Part(path: line([(23, 15.5), (21, 3.5), (29, 9), (36, 1), (43, 9), (51, 3.5), (49, 15.5)],
                                    closed: true),
                         fill: .crown, stroke: .crownEdge, lineWidth: 1.2)]
        case .checker:
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: 22.5, y: 13.5))
            dome.addQuadCurve(to: CGPoint(x: 36, y: 3), control: CGPoint(x: 23, y: 3))
            dome.addQuadCurve(to: CGPoint(x: 49.5, y: 13.5), control: CGPoint(x: 49, y: 3))
            dome.closeSubpath()
            let peak = CGMutablePath()
            peak.move(to: CGPoint(x: 20, y: 12.5))
            peak.addLine(to: CGPoint(x: 50, y: 12.5))
            peak.addQuadCurve(to: CGPoint(x: 56.5, y: 17), control: CGPoint(x: 55, y: 12.5))
            peak.addLine(to: CGPoint(x: 20, y: 17))
            peak.closeSubpath()
            return [Part(path: dome, fill: .deep), Part(path: peak, fill: .ink)]
        case .worker:
            let dome = CGMutablePath()
            dome.move(to: CGPoint(x: 22, y: 14))
            dome.addCurve(to: CGPoint(x: 36, y: 1.5), control1: CGPoint(x: 22, y: 7.1),
                          control2: CGPoint(x: 28.3, y: 1.5))
            dome.addCurve(to: CGPoint(x: 50, y: 14), control1: CGPoint(x: 43.7, y: 1.5),
                          control2: CGPoint(x: 50, y: 7.1))
            dome.closeSubpath()
            return [Part(path: dome, fill: .lite),
                    Part(path: pill(18.5, 12.5, 35, 3.8, 1.9), fill: .deep),
                    Part(path: pill(34.5, 2.5, 3, 9, 1.5), fill: .white(0.26))]
        }
    }

    static func light(_ role: MemberTile.Role) -> Part {
        Part(path: circle(lightCentre(role), lightRadius), fill: .light)
    }

    // Where a picture goes so that it fills the round frame, cut to the frame's shape
    // from its middle.
    static func faceRect(for image: CGSize) -> CGRect {
        guard image.width > 0, image.height > 0 else { return faceBox }
        let scale = max(faceBox.width / image.width, faceBox.height / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: faceBox.midX - size.width / 2, y: faceBox.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}

// The colours a bobblehead is drawn in. The ring round the picture and the hat take
// the agent's colour. A member that is gone is drawn in grey.
struct BobbleheadPalette {
    let tint: Color
    let light: Color

    init(colour: Color, standing: MemberTile.Standing?) {
        tint = standing?.isGone == true ? Theme.dotOff : colour
        light = Self.light(for: standing)
    }

    // The hat light is the state light: green while working and once merged, amber
    // while it waits for the person, grey while it stands by, and off once it is gone.
    static func light(for standing: MemberTile.Standing?) -> Color {
        switch standing {
        case .working, .merged: Theme.dotOn
        case .needsYou: Theme.attention
        case .waiting, nil: Theme.dotOff
        case .gone: Theme.dotGone
        }
    }

    func colour(_ paint: BobbleheadArt.Paint) -> Color {
        switch paint {
        case .tint: tint
        case .deep: tint.mix(with: Theme.figureInk, by: 0.32)
        case .lite: tint.mix(with: .white, by: 0.26)
        case .ink: Theme.figureInk
        case .paper: Theme.figurePaper
        case .crown: Theme.crown
        case .crownEdge: Theme.crownEdge
        case .white(let alpha): Color.white.opacity(alpha)
        case .light: light
        }
    }
}

// MARK: - The head on its own

// A bobblehead's head, standing still: the bot's picture cut round, ringed in the
// agent's colour, under the hat that says the role. It is one plain drawing, so it can
// sit in a row of a long list, or on something that is scaled or flown.
struct BobbleHead: View {
    let image: NSImage
    let colour: Color
    let role: MemberTile.Role
    // Lights the hat. Nil leaves the light grey, for a head that only says who.
    var standing: MemberTile.Standing? = nil
    var width: CGFloat = SwarmMetrics.postHead

    var body: some View {
        let palette = BobbleheadPalette(colour: colour, standing: standing)
        let gone = standing?.isGone == true
        Canvas { context, size in
            let box = BobbleheadArt.headBox
            let scale = size.width / box.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            for part in BobbleheadArt.headFrame { Self.draw(part, in: &context, palette: palette) }
            var face = context
            face.clip(to: Path(ellipseIn: BobbleheadArt.faceBox))
            face.draw(Image(nsImage: image), in: BobbleheadArt.faceRect(for: image.size))
            for part in BobbleheadArt.hat(role) + [BobbleheadArt.light(role)] {
                Self.draw(part, in: &context, palette: palette)
            }
        }
        .frame(width: width, height: BobbleheadArt.headHeight(for: width))
        .saturation(gone ? 0.1 : 1)
        .opacity(gone ? 0.6 : 1)
        .accessibilityHidden(true)
    }

    fileprivate static func draw(_ part: BobbleheadArt.Part, in context: inout GraphicsContext,
                                 palette: BobbleheadPalette) {
        let path = Path(part.path)
        if let fill = part.fill { context.fill(path, with: .color(palette.colour(fill))) }
        if let stroke = part.stroke {
            context.stroke(path, with: .color(palette.colour(stroke)),
                           style: StrokeStyle(lineWidth: part.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

// The place a head will take before there is a member to wear it: a dashed ring in the
// agent's colour under a faint hat. The hat still says the role. `mark` writes a sign in
// the ring, such as a question mark while the size of a team is still open.
struct GhostHead: View {
    let colour: Color
    let role: MemberTile.Role
    var mark: String? = nil
    var width: CGFloat = SwarmMetrics.stageHead

    var body: some View {
        let palette = BobbleheadPalette(colour: colour, standing: nil)
        Canvas { context, size in
            let box = BobbleheadArt.headBox
            let scale = size.width / box.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            let ring = Path(BobbleheadArt.ghostRing)
            context.fill(ring, with: .color(colour.opacity(0.09)))
            context.stroke(ring, with: .color(colour),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3.4, 3.6]))
            var hat = context
            hat.opacity = 0.5
            for part in BobbleheadArt.hat(role) { BobbleHead.draw(part, in: &hat, palette: palette) }
            if let mark {
                context.draw(Text(mark).font(.system(size: 17, weight: .semibold)).foregroundStyle(colour),
                             at: BobbleheadArt.headCentre)
            }
        }
        .frame(width: width, height: BobbleheadArt.headHeight(for: width))
        .accessibilityHidden(true)
    }
}

// What a head on its own does when something happens to its member. Each new value of
// `hops`, `shakes` or `bobbles` plays that act once, and `drops` lets it fall into place
// when it first shows, for a member that has just joined. A bobble is for a head that has
// just been set down: it rocks on its neck, first against the way it came (`leans` is
// one for a head that came from the leading side and minus one from the trailing side),
// and sends out one ring in `ring`. Under Reduce Motion it stands still.
private struct HeadActs: ViewModifier {
    let hops: Int
    let shakes: Int
    let bobbles: Int
    let leans: CGFloat
    let ring: Color?
    let drops: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false

    private struct Ring {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                .keyframeAnimator(initialValue: CGFloat(0), trigger: hops) { view, rise in
                    view.offset(y: rise)
                } keyframes: { _ in
                    CubicKeyframe(-SwarmMetrics.headHop, duration: Motion.figureHopDuration * 0.4)
                    CubicKeyframe(0, duration: Motion.figureHopDuration * 0.6)
                }
                .keyframeAnimator(initialValue: CGFloat(0), trigger: shakes) { view, lean in
                    view.offset(x: lean)
                } keyframes: { _ in
                    LinearKeyframe(-SwarmMetrics.headHop, duration: Motion.shakeDuration / 5)
                    LinearKeyframe(SwarmMetrics.headHop, duration: Motion.shakeDuration / 5)
                    LinearKeyframe(-SwarmMetrics.headHop / 2, duration: Motion.shakeDuration / 5)
                    LinearKeyframe(SwarmMetrics.headHop / 3, duration: Motion.shakeDuration / 5)
                    LinearKeyframe(0, duration: Motion.shakeDuration / 5)
                }
                .keyframeAnimator(initialValue: 0.0, trigger: bobbles) { view, turn in
                    view.rotationEffect(.degrees(turn * Double(leans)), anchor: BobbleheadArt.neck)
                } keyframes: { _ in
                    CubicKeyframe(SwarmMetrics.headBobble[0], duration: Motion.figureHopDuration * 0.2)
                    CubicKeyframe(SwarmMetrics.headBobble[1], duration: Motion.figureHopDuration * 0.25)
                    CubicKeyframe(SwarmMetrics.headBobble[2], duration: Motion.figureHopDuration * 0.23)
                    CubicKeyframe(SwarmMetrics.headBobble[3], duration: Motion.figureHopDuration * 0.18)
                    CubicKeyframe(0, duration: Motion.figureHopDuration * 0.14)
                }
                .background {
                    if let ring {
                        GeometryReader { geometry in
                            let scale = geometry.size.width / BobbleheadArt.headBox.width
                            let side = BobbleheadArt.faceRadius * 2 * scale + Space.xs
                            Circle()
                                .stroke(ring, lineWidth: 1.5)
                                .frame(width: side, height: side)
                                .keyframeAnimator(initialValue: Ring(), trigger: bobbles) { view, ring in
                                    view.scaleEffect(ring.scale).opacity(ring.opacity)
                                } keyframes: { _ in
                                    KeyframeTrack(\.scale) {
                                        MoveKeyframe(1)
                                        CubicKeyframe(SwarmMetrics.headRingReach, duration: Motion.ringDuration)
                                    }
                                    KeyframeTrack(\.opacity) {
                                        MoveKeyframe(0.6)
                                        CubicKeyframe(0, duration: Motion.ringDuration)
                                    }
                                }
                                .position(x: geometry.size.width / 2,
                                          y: (BobbleheadArt.headCentre.y - BobbleheadArt.headBox.minY) * scale)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .offset(y: drops && !landed ? -SwarmMetrics.headDrop : 0)
                .opacity(drops && !landed ? 0 : 1)
                .onAppear {
                    guard drops else { return }
                    withAnimation(Motion.drawAnimation(duration: Motion.figureDropDuration)) { landed = true }
                }
        }
    }
}

extension View {
    func headActs(hops: Int = 0, shakes: Int = 0, bobbles: Int = 0, leans: CGFloat = 1, ring: Color? = nil,
                  drops: Bool = false) -> some View {
        modifier(HeadActs(hops: hops, shakes: shakes, bobbles: bobbles, leans: leans, ring: ring, drops: drops))
    }
}
