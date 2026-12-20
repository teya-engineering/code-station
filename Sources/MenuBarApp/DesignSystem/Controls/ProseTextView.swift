import AppKit
import SwiftUI
import StationCore

// MARK: - What is not prose

// Prompts, replies and commit messages are prose with code dropped into them. The system
// spell checker reads every run of letters as a word, so the code would be underlined
// throughout. These are the runs it is kept away from.
enum ProseSpelling {
    private static let patterns: [NSRegularExpression] = [
        // Fenced code, closed or still being typed, then inline code.
        #"```[\s\S]*?(?:```|\z)"#,
        #"`[^`\n]+`"#,
        // A task's {{hole}}.
        #"\{\{[^}\n]*\}\}"#,
        // Anything with a slash or an at sign in it: paths, URLs, /commands, emails,
        // @mentions, and/or. A slash inside a sentence is rare enough to give up.
        #"\S*[/\\@]\S*"#,
        // A command-line flag.
        #"(?<!\S)--?[A-Za-z][\w-]*"#,
        // A file name or a dotted name such as Foo.bar.
        #"\b[\w-]+(?:\.[\w-]+)*\.[A-Za-z][A-Za-z0-9]*\b"#,
        // camelCase and PascalCase with a capital inside the word.
        #"\b[A-Za-z][a-z0-9]*[A-Z][A-Za-z0-9]*\b"#,
        // snake_case, words with digits in them, and SCREAMING_CASE.
        #"\b\w*_\w*\b"#,
        #"\b[A-Za-z]*[0-9][A-Za-z0-9]*\b"#,
        #"\b[A-Z]{2,}\b"#,
        // An issue or PR number, and a tag in angle brackets.
        #"#\w+"#,
        #"<[^>\n]+>"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func skippedRanges(in text: String) -> [NSRange] {
        let whole = NSRange(location: 0, length: (text as NSString).length)
        return patterns.flatMap { $0.matches(in: text, range: whole).map(\.range) }
    }
}

// MARK: - The text view

// The base for every field a person writes prose in. It underlines misspelt words with the
// system's own spell checker, so the words learnt in Notes or Mail are known here too, but
// never corrects one: a prompt is half code, and a correction would quietly change it.
//
// A right-click opens the app's menu instead of AppKit's, with the spelling guesses first
// when the click lands on an underlined word.
class ProseTextView: NSTextView {
    var checksSpelling = false {
        didSet {
            guard checksSpelling != oldValue else { return }
            applySpelling()
        }
    }

    // Runs that only this field knows are not prose, such as a highlighted keyword.
    var additionalSkips: ((String) -> [NSRange])?
    // Opens a menu at a point measured from the top of the window. Without one, a
    // right-click opens nothing, since AppKit's own menu is not the app's.
    var onContextMenu: (([MenuEntry], CGPoint) -> Void)?

    private var skips: (text: String, ranges: [NSRange])?

    // Called once the view is built. A field turns spelling on afterwards.
    func configureProse() {
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isGrammarCheckingEnabled = false
        isContinuousSpellCheckingEnabled = checksSpelling
    }

    private func applySpelling() {
        isContinuousSpellCheckingEnabled = checksSpelling
        let whole = NSRange(location: 0, length: (string as NSString).length)
        if checksSpelling {
            recheckSpelling()
        } else {
            setSpellingState(0, range: whole)
        }
    }

