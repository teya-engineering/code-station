import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The `@` file menu in a Claude prompt: which word at the caret counts as a mention, what
// it matches, what goes into the prompt when a file is picked, and which finished
// mentions the field marks.
@MainActor
struct FileMentionTests {
    private func index(_ files: [String], beside: [String: [String]] = [:]) -> FileMentionIndex {
        let extra = beside.keys.sorted()
        return FileMentionIndex.build(roots: ["/repo"] + extra,
                                      listing: [files] + extra.map { beside[$0] ?? [] })
    }

    @Test func aMentionIsTheWordAtTheCaretStartingWithAnAt() {
        let text = "look at @Comp"
        let query = FileMention.typed(in: text, caret: 13)
        #expect(query == FileMentionQuery(range: NSRange(location: 8, length: 5), text: "Comp"))
        #expect(FileMention.typed(in: "@", caret: 1)?.text == "")
        #expect(FileMention.typed(in: "see @Sources/App", caret: 16)?.text == "Sources/App")
    }

    @Test func anAddressAFinishedWordOrAQuoteIsNotAMention() {
        #expect(FileMention.typed(in: "mail me@host", caret: 12) == nil)
        // The caret back inside an old mention, or before it.
        #expect(FileMention.typed(in: "@Composer.swift now", caret: 5) == nil)
        #expect(FileMention.typed(in: "@Composer.swift now", caret: 0) == nil)
        // Already past it.
        #expect(FileMention.typed(in: "@Composer.swift ", caret: 16) == nil)
        #expect(FileMention.typed(in: "@\"my no", caret: 7) == nil)
        #expect(FileMention.typed(in: "", caret: 0) == nil)
    }

    @Test func aPathWithASpaceIsWrittenInQuotes() {
        #expect(FileMention.written("Sources/App.swift") == "@Sources/App.swift")
        #expect(FileMention.written("docs/my notes.md") == "@\"docs/my notes.md\"")
    }

