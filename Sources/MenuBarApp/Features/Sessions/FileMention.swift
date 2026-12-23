import Foundation
import StationCore

// The `@word` being typed at the caret, which Claude Code reads as a file to put in front
// of the model. The CLI expands it itself, also for a prompt sent over stream-json, so
// the prompt goes as typed and only the finding of the path is the app's.
struct FileMentionQuery: Equatable {
    // From the `@` to the caret, which is also the end of the word.
    var range: NSRange
    // What follows the `@`.
    var text: String
}

// One file or folder the menu can offer.
struct FileMentionCandidate: Identifiable, Equatable, Sendable {
    // As it goes into the prompt after the `@`: relative to the session's folder, or
    // whole for a folder the session was given beside it. A folder ends in a slash.
    let path: String
    // What the menu shows, and what a query is matched against.
    let name: String
    let folder: String
    let isDirectory: Bool
    fileprivate let lowerName: String
    fileprivate let lowerShown: String
    fileprivate let lowerPath: String

    var id: String { path }

    init(path: String, shown: String, isDirectory: Bool) {
        self.path = path
        self.isDirectory = isDirectory
        let bare = isDirectory ? String(shown.dropLast()) : shown
        if let slash = bare.lastIndex(of: "/") {
            name = String(bare[bare.index(after: slash)...])
            folder = String(bare[..<slash])
        } else {
            name = bare
            folder = ""
        }
        lowerName = name.lowercased()
        lowerShown = shown.lowercased()
        lowerPath = path.lowercased()
    }
}

enum FileMention {
    // The word at the caret when it is a mention still being typed. A word only counts
    // from its start, so an address such as `me@host` never opens the menu, and only
    // while the caret is at its end, so clicking back into an old word does not either.
    // A quoted mention is already finished.
    static func typed(in text: String, caret: Int) -> FileMentionQuery? {
        let string = text as NSString
        guard caret > 0, caret <= string.length else { return nil }
        if caret < string.length, !isSpace(string.character(at: caret)) { return nil }

        var start = caret
        while start > 0, !isSpace(string.character(at: start - 1)) { start -= 1 }
        guard start < caret, string.character(at: start) == at, caret - start <= 256 else { return nil }

        let word = string.substring(with: NSRange(location: start + 1, length: caret - start - 1))
        guard !word.hasPrefix("\"") else { return nil }
        return FileMentionQuery(range: NSRange(location: start, length: caret - start), text: word)
    }

    // What goes into the prompt for a path. Claude reads a path with a space in it from
    // quotes, the way the terminal version writes it. There is no way to escape a quote
    // inside one, so the index leaves out paths holding a quote.
    static func written(_ path: String) -> String {
        path.contains(where: \.isWhitespace) ? "@\"\(path)\"" : "@\(path)"
    }

    // The nearest first: the name itself, then a name starting with the query, then one
    // holding it, then a path holding it, then the letters in order. A query with a slash
    // in it is about where the file is, so it is matched against the whole path. A folder
    // just picked is not offered again, so its contents come up as the next level. With
    // nothing typed yet the top of the folder is offered, folders first.
    static func matches(_ query: String, in index: FileMentionIndex, limit: Int = 50) -> [FileMentionCandidate] {
        let query = query.lowercased()
        if query.isEmpty {
            return index.entries
                .filter { $0.isLead && $0.isTopLevel }
                .map(\.candidate)
                .sorted { left, right in
                    left.isDirectory != right.isDirectory
                        ? left.isDirectory
                        : left.lowerName.localizedStandardCompare(right.lowerName) == .orderedAscending
                }
                .prefix(limit)
                .map { $0 }
        }

        let byPath = query.contains("/")
        var found: [(candidate: FileMentionCandidate, rank: Int)] = []
        for entry in index.entries {
            if query.hasSuffix("/"), matchedForm(of: entry.candidate, query: query) == query { continue }
            if let rank = rank(entry.candidate, query: query, byPath: byPath) {
                found.append((entry.candidate, rank))
            }
        }
        found.sort { left, right in
            if left.rank != right.rank { return left.rank < right.rank }
            let leftLength = left.candidate.lowerShown.utf8.count
            let rightLength = right.candidate.lowerShown.utf8.count
            if leftLength != rightLength { return leftLength < rightLength }
            return left.candidate.lowerShown < right.candidate.lowerShown
        }
        return found.prefix(limit).map(\.candidate)
    }

    // Close enough that return can take it: the name or the path starts with what was
    // typed. A looser match may just be a word that happens to start with `@`, such as a
    // name, so return sends the prompt instead.
    static func isClose(_ candidate: FileMentionCandidate, to query: String) -> Bool {
        let query = query.lowercased()
        guard !query.isEmpty, let rank = rank(candidate, query: query, byPath: query.contains("/"))
        else { return false }
        return rank <= 1
    }

    // A folder beside the session is written in full, so once one is picked the query is
    // that full path, and it is matched in that form.
    private static func matchedForm(of candidate: FileMentionCandidate, query: String) -> String {
        query.hasPrefix("/") ? candidate.lowerPath : candidate.lowerShown
    }

