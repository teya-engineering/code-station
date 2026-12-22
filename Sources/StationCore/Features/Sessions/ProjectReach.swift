import Foundation

// Projects a session's agent has been working in without the session holding them. Work
// that starts in one repository often finds the same bug in another, and the agent goes
// and fixes it there too; nothing about that makes the session cover the second project,
// so coming back to it days later leaves the other half of the work out of sight. What
// the agent did is all in the transcript, so this reads it back and says which known
// projects the session has reached into, and how far.
//
// It only ever suggests. Attaching changes the session and its workspace, so it stays the
// person's call.
package enum ProjectReach {
    // Reading a sibling repository for context is common and says little, so reads alone
    // need to add up: enough calls, over enough files, across more than one turn. A single
    // burst of looking around is an investigation, not a project the session works in.
    package static let readCalls = 10
    package static let readFiles = 5
    package static let readTurns = 2

    // How far a call went, weakest first.
    package enum Signal: Int, Comparable, Sendable {
        case read
        case change
        case pullRequest

        package static func < (lhs: Signal, rhs: Signal) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    // A project the session could take in: one the app knows that the session does not
    // already hold.
    package struct Candidate: Equatable, Sendable {
        package var id: UUID
        package var path: String
    }

    package struct Context: Sendable {
        package var candidates: [Candidate]
        // Every folder the session already sees. Anything inside these is its own work.
        package var sessionRoots: [String]
        // Where a call without a folder of its own runs, which is the lead's folder.
        package var workingDirectory: String?
    }

    // One project the session reached into.
    package struct Hit: Identifiable, Equatable, Sendable {
        package var projectID: UUID
        package var strongest: Signal = .read
        package var changes = 0
        package var reads = 0
        package var readPaths: Set<String> = []
        package var readTurns: Set<Int> = []
        // The checkout the work happened in: the project's own folder, or a worktree of it.
        package var checkout: String
        // Whether this session's agent made that worktree, which makes it the session's
        // own to keep or remove, rather than a folder it borrowed.
        package var madeWorktree = false
        package var pullRequest: PullRequest?

        package var id: UUID { projectID }

        package init(projectID: UUID, checkout: String, strongest: Signal = .read,
                     pullRequest: PullRequest? = nil) {
            self.projectID = projectID
            self.checkout = checkout
            self.strongest = strongest
            self.pullRequest = pullRequest
        }

        package var isWorthSuggesting: Bool {
            strongest >= .change
                || (reads >= ProjectReach.readCalls && readPaths.count >= ProjectReach.readFiles
                    && readTurns.count >= ProjectReach.readTurns)
        }
    }

    // A place one call reached, and how.
    package struct Touch: Equatable {
        package var path: String
        package var signal: Signal
    }

    package struct CallReach: Equatable {
        package var touches: [Touch] = []
        // Worktrees the call created, by `git worktree add`.
        package var madeWorktrees: [String] = []
    }

    // A repository the session opened a pull request on that no project in the app holds.
    // The agent often clones one somewhere temporary just to make that change, so the
    // only lasting way to keep the work with the session is to clone it as a project.
    package struct NewRepository: Identifiable, Equatable, Sendable {
        package var pullRequest: PullRequest
        // The address to clone from: the one the agent's own checkout used when it is
        // still on disk, since that is the form the person's git is set up for.
        package var remote: String
        package var name: String

        // Host, owner and name in lower case, since GitHub ignores case in all three.
        package var id: String {
            [pullRequest.host, pullRequest.owner, pullRequest.repository]
                .compactMap { $0?.lowercased() }.joined(separator: "/")
        }
    }

    package struct Survey: Equatable, Sendable {
        package var hits: [Hit] = []
        package var repositories: [NewRepository] = []

        package var isEmpty: Bool { hits.isEmpty && repositories.isEmpty }
    }

    // The projects worth suggesting, strongest first.
    package static func suggestions(in messages: [ChatMessage], context: Context) -> [Hit] {
        survey(messages, context: context).hits
    }

    // Everything worth suggesting: known projects strongest first, then repositories no
    // project holds yet, newest pull request first.
    package static func survey(_ messages: [ChatMessage], context: Context) -> Survey {
        let found = read(messages, context: context)
        return Survey(
            hits: found.hits
                .filter(\.isWorthSuggesting)
                .sorted { ($0.strongest, $0.changes, $0.reads) > ($1.strongest, $1.changes, $1.reads) },
            repositories: found.repositories)
    }

    package static func scan(_ messages: [ChatMessage], context: Context) -> [Hit] {
        read(messages, context: context).hits
    }

    private static func read(_ messages: [ChatMessage], context: Context) -> Survey {
        let locator = CheckoutLocator(context)
        var hits: [UUID: Hit] = [:]
        var repositories: [NewRepository] = []
        var lastChange: [UUID: String] = [:]
        var made: Set<String> = []
        var turn = 0

        // One call that names several paths in a project, or moves into it and runs a
        // few commands, is still one look around.
        var readThisCall: Set<UUID> = []

        func record(_ projectID: UUID, checkout: String, signal: Signal, path: String,
                    pullRequest: PullRequest?) {
            var hit = hits[projectID] ?? Hit(projectID: projectID, checkout: checkout)
            hit.strongest = max(hit.strongest, signal)
            if signal == .read {
                if readThisCall.insert(projectID).inserted { hit.reads += 1 }
                hit.readPaths.insert(path)
                hit.readTurns.insert(turn)
                if lastChange[projectID] == nil { hit.checkout = checkout }
            } else {
                hit.changes += 1
                hit.checkout = checkout
                lastChange[projectID] = checkout
            }
            if let pullRequest { hit.pullRequest = pullRequest }
            hits[projectID] = hit
        }

        for message in messages {
            if message.role == .user {
                turn += 1
                continue
            }
            guard message.role == .assistant else { continue }
            for tool in message.tools {
                readThisCall = []
                let reach = reach(of: tool, from: context.workingDirectory)
                made.formUnion(reach.madeWorktrees.map(locator.resolved))
                let opened = tool.name == "Bash" ? tool.result.map {
                    PullRequestScanner.opened(command: command(of: tool), output: $0)
                } ?? [] : []
                var placed: Set<String> = []
                // Where `gh pr create` ran, when that is no project the app knows.
                var openedFrom: String?
                for touch in reach.touches {
                    guard let located = locator.locate(touch.path) else {
                        if touch.signal == .pullRequest, !locator.isSessionFolder(touch.path) {
                            openedFrom = touch.path
                        }
                        continue
                    }
                    let (projectID, checkout) = located
                    // `gh pr create` that printed no link made nothing, but it was still
                    // aimed at that repository.
                    var signal = touch.signal
                    if signal == .pullRequest, opened.isEmpty { signal = .change }
                    // A call that opened several names each project's own by its remote.
                    let pullRequest = signal == .pullRequest
                        ? opened.first { locator.project(for: $0) == projectID } ?? opened.last
                        : nil
                    record(projectID, checkout: checkout, signal: signal,
                           path: locator.resolved(touch.path), pullRequest: pullRequest)
                    if let pullRequest { placed.insert(pullRequest.url) }
                }
                // A pull request opened with `--repo`, from the session's own folder,
                // names its repository only in the link. One opened on the session's own
                // repository is the session's own work, whatever other clone shares it.
                for pullRequest in opened where !placed.contains(pullRequest.url) && !locator.isSessionRepository(pullRequest) {
                    if let projectID = locator.project(for: pullRequest) {
                        record(projectID, checkout: hits[projectID]?.checkout ?? locator.path(of: projectID),
                               signal: .pullRequest, path: pullRequest.url, pullRequest: pullRequest)
                    } else if let name = pullRequest.repository {
                        let repository = NewRepository(
                            pullRequest: pullRequest, remote: locator.cloneAddress(for: pullRequest, from: openedFrom),
                            name: name)
                        repositories.removeAll { $0.id == repository.id }
                        repositories.insert(repository, at: 0)
                    }
                }
            }
        }

        let finished = hits.values.map { hit in
            var hit = hit
            hit.madeWorktree = made.contains(hit.checkout)
            return hit
        }
        return Survey(hits: finished, repositories: repositories)
    }

    // MARK: - Reading one call

    package static func reach(of tool: ToolUse, from directory: String?) -> CallReach {
        switch tool.name {
        case "Edit", "Write", "MultiEdit", "NotebookEdit", "Delete":
            guard !tool.isError, let path = field(of: tool, "file_path", "notebook_path", "path"),
                  let absolute = absolute(path, from: directory) else { return CallReach() }
            return CallReach(touches: [Touch(path: absolute, signal: .change)])
        case "Read", "Grep", "Glob", "LS":
            guard !tool.isError, let path = field(of: tool, "file_path", "notebook_path", "path"),
                  let absolute = absolute(path, from: directory) else { return CallReach() }
            return CallReach(touches: [Touch(path: absolute, signal: .read)])
        case "Bash":
            var reach = shellReach(command(of: tool), from: directory)
            // A failed `git worktree add` made nothing. The folder it named may well be
            // someone else's worktree, which is often why it failed.
            if tool.isError {
                let named = Set(reach.madeWorktrees)
                reach.touches.removeAll { named.contains($0.path) }
                reach.madeWorktrees = []
            }
            return reach
        default:
            return CallReach()
        }
    }

    // Git commands that leave the checkout, its history or its remote different.
    private static let changingGit: Set<String> = [
        "add", "am", "apply", "checkout", "cherry-pick", "commit", "merge", "mv", "pull",
        "push", "rebase", "reset", "restore", "revert", "rm", "switch"
    ]

    // A few git commands only look unless told to do something.
    private static func gitChanges(_ subcommand: String, _ rest: ArraySlice<String>) -> Bool {
        switch subcommand {
        case "worktree":
            return ["add", "move", "prune", "remove"].contains(rest.first ?? "")
        case "stash":
            return !["list", "show"].contains(rest.first ?? "push")
        case "tag":
            let listing: Set<String> = ["-l", "--list", "-v", "--verify", "--contains", "--no-contains",
                                        "--points-at", "--merged", "--no-merged"]
            return !rest.isEmpty && !rest.contains { listing.contains($0) || $0.hasPrefix("-n") }
        default:
            return changingGit.contains(subcommand)
        }
    }

    // Commands that write to the paths they are given.
    private static let writers: Set<String> = [
        "chmod", "cp", "install", "ln", "mkdir", "mv", "patch", "rm", "rmdir", "tee", "touch",
        "truncate"
    ]

    // Writers that only read every path but the last, which is where they put the copy.
    private static let copiers: Set<String> = ["cp", "install", "ln"]

    package static func shellReach(_ command: String, from directory: String?) -> CallReach {
        var reach = CallReach()
        var here = directory
        for segment in ShellLine.segments(command) {
            let words = segment.filter { !$0.text.isEmpty }
            guard let verb = words.first?.text else { continue }
            let arguments = Array(words.dropFirst())

            if verb == "cd" {
                if let target = arguments.first, let moved = absolute(target.text, from: here) {
                    here = moved
                }
                continue
            }

            for word in words {
                guard let redirect = word.redirect, !word.text.hasPrefix("/dev/"),
                      let path = absolute(word.text, from: here) else { continue }
                reach.touches.append(Touch(path: path, signal: redirect == .write ? .change : .read))
            }
            let plain = arguments.filter { !$0.isRedirect }.map(\.text)

            switch verb {
            case "git":
                var at = here
                var i = 0
                while i < plain.count, plain[i].hasPrefix("-") {
                    if plain[i] == "-C", i + 1 < plain.count {
                        at = absolute(plain[i + 1], from: at)
                        i += 2
                    } else if plain[i] == "-c" {
                        i += 2
                    } else {
                        i += 1
                    }
                }
                guard let at else { continue }
                let subcommand = i < plain.count ? plain[i] : ""
                let changes = gitChanges(subcommand, plain[min(i + 1, plain.count)...])
                reach.touches.append(Touch(path: at, signal: changes ? .change : .read))
                if subcommand == "worktree", i + 1 < plain.count, plain[i + 1] == "add",
                   let target = worktreeTarget(Array(plain[(i + 2)...])),
                   let path = absolute(target, from: at) {
                    reach.madeWorktrees.append(path)
                    reach.touches.append(Touch(path: path, signal: .change))
                }
            case "gh":
                guard let here else { continue }
                let opens = zip(plain, plain.dropFirst()).contains { $0 == "pr" && $1 == "create" }
                reach.touches.append(Touch(path: here, signal: opens ? .pullRequest : .read))
            default:
                let writes = writers.contains(verb)
                    || (verb == "sed" && plain.contains { $0.hasPrefix("-i") })
                    || (verb == "perl" && plain.contains { $0.hasPrefix("-") && $0.contains("i") })
                let paths = plain.filter { !$0.hasPrefix("-") && looksLikePath($0) }
                for (n, argument) in paths.enumerated() {
                    guard let path = absolute(argument, from: here) else { continue }
                    let changed = writes && (!copiers.contains(verb) || n == paths.count - 1)
                    reach.touches.append(Touch(path: path, signal: changed ? .change : .read))
                }
                // Whatever ran, it ran in the folder the line moved to.
                if let here, here != directory {
                    reach.touches.append(Touch(path: here, signal: .read))
                }
            }
        }
        return reach
    }

    // The folder `git worktree add` was given, past the options that take a value.
    private static func worktreeTarget(_ words: [String]) -> String? {
        let valued: Set<String> = ["-b", "-B", "--reason"]
        var i = 0
        while i < words.count {
            if valued.contains(words[i]) {
                i += 2
            } else if words[i].hasPrefix("-") {
                i += 1
            } else {
                return words[i]
            }
        }
        return nil
    }

    private static func looksLikePath(_ word: String) -> Bool {
        guard !word.contains("://") else { return false }
        return word.contains("/") || word == "." || word == ".." || word == "~"
    }

    // A path made whole: a home folder spelled out, a relative one put under the folder it
    // is relative to. A relative path with nowhere to start from says nothing.
    package static func absolute(_ path: String, from directory: String?) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var expanded = path
        if expanded == "~" || expanded.hasPrefix("~/") { expanded = home + expanded.dropFirst() }
        if expanded.hasPrefix("$HOME") { expanded = home + expanded.dropFirst(5) }
        if !expanded.hasPrefix("/") {
            guard let directory else { return nil }
            expanded = directory + "/" + expanded
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    private static func command(of tool: ToolUse) -> String {
        field(of: tool, "command") ?? tool.input
    }

    // Most agents send a call's input as JSON. Codex sends a shell command as the bare line.
    private static func field(of tool: ToolUse, _ keys: String...) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(tool.input.utf8)),
              let fields = object as? [String: Any] else { return nil }
        return keys.lazy.compactMap { fields[$0] as? String }.first { !$0.isEmpty }
    }
}

