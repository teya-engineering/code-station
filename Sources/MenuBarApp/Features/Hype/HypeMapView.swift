import AppKit
import QuartzCore
import SwiftUI

// Where the map's parts stand in the stage, so the drawing, the pointer and the flights
// that land on it all agree. The disc is a circle seen at a slant: a point on it keeps
// its place across and loses most of its place up and down.
struct HypeMapGeometry: Equatable {
    var centre = CGPoint.zero
    var scale: CGFloat = 1

    var core: CGPoint { CGPoint(x: centre.x, y: centre.y - StageMetrics.coreLift * scale) }
    var coreRadius: CGFloat { StageMetrics.coreRadius * scale }
    // The lowest point the disc and its labels reach.
    var foot: CGFloat { centre.y + StageMetrics.labelRadius * StageMetrics.tilt * scale }

    func point(radius: CGFloat, angle: Double) -> CGPoint {
        let turn = angle * .pi / 180
        return CGPoint(x: centre.x + radius * scale * cos(turn),
                       y: centre.y + radius * scale * sin(turn) * StageMetrics.tilt)
    }

    func point(_ node: HypeMapLayout.Node) -> CGPoint {
        point(radius: StageMetrics.rings[node.ring], angle: node.angle)
    }
}

// Everything the map draws at one moment. A value, so the map is only touched when
// something on it really changed.
struct HypeMapScene: Equatable {
    // What the core is doing, which sets its colour and its pace and which of the map's
    // loops run.
    enum Work: Equatable {
        case dormant, thinking, reading, searching, changing, command, other
        case waiting, done, stopped, failed
    }

    struct File: Equatable, Identifiable {
        var path: String
        var node: HypeMapLayout.Node
        var reads = 0
        var edits = 0
        var added = 0
        var removed = 0
        // The file the call in hand is working on.
        var isActive = false
        // Pointed at, here or from its row in the calls or its block on the tape.
        var isLit = false
        var showsName = true
        // How long after it is first drawn the file lands, so a mark flying in from the
        // transcript arrives before its node does.
        var delay: TimeInterval = 0

        var id: String { path }
        var name: String { (path as NSString).lastPathComponent }
    }

    var geometry = HypeMapGeometry()
    var work = Work.dormant
    // A replay holds still: the moment shown is over.
    var isLive = true
    var files: [File] = []
    var sectors: [HypeMapLayout.Sector] = []
    var litSector: Int?
    // The file the beam from the core ends on, and whether the core is working on it or
    // the pointer is only showing where it is.
    var beam: String?
    var beamIsWork = false
    // Each new value plays its moment once: a call failing, the turn finishing, the
    // stage being lit.
    var failures = 0
    var finishes = 0
    var ignitions = 0

    var colour: Color {
        switch work {
        case .dormant, .thinking: Theme.CallKind.thinking.colour
        case .reading: Theme.CallKind.read.colour
        case .searching: Theme.CallKind.search.colour
        case .changing: Theme.CallKind.change.colour
        case .command: Theme.CallKind.command.colour
        case .other: Theme.CallKind.other.colour
        case .waiting, .stopped: Theme.CallKind.waiting.colour
        case .done: Theme.CallKind.done
        case .failed: Theme.CallKind.failed
        }
    }

    // How hard the core is working, from stopped to flat out.
    var energy: Double {
        guard isLive else { return 0.15 }
        return switch work {
        case .dormant: 0.1
        case .thinking, .other: 0.3
        case .reading: 0.5
        case .searching: 0.65
        case .changing: 0.8
        case .command: 1
        case .waiting: 0.04
        // An ended turn still drifts, so the map reads as resting rather than frozen.
        // A failure holds still to stand apart from a turn that ended well.
        case .done, .stopped: 0.15
        case .failed: 0
        }
    }
}

// The map of a turn: the repository as a disc, the files the agent touched standing on
// it, and the agent as a core hanging over it. Core Animation draws it and plays every
// loop, so a turn that runs for minutes costs the window nothing between changes. Under
// Reduce Motion nothing moves on its own.
struct HypeMap: View {
    let scene: HypeMapScene

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HypeMapLayer(scene: scene, moving: !reduceMotion)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct HypeMapLayer: NSViewRepresentable {
    let scene: HypeMapScene
    let moving: Bool

    func makeNSView(context: Context) -> HypeMapView { HypeMapView() }

    func updateNSView(_ view: HypeMapView, context: Context) {
        let environment = context.environment
        func resolved(_ colour: Color) -> CGColor { colour.resolve(in: environment).cgColor }
        view.palette = .init(ink: resolved(Theme.Stage.ink),
                             read: resolved(Theme.CallKind.read.colour),
                             search: resolved(Theme.CallKind.search.colour),
                             change: resolved(Theme.CallKind.change.colour),
                             failed: resolved(Theme.CallKind.failed),
                             waiting: resolved(Theme.CallKind.waiting.colour))
        view.update(scene, hue: resolved(scene.colour), moving: moving)
    }
}

final class HypeMapView: LoopLayerView {
    struct Palette {
        var ink = CGColor.white
        var read = CGColor.white
        var search = CGColor.white
        var change = CGColor.white
        var failed = CGColor.white
        var waiting = CGColor.white
    }

