import Foundation

// What a file looks like right now compared to the last commit.
package enum GitStatusKind: Sendable, Equatable {
    case modified, added, deleted, renamed, untracked, conflicted

    // Single letter for the chip in the file list.
    package var letter: String {
        switch self {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "U"
        case .conflicted: "!"
        }
    }

    package var label: String {
        switch self {
        case .modified: "modified"
        case .added: "added"
        case .deleted: "deleted"
        case .renamed: "renamed"
        case .untracked: "untracked"
        case .conflicted: "conflicted"
        }
    }
}

// One changed file. Line counts are nil when git cannot count them, which happens for
// binary files and for untracked files we could not read.
package struct GitChange: Identifiable, Sendable, Equatable {
    package var path: String
    package var originalPath: String?
    package var kind: GitStatusKind
    package var isStaged: Bool
    package var isUnstaged: Bool
    package var added: Int?
    package var removed: Int?
    package var isBinary: Bool

    package init(path: String, originalPath: String? = nil, kind: GitStatusKind, isStaged: Bool, isUnstaged: Bool, added: Int? = nil, removed: Int? = nil, isBinary: Bool) {
        self.path = path
        self.originalPath = originalPath
        self.kind = kind
        self.isStaged = isStaged
        self.isUnstaged = isUnstaged
        self.added = added
        self.removed = removed
        self.isBinary = isBinary
    }

    package var id: String { path }
    package var isUntracked: Bool { kind == .untracked }
    // A file no commit has a copy of: never added, or added but not committed yet.
    // Restoring it from the last commit would delete it, so discarding trashes it.
    package var hasNoCommittedVersion: Bool { kind == .untracked || kind == .added }
    // False for a file that only differs from the base through commits already made,
    // which leaves nothing to stage, commit or discard.
    package var hasLocalChanges: Bool { isStaged || isUnstaged }
    package var fileName: String { (path as NSString).lastPathComponent }
    // The folder the file sits in, or nil for a file at the top of the repository.
    package var folder: String? {
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? nil : folder
    }

    package mutating func apply(_ count: GitInspector.LineCount) {
        added = count.binary ? nil : count.added
        removed = count.binary ? nil : count.removed
        isBinary = count.binary
    }
}

// Where this branch left the remote's default branch, which is what a pull request
// compares against.
package struct GitCompareBase: Sendable, Equatable {
    package var ref: String
    package var commit: String

    package init(ref: String, commit: String) {
        self.ref = ref
        self.commit = commit
    }
}

// The branches the remotes had at the last fetch, and where each remote lives, so the
// list can be compared with any of them and a pull request's base can be found among them.
package struct GitRemoteBranches: Sendable, Equatable {
    package var refs: [String] = []
    // Remote name to its fetch URL.
    package var urls: [String: String] = [:]
    // The checkout's branch when this was read, and the remote branch it was made from, as
    // git noted when it made it.
    package var branch: String?
    package var startedFrom: String?

    package init(refs: [String] = [], urls: [String: String] = [:], branch: String? = nil, startedFrom: String? = nil) {
        self.refs = refs
        self.urls = urls
        self.branch = branch
        self.startedFrom = startedFrom
    }

    package var remotes: [String] {
        refs.compactMap { $0.split(separator: "/", maxSplits: 1).first.map(String.init) }
            .uniqued()
    }

    package func refs(on remote: String) -> [String] { refs.filter { $0.hasPrefix(remote + "/") } }

    // The ref a pull request merges into: the branch on the remote that holds the pull
    // request's repository, then on origin, then on any remote that has it.
    package func ref(forBranch branch: String, owner: String?, repository: String?) -> String? {
        let named = refs.filter { $0.hasSuffix("/" + branch) && $0.split(separator: "/", maxSplits: 1).last.map(String.init) == branch }
        guard !named.isEmpty else { return nil }
        if let owner, let repository {
            let slug = (owner + "/" + repository).lowercased()
            if let remote = urls.first(where: { Self.slug(of: $0.value) == slug })?.key,
               let ref = named.first(where: { $0.hasPrefix(remote + "/") }) {
                return ref
            }
        }
        return named.first { $0.hasPrefix("origin/") } ?? named.first
    }

    // "owner/repository" from an HTTPS or SSH remote URL.
    package static func slug(of url: String) -> String? {
        var text = url.lowercased()
        if text.hasSuffix(".git") { text.removeLast(4) }
        while text.hasSuffix("/") { text.removeLast() }
        let parts = text.split(whereSeparator: { $0 == "/" || $0 == ":" })
        guard parts.count >= 2 else { return nil }
        return parts.suffix(2).joined(separator: "/")
    }
}

package enum GitRepoState: Sendable, Equatable {
    case ready
    case notARepo
    case missingFolder
    case gitMissing
    case failed(String)
}

