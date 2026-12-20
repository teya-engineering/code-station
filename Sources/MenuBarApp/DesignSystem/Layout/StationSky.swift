import AppKit
import QuartzCore
import SwiftUI

// What lives in the sky of the station painting: a few birds drifting over the valley by
// day, stars over the open sky by night, and a scatter of glints over the meadow at any
// hour. It lies over the whole painting, and every place in it is a share of the
// painting's size, so it stays put however the banner crops. Under Reduce Motion it
// holds still.
struct StationSky: View {
    let isNight: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StationSkyLayer(isNight: isNight, moving: !reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct StationSkyLayer: NSViewRepresentable {
    let isNight: Bool
    let moving: Bool

    func makeNSView(context: Context) -> StationSkyView { StationSkyView() }

    func updateNSView(_ view: StationSkyView, context: Context) {
        view.update(isNight: isNight, moving: moving)
    }
}

final class StationSkyView: LoopLayerView {
    // Where each bird sits, as a share of the painting's width and height: a loose flock
    // over the haze, just left of the mountains.
    static let birdSpots: [CGPoint] = [
        CGPoint(x: 0.36, y: 0.33), CGPoint(x: 0.38, y: 0.30),
        CGPoint(x: 0.40, y: 0.32), CGPoint(x: 0.35, y: 0.36),
    ]
    // Stars fill the empty sky on the left. The glints sit low on the right, over the
    // grass and the flowers by the track.
    static let starSpots: [CGPoint] = (0..<16).map { index in
        spot(x: 7 + index * 7 % 53, y: 20 + index * 7 % 25)
    }
    static let glintSpots: [CGPoint] = (16..<40).map { index in
        spot(x: 36 + index * 17 % 64, y: 64 + index * 17 % 24)
    }

    private static func spot(x: Int, y: Int) -> CGPoint {
        CGPoint(x: CGFloat(x) / 100, y: CGFloat(y) / 100)
    }

    // The colours are taken from the painting rather than the theme, since they belong
    // to it: the dark green of its pine shadows, and the warm white of its lamps.
    private static let birdInk = CGColor(srgbRed: 0.204, green: 0.290, blue: 0.259, alpha: 1)
    private static let sparkLight = CGColor(srgbRed: 1, green: 0.984, blue: 0.773, alpha: 1)
    private static let sparkGlow = CGColor(srgbRed: 1, green: 0.886, blue: 0.482, alpha: 1)

    // A bird flies far slower than it flaps, and a star takes its time to brighten.
    static let glidePeriod: CFTimeInterval = 25.6
    static let flapPeriod: CFTimeInterval = 2.2
    static let glintPeriod: CFTimeInterval = 6.4

    private let flock = CALayer()
    private let stars = CALayer()
    private let glints = CALayer()
    private var birds: [(body: CALayer, wing: CAShapeLayer)] = []
    private var isNight = false
    private(set) var moving = false
    private var laidOutSize = CGSize.zero

    // How bright a star or glint holds when it is not twinkling.
    private static let restingSpark: Float = 0.6

    override init(frame: NSRect) {
        super.init(frame: frame)
        for layer in [flock, stars, glints] { self.layer?.addSublayer(layer) }
        for _ in Self.birdSpots {
            let body = CALayer()
            let wing = CAShapeLayer()
            wing.fillColor = nil
            wing.strokeColor = Self.birdInk
            wing.lineCap = .round
            wing.lineJoin = .round
            wing.opacity = 0.65
            // The wings fold down onto the body, not in towards the middle.
            wing.anchorPoint = CGPoint(x: 0.5, y: 1)
            body.addSublayer(wing)
            flock.addSublayer(body)
            birds.append((body, wing))
        }
        for (group, count) in [(stars, Self.starSpots.count), (glints, Self.glintSpots.count)] {
            for _ in 0..<count {
                let spark = CALayer()
                spark.backgroundColor = Self.sparkLight
                spark.shadowColor = Self.sparkGlow
                spark.shadowOpacity = 1
                spark.shadowRadius = 3
                spark.shadowOffset = .zero
                spark.opacity = Self.restingSpark
                group.addSublayer(spark)
            }
        }
        LayerLoop.still { applyTime() }
    }

    var flockOpacity: Float { flock.opacity }
    var starOpacity: Float { stars.opacity }
    var loops: [String] {
        birds.flatMap { ($0.body.animationKeys() ?? []) + ($0.wing.animationKeys() ?? []) }
            + (stars.sublayers ?? []).flatMap { $0.animationKeys() ?? [] }
    }

    func update(isNight: Bool, moving: Bool) {
        let nightChanged = isNight != self.isNight
        let movingChanged = moving != self.moving
        self.isNight = isNight
        self.moving = moving
        if nightChanged {
            if moving {
                CATransaction.begin()
                CATransaction.setAnimationDuration(Motion.ringDuration)
                CATransaction.setAnimationTimingFunction(Motion.drawCurve)
                applyTime()
                CATransaction.commit()
            } else {
                LayerLoop.still { applyTime() }
            }
        }
        if movingChanged { restartLoops() }
    }

    // The birds go home at night and the stars come out, crossfading with the painting.
    private func applyTime() {
        flock.opacity = isNight ? 0 : 1
        stars.opacity = isNight ? 1 : 0
    }

    override func layoutLayers() {
        for layer in [flock, stars, glints] { layer.frame = bounds }
        let birdSize = CGSize(width: bounds.width * 0.012, height: bounds.height * 0.03)
        for (bird, spot) in zip(birds, Self.birdSpots) {
            bird.body.frame = CGRect(origin: place(spot), size: birdSize)
            bird.wing.bounds = CGRect(origin: .zero, size: birdSize)
            bird.wing.position = CGPoint(x: birdSize.width / 2, y: birdSize.height)
            bird.wing.path = Self.wingPath(in: birdSize)
            bird.wing.lineWidth = max(1, birdSize.width / 12)
        }
        let sparkSize: CGFloat = 3
        let sparks = (stars.sublayers ?? []) + (glints.sublayers ?? [])
        for (spark, spot) in zip(sparks, Self.starSpots + Self.glintSpots) {
            spark.frame = CGRect(origin: place(spot), size: CGSize(width: sparkSize, height: sparkSize))
            spark.cornerRadius = sparkSize / 2
        }
        // The birds drift a share of the painting's width, so a new size needs a new drift.
        if bounds.size != laidOutSize {
            laidOutSize = bounds.size
            restartLoops()
        }
    }

    private func place(_ spot: CGPoint) -> CGPoint {
        CGPoint(x: bounds.width * spot.x, y: bounds.height * spot.y)
    }

    // Two shallow curves meeting low in the middle: a bird seen from far off.
    static func wingPath(in size: CGSize) -> CGPath {
        let x = size.width / 24, y = size.height / 10
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 1 * x, y: 2 * y))
        path.addQuadCurve(to: CGPoint(x: 12 * x, y: 8 * y), control: CGPoint(x: 9 * x, y: 1 * y))
        path.addQuadCurve(to: CGPoint(x: 23 * x, y: 1 * y), control: CGPoint(x: 15 * x, y: 0))
        return path
    }