    // How strongly each part is drawn. Every part is the stage's ink or a call's colour, so
    // strength is alpha, and the same strengths read on the light stage and the dark one.
    private enum Strength {
        static let ring: CGFloat = 0.11
        static let bead: CGFloat = 0.13
        static let dial: CGFloat = 0.34
        static let spoke: CGFloat = 0.07
        static let sector: CGFloat = 0.26
        static let label: CGFloat = 0.36
        static let name: CGFloat = 0.62
        static let glow: CGFloat = 0.16
    }

    var palette = Palette()
    private(set) var scene = HypeMapScene()
    private var hue = CGColor.white
    private var moving = false
    private var built = false

    private let glow = CAGradientLayer()
    private let disc = CALayer()
    private let discFill = CAGradientLayer()
    private var rings: [CAShapeLayer] = []
    private var beads: [CAShapeLayer] = []
    private let dial = CAShapeLayer()
    private let hub = CAShapeLayer()
    private var sectorArcs: [CAShapeLayer] = []
    private var sectorLabels: [CATextLayer] = []
    private var commandRings: [CAShapeLayer] = []
    private let sweep = CALayer()
    private let stem = CAGradientLayer()
    private let beamWash = CAShapeLayer()
    private let beamLine = CAShapeLayer()
    private let beamDots = CAShapeLayer()
    private let core = CALayer()
    private let halo = CAGradientLayer()
    private let nucleus = CAGradientLayer()
    private let sphere = CATransformLayer()
    private let spin = CATransformLayer()
    private var parallels: [CAShapeLayer] = []
    private var orbits: [(path: CAShapeLayer, dot: CAShapeLayer)] = []
    private var waitRings: [CAShapeLayer] = []
    private let doneRing = CAShapeLayer()
    private var nodes: [String: NodeLayers] = [:]

    private final class NodeLayers {
        let dot = CAShapeLayer()
        let ring = CAShapeLayer()
        let addBar = CAGradientLayer()
        let removeBar = CAGradientLayer()
        let count = CATextLayer()
        let name = CATextLayer()
        // These two lie on the disc, so they are drawn at its slant.
        let beat = CAShapeLayer()
        let lit = CAShapeLayer()
        var upright: [CALayer] { [addBar, removeBar, ring, dot, count, name] }
        var flat: [CALayer] { [beat, lit] }
    }

    // The loops now playing, by the layer they play on. Read by the tests.
    var loops: [String] {
        ([dial, sweep, spin, nucleus, beamDots] + beads + commandRings + waitRings + orbits.map(\.dot)
            + nodes.values.map(\.beat))
            .flatMap { $0.animationKeys() ?? [] }
    }

    var drawnFiles: Set<String> { Set(nodes.keys) }
    var visibleFileLabelFrames: [CGRect] {
        nodes.values.filter { $0.name.opacity > 0 }.map { $0.name.frame }
    }

    // MARK: - Updating

    func update(_ new: HypeMapScene, hue: CGColor, moving: Bool) {
        let old = scene
        let wasMoving = self.moving
        scene = new
        self.hue = hue
        self.moving = moving
        if !built {
            LayerLoop.still { build() }
            built = true
        }
        let geometryChanged = old.geometry != new.geometry
        // Positions follow the map when it makes room for the answer. Everything else
        // about a layout is set at once.
        transact(animated: moving && geometryChanged && old.geometry != HypeMapGeometry(),
                 duration: Motion.stageShiftDuration) {
            layoutLayers()
            placeSectors()
        }
        transact(animated: moving, duration: Motion.revealDuration) {
            paint(hue)
            syncFiles(from: old)
            drawBeam()
        }
        if old.work != new.work || old.isLive != new.isLive || wasMoving != moving { restartLoops() }
        if new.ignitions != old.ignitions, moving { ignite() }
        if new.finishes != old.finishes, moving { finish() }
        if new.failures != old.failures, moving { flash() }
    }

    private func transact(animated: Bool, duration: CFTimeInterval, _ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(Motion.drawCurve)
        change()
        CATransaction.commit()
    }

    // MARK: - Building

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }

    private func build() {
        guard let root = layer else { return }
        let reach = StageMetrics.labelRadius + StageMetrics.nodeReach
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.45, 1]
        root.addSublayer(glow)

        disc.bounds = CGRect(x: -reach, y: -reach, width: reach * 2, height: reach * 2)
        root.addSublayer(disc)

