import AppKit
import QuartzCore
import SwiftUI
import StationCore

// Takes a picture of the part of the window a view covers, so an effect can be played on
// the picture after the real view has been hidden. Lay `SurfacePictureProbe` behind the
// view and ask the source for the picture when it is needed.
@MainActor
final class SurfacePicture {
    fileprivate weak var view: NSView?

    func take() -> CGImage? {
        guard let view, let root = view.window?.contentView else { return nil }
        let rect = view.convert(view.bounds, to: root)
        guard rect.width >= 1, rect.height >= 1,
              let bitmap = root.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        root.cacheDisplay(in: rect, to: bitmap)
        return bitmap.cgImage
    }
}

struct SurfacePictureProbe: NSViewRepresentable {
    let source: SurfacePicture

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        source.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        source.view = view
    }
}

// A surface going up in smoke. A front burns across a picture of it from the trailing
// edge to the leading one. Behind the front the picture is gone, at the front it lifts
// and blurs, and smoke rises from it. A burst is a puff and a few sparks in one colour,
// set off as the front reaches it, such as one for each head on a band.
//
// It plays once when it appears and takes no clicks. It only draws: the owner hides the
// real surface first, and removes this view `Motion.smokeSweepDuration` plus
// `Motion.smokeLife` and a moment later. Everything moves on Core Animation, so nothing
// is laid out again while it plays. Leave it out under Reduce Motion.
struct SmokeAway: NSViewRepresentable {
    struct Burst: Equatable {
        // Where it goes off, in the surface's own space with y running down.
        var point: CGPoint
        var colour: Color
    }

    let picture: CGImage
    // Where the surface is inside this view, with y running down. Leave room above it
    // for the smoke to rise into.
    let surface: CGRect
    var bursts: [Burst] = []

    func makeNSView(context: Context) -> SmokeAwayView {
        SmokeAwayView(picture: picture, surface: surface,
                      bursts: bursts.map { (point: $0.point, colour: NSColor($0.colour)) })
    }

    func updateNSView(_ view: SmokeAwayView, context: Context) {}
}

final class SmokeAwayView: NSView {
    private let picture: CGImage
    private let surface: CGRect
    private let bursts: [(point: CGPoint, colour: NSColor)]
    private var played = false

    // How far ahead of the surface's trailing edge the front starts and how far past its
    // leading edge it ends, so both edges are burnt through at full strength.
    private static let lead: CGFloat = 100
    private static let tail: CGFloat = 130
    // The stretch behind the front over which the picture fades out.
    private static let feather: CGFloat = 120
    private static let rise: CGFloat = 12
    private static let burstLength: TimeInterval = 0.08

    init(picture: CGImage, surface: CGRect, bursts: [(point: CGPoint, colour: NSColor)]) {
        self.picture = picture
        self.surface = surface
        self.bursts = bursts
        super.init(frame: .zero)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard !played, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        played = true
        play()
    }

    // The surface in this view's own space, where y runs up.
    private var box: CGRect {
        CGRect(x: surface.minX, y: bounds.height - surface.maxY, width: surface.width, height: surface.height)
    }

    // Where the front is, measured from the surface's leading edge, for a share of the
    // sweep that has passed.
    private func front(at share: CGFloat) -> CGFloat {
        surface.width + Self.lead - (surface.width + Self.lead + Self.tail) * share
    }

    // When the front reaches a point this far along the surface. The sweep eases in and
    // out, so the share of the distance covered is not the share of the time.
    private func time(reaching x: CGFloat) -> TimeInterval {
        let span = surface.width + Self.lead + Self.tail
        let covered = min(max((surface.width + Self.lead - x) / span, 0), 1)
        let share = covered < 0.5 ? sqrt(covered / 2) : 1 - sqrt((1 - covered) / 2)
        return Motion.smokeSweepDuration * Double(share)
    }