// Which known project a path belongs to. A path inside a project's folder is plain; a path
// inside a worktree of it is told by the `.git` file at the worktree's root, which points
// back at the repository it came from. Reading that file rather than asking git keeps the
// scan to a few small reads, whatever the length of the transcript.
final class CheckoutLocator {
    private let candidates: [ProjectReach.Candidate]
    private let roots: [String]
    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    // Each folder looked at, and the project and checkout root it turned out to be in.
    private var known: [String: (UUID, String)?] = [:]
    private var remotes: [String: [String]] = [:]

    init(_ context: ProjectReach.Context) {
        let resolve = Self.resolver()
        roots = context.sessionRoots.map(resolve)
        candidates = context.candidates.map { .init(id: $0.id, path: resolve($0.path)) }
    }

    func path(of projectID: UUID) -> String {
        candidates.first { $0.id == projectID }?.path ?? ""
    }

    // A long transcript names the same files over and over, so each is resolved once.
    private var resolvedPaths: [String: String] = [:]
    private let resolve = CheckoutLocator.resolver()

    func resolved(_ path: String) -> String {
        if let known = resolvedPaths[path] { return known }
        let answer = resolve(path)
        resolvedPaths[path] = answer
        return answer
    }

    // The project and checkout a path sits in, or nil for the session's own folders and
    // anywhere no known project reaches.
    func locate(_ path: String) -> (UUID, String)? {
        let resolved = resolved(path)
        if roots.contains(where: { Self.contains($0, resolved) }) { return nil }
        if let candidate = candidates
            .filter({ Self.contains($0.path, resolved) })
            .max(by: { $0.path.count < $1.path.count }) {
            return (candidate.id, candidate.path)
        }
        return worktree(around: resolved)
    }

