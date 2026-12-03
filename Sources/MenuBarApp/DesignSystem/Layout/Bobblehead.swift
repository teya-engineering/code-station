import AppKit
import QuartzCore
import SwiftUI

// MARK: - The drawing

// A bobblehead's parts, on a grid 72 wide and 96 tall with y running down. The still
// head and the moving figure are both built from these, so they cannot drift apart.
enum BobbleheadArt {
    enum Paint: Hashable {
        // The agent's colour, a darker and a paler step of it.
        case tint, deep, lite
        case ink, paper, crown, crownEdge, spring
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

    static let grid = CGSize(width: 72, height: 96)
    // The part of the grid the head and its hat take, for a head drawn on its own.
    static let headBox = CGRect(x: 8, y: 0, width: 56, height: 63)
    static let headCentre = CGPoint(x: 36, y: 36)
    // Where the head sits on its spring, which is the point it turns about.
    static let neck = CGPoint(x: 36, y: 62)
    static let faceRadius: CGFloat = 21.5
    static var faceBox: CGRect {
        CGRect(x: headCentre.x - faceRadius, y: headCentre.y - faceRadius,
               width: faceRadius * 2, height: faceRadius * 2)
    }
    // Where the figure stands, which is the point it hops and lands on.
    static let feet = CGPoint(x: 36, y: 92)
    static let leftShoulder = CGPoint(x: 26, y: 68)
    static let rightShoulder = CGPoint(x: 46, y: 68)
    static let lightRadius: CGFloat = 2.6

    static func height(for width: CGFloat) -> CGFloat { width * grid.height / grid.width }
    static func headHeight(for width: CGFloat) -> CGFloat { width * headBox.height / headBox.width }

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

    static var shadow: CGPath { CGPath(ellipseIn: CGRect(x: 19, y: 88, width: 34, height: 6), transform: nil) }

    static var body: [Part] { [
        Part(path: pill(24.5, 83, 10.5, 6.5, 3.2), fill: .deep),
        Part(path: pill(37, 83, 10.5, 6.5, 3.2), fill: .deep),
        Part(path: line([(31, 66), (41, 63.5), (31, 61.5), (41, 59), (31, 57)]), stroke: .spring, lineWidth: 1.6),
        Part(path: pill(24, 64, 24, 21, 8), fill: .tint),
        Part(path: pill(28, 66, 9, 1.8, 0.9), fill: .white(0.26)),
    ] }

    // The mark on the chest repeats the role: the swarm's dots, a tick, or three keys.
    static func chest(_ role: MemberTile.Role) -> [Part] {
        switch role {
        case .lead:
            [Part(path: circle(CGPoint(x: 36, y: 74), 1.9), fill: .white(0.9)),
             Part(path: circle(CGPoint(x: 36, y: 69.8), 1.2), fill: .white(0.9)),
             Part(path: circle(CGPoint(x: 39.7, y: 76.2), 1.2), fill: .white(0.9)),
             Part(path: circle(CGPoint(x: 32.3, y: 76.2), 1.2), fill: .white(0.9))]
        case .checker:
            [Part(path: line([(32, 74), (35, 77), (40.5, 70.5)]), stroke: .white(0.92), lineWidth: 2)]
        case .worker:
            [31.5, 36, 40.5].map { Part(path: circle(CGPoint(x: $0, y: 72), 1.5), fill: .white(0.9)) }
        }
    }

    static var keyboard: [Part] { [
        Part(path: pill(20, 79, 32, 6.5, 2.2), fill: .ink),
        Part(path: pill(23, 80.7, 26, 1.1, 0.5), fill: .white(0.5)),
        Part(path: pill(25, 82.8, 22, 1.1, 0.5), fill: .white(0.5)),
    ] }

    static func arm(left: Bool) -> [Part] {
        let limb = CGMutablePath()
        let shoulder = left ? leftShoulder : rightShoulder
        let reach: CGFloat = left ? -1 : 1
        limb.move(to: shoulder)
        limb.addQuadCurve(to: CGPoint(x: shoulder.x + 9 * reach, y: 77),
                          control: CGPoint(x: shoulder.x + 7 * reach, y: 70))
        return [Part(path: limb, stroke: .deep, lineWidth: 4.2),
                Part(path: circle(CGPoint(x: shoulder.x + 9 * reach, y: 78), 3.4),
                     fill: .lite, stroke: .deep, lineWidth: 1.2)]
    }