    private func sweep(_ keyPath: String, from: CGFloat, to: CGFloat) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = Motion.smokeSweepDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        return animation
    }

    private func play() {
        guard let layer else { return }
        let box = box
        var smoke = NSColor.gray.cgColor
        var thin = NSColor.gray.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            smoke = NSColor(Theme.smoke).cgColor
            thin = NSColor(Theme.smokeThin).cgColor
        }

        // The picture, wiped away behind the front.
        let still = CALayer()
        still.frame = box
        still.contents = picture
        still.contentsGravity = .resize
        let wipe = CAGradientLayer()
        let solid = box.width + Self.lead + Self.tail
        wipe.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        wipe.locations = [0, NSNumber(value: Double(solid / (solid + Self.feather))), 1]
        wipe.startPoint = CGPoint(x: 0, y: 0.5)
        wipe.endPoint = CGPoint(x: 1, y: 0.5)
        wipe.anchorPoint = CGPoint(x: 1, y: 0.5)
        wipe.bounds = CGRect(x: 0, y: 0, width: solid + Self.feather, height: box.height)
        wipe.position = CGPoint(x: front(at: 1), y: box.height / 2)
        wipe.add(sweep("position.x", from: front(at: 0), to: front(at: 1)), forKey: "sweep")
        still.mask = wipe
        layer.addSublayer(still)

        // A second copy, shown only at the front, lifted and blurred so the picture
        // seems to warp upward as it burns.
        let warp = CALayer()
        warp.frame = box
        warp.contents = picture
        warp.contentsGravity = .resize
        warp.opacity = 0.6
        if let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 2.2]) {
            warp.filters = [blur]
        }
        let window = CAGradientLayer()
        window.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        window.startPoint = CGPoint(x: 0, y: 0.5)
        window.endPoint = CGPoint(x: 1, y: 0.5)
        window.bounds = CGRect(x: 0, y: 0, width: Self.feather, height: box.height)
        window.position = CGPoint(x: front(at: 1) - Self.feather / 2, y: box.height / 2)
        window.add(sweep("position.x", from: front(at: 0) - Self.feather / 2, to: front(at: 1) - Self.feather / 2),
                   forKey: "sweep")
        warp.mask = window
        warp.add(sweep("transform.translation.y", from: 0, to: Self.rise), forKey: "rise")
        layer.addSublayer(warp)

        // Smoke rising from the front as it crosses.
        let puff = Self.puffImage
        let trail = CAEmitterLayer()
        trail.frame = bounds
        trail.emitterShape = .rectangle
        trail.emitterSize = CGSize(width: Self.feather / 2, height: box.height)
        trail.renderMode = .unordered
        trail.emitterCells = [Self.smokeCell(puff, colour: smoke, rate: 150),
                              Self.smokeCell(puff, colour: thin, rate: 110)]
        let lag = Self.feather / 4
        trail.emitterPosition = CGPoint(x: box.minX + front(at: 1) - lag, y: box.midY)
        trail.add(sweep("emitterPosition.x", from: box.minX + front(at: 0) - lag, to: box.minX + front(at: 1) - lag),
                  forKey: "sweep")
        layer.addSublayer(trail)
        after(Motion.smokeSweepDuration) { trail.birthRate = 0 }

        // A puff and sparks where each burst stands, as the front reaches it.
        for burst in bursts {
            let emitter = CAEmitterLayer()
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: box.minX + burst.point.x, y: box.maxY - burst.point.y)
            emitter.emitterShape = .circle
            emitter.emitterSize = CGSize(width: Self.rise * 2, height: Self.rise * 2)
            emitter.birthRate = 0
            emitter.emitterCells = [
                Self.smokeCell(puff, colour: burst.colour.withAlphaComponent(0.55).cgColor,
                               rate: Float(5 / Self.burstLength), push: 1.3),
                Self.smokeCell(puff, colour: smoke, rate: Float(10 / Self.burstLength), push: 1.25),
                Self.sparkCell(colour: burst.colour.cgColor, rate: Float(8 / Self.burstLength)),
            ]
            layer.addSublayer(emitter)
            let start = time(reaching: burst.point.x + Self.feather / 2)
            after(start) { emitter.birthRate = 1 }
            after(start + Self.burstLength) { emitter.birthRate = 0 }
        }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            work()
        }
    }

    // One puff of smoke: it leaves upward with a little drift, swells and thins out.
    private static func smokeCell(_ image: CGImage, colour: CGColor, rate: Float, push: CGFloat = 1) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = image
        cell.birthRate = rate
        cell.lifetime = Float(Motion.smokeLife) + 0.25
        cell.lifetimeRange = 0.55
        cell.velocity = 66 * push
        cell.velocityRange = 36 * push
        cell.emissionLongitude = .pi / 2
        cell.emissionRange = .pi / 5
        cell.yAcceleration = 16
        cell.xAcceleration = 8
        cell.scale = 0.33
        cell.scaleRange = 0.17
        cell.scaleSpeed = 0.75
        cell.alphaRange = 0.08
        cell.alphaSpeed = -0.16
        // The colour's own alpha is where the puff starts, so a tinted one can be fainter.
        cell.color = colour.copy(alpha: colour.alpha * 0.2)
        return cell
    }

    // A spark thrown up from a burst, which falls back as it goes out.
    private static func sparkCell(colour: CGColor, rate: Float) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = sparkImage
        cell.color = colour
        cell.birthRate = rate
        cell.lifetime = 0.8
        cell.lifetimeRange = 0.3
        cell.velocity = 155
        cell.velocityRange = 75
        cell.emissionLongitude = .pi / 2
        cell.emissionRange = .pi / 3
        cell.yAcceleration = -70
        cell.scale = 0.5
        cell.scaleSpeed = -0.4
        cell.alphaSpeed = -1.2
        return cell
    }

    // A soft round blot, white so each cell can colour it.
    private static let puffImage: CGImage = {
        let side = 64
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colours = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.6), CGColor(gray: 1, alpha: 0)]
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray,
                                  locations: [0, 0.45, 1])!
        let centre = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre,
                                   endRadius: CGFloat(side / 2), options: [])
        return context.makeImage()!
    }()

    private static let sparkImage: CGImage = {
        let side = 8
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }()
}
