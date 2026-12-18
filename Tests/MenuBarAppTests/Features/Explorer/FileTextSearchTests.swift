import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct FindInFilesTests {
    @Test func boundsTheTextKeptInMemory() async throws {
        let scratch = ScratchDirectory()
        try Data("first".utf8).write(to: scratch.url.appendingPathComponent("a.txt"))
        try Data("second".utf8).write(to: scratch.url.appendingPathComponent("b.txt"))
        let files = await FileTree.files(beneath: scratch.url, includeHidden: true)
        let loaded = await FileTextSearch.documents(for: files, byteLimit: 5)
        #expect(loaded.documents.map(\.text) == ["first"])
        #expect(loaded.limited)
    }

    @Test func leavesOutWhatGitIgnores() async throws {
        let scratch = ScratchDirectory()
        let git = Git.Tool(path: "/usr/bin/git", searchPath: "/usr/bin:/bin")
        #expect(Git.run(git, ["init", "-q"], in: scratch.url).ok)
        let src = scratch.url.appendingPathComponent("src")
        let packages = scratch.url.appendingPathComponent("node_modules/lib")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: packages, withIntermediateDirectories: true)
        try Data("node_modules/\n".utf8).write(to: scratch.url.appendingPathComponent(".gitignore"))
        try Data("kept".utf8).write(to: src.appendingPathComponent("page.html"))
        try Data("dropped".utf8).write(to: packages.appendingPathComponent("index.js"))

        let root = scratch.url.path
        let files = await FileTree.files(beneath: scratch.url, includeHidden: true)
        let paths = await FileTextSearch.unignoredPaths(beneath: root, tool: git)
        let kept = FileTextSearch.unignored(files, root: root, paths: paths)

        #expect(kept.compactMap { $0.path.pathRelative(to: root) } == [".gitignore", "src/page.html"])
    }

    @Test func searchesEverythingOutsideARepository() async throws {
        let scratch = ScratchDirectory()
        let git = Git.Tool(path: "/usr/bin/git", searchPath: "/usr/bin:/bin")
        try Data("text".utf8).write(to: scratch.url.appendingPathComponent("a.txt"))

        let paths = await FileTextSearch.unignoredPaths(beneath: scratch.url.path, tool: git)

        #expect(paths == nil)
    }

    @Test func cancelledLoadsDoNotReadFiles() async throws {
        let scratch = ScratchDirectory()
        try Data("text".utf8).write(to: scratch.url.appendingPathComponent("a.txt"))
        let files = await FileTree.files(beneath: scratch.url, includeHidden: true)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let loaded = await FileTextSearch.documents(for: files)
            let walked = await FileTree.files(beneath: scratch.url, includeHidden: true)
            return (loaded, walked)
        }
        let (loaded, walked) = await task.value
        #expect(loaded.documents.isEmpty)
        #expect(walked.isEmpty)
    }


    @Test func listsEachMatchingLineOnceWithEveryHitMarked() {
        let text = "import Foundation\n    let monitor = WindowKeyMonitor(.control, \"h\") // windowkeymonitor\nnothing\n"

        let found = FileTextSearch.lines(matching: "WindowKeyMonitor", in: text)

        #expect(found.lines == [FileTextLine(
            number: 2,
            text: "let monitor = WindowKeyMonitor(.control, \"h\") // windowkeymonitor",
            hits: [NSRange(location: 14, length: 16), NSRange(location: 49, length: 16)])])
        #expect(found.next == nil)
    }

    @Test func numbersLinesFromOneAndCountsBlankLines() {
        let found = FileTextSearch.lines(matching: "x", in: "x\n\n\r\n\tx\r\n")

        #expect(found.lines.map(\.number) == [1, 4])
        #expect(found.lines.map(\.text) == ["x", "x"])
    }

    @Test func cutsALongLineDownToThePartAroundTheFirstHit() {
        let line = String(repeating: "a", count: 1_000) + "needle" + String(repeating: "b", count: 1_000)

        let found = FileTextSearch.lines(matching: "needle", in: line).lines[0]
        let text = found.text as NSString

        #expect(text.length <= FileTextSearch.excerptLength + 2)
        #expect(found.text.hasPrefix("…"))
        #expect(found.text.hasSuffix("…"))
        #expect(found.hits.count == 1)
        #expect(text.substring(with: found.hits[0]) == "needle")
    }

    @Test func groupsMatchesByFileAndSkipsFilesWithout() {
        let documents = [
            document("/project/A.swift", "let a = 1\nlet b = a"),
            document("/project/B.swift", "nothing here"),
            document("/project/C.swift", "LET c")
        ]

        let result = FileTextSearch.matches("let", in: documents)

        #expect(result.files.map(\.file.name) == ["A.swift", "C.swift"])
        #expect(result.files.map { $0.lines.map(\.number) } == [[1, 2], [1]])
        #expect(result.lineCount == 3)
        #expect(result.summary == "3 matches in 2 files")
    }

    @Test func usesSingularWordsForOne() {
        let result = FileTextSearch.matches("only", in: [document("/project/A.swift", "only")])

        #expect(result.summary == "1 match in 1 file")
    }

    @Test func blankQueriesHaveNoMatches() {
        let result = FileTextSearch.matches("  ", in: [document("/project/A.swift", "  ")])

        #expect(result == FileTextSearchResult())
    }

    @Test func stopsAfterAPageAndSaysWhereTheNextOneStarts() {
        let text = Array(repeating: "hit", count: FileTextSearch.pageSize).joined(separator: "\n")
        let documents = [document("/project/A.txt", text), document("/project/B.txt", "no\nhit")]

        let result = FileTextSearch.matches("hit", in: documents)

        #expect(result.lineCount == FileTextSearch.pageSize)
        #expect(result.files.count == 1)
        #expect(result.next == FileTextSearchCursor(document: 1, location: 3))
        #expect(result.summary == "\(FileTextSearch.pageSize)+ matches in 1+ file")
    }

    @Test func endsWithoutANextPageWhenTheLastMatchFillsThePage() {
        let text = Array(repeating: "hit", count: FileTextSearch.pageSize).joined(separator: "\n")

        let result = FileTextSearch.matches("hit", in: [document("/project/A.txt", text),
                                                       document("/project/B.txt", "nothing")])

        #expect(result.lineCount == FileTextSearch.pageSize)
        #expect(!result.hasMore)
    }

    @Test func pagesTogetherListEveryLineOnceAndKeepACutFileInOneGroup() {
        let documents = [
            document("/project/A.txt", "a1\nx\na2\na3 a\na4"),
            document("/project/B.txt", "a5")
        ]

        var result = FileTextSearch.matches("a", in: documents, limit: 2)
        #expect(result.lineCount == 2)
        while let next = result.next {
            result.append(FileTextSearch.matches("a", in: documents, from: next, limit: 2))
        }

        #expect(result.files.map(\.file.name) == ["A.txt", "B.txt"])
        #expect(result.files.map { $0.lines.map(\.text) } == [["a1", "a2", "a3 a", "a4"], ["a5"]])
        #expect(result.files[0].lines[2].hits.count == 2)
        #expect(result.summary == "5 matches in 2 files")
    }

    @Test func aFileWithManyHitsDoesNotEndTheSearch() {
        let text = String(repeating: "a", count: 20_000)
        let documents = [document("/project/A.txt", text), document("/project/B.txt", "a")]

        let result = FileTextSearch.matches("a", in: documents)

        #expect(result.files.map(\.file.name) == ["A.txt", "B.txt"])
        #expect(!result.hasMore)
    }

    @Test func marksHitsOnOneLineAsRangesIntoTheWholeText() {
        let text = "first find\nsecond FIND and find\nthird find"

        let hits = FileTextSearch.hits(of: FileTextQuery(text: "find"), onLine: 2, in: text)

        #expect(hits == [NSRange(location: 18, length: 4), NSRange(location: 27, length: 4)])
        #expect(FileTextSearch.hits(of: FileTextQuery(text: "find"), onLine: 9, in: text).isEmpty)
    }

    @Test func matchCaseDropsLinesInAnotherCase() {
        let documents = [document("/project/app.yml", "supported: EUR, GBP\ndefault: eur, gbp")]

        let loose = FileTextSearch.matches(FileTextQuery(text: "EUR,"), in: documents)
        let exact = FileTextSearch.matches(
            FileTextQuery(text: "EUR,", options: FileTextSearchOptions(matchCase: true)), in: documents)

        #expect(loose.files[0].lines.map(\.number) == [1, 2])
        #expect(exact.files[0].lines.map(\.number) == [1])
        #expect(exact.summary == "1 match in 1 file")
    }

    @Test func wholeWordsDropsHitsInsideALongerWord() {
        let documents = [document("/project/Data.java", "CUR_EUR,\nEUR, 1L\npair(EUR, target)\nEUROPE")]
        let options = FileTextSearchOptions(wholeWords: true)

        let commas = FileTextSearch.matches(FileTextQuery(text: "EUR,", options: options), in: documents)
        let words = FileTextSearch.matches(FileTextQuery(text: "eur", options: options), in: documents)

        #expect(commas.files[0].lines.map(\.text) == ["EUR, 1L", "pair(EUR, target)"])
        #expect(words.files[0].lines.map(\.text) == ["EUR, 1L", "pair(EUR, target)"])
    }

    @Test func aPatternIsReadAsARegularExpression() {
        let documents = [document("/project/A.java", "if (currency == EUR || currency == GBP) {\nHUF\nx.y")]

        let either = FileTextSearch.matches(
            FileTextQuery(text: "(EUR|GBP)", options: FileTextSearchOptions(pattern: true)), in: documents)
        let plain = FileTextSearch.matches(FileTextQuery(text: "x.y"), in: [document("/project/B.txt", "xzy\nx.y")])

        #expect(either.files[0].lines.map(\.number) == [1])
        #expect(either.files[0].lines[0].hits.count == 2)
        #expect(plain.files[0].lines.map(\.number) == [2])
    }

    @Test func aPatternHoldsWholeWordsAndCaseToo() {
        let documents = [document("/project/A.txt", "eur EUR xEUR EURO GBP")]
        let options = FileTextSearchOptions(matchCase: true, wholeWords: true, pattern: true)

        let found = FileTextSearch.matches(FileTextQuery(text: "EUR|GBP", options: options), in: documents)

        let line = found.files[0].lines[0]
        #expect(line.hits.map { (line.text as NSString).substring(with: $0) } == ["EUR", "GBP"])
        #expect(line.hits.map(\.location) == [4, 18])
    }

    @Test func aPatternThatDoesNotParseSaysWhyAndFindsNothing() {
        let documents = [document("/project/A.java", "(EUR|GBP")]
        let options = FileTextSearchOptions(pattern: true)

        let open = FileTextSearch.matches(FileTextQuery(text: "(EUR|GBP", options: options), in: documents)

        #expect(open.files.isEmpty)
        #expect(open.problem == "A group opened with ( is not closed.")
        #expect(FileTextMatcher.problem(with: "[a-z") == "A set opened with [ is not closed.")
        #expect(FileTextMatcher.problem(with: "a)") == "A ) has no group to close.")
        #expect(FileTextMatcher.problem(with: "a\\") == "It ends with a backslash that escapes nothing.")
        #expect(FileTextMatcher.problem(with: "a{2,1}") == "Part of it cannot be read.")
        // The same characters are fine as plain text.
        #expect(FileTextSearch.matches(FileTextQuery(text: "(EUR|GBP"), in: documents).lineCount == 1)
    }

    @Test func aPatternThatMatchesNothingAtAllListsNoLines() {
        let found = FileTextSearch.matches(
            FileTextQuery(text: "x*", options: FileTextSearchOptions(pattern: true)),
            in: [document("/project/A.txt", "abc\naxxb")])

        #expect(found.files[0].lines.map(\.number) == [2])
    }

    @Test func aPatternThatTakesTooLongLeavesTheFileEarly() {
        let documents = [
            document("/project/Slow.txt", String(repeating: "a", count: 60) + "!"),
            document("/project/Quick.txt", "aaa")
        ]

        let found = FileTextSearch.matches(
            FileTextQuery(text: "(a+)+$", options: FileTextSearchOptions(pattern: true)), in: documents)

        #expect(found.slow)
        #expect(found.files.map(\.file.name) == ["Quick.txt"])
    }

    @Test func tickedTypesAndNamesAreSearchedTogether() {
        let documents = [
            document("/project/docs/index.md", "EUR"),
            document("/project/src/Currency.java", "EUR"),
            document("/project/src/CurrencyTest.java", "EUR"),
            document("/project/db/V42.SQL", "EUR"),
            document("/project/Makefile", "EUR")
        ]
        var types = FileTypeFilter()
        types.toggle(kind: "md")
        types.toggle(kind: "sql")

        let typed = FileTextSearch.matches(FileTextQuery(text: "EUR", types: types), in: documents)
        types.add(name: "*Test.java")
        let named = FileTextSearch.matches(FileTextQuery(text: "EUR", types: types), in: documents)
        types.toggle(kind: "md")
        types.remove(name: "*Test.java")

        #expect(typed.files.map(\.file.name) == ["index.md", "V42.SQL"])
        #expect(named.files.map(\.file.name) == ["index.md", "CurrencyTest.java", "V42.SQL"])
        #expect(types.words == ".sql")
        #expect(FileTextSearch.matches(FileTextQuery(text: "EUR"), in: documents).files.count == 5)
    }

    @Test func aPageCarriesOnThroughFilteredFiles() {
        let documents = [
            document("/project/a.md", "hit\nhit"), document("/project/b.java", "hit"), document("/project/c.md", "hit")
        ]
        var types = FileTypeFilter()
        types.toggle(kind: "md")
        let query = FileTextQuery(text: "hit", types: types)

        var result = FileTextSearch.matches(query, in: documents, limit: 1)
        while let next = result.next {
            result.append(FileTextSearch.matches(query, in: documents, from: next, limit: 1))
        }

        #expect(result.files.map(\.file.name) == ["a.md", "c.md"])
        #expect(result.lineCount == 3)
    }

    @Test func namesMatchWithStarsAndQuestionMarks() {
        #expect(FileTypeFilter.name("CurrencyTest.java", matches: "*Test.java"))
        #expect(FileTypeFilter.name("currencytest.JAVA", matches: "*Test.java"))
        #expect(!FileTypeFilter.name("Currency.java", matches: "*Test.java"))
        #expect(FileTypeFilter.name("pom.xml", matches: "pom.xml"))
        #expect(FileTypeFilter.name("V42__add.sql", matches: "V??__*.sql"))
        #expect(!FileTypeFilter.name("V4__add.sql", matches: "V??__*.sql"))
        #expect(FileTypeFilter.name("a.b.c", matches: "*.*.c"))
    }

    @Test func typedTextIsReadAsATypeAndAsAName() {
        #expect(FileTypeEntry(typed: "  ") == nil)
        #expect(FileTypeEntry(typed: "Java")?.kind == "java")
        #expect(FileTypeEntry(typed: "java")?.name == "*.java")
        #expect(FileTypeEntry(typed: ".txt")?.name == "*.txt")
        #expect(FileTypeEntry(typed: "*.txt")?.kind == "txt")
        #expect(FileTypeEntry(typed: "*.txt")?.name == "*.txt")
        #expect(FileTypeEntry(typed: "*Test.java")?.name == "*Test.java")
        #expect(FileTypeEntry(typed: "pom.xml")?.name == "pom.xml")
    }

    @Test func countsTheFilesOfEachTypeMostCommonFirst() {
        let documents = [
            document("/project/a.kt", "x"), document("/project/A.java", "x"), document("/project/B.JAVA", "x"),
            document("/project/b.md", "x"), document("/project/Makefile", "x")
        ]

        let kinds = FileKindCount.counts(in: documents)

        #expect(kinds.map(\.kind) == ["java", "kt", "md"])
        #expect(kinds.map(\.files) == [2, 1, 1])
    }

    @Test func marksALineTheWayItWasFound() {
        let text = "first\nEUR eur xEUR"
        let query = FileTextQuery(text: "EUR", options: FileTextSearchOptions(matchCase: true, wholeWords: true))

        #expect(FileTextSearch.hits(of: query, onLine: 2, in: text) == [NSRange(location: 6, length: 3)])
    }

    @Test func readsOnlyFilesTheEditorCouldShow() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FindInFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        try Data("let text = 1".utf8).write(to: folder.appendingPathComponent("Text.swift"))
        try Data([0, 1, 2, 3]).write(to: folder.appendingPathComponent("Data.bin"))
        try Data("<svg>text</svg>".utf8).write(to: folder.appendingPathComponent("Icon.svg"))
        try Data().write(to: folder.appendingPathComponent("Empty.txt"))

        let files = await FileTree.files(beneath: folder, includeHidden: true)
        let documents = await FileTextSearch.documents(for: files).documents

        #expect(documents.map(\.file.name) == ["Text.swift"])
        #expect(documents.first?.text == "let text = 1")
    }

    private func document(_ path: String, _ text: String) -> FileTextDocument {
        let url = URL(fileURLWithPath: path)
        return FileTextDocument(
            file: FileNode(url: url, name: url.lastPathComponent, isDirectory: false,
                           size: Int64(text.utf8.count), modified: nil),
            text: text)
    }
}
