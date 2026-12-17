import Testing
@testable import MenuBarApp
@testable import StationCore

struct BrowserActivityTests {
    private let directive = #"::browser-complete{title="Checked Wiz browser access"}"#

    @Test func rendersTheActivityInsteadOfItsDirective() {
        let blocks = MarkdownBlock.parse(directive)
        #expect(blocks.map(\.kind) == [.browserActivity(title: "Checked Wiz browser access")])
        #expect(blocks.first?.sharesATextView == false)
    }

    @Test func keepsActivitiesInOrderWithSurroundingProse() {
        let text = "Before\n\(directive)\nBetween\n\(directive)\nAfter"
        #expect(MarkdownBlock.parse(text).map(\.kind) == [
            .paragraph("Before"), .browserActivity(title: "Checked Wiz browser access"),
            .paragraph("Between"), .browserActivity(title: "Checked Wiz browser access"),
            .paragraph("After")
        ])
    }

    @Test func decodesEscapedQuotesBackslashesAndUnicode() {
        let text = #"::browser-complete{title="Checked \"Settings\" in C:\\tools - café 🌐"}"#
        #expect(BrowserActivityDirective.title(in: text) == "Checked \"Settings\" in C:\\tools - café 🌐")
    }

    @Test func acceptsWhitespaceAroundTheDirectiveAndTitle() {
        let text = "  ::browser-complete{title=\"  Checked browser access  \"}  "
        #expect(MarkdownBlock.parse(text).map(\.kind) == [.browserActivity(title: "Checked browser access")])
    }

    @Test func hidesTheUnfinishedDirectiveWhileItStreams() {
        for length in "::browser-".count..<directive.count {
            let partial = String(directive.prefix(length))
            #expect(MarkdownBlock.parse("Before\n" + partial).map(\.kind) == [.paragraph("Before")])
        }
    }

    @Test(arguments: [
        #"::browser-complete{title=""}"#,
        #"::browser-complete{title="   "}"#,
        #"::browser-complete{title=42}"#,
        #"::browser-complete{title="Invalid\q"}"#,
        #"::browser-complete{title="Two\nlines"}"#,
        #"::browser-complete{title="Checked"} trailing prose"#,
        #"::browser-complete{other="Checked"}"#,
        #"::another-directive{title="Checked"}"#
    ])
    func preservesMalformedAndUnknownDirectives(text: String) {
        #expect(MarkdownBlock.parse(text).map(\.kind) == [.paragraph(text)])
    }

    @Test func preservesAnUnfinishedDirectiveFollowedByMoreProse() {
        let text = "::browser-complete{title=\"Unfinished\n\nThe next paragraph."
        #expect(MarkdownBlock.parse(text).map(\.kind) == [
            .paragraph("::browser-complete{title=\"Unfinished"), .paragraph("The next paragraph.")
        ])
    }

    @Test func leavesInlineAndQuotedExamplesAsProse() {
        for text in ["`\(directive)`", "An example: \(directive)", "`Example\n\(directive)\nend`",
                     "**`Example\n\(directive)\nend`**"] {
            #expect(MarkdownBlock.parse(text).map(\.kind) == [.paragraph(text)])
        }
        #expect(MarkdownBlock.parse("> " + directive).map(\.kind) == [.quote(directive)])
    }

    @Test(arguments: ["```", "~~~"])
    func leavesFencedExamplesAsCode(fence: String) {
        let segments = MessageSegment.split("\(fence)text\n\(directive)\n\(fence)\n\n\(directive)")
        #expect(segments.count == 2)
        #expect(segments.first?.isCode == true)
        #expect(segments.first?.text == directive)
        #expect(MarkdownBlock.parse(segments.last?.text ?? "").map(\.kind)
                == [.browserActivity(title: "Checked Wiz browser access")])
    }

    @Test func doesNotFindHiddenDirectiveSyntax() {
        let message = ChatMessage(role: .assistant, text: "Before\n\(directive)\nAfter")
        #expect(TranscriptSearch.searchableTexts(of: message) == ["Before", "After"])
    }
}