    @Test func theNameItselfComesFirstThenNamesStartingWithIt() {
        let index = index(["Sources/Composer.swift", "Sources/ComposerField.swift",
                           "Tests/SlashComposerTests.swift", "Composer/readme.md"])
        let paths = FileMention.matches("composer", in: index).map(\.path)
        #expect(paths.first == "Composer/")
        #expect(Array(paths.prefix(4)) == ["Composer/", "Sources/Composer.swift",
                                           "Sources/ComposerField.swift",
                                           "Tests/SlashComposerTests.swift"])
        #expect(FileMention.matches("cmpsr", in: index).map(\.path).contains("Sources/Composer.swift"))
        #expect(FileMention.matches("zzz", in: index).isEmpty)
    }

    @Test func aQueryWithASlashIsMatchedAgainstThePath() {
        let index = index(["Sources/App/Main.swift", "Tests/App/MainTests.swift", "Main.swift"])
        let paths = FileMention.matches("sources/a", in: index).map(\.path)
        #expect(paths.first == "Sources/App/")
        #expect(paths.contains("Sources/App/Main.swift"))
        #expect(!paths.contains("Main.swift"))
    }

    @Test func aPickedFolderOffersWhatIsInsideItRatherThanItself() {
        let index = index(["Sources/App/Main.swift", "Sources/Composer.swift", "Package.swift"])
        let paths = FileMention.matches("sources/", in: index).map(\.path)
        #expect(!paths.contains("Sources/"))
        #expect(paths.first == "Sources/App/")
        #expect(paths.contains("Sources/Composer.swift"))
    }

    @Test func aPickedFolderBesideTheSessionOffersWhatIsInsideIt() {
        let index = index(["App.swift"], beside: ["/other/Shared": ["Lib/Util.swift", "Lib/Deep/More.swift"]])
        let paths = FileMention.matches("/other/Shared/Lib/", in: index).map(\.path)
        #expect(!paths.contains("/other/Shared/Lib/"))
        #expect(paths.first == "/other/Shared/Lib/Deep/")
        #expect(paths.contains("/other/Shared/Lib/Util.swift"))
    }

    // Return sends a prompt ending in a word such as `@dan` unless a file plainly starts
    // with it.
    @Test func onlyAMatchStartingWithWhatWasTypedIsClose() throws {
        let index = index(["Sources/Composer.swift", "docs/standup.md", "Sources/App/Main.swift"])
        let composer = try #require(FileMention.matches("compo", in: index).first)
        #expect(FileMention.isClose(composer, to: "compo"))
        let loose = try #require(FileMention.matches("stp", in: index).first)
        #expect(!FileMention.isClose(loose, to: "stp"))
        let inside = try #require(FileMention.matches("andu", in: index).first)
        #expect(!FileMention.isClose(inside, to: "andu"))
        let byPath = try #require(FileMention.matches("app/ma", in: index).first)
        #expect(FileMention.isClose(byPath, to: "app/ma"))
        #expect(!FileMention.isClose(composer, to: ""))
    }

    @Test func aPathHoldingAQuoteIsLeftOut() {
        let index = index(["say \"hi\".md", "Sources/App.swift"])
        #expect(!index.entries.contains { $0.candidate.path.contains("\"") })
        #expect(index.known.contains("Sources/App.swift"))
    }

    @Test func entriesKeptUnderTheLimitAreTheSameEachTime() {
        let files = (0..<200).map { "Folder\($0)/File.swift" }
        let first = FileMentionIndex.build(roots: ["/repo"], listing: [files]).entries.map(\.candidate.path)
        let second = FileMentionIndex.build(roots: ["/repo"], listing: [files]).entries.map(\.candidate.path)
        #expect(first == second)
    }

    @Test func nothingTypedOffersTheTopOfTheFolderWithFoldersFirst() {
        let index = index(["README.md", "Sources/App.swift", "Package.swift", "Sources/Deep/File.swift"])
        #expect(FileMention.matches("", in: index).map(\.path) == ["Sources/", "Package.swift", "README.md"])
    }

    @Test func aFolderBesideTheSessionIsWrittenInFull() {
        let index = index(["App.swift"], beside: ["/other/Shared": ["Lib/Util.swift"]])
        let found = FileMention.matches("util", in: index)
        #expect(found.first?.path == "/other/Shared/Lib/Util.swift")
        #expect(found.first?.folder == "Shared/Lib")
        // Its whole path is not something the person typed, so it does not match by it.
        #expect(FileMention.matches("other", in: index).isEmpty)
        #expect(index.known.contains("/other/Shared/Lib/"))
    }

    @Test func onlyMentionsOfKnownFilesAreMarked() {
        let known: Set<String> = ["Sources/App.swift", "docs/my notes.md", "Sources/", "Sources"]
        let text = "see @Sources/App.swift, @nope.swift, me@Sources and @\"docs/my notes.md\" in @Sources"
        let marked = FileMention.highlightedRanges(in: text, known: known)
            .map { (text as NSString).substring(with: $0) }
        #expect(marked == ["@Sources/App.swift", "@\"docs/my notes.md\"", "@Sources"])
    }

    @Test func gitLeavesIgnoredFilesOutOfTheIndex() async throws {
        let repo = try GitRepo()
        try repo.write(".gitignore", ".build/\n")
        try repo.write("Sources/App.swift", "")
        try repo.write(".build/debug/App.o", "")
        try repo.write("Notes/untracked.md", "")
        try repo.commit("files")

        let index = await FileMentionIndex.load(roots: [repo.path])
        let paths = Set(index.entries.map(\.candidate.path))
        #expect(paths.isSuperset(of: ["Sources/App.swift", "Sources/", "Notes/untracked.md", "README.md"]))
        #expect(!paths.contains { $0.hasPrefix(".build") })
    }

    @Test func aFolderOutsideGitIsWalked() async throws {
        let scratch = ScratchDirectory(prefix: "file-mention")
        try FileManager.default.createDirectory(at: scratch.path("Docs"), withIntermediateDirectories: true)
        try Data().write(to: scratch.path("Docs/Plan.md"))

        let index = await FileMentionIndex.load(roots: [scratch.url.path])
        #expect(Set(index.entries.map(\.candidate.path)) == ["Docs/", "Docs/Plan.md"])
    }

    @Test func aPickedFileReplacesTheWordAndOneUndoTakesItBack() throws {
        let area = TextArea(text: .constant("read @comp"), isFocused: .constant(false),
                            isEnabled: true, font: .systemFont(ofSize: 13),
                            onSubmit: {}, onOversizedPaste: { _ in },
                            onRecallUp: nil, onRecallDown: nil,
                            highlightsKeyword: false,
                            mentionPaths: ["Sources/Composer.swift"],
                            onSuggestionKey: nil, onCommandKey: nil,
                            animatesKeyword: false, onHeightChange: { _ in })
        let coordinator = TextArea.Coordinator(area)
        let scrollView = coordinator.makeField()
        let view = scrollView.documentView as! TextArea.EditorView
        scrollView.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        let window = NSWindow(contentRect: scrollView.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.makeFirstResponder(view)
        defer {
            window.close()
            window.contentView = nil
        }
        let link = ComposerFieldLink()
        link.textView = view
        // The test host has no event loop to close an undo group after each key, so each
        // one is closed by hand the way a real key press would be.
        let undo = try #require(view.undoManager)
        undo.groupsByEvent = false
        defer { undo.groupsByEvent = true }
        func asOneEvent(_ edit: () -> Void) {
            undo.beginUndoGrouping()
            edit()
            undo.endUndoGrouping()
        }
        view.string = ""
        undo.removeAllActions()
        for letter in "read @comp" {
            asOneEvent { view.insertText(String(letter), replacementRange: view.selectedRange()) }
        }

        var replaced = false
        asOneEvent { replaced = link.replace(NSRange(location: 5, length: 5), with: "@Sources/Composer.swift ") }
        #expect(replaced)
        #expect(view.string == "read @Sources/Composer.swift ")
        #expect(view.selectedRange() == NSRange(location: 29, length: 0))
        #expect(view.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: 6,
                                                       effectiveRange: nil) as? NSColor == Theme.accentNSColor)

        asOneEvent { view.insertText("x", replacementRange: view.selectedRange()) }
        undo.undo()
        #expect(view.string == "read @Sources/Composer.swift ")
        undo.undo()
        #expect(view.string == "read @comp")
    }
}