    override func restartLoops() {
        let sparks = (stars.sublayers ?? []) + (glints.sublayers ?? [])
        for bird in birds {
            bird.body.removeAnimation(forKey: "glide")
            bird.wing.removeAnimation(forKey: "flap")
        }
        for spark in sparks { spark.removeAnimation(forKey: "glint") }
        guard moving else {
            LayerLoop.still { for spark in sparks { spark.opacity = Self.restingSpark } }
            return
        }

        for (index, bird) in birds.enumerated() {
            // Each bird keeps its own beat, so the flock never flaps as one.
            let lag = Double(index) * 0.37
            let drift = CGSize(width: bounds.width * 0.07, height: -bounds.height * 0.033)
            let glide = LayerLoop.swing("transform.translation", from: NSValue(size: .zero),
                                        to: NSValue(size: drift), period: Self.glidePeriod)
            bird.body.add(Self.offset(LayerLoop.repeating(glide, period: Self.glidePeriod), by: lag),
                          forKey: "glide")

            let flap = CAKeyframeAnimation(keyPath: "transform.scale.y")
            flap.values = [1, 1, 0.22, 0.9, 0.9]
            flap.keyTimes = [0, 0.45, 0.65, 0.9, 1]
            flap.duration = Self.flapPeriod / 2
            flap.autoreverses = true
            flap.timingFunction = LayerLoop.swingCurve
            bird.wing.add(Self.offset(LayerLoop.repeating(flap, period: Self.flapPeriod), by: lag),
                          forKey: "flap")
        }

        for (index, spark) in sparks.enumerated() {
            let glint = CAKeyframeAnimation(keyPath: "opacity")
            glint.values = [0, 0, 0.9, 0.35]
            glint.keyTimes = [0, 0.35, 0.6, 1]
            glint.duration = Self.glintPeriod / 2
            glint.autoreverses = true
            glint.timingFunction = LayerLoop.swingCurve
            LayerLoop.still { spark.opacity = 0 }
            spark.add(Self.offset(LayerLoop.repeating(glint, period: Self.glintPeriod),
                                  by: Double(index) * 0.7),
                      forKey: "glint")
        }
    }

    private static func offset<A: CAAnimation>(_ animation: A, by lag: CFTimeInterval) -> A {
        animation.timeOffset += lag
        return animation
    }
}
