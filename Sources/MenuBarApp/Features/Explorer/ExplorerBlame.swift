import SwiftUI
import StationCore

// What a tree row says about the last change to its file or folder.
enum LastChange: Equatable {
    case commit(BlameCommit)
    // Git holds no commit for it yet.
    case new
}

// Blame for the open files and the last change to the rows of a folder: which files show
// it, what git said, and the rest of a commit once its card has been opened. What git
// said is kept for as long as the pane lives, so turning blame on again asks nothing.
@MainActor
@Observable
final class ExplorerBlame {
    enum State: Equatable {
        case reading
        case ready(FileBlame)
    }

    // The files that show their blame, by path. Closing a file's tab forgets it.
    private(set) var shown: Set<String> = []
    private(set) var states: [String: State] = [:]
    // The marks of the file in front, line by line, following its unsaved edits.
    private(set) var marks: [BlameMark] = []
    private(set) var runs: [BlameRun] = []
    // The same runs as the column draws them. Built when the marks change and not on
    // every redraw, since a long file has a label to write for each run.
    private var columnRuns: [BlameColumnModel.Run] = []
    private(set) var details: [String: BlameCommitDetails] = [:]
    // Whether a read has run long enough for the column to say it is reading.
    private(set) var readingNoticed = false
    // Counts each time a file's blame lands, so the column plays its arrival once.
    private(set) var landings = 0

    private(set) var lastChangeFolders: Set<String> = []
    private var lastChanges: [String: LastChange] = [:]
    // The folder each marked row was read for. A row that folds several folders into
    // one sits deeper than the folder it is listed under, so its path cannot say.
    private var lastChangeOwners: [String: String] = [:]
    // Goes up when a folder's marks land, so its rows pop in together.
    private(set) var lastChangeLandings = 0

    // The address of each repository's origin by the folder asked about. An empty one
    // means git was asked and had none.
    @ObservationIgnored private var origins: [String: String] = [:]
    @ObservationIgnored private var detailsAsked: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var days: [String: String] = [:]
    @ObservationIgnored private var lastChangeTurns: [String: Int] = [:]

    func isShown(_ path: String) -> Bool { shown.contains(path) }

    func show(_ path: String) { shown.insert(path) }

    func hide(_ path: String) { shown.remove(path) }

    func forget(_ path: String) {
        shown.remove(path)
        states.removeValue(forKey: path)
    }

    // What the column beside the file draws. Nil while the file's blame is off, and with
    // no runs while git is still being asked.
    func column(for path: String) -> BlameColumnModel? {
        guard shown.contains(path) else { return nil }
        return BlameColumnModel(runs: columnRuns, landings: landings)
    }

    func commit(_ hash: String, in path: String) -> BlameCommit? {
        guard case .ready(let blame) = states[path] else { return nil }
        return blame.commits[hash]
    }

    // "3 commits by 2 people", for the band under the file. Nil until git has answered.
    func summary(for path: String) -> String? {
        guard case .ready(let blame) = states[path] else { return nil }
        let hashes = Set(marks.compactMap { if case .commit(let hash) = $0 { hash } else { nil } })
        guard !hashes.isEmpty else { return "No commits yet" }
        let people = Set(hashes.compactMap { blame.commits[$0]?.author }).count
        return "\(counted(hashes.count, "commit")) by \(people == 1 ? "one person" : "\(people) people")"
    }

    // Asks git about the file, keeping what was last said on screen meanwhile. Returns
    // why when git cannot say anything, and turns the file's blame off.
    func read(_ url: URL, draft: String) async -> String? {
        let path = url.path
        generation += 1
        let asked = generation
        let known = states[path]
        if case .ready = known {} else { states[path] = .reading }
        readingNoticed = false
        let notice = Task {
            try? await Task.sleep(for: .seconds(Motion.waitNoticed))
            if !Task.isCancelled, generation == asked { readingNoticed = true }
        }
        let reading = await GitBlame.read(url)
        notice.cancel()
        guard generation == asked, shown.contains(path) else { return nil }
        readingNoticed = false
        if origins[url.deletingLastPathComponent().path] == nil {
            origins[url.deletingLastPathComponent().path] = await GitBlame.originURL(in: url.deletingLastPathComponent()) ?? ""
        }
        guard generation == asked, shown.contains(path) else { return nil }
        switch reading {
        case .ready(let blame):
            // Only the first answer plays the arrival. A later read is a refresh, and
            // nothing moves for one of those.
            let landed = if case .ready = known { false } else { true }
            states[path] = .ready(blame)
            follow(draft, of: path)
            if landed { landings += 1 }
            return nil
        case .unavailable(let reason):
            forget(path)
            follow(draft, of: path)
            return reason
        }
    }

    // Works the marks out again for the text as it stands, so a line that is edited
    // turns to "not committed" at once.
    func follow(_ draft: String, of path: String?) {
        guard let path, shown.contains(path), case .ready(let blame) = states[path] else {
            marks = []
            runs = []
            columnRuns = []
            return
        }
        let carried = GitBlame.carry(blame, to: GitBlame.lines(of: draft))
        guard carried != marks || columnRuns.isEmpty else { return }
        marks = carried
        runs = GitBlame.runs(of: carried)
        columnRuns = runs.map { column($0, in: blame) }
    }

