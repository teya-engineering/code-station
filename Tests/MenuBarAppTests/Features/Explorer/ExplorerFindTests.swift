import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct ExplorerFindTests {
    @Test func switchingModesKeepsTheQueryAndReadsEachModeOnce() async throws {
        let scratch = ScratchDirectory(prefix: "explorer-find-modes")
        try "let needle = 1".write(to: scratch.path("needle.swift"), atomically: true, encoding: .utf8)
        try "no match".write(to: scratch.path("other.swift"), atomically: true, encoding: .utf8)
        let model = ExplorerFindModel(root: scratch.url.path, includeHidden: false, mode: .names, query: "needle")
        #expect(model.resultsState == .loading)
        model.prepare()
        #expect(await waitUntil { model.resultsState == .matches })
        #expect(model.names.matches.map(\.name) == ["needle.swift"])
        #expect(model.summary == "1 file")

        model.show(.contents)
        #expect(model.query == "needle")
        #expect(model.resultsState == .loading)
        #expect(await waitUntil { model.resultsState == .matches })
        #expect(model.contents.query == "needle")
        #expect(model.summary == "1 match in 1 file")
        guard case .line(let match) = model.selected else {
            Issue.record("Expected a line to be selected")
            return
        }
        #expect(match.line.number == 1)

        model.query = "nothing here"
        model.show(.names)
        #expect(model.names.query == "nothing here")
        #expect(model.resultsState == .empty)
        #expect(model.summary == "No files")
    }

    @Test func aBlankQueryAsksForTypingInBothModes() {
        let model = ExplorerFindModel(root: "/nowhere", includeHidden: true, mode: .contents, query: "  ")
        #expect(model.resultsState == .prompt)
        #expect(model.summary == nil)
        model.show(.names)
        #expect(model.resultsState == .prompt)
        model.cancel()
    }

    @Test func movingTheSelectionWrapsAtBothEnds() async throws {
        let scratch = ScratchDirectory(prefix: "explorer-find-wrap")
        for name in ["a-item.txt", "b-item.txt", "c-item.txt"] {
            try "item".write(to: scratch.path(name), atomically: true, encoding: .utf8)
        }
        let model = ExplorerFindModel(root: scratch.url.path, includeHidden: false, mode: .names, query: "item")
        model.prepare()
        #expect(await waitUntil { model.names.matches.count == 3 })
        #expect(model.names.selectedIndex == 0)
        model.moveSelection(by: -1)
        #expect(model.names.selectedIndex == 2)
        model.moveSelection(by: 1)
        #expect(model.names.selectedIndex == 0)

        model.show(.contents)
        #expect(await waitUntil { model.contents.matches.count == 3 })
        model.moveSelection(by: -1)
        #expect(model.contents.selectedIndex == 2)
        model.moveSelection(by: 1)
        #expect(model.contents.selectedIndex == 0)
    }

    @Test func filtersNarrowTheContentsAndComeBackAfterFileNames() async throws {
        let scratch = ScratchDirectory(prefix: "explorer-find-filters")
        try "EUR, 1\neur, 2\nCUR_EUR, 3".write(to: scratch.path("Data.java"), atomically: true, encoding: .utf8)
        try "EUR, in the docs".write(to: scratch.path("index.md"), atomically: true, encoding: .utf8)
        let model = ExplorerFindModel(root: scratch.url.path, includeHidden: false, mode: .contents, query: "EUR,")
        model.prepare()
        #expect(await waitUntil { model.summary == "4 matches in 2 files" })
        #expect(model.contents.kinds == [FileKindCount(kind: "java", files: 1), FileKindCount(kind: "md", files: 1)])
        #expect(!model.contents.filtersOn)

        model.contents.options.matchCase = true
        #expect(await waitUntil { model.summary == "3 matches in 2 files" })
        model.contents.options.wholeWords = true
        #expect(await waitUntil { model.summary == "2 matches in 2 files" })
        model.contents.types.toggle(kind: "md")
        #expect(await waitUntil { model.summary == "1 match in 1 file" })
        #expect(model.contents.filterLandings == 3)

        model.show(.names)
        model.show(.contents)
        #expect(model.contents.filtersOn)
        #expect(model.summary == "1 match in 1 file")

        model.contents.resetFilters()
        #expect(await waitUntil { model.summary == "4 matches in 2 files" })
        #expect(!model.contents.filtersOn)
    }

    @Test func aFilterKeepsTheSelectedLineWhenItIsStillListed() async throws {
        let scratch = ScratchDirectory(prefix: "explorer-find-selection")
        try "eur one\nEUR two\neur three\nEUR four".write(to: scratch.path("a.txt"), atomically: true, encoding: .utf8)
        let model = ExplorerFindModel(root: scratch.url.path, includeHidden: false, mode: .contents, query: "EUR")
        model.prepare()
        #expect(await waitUntil { model.contents.matches.count == 4 })
        model.contents.select(3)

        model.contents.options.matchCase = true
        #expect(await waitUntil { model.contents.matches.count == 2 })
        #expect(model.contents.selected?.line.number == 4)
        #expect(model.contents.arrivals.isEmpty)

        model.contents.options.matchCase = false
        #expect(await waitUntil { model.contents.matches.count == 4 })
        #expect(model.contents.selected?.line.number == 4)
        #expect(model.contents.arrivals.count == 2)

        // A line that is gone leaves the selection at the nearest place still in the list.
        model.contents.select(2)
        model.contents.options.matchCase = true
        #expect(await waitUntil { model.contents.matches.count == 2 })
        #expect(model.contents.selectedIndex == 1)
    }

    @Test func aPatternThatDoesNotParseIsItsOwnState() async throws {
        let scratch = ScratchDirectory(prefix: "explorer-find-pattern")
        try "(EUR|GBP".write(to: scratch.path("a.txt"), atomically: true, encoding: .utf8)
        let model = ExplorerFindModel(root: scratch.url.path, includeHidden: false, mode: .contents,
                                      query: "(EUR|GBP", options: FileTextSearchOptions(pattern: true))
        model.prepare()

        #expect(await waitUntil { model.resultsState == .invalidPattern })
        #expect(model.summary == nil)
        #expect(model.contents.result.problem == "A group opened with ( is not closed.")

        model.contents.options.pattern = false
        #expect(await waitUntil { model.resultsState == .matches })
        #expect(model.summary == "1 match in 1 file")
    }
}
