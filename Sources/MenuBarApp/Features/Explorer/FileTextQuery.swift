import Foundation
import StationCore

// How the typed text is read.
struct FileTextSearchOptions: Equatable, Sendable {
    var matchCase = false
    var wholeWords = false
    // The text is a regular expression rather than the characters to look for.
    var pattern = false

    var isOn: Bool { matchCase || wholeWords || pattern }
}

// Which files are searched. A file is in when it has one of the types or matches one of
// the names, and every file is in while both lists are empty. Both keep the order they
// were picked in, since that is the order their chips are shown in.
struct FileTypeFilter: Equatable, Sendable {
    // File extensions, in lower case and without the dot.
    private(set) var kinds: [String] = []
    // Names with `*` for any run of characters and `?` for one, such as `*Test.java`.
    private(set) var names: [String] = []

    var isOn: Bool { !kinds.isEmpty || !names.isEmpty }

    func allows(_ file: FileNode) -> Bool {
        guard isOn else { return true }
        return kinds.contains(file.kind) || names.contains { Self.name(file.name, matches: $0) }
    }

    mutating func toggle(kind: String) {
        if let index = kinds.firstIndex(of: kind) {
            kinds.remove(at: index)
        } else {
            kinds.append(kind)
        }
    }

    mutating func add(name: String) {
        guard !names.contains(name) else { return }
        names.append(name)
    }

    mutating func remove(name: String) {
        names.removeAll { $0 == name }
    }

    // What is searched, as it reads in a sentence: ".md, .sql and *Test.java".
    var words: String {
        let all = kinds.map { "." + $0 } + names
        guard all.count > 1 else { return all.first ?? "" }
        return all.dropLast().joined(separator: ", ") + " and " + all[all.count - 1]
    }

    static func name(_ name: String, matches glob: String) -> Bool {
        let name = Array(name.lowercased()), glob = Array(glob.lowercased())
        var n = 0, g = 0
        // Where the last `*` was, and how much of the name it has taken so far. When the
        // rest stops matching, the star takes one more character and the rest is tried again.
        var star: Int?
        var taken = 0
        while n < name.count {
            if g < glob.count, glob[g] == "?" || glob[g] == name[n] {
                n += 1
                g += 1
            } else if g < glob.count, glob[g] == "*" {
                star = g
                taken = n
                g += 1
            } else if let star {
                g = star + 1
                taken += 1
                n = taken
            } else {
                return false
            }
        }
        while g < glob.count, glob[g] == "*" { g += 1 }
        return g == glob.count
    }
}

// What the reader typed into the file type field, read both ways it can be meant: as a
// type to find in the list, and as a name to filter by when it is no known type.
struct FileTypeEntry: Equatable {
    let kind: String
    let name: String

    init?(typed: String) {
        let typed = typed.trimmed
        guard !typed.isEmpty else { return nil }
        var bare = typed.lowercased()
        if bare.hasPrefix("*.") { bare.removeFirst(2) } else if bare.hasPrefix(".") { bare.removeFirst() }
        kind = bare
        let isWildcard = typed.contains("*") || typed.contains("?")
        // A dot inside the text makes it a whole file name, such as `pom.xml`. A bare word
        // is an extension.
        let isFileName = typed.contains(".") && !typed.hasPrefix(".")
        name = isWildcard || isFileName ? typed : "*." + bare
    }
}

// How many of the searched files have each type, most common first.
struct FileKindCount: Equatable, Sendable, Identifiable {
    let kind: String
    let files: Int

    var id: String { kind }

    static func counts(in documents: [FileTextDocument]) -> [FileKindCount] {
        var counts: [String: Int] = [:]
        for document in documents where !document.file.kind.isEmpty {
            counts[document.file.kind, default: 0] += 1
        }
        return counts.map { FileKindCount(kind: $0.key, files: $0.value) }
            .sorted { $0.files != $1.files ? $0.files > $1.files : $0.kind < $1.kind }
    }
}

// Everything that decides what a search finds. Two searches with the same value give the
// same lines.
struct FileTextQuery: Equatable, Sendable {
    var text: String
    var options = FileTextSearchOptions()
    var types = FileTypeFilter()
}

struct FileTextPatternError: Error, Equatable {
    // One short sentence saying what is wrong with the pattern.
    let reason: String
}

// Finds the typed text under the options in force. Plain text is found with a string
// search. Whole words and patterns go through a regular expression.
struct FileTextMatcher: Sendable {
    enum Hit: Equatable {
        case found(NSRange)
        case none
        case outOfTime
    }

    // How long one file may take. A pattern can be written so that every extra character
    // of a line doubles the work, and one such file must not hold up the rest.
    static let fileBudget: Duration = .milliseconds(400)

    private let text: String
    private let compare: NSString.CompareOptions
    private let regex: NSRegularExpression?

    init(_ text: String, options: FileTextSearchOptions) throws(FileTextPatternError) {
        self.text = text
        compare = options.matchCase ? [] : .caseInsensitive
        guard options.pattern || options.wholeWords else {
            regex = nil
            return
        }
        var source = options.pattern ? text : NSRegularExpression.escapedPattern(for: text)
        if options.wholeWords {
            // An end that is not part of a word, such as the comma in "EUR,", has no word
            // to stop at, so only an end made of word characters is held to an edge.
            let lead = options.pattern || text.first.map(Self.isWordCharacter) == true ? #"(?<!\w)"# : ""
            let tail = options.pattern || text.last.map(Self.isWordCharacter) == true ? #"(?!\w)"# : ""
            source = "\(lead)(?:\(source))\(tail)"
        }
        do {
            regex = try NSRegularExpression(
                pattern: source,
                options: options.matchCase ? .anchorsMatchLines : [.anchorsMatchLines, .caseInsensitive])
        } catch {
            throw FileTextPatternError(reason: Self.problem(with: text))
        }
    }

    // The first hit that starts and ends between the two offsets. What lies outside them
    // is still looked at to tell where a word or a line ends.
    func firstHit(in document: String, from start: Int, to end: Int, deadline: ContinuousClock.Instant) -> Hit {
        guard !text.isEmpty, start < end else { return .none }
        let range = NSRange(location: start, length: end - start)
        guard let regex else {
            let hit = (document as NSString).range(of: text, options: compare, range: range)
            return hit.location == NSNotFound || hit.length == 0 ? .none : .found(hit)
        }

        var hit = Hit.none
        regex.enumerateMatches(
            in: document, options: [.reportProgress, .withTransparentBounds, .withoutAnchoringBounds],
            range: range
        ) { match, _, stop in
            // A pattern that can match nothing at all, such as `x*`, does so at every
            // offset. Those are passed over, since there is nothing to show, and they
            // count against the time like any other work.
            if let match, match.range.length > 0 {
                hit = .found(match.range)
                stop.pointee = true
            } else if Task.isCancelled || ContinuousClock.now >= deadline {
                hit = .outOfTime
                stop.pointee = true
            }
        }
        return hit
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    // The regular expression engine only says that a pattern is wrong. This names the
    // usual causes, which are all a part left open while the pattern is still being typed.
    static func problem(with pattern: String) -> String {
        var depth = 0
        var inSet = false
        var escaped = false
        for character in pattern {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if inSet {
                if character == "]" { inSet = false }
            } else if character == "[" {
                inSet = true
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
                if depth < 0 { return "A ) has no group to close." }
            }
        }
        if escaped { return "It ends with a backslash that escapes nothing." }
        if inSet { return "A set opened with [ is not closed." }
        if depth > 0 { return "A group opened with ( is not closed." }
        return "Part of it cannot be read."
    }
}
