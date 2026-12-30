import Foundation
import StationCore

// One commit as blame names it: enough to label a line, before anyone asks for more.
struct BlameCommit: Equatable, Sendable {
    let hash: String
    var author = ""
    var date = Date(timeIntervalSince1970: 0)
    var summary = ""

    var shortHash: String { String(hash.prefix(7)) }

    // The family name, or the whole name when there is only one word. A narrow column
    // fits one word, and the family name tells two people in a team apart more often.
    var shortAuthor: String {
        let bot = author.replacing("[bot]", with: "")
        return bot.split(separator: " ").last.map(String.init) ?? bot
    }

    // The pull request a squash or a merge commit names in its first line.
    var pullRequest: Int? {
        let patterns = [#/\(\#(\d+)\)\s*$/#, #/^Merge pull request \#(\d+)/#]
        for pattern in patterns {
            if let match = summary.firstMatch(of: pattern) { return Int(match.1) }
        }
        return nil
    }
}

// The rest of a commit, read only when its card is opened.
struct BlameCommitDetails: Equatable, Sendable {
    var body = ""
    var added = 0
    var removed = 0
    var files = 0
}

// Who a line belongs to.
enum BlameMark: Hashable, Sendable {
    case commit(String)
    // Differs from the last commit: edited here, or saved and not committed.
    case uncommitted
    // The whole file is one git has never been given.
    case newFile
}

// A stretch of lines next to each other that share one mark. Lines count from zero.
struct BlameRun: Equatable, Sendable {
    let mark: BlameMark
    let start: Int
    var count: Int

    var lines: Range<Int> { start..<start + count }
}

// What git said about every line of a file, with the text it was said about. The text
// is kept so the marks can follow the lines while the file is edited.
struct FileBlame: Equatable, Sendable {
    var marks: [BlameMark] = []
    var commits: [String: BlameCommit] = [:]
    var text: [Substring] = []
}

enum GitBlame {
    enum Reading: Equatable, Sendable {
        case ready(FileBlame)
        // Git cannot say anything about the file, and why.
        case unavailable(String)
    }

    static let uncommittedHash = String(repeating: "0", count: 40)

    // How old a commit may be for each step of a rail's strength, newest first. Past the
    // last one it takes the faintest step.
    static let heatDays = [14, 90, 365, 730]

    static func heatStep(of date: Date, now: Date = Date()) -> Int {
        let days = now.timeIntervalSince(date) / 86_400
        return heatDays.firstIndex { days <= Double($0) } ?? heatDays.count
    }

    // MARK: - Reading

    static func read(_ file: URL) async -> Reading {
        guard let tool = Git.tool() else { return .unavailable(Git.unavailableMessage) }
        return await Git.offMain(lane: .interactive) { read(tool, file) }
    }

    private static func read(_ tool: Git.Tool, _ file: URL) -> Reading {
        // Read before git is asked, so the text is never newer than the answer about it.
        guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else {
            return .unavailable("Could not read \(file.lastPathComponent).")
        }
        let lines = Self.lines(of: text)
        let folder = file.deletingLastPathComponent()
        let output = Git.run(tool, ["blame", "--incremental", "--", file.lastPathComponent], in: folder)
        guard output.ok, !output.truncated else {
            let message = output.errorText.lowercased()
            if message.contains("not a git repository") {
                return .unavailable("\(file.lastPathComponent) is not in a git repository.")
            }
            // A file git has never been given, or a repository with no commit yet.
            if message.contains("no such path") || message.contains("no such ref") || message.contains("bad revision") {
                return .ready(FileBlame(marks: Array(repeating: .newFile, count: lines.count), text: lines))
            }
            return .unavailable(output.truncated ? "The file is too long to blame." : output.failureMessage)
        }
        var blame = parse(output.text, lineCount: lines.count)
        blame.text = lines
        return .ready(blame)
    }

    // The lines of a file the way git counts them: a newline ends a line, so the text
    // after the last one is a line only when there is some.
    static func lines(of text: String) -> [Substring] {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    // Reads `git blame --incremental`: a header for each stretch of lines, in no order,
    // with a commit's own fields given only the first time it is named.
    static func parse(_ output: String, lineCount: Int) -> FileBlame {
        var blame = FileBlame(marks: Array(repeating: .uncommitted, count: lineCount))
        var current: String?
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 3)
            if fields.count == 4, fields[0].count == 40, fields[0].allSatisfy(\.isHexDigit),
               let start = Int(fields[2]), let count = Int(fields[3]) {
                let hash = String(fields[0])
                current = hash
                let mark: BlameMark = hash == uncommittedHash ? .uncommitted : .commit(hash)
                if hash != uncommittedHash, blame.commits[hash] == nil { blame.commits[hash] = BlameCommit(hash: hash) }
                for index in (start - 1)..<(start - 1 + count) where blame.marks.indices.contains(index) {
                    blame.marks[index] = mark
                }
                continue
            }
            guard let current, blame.commits[current] != nil else { continue }
            let value = line.drop { $0 != " " }.dropFirst()
            switch fields.first {
            case "author": blame.commits[current]?.author = String(value)
            case "author-time": blame.commits[current]?.date = Date(timeIntervalSince1970: TimeInterval(value) ?? 0)
            case "summary": blame.commits[current]?.summary = String(value)
            default: break
            }
        }
        return blame
    }

    // MARK: - Following an edit

    // The middle of an edited file is compared line by line only up to this many lines
    // a side. Past it the whole middle counts as changed, which is what a rewrite that
    // large is anyway.
    static let comparedLines = 4_000

