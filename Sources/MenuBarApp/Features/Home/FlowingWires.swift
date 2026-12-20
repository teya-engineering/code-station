import SwiftUI
import StationCore

struct FlowingWires: NSViewRepresentable {
    let paths: [CGFloat: CGPath]
    let colour: Color
    var dash = FlowingWiresView.wireDash
    var period = FlowingWiresView.wirePeriod

    func makeNSView(context: Context) -> FlowingWiresView {
        FlowingWiresView(dash: dash, period: period)
    }

    func updateNSView(_ view: FlowingWiresView, context: Context) {
        view.update(paths: paths, colour: colour.resolve(in: context.environment).cgColor)
    }
}

final class FlowingWiresView: LoopLayerView {
    static let wireDash: [CGFloat] = [2, 10]
    static let wirePeriod: TimeInterval = 1.3

    private let dash: [CGFloat]
    private let period: TimeInterval
    // One layer for each line width, since a layer strokes every line it holds the same.
    private var lines: [CGFloat: CAShapeLayer] = [:]

    init(dash: [CGFloat], period: TimeInterval) {
        self.dash = dash
        self.period = period
        super.init(frame: .zero)
    }

    func update(paths: [CGFloat: CGPath], colour: CGColor) {
        LayerLoop.still {
            for (width, line) in lines where paths[width] == nil {
                line.removeFromSuperlayer()
                lines[width] = nil
            }
            for (width, path) in paths {
                let line = lines[width] ?? addLine(width: width)
                line.path = path
                line.strokeColor = colour
            }
        }
    }

    override func layoutLayers() {
        lines.values.forEach { $0.frame = bounds }
    }

    override func restartLoops() {
        lines.values.forEach(flow)
    }

    private func addLine(width: CGFloat) -> CAShapeLayer {
        let line = CAShapeLayer()
        line.fillColor = nil
        line.lineWidth = width
        line.lineCap = .round
        line.lineDashPattern = dash.map { NSNumber(value: Double($0)) }
        line.frame = bounds
        line.contentsScale = window?.backingScaleFactor ?? 2
        layer?.addSublayer(line)
        lines[width] = line
        flow(line)
        return line
    }

    // The dashes travel one whole pattern each period, along the way the path was drawn.
    private func flow(_ line: CAShapeLayer) {
        let flow = CABasicAnimation(keyPath: "lineDashPhase")
        flow.fromValue = 0
        flow.toValue = -dash.reduce(0, +)
        flow.duration = period
        line.add(LayerLoop.repeating(flow, period: period), forKey: "flow")
    }
}

// One dot for each route, running its whole length again and again. It fades in as it
// leaves and out as it arrives, so the loop has no visible seam. Each dot sets off a
// little after the one before, so dots on routes that share a stretch do not travel as one.
struct TravellingDots: NSViewRepresentable {
    let routes: [CGPath]
    let colour: Color
    // The ring round each dot, cut from the surface under it so the dot reads over its line.
    let rim: Color

    func makeNSView(context: Context) -> TravellingDotsView { TravellingDotsView() }

    func updateNSView(_ view: TravellingDotsView, context: Context) {
        view.update(routes: routes, colour: colour.resolve(in: context.environment).cgColor,
                    rim: rim.resolve(in: context.environment).cgColor)
    }
}

final class TravellingDotsView: LoopLayerView {
    static let period: TimeInterval = 2.4
    static let stagger: TimeInterval = 0.4
    static let radius: CGFloat = 3.5
    static let rimWidth: CGFloat = 1.4

    private var dots: [CAShapeLayer] = []
    private var routes: [CGPath] = []

    var loops: [String] { dots.flatMap { $0.animationKeys() ?? [] } }

    func update(routes: [CGPath], colour: CGColor, rim: CGColor) {
        LayerLoop.still {
            while dots.count > routes.count { dots.removeLast().removeFromSuperlayer() }
            while dots.count < routes.count { dots.append(addDot()) }
            for dot in dots {
                dot.fillColor = colour
                dot.strokeColor = rim
            }
        }
        guard routes != self.routes else { return }
        self.routes = routes
        restartLoops()
    }

    override func restartLoops() {
        for (index, dot) in dots.enumerated() {
            dot.removeAnimation(forKey: "travel")
            guard index < routes.count else { continue }
            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = routes[index]
            move.calculationMode = .paced
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.12, 0.88, 1]
            let travel = CAAnimationGroup()
            travel.animations = [move, fade]
            travel.duration = Self.period
            let loop = LayerLoop.repeating(travel, period: Self.period)
            loop.timeOffset += Double(index) * Self.stagger
            dot.add(loop, forKey: "travel")
        }
    }

    private func addDot() -> CAShapeLayer {
        let dot = CAShapeLayer()
        let side = 2 * Self.radius
        dot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        dot.path = CGPath(ellipseIn: dot.bounds, transform: nil)
        dot.lineWidth = Self.rimWidth
        // Hidden at rest, so a dot with no loop never sits stranded at a corner.
        dot.opacity = 0
        dot.contentsScale = window?.backingScaleFactor ?? 2
        layer?.addSublayer(dot)
        return dot
    }
}
