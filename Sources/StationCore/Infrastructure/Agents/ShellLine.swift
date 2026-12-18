import Foundation

// A shell line read just well enough to say where it works: which folders it moves into
// and which paths it names. It is not a parser. Quoting, globbing and variables are left
// as the words they look like, because every reader of this only wants paths spelled out
// in full, and a guess at anything cleverer would name folders the line never touched.
package enum ShellLine {
    package struct Word: Equatable {
        package var text: String
        // The target of a `>` or `<`, which is a file the line writes or reads rather
        // than an argument to the command in front of it.
        package var isRedirect = false
    }

    // The line cut at every `;`, `|`, `&`, `(` and `)`, each piece cut into words. A
    // redirect keeps its target in the same word as the operator, so "2>/dev/null" would
    // otherwise read as a path of its own; the operator is dropped and the word after a
    // bare one is marked as its target.
    package static func segments(_ command: String) -> [[Word]] {
        unwrapped(command)
            .split(whereSeparator: { "|;&()\n".contains($0) })
            .map { piece in
                var words: [Word] = []
                var redirectNext = false
                for token in piece.split(whereSeparator: \.isWhitespace) {
                    var text = String(token)
                    var isRedirect = redirectNext
                    redirectNext = false
                    if let operatorIndex = text.lastIndex(where: { $0 == ">" || $0 == "<" }) {
                        text = String(text[text.index(after: operatorIndex)...])
                        isRedirect = true
                        if text.isEmpty { redirectNext = true }
                    }
                    words.append(Word(text: text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`")),
                                      isRedirect: isRedirect))
                }
                return words
            }
            .filter { !$0.isEmpty }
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
}