    // The marks of a file as it is being edited. A line that still reads as it did when
    // git was asked keeps its mark, and one that was typed or changed is not committed.
    static func carry(_ blame: FileBlame, to draft: [Substring]) -> [BlameMark] {
        let old = blame.text
        guard old.count == blame.marks.count else {
            return Array(repeating: .uncommitted, count: draft.count)
        }
        if blame.marks.first == .newFile { return Array(repeating: .newFile, count: draft.count) }
        var head = 0
        while head < old.count, head < draft.count, old[head] == draft[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < draft.count - head,
              old[old.count - 1 - tail] == draft[draft.count - 1 - tail] { tail += 1 }

        let oldMiddle = old[head..<old.count - tail]
        let newMiddle = draft[head..<draft.count - tail]
        var middle = Array(repeating: BlameMark.uncommitted, count: newMiddle.count)
        if !oldMiddle.isEmpty, !newMiddle.isEmpty,
           oldMiddle.count <= comparedLines, newMiddle.count <= comparedLines {
            // Walk both sides together: a line that was neither taken out nor put in is
            // the same line on both, so it keeps the mark it had.
            let difference = Array(newMiddle).difference(from: Array(oldMiddle))
            var removed = Set<Int>()
            var inserted = Set<Int>()
            for change in difference {
                switch change {
                case .remove(let offset, _, _): removed.insert(offset)
                case .insert(let offset, _, _): inserted.insert(offset)
                }
            }
            var from = 0
            for index in middle.indices where !inserted.contains(index) {
                while removed.contains(from) { from += 1 }
                middle[index] = blame.marks[head + from]
                from += 1
            }
        }
        return Array(blame.marks[..<head]) + middle + Array(blame.marks[(old.count - tail)...])
    }

    static func runs(of marks: [BlameMark]) -> [BlameRun] {
        var runs: [BlameRun] = []
        for (index, mark) in marks.enumerated() {
            if runs.last?.mark == mark {
                runs[runs.count - 1].count += 1
            } else {
                runs.append(BlameRun(mark: mark, start: index, count: 1))
            }
        }
        return runs
    }

    // MARK: - One commit

    static func details(of hash: String, in folder: URL) async -> BlameCommitDetails? {
        guard let tool = Git.tool() else { return nil }
        return await Git.offMain(lane: .interactive) {
            let output = Git.run(tool, ["show", "--format=%b%x00", "--shortstat", hash], in: folder)
            return output.ok ? details(from: output.text) : nil
        }
    }

    // The body, a NUL, then a line such as " 3 files changed, 6 insertions(+), 3 deletions(-)".
    static func details(from output: String) -> BlameCommitDetails {
        let parts = output.split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
        var details = BlameCommitDetails(body: String(parts.first ?? "").trimmed)
        let stat = parts.count > 1 ? String(parts[1]) : ""
        func count(_ pattern: Regex<(Substring, Substring)>) -> Int {
            stat.firstMatch(of: pattern).flatMap { Int($0.1) } ?? 0
        }
        details.files = count(#/(\d+) files? changed/#)
        details.added = count(#/(\d+) insertions?\(\+\)/#)
        details.removed = count(#/(\d+) deletions?\(-\)/#)
        return details
    }

    // The newest commit that touched a file or anything inside a folder. Nil when git
    // has none, which is a path it was never given or one it ignores.
    static func lastChange(of url: URL) async -> BlameCommit? {
        guard let tool = Git.tool() else { return nil }
        return await Git.offMain(lane: .interactive) {
            let output = Git.run(tool, ["log", "-1", "--format=%H%x00%an%x00%at%x00%s", "--", url.lastPathComponent],
                                 in: url.deletingLastPathComponent())
            let fields = output.trimmedText.split(separator: "\0", maxSplits: 3, omittingEmptySubsequences: false)
            guard output.ok, fields.count == 4, fields[0].count == 40 else { return nil }
            return BlameCommit(hash: String(fields[0]), author: String(fields[1]),
                               date: Date(timeIntervalSince1970: TimeInterval(fields[2]) ?? 0),
                               summary: String(fields[3]))
        }
    }

    // MARK: - On GitHub

    static func originURL(in folder: URL) async -> String? {
        guard let tool = Git.tool() else { return nil }
        return await Git.offMain(lane: .interactive) {
            let output = Git.run(tool, ["remote", "get-url", "origin"], in: folder)
            return output.ok ? output.trimmedText : nil
        }
    }

    // A commit's page, for a repository whose origin is on github.com. Other hosts lay
    // their pages out their own way, so they get no link.
    static func commitPage(origin: String, hash: String) -> URL? {
        repositoryPage(origin: origin).flatMap { URL(string: "\($0)/commit/\(hash)") }
    }

    // The page that opens a pull request from `branch` into `base`, with the form
    // already unfolded.
    static func newPullRequestPage(origin: String, base: String, branch: String) -> URL? {
        guard let page = repositoryPage(origin: origin),
              let base = base.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let branch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(page)/compare/\(base)...\(branch)?expand=1")
    }

    private static func repositoryPage(origin: String) -> String? {
        var path: Substring
        if let match = origin.firstMatch(of: #/^(?:ssh://)?git@github\.com[:/](.+)$/#) {
            path = match.1
        } else if let match = origin.firstMatch(of: #/^https?://(?:[^@/]+@)?github\.com/(.+)$/#) {
            path = match.1
        } else {
            return nil
        }
        if path.hasSuffix("/") { path = path.dropLast() }
        if path.hasSuffix(".git") { path = path.dropLast(4) }
        guard path.split(separator: "/").count == 2 else { return nil }
        return "https://github.com/\(path)"
    }
}
