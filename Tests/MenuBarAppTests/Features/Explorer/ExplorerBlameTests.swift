import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct ExplorerBlameTests {
    @Test func blameIsPerFileFollowsEditsAndIsForgottenWithItsTab() async throws {
        let repo = try GitRepo()
        try repo.write("notes.txt", "one\ntwo\nthree\n")
        try repo.commit("Add notes")
        let file = repo.url.appendingPathComponent("notes.txt")
        let blame = ExplorerBlame()

        #expect(blame.column(for: file.path) == nil)
        blame.show(file.path)
        #expect(blame.column(for: file.path)?.runs.isEmpty == true)
        #expect(await blame.read(file, draft: "one\ntwo\nthree\n") == nil)

        let column = try #require(blame.column(for: file.path))
        #expect(column.landings == 1)
        #expect(column.runs.map(\.lines) == [0..<3])
        #expect(column.runs.first?.kind == .commit(step: 0))
        #expect(column.runs.first?.key == repo.head)
        #expect(column.runs.first?.date == CommitAge.day(Date()))
        #expect(column.runs.first?.spoken.hasPrefix("Lines 1 to 3, ") == true)
        #expect(blame.summary(for: file.path) == "1 commit by one person")
        #expect(blame.commit(repo.head, in: file.path)?.summary == "Add notes")

        // A line turns to not committed as it is typed, before anything is saved.
        blame.follow("one\ntwo!\nthree\n", of: file.path)
        #expect(blame.runs.map(\.mark) == [.commit(repo.head), .uncommitted, .commit(repo.head)])
        #expect(blame.column(for: file.path)?.runs[1].date == "Not committed")
        #expect(blame.column(for: file.path)?.runs[1].spoken == "Line 2, not committed yet")

        // Reading again is a refresh, so the arrival does not play twice.
        #expect(await blame.read(file, draft: "one\ntwo\nthree\n") == nil)
        #expect(blame.column(for: file.path)?.landings == 1)

        blame.forget(file.path)
        #expect(!blame.isShown(file.path))
        #expect(blame.column(for: file.path) == nil)
    }

    @Test func aNewFileSaysSoAndAPlainFolderTurnsBlameOff() async throws {
        let repo = try GitRepo()
        try repo.write("fresh.txt", "one\ntwo\n")
        let fresh = repo.url.appendingPathComponent("fresh.txt")
        let blame = ExplorerBlame()
        blame.show(fresh.path)
        #expect(await blame.read(fresh, draft: "one\ntwo\n") == nil)
        #expect(blame.column(for: fresh.path)?.runs.map(\.kind) == [.newFile])
        #expect(blame.column(for: fresh.path)?.runs.first?.date == "New file")
        #expect(blame.summary(for: fresh.path) == "No commits yet")

        let scratch = ScratchDirectory(prefix: "blame-plain")
        let plain = scratch.url.appendingPathComponent("plain.txt")
        try "one\n".write(to: plain, atomically: true, encoding: .utf8)
        blame.show(plain.path)
        #expect(await blame.read(plain, draft: "one\n") == "plain.txt is not in a git repository.")
        #expect(!blame.isShown(plain.path))
    }

    @Test func aFoldersRowsWearTheirLastChangeUntilItIsSwitchedOff() async throws {
        let repo = try GitRepo()
        try repo.write("app/main.swift", "print(1)\n")
        try repo.commit("Add main")
        try repo.write("app/draft.swift", "// new\n")
        try repo.write("app/ignored.log", "noise\n")
        let folder = repo.url.appendingPathComponent("app")
        let rows = ["main.swift", "draft.swift", "ignored.log"].map { folder.appendingPathComponent($0) }
        let blame = ExplorerBlame()

        await blame.showLastChanges(in: folder.path, rows: rows) { $0.hasSuffix("draft.swift") }
        #expect(blame.showsLastChanges(in: folder.path))
        guard case .commit(let commit) = blame.lastChange(of: rows[0].path) else {
            Issue.record("the committed file has a last change")
            return
        }
        #expect(commit.summary == "Add main")
        #expect(blame.lastChange(of: rows[1].path) == .new)
        #expect(blame.lastChange(of: rows[2].path) == nil)
        #expect(blame.lastChangeTurn(of: rows[1].path) == 1)

        blame.hideLastChanges(in: folder.path)
        #expect(blame.lastChange(of: rows[0].path) == nil)
    }

    @Test func agesAndInitialsAreSaidInFewWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }
        #expect(CommitAge.words(since: ago(0.2), now: now) == "today")
        #expect(CommitAge.words(since: ago(1), now: now) == "1 day ago")
        #expect(CommitAge.words(since: ago(5), now: now) == "5 days ago")
        #expect(CommitAge.words(since: ago(21), now: now) == "3 weeks ago")
        #expect(CommitAge.words(since: ago(69), now: now) == "2 months ago")
        #expect(CommitAge.words(since: ago(800), now: now) == "2 years ago")
        #expect([5, 21, 69, 800].map { CommitAge.short(since: ago($0), now: now) } == ["5d", "3w", "2mo", "2y"])

        #expect(AuthorTile.initials(of: "Marta Figueiredo") == "MF")
        #expect(AuthorTile.initials(of: "Bartholomew Vandersloot-Okonkwo") == "BO")
        #expect(AuthorTile.initials(of: "renovate[bot]") == "re")
        #expect(AuthorTile.initials(of: "") == "?")
    }
}

