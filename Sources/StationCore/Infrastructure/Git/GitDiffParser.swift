import Foundation

// Readers for what git prints: status, name-status and numstat records, and unified diffs.
extension GitInspector {

    // After git rm --cached, one path can have two records. A single diff would
    // hide one side, and discarding both would restore the file then trash it.
    package static func statusByPath(_ status: Git.Output) throws(GitFailure) -> [String: GitChange] {
        guard status.ok else { throw GitFailure(message: status.failureMessage) }
        guard !status.truncated else { throw GitFailure(message: "Git did not return the full list of changes.") }

        var files: [String: GitChange] = [:]
        for file in parseStatus(status.text) {
            if let other = files.updateValue(file, forKey: file.path) {
                switch (other.kind, file.kind) {
                case (.deleted, .untracked), (.untracked, .deleted):
                    throw GitFailure(message: "Git has a staged deletion and an untracked file at \(file.path). "
                                     + "Resolve this in Git and refresh.")
                default:
                    throw GitFailure(message: "Git lists more than one change for \(file.path). "
                                     + "Resolve this in Git and refresh.")
                }
            }
        }
        return files
    }

    // Porcelain v1 records are "XY path", NUL separated. A rename adds a second record
    // holding the old path.
    static func parseStatus(_ text: String) -> [GitChange] {
        let records = text.components(separatedBy: "\0")
        var files: [GitChange] = []
        var i = 0
        while i < records.count {
            let entry = Array(records[i])
            i += 1
            guard entry.count > 3 else { continue }
            let index = entry[0]
            let worktree = entry[1]
            let path = String(entry[3...])

            var original: String?
            if index == "R" || index == "C" || worktree == "R" || worktree == "C" {
                guard i < records.count else { break }
                original = records[i]
                i += 1
            }

            let untracked = index == "?" && worktree == "?"
            let conflicted = index == "U" || worktree == "U"
                || (index == "A" && worktree == "A") || (index == "D" && worktree == "D")

            let kind: GitStatusKind
            if untracked {
                kind = .untracked
            } else if conflicted {
                kind = .conflicted
            } else {
                kind = self.kind(from: index == " " ? worktree : index)
            }

            files.append(GitChange(
                path: path,
                originalPath: original,
                kind: kind,
                isStaged: !untracked && index != " ",
                isUnstaged: untracked || worktree != " ",
                added: nil,
                removed: nil,
                isBinary: false))
        }
        return files
    }

    // --name-status -z records are a status then a path, NUL separated. A rename or a
    // copy carries a score in its status and the old path before the new one.
    package static func parseNameStatus(_ text: String) -> [(path: String, originalPath: String?, kind: GitStatusKind)] {
        let records = text.components(separatedBy: "\0")
        var entries: [(path: String, originalPath: String?, kind: GitStatusKind)] = []
        var i = 0
        while i + 1 < records.count {
            guard let letter = records[i].first else { i += 1; continue }
            if letter == "R" || letter == "C" {
                guard i + 2 < records.count else { break }
                entries.append((records[i + 2], records[i + 1], kind(from: letter)))
                i += 3
            } else {
                entries.append((records[i + 1], nil, kind(from: letter)))
                i += 2
            }
        }
        return entries
    }

    private static func kind(from letter: Character) -> GitStatusKind {
        switch letter {
        case "A", "C": .added
        case "D": .deleted
        case "R": .renamed
        default: .modified
        }
    }

    // numstat -z records are "added\tremoved\tpath". A rename leaves the path empty and
    // puts the old and new paths in the two records that follow.
    package static func parseNumstat(_ text: String) -> [(path: String, added: Int?, removed: Int?)] {
        let records = text.components(separatedBy: "\0")
        var entries: [(String, Int?, Int?)] = []
        var i = 0
        while i < records.count {
            let parts = records[i].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            i += 1
            guard parts.count >= 3 else { continue }
            // git writes "-" for both counts when the file is binary.
            let added = Int(parts[0])
            let removed = Int(parts[1])
            var path = parts[2]
            if path.isEmpty {
                guard i + 1 < records.count else { break }
                i += 1
                path = records[i]
                i += 1
            }
            guard !path.isEmpty else { continue }
            entries.append((path, added, removed))
        }
        return entries
    }

