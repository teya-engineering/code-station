import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A disclosure chevron answers the pointer with a lean, a seat and slips under its
// tile. These hold what that answer has to keep true: the lean stands down after a
// click and comes back with the pointer, the slips say the sessions that matter most,
// and nothing drawn for the hover takes any room in the row.
@MainActor
struct DisclosureHoverTests {
    @Test func theChevronLeansWhileThePointerIsOnIt() {
        var arming = DisclosureArming()
        #expect(!arming.pointed && !arming.armed)

        arming.track(true)
        #expect(arming.pointed && arming.armed)

        arming.track(false)
        #expect(!arming.pointed && !arming.armed)
    }

    // After a click the chevron rests on its true angle. The click itself can nudge the
    // pointer, so a move only brings the lean back once the swing is over.
    @Test func theLeanStandsDownAfterAClickUntilThePointerMoves() {
        let click = Date(timeIntervalSinceReferenceDate: 1_000)
        var arming = DisclosureArming()
        arming.track(true, at: click)
        arming.clicked(at: click)
        #expect(arming.pointed && !arming.armed)

        arming.track(true, at: click.addingTimeInterval(Motion.controlDuration / 2))
        #expect(!arming.armed)

        arming.track(true, at: click.addingTimeInterval(Motion.controlDuration))
        #expect(arming.armed)
    }

    @Test func leavingAndComingBackLeansAtOnce() {
        let click = Date(timeIntervalSinceReferenceDate: 1_000)
        var arming = DisclosureArming()
        arming.track(true, at: click)
        arming.clicked(at: click)
        arming.track(false, at: click)
        arming.track(true, at: click)
        #expect(arming.armed)
    }

    // A click from the keyboard has no pointer to lean for.
    @Test func aClickWithoutThePointerNeverLeans() {
        let click = Date(timeIntervalSinceReferenceDate: 1_000)
        var arming = DisclosureArming()
        arming.clicked(at: click)
        arming.moved(at: click.addingTimeInterval(1))
        #expect(!arming.pointed && !arming.armed)
    }

    @Test func slipsPutTheSessionsThatNeedSomeoneFirst() {
        #expect(DisclosureSlip.slips(needsYou: 0, working: 0, total: 0).isEmpty)
        #expect(DisclosureSlip.slips(needsYou: 0, working: 0, total: 1) == [.resting])
        #expect(DisclosureSlip.slips(needsYou: 1, working: 1, total: 4)
                == [.needsYou, .working, .resting])
        #expect(DisclosureSlip.slips(needsYou: 0, working: 2, total: 2) == [.working, .working])
    }

    @Test func slipsNeverPassTheirLimitOrTheSessionCount() {
        #expect(DisclosureSlip.slips(needsYou: 5, working: 5, total: 9)
                == [.needsYou, .needsYou, .needsYou])
        #expect(DisclosureSlip.slips(needsYou: 2, working: 4, total: 9)
                == [.needsYou, .needsYou, .working])
        // Counts read a moment apart can disagree. The slips still never outnumber
        // the sessions.
        #expect(DisclosureSlip.slips(needsYou: 3, working: 3, total: 1) == [.needsYou])
        #expect(DisclosureSlip.slips(needsYou: -1, working: -1, total: 2) == [.resting, .resting])
    }

    @Test func everySlipHasItsSizeAndStrength() {
        #expect(DisclosureMetrics.slipHeights.count == DisclosureMetrics.slipLimit)
        #expect(DisclosureMetrics.slipStrengths.count == DisclosureMetrics.slipLimit)
        #expect(DisclosureMetrics.slipHeights.allSatisfy { $0 <= DisclosureMetrics.slipStrip })
    }

    @Test func cardsFurtherDownGatherFurtherUpToALimit() {
        #expect(DisclosureMetrics.gather(row: 0) == 2)
        #expect(DisclosureMetrics.gather(row: 1) == 3)
        #expect(DisclosureMetrics.gather(row: 3) == 5)
        #expect(DisclosureMetrics.gather(row: 40) == 5)
    }

    // The seat is wider than its slot and the slips hang below the tile. Both are drawn
    // outside the layout, so pointing at the chevron never moves a row.
    @Test func theSlipsTakeNoRoomUnderTheTile() throws {
        func size(armed: Bool, expanded: Bool) throws -> CGSize {
            let renderer = ImageRenderer(content:
                Color.gray.frame(width: 26, height: 26)
                    .disclosureSlips([.needsYou, .working, .resting], tint: Theme.workspaceTint,
                                     armed: armed, expanded: expanded)
                    .fixedSize())
            renderer.scale = 1
            let image = try #require(renderer.cgImage, "the tile did not render")
            return CGSize(width: image.width, height: image.height)
        }
        let rest = try size(armed: false, expanded: false)
        #expect(rest == CGSize(width: 26, height: 26))
        #expect(try size(armed: true, expanded: false) == rest)
        #expect(try size(armed: false, expanded: true) == rest)
    }

    @Test func theSeatTakesNoRoomBeyondItsSlot() throws {
        func size(lit: Bool) throws -> CGSize {
            let renderer = ImageRenderer(content:
                Button {} label: {
                    Color.clear.frame(width: DisclosureMetrics.slotWidth,
                                      height: DisclosureMetrics.slotHeight)
                }
                .buttonStyle(DisclosureButtonStyle(expanded: false, tint: Theme.workspaceTint,
                                                   lit: lit, floods: lit, leaning: lit))
                .fixedSize())
            renderer.scale = 1
            let image = try #require(renderer.cgImage, "the chevron did not render")
            return CGSize(width: image.width, height: image.height)
        }
        let slot = CGSize(width: DisclosureMetrics.slotWidth, height: DisclosureMetrics.slotHeight)
        #expect(try size(lit: false) == slot)
        #expect(try size(lit: true) == slot)
    }
}