package struct GitSnapshot: Sendable, Equatable {
    package var state: GitRepoState
    package var root: String = ""
    package var branch: String = ""
    // A brand new repo has a branch name but nothing to diff against yet.
    package var hasCommits: Bool = true
    // On a detached head there is no branch to be on, so nothing is marked current.
    package var onBranch: Bool = false
    // The remote branch this one tracks, and how the two have drifted apart.
    package var upstream: String?
    package var trackingKnown = false
    package var ahead: Int = 0
    package var behind: Int = 0
    // The subject of the newest commit and when it landed, which is what says whether the
    // folder has been worked in recently or only read.
    package var lastCommitSubject: String?
    package var lastCommitDate: Date?
    package var files: [GitChange] = []
    package var reviewChanges: [String: ViewedChange] = [:]
    // Commits on HEAD that no remote has. Only filled in by cleanup, which needs it to
    // know whether deleting a checkout throws away the only copy of some commits.
    package var unpushedCommits = 0
    // Only read for the Changes screen. When files are compared to it, they also hold
    // what the branch has committed since it left the remote's default branch.
    package var remoteBase: GitCompareBase?
    package var comparedToRemote = false
    // Compared to the remote, the rows in `files` describe each file next to the base,
    // which is not what a commit or a discard acts on. These are the same files as git
    // status sees them, counted against the last commit.
    package var uncommittedFiles: [GitChange] = []
    // The paths that differ from the base. A file changed only since the last commit,
    // in a way that brings it back to the base, is not among them.
    package var pathsChangedFromBase: Set<String> = []

    package init(state: GitRepoState, root: String = "", branch: String = "", hasCommits: Bool = true, onBranch: Bool = false, upstream: String? = nil, trackingKnown: Bool = false, ahead: Int = 0, behind: Int = 0, lastCommitSubject: String? = nil, lastCommitDate: Date? = nil, files: [GitChange] = [], reviewChanges: [String: ViewedChange] = [:], unpushedCommits: Int = 0, remoteBase: GitCompareBase? = nil, comparedToRemote: Bool = false, uncommittedFiles: [GitChange] = [], pathsChangedFromBase: Set<String> = []) {
        self.state = state
        self.root = root
        self.branch = branch
        self.hasCommits = hasCommits
        self.onBranch = onBranch
        self.upstream = upstream
        self.trackingKnown = trackingKnown
        self.ahead = ahead
        self.behind = behind
        self.lastCommitSubject = lastCommitSubject
        self.lastCommitDate = lastCommitDate
        self.files = files
        self.reviewChanges = reviewChanges
        self.unpushedCommits = unpushedCommits
        self.remoteBase = remoteBase
        self.comparedToRemote = comparedToRemote
        self.uncommittedFiles = uncommittedFiles
        self.pathsChangedFromBase = pathsChangedFromBase
    }

    // The files a commit or a discard can act on.
    package var localFiles: [GitChange] { comparedToRemote ? uncommittedFiles : files }

    // What a file's diff compares against, or nil for the last commit. A file that only
    // differs from the last commit shows that, since next to the base it has no change.
    package func diffBase(for file: GitChange) -> String? {
        guard comparedToRemote, pathsChangedFromBase.contains(file.path) else { return nil }
        return remoteBase?.commit
    }

    package var canAmend: Bool { hasCommits }

    // The same snapshot as it looks against the last commit, for anything that counts
    // uncommitted work.
    package var againstLastCommit: GitSnapshot {
        guard comparedToRemote else { return self }
        var snapshot = self
        snapshot.files = uncommittedFiles
        snapshot.uncommittedFiles = []
        snapshot.pathsChangedFromBase = []
        snapshot.comparedToRemote = false
        snapshot.reviewChanges = [:]
        return snapshot
    }

    package var totalAdded: Int { files.compactMap(\.added).reduce(0, +) }
    package var totalRemoved: Int { files.compactMap(\.removed).reduce(0, +) }

    package func syncDescription(remoteUnavailable: Bool = false) -> String {
        if remoteUnavailable { return "Remote status unavailable" }
        guard let upstream else { return "No upstream branch" }
        guard trackingKnown else { return "Remote status unknown" }
        if ahead > 0 || behind > 0 { return "\(ahead) ahead · \(behind) behind \(upstream)" }
        return "Up to date with \(upstream) (last fetched)"
    }

    // What the remote needs from this branch, in the order the header offers it: a pull
    // comes first so a push after it is not refused.
    package var remoteActions: [GitRemoteAction] {
        var actions: [GitRemoteAction] = []
        if upstream != nil && behind > 0 { actions.append(.pull(behind)) }
        if hasCommits {
            if upstream == nil {
                actions.append(.publish)
            } else if ahead > 0 {
                actions.append(.push(ahead))
            }
        }
        return actions
    }

    package static func state(_ state: GitRepoState) -> GitSnapshot { GitSnapshot(state: state) }
}