    // What one pass over git's output found. Gap rows are ours rather than git's, so
    // they are counted apart from the diff's own rows.
    package struct ParsedDiff {
        package var lines: [DiffLine] = []
        package var total = 0
        package var extra = 0
        package var binary = false

        package init(lines: [DiffLine] = [], total: Int = 0, extra: Int = 0, binary: Bool = false) {
            self.lines = lines
            self.total = total
            self.extra = extra
            self.binary = binary
        }

        package var truncated: Bool { total > lines.count - extra }
    }

    // Header lines before the first hunk are noise we already show elsewhere, so they are
    // dropped. Once inside a hunk every line is classified by its first character only:
    // a removed line whose own text starts with "--" would otherwise look like a header.
    package static func parse(
        _ text: String, startingAt offset: Int, limit: Int,
        revision: DiffRevision, path defaultPath: String,
        lineCount: ((String) -> Int?)? = nil
    ) -> ParsedDiff {
        var result = ParsedDiff()
        var inHunk = false
        var path = defaultPath
        // Where the new side of the file has got to, so a hunk starting further down
        // says how many unchanged lines the diff skipped over.
        var nextNewLine = 1
        // An added file is shown whole, so it has no tail left to offer.
        var whole = false
        // Unchanged lines since the last change in the current hunk. Git follows the last
        // change with as many as it has been asked for, so fewer means the file ended.
        // Exactly that many can mean either, so then the file itself is measured.
        var trailingContext = 0
        var reachedEnd = false
        var gapID = 0

        // A row for lines the diff left out. It goes where the hole is, so it keeps
        // sitting between the lines shown on either side of it however it is opened.
        func openGap(from start: Int, count: Int?) {
            if let count, count <= 0 { return }
            guard result.lines.count < limit else { return }
            result.extra += 1
            result.lines.append(DiffLine(
                id: offset + result.lines.count, kind: .gap, text: "",
                gap: DiffGap(revision: revision, path: path, id: gapID,
                             start: start, count: count)))
            gapID += 1
        }

        // Whatever the file has after its last hunk. A deleted file has no new side to
        // read, and its hunks never move the new line count off the start.
        func openTail() {
            guard inHunk, !whole, nextNewLine > 1, !reachedEnd,
                  trailingContext >= GitInspector.diffContext else { return }
            if let length = lineCount?(path), nextNewLine > length { return }
            openGap(from: nextNewLine, count: nil)
        }

        // Dropping the output's final newline up front means every line left is git's,
        // including an empty one: with `diff.suppressBlankEmpty` git writes a blank
        // unchanged line without its leading space.
        let body = text.hasSuffix("\n") ? text.dropLast() : Substring(text)
        for raw in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("diff --git") {
                // Start of another file in the same output: back to header lines.
                openTail()
                inHunk = false
                whole = false
                trailingContext = 0
                reachedEnd = false
                path = fileName(fromDiffHeader: line)
                nextNewLine = 1
                continue
            }
            if !inHunk {
                if line.hasPrefix("@@") {
                    inHunk = true
                } else if line.hasPrefix("Binary files") || line.hasPrefix("GIT binary patch") {
                    result.binary = true
                    break
                } else if line.hasPrefix("+++ ") {
                    // Names the new side exactly, where the header line can be ambiguous.
                    if let name = fileName(fromSideHeader: line) { path = name }
                    continue
                } else if line.hasPrefix("rename from") || line.hasPrefix("rename to")
                            || line.hasPrefix("new file mode") || line.hasPrefix("deleted file mode") {
                    if line.hasPrefix("new file mode") { whole = true }
                    result.total += 1
                    if result.lines.count < limit {
                        result.lines.append(DiffLine(id: offset + result.lines.count,
                                                     kind: .meta, text: line))
                    }
                    continue
                } else {
                    continue
                }
            }

            let kind: DiffLine.Kind
            switch line.first {
            case "@": kind = .hunk
            case "+": kind = .addition
            case "-": kind = .deletion
            case "\\": kind = .meta
            default: kind = .context
            }

            switch kind {
            case .hunk, .addition, .deletion: trailingContext = 0
            case .context: trailingContext += 1
            // "\ No newline at end of file" only follows a file's last line.
            case .meta: reachedEnd = true
            default: break
            }

            if kind == .hunk, let range = newSideRange(ofHunk: line) {
                // A hunk that only removes lines is written as sitting after a line
                // rather than at one, so the first line it shows is the next one.
                let firstShown = range.count == 0 ? range.start + 1 : range.start
                openGap(from: nextNewLine, count: firstShown - nextNewLine)
                nextNewLine = max(nextNewLine, firstShown + range.count)
            }

            result.total += 1
            if result.lines.count < limit {
                result.lines.append(DiffLine(id: offset + result.lines.count, kind: kind,
                                             text: clean(line)))
            }
        }