// The column is drawn by AppKit beside the text, so these stand a real pane up offscreen
// and read back where it put things.
@MainActor
struct BlameColumnTests {
    @MainActor
    private final class Pane {
        let view: CodeEditorPane
        let coordinator: CodeEditorView.Coordinator
        let window: NSWindow
        private let text: String

        init(_ text: String) {
            self.text = text
            coordinator = CodeEditorView.Coordinator(editor(text, blame: nil))
            view = coordinator.makePane()
            view.frame = NSRect(x: 0, y: 0, width: 800, height: 300)
            window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(view)
            view.layoutSubtreeIfNeeded()
            apply(nil)
        }

        func apply(_ blame: BlameColumnModel?, jump: BlameJump? = nil) {
            var editor = editor(text, blame: blame)
            editor.blameJump = jump
            // Motion is off, so the column is at its width as soon as it is asked for.
            coordinator.reduceMotion = true
            coordinator.apply(editor)
            view.layoutSubtreeIfNeeded()
            view.blameColumn.refresh()
        }

        func scroll(to y: CGFloat) {
            view.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            view.scrollView.reflectScrolledClipView(view.scrollView.contentView)
            view.blameColumn.scrolled()
        }

        func close() {
            CodeEditorView.dismantleNSView(view, coordinator: coordinator)
            window.close()
            window.contentView = nil
        }

        var textView: NSTextView { view.scrollView.documentView as! NSTextView }
    }

    private static func editor(_ text: String, blame: BlameColumnModel?) -> CodeEditorView {
        var editor = CodeEditorView(documentID: "pane.swift", text: .constant(text), language: .swift,
                                    matches: [], currentMatch: nil)
        editor.blame = blame
        return editor
    }

    private func run(_ lines: Range<Int>, key: String = "a") -> BlameColumnModel.Run {
        .init(key: key, kind: .commit(step: 1), lines: lines, date: "11 Dec 2026", author: "Carvalho",
              spoken: "Lines \(lines.lowerBound + 1) to \(lines.upperBound)")
    }

    @Test func theColumnOpensBesideTheNumbersWithoutMovingTheCaretOrTheScroll() {
        let pane = Pane(String(repeating: "let a = 1\n", count: 400))
        defer { pane.close() }
        pane.textView.setSelectedRange(NSRange(location: 25, length: 0))
        pane.scroll(to: 743)
        let gutterBefore = pane.view.gutter.frame.minX
        #expect(pane.view.blameColumn.frame.width == 0)
        #expect(!pane.view.blameIsShown)

        pane.apply(BlameColumnModel(runs: [run(0..<400)], landings: 1))
        #expect(pane.view.blameColumn.frame.width == BlameMetrics.column)
        #expect(pane.view.gutter.frame.minX == gutterBefore + BlameMetrics.column)
        #expect(pane.view.scrollView.frame.minX == BlameMetrics.column)
        #expect(pane.view.scrollView.contentView.bounds.minY == 743)
        #expect(pane.textView.selectedRange() == NSRange(location: 25, length: 0))

        pane.apply(nil)
        #expect(pane.view.blameColumn.frame.width == 0)
        #expect(pane.view.scrollView.contentView.bounds.minY == 743)
    }

