import AppKit
import QuartzCore
import SwiftUI
import StationCore

// A bar standing in for words or a control that are still being read, so the screen
// holds its layout before the answer is there. It fills the width it is given unless it
// is handed one. Bars breathe, each a step behind the one above, so a block of them
// reads top to bottom. Under Reduce Motion they hold still.
struct GhostBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = LoadingMetrics.line
    // The quieter fill, for the second line of a pair.
    var soft = false
    // How many bars sit above this one in its block.
    var step = 0
    var cornerRadius: CGFloat = Radius.tag

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GhostBarLayer(colour: soft ? Theme.field : Theme.border, cornerRadius: cornerRadius,
                      moving: !reduceMotion, step: step)
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct GhostBarLayer: NSViewRepresentable {
    let colour: Color
    let cornerRadius: CGFloat
    let moving: Bool
    let step: Int

    func makeNSView(context: Context) -> GhostBarView { GhostBarView() }

    func updateNSView(_ view: GhostBarView, context: Context) {
        view.update(colour: colour.resolve(in: context.environment).cgColor, cornerRadius: cornerRadius,
                    moving: moving, step: step)
    }
}

final class GhostBarView: LoopLayerView {
    static let faintOpacity: Float = 0.45

    private let bar = CALayer()
    private(set) var moving = false
    private var step = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(bar)
    }

    var loops: [String] { bar.animationKeys() ?? [] }
    var breathOffset: CFTimeInterval? { bar.animation(forKey: "breath")?.timeOffset }

    func update(colour: CGColor, cornerRadius: CGFloat, moving: Bool, step: Int) {
        LayerLoop.still {
            bar.backgroundColor = colour
            bar.cornerRadius = cornerRadius
        }
        guard moving != self.moving || step != self.step else { return }
        self.moving = moving
        self.step = step
        restartLoops()
    }

    override func layoutLayers() {
        bar.frame = bounds
    }

    override func restartLoops() {
        bar.removeAnimation(forKey: "breath")
        guard moving else { return }
        let breath = CAAnimationGroup()
        breath.animations = [LayerLoop.swing("opacity", from: 1, to: Self.faintOpacity, period: Breath.period)]
        breath.duration = Breath.period
        let loop = LayerLoop.repeating(breath, period: Breath.period)
        // Each bar reads the shared clock a step earlier than the one above it.
        let behind = (Double(step) * Motion.ghostStep).truncatingRemainder(dividingBy: Breath.period)
        loop.timeOffset = (loop.timeOffset - behind + Breath.period).truncatingRemainder(dividingBy: Breath.period)
        bar.add(loop, forKey: "breath")
    }
}
