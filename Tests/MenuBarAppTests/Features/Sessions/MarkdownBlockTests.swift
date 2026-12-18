import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// Prose is cut into blocks so tables, headings and lists can be drawn as such
// instead of showing their raw markdown.
struct MarkdownBlockTests {

    private func kinds(_ text: String) -> [MarkdownBlock.Kind] {
        MarkdownBlock.parse(text).map(\.kind)
    }

    private func link(in text: String) -> URL? {
        AttributedString.inlineMarkdown(text).runs.compactMap(\.link).first
    }

    private func hasLink(_ storage: NSTextStorage) -> Bool {
        guard storage.length > 0 else { return false }
        var found = false
        storage.enumerateAttribute(.link,
                                   in: NSRange(location: 0, length: storage.length)) { value, _, stop in
            guard value != nil else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    @Test func readsATableWithItsAlignments() {
        let text = """
        | Field | Value | Count |
        |:---|:---:|---:|
        | one | two | 3 |
        | four | five | 6 |
        """
        guard case .table(let table) = kinds(text).first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.header == ["Field", "Value", "Count"])
        #expect(table.alignments == [.leading, .center, .trailing])
        #expect(table.rows == [["one", "two", "3"], ["four", "five", "6"]])
    }

    @Test func leavesPipesWithoutASeparatorRowAsProse() {
        let text = "| just | pipes |\n| more | pipes |"
        #expect(kinds(text) == [.paragraph(text)])
    }

    @Test func keepsAnEscapedPipeInsideItsCell() {
        let text = """
        | a | b |
        |---|---|
        | left \\| right | x |
        """
        guard case .table(let table) = kinds(text).first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.rows == [["left | right", "x"]])
    }