    @Test func everyRunSitsOnItsOwnLines() throws {
        let pane = Pane("one\ntwo\nthree\nfour\nfive\nsix\n")
        defer { pane.close() }
        pane.apply(BlameColumnModel(runs: [run(0..<2, key: "a"), run(2..<3, key: "b"), run(3..<6, key: "a")]))

        let labels = pane.view.gutter.visibleLabels()
        let column = pane.view.blameColumn
        for (number, lines) in [0..<2, 2..<3, 3..<6].enumerated() {
            let placed = try #require(column.placement(ofRun: number))
            let first = labels[lines.lowerBound]
            let last = labels[lines.upperBound - 1]
            #expect(placed.label.minY == first.y)
            #expect(placed.label.height == first.height)
            #expect(placed.rail.minY == first.y + BlameMetrics.railInset)
            #expect(placed.rail.maxY == last.y + last.height - BlameMetrics.railInset)
            #expect(placed.rail.width == BlameMetrics.rail)
        }
    }

    @Test func aLabelStaysAtTheTopWhileItsRunScrollsPast() throws {
        let pane = Pane(String(repeating: "let a = 1\n", count: 400))
        defer { pane.close() }
        pane.apply(BlameColumnModel(runs: [run(0..<100, key: "a"), run(100..<400, key: "b")]))
        let column = pane.view.blameColumn
        let lineHeight = try #require(column.placement(ofRun: 0)).label.height

        pane.scroll(to: lineHeight * 40)
        #expect(try #require(column.placement(ofRun: 0)).label.minY == 0)
        // The second run is below the pane, so nothing is kept for it.
        #expect(column.placement(ofRun: 1) == nil)

        // The last line of a run carries its label out of the pane.
        pane.scroll(to: lineHeight * 99.5 + CodeEditorStyle.inset.height)
        let leaving = try #require(column.placement(ofRun: 0)).label
        let arriving = try #require(column.placement(ofRun: 1)).label
        #expect(leaving.maxY == arriving.minY)
        #expect(leaving.minY < 0)

        pane.scroll(to: lineHeight * 200)
        #expect(column.placement(ofRun: 0) == nil)
        #expect(try #require(column.placement(ofRun: 1)).label.minY == 0)
    }

    @Test func aJumpBringsItsLinesIntoSightAndLeavesTheCaretAlone() {
        let pane = Pane(String(repeating: "let a = 1\n", count: 400))
        defer { pane.close() }
        let model = BlameColumnModel(runs: [run(0..<400)])
        pane.apply(model)
        pane.textView.setSelectedRange(NSRange(location: 3, length: 0))

        pane.apply(model, jump: BlameJump(lines: 300..<304, token: 1))
        let clip = pane.view.scrollView.contentView.bounds
        let lineHeight = CodeEditorStyle.lineHeight
        #expect(clip.minY > lineHeight * 280)
        #expect(clip.minY < lineHeight * 300)
        #expect(pane.textView.selectedRange() == NSRange(location: 3, length: 0))
    }

    @Test func theColumnIsReadOutRunByRun() {
        let pane = Pane("one\ntwo\nthree\n")
        defer { pane.close() }
        pane.apply(BlameColumnModel(runs: [run(0..<2, key: "a"), run(2..<3, key: "b")]))

        let children = pane.view.blameColumn.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        #expect(children.map { $0.accessibilityLabel() } == ["Lines 1 to 2", "Lines 3 to 3"])
        #expect(pane.view.blameColumn.accessibilityLabel() == "Blame")
    }
}
