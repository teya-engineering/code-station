import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// A folded post keeps the board an overview: a long post takes no more room than its
// header and first lines until it is opened.
@MainActor
struct SwarmPostRowTests {
    private func height(of text: String, unfolded: Bool) -> CGFloat {
        let post = Swarm.Post(number: 1, from: "coordinator", to: ["shell"], text: text, date: .now)
        let row = NSHostingView(rootView: SwarmPostRow(post: post, viewer: "shell", isUnfolded: .constant(unfolded))
            .environment(TooltipPresenter())
            .frame(width: SwarmMetrics.boardWidth))
        row.layoutSubtreeIfNeeded()
        return row.fittingSize.height
    }

    private let brief = (1...12).map { "Line \($0) of a long brief that says what the worker owns and must not touch." }
        .joined(separator: "\n")

    @Test func aFoldedPostTakesTheRoomOfItsFirstLines() {
        let folded = height(of: brief, unfolded: false)
        #expect(folded < height(of: brief, unfolded: true) / 2)
        // However long the post, folded it takes the same room.
        #expect(folded == height(of: brief + "\n" + brief, unfolded: false))
    }

    @Test func aShortPostLooksTheSameFoldedOrOpen() {
        #expect(height(of: "Done: a42f4dd", unfolded: false) == height(of: "Done: a42f4dd", unfolded: true))
    }
}

// The notices sit above the feed, so however many are pinned they must leave the posts
// room to be read.
@MainActor
struct SwarmNoticesTests {
    private func height(of count: Int) -> CGFloat {
        let notices = (1...count).map {
            Swarm.Notice(number: $0, from: "fix-\($0)", text: "Running the full test suite in the parser package.",
                         date: .now, untilTurnEnds: $0.isMultiple(of: 2))
        }
        let strip = NSHostingView(rootView: SwarmNotices(notices: notices, faces: [:], isWorking: { _ in true },
                                                         takeDown: { _ in })
            .environment(TooltipPresenter())
            .frame(width: SwarmMetrics.boardWidth))
        strip.layoutSubtreeIfNeeded()
        return strip.fittingSize.height
    }

    @Test func manyNoticesScrollInsteadOfPushingTheFeedAway() {
        let one = height(of: 1)
        let many = height(of: 30)
        #expect(one > 0 && one < many)
        #expect(many <= ScrollCap.short + Space.xxxl * 2)
    }
}
