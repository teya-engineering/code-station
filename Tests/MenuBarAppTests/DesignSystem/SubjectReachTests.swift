import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The line beside a page marks exactly what the action under the pointer takes. These
// hold where it stands for a part, a whole and a bubble, and which of two nested parts
// it marks.
@MainActor
struct SubjectReachTests {
    private let id = UUID()
    private let answer = CGRect(x: 24, y: 100, width: 600, height: 400)
    private let prose = CGRect(x: 24, y: 180, width: 600, height: 120)

    @Test func aPartIsSpannedInTheGutterOfItsWhole() {
        let code = CGRect(x: 44, y: 220, width: 580, height: 60)
        let line = SubjectReach.Target(source: id, tone: .quiet, wide: false, part: code, whole: answer)

        #expect(line.x == answer.minX - SubjectRail.gutter)
        #expect(line.top == code.minY)
        #expect(line.height == code.height)
    }

    @Test func aWideActionSpansTheWhole() {
        let line = SubjectReach.Target(source: id, tone: .accent, wide: true, part: prose, whole: answer)

        #expect(line.x == answer.minX - SubjectRail.gutter)
        #expect(line.top == answer.minY)
        #expect(line.height == answer.height)
    }

    @Test func aPartWithNoWholeStandsBesideItself() {
        let bubble = CGRect(x: 300, y: 20, width: 324, height: 60)
        let line = SubjectReach.Target(source: id, tone: .quiet, wide: false, part: bubble, whole: nil)

        #expect(line.x == bubble.minX - SubjectRail.gutter)
        #expect(line.top == bubble.minY)
        #expect(line.height == bubble.height)
    }

    @Test func aChangeOfToneKeepsTheSameReach() {
        let quiet = SubjectReach.Target(source: id, tone: .quiet, wide: false, part: prose, whole: answer)
        let accent = SubjectReach.Target(source: id, tone: .accent, wide: false, part: prose, whole: answer)
        let wide = SubjectReach.Target(source: id, tone: .accent, wide: true, part: prose, whole: answer)

        #expect(quiet.marksSame(as: accent))
        #expect(!accent.marksSame(as: wide))
    }

    @Test func eachToneHasItsOwnColour() {
        #expect(SubjectRail.Tone.quiet.colour == Theme.dotOff)
        #expect(SubjectRail.Tone.accent.colour == Theme.accent)
        #expect(SubjectRail.Tone.done.colour == Theme.addition)
    }

    // Laid out for real: the inner of two nested reaches is the one marked, a body
    // narrower than its row is what the line stands beside, and nothing is reported
    // while nothing is pointed at.
    @Test func theHostHearsOfTheInnermostReach() throws {
        let gutter = -SubjectRail.gutter
        #expect(try target(outer: .quiet, inner: nil) == .init(x: gutter, top: 10, height: 160))
        #expect(try target(outer: .quiet, inner: .accent) == .init(x: gutter, top: 50, height: 40))
        #expect(try target(outer: .accent, inner: nil, wide: true) == .init(x: gutter, top: 0, height: 180))
        #expect(try target(outer: nil, inner: nil) == nil)
        #expect(try target(outer: nil, inner: nil, bubble: .quiet) == .init(x: 160 + gutter, top: 180, height: 30))
        #expect(try target(outer: nil, inner: nil, bubble: nil) == nil)
    }

    private func target(outer: SubjectRail.Tone?, inner: SubjectRail.Tone?, wide: Bool = false,
                        bubble: SubjectRail.Tone? = nil) throws -> SubjectReachProbe.Line? {
        let probe = SubjectReachProbe()
        let page = VStack(alignment: .leading, spacing: 0) {
            // An answer: a whole, with a part that holds a smaller part.
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 10)
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 40)
                    Color.clear.frame(width: 200, height: 40)
                        .padding(.leading, 20)
                        .subjectReach(inner)
                    Color.clear.frame(height: 80)
                }
                .subjectReach(outer, wide: wide)
                Color.clear.frame(height: 10)
            }
            .subjectReachWhole()
            // A bubble at the trailing end of a row that tracks the pointer.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Color.clear.frame(width: 100, height: 30).subjectReachBody()
            }
            .subjectReach(bubble)
        }
        .frame(width: 260, height: 210)
        .probesSubjectReach(probe)
        .padding(40)

        let host = NSHostingView(rootView: page)
        host.frame = NSRect(x: 0, y: 0, width: 340, height: 290)
        host.layoutSubtreeIfNeeded()
        return probe.line
    }
}