    // The project whose remote a pull request was opened on.
    func project(for pullRequest: PullRequest) -> UUID? {
        candidates.first { pointsAt(pullRequest, remotesOf: $0.path) }?.id
    }

    func isSessionFolder(_ path: String) -> Bool {
        let resolved = resolved(path)
        return roots.contains { Self.contains($0, resolved) }
    }

    // Where to clone a repository no project holds. The checkout the pull request was
    // opened from knows the address that worked, when it is still there and points at the
    // same repository. Otherwise the address is built from the link, over SSH when the
    // session's own repository uses SSH, since that says how this person signs in.
    func cloneAddress(for pullRequest: PullRequest, from directory: String?) -> String {
        if let directory, let root = repositoryRoot(around: resolved(directory)),
           let origin = remoteURLs(of: root).first, pointsAt(pullRequest, remotesOf: root) {
            return origin
        }
        let host = pullRequest.host ?? "github.com"
        let slug = "\(pullRequest.owner ?? "")/\(pullRequest.repository ?? "")"
        let sessionRemote = roots.lazy.flatMap { self.remoteURLs(of: $0) }.first
        let overSSH = sessionRemote.map { !$0.lowercased().hasPrefix("http") } ?? false
        return overSSH ? "git@\(host):\(slug).git" : "https://\(host)/\(slug).git"
    }