package enum GitRemoteAction: Sendable, Equatable, Hashable {
    case pull(Int)
    case push(Int)
    case publish

    package var isPull: Bool {
        if case .pull = self { true } else { false }
    }
}

// Which version of a file a diff put on its new side, so the lines it left out can be
// read back from the same place the diff came from.
package enum DiffRevision: Sendable, Equatable, Hashable {
    case workingTree
    case index
    case commit(String)
}

// Which end of a gap a press opens. The arrow points the way the reader is travelling:
// down carries on from the code above the gap, up reads back from the code below it.
package enum DiffExpandDirection: String, Sendable, Equatable, Hashable {
    case up, down, all
}

// A run of unchanged lines a diff left out, and the row that stands in for it. Line
// numbers count the new side of the file, which is the side we can read back.
package struct DiffGap: Sendable, Equatable, Hashable {
    package var revision: DiffRevision
    package var path: String
    // Handed out while parsing and never touched again. A gap opens from either end, so
    // neither of its line numbers stays put long enough to name the row it belongs to.
    package var id: Int
    package var start: Int
    // Nil for the gap after the last hunk: a diff never says how long the file is, so
    // the size of that one only settles once the lines are read back.
    package var count: Int?

    package init(revision: DiffRevision, path: String, id: Int, start: Int, count: Int? = nil) {
        self.revision = revision
        self.path = path
        self.id = id
        self.start = start
        self.count = count
    }

    // Names one row for as long as the diff is open. A file diff parses the staged and
    // the unstaged side apart from each other, so the version is part of the name too.
    package var key: String {
        let version = switch revision {
        case .workingTree: "tree"
        case .index: "index"
        case .commit(let hash): hash
        }
        return "\(version)|\(path)|\(id)"
    }
}

package struct DiffLine: Identifiable, Sendable, Equatable {
    package enum Kind: Sendable, Equatable {
        case addition, deletion, hunk, context, meta, section, gap
    }

    package var id: Int
    package var kind: Kind
    package var text: String
    // Only on a gap row: the lines that row stands for, which is what it carries its
    // controls for.
    package var gap: DiffGap?
    // True on an unchanged line a reader opened from a gap row, which was not part of
    // the diff git gave.
    package var revealed: Bool

    package init(id: Int, kind: Kind, text: String, gap: DiffGap? = nil, revealed: Bool = false) {
        self.id = id
        self.kind = kind
        self.text = text
        self.gap = gap
        self.revealed = revealed
    }
}

// What one press on a gap row brings back: the lines to drop in beside it, and whatever
// is still hidden after that.
package struct DiffExpansion: Sendable, Equatable {
    package var lines: [DiffLine] = []
    package var gap: DiffGap?

    package init(lines: [DiffLine] = [], gap: DiffGap? = nil) {
        self.lines = lines
        self.gap = gap
    }
}

// Both sides of a changed picture. A side is nil when that version does not exist: a
// new image has no before, a deleted one has no after.
package struct DiffImages: Sendable, Equatable {
    package var before: Data?
    package var after: Data?

    package init(before: Data? = nil, after: Data? = nil) {
        self.before = before
        self.after = after
    }
}

package struct FileDiff: Sendable, Equatable {
    package var reviewChange: ViewedChange?
    package var lines: [DiffLine] = []
    // True when we stopped rendering early so a huge diff cannot stall the UI.
    package var truncated: Bool = false
    package var totalLines: Int = 0
    // Rows that are not diff output: the gap rows, and the unchanged lines a reader
    // opened from one. They do not count towards what a cut-short diff says it holds back.
    package var revealed: Int = 0
    package var note: String?
    // Set instead of lines when the file is a picture, which has nothing to show as text.
    package var images: DiffImages?

    package init(reviewChange: ViewedChange? = nil, lines: [DiffLine] = [], truncated: Bool = false, totalLines: Int = 0, revealed: Int = 0, note: String? = nil, images: DiffImages? = nil) {
        self.reviewChange = reviewChange
        self.lines = lines
        self.truncated = truncated
        self.totalLines = totalLines
        self.revealed = revealed
        self.note = note
        self.images = images
    }
}

// One commit in the recent history list.
package struct GitCommitSummary: Identifiable, Sendable, Equatable {
    package var hash: String
    package var shortHash: String
    package var author: String
    package var relativeDate: String
    package var subject: String
    package var date: Date? = nil

    package init(hash: String, shortHash: String, author: String, relativeDate: String, subject: String, date: Date? = nil) {
        self.hash = hash
        self.shortHash = shortHash
        self.author = author
        self.relativeDate = relativeDate
        self.subject = subject
        self.date = date
    }

    package var id: String { hash }

    // A query names a commit by words from its subject or by the start of its hash.
    package func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || subject.localizedCaseInsensitiveContains(query)
            || hash.lowercased().hasPrefix(query.lowercased())
    }
}
