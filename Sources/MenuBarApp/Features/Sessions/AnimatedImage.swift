import AppKit
import ImageIO
import QuartzCore
import SwiftUI

// The frames of a moving picture, such as a GIF, an animated PNG or WebP, decoded at a
// bounded size together with how long each one shows.
struct ImageFrames: @unchecked Sendable {
    let images: [CGImage]
    // When each frame starts, as a share of one pass, closed by a final 1. Core Animation
    // wants one more key time than frames when it steps between them.
    let keyTimes: [NSNumber]
    let duration: CFTimeInterval
    // How many passes to play. Zero means forever, as the file formats write it.
    let loopCount: Int

    // Every frame is held in memory, so a long or large animation is decoded smaller
    // rather than taking hundreds of megabytes for one picture in a transcript.
    nonisolated static let pixelBudget = 16_000_000
    nonisolated static let maximumFrames = 600
    nonisolated private static let smallestSide = 160

    // Browsers treat a delay this short as a mistake in the file and show the frame for a
    // tenth of a second, so a GIF plays here at the speed it plays everywhere else.
    nonisolated static let shortestDelay: CFTimeInterval = 0.011
    nonisolated static let fallbackDelay: CFTimeInterval = 0.1

    nonisolated static func load(_ source: CGImageSource, maxPixelSize: Int) -> ImageFrames? {
        let count = min(CGImageSourceGetCount(source), maximumFrames)
        guard count > 1 else { return nil }

        var pixelSize = maxPixelSize
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 {
            let longest = Double(max(width, height))
            let shown = min(longest, Double(maxPixelSize))
            let area = shown * shown * Double(min(width, height)) / longest
            let fitting = shown * (Double(pixelBudget) / (area * Double(count))).squareRoot()
            pixelSize = max(smallestSide, min(maxPixelSize, Int(fitting)))
        }

        var images: [CGImage] = []
        var delays: [CFTimeInterval] = []
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ] as CFDictionary
        for index in 0..<count {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) else { continue }
            images.append(image)
            delays.append(delay(source, at: index))
        }
        guard images.count > 1 else { return nil }

        let duration = delays.reduce(0, +)
        var keyTimes: [NSNumber] = []
        var elapsed: CFTimeInterval = 0
        for delay in delays {
            keyTimes.append(NSNumber(value: elapsed / duration))
            elapsed += delay
        }
        keyTimes.append(1)
        return ImageFrames(images: images, keyTimes: keyTimes, duration: duration, loopCount: loopCount(source))
    }

    nonisolated static func delay(_ source: CGImageSource, at index: Int) -> CFTimeInterval {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        else { return fallbackDelay }
        for (container, unclamped, clamped) in delayKeys {
            guard let values = properties[container] as? [CFString: Any] else { continue }
            let delay = (values[unclamped] as? Double).flatMap { $0 > 0 ? $0 : nil }
                ?? (values[clamped] as? Double) ?? 0
            return delay < shortestDelay ? fallbackDelay : delay
        }
        return fallbackDelay
    }

    nonisolated private static func loopCount(_ source: CGImageSource) -> Int {
        guard let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else { return 0 }
        for (container, key) in loopKeys {
            if let values = properties[container] as? [CFString: Any], let count = values[key] as? Int {
                return max(0, count)
            }
        }
        return 0
    }

    nonisolated private static var delayKeys: [(CFString, CFString, CFString)] {[
        (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
        (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
        (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
    ]}

    nonisolated private static var loopKeys: [(CFString, CFString)] {[
        (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFLoopCount),
        (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGLoopCount),
        (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPLoopCount),
        (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSLoopCount),
    ]}
}

// Plays the frames with Core Animation, so a looping GIF costs the app nothing between
// frames and SwiftUI never lays the window out again for one. With `playing` off it holds
// the first frame. It is an AppKit view, so it must never sit under a scale or rotation.
struct AnimatedImageView: NSViewRepresentable {
    let frames: ImageFrames
    var playing = true

    func makeNSView(context: Context) -> AnimatedImageLayerView { AnimatedImageLayerView() }

    func updateNSView(_ view: AnimatedImageLayerView, context: Context) {
        view.show(frames, playing: playing)
    }
}

final class AnimatedImageLayerView: LoopLayerView {
    private let picture = CALayer()
    private var frames: ImageFrames?
    private var playing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        picture.contentsGravity = .resizeAspect
        layer?.addSublayer(picture)
    }

    var isPlaying: Bool { picture.animation(forKey: Self.key) != nil }

    func show(_ frames: ImageFrames, playing: Bool) {
        let sameFrames = self.frames.map { $0.images.first === frames.images.first && $0.images.count == frames.images.count } ?? false
        guard !sameFrames || playing != self.playing else { return }
        self.frames = frames
        self.playing = playing
        LayerLoop.still { picture.contents = frames.images.first }
        restartLoops()
    }

    override func layoutLayers() {
        picture.frame = bounds
    }

    // Starts from the first frame each time the view comes back, the way a browser plays a
    // GIF that scrolls into view, rather than joining a shared beat.
    override func restartLoops() {
        picture.removeAnimation(forKey: Self.key)
        guard playing, window != nil, let frames else { return }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames.images
        animation.keyTimes = frames.keyTimes
        animation.calculationMode = .discrete
        animation.duration = frames.duration
        animation.repeatCount = frames.loopCount == 0 ? .infinity : Float(frames.loopCount)
        // A GIF that plays a set number of times rests on its last frame, as browsers do.
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = false
        picture.add(animation, forKey: Self.key)
    }

    private static let key = "frames"
}

// A picture read into memory, such as a file opened in a preview. The still image shows
// at once, and the frames take its place once they are decoded, if there are any. The
// user opened it on purpose, so it plays even under Reduce Motion.
struct DataPicture: View {
    let data: Data
    let still: NSImage

    @State private var frames: ImageFrames?

    var body: some View {
        Group {
            if let frames {
                AnimatedImageView(frames: frames)
                    .aspectRatio(still.size.width / max(1, still.size.height), contentMode: .fit)
            } else {
                Image(nsImage: still)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
        }
        .task(id: data) {
            let data = data
            let loaded = await Task.detached(priority: .userInitiated) { () -> ImageFrames? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return ImageFrames.load(source, maxPixelSize: 1_440)
            }.value
            guard !Task.isCancelled else { return }
            frames = loaded
        }
    }
}
