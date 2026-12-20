import AppKit
import Testing
@testable import MenuBarApp

@MainActor
struct StationSkyTests {
    @Test func birdsFlyByDayAndStarsComeOutAtNight() {
        let sky = StationSkyView(frame: NSRect(x: 0, y: 0, width: 1100, height: 367))
        sky.update(isNight: false, moving: false)
        #expect(sky.flockOpacity == 1)
        #expect(sky.starOpacity == 0)
        sky.update(isNight: true, moving: false)
        #expect(sky.flockOpacity == 0)
        #expect(sky.starOpacity == 1)
    }

    @Test func holdsStillUnderReduceMotion() {
        let sky = StationSkyView(frame: NSRect(x: 0, y: 0, width: 1100, height: 367))
        sky.update(isNight: false, moving: true)
        #expect(!sky.loops.isEmpty)
        sky.update(isNight: false, moving: false)
        #expect(sky.loops.isEmpty)
    }

    @Test func everyMarkSitsInsideThePainting() {
        for spot in StationSkyView.birdSpots + StationSkyView.starSpots + StationSkyView.glintSpots {
            #expect((0...1).contains(spot.x) && (0...1).contains(spot.y))
        }
        // The stars stay up in the sky and the glints stay low over the meadow.
        #expect(StationSkyView.starSpots.allSatisfy { $0.y < 0.5 })
        #expect(StationSkyView.glintSpots.allSatisfy { $0.y > 0.6 })
    }
}
