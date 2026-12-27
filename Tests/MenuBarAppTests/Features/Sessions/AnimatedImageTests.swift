import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MenuBarApp

@MainActor
struct AnimatedImageTests {
    @Test func readsEveryFrameWithItsTiming() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("fade.gif"), delays: [0.2, 0.6, 0.2], loopCount: 0)

        let thumbnail = try #require(ImageThumbnail.load(file, maxPixelSize: 640, animated: true))
        let frames = try #require(thumbnail.frames)

        #expect(frames.images.count == 3)
        #expect(abs(frames.duration - 1.0) < 0.001)
        #expect(frames.keyTimes.map(\.doubleValue).map { ($0 * 100).rounded() } == [0, 20, 80, 100])
        #expect(frames.loopCount == 0)
        #expect(thumbnail.image === frames.images[0])
    }

    @Test func keepsAStillWhenNoAnimationIsAskedFor() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("fade.gif"), delays: [0.1, 0.1], loopCount: 0)

        #expect(ImageThumbnail.load(file, maxPixelSize: 96)?.frames == nil)
    }

    @Test func aSingleFrameIsAStill() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("still.gif"), delays: [0.1], loopCount: 0)

        let thumbnail = try #require(ImageThumbnail.load(file, maxPixelSize: 640, animated: true))
        #expect(thumbnail.frames == nil)
    }

    // Browsers show a frame with a zero or near-zero delay for a tenth of a second.
    @Test func treatsATooShortDelayAsATenthOfASecond() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("fast.gif"), delays: [0, 0.01, 0.05], loopCount: 3)

        let frames = try #require(ImageThumbnail.load(file, maxPixelSize: 640, animated: true)?.frames)
        #expect(abs(frames.duration - 0.25) < 0.001)
        #expect(frames.loopCount == 3)
    }

    @Test func decodesALongAnimationSmallerToStayInBudget() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("long.gif"), delays: Array(repeating: 0.05, count: 60),
                                loopCount: 0, side: 800)

        let frames = try #require(ImageThumbnail.load(file, maxPixelSize: 1_440, animated: true)?.frames)
        let pixels = frames.images.reduce(0) { $0 + $1.width * $1.height }
        #expect(frames.images.count == 60)
        #expect(pixels <= ImageFrames.pixelBudget)
        #expect(frames.images[0].width < 800)
    }

    @Test func playsOnlyWhileInAWindowAndAskedTo() throws {
        let scratch = ScratchDirectory()
        let file = try writeGIF(scratch.path("fade.gif"), delays: [0.1, 0.1], loopCount: 0)
        let frames = try #require(ImageThumbnail.load(file, maxPixelSize: 640, animated: true)?.frames)

        let view = AnimatedImageLayerView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        view.show(frames, playing: true)
        #expect(!view.isPlaying)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        #expect(view.isPlaying)

        view.show(frames, playing: false)
        #expect(!view.isPlaying)
    }

    private func writeGIF(_ url: URL, delays: [Double], loopCount: Int, side: Int = 24) throws -> URL {
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, delays.count, nil))
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount],
        ] as CFDictionary)
        for (index, delay) in delays.enumerated() {
            let context = try #require(CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(gray: CGFloat(index % 2), alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay,
                ],
            ] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}
