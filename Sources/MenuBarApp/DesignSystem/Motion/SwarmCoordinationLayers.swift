import AppKit
import QuartzCore
import SwiftUI

struct SwarmCoordinationCore: NSViewRepresentable {
    let moving: Bool
    var animates = true
    let pulse: Int
    let entrance: Int

    func makeNSView(context: Context) -> SwarmCoreLayerView { SwarmCoreLayerView() }
    func updateNSView(_ view: SwarmCoreLayerView, context: Context) {
        view.update(colour: Theme.accent.resolve(in: context.environment).cgColor,
                    moving: moving, pulse: pulse, entrance: entrance, animates: animates)
    }
}

// Projected wireframes are prepared when the core changes size. Core Animation blends
// the paths in the render server without laying out the surrounding text and controls.
final class SwarmCoreLayerView: LoopLayerView {
    private let sphere = CALayer()
    private let spin = CALayer()
    private let tracks = (0..<3).map { _ in CAShapeLayer() }
    private let lights = (0..<3).map { _ in CAShapeLayer() }
    private let ring = CAShapeLayer()
    private var wires: [CAShapeLayer] = []
    private var frames: [[CGPath]] = []
    private var laidOutSize = CGSize.zero
    private var moving = false
    private var pulse = 0
    private var entrance: Int?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer?.addSublayer(sphere)
        sphere.addSublayer(spin)
        for _ in 0..<18 {
            let wire = CAShapeLayer()
            wire.fillColor = nil
            wire.lineWidth = SwarmMetrics.mapWire
            spin.addSublayer(wire)
            wires.append(wire)
        }
        for index in tracks.indices {
            tracks[index].fillColor = nil
            tracks[index].lineWidth = SwarmMetrics.mapWire
            layer?.addSublayer(tracks[index])
            layer?.addSublayer(lights[index])
        }
        ring.fillColor = nil
        ring.lineWidth = SwarmMetrics.mapWire
        layer?.addSublayer(ring)
    }

    var animationCount: Int {
        wires.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
            + lights.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
            + tracks.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) }
            + (ring.animationKeys()?.count ?? 0)
    }

    func update(colour: CGColor, moving: Bool, pulse: Int, entrance: Int, animates: Bool? = nil) {
        let animates = animates ?? moving
        LayerLoop.still {
            wires.forEach { $0.strokeColor = colour.copy(alpha: SwarmMetrics.mapLineOpacity) }
            tracks.forEach { $0.strokeColor = colour.copy(alpha: SwarmMetrics.mapLineOpacity) }
            lights.forEach { $0.fillColor = colour }
            ring.strokeColor = colour.copy(alpha: SwarmMetrics.mapLineOpacity)
        }
        if self.moving != moving {
            self.moving = moving
            restartLoops()
        }
        if self.pulse != pulse {
            self.pulse = pulse
            if animates && pulse > 0 { energize() }
        }
        if self.entrance != entrance {
            self.entrance = entrance
            if animates {
                let draw = CABasicAnimation(keyPath: "strokeEnd")
                draw.fromValue = 0
                draw.toValue = 1
                draw.duration = Motion.swarmMapDrawDuration
                draw.timingFunction = Motion.drawCurve
                tracks.forEach { $0.add(draw, forKey: "entrance") }
            }
        }
        if !animates || pulse == 0 { ring.removeAllAnimations() }
        if !animates { tracks.forEach { $0.removeAllAnimations() } }
    }

    override func layoutLayers() {
        let centre = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) * 0.36
        sphere.position = centre
        if laidOutSize != bounds.size || frames.count != wires.count {
            laidOutSize = bounds.size
            frames = wires.indices.map { index in
                (0...48).map { frame in wireframe(index, radius: radius, angle: CGFloat(frame) / 48 * .pi * 2) }
            }
        }
        for index in wires.indices { wires[index].path = frames[index].first }
        for index in tracks.indices {
            let reach = radius * (1.15 + CGFloat(index) * 0.08)
            var transform = CGAffineTransform(translationX: centre.x, y: centre.y)
                .rotated(by: CGFloat(index) * .pi / 3)
            let oval = CGPath(ellipseIn: CGRect(x: -reach, y: -reach * 0.6, width: reach * 2, height: reach * 1.2), transform: &transform)
            tracks[index].path = oval
            let dot = SwarmMetrics.mapPoint
            lights[index].path = CGPath(ellipseIn: CGRect(x: -dot / 2, y: -dot / 2, width: dot, height: dot), transform: nil)
            lights[index].position = CGPoint(x: centre.x + cos(CGFloat(index) * .pi / 3) * reach,
                                              y: centre.y + sin(CGFloat(index) * .pi / 3) * reach)
        }
        ring.path = CGPath(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                             width: radius * 2, height: radius * 2), transform: nil)
        restartLoops()
    }

    override func restartLoops() {
        spin.removeAllAnimations()
        wires.forEach { $0.removeAllAnimations() }
        tracks.forEach { $0.removeAllAnimations() }
        lights.forEach { $0.removeAllAnimations() }
        ring.removeAllAnimations()
        guard moving else { return }
        for index in wires.indices where frames.indices.contains(index) {
            let turn = CAKeyframeAnimation(keyPath: "path")
            turn.values = frames[index]
            turn.duration = Motion.swarmMapTurnPeriod
            wires[index].add(LayerLoop.repeating(turn, period: turn.duration), forKey: "turn")
        }
        for index in lights.indices {
            let orbit = CAKeyframeAnimation(keyPath: "position")
            orbit.path = tracks[index].path
            orbit.calculationMode = .paced
            orbit.duration = Motion.swarmMapTurnPeriod * (1 + Double(index) / 3)
            let depth = CAKeyframeAnimation(keyPath: "opacity")
            depth.values = [SwarmMetrics.mapLineOpacity, 1, SwarmMetrics.mapLineOpacity]
            depth.duration = orbit.duration
            let journey = CAAnimationGroup()
            journey.animations = [orbit, depth]
            journey.duration = orbit.duration
            lights[index].add(LayerLoop.repeating(journey, period: journey.duration), forKey: "orbit")
        }
    }

    private func wireframe(_ index: Int, radius: CGFloat, angle: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for step in 0...72 {
            let t = CGFloat(step) / 72 * .pi * 2
            let x: CGFloat
            let y: CGFloat
            let z: CGFloat
            if index < 10 {
                let longitude = CGFloat(index) / 10 * .pi
                x = radius * cos(t) * sin(longitude)
                y = radius * sin(t)
                z = radius * cos(t) * cos(longitude)
            } else {
                let latitude = CGFloat(index - 10 + 1) / 9 * .pi - .pi / 2
                x = radius * cos(latitude) * cos(t)
                y = radius * sin(latitude)
                z = radius * cos(latitude) * sin(t)
            }
            let across = x * cos(angle) + z * sin(angle)
            let depth = -x * sin(angle) + z * cos(angle)
            let down = y * cos(0.32) - depth * sin(0.32)
            let point = CGPoint(x: across, y: down)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func energize() {
        let flash = CABasicAnimation(keyPath: "lineWidth")
        flash.fromValue = SwarmMetrics.mapPoint
        flash.toValue = SwarmMetrics.mapWire
        flash.duration = Motion.washDuration
        ring.add(flash, forKey: "receipt")
    }
}

struct SwarmCoordinationRoutes: NSViewRepresentable {
    let layout: SwarmMapLayout
    let members: [SwarmMapMember]
    let selected: String?
    let pulse: SwarmMapPulse?
    let moving: Bool
    let entrance: Int

    func makeNSView(context: Context) -> SwarmRouteLayerView { SwarmRouteLayerView() }
    func updateNSView(_ view: SwarmRouteLayerView, context: Context) {
        let routes = members.enumerated().map { index, member in
            SwarmRouteLayerView.Route(name: member.id, point: layout.member(index),
                colour: (member.head.standing == .needsYou ? Theme.attention : member.head.face.colour)
                    .resolve(in: context.environment).cgColor,
                waiting: member.head.standing != .working)
        }
        view.update(centre: layout.core, routes: routes, selected: selected, pulse: pulse, moving: moving, entrance: entrance)
    }
}

final class SwarmRouteLayerView: LoopLayerView {
    struct Route: Equatable {
        let name: String
        let point: CGPoint
        let colour: CGColor
        let waiting: Bool
    }
    private var paths: [String: CGPath] = [:]
    private var pulse: SwarmMapPulse?
    private var size = CGSize.zero
    private var routes: [Route] = []
    private var selected: String?
    private var moving = false
    private var entrance: Int?

    func update(centre: CGPoint, routes: [Route], selected: String?, pulse: SwarmMapPulse?, moving: Bool, entrance: Int) {
        guard size != bounds.size || routes != self.routes || selected != self.selected
            || pulse != self.pulse || moving != self.moving || entrance != self.entrance else { return }
        let draws = self.entrance != entrance
        let focuses = selected != self.selected
        self.routes = routes
        self.selected = selected
        self.moving = moving
        self.entrance = entrance
        let resized = size != bounds.size
        size = bounds.size
        LayerLoop.still {
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            paths.removeAll()
            for route in routes {
                let path = CGMutablePath()
                path.move(to: route.point)
                path.addCurve(to: centre,
                              control1: CGPoint(x: (route.point.x + centre.x) / 2, y: route.point.y),
                              control2: CGPoint(x: (route.point.x + centre.x) / 2, y: centre.y))
                paths[route.name] = path
                let line = CAShapeLayer()
                line.path = path
                line.fillColor = nil
                line.strokeColor = route.colour
                line.lineWidth = SwarmMetrics.mapWire
                line.opacity = Float(selected == nil || selected == route.name ? 0.5 : 0.14)
                if route.waiting { line.lineDashPattern = [3, 5] }
                layer?.addSublayer(line)
                if moving && (draws || focuses && selected == route.name) {
                    let draw = CABasicAnimation(keyPath: "strokeEnd")
                    draw.fromValue = 0
                    draw.toValue = 1
                    draw.duration = Motion.drawDuration
                    draw.timingFunction = Motion.drawCurve
                    line.add(draw, forKey: "draw")
                }
            }
        }
        defer { self.pulse = pulse }
        guard moving, !resized, let pulse, pulse != self.pulse else { return }
        for name in [pulse.from] + pulse.to {
            guard let path = paths[name], let route = routes.first(where: { $0.name == name }) else { continue }
            let dot = CAShapeLayer()
            let reach = SwarmMetrics.mapPoint
            dot.path = CGPath(ellipseIn: CGRect(x: -reach, y: -reach, width: reach * 2, height: reach * 2), transform: nil)
            dot.fillColor = route.colour
            dot.opacity = 0
            layer?.addSublayer(dot)
            let travel = CAKeyframeAnimation(keyPath: "position")
            travel.path = path
            if name != pulse.from { travel.speed = -1; travel.timeOffset = Motion.wireRunDuration }
            travel.duration = Motion.wireRunDuration
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 1; show.toValue = 1
            show.duration = Motion.wireRunDuration
            let group = CAAnimationGroup()
            group.animations = [travel, show]
            group.duration = Motion.wireRunDuration
            group.beginTime = CACurrentMediaTime() + (name == pulse.from ? 0 : Motion.wireRunDuration)
            group.timingFunction = Motion.drawCurve
            dot.add(group, forKey: "handoff")
            let receipt = CAShapeLayer()
            receipt.path = dot.path
            receipt.fillColor = nil
            receipt.strokeColor = route.colour
            receipt.lineWidth = SwarmMetrics.mapWire
            receipt.opacity = 0
            receipt.position = name == pulse.from ? centre : route.point
            layer?.addSublayer(receipt)
            let spread = CABasicAnimation(keyPath: "transform.scale")
            spread.fromValue = 1
            spread.toValue = SwarmMetrics.mapPoint
            spread.duration = Motion.ringDuration
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0
            fade.duration = Motion.ringDuration
            let landing = CAAnimationGroup()
            landing.animations = [spread, fade]
            landing.duration = Motion.ringDuration
            landing.beginTime = group.beginTime + group.duration
            landing.timingFunction = Motion.drawCurve
            receipt.add(landing, forKey: "receipt")
        }
    }
}
