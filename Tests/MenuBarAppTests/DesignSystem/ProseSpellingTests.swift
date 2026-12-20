import AppKit
import Testing
@testable import MenuBarApp

// Prose fields check spelling with the system checker but keep it off the code dropped
// into a prompt.
@MainActor
struct ProseSpellingTests {

    private func skipped(_ text: String) -> Set<String> {
        let string = text as NSString
        return Set(ProseSpelling.skippedRanges(in: text).map { string.substring(with: $0) })
    }

    private func isSkipped(_ word: String, in text: String) -> Bool {
        let target = (text as NSString).range(of: word)
        return ProseSpelling.skippedRanges(in: text).contains {
            NSIntersectionRange($0, target).length == target.length
        }
    }

    @Test func leavesCodeAlone() {
        let text = "Run `swfit bild` on Sources/MenuBarApp/Fields.swift with --disable-sandbox, then /reviw"
        #expect(isSkipped("swfit bild", in: text))
        #expect(isSkipped("Sources/MenuBarApp/Fields.swift", in: text))
        #expect(isSkipped("--disable-sandbox", in: text))
        #expect(isSkipped("/reviw", in: text))
    }

    @Test func leavesIdentifiersAlone() {
        let text = "Rename menuPresenter to MenuPresentr and keep spell_chek, utf8 and HTTPS"
        for word in ["menuPresenter", "MenuPresentr", "spell_chek", "utf8", "HTTPS"] {
            #expect(isSkipped(word, in: text), "\(word)")
        }
    }

    @Test func leavesLinksHolesAndReferencesAlone() {
        let text = "See https://exmple.com/a for {{ticekt}}, ask @someone about #1234 and <Viewr>"
        for word in ["https://exmple.com/a", "{{ticekt}}", "@someone", "#1234", "<Viewr>"] {
            #expect(isSkipped(word, in: text), "\(word)")
        }
    }

    @Test func coversAFenceStillBeingTyped() {
        let text = "Here:\n```\nlet vlaue = 1\n"
        #expect(isSkipped("let vlaue = 1", in: text))
    }

    @Test func checksPlainWords() {
        #expect(skipped("Please fix the smple sentnce in the README").allSatisfy {
            !$0.contains("smple") && !$0.contains("sentnce")
        })
    }

    @Test func textViewMarksWordsButNotCode() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ProseTextView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(view)
        view.configureProse()
        view.string = "A smple prompt about `smple` in fooBarr"
        view.checksSpelling = true

        // The checker answers on the run loop rather than in the call.
        let marked = settle { misspelt(in: view) }
        #expect(marked == ["smple"])
        #expect(!view.isAutomaticSpellingCorrectionEnabled)

        view.checksSpelling = false
        #expect(misspelt(in: view).isEmpty)
    }

    // A highlight's colour over part of a word splits the spelling mark into pieces, and
    // the word under a right-click must still be the whole word, not the letter clicked.
    @Test func theWordUnderAClickIsWholeWhenAColourSplitsItsMark() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ProseTextView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(view)
        view.configureProse()
        view.string = "Fix the smple bug"
        view.checksSpelling = true
        #expect(settle { misspelt(in: view) } == ["smple"])

        let word = (view.string as NSString).range(of: "smple")
        view.layoutManager?.addTemporaryAttribute(.foregroundColor, value: NSColor.red,
                                                  forCharacterRange: NSRange(location: word.location + 2, length: 1))
        var piece = NSRange()
        _ = view.layoutManager?.temporaryAttribute(.spellingState, atCharacterIndex: word.location + 2,
                                                   effectiveRange: &piece)
        #expect(piece.length < word.length)

        #expect(view.misspeltWord(containing: word.location + 2) == word)
        #expect(view.misspeltWord(containing: (view.string as NSString).range(of: "bug").location) == nil)
    }

    private func settle(_ read: () -> [String]) -> [String] {
        let deadline = Date().addingTimeInterval(3)
        var found = read()
        while found.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            found = read()
        }
        return found
    }

    private func misspelt(in view: NSTextView) -> [String] {
        guard let layoutManager = view.layoutManager else { return [] }
        let text = view.string as NSString
        var words: [String] = []
        var index = 0
        while index < text.length {
            var range = NSRange()
            let state = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index,
                                                         effectiveRange: &range) as? Int
            if let state, state != 0 { words.append(text.substring(with: range)) }
            index = max(NSMaxRange(range), index + 1)
        }
        return words
    }
}