    static var lens: [Part] { [
        Part(path: line([(56.5, 80), (58.5, 82.5)]), stroke: .deep, lineWidth: 3),
        Part(path: circle(CGPoint(x: 61, y: 85.5), 4.6), fill: .white(0.3), stroke: .white(1), lineWidth: 2),
    ] }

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

// The colours a bobblehead is drawn in. The body, the ring round the picture and the
// hat take the agent's colour. A member that is gone is drawn in grey.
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
        case .spring: Theme.secondaryText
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

    private static func draw(_ part: BobbleheadArt.Part, in context: inout GraphicsContext,
                             palette: BobbleheadPalette) {
        let path = Path(part.path)
        if let fill = part.fill { context.fill(path, with: .color(palette.colour(fill))) }
        if let stroke = part.stroke {
            context.stroke(path, with: .color(palette.colour(stroke)),
                           style: StrokeStyle(lineWidth: part.lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - The whole figure

// One member of a team as a bobblehead: the bot's picture as a big head on a spring,
// over a small body in the agent's colour. The hat says the role and its light says the
// state. The pose says the state too: a working member types, sweeps a magnifier or
// conducts, one that waits for the person waves, and one that is gone hangs its head.
//
// The figure is drawn and moved as layers by Core Animation, so it costs nothing between
// frames. Move it with an offset, never a scale or a rotation, since it is an AppKit
// view. Each new value of `hops`, `shakes` or `wobbles` plays that act once. Under Reduce
// Motion it holds its pose and nothing loops or plays.
struct Bobblehead: View {
    let image: NSImage
    let colour: Color
    let role: MemberTile.Role
    var standing: MemberTile.Standing = .waiting
    var width: CGFloat = SwarmMetrics.figure
    // How far the head leans toward the pointer, in degrees.
    var lean: CGFloat = 0
    var hops = 0
    var shakes = 0
    var wobbles = 0
    // Drops in from above when it first shows, for a member that has just joined.
    var entrance = false
    // What the figure stands on, which the tick's ring is cut from.
    var surface: Color = Theme.statusBand

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var merged: Bool {
        switch standing {
        case .merged, .gone(merged: true): true
        default: false
        }
    }

    var body: some View {
        BobbleheadLayer(image: image, palette: BobbleheadPalette(colour: colour, standing: standing),
                        look: .init(role: role, standing: standing, moving: !reduceMotion, lean: lean),
                        acts: .init(hops: hops, shakes: shakes, wobbles: wobbles), entrance: entrance)
            .frame(width: width, height: BobbleheadArt.height(for: width))
            .overlay(alignment: .topTrailing) {
                if standing == .needsYou {
                    badge(Theme.attention, side: width * 0.3) {
                        Text(verbatim: "?").font(.system(size: width * 0.19, weight: .bold))
                    }
                    .offset(x: width * 0.08, y: width * 0.08)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if merged {
                    badge(Theme.dotOn, side: width * 0.26) {
                        Image(systemName: "checkmark").font(.system(size: width * 0.13, weight: .heavy))
                    }
                    .background(Circle().fill(surface).padding(-Space.xxs))
                    .offset(x: -width * 0.02, y: -width * 0.08)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .motion(Motion.pop, value: standing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func badge(_ fill: Color, side: CGFloat, @ViewBuilder mark: () -> some View) -> some View {
        Circle().fill(fill)
            .frame(width: side, height: side)
            .overlay { mark().foregroundStyle(Theme.onFill) }
    }
}

private struct BobbleheadLayer: NSViewRepresentable {
    let image: NSImage
    let palette: BobbleheadPalette
    let look: BobbleheadView.Look
    let acts: BobbleheadView.Acts
    let entrance: Bool

    func makeNSView(context: Context) -> BobbleheadView {
        BobbleheadView(look: look, acts: acts, entrance: entrance)
    }

    func updateNSView(_ view: BobbleheadView, context: Context) {
        view.update(image: image, look: look, acts: acts) { paint in
            palette.colour(paint).resolve(in: context.environment).cgColor
        }
    }
}

final class BobbleheadView: LoopLayerView {
    struct Look: Equatable {
        var role: MemberTile.Role = .worker
        var standing: MemberTile.Standing = .waiting
        var moving = false
        var lean: CGFloat = 0
    }

    // Counters, each of which plays its act once when it goes up.
    struct Acts: Equatable {
        var hops = 0
        var shakes = 0
        var wobbles = 0
    }

    // The angle each arm rests at in a pose, and how far it swings while that pose loops.
    struct Arm: Equatable {
        var rest: CGFloat = 0
        var swing: ClosedRange<CGFloat>? = nil
        var period: TimeInterval = 0
    }

    private let art = CALayer()
    private let ground = CAShapeLayer()
    // Everything that hops, drops and shakes together.
    private let figure = CALayer()
    // Everything that breathes together.
    private let whole = CALayer()
    private let chest = CALayer()
    private let keyboard = CALayer()
    // The head turns twice: once toward the pointer, and once on its spring.
    private let headLean = CALayer()
    private let head = CALayer()
    private let face = CALayer()
    private let hat = CALayer()
    private let halo = CAShapeLayer()
    private let leftArm = CALayer()
    private let rightArm = CALayer()
    private let lens = CALayer()
    private let dozes = [CATextLayer(), CATextLayer()]
    private var painted: [(CAShapeLayer, BobbleheadArt.Part)] = []

    private var look: Look
    private var acts: Acts
    private var image: NSImage?
    private var pendingDrop: Bool

    init(look: Look, acts: Acts, entrance: Bool) {
        self.look = look
        self.acts = acts
        pendingDrop = entrance
        super.init(frame: .zero)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Reading, for tests

    var loops: Int {
        let looping: [CALayer?] = [head, halo, leftArm, rightArm, whole, hat.sublayers?.last] + dozes
        return looping.compactMap { $0 }.count { $0.animation(forKey: "loop") != nil }
    }
    // Every act played so far, in order.
    private(set) var played: [String] = []
    var armAngles: (left: CGFloat, right: CGFloat) {
        (Self.angle(of: leftArm), Self.angle(of: rightArm))
    }
    var showsKeyboard: Bool { keyboard.opacity > 0 }
    var showsLens: Bool { lens.opacity > 0 }

    private static func angle(of layer: CALayer) -> CGFloat {
        (layer.value(forKeyPath: "transform.rotation.z") as? CGFloat ?? 0) * 180 / .pi
    }

    // MARK: Building

    private func group(_ layer: CALayer, about pivot: CGPoint, in parent: CALayer) {
        let grid = BobbleheadArt.grid
        layer.bounds = CGRect(origin: .zero, size: grid)
        layer.anchorPoint = CGPoint(x: pivot.x / grid.width, y: pivot.y / grid.height)
        layer.position = pivot
        parent.addSublayer(layer)
    }

    private func draw(_ parts: [BobbleheadArt.Part], in parent: CALayer) {
        for part in parts {
            let shape = CAShapeLayer()
            shape.frame = CGRect(origin: .zero, size: BobbleheadArt.grid)
            shape.path = part.path
            shape.lineWidth = part.lineWidth
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.fillColor = nil
            parent.addSublayer(shape)
            painted.append((shape, part))
        }
    }

    private func build() {
        let grid = BobbleheadArt.grid
        art.bounds = CGRect(origin: .zero, size: grid)
        art.anchorPoint = .zero
        layer?.addSublayer(art)

        ground.frame = art.bounds
        ground.path = BobbleheadArt.shadow
        ground.fillColor = NSColor.black.withAlphaComponent(0.13).cgColor
        art.addSublayer(ground)

        group(figure, about: BobbleheadArt.feet, in: art)
        group(whole, about: BobbleheadArt.feet, in: figure)
        draw(BobbleheadArt.body, in: whole)
        group(chest, about: BobbleheadArt.feet, in: whole)
        group(keyboard, about: BobbleheadArt.feet, in: whole)
        draw(BobbleheadArt.keyboard, in: keyboard)
        group(headLean, about: BobbleheadArt.neck, in: whole)
        group(head, about: BobbleheadArt.neck, in: headLean)
        draw(BobbleheadArt.headFrame, in: head)
        face.frame = BobbleheadArt.faceBox
        face.cornerRadius = BobbleheadArt.faceRadius
        face.masksToBounds = true
        face.contentsGravity = .resizeAspectFill
        head.addSublayer(face)
        group(hat, about: BobbleheadArt.neck, in: head)
        halo.fillColor = nil
        halo.opacity = 0
        group(leftArm, about: BobbleheadArt.leftShoulder, in: whole)
        draw(BobbleheadArt.arm(left: true), in: leftArm)
        group(rightArm, about: BobbleheadArt.rightShoulder, in: whole)
        draw(BobbleheadArt.arm(left: false), in: rightArm)
        group(lens, about: BobbleheadArt.rightShoulder, in: rightArm)
        draw(BobbleheadArt.lens, in: lens)

        for (index, doze) in dozes.enumerated() {
            let size: CGFloat = index == 0 ? 10 : 8
            let serif = NSFont.systemFont(ofSize: size, weight: .bold).fontDescriptor.withDesign(.serif)
            doze.font = serif.flatMap { NSFont(descriptor: $0, size: size) }
            doze.fontSize = size
            doze.string = "z"
            doze.alignmentMode = .center
            doze.frame = CGRect(x: index == 0 ? 56 : 62, y: 2, width: 10, height: 12)
            doze.opacity = 0
            art.addSublayer(doze)
        }
        dressForRole()
    }

    // The hat, its light and the chest mark change with the role, so they are drawn again
    // when it does.
    private func dressForRole() {
        painted.removeAll { entry in hat.sublayers?.contains(entry.0) == true || chest.sublayers?.contains(entry.0) == true }
        hat.sublayers?.forEach { $0.removeFromSuperlayer() }
        chest.sublayers?.forEach { $0.removeFromSuperlayer() }
        draw(BobbleheadArt.chest(look.role), in: chest)
        draw(BobbleheadArt.hat(look.role), in: hat)
        let centre = BobbleheadArt.lightCentre(look.role)
        let side = BobbleheadArt.lightRadius * 2
        halo.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        halo.position = centre
        halo.path = CGPath(ellipseIn: halo.bounds, transform: nil)
        hat.addSublayer(halo)
        // Last, so the light sits over its halo.
        draw([BobbleheadArt.light(look.role)], in: hat)
    }

    override func layoutLayers() {
        let scale = bounds.width / BobbleheadArt.grid.width
        art.position = .zero
        art.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    }

    // MARK: Updating

    func update(image: NSImage, look: Look, acts: Acts, colour: (BobbleheadArt.Paint) -> CGColor) {
        let was = self.look
        let played = self.acts
        self.look = look
        self.acts = acts
        LayerLoop.still {
            if look.role != was.role { dressForRole() }
            for (shape, part) in painted {
                shape.fillColor = part.fill.map(colour)
                shape.strokeColor = part.stroke.map(colour)
            }
            halo.fillColor = colour(.light)
            face.backgroundColor = colour(.ink)
            dozes.forEach { $0.foregroundColor = NSColor.tertiaryLabelColor.cgColor }
            let gone = look.standing.isGone
            if image !== self.image || gone != was.standing.isGone {
                self.image = image
                face.contents = Self.picture(image, grey: gone)
            }
            figure.opacity = gone ? 0.55 : 1
            face.opacity = gone ? 0.45 : 1
        }
        pose(animated: look.moving && look.standing != was.standing && window != nil)
        if look.lean != was.lean { lean(animated: look.moving) }
        if look.standing != was.standing || look.moving != was.moving || look.role != was.role {
            restartLoops()
        }
        guard look.moving, window != nil else { return }
        if acts.hops > played.hops { hop() }
        if acts.shakes > played.shakes { shake() }
        if acts.wobbles > played.wobbles || acts.hops > played.hops { wobble() }
    }

    private static func picture(_ image: NSImage, grey: Bool) -> CGImage? {
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        guard grey, let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return picture }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return context.makeImage() ?? picture
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, pendingDrop else { return }
        pendingDrop = false
        if look.moving {
            drop()
            wobble()
        }
    }

    // MARK: Poses

    static func arms(role: MemberTile.Role, standing: MemberTile.Standing) -> (left: Arm, right: Arm) {
        switch (standing, role) {
        case (.needsYou, _):
            (Arm(), Arm(rest: -112, swing: -126 ... -100, period: Motion.figureWavePeriod))
        case (.working, .worker):
            (Arm(rest: -62, swing: -66 ... -57, period: Motion.figureTypePeriod),
             Arm(rest: 62, swing: 57 ... 66, period: Motion.figureTypePeriod))
        case (.working, .checker):
            (Arm(), Arm(rest: -70, swing: -82 ... -58, period: Motion.figureSweepPeriod))
        case (.working, .lead):
            (Arm(rest: 46, swing: 30 ... 64, period: Motion.figureConductPeriod),
             Arm(rest: -46, swing: -64 ... -30, period: Motion.figureConductPeriod))
        default:
            (Arm(), Arm())
        }
    }

    private static func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }

    private func pose(animated: Bool) {
        let arms = Self.arms(role: look.role, standing: look.standing)
        let working = look.standing == .working
        let change = {
            self.leftArm.setValue(Self.radians(arms.left.rest), forKeyPath: "transform.rotation.z")
            self.rightArm.setValue(Self.radians(arms.right.rest), forKeyPath: "transform.rotation.z")
            self.keyboard.opacity = working && self.look.role == .worker ? 1 : 0
            self.lens.opacity = working && self.look.role == .checker ? 1 : 0
            // A member that is gone hangs its head.
            var tipped = CATransform3DIdentity
            if self.look.standing.isGone {
                tipped = CATransform3DTranslate(CATransform3DMakeRotation(Self.radians(19), 0, 0, 1), 0, 2, 0)
            }
            self.head.transform = tipped
        }
        guard animated else { return LayerLoop.still(change) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.controlDuration)
        CATransaction.setAnimationTimingFunction(Motion.controlCurve)
        change()
        CATransaction.commit()
    }

    private func lean(animated: Bool) {
        let change = { self.headLean.setValue(Self.radians(self.look.lean), forKeyPath: "transform.rotation.z") }
        guard animated else { return LayerLoop.still(change) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(Motion.figureLeanDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        change()
        CATransaction.commit()
    }

    // MARK: Loops

    override func restartLoops() {
        let light = hat.sublayers?.last
        let looping: [CALayer?] = [head, halo, leftArm, rightArm, whole, light] + dozes + (chest.sublayers ?? [])
        for layer in looping.compactMap({ $0 }) {
            layer.removeAnimation(forKey: "loop")
        }
        guard look.moving else { return }
        let arms = Self.arms(role: look.role, standing: look.standing)
        swing(leftArm, arms.left)
        swing(rightArm, arms.right)

        switch look.standing {
        case .working:
            nod(period: Motion.figureNodPeriod)
            let spread = CAAnimationGroup()
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = 2.6
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.5
            fade.toValue = 0
            spread.animations = [grow, fade]
            spread.duration = Motion.figureHaloPeriod
            spread.timingFunction = CAMediaTimingFunction(name: .easeOut)
            halo.add(LayerLoop.repeating(spread, period: Motion.figureHaloPeriod), forKey: "loop")
            if look.role == .worker {
                for (index, key) in (chest.sublayers ?? []).enumerated() {
                    let press = CAKeyframeAnimation(keyPath: "opacity")
                    press.values = [0.35, 1, 0.35, 0.35]
                    press.keyTimes = [0, 0.3, 0.6, 1]
                    press.duration = Motion.figureHaloPeriod
                    let looped = LayerLoop.repeating(press, period: Motion.figureHaloPeriod)
                    looped.timeOffset += Motion.figureHaloPeriod - Double(index) * 0.2
                    key.add(looped, forKey: "loop")
                }
            }
        case .waiting, .merged:
            nod(period: Motion.figureIdlePeriod)
            let breath = CAAnimationGroup()
            breath.animations = [
                LayerLoop.swing("transform.scale.x", from: 1, to: 1.012, period: Motion.figureBreathPeriod),
                LayerLoop.swing("transform.scale.y", from: 1, to: 0.985, period: Motion.figureBreathPeriod),
            ]
            breath.duration = Motion.figureBreathPeriod
            whole.add(LayerLoop.repeating(breath, period: Motion.figureBreathPeriod), forKey: "loop")
            if look.standing == .waiting { doze() }
        case .needsYou:
            let blink = CAKeyframeAnimation(keyPath: "opacity")
            blink.values = [1, 0.25]
            blink.calculationMode = .discrete
            blink.duration = Motion.figureBlinkPeriod
            light?.add(LayerLoop.repeating(blink, period: Motion.figureBlinkPeriod), forKey: "loop")
        case .gone:
            break
        }
    }

    private func swing(_ arm: CALayer, _ pose: Arm) {
        guard let swing = pose.swing else { return }
        let loop = LayerLoop.swing("transform.rotation.z", from: Self.radians(swing.lowerBound),
                                   to: Self.radians(swing.upperBound), period: pose.period)
        arm.add(LayerLoop.repeating(loop, period: pose.period), forKey: "loop")
    }

    private func nod(period: TimeInterval) {
        let loop = LayerLoop.swing("transform.rotation.z", from: Self.radians(-4), to: Self.radians(4),
                                   period: period)
        head.add(LayerLoop.repeating(loop, period: period), forKey: "loop")
    }

    // A small "z" drifts up and away, and a second one follows half a beat behind.
    private func doze() {
        for (index, doze) in dozes.enumerated() {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.9, 0]
            fade.keyTimes = [0, 0.3, 1]
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 6
            rise.toValue = -12
            let drift = CABasicAnimation(keyPath: "transform.translation.x")
            drift.fromValue = 0
            drift.toValue = 7
            let group = CAAnimationGroup()
            group.animations = [fade, rise, drift]
            group.duration = Motion.figureDozePeriod
            let looped = LayerLoop.repeating(group, period: Motion.figureDozePeriod)
            looped.timeOffset += Double(index) * Motion.figureDozePeriod / 2
            doze.add(looped, forKey: "loop")
        }
    }

    // MARK: Acts

    private static func moved(_ x: CGFloat, _ y: CGFloat, scale: (CGFloat, CGFloat) = (1, 1),
                              turn: CGFloat = 0) -> NSValue {
        var transform = CATransform3DMakeTranslation(x, y, 0)
        transform = CATransform3DRotate(transform, radians(turn), 0, 0, 1)
        transform = CATransform3DScale(transform, scale.0, scale.1, 1)
        return NSValue(caTransform3D: transform)
    }

    private func play(_ values: [NSValue], at times: [NSNumber], duration: TimeInterval) {
        let act = CAKeyframeAnimation(keyPath: "transform")
        act.values = values
        act.keyTimes = times
        act.duration = duration
        act.timingFunction = CAMediaTimingFunction(name: .easeOut)
        figure.add(act, forKey: "act")
    }

    // A squash, a jump and a landing, for a member a post has just reached.
    private func hop() {
        played.append("hop")
        play([Self.moved(0, 0), Self.moved(0, 2, scale: (1.07, 0.9)), Self.moved(0, -13, scale: (0.95, 1.06)),
              Self.moved(0, 0, scale: (1.05, 0.94)), Self.moved(0, 0)],
             at: [0, 0.2, 0.52, 0.82, 1], duration: Motion.figureHopDuration)
    }

    // One shake, for a member told of a problem.
    private func shake() {
        played.append("shake")
        play([Self.moved(0, 0), Self.moved(-5, 0, turn: -4), Self.moved(5, 0, turn: 4),
              Self.moved(-3, 0, turn: -2), Self.moved(2, 0), Self.moved(0, 0)],
             at: [0, 0.15, 0.35, 0.55, 0.75, 1], duration: Motion.shakeDuration)
    }

    // A member that joins drops in from above and lands with a squash.
    private func drop() {
        played.append("drop")
        play([Self.moved(0, -54, scale: (0.9, 1.12)), Self.moved(0, 0, scale: (1.1, 0.88)),
              Self.moved(0, -6, scale: (0.97, 1.04)), Self.moved(0, 0)],
             at: [0, 0.55, 0.78, 1], duration: Motion.figureDropDuration)
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = figure.opacity
        appear.duration = Motion.figureDropDuration * 0.55
        figure.add(appear, forKey: "appear")
    }

    // The head wobbles on its spring and comes to rest. It adds to the nod under it, so
    // the two do not fight.
    private func wobble() {
        played.append("wobble")
        let act = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        act.values = [0, -13, 10, -7, 4, -2, 0].map { Self.radians($0) }
        act.keyTimes = [0, 0.12, 0.3, 0.48, 0.66, 0.84, 1]
        act.duration = Motion.figureWobbleDuration
        act.timingFunction = CAMediaTimingFunction(name: .easeOut)
        act.isAdditive = true
        head.add(act, forKey: "act")
    }
}
