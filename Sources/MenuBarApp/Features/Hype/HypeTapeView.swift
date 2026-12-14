import AppKit
import QuartzCore
import SwiftUI

// The tape as one Core Animation drawing: the ruler, the chapters, a block for each call,
// a thread of dots for each thought, the head and the flag that rides it. The render
// server plays every loop and every glide, so a turn that runs for minutes costs the
// window nothing between changes. Under Reduce Motion nothing moves on its own.
//
// The view is taller than the tape by the flag's room and wider by the bleed, so the
// flag and the head's light are drawn inside its own bounds.
final class HypeTapeView: LoopLayerView {
    struct Palette: Equatable {
        var ink = CGColor.white
        var card = CGColor.white
        var lit = CGColor.white
        var onMark = CGColor.black
        var failed = CGColor.white
        var done = CGColor.white
        var kinds: [Theme.CallKind: CGColor] = [:]
        var isDark = false
    }

    // How strongly each part is drawn. Every part is the stage's ink or a call's colour,
    // so strength is alpha, and the same strengths read on the light stage and the dark.
    private enum Strength {
        static let line: CGFloat = 0.13
        static let runway: CGFloat = 0.28
        static let majorPast: CGFloat = 0.4
        static let majorAhead: CGFloat = 0.2
        static let minorPast: CGFloat = 0.2
        static let minorAhead: CGFloat = 0.1
        static let readingPast: Float = 0.42
        static let readingAhead: Float = 0.22
        static let readingLens: Float = 0.4
        static let block: CGFloat = 0.94
        static let later: CGFloat = 0.16
        static let outline: CGFloat = 0.55
        static let thought: CGFloat = 0.3
        static let thoughtLit: CGFloat = 0.8
        static let title: CGFloat = 0.6
        static let rule: CGFloat = 0.18
        static let ruleCurrent: CGFloat = 0.5
        static let laterChapter: Float = 0.35
        static let ghost: CGFloat = 0.3
        static let sheen: CGFloat = 0.32
    }

    private final class BlockLayers {
        let body = CALayer()
        let flash = CALayer()
        let fail = CAShapeLayer()
        var sheen: CALayer?
        var stripes: CAShapeLayer?
    }

    private final class ThreadLayers {
        let clip = CALayer()
        let dots = CAReplicatorLayer()
        let dot = CALayer()
    }

    private final class ChapterLayers {
        let group = CALayer()
        let mark = CALayer()
        let number = CATextLayer()
        let title = CATextLayer()
        let rule = CALayer()
        var titleSize = CGSize.zero
        var written = ""
    }

    var palette = Palette()
    // The time the tape is drawn at. A test hands in its own.
    var clock: () -> Date = { .now }
    private(set) var scene = HypeTapeScene()
    private var painted = Palette()
    private var moving = false
    private var built = false
    private var opens = false
    // Where the layout stands in time while nothing may move on its own.
    private var frozen = Date()

    private var pointer: CGFloat?
    private(set) var lens: (centre: CGFloat, strength: CGFloat) = (0, 0)
    private var lensLink: CADisplayLink?
    private var lensFrameAt: CFTimeInterval = 0
    private var stepper: Timer?

    private let tape = CALayer()
    private let line = CAShapeLayer()
    private let runway = CAShapeLayer()
    private var ticks: [CAShapeLayer] = []
    private var readings: [Int: CATextLayer] = [:]
    private let chapterRow = CALayer()
    private var chapters: [Int: ChapterLayers] = [:]
    private let blockRow = CALayer()
    private var blocks: [String: BlockLayers] = [:]
    private var threads: [String: ThreadLayers] = [:]
    private let band = CAGradientLayer()
    private let sparks = CAEmitterLayer()
    private let burst = CAEmitterLayer()
    private let ghost = CALayer()
    private let ghostLine = CAShapeLayer()
    private let ghostDot = CAShapeLayer()
    private let head = CALayer()
    private let glow = CAGradientLayer()
    private let bar = CALayer()
    private let foot = CAShapeLayer()
    private let tick = CALayer()
    private let check = CAShapeLayer()
    private let flag = CALayer()
    private let flagBody = CALayer()
    private let flagRail = CALayer()
    private let flagWords = CALayer()
    private let flagVerb = CATextLayer()
    private let flagSubject = CATextLayer()
    private let flagTime = CATextLayer()
    private var flagWritten: HypeTapeScene.Flag?
    private var flagWidth: CGFloat = 0

    // MARK: - Read by the tests

    // The loops now playing, by the name each was added under.
    var loops: [String] {
        let layers: [CALayer] = [glow, ghostDot] + blocks.values.compactMap(\.stripes) + threads.values.map(\.dot)
        return layers.flatMap { $0.animationKeys() ?? [] }.filter(Self.loopKeys.contains)
    }

    var sparkRate: Float { sparks.birthRate }
    var isStepping: Bool { stepper != nil }
    var flagText: [String] { [flagVerb, flagSubject, flagTime].compactMap { ($0.string as? NSAttributedString)?.string } }
    var flagIsShown: Bool { flag.opacity > 0 }
    var headX: CGFloat { head.position.x }
    var readingCount: Int { readings.count }
    var chapterTitles: [String] { chapters.values.map(\.written).sorted() }

    func frame(ofEvent id: String) -> CGRect? {
        blocks[id]?.body.frame ?? threads[id]?.clip.frame
    }

    private static let loopKeys: Set<String> = ["glow", "pulse", "sheen", "ripple"]
    private static let rippleEpoch: CFTimeInterval = 1

    // MARK: - Geometry

    private var width: CGFloat { max(0, bounds.width - StageMetrics.tapeBleed * 2) }
    private var middle: CGFloat {
        StageMetrics.tapeChapterRow
            + (StageMetrics.tapeHeight - StageMetrics.tapeChapterRow - StageMetrics.tapeRulerRow) / 2
    }
    private var chapterLine: CGFloat { StageMetrics.tapeChapterRow / 2 + Space.xs }
    private var rulerTop: CGFloat { StageMetrics.tapeHeight - StageMetrics.tapeRulerRow }
    private var headFoot: CGFloat { rulerTop + Space.md }
    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var moment: Date { moving ? clock() : frozen }

