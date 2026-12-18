import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct ArtifactTemplateTests {
    private let directive = #"::artifact-template{skill_name="artifact-template-report" skill_directory="/tmp/templates/report" display_name="Weekly report" artifact_kind="document"}"#

    @Test func replacesADirectiveWithATemplateCard() throws {
        let template = try #require(ArtifactTemplate.parse(directive))
        #expect(template.skillName == "artifact-template-report")
        #expect(template.directory.path == "/tmp/templates/report")
        #expect(template.displayName == "Weekly report")
        let blocks = MarkdownBlock.parse("Before\n\(directive)\nAfter")
        #expect(blocks.map(\.kind) == [.paragraph("Before"), .artifactTemplate(template), .paragraph("After")])
        #expect(blocks[1].sharesATextView == false)
        let message = ChatMessage(role: .assistant, text: "Before\n\(directive)\nAfter")
        #expect(TranscriptSearch.searchableTexts(of: message) == ["Before", "After"])
    }

    @Test func hidesEveryStreamingPrefix() {
        for length in "::artifact-".count..<directive.count {
            #expect(MarkdownBlock.parse("Before\n" + directive.prefix(length)).map(\.kind) == [.paragraph("Before")])
        }
    }

    @Test func acceptsReorderedEscapedAndExtraAttributes() throws {
        let template = try #require(ArtifactTemplate.parse(#"::artifact-template{display_name="A \"café\" report" gallery_kind="document" artifact_kind="document" skill_directory="/tmp/My templates" skill_name="report"}"#))
        #expect(template.displayName == "A \"café\" report")
        #expect(template.directory.path == "/tmp/My templates")
    }

    @Test func preservesExamplesAndInvalidDirectives() {
        for text in ["`\(directive)`", "Example: \(directive)", "`Example\n\(directive)\nend`",
                     "**`Example\n\(directive)\nend`**",
                     directive.replacingOccurrences(of: "/tmp/templates/report", with: "https://example.com"),
                     directive.replacingOccurrences(of: "artifact-template-report", with: "bad skill"),
                     directive.replacingOccurrences(of: "Weekly report", with: ""),
                     directive + " trailing text",
                     directive.replacingOccurrences(of: "artifact_kind=", with: "display_name=")] {
            #expect(MarkdownBlock.parse(text).map(\.kind) == [.paragraph(text)])
        }
        #expect(MarkdownBlock.parse("> " + directive).map(\.kind) == [.quote(directive)])
        let segments = MessageSegment.split("```text\n\(directive)\n```")
        #expect(segments.first?.isCode == true)
        #expect(segments.first?.text == directive)
        let partial = "::artifact-template{display_name=\"Unfinished"
        #expect(MarkdownBlock.parse(partial + "\n\nAfter").map(\.kind) == [.paragraph(partial), .paragraph("After")])
    }
}
