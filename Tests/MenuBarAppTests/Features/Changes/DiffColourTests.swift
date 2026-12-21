import AppKit
import Testing
@testable import MenuBarApp
@testable import StationCore

// When a diff's code is coloured, and in which language each version is read.
@MainActor
struct DiffColourTests {

    @Test func contextOpenedFromAGapDoesNotCountTowardsTheSizeLimit() {
        let change = [DiffLine(id: 0, kind: .addition, text: "+let total = 2")]
        let bulk = String(repeating: "x", count: CodeHighlight.sizeLimit)
        let opened = change + [DiffLine(id: 1, kind: .context, text: " " + bulk, revealed: true)]
        let given = change + [DiffLine(id: 1, kind: .context, text: " " + bulk)]

        #expect(DiffText.colours(opened))
        #expect(!DiffText.colours(given))
    }

    @Test func aRenameColoursTheRemovedLinesAsTheFileItWas() async {
        let lines = [
            DiffLine(id: 0, kind: .hunk, text: "@@ -1 +1 @@"),
            DiffLine(id: 1, kind: .deletion, text: "-# a note"),
            DiffLine(id: 2, kind: .addition, text: "+# a note")
        ]
        let built = await DiffText.build(lines, language: CodeLanguage(path: "notes.py"),
                                         renamedFrom: "notes.txt")
        let text = built.text

        // Plain text keeps one colour across the line; Python paints the comment apart
        // from the sign.
        #expect(colours(in: text, line: "-# a note") == 1)
        #expect(colours(in: text, line: "+# a note") == 2)
    }

    @Test func withoutARenameBothVersionsShareTheLanguage() async {
        let lines = [
            DiffLine(id: 0, kind: .deletion, text: "-# a note"),
            DiffLine(id: 1, kind: .addition, text: "+# a note")
        ]
        let built = await DiffText.build(lines, language: .python)

        #expect(colours(in: built.text, line: "-# a note") == 2)
        #expect(colours(in: built.text, line: "+# a note") == 2)
    }

    private func colours(in text: NSAttributedString, line: String) -> Int {
        let range = (text.string as NSString).range(of: line)
        var found: Set<NSColor> = []
        text.enumerateAttribute(.foregroundColor, in: range) { value, _, _ in
            if let colour = value as? NSColor { found.insert(colour) }
        }
        return found.count
    }
}