    private func layout(at date: Date) -> HypeTapeLayout {
        HypeTapeLayout(total: scene.ended ?? max(0, date.timeIntervalSince(scene.started)),
                       ended: scene.ended != nil, width: width,
                       lens: lens.strength > 0.002 ? .init(centre: lens.centre, strength: lens.strength) : nil)
    }

    private func colour(_ tone: HypeTapeScene.Tone) -> CGColor {
        switch tone {
        case .ink: palette.ink
        case .failed: palette.failed
        case .done: palette.done
        case .kind(let kind): palette.kinds[kind] ?? palette.ink
        }
    }

    private func ink(_ alpha: CGFloat) -> CGColor { palette.ink.copy(alpha: alpha) ?? palette.ink }

    // MARK: - Updating

    func update(_ new: HypeTapeScene, moving: Bool) {
        guard !built || new != scene || moving != self.moving || palette != painted else { return }
        let old = scene
        let first = !built
        scene = new
        self.moving = moving
        painted = palette
        frozen = clock()
        if first {
            LayerLoop.still { build() }
            built = true
            opens = moving
        }
        if !moving {
            stopLens()
            pointer = nil
            lens.strength = 0
        }

        let layout = layout(at: moment)
        var fresh: [String] = []
        LayerLoop.still {
            fresh = syncEvents(layout)
            syncChapters(layout)
        }
        transact(animated: moving && !first, duration: Motion.controlDuration, curve: Motion.controlCurve) {
            paint()
            writeFlag(at: moment)
            place(layout)
        }
        if moving, !first {
            fresh.forEach { arrive($0, delay: 0) }
            let before = Dictionary(old.events.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
            for event in new.events where event.status != .running && before[event.id] == .running {
                land(event)
            }
            if old.scrub != new.scrub {
                streak(from: layout.head(scrub: old.scrub, in: old.events), to: layout.head(scrub: new.scrub, in: new.events))
            }
            if new.finishes != old.finishes { finish(layout) }
        }
        restartLoops()
        playOpening()
    }

    // The pointer's place along the track, or nil once it has left. The tape spreads
    // apart under it.
    func point(at x: CGFloat?) {
        let x = moving ? x : nil
        guard x != pointer else { return }
        pointer = x
        if let x { lens.centre = x }
        let target: CGFloat = x == nil ? 0 : 1
        guard built else { return }
        if lens.strength == target {
            // The lens is fully open and only its centre moved, so the tape follows the
            // pointer at once.
            LayerLoop.still {
                settle(tape)
                place(layout(at: moment))
            }
        } else if window == nil {
            lens.strength = target
            LayerLoop.still { place(layout(at: moment)) }
        } else {
            startLens()
        }
    }

    private func transact(animated: Bool, duration: CFTimeInterval, curve: CAMediaTimingFunction,
                          _ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(curve)
        change()
        CATransaction.commit()
    }

    // MARK: - Building

    private func build() {
        guard let root = layer else { return }
        root.addSublayer(tape)

        for (shape, dashes) in [(line, nil), (runway, [1, 5] as [NSNumber]?)] {
            shape.fillColor = nil
            shape.lineWidth = 1
            shape.lineDashPattern = dashes
            shape.lineCap = dashes == nil ? .butt : .round
            tape.addSublayer(shape)
        }
        for _ in 0..<4 {
            let shape = CAShapeLayer()
            shape.strokeColor = nil
            tape.addSublayer(shape)
            ticks.append(shape)
        }
        tape.addSublayer(chapterRow)

        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        band.opacity = 0
        tape.addSublayer(blockRow)
        tape.addSublayer(band)

        for (emitter, isBurst) in [(sparks, false), (burst, true)] {
            emitter.emitterShape = .rectangle
            emitter.emitterSize = CGSize(width: 1, height: isBurst ? 1 : StageMetrics.tapeBlock - Space.xs)
            emitter.birthRate = 0
            tape.addSublayer(emitter)
        }

        ghostLine.fillColor = nil
        ghostLine.lineWidth = 1.5
        ghostLine.lineDashPattern = [2, 3]
        let dashes = CGMutablePath()
        dashes.move(to: CGPoint(x: 0, y: StageMetrics.tapeChapterRow))
        dashes.addLine(to: CGPoint(x: 0, y: rulerTop - Space.xxs))
        ghostLine.path = dashes
        ghostDot.path = circle(Space.xs - 1)
        ghostDot.position = CGPoint(x: 0, y: StageMetrics.tapeChapterRow - Space.xxs)
        ghost.addSublayer(ghostLine)
        ghost.addSublayer(ghostDot)
        ghost.opacity = 0
        tape.addSublayer(ghost)

        let reach = StageMetrics.tapeGlow
        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.frame = CGRect(x: -reach, y: middle - reach, width: reach * 2, height: reach * 2)
        bar.frame = CGRect(x: -Space.xxs / 2, y: 0, width: Space.xxs, height: headFoot)
        bar.cornerRadius = Space.xxs / 2
        let point = CGMutablePath()
        point.move(to: CGPoint(x: -Space.xs, y: headFoot))
        point.addLine(to: CGPoint(x: Space.xs, y: headFoot))
        point.addLine(to: CGPoint(x: 0, y: headFoot - Space.xs - 1))
        point.closeSubpath()
        foot.path = point

        // The tick that lands on the head when a turn ends well.
        let side = StageMetrics.tapeMark
        tick.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        tick.cornerRadius = side / 2
        // It sits on the tape's top edge, clear of a step's mark that may stand at the head.
        tick.position = .zero
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: side * 0.29, y: side * 0.51))
        mark.addLine(to: CGPoint(x: side * 0.44, y: side * 0.66))
        mark.addLine(to: CGPoint(x: side * 0.72, y: side * 0.34))
        check.path = mark
        check.fillColor = nil
        check.lineWidth = Space.xxs
        check.lineCap = .round
        check.lineJoin = .round
        tick.addSublayer(check)
        tick.opacity = 0
        [glow, bar, foot, tick].forEach(head.addSublayer)
        tape.addSublayer(head)

