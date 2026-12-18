import Foundation

// A shell line read just well enough to say where it works: which folders it moves into
// and which paths it names. It is not a parser. Quotes are honoured, so a quoted `>` or
// `;` is plain text, but globbing and variables are left as the words they look like,
// because every reader of this only wants paths spelled out in full, and a guess at
// anything cleverer would name folders the line never touched.
package enum ShellLine {
    package enum Redirect: Equatable {
        case write
        case read
    }

    package struct Word: Equatable {
        package var text: String
        // Set for the target of a `>` or `<`, which is a file the line writes or reads
        // rather than an argument to the command in front of it.
        package var redirect: Redirect?

        package init(text: String, redirect: Redirect? = nil) {
            self.text = text
            self.redirect = redirect
        }

        package var isRedirect: Bool { redirect != nil }
    }

    // The line cut into commands at every unquoted `;`, `|`, `&`, `(`, `)`, backtick and
    // line break, each command cut into words. A heredoc's body is text fed to a command,
    // not more commands, so it is skipped, and so is its end marker. A redirect to another
    // file descriptor, as in `2>&1`, names no file and is dropped.
    package static func segments(_ command: String) -> [[Word]] {
        var reader = Reader(Array(unwrapped(command)))
        return reader.read()
    }

    // Every word of the line in order, segments run together.
    package static func words(_ command: String) -> [String] {
        segments(command).flatMap { $0.map(\.text) }
    }

    // Codex reports a command as the shell it ran it under: `/bin/zsh -lc "cd x && ..."`.
    // What matters is the line inside, so the wrapper is taken off.
    package static func unwrapped(_ command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = trimmed.firstMatch(of: #/^\S*\b(?:ba|z)?sh\s+-l?c\s+/#) else { return trimmed }
        var inner = String(trimmed[match.range.upperBound...])
        if let first = inner.first, first == "\"" || first == "'", inner.last == first, inner.count >= 2 {
            inner = String(inner.dropFirst().dropLast())
        }
        return inner
    }

    private struct Reader {
        // What the next word is, when an operator in front of it says.
        enum Next {
            case word
            case target(Redirect)
            case descriptorOrFile
            case heredocMarker(stripsTabs: Bool)
            case hereString
        }

        let characters: [Character]
        var i = 0
        var segments: [[Word]] = []
        var words: [Word] = []
        var text = ""
        var started = false
        var next = Next.word
        var heredocs: [(marker: String, stripsTabs: Bool)] = []

        init(_ characters: [Character]) { self.characters = characters }

        mutating func read() -> [[Word]] {
            while i < characters.count {
                let c = characters[i]
                switch c {
                case "'":
                    started = true
                    i += 1
                    while i < characters.count, characters[i] != "'" {
                        text.append(characters[i])
                        i += 1
                    }
                case "\"":
                    started = true
                    i += 1
                    while i < characters.count, characters[i] != "\"" {
                        if characters[i] == "\\", i + 1 < characters.count { i += 1 }
                        text.append(characters[i])
                        i += 1
                    }
                case "\\":
                    if i + 1 < characters.count, characters[i + 1] != "\n" {
                        text.append(characters[i + 1])
                        started = true
                    }
                    i += 1
                case " ", "\t":
                    endWord()
                case "\n":
                    endWord()
                    endSegment()
                    skipHeredocBodies()
                case "&" where peek(1) == ">":
                    endWord()
                    i += peek(2) == ">" ? 2 : 1
                    next = .target(.write)
                case ";", "|", "&", "(", ")", "`":
                    endWord()
                    endSegment()
                case ">", "<":
                    redirectOperator(c)
                default:
                    text.append(c)
                    started = true
                }
                i += 1
            }
            endWord()
            endSegment()
            return segments
        }

        // Leaves `i` on the operator's last character.
        mutating func redirectOperator(_ c: Character) {
            // `2>` names the descriptor it sends, which is not a word of the command.
            if started, !text.isEmpty, text.allSatisfy(\.isNumber) {
                text = ""
                started = false
            } else {
                endWord()
            }
            if c == "<", peek(1) == "<" {
                if peek(2) == "<" {
                    i += 2
                    next = .hereString
                } else {
                    i += 1
                    let stripsTabs = peek(1) == "-"
                    if stripsTabs { i += 1 }
                    next = .heredocMarker(stripsTabs: stripsTabs)
                }
                return
            }
            if peek(1) == "&" {
                i += 1
                next = .descriptorOrFile
                return
            }
            if c == ">", peek(1) == ">" || peek(1) == "|" { i += 1 }
            if c == "<", peek(1) == ">" {
                i += 1
                next = .target(.write)
                return
            }
            next = .target(c == ">" ? .write : .read)
        }

        mutating func endWord() {
            defer {
                text = ""
                started = false
            }
            guard started else { return }
            let kind = next
            next = .word
            switch kind {
            case .word:
                words.append(Word(text: text))
            case .target(let redirect):
                words.append(Word(text: text, redirect: redirect))
            case .descriptorOrFile:
                if text != "-", !text.allSatisfy(\.isNumber) {
                    words.append(Word(text: text, redirect: .write))
                }
            case .heredocMarker(let stripsTabs):
                heredocs.append((text, stripsTabs))
            case .hereString:
                break
            }
        }

        mutating func endSegment() {
            if !words.isEmpty { segments.append(words) }
            words = []
            next = .word
        }

        // Called with `i` on a line break. Leaves `i` on the line break that ends the last
        // body, so the loop goes on from the line after it.
        mutating func skipHeredocBodies() {
            while !heredocs.isEmpty {
                let (marker, stripsTabs) = heredocs.removeFirst()
                while i < characters.count {
                    var end = i + 1
                    while end < characters.count, characters[end] != "\n" { end += 1 }
                    var line = String(characters[(i + 1)..<min(end, characters.count)])
                    i = end
                    if stripsTabs { line = String(line.drop { $0 == "\t" }) }
                    if line == marker { break }
                }
            }
        }

        func peek(_ offset: Int) -> Character? {
            i + offset < characters.count ? characters[i + offset] : nil
        }
    }
}