    private func column(_ run: BlameRun, in blame: FileBlame) -> BlameColumnModel.Run {
        let lines = run.count == 1 ? "Line \(run.start + 1)" : "Lines \(run.start + 1) to \(run.start + run.count)"
        switch run.mark {
        case .commit(let hash):
            let commit = blame.commits[hash] ?? BlameCommit(hash: hash)
            let day = days[hash] ?? CommitAge.day(commit.date)
            days[hash] = day
            return .init(key: hash, kind: .commit(step: GitBlame.heatStep(of: commit.date)), lines: run.lines,
                         date: day, author: commit.shortAuthor,
                         spoken: "\(lines), \(commit.author), \(day), \(commit.summary)")
        case .uncommitted:
            return .init(key: "uncommitted", kind: .uncommitted, lines: run.lines, date: "Not committed",
                         author: "", spoken: "\(lines), not committed yet")
        case .newFile:
            return .init(key: "new", kind: .newFile, lines: run.lines, date: "New file", author: "",
                         spoken: "\(lines), new file, not tracked by git")
        }
    }

    func moved(from old: String, to new: String) {
        func move(_ path: String) -> String { FileTree.path(path, afterMoving: old, to: new) }
        shown = Set(shown.map(move))
        states = Dictionary(states.map { (move($0.key), $0.value) }, uniquingKeysWith: { _, latest in latest })
        lastChangeFolders = Set(lastChangeFolders.map(move))
        lastChanges = Dictionary(lastChanges.map { (move($0.key), $0.value) }, uniquingKeysWith: { _, latest in latest })
        lastChangeOwners = Dictionary(lastChangeOwners.map { (move($0.key), move($0.value)) },
                                      uniquingKeysWith: { _, latest in latest })
    }

    func removed(_ path: String) {
        shown = shown.filter { !$0.isInside(path) }
        states = states.filter { !$0.key.isInside(path) }
        lastChangeFolders = lastChangeFolders.filter { !$0.isInside(path) }
        lastChanges = lastChanges.filter { !$0.key.isInside(path) }
        lastChangeOwners = lastChangeOwners.filter { !$0.key.isInside(path) }
    }

    // MARK: - One commit

    // The body and the size of a commit are read the first time something points at it.
    func loadDetails(of hash: String, near url: URL) {
        guard detailsAsked.insert(hash).inserted else { return }
        Task {
            if let loaded = await GitBlame.details(of: hash, in: url.deletingLastPathComponent()) {
                details[hash] = loaded
            } else {
                detailsAsked.remove(hash)
            }
        }
    }

    // The commit's page on GitHub, when the repository around the file lives there. The
    // origin is read along with the blame, so this has an answer by the time a card asks.
    func commitPage(of hash: String, near url: URL) -> URL? {
        GitBlame.commitPage(origin: origins[url.deletingLastPathComponent().path] ?? "", hash: hash)
    }

    // MARK: - A folder's rows

    func showsLastChanges(in folder: String) -> Bool { lastChangeFolders.contains(folder) }

    func hideLastChanges(in folder: String) {
        lastChangeFolders.remove(folder)
    }

    // The mark a row wears, while the folder it is listed under shows its last changes.
    func lastChange(of row: String) -> LastChange? {
        guard let owner = lastChangeOwners[row], lastChangeFolders.contains(owner) else { return nil }
        return lastChanges[row]
    }

    // A row's place among the rows that landed with it, so they can take turns.
    func lastChangeTurn(of row: String) -> Int { lastChangeTurns[row] ?? 0 }

    // One read per row, since git answers "the last commit that touched this" for one
    // path at a time. `isNew` says whether a row with no commit is one git has yet to
    // be given, as opposed to one it ignores.
    func showLastChanges(in folder: String, rows: [URL], isNew: (String) -> Bool) async {
        lastChangeFolders.insert(folder)
        var found: [String: LastChange] = [:]
        for url in rows {
            let parent = url.deletingLastPathComponent()
            if origins[parent.path] == nil { origins[parent.path] = await GitBlame.originURL(in: parent) ?? "" }
            guard lastChangeFolders.contains(folder), !Task.isCancelled else { return }
            if let commit = await GitBlame.lastChange(of: url) {
                found[url.path] = .commit(commit)
            } else if isNew(url.path) {
                found[url.path] = .new
            }
        }
        guard lastChangeFolders.contains(folder) else { return }
        let stale = lastChangeOwners.filter { $0.value == folder }.keys
        for row in stale {
            lastChanges.removeValue(forKey: row)
            lastChangeOwners.removeValue(forKey: row)
        }
        for (row, change) in found {
            lastChanges[row] = change
            lastChangeOwners[row] = folder
        }
        for (turn, url) in rows.enumerated() { lastChangeTurns[url.path] = turn }
        lastChangeLandings += 1
    }
}