        flag.anchorPoint = .zero
        flag.shadowOpacity = Float(Elevation.floating.opacity)
        flag.shadowRadius = Elevation.floating.radius / 2
        flag.shadowOffset = CGSize(width: 0, height: Elevation.floating.y / 2)
        flagBody.cornerRadius = Radius.control
        flagBody.masksToBounds = true
        flagBody.borderWidth = 1
        for text in [flagVerb, flagSubject, flagTime] {
            text.contentsScale = backing
            text.anchorPoint = .zero
            flagWords.addSublayer(text)
        }
        flagSubject.truncationMode = .middle
        flagBody.addSublayer(flagRail)
        flagBody.addSublayer(flagWords)
        flag.addSublayer(flagBody)
        flag.opacity = 0
        tape.addSublayer(flag)

        emitterCells()
    }

    private func circle(_ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    // A spark is a small round dot, tinted by its cell.
    private static let sparkImage: CGImage? = {
        let side = 16
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }()

    private func emitterCells() {
        let spark = CAEmitterCell()
        spark.name = "spark"
        spark.contents = Self.sparkImage
        spark.birthRate = 1
        spark.lifetime = Float(Motion.stageSparkLife)
        spark.lifetimeRange = Float(Motion.stageSparkLife) * 0.4
        spark.velocity = 40
        spark.velocityRange = 22
        spark.emissionLongitude = .pi
        spark.emissionRange = .pi / 5
        spark.scale = 0.16
        spark.scaleRange = 0.06
        spark.alphaSpeed = -1 / Float(Motion.stageSparkLife)
        sparks.emitterCells = [spark]

        burst.emitterCells = (0..<4).map { index in
            let cell = CAEmitterCell()
            cell.name = "burst\(index)"
            cell.contents = Self.sparkImage
            cell.birthRate = 85
            cell.lifetime = Float(Motion.stageSparkLife)
            cell.lifetimeRange = Float(Motion.stageSparkLife) * 0.4
            cell.velocity = 115
            cell.velocityRange = 55
            cell.emissionLongitude = .pi
            cell.emissionRange = .pi * 0.45
            cell.scale = 0.2
            cell.scaleRange = 0.08
            cell.alphaSpeed = -1 / Float(Motion.stageSparkLife)
            return cell
        }
    }

    // MARK: - Events

    // Makes a block for each new call and a thread for each new thought, and drops what
    // is no longer in the turn. Returns the ones that are new.
    private func syncEvents(_ layout: HypeTapeLayout) -> [String] {
        let shown = Set(scene.events.map(\.id))
        for (id, layers) in blocks where !shown.contains(id) {
            layers.body.removeFromSuperlayer()
            layers.fail.removeFromSuperlayer()
            blocks[id] = nil
        }
        for (id, layers) in threads where !shown.contains(id) {
            layers.clip.removeFromSuperlayer()
            threads[id] = nil
        }
        var fresh: [String] = []
        for (index, event) in scene.events.enumerated() where blocks[event.id] == nil && threads[event.id] == nil {
            if event.kind == .thinking {
                let layers = ThreadLayers()
                let side = StageMetrics.tapeDot
                layers.clip.anchorPoint = CGPoint(x: 0, y: 0.5)
                layers.clip.masksToBounds = true
                layers.dot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                layers.dot.cornerRadius = side / 2
                layers.dot.position = CGPoint(x: Space.xxs + side / 2, y: StageMetrics.tapeBlock / 2)
                layers.dots.instanceTransform = CATransform3DMakeTranslation(StageMetrics.tapeDotGap, 0, 0)
                layers.dots.addSublayer(layers.dot)
                layers.clip.addSublayer(layers.dots)
                // Under the calls, which pass in front of the thoughts they cut short.
                blockRow.insertSublayer(layers.clip, at: 0)
                threads[event.id] = layers
            } else {
                let layers = BlockLayers()
                layers.body.anchorPoint = CGPoint(x: 0, y: 0.5)
                layers.body.cornerRadius = Radius.tag
                layers.body.shadowOffset = .zero
                layers.body.shadowRadius = Space.md
                layers.flash.cornerRadius = Radius.tag
                layers.flash.opacity = 0
                layers.body.addSublayer(layers.flash)
                layers.fail.path = circle(Space.xxs + 0.4)
                blockRow.addSublayer(layers.body)
                blockRow.addSublayer(layers.fail)
                blocks[event.id] = layers
            }
            paint(event, at: index)
            place(event, layout)
            fresh.append(event.id)
        }
        return fresh
    }

    private func paint(_ event: HypeTurn.Event, at index: Int) {
        let later = scene.scrub.map { index > $0 } ?? false
        let lit = scene.lit.contains(event.id)
        if let thread = threads[event.id] {
            thread.dot.backgroundColor = ink((lit ? Strength.thoughtLit : Strength.thought) * (later ? 0.4 : 1))
            return
        }
        guard let block = blocks[event.id] else { return }
        let hue = colour(HypeTapeScene.tone(of: event))
        let running = event.status == .running
        // A call still ahead of a replay is an outline: it has not happened yet.
        let fill = (later ? Strength.later : Strength.block) * (event.kind == .waiting ? 0.85 : 1)
        block.body.backgroundColor = hue.copy(alpha: fill)
        block.body.borderColor = hue.copy(alpha: Strength.outline)
        block.body.borderWidth = later ? 1 : 0
        block.body.shadowColor = hue
        let shine: Float = palette.isDark ? 0.8 : 0.5
        block.body.shadowOpacity = lit ? shine : running && !later ? shine * 0.7 : 0
        block.flash.backgroundColor = palette.isDark ? .white : palette.lit
        block.fail.fillColor = palette.failed.copy(alpha: later ? 0.4 : 1)
        block.fail.opacity = event.status == .failed ? 1 : 0

        if running, block.sheen == nil {
            let clip = CALayer()
            clip.masksToBounds = true
            clip.cornerRadius = Radius.tag
            let stripes = CAShapeLayer()
            stripes.path = Self.stripes
            clip.addSublayer(stripes)
            LayerLoop.still { clip.frame = block.body.bounds }
            block.body.insertSublayer(clip, below: block.flash)
            block.sheen = clip
            block.stripes = stripes
        } else if !running, let clip = block.sheen {
            clip.removeFromSuperlayer()
            block.sheen = nil
            block.stripes = nil
        }
        block.stripes?.fillColor = (palette.isDark ? CGColor.black : palette.lit).copy(alpha: Strength.sheen)
    }

    // Slanted bars, far longer than any block, so a block of any length shows a stretch
    // of them through its own shape.
    private static let sheenStep: CGFloat = 14
    private static let stripes: CGPath = {
        let path = CGMutablePath()
        let height = StageMetrics.tapePicked + StageMetrics.tapeLensLift + Space.md
        let lean = height * 0.55
        var x: CGFloat = -sheenStep * 4
        while x < 4096 {
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x + Space.sm, y: 0))
            path.addLine(to: CGPoint(x: x + Space.sm - lean, y: height))
            path.addLine(to: CGPoint(x: x - lean, y: height))
            path.closeSubpath()
            x += sheenStep
        }
        return path
    }()

    private func place(_ event: HypeTurn.Event, _ layout: HypeTapeLayout) {
        let frame = layout.frame(of: event)
        if let thread = threads[event.id] {
            thread.clip.bounds = CGRect(x: 0, y: 0, width: frame.width, height: StageMetrics.tapeBlock)
            thread.clip.position = CGPoint(x: frame.x, y: middle)
            let count = max(1, Int((frame.width / StageMetrics.tapeDotGap).rounded(.up)))
            if thread.dots.instanceCount != count { LayerLoop.still { thread.dots.instanceCount = count } }
        } else if let block = blocks[event.id] {
            let rest = scene.lit.contains(event.id) ? StageMetrics.tapePicked : StageMetrics.tapeBlock
            let height = rest + StageMetrics.tapeLensLift * layout.nearness(frame.x + frame.width / 2)
            let bounds = CGRect(x: 0, y: 0, width: frame.width, height: height)
            block.body.bounds = bounds
            block.body.position = CGPoint(x: frame.x, y: middle)
            block.flash.frame = bounds
            block.sheen?.frame = bounds
            block.fail.position = CGPoint(x: frame.x + frame.width / 2, y: middle - height / 2 - Space.sm)
        }
    }

    // MARK: - Chapters

    private func syncChapters(_ layout: HypeTapeLayout) {
        let shown = Set(scene.chapters.map(\.step))
        for (step, layers) in chapters where !shown.contains(step) {
            layers.group.removeFromSuperlayer()
            chapters[step] = nil
        }
        for chapter in scene.chapters where chapters[chapter.step] == nil {
            let layers = ChapterLayers()
            let side = StageMetrics.tapeMark
            layers.mark.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            layers.mark.cornerRadius = side / 2
            layers.mark.borderWidth = 1
            layers.number.alignmentMode = .center
            layers.title.truncationMode = .end
            layers.title.anchorPoint = CGPoint(x: 0, y: 0.5)
            layers.rule.anchorPoint = CGPoint(x: 0, y: 0.5)
            for text in [layers.number, layers.title] { text.contentsScale = backing }
            [layers.rule, layers.mark, layers.number, layers.title].forEach(layers.group.addSublayer)
            chapterRow.addSublayer(layers.group)
            chapters[chapter.step] = layers
            paint(chapter)
            place(chapters: layout)
            guard moving, !opens else { continue }
            // The mark lands and the line draws out from it.
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = Motion.drawDuration
            fade.timingFunction = Motion.drawCurve
            layers.group.add(fade, forKey: "land")
            let pop = CABasicAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.3
            pop.duration = Motion.popDuration
            pop.timingFunction = Motion.popCurve
            layers.mark.add(pop, forKey: "pop")
            let draw = CABasicAnimation(keyPath: "bounds.size.width")
            draw.fromValue = 0
            draw.duration = Motion.drawDuration
            draw.timingFunction = Motion.drawCurve
            layers.rule.add(draw, forKey: "draw")
        }
    }

    private func paint(_ chapter: HypeTapeScene.Chapter) {
        guard let layers = chapters[chapter.step] else { return }
        let current = chapter.place == .current
        layers.group.opacity = chapter.place == .later ? Strength.laterChapter : 1
        layers.mark.backgroundColor = current ? palette.ink : palette.lit
        layers.mark.borderColor = ink(current ? 1 : Strength.runway)
        let number = NSAttributedString(string: "\(chapter.step + 1)", attributes: [
            .font: NSFont.systemFont(ofSize: Typography.Size.micro, weight: .semibold),
            .foregroundColor: NSColor(cgColor: current ? palette.lit : palette.ink) ?? .white
        ])
        let size = number.size()
        layers.number.string = number
        layers.number.bounds = CGRect(x: 0, y: 0, width: StageMetrics.tapeMark, height: ceil(size.height))
        let title = NSAttributedString(string: chapter.title.replacingOccurrences(of: "\n", with: " "), attributes: [
            .font: NSFont.systemFont(ofSize: Typography.Size.caption, weight: current ? .semibold : .medium),
            .foregroundColor: NSColor(cgColor: ink(current ? 1 : Strength.title)) ?? .white
        ])
        layers.title.string = title
        layers.titleSize = CGSize(width: ceil(title.size().width) + 1, height: ceil(title.size().height))
        layers.written = chapter.title
        layers.rule.backgroundColor = ink(current ? Strength.ruleCurrent : Strength.rule)
    }

    // Each step's mark stands where its first call began, with its title and a line that
    // runs until the next step took over.
    private func place(chapters layout: HypeTapeLayout) {
        let mark = StageMetrics.tapeMark
        for (place, chapter) in scene.chapters.enumerated() {
            guard let layers = chapters[chapter.step] else { continue }
            let from = layout.x(chapter.start)
            let to = place + 1 < scene.chapters.count ? layout.x(scene.chapters[place + 1].start) : layout.live
            layers.mark.position = CGPoint(x: from + mark / 2, y: chapterLine)
            layers.number.position = CGPoint(x: from + mark / 2, y: chapterLine)
            let lead = from + mark + Space.sm
            let room = to - lead - Space.lg
            var ruleFrom = from + mark + Space.xs
            if room > StageMetrics.tapeTitleRoom {
                let width = min(room, layers.titleSize.width)
                layers.title.bounds = CGRect(x: 0, y: 0, width: width, height: layers.titleSize.height)
                layers.title.position = CGPoint(x: lead, y: chapterLine)
                layers.title.opacity = 1
                ruleFrom = lead + width + Space.md
            } else {
                layers.title.opacity = 0
            }
            layers.rule.bounds = CGRect(x: 0, y: 0, width: max(0, to - Space.md - ruleFrom), height: 1)
            layers.rule.position = CGPoint(x: ruleFrom, y: chapterLine)
        }
    }

    // MARK: - Colour

    private func paint() {
        line.strokeColor = ink(Strength.line)
        runway.strokeColor = ink(Strength.runway)
        for (shape, strength) in zip(ticks, [Strength.majorPast, Strength.majorAhead, Strength.minorPast, Strength.minorAhead]) {
            shape.fillColor = ink(strength)
        }
        for (index, event) in scene.events.enumerated() { paint(event, at: index) }
        scene.chapters.forEach(paint)

        let replaying = scene.scrub != nil
        let hue = colour(scene.headTone)
        let clear = hue.copy(alpha: 0) ?? hue
        // Plain ink is the strongest colour on the stage, so its light is held back.
        let light: CGFloat = (palette.isDark ? 0.42 : 0.26) * (scene.headTone == .ink || scene.headTone == .kind(.thinking) ? 0.4 : 1)
        glow.colors = [hue.copy(alpha: light) ?? hue, clear]
        // An ended turn has no live edge to light, unless a replay stands somewhere on it.
        glow.opacity = scene.ended == nil || replaying ? 1 : 0
        bar.backgroundColor = palette.ink
        foot.fillColor = palette.ink
        tick.backgroundColor = palette.done
        check.strokeColor = palette.onMark
        tick.opacity = scene.phase == .ended(well: true) && !replaying ? 1 : 0

        ghost.opacity = replaying ? 1 : 0
        ghostLine.strokeColor = ink(Strength.ghost)
        ghostDot.fillColor = palette.done
        ghostDot.opacity = scene.ended == nil ? 1 : 0

        let done = palette.done
        band.colors = [done.copy(alpha: 0) ?? done, done.copy(alpha: palette.isDark ? 0.3 : 0.22) ?? done,
                       done.copy(alpha: 0) ?? done]
        sparks.renderMode = palette.isDark ? .additive : .unordered
        burst.renderMode = sparks.renderMode
        sparks.setValue(replaying ? palette.ink : hue, forKeyPath: "emitterCells.spark.color")
        for (index, tone) in [palette.done, colour(.kind(.change)), colour(.kind(.command)), colour(.kind(.read))].enumerated() {
            burst.setValue(tone, forKeyPath: "emitterCells.burst\(index).color")
        }

        flag.shadowColor = .black
        flagBody.backgroundColor = palette.card
        flagBody.borderColor = ink(0.16)
        for (id, text) in readings { text.string = reading(id) }
    }

    // MARK: - Layout

    override func layoutLayers() {
        guard built else { return }
        tape.frame = CGRect(x: StageMetrics.tapeBleed, y: max(0, bounds.height - StageMetrics.tapeHeight),
                            width: width, height: StageMetrics.tapeHeight)
        let whole = CGMutablePath()
        whole.move(to: CGPoint(x: 0, y: middle))
        whole.addLine(to: CGPoint(x: width, y: middle))
        line.path = whole
        runway.path = whole
        band.frame = CGRect(x: -StageMetrics.tapeSweep, y: Space.md, width: StageMetrics.tapeSweep,
                            height: StageMetrics.tapeHeight - Space.md * 2)
        place(layout(at: moment))
        playOpening()
    }

    private func place(_ layout: HypeTapeLayout) {
        guard built, width > 0 else { return }
        let live = layout.live
        let headAt = layout.head(scrub: scene.scrub, in: scene.events)
        line.strokeEnd = live / width
        runway.strokeStart = min(1, (live + Space.xs) / width)

        for event in scene.events { place(event, layout) }
        place(chapters: layout)
        placeRuler(layout, head: headAt)

        head.position = CGPoint(x: headAt, y: 0)
        ghost.position = CGPoint(x: live, y: 0)
        sparks.emitterPosition = CGPoint(x: live, y: middle)
        burst.emitterPosition = CGPoint(x: live, y: middle)
        placeFlag(head: headAt)
    }

    // Marks under the blocks, with a time on the ones a reader counts by. Marks the head
    // has passed are drawn stronger than the ones still ahead.
    private func placeRuler(_ layout: HypeTapeLayout, head: CGFloat) {
        let step = layout.rulerStep
        let minor = layout.minorStep
        let paths = (0..<4).map { _ in CGMutablePath() }
        var counts = [0, 0, 0, 0]
        var wanted: Set<Int> = []
        var count = 0
        var time: TimeInterval = 0
        while time <= layout.span + 0.01 {
            let x = layout.x(time)
            let major = abs(time / step - (time / step).rounded()) < 0.001
            let past = x <= head + 0.5
            let slot = (major ? 0 : 2) + (past ? 0 : 1)
            paths[slot].addRect(CGRect(x: x.rounded() - 0.5, y: rulerTop, width: 1,
                                       height: major ? StageMetrics.tapeTick : StageMetrics.tapeMinorTick))
            counts[slot] += 1
            if major, x > Space.lg, x < width - Space.lg {
                let id = Int(time.rounded())
                wanted.insert(id)
                let text = readings[id] ?? makeReading(id, at: x)
                text.position = CGPoint(x: x, y: rulerTop + StageMetrics.tapeTick + Space.xs + text.bounds.height / 2)
                text.opacity = (past ? Strength.readingPast : Strength.readingAhead)
                    + Strength.readingLens * Float(layout.nearness(x))
            }
            count += 1
            time = Double(count) * minor
        }
        for (id, text) in readings where !wanted.contains(id) {
            text.removeFromSuperlayer()
            readings[id] = nil
        }
        for (slot, shape) in ticks.enumerated() { glide(shape, to: paths[slot], marks: counts[slot]) }
    }

    private func reading(_ seconds: Int) -> NSAttributedString {
        NSAttributedString(string: HypeTurn.clock(TimeInterval(seconds)), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: Typography.Size.micro, weight: .regular),
            .foregroundColor: NSColor(cgColor: palette.ink) ?? .white
        ])
    }

    private func makeReading(_ seconds: Int, at x: CGFloat) -> CATextLayer {
        let text = CATextLayer()
        let string = reading(seconds)
        let size = string.size()
        LayerLoop.still {
            text.contentsScale = backing
            text.alignmentMode = .center
            text.string = string
            text.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 1, height: ceil(size.height))
            text.position = CGPoint(x: x, y: rulerTop + StageMetrics.tapeTick + Space.xs + ceil(size.height) / 2)
            tape.insertSublayer(text, below: chapterRow)
        }
        readings[seconds] = text
        return text
    }

    // A path has no glide of its own. While the tape moves on it is given one, as long
    // as the new path holds the same marks as the old.
    private func glide(_ shape: CAShapeLayer, to path: CGPath, marks: Int) {
        let same = (shape.value(forKey: "marks") as? Int) == marks
        if same, !CATransaction.disableActions(), let from = shape.presentation()?.path ?? shape.path {
            let move = CABasicAnimation(keyPath: "path")
            move.fromValue = from
            move.duration = CATransaction.animationDuration()
            move.timingFunction = CATransaction.animationTimingFunction()
            shape.add(move, forKey: "path")
        }
        shape.path = path
        shape.setValue(marks, forKey: "marks")
    }

    // MARK: - Flag

    // The tab that rides the head: the call at work and how long it has run, or, in a
    // replay, which call the head is stopped on.
    private func writeFlag(at date: Date) {
        guard let words = scene.flag else {
            flag.opacity = 0
            flagWritten = nil
            return
        }
        let hue = colour(words.tone)
        let changed = flagWritten.map { $0.verb != words.verb || $0.subject != words.subject || $0.tone != words.tone } ?? true
        flagWritten = words
        LayerLoop.still {
            flagRail.backgroundColor = hue
            let verb = NSAttributedString(string: words.verb, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: Typography.Size.micro, weight: .semibold),
                .foregroundColor: NSColor(cgColor: hue) ?? .white,
                .kern: Typography.capsKerning
            ])
            let subject = NSAttributedString(string: words.subject.replacingOccurrences(of: "\n", with: " "), attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: Typography.Size.caption, weight: .regular),
                .foregroundColor: NSColor(cgColor: ink(0.7)) ?? .white
            ])
            let time = NSAttributedString(string: timeText(words.time, at: date), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: Typography.Size.caption, weight: .medium),
                .foregroundColor: NSColor(cgColor: palette.ink) ?? .white
            ])
            let height = StageMetrics.tapeFlagHeight
            var x = Space.lg
            for (layer, string, limit) in [(flagVerb, verb, CGFloat.infinity),
                                           (flagSubject, subject, StageMetrics.tapeFlagSubject),
                                           (flagTime, time, CGFloat.infinity)] {
                let size = string.size()
                let wide = string.length == 0 ? 0 : min(limit, ceil(size.width) + 1)
                layer.string = string
                layer.bounds = CGRect(x: 0, y: 0, width: wide, height: ceil(size.height))
                layer.position = CGPoint(x: x, y: (height - ceil(size.height)) / 2)
                if wide > 0 { x += wide + Space.md }
            }
            flagWidth = x - Space.md + Space.lg - Space.xxs
            let bounds = CGRect(x: 0, y: 0, width: flagWidth, height: height)
            flag.bounds = bounds
            flagBody.frame = bounds
            flagWords.frame = bounds
            flagRail.frame = CGRect(x: 0, y: 0, width: Space.xxs + 1, height: height)
            flag.shadowPath = CGPath(roundedRect: bounds, cornerWidth: Radius.control, cornerHeight: Radius.control,
                                     transform: nil)
        }
        flag.opacity = 1
        guard changed, moving else { return }
        // New words slip up into the tab. The tab itself only moves with the head.
        let slip = CABasicAnimation(keyPath: "position.y")
        slip.fromValue = Space.md
        slip.toValue = 0
        slip.isAdditive = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        for animation in [slip, fade] {
            animation.duration = Motion.revealDuration
            animation.timingFunction = Motion.drawCurve
        }
        flagWords.add(slip, forKey: "slip")
        flagWords.add(fade, forKey: "fade")
    }

    private func timeText(_ time: HypeTapeScene.Flag.Time, at date: Date) -> String {
        switch time {
        case .none: ""
        case .fixed(let text): text
        case .since(let start):
            HypeTurn.clock((scene.ended ?? max(0, date.timeIntervalSince(scene.started))) - start)
        }
    }

    // The tab hangs to the right of the head, and swaps to its left where the tape ends.
    private func placeFlag(head: CGFloat) {
        let bleed = StageMetrics.tapeBleed
        let x = max(-bleed, min(head - 1, width + bleed - flagWidth))
        flag.position = CGPoint(x: x, y: -StageMetrics.tapeFlagHeight - 1)
        let swapped = x < head - Space.xxs
        let foot: CACornerMask = swapped ? .layerMaxXMaxYCorner : .layerMinXMaxYCorner
        let round = CACornerMask([.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner,
                                  .layerMaxXMaxYCorner]).subtracting(foot)
        if flagBody.maskedCorners != round { LayerLoop.still { flagBody.maskedCorners = round } }
    }

    // MARK: - Time and the lens

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopLens()
            stepper?.invalidate()
            stepper = nil
        }
    }

    // The tape moves on once a step while a turn runs. Each step is handed to the render
    // server as one glide to where the tape will stand a step from now, so nothing is
    // laid out in between.
    private func syncStepping() {
        let wanted = built && window != nil && scene.ended == nil && !scene.events.isEmpty
        if !wanted {
            stepper?.invalidate()
            stepper = nil
        } else if stepper == nil {
            let timer = Timer(timeInterval: Motion.stageTapeStep, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            RunLoop.main.add(timer, forMode: .common)
            stepper = timer
        }
    }

    private func step() {
        guard built, !isPaused else { return }
        let now = clock()
        if case .since = scene.flag?.time {
            let width = flagWidth
            writeFlag(at: now)
            if width != flagWidth { LayerLoop.still { placeFlag(head: head.position.x) } }
        }
        // Under Reduce Motion the time on the flag still counts, and the tape waits for
        // the turn to change. While the lens is settling it is already laid out each frame.
        guard moving, lensLink == nil else { return }
        transact(animated: true, duration: Motion.stageTapeStep, curve: CAMediaTimingFunction(name: .linear)) {
            place(layout(at: now.addingTimeInterval(Motion.stageTapeStep)))
        }
    }

    private func startLens() {
        guard lensLink == nil else { return }
        LayerLoop.still { settle(tape) }
        lensFrameAt = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(lensFrame))
        link.add(to: .main, forMode: .common)
        lensLink = link
    }

    private func stopLens() {
        lensLink?.invalidate()
        lensLink = nil
    }

    // The lens opens and shuts by closing a share of the gap on each frame, which reads
    // as a soft settle however the pointer comes and goes. The link stops as soon as it
    // has settled, so it only runs while the person is moving onto or off the tape.
    @objc private func lensFrame() {
        let now = CACurrentMediaTime()
        let passed = min(0.05, now - lensFrameAt)
        lensFrameAt = now
        let target: CGFloat = pointer == nil ? 0 : 1
        let rate = pointer == nil ? Motion.stageLensClose : Motion.stageLensOpen
        lens.strength += (target - lens.strength) * CGFloat(1 - exp(-rate * passed))
        if abs(target - lens.strength) < 0.004 {
            lens.strength = target
            stopLens()
        }
        LayerLoop.still { place(layout(at: moment)) }
    }

    // Stops the glides in flight, so a layout set by hand shows at once.
    private func settle(_ layer: CALayer) {
        for key in ["position", "bounds", "path", "strokeEnd", "strokeStart", "emitterPosition"] {
            layer.removeAnimation(forKey: key)
        }
        layer.sublayers?.forEach(settle)
    }

    // MARK: - Loops

    override func restartLoops() {
        guard built else { return }
        syncStepping()
        ([glow, ghostDot] + blocks.values.compactMap(\.stripes) + threads.values.map(\.dot)).forEach { layer in
            Self.loopKeys.forEach(layer.removeAnimation)
        }
        let replaying = scene.scrub != nil
        let active = scene.events.last { $0.status == .running }
        let throwing = moving && scene.phase == .live && !opens
        sparks.birthRate = throwing ? (active?.isCall == true ? 16 : 6) : 0
        guard moving else { return }

        if scene.ended == nil, !replaying {
            let breathe = LayerLoop.swing("opacity", from: 1, to: 0.55, period: Motion.stageGlowPeriod)
            glow.add(LayerLoop.repeating(breathe, period: Motion.stageGlowPeriod), forKey: "glow")
        }
        if scene.ended == nil, replaying {
            let pulse = LayerLoop.swing("opacity", from: 1, to: 0.45, period: Motion.stageBeatPeriod)
            ghostDot.add(LayerLoop.repeating(pulse, period: Motion.stageBeatPeriod), forKey: "pulse")
        }
        for event in scene.events where event.status == .running {
            if let stripes = blocks[event.id]?.stripes {
                let run = CABasicAnimation(keyPath: "position.x")
                run.byValue = Self.sheenStep
                run.duration = Motion.stageSheenPeriod
                stripes.add(LayerLoop.repeating(run, period: Motion.stageSheenPeriod), forKey: "sheen")
            } else if let thread = threads[event.id] {
                // Each dot swings a little after the one before it, so a wave runs along
                // the thread. The swing starts at a fixed moment long past, so every dot is
                // already in it and a thread that is drawn again picks up the same beat.
                let swing = CABasicAnimation(keyPath: "position.y")
                swing.byValue = StageMetrics.tapeRipple * 2
                swing.fromValue = thread.dot.position.y - StageMetrics.tapeRipple
                swing.duration = Motion.stageRipplePeriod / 2
                swing.autoreverses = true
                swing.timingFunction = LayerLoop.swingCurve
                swing.repeatCount = .infinity
                swing.isRemovedOnCompletion = false
                swing.beginTime = Self.rippleEpoch
                thread.dots.instanceDelay = Motion.stageRipplePeriod / 8
                thread.dot.add(swing, forKey: "ripple")
            }
        }
    }

    // MARK: - Moments

    // A block arriving: it fades in and stands up to its height.
    private func arrive(_ id: String, delay: TimeInterval) {
        let layer: CALayer? = blocks[id]?.body ?? threads[id]?.clip
        guard let layer else { return }
        let begin = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = Motion.popDuration
        fade.beginTime = begin
        fade.fillMode = .backwards
        layer.add(fade, forKey: "land")
        guard blocks[id] != nil else { return }
        let stand = CABasicAnimation(keyPath: "transform.scale.y")
        stand.fromValue = 0.3
        stand.duration = Motion.popDuration
        stand.timingFunction = Motion.popCurve
        stand.beginTime = begin
        stand.fillMode = .backwards
        layer.add(stand, forKey: "pop")
    }

    // The stage opening on a turn already under way: the head runs out from the start
    // and each block arrives as the head reaches it.
    private func playOpening() {
        guard opens, built, width > 0 else { return }
        opens = false
        let layout = layout(at: moment)
        for event in scene.events {
            arrive(event.id, delay: Motion.stageOpenDuration * Double(layout.frame(of: event).x / width))
        }
        for layer in [head, flag] {
            let run = CABasicAnimation(keyPath: "position.x")
            run.fromValue = layer === head ? 0 : -StageMetrics.tapeBleed
            run.duration = Motion.stageOpenDuration
            run.timingFunction = Motion.drawCurve
            layer.add(run, forKey: "open")
        }
        for chapter in scene.chapters {
            guard let group = chapters[chapter.step]?.group else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.duration = Motion.drawDuration
            fade.beginTime = group.convertTime(CACurrentMediaTime(), from: nil)
                + Motion.stageOpenDuration * Double(layout.x(chapter.start) / width)
            fade.fillMode = .backwards
            group.add(fade, forKey: "land")
        }
        restartLoops()
    }

    // A call landing: a flash on its block and a ring off its end. A failed one shakes.
    private func land(_ event: HypeTurn.Event) {
        guard let block = blocks[event.id] else { return }
        let flash = CABasicAnimation(keyPath: "opacity")
        flash.fromValue = 0.7
        flash.toValue = 0
        flash.duration = Motion.popDuration
        block.flash.add(flash, forKey: "flash")

        let ring = CAShapeLayer()
        ring.path = circle(Space.xs + 1)
        ring.fillColor = nil
        ring.strokeColor = colour(HypeTapeScene.tone(of: event))
        ring.lineWidth = 1.5
        ring.opacity = 0
        ring.position = CGPoint(x: block.body.frame.maxX, y: middle)
        blockRow.addSublayer(ring)
        let spread = CAAnimationGroup()
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 5.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.7
        fade.toValue = 0
        spread.animations = [grow, fade]
        spread.duration = Motion.ringDuration
        spread.timingFunction = Motion.drawCurve
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(spread, forKey: "ring")
        CATransaction.commit()

        guard event.status == .failed else { return }
        let shake = CAKeyframeAnimation(keyPath: "position.x")
        shake.values = [0, 3.5, -3, 2, -1, 0]
        shake.isAdditive = true
        shake.duration = Motion.shakeDuration
        block.body.add(shake, forKey: "shake")
    }

    // The head whipping along the tape leaves a streak behind it.
    private func streak(from: CGFloat, to: CGFloat) {
        guard abs(to - from) > Space.md else { return }
        let trail = CAGradientLayer()
        trail.startPoint = CGPoint(x: from < to ? 0 : 1, y: 0.5)
        trail.endPoint = CGPoint(x: from < to ? 1 : 0, y: 0.5)
        trail.colors = [ink(0), ink(0.2)]
        trail.frame = CGRect(x: min(from, to), y: StageMetrics.tapeChapterRow, width: abs(to - from),
                             height: rulerTop - Space.xxs - StageMetrics.tapeChapterRow)
        trail.opacity = 0
        tape.insertSublayer(trail, below: head)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = Motion.controlDuration
        fade.timingFunction = Motion.drawCurve
        CATransaction.begin()
        CATransaction.setCompletionBlock { trail.removeFromSuperlayer() }
        trail.add(fade, forKey: "streak")
        CATransaction.commit()
    }

    // The turn ending well: a band of light crosses the tape and each block hops as it
    // passes, sparks leave the head and a tick lands on it. Once, never a loop.
    private func finish(_ layout: HypeTapeLayout) {
        guard width > 0 else { return }
        let sweep = StageMetrics.tapeSweep
        let begin = CACurrentMediaTime() + Motion.revealDuration
        let cross = CAAnimationGroup()
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -sweep / 2
        run.toValue = width + sweep / 2
        let show = CABasicAnimation(keyPath: "opacity")
        show.fromValue = 1
        show.toValue = 1
        cross.animations = [run, show]
        cross.duration = Motion.stageTapeSweepDuration
        cross.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cross.beginTime = band.convertTime(begin, from: nil)
        band.add(cross, forKey: "sweep")

        for event in scene.events {
            guard let body = blocks[event.id]?.body else { continue }
            // When the band, easing in and out, is over this block.
            let share = min(1, max(0, (body.frame.midX + sweep / 2) / (width + sweep)))
            let reached = acos(1 - 2 * Double(share)) / .pi * Motion.stageTapeSweepDuration
            let hop = CAKeyframeAnimation(keyPath: "position.y")
            hop.values = [0, -StageMetrics.tapeHop, 0]
            hop.isAdditive = true
            hop.duration = Motion.stageTapeHopDuration
            hop.timingFunctions = [Motion.drawCurve, CAMediaTimingFunction(name: .easeIn)]
            hop.beginTime = body.convertTime(begin + reached - Motion.stageTapeHopDuration / 2, from: nil)
            body.add(hop, forKey: "hop")
        }

        let land = CAAnimationGroup()
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.3
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        land.animations = [pop, fade]
        land.duration = Motion.popDuration
        land.timingFunction = Motion.popCurve
        land.beginTime = tick.convertTime(begin + Motion.popDuration, from: nil)
        land.fillMode = .backwards
        tick.add(land, forKey: "land")

        burst.beginTime = CACurrentMediaTime()
        burst.birthRate = 1
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.hoverDuration) { [weak self] in
            self?.burst.birthRate = 0
        }
    }
}