// The line on screen: it arrives beside what is pointed at, moves on to the next part
// without going away, and leaves once nothing is pointed at.
@MainActor
struct SubjectReachRailTests {
    @Observable @MainActor
    final class Pointer {
        var first: SubjectRail.Tone?
        var second: SubjectRail.Tone?
    }

    @Test(arguments: [false, true])
    func theLineFollowsWhatIsPointedAt(reduceMotion: Bool) async throws {
        let pointer = Pointer()
        let page = VStack(spacing: 0) {
            Part(pointer: pointer, isFirst: true)
            Part(pointer: pointer, isFirst: false)
        }
        .subjectReachRail()
        .padding(40)
        .environment(\._accessibilityReduceMotion, reduceMotion)
        let host = NSHostingView(rootView: page)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 280),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.center()
        window.orderFrontRegardless()
        #expect(inked(host) == nil)

        pointer.first = .quiet
        #expect(await waitUntil { inked(host) == 40..<140 })

        // Straight on to the next part, with a colour of its own.
        pointer.first = nil
        pointer.second = .accent
        #expect(await waitUntil { inked(host) == 140..<240 })

        pointer.second = nil
        #expect(await waitUntil { inked(host) == nil })
    }

    private struct Part: View {
        let pointer: Pointer
        let isFirst: Bool

        var body: some View {
            Color.clear.frame(width: 200, height: 100)
                .subjectReach(isFirst ? pointer.first : pointer.second)
        }
    }

    // The rows of the gutter that hold ink, counted from the top of the page.
    private func inked(_ host: NSView) -> Range<Int>? {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / host.bounds.height
        let column = Int((40 - SubjectRail.gutter + SubjectRail.width / 2) * scale)
        let rows = (0..<Int(host.bounds.height)).filter { row in
            let pixel = Int((CGFloat(row) + 0.5) * scale)
            return (bitmap.colorAt(x: column, y: pixel)?.alphaComponent ?? 0) > 0.5
        }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first..<last + 1
    }
}

// What the hover card on a block of the transcript asks the line to say.
struct CopyCardReachTests {
    @Test func noCardMeansNoLine() {
        #expect(CopyCardReach(shown: false, on: nil, copied: false) == nil)
        #expect(CopyCardReach(shown: false, on: .copy, copied: true) == nil)
    }

    @Test func overTheBlockTheLineIsQuiet() throws {
        let reach = try #require(CopyCardReach(shown: true, on: nil, copied: false))
        #expect(reach.tone == .quiet)
        #expect(!reach.wide)
    }

    @Test func onCopyTheLineTakesTheAccentAndKeepsItsSpan() throws {
        let reach = try #require(CopyCardReach(shown: true, on: .copy, copied: false))
        #expect(reach.tone == .accent)
        #expect(!reach.wide)
    }

    @Test func aCopyTurnsTheLineGreenWhereverThePointerRestsOnTheBlock() throws {
        for action in [CopyCardReach.Action.copy, nil] {
            let reach = try #require(CopyCardReach(shown: true, on: action, copied: true))
            #expect(reach.tone == .done)
            #expect(!reach.wide)
        }
    }

    @Test func onSecondOpinionTheLineGrowsToTheWholeAnswer() throws {
        let reach = try #require(CopyCardReach(shown: true, on: .opinion, copied: false))
        #expect(reach.tone == .accent)
        #expect(reach.wide)
    }

    // A copy took one block, so green must not spread over the whole answer.
    @Test func secondOpinionWinsOverACopyJustMade() throws {
        let reach = try #require(CopyCardReach(shown: true, on: .opinion, copied: true))
        #expect(reach.tone == .accent)
        #expect(reach.wide)
    }
}
