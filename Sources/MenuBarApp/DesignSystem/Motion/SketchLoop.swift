import AppKit
import SwiftUI

// A blank sheet trying out layouts while a design is being built: a few grey blocks that
// slide from one rough page to the next and back round. Under Reduce Motion it holds the
// first layout, which still reads as a page waiting to be drawn. The blocks take the
// text colour faintly, so they read on a blank card in light and dark mode alike.
struct SketchLoop: View {
    var active = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SketchLoopLayer(moving: active && !reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct SketchLoopLayer: NSViewRepresentable {
    let moving: Bool

    func makeNSView(context: Context) -> SketchLoopView { SketchLoopView() }

    func updateNSView(_ view: SketchLoopView, context: Context) {
        view.update(ink: Color.primary.resolve(in: context.environment).cgColor, moving: moving)
    }
}

final class SketchLoopView: LoopLayerView {
    // How long each layout holds before the blocks move on to the next.
    static let beat: TimeInterval = 1.6

    // Each block's place in each layout, as shares of the sheet: a header over three
    // cards, a sidebar beside a stack, and a centred hero over two panels.
    private static let layouts: [[CGRect]] = [
        [CGRect(x: 0.06, y: 0.06, width: 0.88, height: 0.07), CGRect(x: 0.06, y: 0.2, width: 0.4, height: 0.08),
         CGRect(x: 0.06, y: 0.31, width: 0.3, height: 0.03), CGRect(x: 0.06, y: 0.42, width: 0.28, height: 0.4),
         CGRect(x: 0.36, y: 0.42, width: 0.28, height: 0.4), CGRect(x: 0.66, y: 0.42, width: 0.28, height: 0.4)],
        [CGRect(x: 0.06, y: 0.06, width: 0.2, height: 0.88), CGRect(x: 0.32, y: 0.08, width: 0.4, height: 0.08),
         CGRect(x: 0.32, y: 0.19, width: 0.25, height: 0.03), CGRect(x: 0.32, y: 0.3, width: 0.62, height: 0.24),
         CGRect(x: 0.32, y: 0.58, width: 0.3, height: 0.3), CGRect(x: 0.64, y: 0.58, width: 0.3, height: 0.3)],
        [CGRect(x: 0.06, y: 0.06, width: 0.88, height: 0.07), CGRect(x: 0.25, y: 0.24, width: 0.5, height: 0.1),
         CGRect(x: 0.32, y: 0.37, width: 0.36, height: 0.03), CGRect(x: 0.38, y: 0.46, width: 0.24, height: 0.07),
         CGRect(x: 0.06, y: 0.62, width: 0.43, height: 0.3), CGRect(x: 0.51, y: 0.62, width: 0.43, height: 0.3)]
    ]
    // The title block reads a shade darker than the rest.
    private static let strengths: [Float] = [0.07, 0.16, 0.1, 0.07, 0.07, 0.07]

    private let blocks: [CALayer] = SketchLoopView.layouts[0].map { _ in CALayer() }
    private var moving = false
    private var laidOut = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        blocks.forEach { layer?.addSublayer($0) }
    }

    func update(ink: CGColor, moving: Bool) {
        LayerLoop.still {
            for (index, block) in blocks.enumerated() {
                block.backgroundColor = ink
                block.opacity = Self.strengths[index]
            }
        }
        guard moving != self.moving else { return }
        self.moving = moving
        restartLoops()
    }

    private func place(_ share: CGRect) -> CGRect {
        CGRect(x: share.minX * bounds.width, y: share.minY * bounds.height,
               width: share.width * bounds.width, height: share.height * bounds.height)
    }

    override func layoutLayers() {
        for (index, block) in blocks.enumerated() {
            let frame = place(Self.layouts[0][index])
            block.bounds = CGRect(origin: .zero, size: frame.size)
            block.position = CGPoint(x: frame.midX, y: frame.midY)
            block.cornerRadius = Radius.tag
        }
        // The loop's positions are in points, so a new size needs a new loop.
        if laidOut != bounds.size {
            laidOut = bounds.size
            restartLoops()
        }
    }

    override func restartLoops() {
        let period = Self.beat * Double(Self.layouts.count)
        for (index, block) in blocks.enumerated() {
            block.removeAnimation(forKey: "sketch")
            guard moving, bounds.width > 0 else { continue }
            // Each layout holds for most of its beat, then the blocks move together to the next.
            let frames = (Self.layouts + [Self.layouts[0]]).map { place($0[index]) }
            var times: [NSNumber] = []
            var positions: [NSValue] = []
            var sizes: [NSValue] = []
            for (step, frame) in frames.enumerated() {
                let start = Double(step) / Double(Self.layouts.count)
                for time in step == 0 ? [start] : [start - 0.08, start] {
                    let source = time == start ? frame : frames[step - 1]
                    times.append(NSNumber(value: max(0, time)))
                    positions.append(NSValue(point: CGPoint(x: source.midX, y: source.midY)))
                    sizes.append(NSValue(rect: CGRect(origin: .zero, size: source.size)))
                }
            }
            let position = CAKeyframeAnimation(keyPath: "position")
            position.values = positions
            position.keyTimes = times
            let size = CAKeyframeAnimation(keyPath: "bounds")
            size.values = sizes
            size.keyTimes = times
            let group = CAAnimationGroup()
            group.animations = [position, size]
            group.duration = period
            block.add(LayerLoop.repeating(group, period: period), forKey: "sketch")
        }
    }
}