    // The top of the checkout a folder sits in, found by its `.git`.
    private func repositoryRoot(around path: String) -> String? {
        var directory = path
        while directory != "/", !directory.isEmpty {
            if FileManager.default.fileExists(atPath: directory + "/.git") { return directory }
            directory = (directory as NSString).deletingLastPathComponent
        }
        return nil
    }

    // Whether a pull request was opened on a repository one of the session's own folders
    // pushes to.
    func isSessionRepository(_ pullRequest: PullRequest) -> Bool {
        roots.contains { pointsAt(pullRequest, remotesOf: $0) }
    }

    private func pointsAt(_ pullRequest: PullRequest, remotesOf checkout: String) -> Bool {
        guard let owner = pullRequest.owner?.lowercased(),
              let repository = pullRequest.repository?.lowercased() else { return false }
        let slug = owner + "/" + repository
        return remoteURLs(of: checkout).contains { url in
            var url = url.lowercased()
            if url.hasSuffix(".git") { url = String(url.dropLast(4)) }
            return url.hasSuffix("/" + slug) || url.hasSuffix(":" + slug)
        }
    }

    private func worktree(around path: String) -> (UUID, String)? {
        var directory = path
        var visited: [String] = []
        while directory != "/", directory != home, !directory.isEmpty {
            if let cached = known[directory] {
                for folder in visited { known[folder] = .some(cached) }
                return cached
            }
            visited.append(directory)
            let marker = directory + "/.git"
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: marker, isDirectory: &isDirectory) {
                let found = isDirectory.boolValue ? nil : owner(ofWorktreeAt: directory, marker: marker)
                for folder in visited { known[folder] = .some(found) }
                return found
            }
            directory = (directory as NSString).deletingLastPathComponent
        }
        for folder in visited { known[folder] = .some(nil) }
        return nil
    }

    private func owner(ofWorktreeAt directory: String, marker: String) -> (UUID, String)? {
        guard let common = Self.commonGitDirectory(ofWorktreeMarker: marker, in: directory) else { return nil }
        let repository = resolved(common)
        guard let candidate = candidates.first(where: { $0.path + "/.git" == repository }) else {
            return nil
        }
        return (candidate.id, directory)
    }

    // The repository a worktree's `.git` file points back at.
    private static func commonGitDirectory(ofWorktreeMarker marker: String, in directory: String) -> String? {
        guard let text = try? String(contentsOfFile: marker, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else {
            return nil
        }
        var gitDirectory = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        if !gitDirectory.hasPrefix("/") { gitDirectory = directory + "/" + gitDirectory }
        if let relative = try? String(contentsOfFile: gitDirectory + "/commondir", encoding: .utf8) {
            let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("/") ? trimmed : gitDirectory + "/" + trimmed
        }
        if let range = gitDirectory.range(of: "/worktrees/", options: .backwards) {
            return String(gitDirectory[..<range.lowerBound])
        }
        return nil
    }

    // Where a checkout pushes. Only `origin` counts when there is one: a fork also lists
    // the repository it came from, and a pull request there is not the fork's work.
    private func remoteURLs(of checkout: String) -> [String] {
        if let cached = remotes[checkout] { return cached }
        let marker = checkout + "/.git"
        var isDirectory: ObjCBool = false
        let gitDirectory: String? = if !FileManager.default.fileExists(atPath: marker, isDirectory: &isDirectory) {
            nil
        } else if isDirectory.boolValue {
            marker
        } else {
            Self.commonGitDirectory(ofWorktreeMarker: marker, in: checkout)
        }
        let config = gitDirectory.flatMap { try? String(contentsOfFile: $0 + "/config", encoding: .utf8) } ?? ""
        var byRemote: [(remote: String, url: String)] = []
        var section = ""
        for line in config.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                section = trimmed
                continue
            }
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            guard section.hasPrefix("[remote "), parts.count == 2,
                  parts[0].trimmingCharacters(in: .whitespaces) == "url" else { continue }
            byRemote.append((section, parts[1].trimmingCharacters(in: .whitespaces)))
        }
        let origin = byRemote.filter { $0.remote == "[remote \"origin\"]" }
        let urls = (origin.isEmpty ? byRemote : origin).map(\.url)
        remotes[checkout] = urls
        return urls
    }

    private static func contains(_ root: String, _ path: String) -> Bool {
        path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }

    // A path with its links followed, including one that is not there yet: the part that
    // exists is resolved and the rest put back on, so a file about to be written still
    // lands in the same folder as the ones beside it.
    private static func resolver() -> (String) -> String {
        { path in
            var existing = URL(fileURLWithPath: path).standardizedFileURL
            var rest: [String] = []
            while !FileManager.default.fileExists(atPath: existing.path), existing.path != "/" {
                rest.insert(existing.lastPathComponent, at: 0)
                existing = existing.deletingLastPathComponent()
            }
            var resolved = existing.resolvingSymlinksInPath().path
            for component in rest { resolved = (resolved as NSString).appendingPathComponent(component) }
            return resolved
        }
    }
}