    private static func rank(_ candidate: FileMentionCandidate, query: String, byPath: Bool) -> Int? {
        let shown = matchedForm(of: candidate, query: query)
        if byPath {
            if shown.hasPrefix(query) { return 0 }
            if shown.contains("/" + query) { return 1 }
            if shown.contains(query) { return 2 }
            if isSubsequence(query, of: shown) { return 5 }
            return nil
        }
        let name = candidate.lowerName
        if name == query { return 0 }
        if name.hasPrefix(query) { return 1 }
        if name.contains(query) { return 2 }
        if shown.contains(query) { return 3 }
        if query.utf8.count > 1, isSubsequence(query, of: name) { return 4 }
        return nil
    }

    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var letters = haystack.utf8.makeIterator()
        outer: for wanted in needle.utf8 {
            while let letter = letters.next() {
                if letter == wanted { continue outer }
            }
            return false
        }
        return true
    }

    // The mentions in a prompt that name a file the session can see, to be marked the
    // way a command is. Punctuation closing a sentence is not part of the path.
    static func highlightedRanges(in text: String, known: Set<String>) -> [NSRange] {
        guard !known.isEmpty, text.contains("@"), let pattern else { return [] }
        let string = text as NSString
        var ranges: [NSRange] = []
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            let quoted = match.range(at: 1)
            if quoted.location != NSNotFound {
                if known.contains(string.substring(with: quoted)) { ranges.append(match.range) }
                continue
            }
            var bare = match.range(at: 2)
            while bare.length > 0 {
                if known.contains(string.substring(with: bare)) {
                    ranges.append(NSRange(location: match.range.location, length: bare.length + 1))
                    break
                }
                let last = string.character(at: NSMaxRange(bare) - 1)
                guard let scalar = Unicode.Scalar(last), closing.contains(scalar) else { break }
                bare.length -= 1
            }
        }
        return ranges
    }

    private static let at: unichar = 0x40
    private static let closing = CharacterSet(charactersIn: ".,;:!?)]}'")
    private static let pattern = try? NSRegularExpression(pattern: #"(?<!\S)@(?:"([^"\n]+)"|([^\s"]+))"#)

    private static func isSpace(_ unit: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}

// Every file and folder a session can mention, read once as the menu opens. In a git
// checkout the list comes from git, so what `.gitignore` leaves out (build output,
// dependencies) stays out of the menu too.
struct FileMentionIndex: Sendable {
    struct Entry: Sendable {
        let candidate: FileMentionCandidate
        // In the session's own folder rather than one it was given beside it.
        let isLead: Bool
        let isTopLevel: Bool
    }

    // Past this a monorepo would make every keystroke slow, and the file wanted is found
    // by typing more of its name anyway.
    static let limit = 100_000

    var entries: [Entry] = []
    // Every path as it can be written after the `@`, a folder with and without its slash.
    var known: Set<String> = []

    init(entries: [Entry] = []) {
        self.entries = entries
        for entry in entries {
            known.insert(entry.candidate.path)
            if entry.candidate.isDirectory { known.insert(String(entry.candidate.path.dropLast())) }
        }
    }

    // `roots` has the session's own folder first. Paths in it are written relative to it,
    // since that is where Claude runs; a folder added beside it is written in full.
    static func build(roots: [String], listing: [[String]]) -> FileMentionIndex {
        var entries: [Entry] = []
        for (position, (root, files)) in zip(roots, listing).enumerated() {
            let isLead = position == 0
            let rootName = (root as NSString).lastPathComponent
            let base = root.hasSuffix("/") ? root : root + "/"
            var folders = Set<String>()
            let files = files.filter { !$0.contains("\"") }
            for file in files {
                var cursor = file.startIndex
                while let slash = file[cursor...].firstIndex(of: "/") {
                    folders.insert(String(file[...slash]))
                    cursor = file.index(after: slash)
                }
            }
            // Sorted so the entries kept under the limit are the same each time.
            let all = folders.sorted().map { ($0, true) } + files.map { ($0, false) }
            for (relative, isDirectory) in all {
                guard entries.count < limit else { break }
                let path = isLead ? relative : base + relative
                let shown = isLead ? relative : rootName + "/" + relative
                let depth = relative.dropLast(isDirectory ? 1 : 0).contains("/")
                entries.append(Entry(candidate: FileMentionCandidate(path: path, shown: shown,
                                                                     isDirectory: isDirectory),
                                     isLead: isLead, isTopLevel: !depth))
            }
        }
        return FileMentionIndex(entries: entries)
    }

    static func load(roots: [String]) async -> FileMentionIndex {
        let git = Git.tool()
        var listing: [[String]] = []
        for root in roots {
            listing.append(await files(in: root, git: git))
            if Task.isCancelled { return FileMentionIndex() }
        }
        let built = listing
        return await Task.detached(priority: .userInitiated) {
            build(roots: roots, listing: built)
        }.value
    }

    // Relative to the root. Git answers for a checkout, and a folder outside one is walked.
    private static func files(in root: String, git: Git.Tool?) async -> [String] {
        let url = URL(fileURLWithPath: root)
        if let git {
            let output = await Task.detached(priority: .userInitiated) {
                Git.run(git, ["ls-files", "-z", "--cached", "--others", "--exclude-standard"],
                                 in: url, timeout: 10)
            }.value
            // A checkout too large to list in time would be slower still to walk, and the
            // walk would bring in what `.gitignore` leaves out.
            if output.timedOut { return [] }
            if output.ok {
                var paths = output.text.split(separator: "\0").map(String.init)
                // A list cut short ends partway through a path.
                if output.truncated, !paths.isEmpty { paths.removeLast() }
                var seen = Set<String>()
                return paths.filter { seen.insert($0).inserted }
            }
        }
        let base = url.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return await FileTree.files(beneath: url, includeHidden: false, limit: FileMentionIndex.limit).compactMap { node in
            let path = node.url.standardizedFileURL.path
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
        }
    }
}
