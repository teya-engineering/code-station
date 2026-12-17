import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct SidebarAutoscrollTests {

    private let band = SidebarAutoscroll.band
    private let fastest = SidebarAutoscroll.fastest

    @Test func theMiddleOfTheListStaysStill() {
        #expect(SidebarAutoscroll.step(at: 300, height: 600) == 0)
        #expect(SidebarAutoscroll.step(at: band, height: 600) == 0)
        #expect(SidebarAutoscroll.step(at: 600 - band, height: 600) == 0)
    }

    @Test func nearTheTopItScrollsUpFasterTheDeeperThePointer() {
        let shallow = SidebarAutoscroll.step(at: band * 0.75, height: 600)
        let deep = SidebarAutoscroll.step(at: band * 0.25, height: 600)
        #expect(shallow < 0)
        #expect(deep < shallow)
        #expect(SidebarAutoscroll.step(at: 0, height: 600) == -fastest)
    }

    @Test func nearTheBottomItScrollsDown() {
        #expect(SidebarAutoscroll.step(at: 600 - band / 2, height: 600) == fastest / 2)
        #expect(SidebarAutoscroll.step(at: 600, height: 600) == fastest)
    }

    @Test func justOutsideTheListKeepsTheFastestPaceAndFartherAwayStops() {
        #expect(SidebarAutoscroll.step(at: -band / 2, height: 600) == -fastest)
        #expect(SidebarAutoscroll.step(at: 600 + band / 2, height: 600) == fastest)
        #expect(SidebarAutoscroll.step(at: -band - 1, height: 600) == 0)
        #expect(SidebarAutoscroll.step(at: 600 + band + 1, height: 600) == 0)
    }

    @Test func aListTooShortForTwoBandsNeverScrolls() {
        #expect(SidebarAutoscroll.step(at: 0, height: band * 2) == 0)
    }
}