        openTail()
        return result
    }

    // "@@ -12,7 +34,9 @@ trailing" says the new side starts at line 34 and covers 9
    // lines. A missing count means one line.
    private static func newSideRange(ofHunk line: String) -> (start: Int, count: Int)? {
        let fields = line.split(separator: " ")
        guard fields.count >= 3, fields[2].hasPrefix("+") else { return nil }
        let numbers = fields[2].dropFirst().split(separator: ",")
        guard let start = Int(numbers[0]) else { return nil }
        guard numbers.count > 1 else { return (start, 1) }
        guard let count = Int(numbers[1]) else { return nil }
        return (start, count)
    }

    // "diff --git a/old b/new" names the file; the b side is where it lives now. Paths
    // with unusual characters arrive quoted, so the quote is part of the marker then.
    private static func fileName(fromDiffHeader line: String) -> String {
        if let range = line.range(of: " \"b/") {
            return unquoted("\"" + line[range.upperBound...])
        }
        if let range = line.range(of: " b/") {
            return String(line[range.upperBound...])
        }
        return line
    }

    // "--- a/old.txt" and "+++ b/new.txt" name each side on a line of their own, so unlike
    // the header they cannot be misread when the name holds " b/". Git ends the line with
    // a tab when the name has a space, and the side a file does not have is /dev/null.
    package static func fileName(fromSideHeader line: String) -> String? {
        var name = String(line.dropFirst(4))
        if name.hasSuffix("\t") { name.removeLast() }
        name = unquoted(name)
        guard name.hasPrefix("a/") || name.hasPrefix("b/") else { return nil }
        return String(name.dropFirst(2))
    }

    // Git writes a name with unusual characters as a C string: in quotes, with escapes,
    // and with every byte outside ASCII as three octal digits ("caf\303\251.txt").
    package static func unquoted(_ name: String) -> String {
        guard name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") else { return name }
        let inner = Array(name.utf8.dropFirst().dropLast())
        var bytes: [UInt8] = []
        var i = 0
        while i < inner.count {
            let byte = inner[i]
            i += 1
            guard byte == UInt8(ascii: "\\"), i < inner.count else {
                bytes.append(byte)
                continue
            }
            let escaped = inner[i]
            i += 1
            switch escaped {
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var value = Int(escaped - UInt8(ascii: "0"))
                for _ in 0..<2 where i < inner.count
                    && (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(inner[i]) {
                    value = value * 8 + Int(inner[i] - UInt8(ascii: "0"))
                    i += 1
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
            case UInt8(ascii: "n"): bytes.append(10)
            case UInt8(ascii: "t"): bytes.append(9)
            case UInt8(ascii: "r"): bytes.append(13)
            case UInt8(ascii: "a"): bytes.append(7)
            case UInt8(ascii: "b"): bytes.append(8)
            case UInt8(ascii: "f"): bytes.append(12)
            case UInt8(ascii: "v"): bytes.append(11)
            default: bytes.append(escaped)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Very long lines (minified files) are the other way a diff can stall layout.
    private static let lineCharacterLimit = 2000

    package static func clean(_ line: String) -> String {
        var text = line.replacingOccurrences(of: "\t", with: "    ")
        text = text.replacingOccurrences(of: "\r", with: "")
        if text.count > lineCharacterLimit {
            text = String(text.prefix(lineCharacterLimit)) + " …"
        }
        return text
    }
}
