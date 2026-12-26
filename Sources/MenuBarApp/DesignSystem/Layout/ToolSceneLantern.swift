import AppKit
import QuartzCore
import SwiftUI

// The oil lantern on the post beside the notice board, kept alight: a soft glow that
// flickers the way a flame does. It rides on the painting the way `StationSky` rides on
// the station's. Under Reduce Motion the glow holds still.
struct ToolSceneLantern: View {
    // Where the lantern hangs, as a share of the whole painting, and how far its glow
    // reaches as a share of the painting's width.
    static let spot = CGPoint(x: 0.397, y: 0.255)
    static let reach: CGFloat = 0.08

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LanternLayer(moving: !reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct LanternLayer: NSViewRepresentable {
    let moving: Bool

    func makeNSView(context: Context) -> ToolSceneLanternView { ToolSceneLanternView() }

    func updateNSView(_ view: ToolSceneLanternView, context: Context) {
        view.update(moving: moving)
    }
}

final class ToolSceneLanternView: LoopLayerView {
    // One flicker, start to end. Long enough that it never reads as a blink.
    static let period: CFTimeInterval = 3.6
    // How bright the glow holds when it is not flickering.
    static let resting: Float = 0.7

    // The colours are taken from the painting rather than the theme, since they belong
    // to it: the warm white of the flame, and the amber it throws on the post.
    private static let flame = CGColor(srgbRed: 1, green: 0.89, blue: 0.63, alpha: 1)
    private static let halo = CGColor(srgbRed: 1, green: 0.72, blue: 0.30, alpha: 0.6)
    private static let edge = CGColor(srgbRed: 1, green: 0.62, blue: 0.18, alpha: 0.2)
    private static let none = CGColor(srgbRed: 1, green: 0.62, blue: 0.18, alpha: 0)

    private let glow = CAGradientLayer()
    private(set) var moving = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        glow.type = .radial
        glow.colors = [Self.flame, Self.halo, Self.edge, Self.none]
        glow.locations = [0, 0.3, 0.55, 0.72]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.opacity = Self.resting
        // Light adds to what is under it, so the glow brightens the painting instead of
        // laying a haze over it.
        glow.compositingFilter = "screenBlendMode"
        layer?.addSublayer(glow)
    }

    var loops: [String] { glow.animationKeys() ?? [] }

    func update(moving: Bool) {
        guard moving != self.moving else { return }
        self.moving = moving
        restartLoops()
    }

    override func layoutLayers() {
        glow.frame = bounds
    }

    override func restartLoops() {
        glow.removeAnimation(forKey: "flicker")
        glow.removeAnimation(forKey: "swell")
        guard moving else { return }
        let times: [NSNumber] = [0, 0.18, 0.31, 0.47, 0.63, 0.82, 1]

        let flicker = CAKeyframeAnimation(keyPath: "opacity")
        flicker.values = [0.5, 0.95, 0.62, 1, 0.7, 0.9, 0.5]
        flicker.keyTimes = times
        flicker.duration = Self.period
        flicker.timingFunction = LayerLoop.swingCurve
        glow.add(LayerLoop.repeating(flicker, period: Self.period), forKey: "flicker")

        let swell = CAKeyframeAnimation(keyPath: "transform.scale")
        swell.values = [0.92, 1.06, 0.97, 1.1, 1, 1.04, 0.92]
        swell.keyTimes = times
        swell.duration = Self.period
        swell.timingFunction = LayerLoop.swingCurve
        glow.add(LayerLoop.repeating(swell, period: Self.period), forKey: "swell")
    }
}