    private func recheckSpelling() {
        guard checksSpelling else { return }
        checkText(in: NSRange(location: 0, length: (string as NSString).length),
                  types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:])
    }

    // Every mark the checker makes comes through here, which makes this the one place to
    // turn down the ones that land on code.
    override func setSpellingState(_ value: Int, range: NSRange) {
        guard value != 0, isSkipped(range) else {
            return super.setSpellingState(value, range: range)
        }
        super.setSpellingState(0, range: range)
    }

    private func isSkipped(_ range: NSRange) -> Bool {
        skippedRanges().contains { NSIntersectionRange($0, range).length > 0 }
    }

    private func skippedRanges() -> [NSRange] {
        let text = string
        if let skips, skips.text == text { return skips.ranges }
        let ranges = ProseSpelling.skippedRanges(in: text) + (additionalSkips?(text) ?? [])
        skips = (text, ranges)
        return ranges
    }

    // A field's own skips can change without the text changing, such as a keyword that
    // is only coloured for one agent.
    func invalidateSkips() {
        skips = nil
    }

    // MARK: Right-click

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let onContextMenu, let content = window?.contentView else { return nil }
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        let point = convert(event.locationInWindow, from: nil)
        let entries = spellingEntries(at: point) + editingEntries()
        onContextMenu(entries, FrameAnchor.fromTop(content.convert(event.locationInWindow, from: nil),
                                                   in: content))
        return nil
    }

    // The underlined word under the point, if there is one.
    private func misspeltWord(at point: CGPoint) -> NSRange? {
        guard let layoutManager, let textContainer else { return nil }
        let local = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer,
                                             fractionOfDistanceThroughGlyph: &fraction)
        // A point past the end of a line still finds that line's last glyph.
        let box = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1),
                                             in: textContainer)
        guard box.insetBy(dx: -2, dy: 0).contains(local) else { return nil }
        return misspeltWord(containing: layoutManager.characterIndexForGlyph(at: glyph))
    }

    // The whole underlined word around a character. The longest range is asked for, since
    // any other temporary attribute, such as a highlight's colour, splits the mark into
    // pieces as short as a letter.
    func misspeltWord(containing index: Int) -> NSRange? {
        let length = (string as NSString).length
        guard checksSpelling, isEditable, let layoutManager, index < length else { return nil }
        var word = NSRange()
        let state = layoutManager.temporaryAttribute(.spellingState, atCharacterIndex: index,
                                                     longestEffectiveRange: &word,
                                                     in: NSRange(location: 0, length: length)) as? Int
        guard let state, state & NSAttributedString.SpellingState.spelling.rawValue != 0 else { return nil }
        return word
    }

    private func spellingEntries(at point: CGPoint) -> [MenuEntry] {
        guard let range = misspeltWord(at: point) else { return [] }
        // A click inside what is already selected keeps it, the way Notes does. Anywhere
        // else the word is selected, so it is plain which word the guesses are for.
        if NSIntersectionRange(selectedRange(), range).length == 0 { setSelectedRange(range) }
        let word = (string as NSString).substring(with: range)
        let checker = NSSpellChecker.shared
        let tag = spellCheckerDocumentTag
        let guesses = checker.guesses(forWordRange: range, in: string, language: nil,
                                      inSpellDocumentWithTag: tag) ?? []

        var entries: [MenuEntry] = guesses.prefix(5).map { guess in
            .item(guess, kind: .primary) { [weak self] in self?.replace(range, of: word, with: guess) }
        }
        if entries.isEmpty { entries.append(.note("No guesses for “\(word)”")) }
        entries.append(.separator)
        entries.append(.item("Learn Spelling") { [weak self] in
            checker.learnWord(word)
            self?.afterMenu { $0.recheckSpelling() }
        })
        entries.append(.item("Ignore Spelling") { [weak self] in
            checker.ignoreWord(word, inSpellDocumentWithTag: tag)
            self?.afterMenu { $0.recheckSpelling() }
        })
        entries.append(.separator)
        return entries
    }

    // Replaced as one edit, so undo puts the misspelt word back. The text may have moved
    // on while the menu was open, and then the guess no longer belongs where it was.
    private func replace(_ range: NSRange, of word: String, with guess: String) {
        afterMenu { view in
            let text = view.string as NSString
            guard NSMaxRange(range) <= text.length, text.substring(with: range) == word else { return }
            view.insertText(guess, replacementRange: range)
        }
    }

    private func editingEntries() -> [MenuEntry] {
        func entry(_ label: String, _ action: Selector, _ shortcut: String) -> MenuEntry {
            let probe = NSMenuItem(title: label, action: action, keyEquivalent: "")
            return .item(label, detail: shortcut, disabled: !validateMenuItem(probe)) { [weak self] in
                self?.afterMenu { NSApp.sendAction(action, to: $0, from: nil) }
            }
        }
        return [
            entry("Cut", #selector(cut(_:)), "⌘X"),
            entry("Copy", #selector(copy(_:)), "⌘C"),
            entry("Paste", #selector(paste(_:)), "⌘V"),
            .separator,
            entry("Select All", #selector(selectAll(_:)), "⌘A"),
        ]
    }

    // The menu holds the keyboard while it is open. The field takes it back before the
    // action runs, so the edit lands with the caret where the person left it.
    private func afterMenu(_ action: @escaping (ProseTextView) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            action(self)
        }
    }
}