    @Test func squaresRaggedRowsToTheHeaderWidth() {
        let text = """
        | a | b |
        |---|---|
        | one |
        | one | two | three |
        """
        guard case .table(let table) = kinds(text).first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.rows == [["one", ""], ["one", "two"]])
    }

    @Test func readsHeadingLevels() {
        #expect(kinds("# Title") == [.heading(level: 1, text: "Title")])
        #expect(kinds("### Deep") == [.heading(level: 3, text: "Deep")])
        #expect(kinds("## Closed ##") == [.heading(level: 2, text: "Closed")])
    }

    @Test func readsAnUnderlinedHeading() {
        #expect(kinds("Title\n---") == [.heading(level: 2, text: "Title")])
        #expect(kinds("Big **title**\n===") == [.heading(level: 1, text: "Big **title**")])
    }

    @Test func leavesHashesThatAreNotAHeadingAlone() {
        #expect(kinds("#nospace") == [.paragraph("#nospace")])
        #expect(kinds("####### seven") == [.paragraph("####### seven")])
    }

    @Test func readsBulletsWithTheirNesting() {
        let text = """
        - top
          - inner
        - back out
        """
        guard case .list(let items) = kinds(text).first else {
            Issue.record("expected a list")
            return
        }
        #expect(items.map(\.text) == ["top", "inner", "back out"])
        #expect(items.map(\.depth) == [0, 1, 0])
    }

    @Test func keepsAnIndentedParagraphInsideItsItem() {
        let text = """
        - **First option:**
          - inner step

          Why this one works.

        - **Second option:** the other way

        Which one?
        """
        guard case .list(let items) = kinds(text).first else {
            Issue.record("expected a list")
            return
        }
        #expect(items.map(\.text) == ["**First option:**", "inner step",
                                      "Why this one works.", "**Second option:** the other way"])
        #expect(items.map(\.depth) == [0, 1, 0, 0])
        #expect(items.map(\.marker) == ["•", "◦", "", "•"])
        #expect(kinds(text).last == .paragraph("Which one?"))
        #expect(kinds(text).count == 2)
    }

    @Test func drawsATableInsideAnItemAsATable() {
        let text = """
        - **Main config:** one line
        - **Local config:** set to:

          | Repo | Name |
          |---|---|
          | helper | `laime` |
          | api | `test` |
        - **Tests:** after the table
        """
        #expect(kinds(text) == [
            .list([
                MarkdownListItem(depth: 0, marker: "•", text: "**Main config:** one line"),
                MarkdownListItem(depth: 0, marker: "•", text: "**Local config:** set to:"),
            ]),
            .table(MarkdownTable(header: ["Repo", "Name"], alignments: [.leading, .leading],
                                 rows: [["helper", "`laime`"], ["api", "`test`"]])),
            .list([MarkdownListItem(depth: 0, marker: "•", text: "**Tests:** after the table")]),
        ])
    }

    @Test func keepsTheNumberingOfAnOrderedListThatABlockCutsShort() {
        let text = """
        1. first
           > quoted
        2. second
        """
        #expect(kinds(text) == [
            .list([MarkdownListItem(depth: 0, marker: "1.", text: "first")]),
            .quote("quoted"),
            .list([MarkdownListItem(depth: 0, marker: "2.", text: "second")]),
        ])
    }

    @Test func drawsAHeadingAndARuleInsideANestedItem() {
        let text = """
        - top
          - inner
            ### Title
            ***
            more
        """
        #expect(kinds(text) == [
            .list([
                MarkdownListItem(depth: 0, marker: "•", text: "top"),
                MarkdownListItem(depth: 1, marker: "◦", text: "inner"),
            ]),
            .heading(level: 3, text: "Title"),
            .rule,
            .list([MarkdownListItem(depth: 1, marker: "", text: "more")]),
        ])
    }

    @Test func keepsTheMarkerOfAnItemThatOpensWithABlock() {
        #expect(kinds("- > quoted\n- next") == [
            .list([MarkdownListItem(depth: 0, marker: "•", text: "")]),
            .quote("quoted"),
            .list([MarkdownListItem(depth: 0, marker: "•", text: "next")]),
        ])
    }

    @Test func joinsAnIndentedLineToTheItemAboveIt() {
        let text = "1. first line\n   still the first\n2. second"
        guard case .list(let items) = kinds(text).first else {
            Issue.record("expected a list")
            return
        }
        #expect(items.map(\.text) == ["first line\nstill the first", "second"])
    }

    @Test func endsAListAtABlankLineBeforePlainText() {
        let text = "- one\n- two\n\nAfter the list."
        #expect(kinds(text).count == 2)
        #expect(kinds(text).last == .paragraph("After the list."))
    }

    @Test func numbersOrderedItemsFromTheFirstAndKeepsTheirDelimiter() {
        guard case .list(let items) = kinds("3) first\n3) second").first else {
            Issue.record("expected a list")
            return
        }
        #expect(items.map(\.marker) == ["3)", "4)"])
        #expect(items.map(\.text) == ["first", "second"])
        // Another delimiter starts another list.
        #expect(kinds("1. first\n2) second").count == 2)
    }

    @Test func readsOnlyWellFormedListMarkers() {
        #expect(kinds("1234567890. not a list") == [.paragraph("1234567890. not a list")])
        #expect(kinds("-no space") == [.paragraph("-no space")])
        #expect(kinds("1.no space") == [.paragraph("1.no space")])
        let lists = kinds("-   wide\n\n123) third")
        #expect(lists == [
            .list([MarkdownListItem(depth: 0, marker: "•", text: "wide")]),
            .list([MarkdownListItem(depth: 0, marker: "123)", text: "third")]),
        ])
    }

    @Test func splitsLinesAsFoundationDoes() {
        for text in ["", "\n", "a\r\nb", "a\n\nb\n", "é\n\u{301}x"] {
            #expect(text.lines == text.components(separatedBy: "\n"))
        }
    }

    @Test func turnsCheckboxesIntoTheirBoxes() {
        let text = "- [ ] todo\n- [x] done"
        guard case .list(let items) = kinds(text).first else {
            Issue.record("expected a list")
            return
        }
        #expect(items.map(\.marker) == ["☐", "☑"])
        #expect(items.map(\.text) == ["todo", "done"])
    }

    @Test func joinsAQuoteAcrossItsLines() {
        let text = "> first line\n> second line"
        #expect(kinds(text) == [.quote("first line\nsecond line")])
    }

    @Test func tellsARuleFromAList() {
        #expect(kinds("---") == [.rule])
        #expect(kinds("* * *") == [.rule])
        #expect(kinds("--") == [.paragraph("--")])
    }

    @Test func keepsSingleNewlinesInsideAParagraph() {
        let text = "line one\nline two"
        #expect(kinds(text) == [.paragraph("line one\nline two")])
    }

    @Test func splitsParagraphsOnBlankLines() {
        #expect(kinds("one\n\ntwo") == [.paragraph("one"), .paragraph("two")])
    }

    @Test func flushesProseAroundATable() {
        let text = """
        Before the table.
        | a | b |
        |---|---|
        | 1 | 2 |

        After the table.
        """
        let parsed = kinds(text)
        #expect(parsed.count == 3)
        #expect(parsed.first == .paragraph("Before the table."))
        #expect(parsed.last == .paragraph("After the table."))
    }

    @Test func aLineStraightAfterATableIsOneOfItsRows() {
        guard case .table(let table) = kinds("| a | b |\n|---|---|\n| 1 | 2 |\nmore").first else {
            Issue.record("expected a table")
            return
        }
        #expect(table.rows == [["1", "2"], ["more", ""]])
    }

    @Test func givesEveryBlockItsOwnIdentity() {
        let ids = MarkdownBlock.parse("# a\n\ntext\n\n- item").map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test func turnsAnAbsolutePathLinkIntoAFileURL() {
        let url = link(in: "[AGENTS.md](/Users/test/.codex/AGENTS.md)")

        #expect(url?.isFileURL == true)
        #expect(url?.path == "/Users/test/.codex/AGENTS.md")
    }

    @Test func expandsAHomeRelativePathLink() {
        let url = link(in: "[AGENTS.md](~/.codex/AGENTS.md)")

        #expect(url?.isFileURL == true)
        #expect(url?.path == FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/AGENTS.md").path)
    }

    @Test func recognizesAFileLinkAsLocal() {
        let attributed = AttributedString.inlineMarkdown(
            "[AGENTS.md](/Users/test/.codex/AGENTS.md)")

        #expect(attributed.hasLocalFileLink)
    }

    @Test @MainActor func findsTheHoveredFileLinksVisualBounds() throws {
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.frame = CGRect(x: 0, y: 0, width: 400, height: 30)
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.containerSize = CGSize(width: 400, height: 30)

        let text = NSMutableAttributedString(
            string: "Updated contribute.md to:",
            attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let linkRange = (text.string as NSString).range(of: "contribute.md")
        let url = URL(fileURLWithPath: "/tmp/contribute.md")
        text.addAttribute(.link, value: url, range: linkRange)
        textView.textStorage?.setAttributedString(text)

        let layoutManager = try #require(textView.layoutManager)
        let container = try #require(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        let glyphs = layoutManager.glyphRange(
            forCharacterRange: linkRange,
            actualCharacterRange: nil)
        let expected = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
        let point = CGPoint(x: expected.midX, y: expected.midY)

        let hovered = try #require(TranscriptLink.hoveredLink(in: textView, at: point))

        #expect(hovered.url == url)
        #expect(abs(hovered.frame.minX - expected.minX) < 0.5)
        #expect(abs(hovered.frame.maxX - expected.maxX) < 0.5)
        #expect(hovered.frame.maxX < textView.bounds.midX)
        #expect(TranscriptLink.hoveredLink(
            in: textView,
            at: CGPoint(x: textView.bounds.maxX - 5, y: expected.midY)) == nil)
    }

    @Test func leavesAWebLinkUnchanged() {
        let attributed = AttributedString.inlineMarkdown("[OpenAI](https://openai.com/docs)")
        let url = attributed.runs.compactMap(\.link).first

        #expect(url?.absoluteString == "https://openai.com/docs")
        #expect(url?.isFileURL == false)
        #expect(!attributed.hasLocalFileLink)
    }

    @Test(.serialized, arguments: ["/tmp/report.txt", "/tmp/output/"], [false, true])
    @MainActor func fileLinksShareTheCustomTooltipAndClickAction(
        path: String, viaTooltip: Bool
    ) async throws {
        let tooltips = TooltipPresenter()
        var opened: [URL] = []
        let view = MarkdownBlockView(
            block: MarkdownBlock(id: 0, kind: .paragraph("Open [result](\(path)).")),
            projectPath: "/tmp",
            textScale: 1)
            .overlay { TooltipHost() }
            .environment(tooltips)
            .environment(\.openURL, OpenURLAction { url in
                opened.append(url)
                return .handled
            })
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        defer {
            tooltips.hideAll()
            window.close()
            window.contentView = nil
        }
        host.layoutSubtreeIfNeeded()

        let textView = try #require(host.descendants.compactMap { $0 as? NSTextView }.first)
        #expect(!textView.displaysLinkToolTips)
        let storage = try #require(textView.textStorage)
        let linkRange = (storage.string as NSString).range(of: "result")
        let url = try #require(storage.attribute(.link, at: linkRange.location,
                                                 effectiveRange: nil) as? URL)
        let layoutManager = try #require(textView.layoutManager)
        let container = try #require(textView.textContainer)
        layoutManager.ensureLayout(for: container)
        let glyphs = layoutManager.glyphRange(forCharacterRange: linkRange,
                                              actualCharacterRange: nil)
        let frame = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
        let point = textView.convert(
            CGPoint(x: frame.midX + textView.textContainerOrigin.x,
                    y: frame.midY + textView.textContainerOrigin.y), to: nil)
        let hover = try #require(NSEvent.mouseEvent(
            with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 0, pressure: 0))

        textView.mouseMoved(with: hover)
        #expect(await waitUntil(timeout: .seconds(2)) { tooltips.current != nil })
        let tooltip = try #require(tooltips.current)
        #expect(tooltip.title == "Open in Finder")
        let action = try #require(tooltip.action)
        if viaTooltip {
            action()
        } else {
            host.layoutSubtreeIfNeeded()
            let clickPoint = textView.convert(
                CGPoint(x: frame.midX + textView.textContainerOrigin.x,
                        y: frame.midY + textView.textContainerOrigin.y), to: nil)
            #expect(window.contentView?.hitTest(clickPoint) === textView)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: clickPoint, modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: 1))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: clickPoint, modifierFlags: [], timestamp: 1.1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 2,
                clickCount: 1, pressure: 0))
            let slightMovement = try #require(NSEvent.mouseEvent(
                with: .leftMouseDragged,
                location: CGPoint(x: clickPoint.x + 1, y: clickPoint.y),
                modifierFlags: [], timestamp: 1.05, windowNumber: window.windowNumber,
                context: nil, eventNumber: 3, clickCount: 1, pressure: 1))
            window.sendEvent(down)
            #expect(opened.isEmpty)
            window.sendEvent(slightMovement)
            window.sendEvent(up)
            #expect(await waitUntil(timeout: .seconds(2)) { !opened.isEmpty })

            let releaseOutside = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: textView.convert(CGPoint(x: textView.bounds.maxX - 1, y: frame.midY), to: nil),
                modifierFlags: [], timestamp: 2.1, windowNumber: window.windowNumber,
                context: nil, eventNumber: 4, clickCount: 1, pressure: 0))
            window.sendEvent(down)
            window.sendEvent(releaseOutside)
        }
        #expect(opened == [url])
        #expect(tooltips.current == nil)
    }

    @Test func keepsAFileURLWithoutASourceLine() {
        let url = URL(fileURLWithPath: "/tmp/result.png")

        let target = TranscriptLink.finderTarget(for: url, fileExists: { _ in true })

        #expect(target == url)
    }

    @Test func removesASourceLineFromAnExistingFile() {
        let url = URL(fileURLWithPath: "/tmp/DesignKit.swift:337")

        let target = TranscriptLink.finderTarget(for: url) {
            $0 == "/tmp/DesignKit.swift"
        }

        #expect(target?.path == "/tmp/DesignKit.swift")
    }

    @Test func keepsASourceLineWhenTheFileCannotBeFound() {
        let url = URL(fileURLWithPath: "/tmp/DesignKit.swift:337")

        let target = TranscriptLink.finderTarget(for: url, fileExists: { _ in false })

        #expect(target == url)
    }

    @Test func leavesAWebLinkForTheSystemHandler() throws {
        let url = try #require(URL(string: "https://openai.com/docs"))

        #expect(TranscriptLink.finderTarget(for: url) == nil)
    }

    @Test func showsAFileInsideTheSessionInTheExplorerAtItsLine() {
        let url = URL(fileURLWithPath: "/work/app/src/Login.kt:355:12")

        let target = TranscriptLink.explorerTarget(for: url, roots: ["/work/app"]) {
            $0 == "/work/app/src/Login.kt"
        }

        #expect(target == .init(root: "/work/app", path: "/work/app/src/Login.kt", line: 355))
    }

    @Test func picksTheDeepestFolderThatHoldsTheFile() {
        let url = URL(fileURLWithPath: "/work/app/.worktrees/one/README.md")

        let target = TranscriptLink.explorerTarget(
            for: url, roots: ["/work/app", "/work/app/.worktrees/one"], fileExists: { _ in true })

        #expect(target == .init(root: "/work/app/.worktrees/one",
                                path: "/work/app/.worktrees/one/README.md", line: nil))
    }

    @Test func leavesFilesOutsideTheSessionAndMissingFilesToFinder() {
        let outside = URL(fileURLWithPath: "/tmp/result.png")
        let missing = URL(fileURLWithPath: "/work/app/gone.swift")
        let root = URL(fileURLWithPath: "/work/app")

        #expect(TranscriptLink.explorerTarget(
            for: outside, roots: ["/work/app"], fileExists: { _ in true }) == nil)
        #expect(TranscriptLink.explorerTarget(
            for: missing, roots: ["/work/app"], fileExists: { _ in false }) == nil)
        #expect(TranscriptLink.explorerTarget(
            for: root, roots: ["/work/app"], fileExists: { _ in true }) == nil)
    }

    // Markdown already links a bare address it can read, so linkingLocalServers only meets
    // one it cannot, such as an IPv6 host.
    @Test func linksALocalServerWithoutThePunctuationAroundIt() {
        let text = AttributedString.inlineMarkdown("""
            [http://localhost:3000](http://localhost:3000/login) or `http://localhost:3000` to see it. \
            It is up (http://[::1]:8000/admin). Also http://[::1]:3000/. Open `http://localhost:3000`—it \
            works, “http://[::1]:5173/” or `http://localhost:8000`…
            """)

        let linked = text.linkingLocalServers()

        #expect(String(linked.characters) == String(text.characters))
        #expect(linked.runs.compactMap(\.link).map(\.absoluteString) == [
            "http://localhost:3000/login", "http://localhost:3000", "http://[::1]:8000/admin",
            "http://[::1]:3000/", "http://localhost:3000", "http://[::1]:5173/", "http://localhost:8000",
        ])
    }

    @Test func leavesCommandsAndOtherAddressesAlone() {
        let text = AttributedString.inlineMarkdown(
            "Run `curl http://localhost:3000/health` first. See localhost:3000, `http://localhost.example.com`, "
                + "`http://app.localhost:3000`, `http://0.0.0.0:8000` and `https://example.com`.")

        #expect(text.linkingLocalServers() == text)
    }

    @Test func recognizesOnlyServersOnThisMachine() {
        let local = ["http://localhost:3000", "https://127.0.0.1/", "http://[::1]:5173/", "HTTP://LOCALHOST:3000/"]
        let elsewhere = ["https://example.com", "http://localhost.example.com", "http://0.0.0.0:8000",
                         "ftp://localhost", "file:///tmp/index.html"]

        #expect(local.allSatisfy { TranscriptLink.isLocalServer(URL(string: $0)!) })
        #expect(!elsewhere.contains { TranscriptLink.isLocalServer(URL(string: $0)!) })
    }

    // The Preview seat brings back the app the conversation last linked: the last address on
    // this machine the transcript links, whoever wrote it and in whatever case. An address in a
    // code block or a command stays code there, and instructions are plain text, so neither counts.
    @Test func findsTheRunningAppTheConversationLastLinked() {
        let messages = [
            ChatMessage(role: .assistant, text: "The API is up at `http://localhost:8000/`."),
            ChatMessage(role: .user, text: """
                The page at http://localhost:5173/checkout is blank:
                ```
                GET http://localhost:5173/api/cart 500
                ```
                """),
            ChatMessage(role: .instructions, text: "The app runs at http://localhost:3000."),
            ChatMessage(role: .assistant, text: """
                The settings page is at **http://localhost:5173/settings**.
                ```
                Local: http://localhost:5173/
                ```
                Check it with `curl http://localhost:5173/health`.
                The fix is in [the pull request](https://example.com/pull/1).
                """),
        ]
        let latest = { (messages: [ChatMessage]) in TranscriptLink.latestLocalServer(in: messages)?.absoluteString }

        #expect(latest(messages) == "http://localhost:5173/settings")
        #expect(latest(Array(messages.prefix(3))) == "http://localhost:5173/checkout")
        #expect(latest(Array(messages.prefix(1))) == "http://localhost:8000/")
        #expect(latest([ChatMessage(role: .assistant, text: "Sign in at [the app](http://localhost:3000/login).")])
                == "http://localhost:3000/login")
        #expect(latest([ChatMessage(role: .assistant, text: "It is up at [the app](HTTP://LOCALHOST:5173/).")])
                == "HTTP://LOCALHOST:5173/")
    }

    // LinkedApp reads on from the reply being written, through a prompt queued behind it in the
    // same update, a note added during its turn and a rewind that leaves a note in its place.
    @Test func keepsUpWithTheAppTheConversationLinks() {
        let prompt = ChatMessage(role: .user, text: "Start the app.")
        var reply = ChatMessage(role: .assistant, text: "Starting it.")
        var linked = LinkedApp()
        linked.read([prompt, reply])
        #expect(linked.address == nil)

        reply.text += " It runs at http://localhost:5173/."
        let queued = ChatMessage(role: .user, text: "Now the settings page.")
        var next = ChatMessage(role: .assistant)
        linked.read([prompt, reply, queued, next])
        #expect(linked.address?.absoluteString == "http://localhost:5173/")
        let note = ChatMessage(role: .system, text: "Plan mode is on.")
        linked.read([prompt, reply, queued, next, note])
        #expect(linked.address?.absoluteString == "http://localhost:5173/")
        next.text = "It is at http://localhost:5173/settings."
        linked.read([prompt, reply, queued, next, note])
        #expect(linked.address?.absoluteString == "http://localhost:5173/settings")
        linked.read([prompt, reply, ChatMessage(role: .system, text: "Conversation rewound.")])
        #expect(linked.address?.absoluteString == "http://localhost:5173/")
    }

    // Only the session's own conversation has a preview to open, so the same text stays plain
    // anywhere else. Code stays code, in a block or in a prompt the person sent.
    @Test(arguments: [false, true])
    @MainActor func linksLocalServersOnlyWherePreviewsAreOn(previews: Bool) throws {
        func storage(_ view: some View) throws -> NSTextStorage {
            let host = NSHostingView(rootView: view.environment(TooltipPresenter())
                .environment(\.previewsLocalServers, previews))
            host.frame = CGRect(x: 0, y: 0, width: 400, height: 100)
            host.layoutSubtreeIfNeeded()
            return try #require(host.descendants.compactMap { $0 as? NSTextView }.first?.textStorage)
        }
        let paragraph = try storage(MarkdownBlockView(
            block: MarkdownBlock(id: 0, kind: .paragraph("Running at `http://localhost:3000`.")),
            projectPath: "/tmp", textScale: 1))

        #expect(hasLink(paragraph) == previews)
        #expect(paragraph.string == "Running at http://localhost:3000.")
        #expect(!hasLink(try storage(MarkdownCodeBlock(segment: MessageSegment(
            id: 0, text: "npm run dev\n  Local: http://localhost:5173/", isCode: true)))))
        #expect(!hasLink(try storage(SentPromptText(text: "Why is `http://localhost:3000` blank?"))))
    }

    @Test @MainActor func givesWrappedLinkedListTextItsFullHeight() throws {
        let wrappedItem = MarkdownListItem(
            depth: 0,
            marker: "1.",
            text: "A list item with enough text to wrap before its " +
                "[linked documentation](https://example.com/documentation).")
        let followingItem = MarkdownListItem(
            depth: 0,
            marker: "2.",
            text: "Read the [next page](https://example.com/next).")
        let view = MarkdownBlockView(
            block: MarkdownBlock(id: 0, kind: .list([wrappedItem, followingItem])),
            projectPath: "/tmp",
            textScale: 1)
            .environment(TooltipPresenter())
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 200)
        host.layoutSubtreeIfNeeded()
        host.frame.size.width = 280
        host.layoutSubtreeIfNeeded()

        let textViews = host.descendants.compactMap { $0 as? NSTextView }
        try #require(textViews.count == 2)
        for textView in textViews {
            let layoutManager = try #require(textView.layoutManager)
            let container = try #require(textView.textContainer)
            layoutManager.ensureLayout(for: container)
            #expect(textView.frame.height >= ceil(layoutManager.usedRect(for: container).height))
        }

        let frames = textViews.map { host.convert($0.bounds, from: $0) }.sorted { $0.minY < $1.minY }
        #expect(frames[0].maxY <= frames[1].minY)
    }

    @Test @MainActor func laysOutLinkedTableCellsWithoutOverlapping() throws {
        let table = MarkdownTable(
            header: ["Price", "Area", "Address", "Beds", "Station", "Walk", "Commute", "Garden"],
            alignments: Array(repeating: .leading, count: 8),
            rows: [
                ["£750,000", "Hayes", "[Hawthorndene Road, BR2](https://example.com/one)", "4",
                 "Hayes", "<0.25 mi", "59 min", "134 m²"],
                ["£760,000", "Hayes", "[Cameron Road, Bromley](https://example.com/two)", "3",
                 "Bromley South", "15 min", "53 min", "195 m²"],
                ["£800,000", "Coulsdon S", "[Byron Avenue, CR5](https://example.com/three)", "5",
                 "Coulsdon Town", "<0.25 mi", "51 min", "250 m²"],
            ])
        let firstRow = MarkdownTable(header: table.header,
                                     alignments: table.alignments,
                                     rows: Array(table.rows.prefix(1)))
        let tooltipPresenter = TooltipPresenter()
        let view = MarkdownBlockView(
            block: MarkdownBlock(id: 0, kind: .table(firstRow)),
            projectPath: "/tmp",
            textScale: 1)
            .equatable()
            .environment(tooltipPresenter)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: 620, height: 800)
        host.layoutSubtreeIfNeeded()
        host.rootView = MarkdownBlockView(
            block: MarkdownBlock(id: 0, kind: .table(table)),
            projectPath: "/tmp",
            textScale: 1)
            .equatable()
            .environment(tooltipPresenter)
        host.layoutSubtreeIfNeeded()

        // Every cell is a text view, so the linked ones are the column this is about:
        // one per row, which is what makes a plain top-to-bottom overlap check right.
        let linked = host.descendants
            .compactMap { $0 as? NSTextView }
            .filter { $0.textStorage.map(hasLink) ?? false }
        try #require(linked.count == 3)
        #expect(linked.allSatisfy { $0.frame.width >= 80 })
        for textView in linked {
            let layoutManager = try #require(textView.layoutManager)
            let container = try #require(textView.textContainer)
            layoutManager.ensureLayout(for: container)
            #expect(textView.frame.height >= ceil(layoutManager.usedRect(for: container).height))
        }

        let frames = linked.map { host.convert($0.bounds, from: $0) }.sorted { $0.minY < $1.minY }
        for pair in zip(frames, frames.dropFirst()) {
            #expect(pair.0.maxY <= pair.1.minY)
        }
    }
    @Test @MainActor func linkCellsStayClickableAfterBeingMeasuredAtAnotherWidth() throws {
        let repos = ["teya-interview-assistant#250", "teya-laime-helper#1567",
                     "teya-laime-helper#1570", "ab-testing-frontend#77"]
        let table = MarkdownTable(
            header: ["#", "PR", "Title", "CI", "dependencies", "copycat",
                     "Up to date with main", "Principals review pending"],
            alignments: Array(repeating: .leading, count: 8),
            rows: repos.enumerated().map { index, repo in
                ["\(index + 1)", "[\(repo)](https://example.com/\(index))",
                 "Bump nimbus-jose-jwt 10.9.1 → 10.10", "✅", "✅", "-", "✅", "✅"]
            })
        let view = MeasuresNarrowerFirst {
            MarkdownBlockView(block: MarkdownBlock(id: 0, kind: .table(table)),
                              projectPath: "/tmp",
                              textScale: 1)
        }
        .environment(TooltipPresenter())
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 875, height: 400)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrameOrigin(CGPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        defer {
            window.close()
            window.contentView = nil
        }
        host.layoutSubtreeIfNeeded()

        let linked = host.descendants
            .compactMap { $0 as? NSTextView }
            .filter { $0.textStorage.map(hasLink) ?? false }
        try #require(linked.count == repos.count)
        for textView in linked {
            let layoutManager = try #require(textView.layoutManager)
            let container = try #require(textView.textContainer)
            layoutManager.ensureLayout(for: container)
            let glyphs = layoutManager.glyphRange(for: container)
            let lastGlyph = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphs.upperBound - 1, length: 1),
                in: container)
            let point = textView.convert(CGPoint(x: lastGlyph.midX, y: lastGlyph.midY), to: nil)
            #expect(window.contentView?.hitTest(point) === textView,
                    "\(textView.string)")
        }
    }

    private func wraps(_ text: String, language: String? = nil) -> Bool {
        MarkdownCodeBlock.wraps(MessageSegment(id: 0, text: text, isCode: true, language: language))
    }

    @Test func wrapsProseFences() {
        let prose = "A long sentence that should wrap to the card rather than run off its edge."
        #expect(wraps(prose))
        #expect(wraps(prose, language: "text"))
        #expect(wraps(prose, language: "Markdown"))
        #expect(wraps("  an indented line, then\nanother one"))
    }

    @Test func keepsCodeFencesOnTheirOwnLines() {
        #expect(!wraps("let total = items.reduce(0, +)", language: "swift"))
        #expect(!wraps("plain words", language: "unknownlang"))
    }

    @Test func keepsLaidOutTextOnItsOwnLines() {
        #expect(!wraps("src\n├── main.swift\n└── util.swift"))
        #expect(!wraps("┌────┐\n│ box │\n└────┘"))
        #expect(!wraps("NAME       STATUS    AGE\napi-7f9c   Running   3d"))
        #expect(!wraps("name\tsize\nfile.txt\t12"))
        #expect(!wraps("| a | b |\n|---|---|"))
        #expect(!wraps("+-----+\n| box |\n+-----+"))
        #expect(!wraps("a\n`-- b"))
        #expect(!wraps("table:\n  col1    col2", language: "text"))
    }

    @Test func keepsVeryLongBlocksOnTheirOwnLines() {
        let long = String(repeating: "word ", count: MarkdownCodeBlock.wrapLimit / 5 + 1)
        #expect(!wraps(long))
    }
}

// Asks its content how tall it would be at a narrower width before placing it at the
// full one, the way a stack or scroller weighs its children before laying them out.
private struct MeasuresNarrowerFirst: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let width = proposal.width ?? 600
        _ = subview.sizeThatFits(ProposedViewSize(width: width * 0.7, height: nil))
        return subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        _ = subview.sizeThatFits(ProposedViewSize(width: bounds.width * 0.7, height: nil))
        subview.place(at: bounds.origin, anchor: .topLeading,
                      proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

private extension NSView {
    var descendants: [NSView] {
        subviews + subviews.flatMap(\.descendants)
    }
}
