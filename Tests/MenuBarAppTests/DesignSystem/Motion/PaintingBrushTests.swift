import AppKit
import Testing
@testable import MenuBarApp

@MainActor
struct PaintingBrushTests {
    @Test func theBrushPaintsOnlyWhileItMoves() {
        let brush = PaintingBrushView(frame: NSRect(origin: .zero, size: PaintingBrushView.size))
        brush.update(ink: .black, paint: .black, moving: true)
        #expect(brush.loops == ["paint", "paint"])

        brush.update(ink: .black, paint: .black, moving: false)
        #expect(brush.loops.isEmpty)
    }

    // The brush and the stroke are keyed to the same moments, so the tip is on the wet
    // end of the stroke for as long as it grows.
    @Test func theTipStaysOnTheWetEndOfTheStroke() throws {
        let brush = PaintingBrushView(frame: NSRect(origin: .zero, size: PaintingBrushView.size))
        brush.update(ink: .black, paint: .black, moving: true)
        let sheet = try #require(brush.layer?.sublayers?.first)
        let stroke = try #require(sheet.sublayers?.first as? CAShapeLayer)
        let glyph = try #require(sheet.sublayers?.last)
        let mark = try #require(stroke.animation(forKey: "paint") as? CAAnimationGroup)
        let hand = try #require(glyph.animation(forKey: "paint") as? CAAnimationGroup)
        let draw = try #require(mark.animations?.first as? CAKeyframeAnimation)
        let move = try #require(hand.animations?.first as? CAKeyframeAnimation)
        let lengths = try #require(draw.values as? [Double])
        let drawTimes = try #require(draw.keyTimes)
        let moveTimes = try #require(move.keyTimes)
        let points = try #require(move.values as? [NSValue]).map(\.pointValue)
        let path = try #require(stroke.path)

        let growing = drawTimes.indices.filter { lengths[$0] > 0 && lengths[$0] < 1 }
        #expect(growing.count > 4)
        for index in growing {
            let at = try #require(moveTimes.firstIndex(of: drawTimes[index]))
            let wetEnd = try #require(path.copy(strokingWithWidth: 1.5, lineCap: .round,
                                                lineJoin: .round, miterLimit: 1) as CGPath?)
            #expect(wetEnd.contains(points[at]))
        }
    }
}