        let radius = StageMetrics.discRadius
        discFill.type = .radial
        discFill.frame = CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)
        discFill.startPoint = CGPoint(x: 0.5, y: 0.5)
        discFill.endPoint = CGPoint(x: 1, y: 1)
        discFill.locations = [0, 0.5, 1]
        discFill.cornerRadius = radius
        discFill.masksToBounds = true
        disc.addSublayer(discFill)

        for (index, ring) in StageMetrics.rings.enumerated() {
            let line = stroke(circle(ring), in: disc)
            rings.append(line)
            // The rest of the repository, not visited: faint beads drifting round each ring.
            let bead = stroke(circle(ring), in: disc, width: 2)
            bead.lineCap = .round
            bead.lineDashPattern = [0.01, NSNumber(value: Double(ring) * 2 * .pi / Double(18 + index * 4))]
            beads.append(bead)
        }

        let ticks = CGMutablePath()
        for index in 0..<120 {
            let turn = CGFloat(index) * 3 * .pi / 180
            let inner = index % 5 == 0 ? StageMetrics.dialLong : StageMetrics.dialInner
            ticks.move(to: CGPoint(x: inner * cos(turn), y: inner * sin(turn)))
            ticks.addLine(to: CGPoint(x: StageMetrics.dialOuter * cos(turn), y: StageMetrics.dialOuter * sin(turn)))
        }
        dial.path = ticks
        dial.fillColor = nil
        dial.lineWidth = 1
        disc.addSublayer(dial)

        for _ in 0..<3 {
            let ring = stroke(circle(radius), in: disc, width: 1.5)
            ring.opacity = 0
            commandRings.append(ring)
        }

        // A search's sweep: a line going round with a wedge of light trailing it.
        sweep.opacity = 0
        for span in [43.0, 28, 14] {
            let wedge = CAShapeLayer()
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addArc(center: .zero, radius: radius, startAngle: -span * .pi / 180, endAngle: 0, clockwise: false)
            path.closeSubpath()
            wedge.path = path
            wedge.opacity = 0.07
            sweep.addSublayer(wedge)
        }
        let edge = CAShapeLayer()
        let line = CGMutablePath()
        line.move(to: .zero)
        line.addLine(to: CGPoint(x: radius, y: 0))
        edge.path = line
        edge.lineWidth = 1
        edge.opacity = 0.9
        sweep.addSublayer(edge)
        disc.addSublayer(sweep)

        hub.path = circle(16)
        disc.addSublayer(hub)

        stem.startPoint = CGPoint(x: 0.5, y: 0)
        stem.endPoint = CGPoint(x: 0.5, y: 1)
        root.addSublayer(stem)

        for (layer, width) in [(beamWash, 7.0), (beamLine, 1.2), (beamDots, 3.6)] {
            layer.fillColor = nil
            layer.lineWidth = width
            layer.lineCap = .round
            layer.opacity = 0
            root.addSublayer(layer)
        }
        beamDots.lineDashPattern = [0.01, 26]

        root.addSublayer(core)
        halo.type = .radial
        halo.startPoint = CGPoint(x: 0.5, y: 0.5)
        halo.endPoint = CGPoint(x: 1, y: 1)
        halo.locations = [0, 0.4, 1]
        core.addSublayer(halo)
        nucleus.type = .radial
        nucleus.startPoint = CGPoint(x: 0.5, y: 0.5)
        nucleus.endPoint = CGPoint(x: 1, y: 1)
        nucleus.locations = [0, 0.35, 1]
        core.addSublayer(nucleus)

        // The core is a ball of points: rings of dots at each height, turning together.
        core.addSublayer(sphere)
        sphere.addSublayer(spin)
        for step in -5...5 {
            let parallel = CAShapeLayer()
            parallel.fillColor = nil
            parallel.lineCap = .round
            parallel.lineWidth = 2.2
            spin.addSublayer(parallel)
            parallels.append(parallel)
            parallel.setValue(Double(step) * 15, forKey: "height")
        }
        for (lean, turns) in [(0.5, 1.0), (-0.9, -0.7)] {
            let path = CAShapeLayer()
            path.fillColor = nil
            path.lineWidth = 1
            path.opacity = 0.3
            path.setValue(lean, forKey: "lean")
            path.setValue(turns, forKey: "turns")
            core.addSublayer(path)
            let dot = CAShapeLayer()
            dot.path = circle(2)
            core.addSublayer(dot)
            orbits.append((path, dot))
        }
        for _ in 0..<2 {
            let ring = CAShapeLayer()
            ring.fillColor = nil
            ring.lineWidth = 1.5
            ring.opacity = 0
            core.addSublayer(ring)
            waitRings.append(ring)
        }
        doneRing.fillColor = nil
        doneRing.lineWidth = 2
        doneRing.opacity = 0
        core.addSublayer(doneRing)
    }

    private func circle(_ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    private func stroke(_ path: CGPath, in parent: CALayer, width: CGFloat = 1) -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.path = path
        shape.fillColor = nil
        shape.lineWidth = width
        parent.addSublayer(shape)
        return shape
    }

    // MARK: - Layout

    override func layoutLayers() {
        guard built else { return }
        let geometry = scene.geometry
        let scale = geometry.scale
        let radius = geometry.coreRadius
        let reach = 430 * scale
        glow.frame = CGRect(x: geometry.core.x - reach, y: geometry.core.y - reach, width: reach * 2, height: reach * 2)
        disc.position = geometry.centre
        disc.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale * StageMetrics.tilt))
        stem.frame = CGRect(x: geometry.centre.x - 0.5, y: geometry.core.y + radius,
                            width: 1, height: max(0, geometry.centre.y - geometry.core.y - radius))

        core.position = geometry.core
        halo.frame = CGRect(x: -radius * 2.6, y: -radius * 2.6, width: radius * 5.2, height: radius * 5.2)
        nucleus.frame = CGRect(x: -radius * 0.62, y: -radius * 0.62, width: radius * 1.24, height: radius * 1.24)
        sphere.transform = CATransform3DRotate(CATransform3DMakeRotation(0.42, 1, 0, 0), 0.18, 0, 0, 1)
        for parallel in parallels {
            let height = (parallel.value(forKey: "height") as? Double ?? 0) * .pi / 180
            let around = radius * cos(height)
            parallel.path = circle(around)
            // Dots keep the same distance apart at every height, so the ball is evenly lit.
            parallel.lineDashPattern = [0.01, NSNumber(value: Double(max(around, 1)) * 2 * .pi
                                                       / Double(max(4, Int(around * 2 * .pi / (7 * scale)))))]
            parallel.transform = CATransform3DRotate(
                CATransform3DMakeTranslation(0, radius * sin(height), 0), .pi / 2, 1, 0, 0)
        }
        for (index, orbit) in orbits.enumerated() {
            let lean = orbit.path.value(forKey: "lean") as? Double ?? 0
            let wide = radius * (index == 0 ? 1.42 : 1.7)
            let tall = wide * (index == 0 ? 0.34 : 0.5)
            var turn = CGAffineTransform(rotationAngle: lean)
            orbit.path.path = CGPath(ellipseIn: CGRect(x: -wide, y: -tall, width: wide * 2, height: tall * 2),
                                     transform: &turn)
            orbit.dot.position = CGPoint(x: wide, y: 0).applying(turn)
        }
        for ring in waitRings { ring.path = circle(radius * 2.5) }
        doneRing.path = circle(radius)
        for file in scene.files { place(file) }
        drawBeam()
    }

    private func placeSectors() {
        guard built, let root = layer else { return }
        let sectors = scene.sectors
        while sectorArcs.count < sectors.count {
            sectorArcs.append(stroke(CGMutablePath(), in: disc, width: 1.5))
            let label = CATextLayer()
            label.contentsScale = backing
            label.alignmentMode = .center
            root.insertSublayer(label, above: disc)
            sectorLabels.append(label)
        }
        for index in sectorArcs.indices {
            let shown = index < sectors.count
            sectorArcs[index].isHidden = !shown
            sectorLabels[index].isHidden = !shown
            guard shown else { continue }
            let sector = sectors[index]
            let start = sector.start * .pi / 180
            let end = sector.end * .pi / 180
            let path = CGMutablePath()
            path.addArc(center: .zero, radius: StageMetrics.sectorRadius, startAngle: start, endAngle: end, clockwise: false)
            // The spokes that close the sector off, from the inner ring out.
            for turn in [start, end] {
                path.move(to: CGPoint(x: StageMetrics.rings[0] * cos(turn), y: StageMetrics.rings[0] * sin(turn)))
                path.addLine(to: CGPoint(x: StageMetrics.sectorRadius * cos(turn), y: StageMetrics.sectorRadius * sin(turn)))
            }
            sectorArcs[index].path = path

            let middle = (sector.start + sector.end) / 2
            let lit = scene.litSector == index
            let text = NSAttributedString(string: sector.name, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: Typography.Size.micro, weight: .semibold),
                .foregroundColor: NSColor(cgColor: lit ? hue : palette.ink.copy(alpha: Strength.label) ?? palette.ink) ?? .white,
                .kern: Typography.capsKerning
            ])
            let size = text.size()
            let at = scene.geometry.point(radius: StageMetrics.labelRadius, angle: middle)
            let across = cos(middle * .pi / 180)
            // A label beside the disc starts or ends at it. One above or below sits centred.
            let leading = abs(across) < 0.3 ? at.x - size.width / 2 : across > 0 ? at.x : at.x - size.width
            let lift = abs(across) < 0.3 ? (sin(middle * .pi / 180) > 0 ? Space.xs : -Space.xs - size.height) : -size.height / 2
            sectorLabels[index].string = text
            sectorLabels[index].frame = CGRect(x: leading, y: at.y + lift, width: ceil(size.width) + 1, height: ceil(size.height))
            sectorArcs[index].strokeColor = lit ? hue.copy(alpha: 0.85) : palette.ink.copy(alpha: Strength.sector)
        }
    }

    // MARK: - Colour

    private func paint(_ hue: CGColor) {
        let ink = palette.ink
        let clear = hue.copy(alpha: 0) ?? hue
        glow.colors = [hue.copy(alpha: Strength.glow) ?? hue, hue.copy(alpha: 0.045) ?? hue, clear]
        discFill.colors = [hue.copy(alpha: 0.10) ?? hue, ink.copy(alpha: 0.028) ?? ink, ink.copy(alpha: 0) ?? ink]
        rings.forEach { $0.strokeColor = ink.copy(alpha: Strength.ring) }
        beads.forEach { $0.strokeColor = ink.copy(alpha: Strength.bead) }
        dial.strokeColor = hue.copy(alpha: Strength.dial)
        hub.fillColor = hue.copy(alpha: 0.16)
        commandRings.forEach { $0.strokeColor = hue }
        sweep.sublayers?.forEach { part in
            guard let shape = part as? CAShapeLayer else { return }
            shape.fillColor = palette.search
            shape.strokeColor = palette.search
        }
        stem.colors = [hue.copy(alpha: 0.5) ?? hue, clear]
        halo.colors = [hue.copy(alpha: 0.42) ?? hue, hue.copy(alpha: 0.1) ?? hue, clear]
        nucleus.colors = [CGColor(gray: 1, alpha: 0.5 * (0.35 + scene.energy * 0.65)),
                          hue.copy(alpha: 0.38) ?? hue, clear]
        parallels.forEach { $0.strokeColor = hue }
        for orbit in orbits {
            orbit.path.strokeColor = hue
            orbit.dot.fillColor = hue
        }
        waitRings.forEach { $0.strokeColor = palette.waiting }
        doneRing.strokeColor = hue
        placeSectors()
    }

    // MARK: - Files

    private func syncFiles(from old: HypeMapScene) {
        guard let root = layer else { return }
        let shown = Set(scene.files.map(\.path))
        for (path, layers) in nodes where !shown.contains(path) {
            (layers.upright + layers.flat).forEach { $0.removeFromSuperlayer() }
            nodes[path] = nil
        }
        for file in scene.files {
            let isNew = nodes[file.path] == nil
            let layers = nodes[file.path] ?? makeNode(in: root)
            nodes[file.path] = layers
            if isNew {
                LayerLoop.still {
                    style(layers, file)
                    place(file)
                }
                land(layers, file)
            } else {
                style(layers, file)
                place(file)
            }
        }
        // A small map cannot hold every name. Keep the ones in hand first; every file
        // still has its keyboard target and its full path in the detail card.
        var occupied: [CGRect] = []
        let ordered = scene.files.enumerated().sorted { left, right in
            let lhs = left.element, rhs = right.element
            let leftPriority = lhs.isLit ? 3 : lhs.isActive ? 2 : lhs.edits > 0 ? 1 : 0
            let rightPriority = rhs.isLit ? 3 : rhs.isActive ? 2 : rhs.edits > 0 ? 1 : 0
            return leftPriority == rightPriority ? left.offset < right.offset : leftPriority > rightPriority
        }
        for (_, file) in ordered {
            guard let name = nodes[file.path]?.name, name.opacity > 0 else { continue }
            let room = name.frame.insetBy(dx: -Space.xs, dy: -Space.xxs)
            if occupied.contains(where: { $0.intersects(room) }) || (!bounds.isEmpty && !bounds.contains(room)) {
                name.opacity = 0
            } else {
                occupied.append(room)
            }
        }
    }

    private func makeNode(in root: CALayer) -> NodeLayers {
        let layers = NodeLayers()
        for bar in [layers.addBar, layers.removeBar] {
            bar.anchorPoint = CGPoint(x: 0.5, y: 1)
            bar.startPoint = CGPoint(x: 0.5, y: 0)
            bar.endPoint = CGPoint(x: 0.5, y: 1)
        }
        layers.ring.fillColor = nil
        layers.ring.lineWidth = 1
        layers.ring.path = circle(StageMetrics.readRing)
        for text in [layers.count, layers.name] {
            text.contentsScale = backing
            text.alignmentMode = .center
        }
        layers.beat.lineWidth = 1
        layers.beat.path = circle(15)
        layers.lit.fillColor = nil
        layers.lit.lineWidth = 1
        layers.lit.path = circle(13)
        layers.flat.forEach { disc.addSublayer($0) }
        // Under the core and the beam, which pass in front of the files behind them.
        layers.upright.forEach { root.insertSublayer($0, below: beamWash) }
        return layers
    }

    private func style(_ layers: NodeLayers, _ file: HypeMapScene.File) {
        let touched = file.reads + file.edits > 0
        let colour = file.edits > 0 ? palette.change : file.reads > 0 ? palette.read : palette.search
        layers.dot.path = circle(touched ? StageMetrics.node : StageMetrics.foundNode)
        layers.dot.fillColor = colour.copy(alpha: touched ? 1 : 0.6)
        layers.ring.strokeColor = palette.read.copy(alpha: 0.75)
        layers.ring.opacity = file.reads > 0 ? 1 : 0
        layers.addBar.colors = [palette.change.copy(alpha: 0.95) ?? palette.change,
                                palette.change.copy(alpha: 0.22) ?? palette.change]
        layers.removeBar.colors = [palette.failed.copy(alpha: 0.95) ?? palette.failed,
                                   palette.failed.copy(alpha: 0.22) ?? palette.failed]
        layers.beat.strokeColor = hue.copy(alpha: 0.7)
        layers.beat.fillColor = hue.copy(alpha: 0.14)
        layers.beat.opacity = file.isActive ? 1 : 0
        layers.lit.strokeColor = palette.ink.copy(alpha: 0.9)
        layers.lit.opacity = file.isLit ? 1 : 0

        let strong = file.isActive || file.isLit
        let font = NSFont.monospacedSystemFont(ofSize: Typography.Size.caption, weight: strong ? .semibold : .medium)
        layers.name.string = NSAttributedString(string: Self.shortened(file.name, to: 22), attributes: [
            .font: font,
            .foregroundColor: NSColor(cgColor: palette.ink.copy(alpha: strong ? 1 : Strength.name) ?? palette.ink) ?? .white
        ])
        layers.name.opacity = (touched && file.showsName) || strong ? 1 : 0

        let figures = NSMutableAttributedString()
        let small = NSFont.monospacedSystemFont(ofSize: Typography.Size.micro, weight: .medium)
        if file.added > 0 {
            figures.append(NSAttributedString(string: "+\(file.added)", attributes: [
                .font: small, .foregroundColor: NSColor(cgColor: palette.change) ?? .white]))
        }
        if file.removed > 0 {
            figures.append(NSAttributedString(string: " −\(file.removed)", attributes: [
                .font: small, .foregroundColor: NSColor(cgColor: palette.failed) ?? .white]))
        }
        layers.count.string = figures
        layers.count.opacity = file.edits > 0 && figures.length > 0 ? 1 : 0
    }

    private func place(_ file: HypeMapScene.File) {
        guard let layers = nodes[file.path] else { return }
        let scale = scene.geometry.scale
        let at = scene.geometry.point(file.node)
        let radius = StageMetrics.rings[file.node.ring]
        let turn = file.node.angle * .pi / 180
        layers.flat.forEach { $0.position = CGPoint(x: radius * cos(turn), y: radius * sin(turn)) }
        layers.dot.position = at
        layers.ring.position = at

        // What was changed stands up from the disc: taller for more lines, on a root so a
        // large change does not run off the stage.
        let grown = file.edits > 0 ? (5 + sqrt(CGFloat(file.added)) * 4.4) * scale : 0
        let cut = file.removed > 0 ? (3 + sqrt(CGFloat(file.removed)) * 4.4) * scale : 0
        layers.addBar.bounds = CGRect(x: 0, y: 0, width: StageMetrics.bar, height: grown)
        layers.addBar.position = CGPoint(x: at.x - StageMetrics.bar / 2 - 0.5, y: at.y)
        layers.removeBar.bounds = CGRect(x: 0, y: 0, width: StageMetrics.bar, height: cut)
        layers.removeBar.position = CGPoint(x: at.x + StageMetrics.bar / 2 + 0.5, y: at.y)

        let top = at.y - max(grown, cut)
        if let figures = layers.count.string as? NSAttributedString {
            let size = figures.size()
            layers.count.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 1, height: ceil(size.height))
            layers.count.position = CGPoint(x: at.x, y: top - size.height / 2 - Space.xs)
        }
        if let name = layers.name.string as? NSAttributedString {
            let size = name.size()
            layers.name.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 1, height: ceil(size.height))
            let above = file.node.labelAbove && file.edits == 0
            layers.name.position = CGPoint(x: at.x, y: above ? at.y - Space.lg - size.height / 2
                                                             : at.y + Space.lg + size.height / 2)
        }
    }

    // A file landing: its mark pops in and two rings spread from it across the disc.
    private func land(_ layers: NodeLayers, _ file: HypeMapScene.File) {
        guard moving else { return }
        let begin = CACurrentMediaTime() + file.delay
        for layer in layers.upright {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = Motion.popDuration
            fade.beginTime = layer.convertTime(begin, from: nil)
            fade.fillMode = .backwards
            layer.add(fade, forKey: "land")
        }
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.3
        pop.duration = Motion.popDuration
        pop.timingFunction = Motion.popCurve
        pop.beginTime = layers.dot.convertTime(begin, from: nil)
        pop.fillMode = .backwards
        layers.dot.add(pop, forKey: "pop")

        let colour = file.edits > 0 ? palette.change : file.reads > 0 ? palette.read : palette.search
        for index in 0..<2 {
            let ring = CAShapeLayer()
            ring.path = circle(6)
            ring.fillColor = nil
            ring.strokeColor = colour
            ring.lineWidth = 1
            ring.opacity = 0
            ring.position = layers.beat.position
            disc.addSublayer(ring)
            let spread = CAAnimationGroup()
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 1
            grow.toValue = 5.3
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.8
            fade.toValue = 0
            spread.animations = [grow, fade]
            spread.duration = Motion.ringDuration
            spread.timingFunction = Motion.drawCurve
            spread.beginTime = ring.convertTime(begin + Motion.ringGap * Double(index), from: nil)
            CATransaction.begin()
            CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
            ring.add(spread, forKey: "ring")
            CATransaction.commit()
        }
    }

    private static func shortened(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        return text.prefix((limit + 1) / 2 - 1) + "…" + text.suffix(limit / 2)
    }

    // MARK: - The beam

    private func drawBeam() {
        guard built else { return }
        guard let path = scene.beam, let file = scene.files.first(where: { $0.path == path }) else {
            [beamWash, beamLine, beamDots].forEach { $0.opacity = 0 }
            return
        }
        let geometry = scene.geometry
        let from = geometry.core
        let to = geometry.point(file.node)
        // The beam arcs over the disc to a file behind the core and round to one in front.
        let bend = CGPoint(x: (from.x + to.x) / 2 + (to.x - from.x) * 0.12,
                           y: min(from.y, to.y) - 26 * geometry.scale + (to.y > geometry.centre.y ? 60 * geometry.scale : 0))
        let curve = CGMutablePath()
        // Reading draws the file in to the core. Everything else goes out to the file.
        let inward = scene.work == .reading
        curve.move(to: inward ? to : from)
        curve.addQuadCurve(to: inward ? from : to, control: bend)
        let colour = scene.beamIsWork ? hue : palette.ink
        for layer in [beamWash, beamLine, beamDots] {
            layer.path = curve
            layer.strokeColor = colour
        }
        beamWash.opacity = scene.beamIsWork ? 0.1 : 0.04
        beamLine.opacity = scene.beamIsWork ? 0.75 : 0.3
        beamDots.opacity = scene.beamIsWork && scene.isLive && moving ? 0.9 : 0
    }

    // MARK: - Loops

    override func restartLoops() {
        guard built else { return }
        let all: [CALayer] = [dial, sweep, spin, nucleus, beamDots] + beads + commandRings + waitRings
            + orbits.map(\.dot) + nodes.values.map(\.beat)
        all.forEach { $0.removeAllAnimations() }
        LayerLoop.still {
            sweep.opacity = 0
            commandRings.forEach { $0.opacity = 0 }
            waitRings.forEach { $0.opacity = scene.work == .waiting ? 0.35 : 0 }
        }
        guard moving else {
            // Standing still, a command still shows its rings and a wait its closing ring,
            // each held part way, so the state is drawn as well as said.
            LayerLoop.still {
                if scene.work == .command {
                    for (index, ring) in commandRings.enumerated() {
                        let share = CGFloat(index + 1) / 3.4
                        ring.setAffineTransform(CGAffineTransform(scaleX: share, y: share))
                        ring.opacity = Float((1 - share) * 0.5)
                    }
                }
            }
            return
        }
        let energy = scene.energy
        guard energy > 0 else { return }

        let turning = CABasicAnimation(keyPath: "transform.rotation.y")
        turning.fromValue = 0
        turning.toValue = 2 * Double.pi
        turning.duration = Motion.stageCorePeriod / ((0.22 + 1.5 * energy) * Motion.stageCorePeriod / (2 * .pi))
        spin.add(LayerLoop.repeating(turning, period: turning.duration), forKey: "spin")

        let ticking = CABasicAnimation(keyPath: "transform.rotation.z")
        ticking.fromValue = 0
        ticking.toValue = 2 * Double.pi
        ticking.duration = Motion.stageDialPeriod / ((2 + 26 * energy) / 4)
        dial.add(LayerLoop.repeating(ticking, period: ticking.duration), forKey: "dial")

        for (index, bead) in beads.enumerated() {
            let drift = CABasicAnimation(keyPath: "transform.rotation.z")
            drift.fromValue = 0
            drift.toValue = (index == 1 ? -2 : 2) * Double.pi
            drift.duration = Motion.stageDialPeriod * (2 + Double(index))
            bead.add(LayerLoop.repeating(drift, period: drift.duration), forKey: "drift")
        }

        let breathing = LayerLoop.swing("opacity", from: 1, to: 0.55, period: 4.2 / (1.5 + energy * 6) * 2)
        nucleus.add(LayerLoop.repeating(breathing, period: breathing.duration * 2), forKey: "breathe")

        for (index, orbit) in orbits.enumerated() {
            guard let path = orbit.path.path else { continue }
            let turns = orbit.path.value(forKey: "turns") as? Double ?? 1
            let run = CAKeyframeAnimation(keyPath: "position")
            run.path = path
            run.calculationMode = .paced
            run.duration = turning.duration / 1.8 / abs(turns)
            run.speed = turns < 0 ? -1 : 1
            let loop = LayerLoop.repeating(run, period: run.duration)
            loop.timeOffset += run.duration * Double(index) / 3
            orbit.dot.add(loop, forKey: "orbit")
        }

        if scene.work == .command {
            for (index, ring) in commandRings.enumerated() {
                let spread = CAAnimationGroup()
                let grow = CABasicAnimation(keyPath: "transform.scale")
                grow.fromValue = 30 / StageMetrics.discRadius
                grow.toValue = 1
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.5
                fade.toValue = 0
                spread.animations = [grow, fade]
                spread.duration = Motion.stageRingPeriod
                let loop = LayerLoop.repeating(spread, period: Motion.stageRingPeriod)
                loop.timeOffset += Motion.stageRingPeriod * Double(index) / 3
                ring.add(loop, forKey: "rings")
            }
        }
        if scene.work == .searching {
            LayerLoop.still { sweep.opacity = 1 }
            let round = CABasicAnimation(keyPath: "transform.rotation.z")
            round.fromValue = Double.pi
            round.toValue = 3 * Double.pi
            round.duration = Motion.stageSweepPeriod
            sweep.add(LayerLoop.repeating(round, period: Motion.stageSweepPeriod), forKey: "sweep")
        }
        if scene.work == .waiting {
            for (index, ring) in waitRings.enumerated() {
                let closing = CAAnimationGroup()
                let shrink = CABasicAnimation(keyPath: "transform.scale")
                shrink.fromValue = 1
                shrink.toValue = 0.48
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 0.7
                closing.animations = [shrink, fade]
                closing.duration = Motion.stageWaitPeriod
                let loop = LayerLoop.repeating(closing, period: Motion.stageWaitPeriod)
                loop.timeOffset += Motion.stageWaitPeriod * Double(index) / 2
                ring.add(loop, forKey: "wait")
            }
        }
        for (path, layers) in nodes where scene.files.first(where: { $0.path == path })?.isActive == true {
            let beat = LayerLoop.swing("transform.scale", from: 1, to: 1.27, period: Motion.stageBeatPeriod)
            layers.beat.add(LayerLoop.repeating(beat, period: Motion.stageBeatPeriod), forKey: "beat")
        }
        if scene.beamIsWork && scene.isLive {
            let flow = CABasicAnimation(keyPath: "lineDashPhase")
            flow.fromValue = 26
            flow.toValue = 0
            flow.duration = Motion.stageBeamPeriod
            beamDots.add(LayerLoop.repeating(flow, period: Motion.stageBeamPeriod), forKey: "flow")
        }
    }

    // MARK: - Moments

    // The stage being lit: the rings draw themselves round and the core swells into place.
    private func ignite() {
        for (index, ring) in rings.enumerated() {
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.duration = Motion.stageOpenDuration
            draw.timingFunction = Motion.drawCurve
            draw.beginTime = ring.convertTime(CACurrentMediaTime(), from: nil) + Motion.ringGap * Double(index)
            draw.fillMode = .backwards
            ring.add(draw, forKey: "ignite")
        }
        for layer in [dial, discFill, glow, stem] as [CALayer] {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = Motion.stageOpenDuration
            fade.timingFunction = Motion.drawCurve
            layer.add(fade, forKey: "ignite")
        }
        let swell = CABasicAnimation(keyPath: "transform.scale")
        swell.fromValue = 0.3
        swell.duration = Motion.stageShiftDuration
        swell.timingFunction = Motion.popCurve
        core.add(swell, forKey: "ignite")
    }

    // One ring goes out from the core across the room.
    private func finish() {
        let out = CAAnimationGroup()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 10
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.6
        fade.toValue = 0
        out.animations = [grow, fade]
        out.duration = Motion.stageDoneDuration
        out.timingFunction = Motion.drawCurve
        doneRing.add(out, forKey: "done")
    }

    // A call failed: the core and its light go red for a moment, then take back the
    // colour of whatever the agent does next.
    private func flash() {
        let failed = palette.failed
        for layer in parallels + orbits.map(\.path) {
            let red = CAKeyframeAnimation(keyPath: "strokeColor")
            red.values = [failed, failed, layer.strokeColor ?? failed]
            red.keyTimes = [0, 0.7, 1]
            red.duration = Motion.stageFlashDuration
            layer.add(red, forKey: "flash")
        }
        for layer in [halo, glow] {
            let clear = failed.copy(alpha: 0) ?? failed
            let red = CAKeyframeAnimation(keyPath: "colors")
            let lit = [failed.copy(alpha: 0.42) ?? failed, failed.copy(alpha: 0.1) ?? failed, clear]
            red.values = [lit, lit, layer.colors ?? lit]
            red.keyTimes = [0, 0.7, 1]
            red.duration = Motion.stageFlashDuration
            layer.add(red, forKey: "flash")
        }
    }
}
