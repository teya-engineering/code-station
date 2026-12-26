import AppKit
import SwiftUI

// A brush at work: it comes down, paints one short stroke, lifts, and goes back for the
// next while the stroke dries away. With `active` off, or under Reduce Motion, it rests
// at the end of a finished stroke.
struct PaintingBrush: View {
    var colour: Color = .secondary
    var paint: Color = Theme.accent
    var active = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PaintingBrushLayer(colour: colour, paint: paint, moving: active && !reduceMotion)
            .frame(width: PaintingBrushView.size.width, height: PaintingBrushView.size.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct PaintingBrushLayer: NSViewRepresentable {
    let colour: Color
    let paint: Color
    let moving: Bool

    func makeNSView(context: Context) -> PaintingBrushView { PaintingBrushView() }

    func updateNSView(_ view: PaintingBrushView, context: Context) {
        view.update(ink: colour.resolve(in: context.environment).cgColor,
                    paint: paint.resolve(in: context.environment).cgColor, moving: moving)
    }
}

final class PaintingBrushView: LoopLayerView {
    static let size = CGSize(width: 62, height: 44)
    static let period: CFTimeInterval = 2.6

    private static let glyphSize: CGFloat = 26
    // Where the tip of the bristles sits in the symbol, from its top left corner. The
    // brush is held and turned by its tip, so the tip stays on the paint.
    private static let tip = CGPoint(x: 0.1, y: 0.92)
    private static let strokeStart = CGPoint(x: 6, y: 38)
    private static let strokeEnd = CGPoint(x: 32, y: 38)
    // How far the brush is held off the sheet between strokes.
    private static let lift: CGFloat = 5
    // The parts of one round, as shares of the period: the brush is down by `down`, has
    // painted by `painted`, is off the sheet by `lifted` and back at the start by `back`.
    private static let down = 0.07, painted = 0.47, lifted = 0.55, back = 0.86
    private static let lean: (resting: CGFloat, painting: CGFloat) = (-0.06, 0.12)
    private static let steps = 12

    // Holds the drawing at its fixed size, so the loop's points never depend on the view's.
    private let sheet = CALayer()
    private let stroke = CAShapeLayer()
    private let glyph = CALayer()
    private var ink: CGColor?
    private var drawnScale: CGFloat = 0
    private(set) var moving = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        stroke.fillColor = nil
        stroke.lineWidth = 3
        stroke.lineCap = .round
        stroke.path = Self.strokePath
        stroke.frame = CGRect(origin: .zero, size: Self.size)
        glyph.anchorPoint = Self.tip
        glyph.position = Self.strokeEnd
        glyph.setAffineTransform(CGAffineTransform(rotationAngle: Self.lean.painting))
        sheet.bounds = stroke.frame
        sheet.addSublayer(stroke)
        sheet.addSublayer(glyph)
        layer?.addSublayer(sheet)
    }

    var loops: [String] { (stroke.animationKeys() ?? []) + (glyph.animationKeys() ?? []) }

    func update(ink: CGColor, paint: CGColor, moving: Bool) {
        LayerLoop.still { stroke.strokeColor = paint }
        if ink != self.ink {
            self.ink = ink
            drawGlyph()
        }
        guard moving != self.moving else { return }
        self.moving = moving
        restartLoops()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if drawnScale != window?.backingScaleFactor { drawGlyph() }
    }

    private func drawGlyph() {
        guard let ink else { return }
        let look = NSImage.SymbolConfiguration(pointSize: Self.glyphSize, weight: .light)
            .applying(.init(paletteColors: [NSColor(cgColor: ink) ?? .secondaryLabelColor]))
        guard let image = NSImage(systemSymbolName: "paintbrush.pointed", accessibilityDescription: nil)?
            .withSymbolConfiguration(look) else { return }
        drawnScale = window?.backingScaleFactor ?? 2
        LayerLoop.still {
            glyph.bounds = CGRect(origin: .zero, size: image.size)
            glyph.contentsScale = drawnScale
            glyph.contents = image.layerContents(forContentsScale: drawnScale)
        }
    }

    override func layoutLayers() {
        sheet.position = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override func restartLoops() {
        stroke.removeAnimation(forKey: "paint")
        glyph.removeAnimation(forKey: "paint")
        guard moving else { return }

        // The brush and the wet end of the stroke share these points and times, so the
        // tip is always on the paint it has just laid.
        let stops = (0...Self.steps).map { Self.eased(Double($0) / Double(Self.steps)) }
        let along = stops.map { Self.strokePoint(at: $0) }
        var covered = [0.0]
        for index in 1..<along.count {
            covered.append(covered[index - 1] + hypot(along[index].x - along[index - 1].x,
                                                      along[index].y - along[index - 1].y))
        }
        let paintTimes = (0...Self.steps).map {
            Self.down + (Self.painted - Self.down) * Double($0) / Double(Self.steps)
        }

        let above = CGPoint(x: 0, y: -Self.lift)
        let from = Self.strokeStart + above, to = Self.strokeEnd + above
        // The way back swings a little higher, so it reads as a hand and not a rail.
        let crest = CGPoint(x: (from.x + to.x) / 2, y: from.y - Self.lift * 1.6)
        let wayBack = stops.dropFirst().map { stop -> CGPoint in
            let near = 1 - stop
            return CGPoint(x: near * near * to.x + 2 * near * stop * crest.x + stop * stop * from.x,
                           y: near * near * to.y + 2 * near * stop * crest.y + stop * stop * from.y)
        }
        let backTimes = (1...Self.steps).map {
            Self.lifted + (Self.back - Self.lifted) * Double($0) / Double(Self.steps)
        }

        let move = CAKeyframeAnimation(keyPath: "position")
        move.values = ([from] + along + [to] + wayBack + [from])
            .map { NSValue(point: $0) }
        move.keyTimes = ([0] + paintTimes + [Self.lifted] + backTimes + [1]).map { NSNumber(value: $0) }

        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.values = [Self.lean.resting, Self.lean.resting, Self.lean.painting,
                       Self.lean.painting, Self.lean.resting, Self.lean.resting]
        turn.keyTimes = [0, Self.down, Self.painted, Self.lifted, Self.back, 1].map { NSNumber(value: $0) }
        turn.timingFunctions = Array(repeating: LayerLoop.swingCurve, count: 5)

        let hand = CAAnimationGroup()
        hand.animations = [move, turn]
        hand.duration = Self.period
        glyph.add(LayerLoop.repeating(hand, period: Self.period), forKey: "paint")

        let draw = CAKeyframeAnimation(keyPath: "strokeEnd")
        draw.values = [0.0] + covered.map { $0 / (covered.last ?? 1) } + [1.0]
        draw.keyTimes = ([0] + paintTimes + [1]).map { NSNumber(value: $0) }

        let dry = CAKeyframeAnimation(keyPath: "opacity")
        dry.values = [1, 1, 0, 0]
        dry.keyTimes = [0, Self.lifted, Self.back, 1].map { NSNumber(value: $0) }

        let mark = CAAnimationGroup()
        mark.animations = [draw, dry]
        mark.duration = Self.period
        stroke.add(LayerLoop.repeating(mark, period: Self.period), forKey: "paint")
    }

    private static func eased(_ share: Double) -> Double { share * share * (3 - 2 * share) }

    // A shallow wave, so the stroke looks made by hand.
    private static let bend = (CGPoint(x: strokeStart.x + 9, y: strokeStart.y - 6),
                               CGPoint(x: strokeEnd.x - 9, y: strokeEnd.y + 5))

    private static var strokePath: CGPath {
        let path = CGMutablePath()
        path.move(to: strokeStart)
        path.addCurve(to: strokeEnd, control1: bend.0, control2: bend.1)
        return path
    }

    private static func strokePoint(at share: Double) -> CGPoint {
        let far = CGFloat(share), near = 1 - far
        let weights = [near * near * near, 3 * near * near * far, 3 * near * far * far, far * far * far]
        let points = [strokeStart, bend.0, bend.1, strokeEnd]
        return CGPoint(x: zip(weights, points).reduce(0) { $0 + $1.0 * $1.1.x },
                       y: zip(weights, points).reduce(0) { $0 + $1.0 * $1.1.y })
    }
}

private func + (left: CGPoint, right: CGPoint) -> CGPoint {
    CGPoint(x: left.x + right.x, y: left.y + right.y)
}
