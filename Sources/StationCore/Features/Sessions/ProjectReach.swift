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

    // The projects worth suggesting, strongest first.
    package static func suggestions(in messages: [ChatMessage], context: Context) -> [Hit] {
        scan(messages, context: context)
            .filter(\.isWorthSuggesting)
            .sorted { ($0.strongest, $0.changes, $0.reads) > ($1.strongest, $1.changes, $1.reads) }
    }

    package static func scan(_ messages: [ChatMessage], context: Context) -> [Hit] {
        let locator = CheckoutLocator(context)
        var hits: [UUID: Hit] = [:]
        var lastChange: [UUID: String] = [:]
        var made: Set<String> = []
        var turn = 0

        func record(_ projectID: UUID, checkout: String, signal: Signal, path: String,
                    pullRequest: PullRequest?) {
            var hit = hits[projectID] ?? Hit(projectID: projectID, checkout: checkout)
            hit.strongest = max(hit.strongest, signal)
            if signal == .read {
                hit.reads += 1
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
                let reach = reach(of: tool, from: context.workingDirectory)
                made.formUnion(reach.madeWorktrees.map(locator.resolved))
                let opened = tool.name == "Bash" ? tool.result.flatMap {
                    PullRequestScanner.opened(command: command(of: tool), output: $0)
                } : nil
                var openedPlaced = false
                for touch in reach.touches {
                    guard let located = locator.locate(touch.path) else { continue }
                    let (projectID, checkout) = located
                    // `gh pr create` that printed no link made nothing, but it was still
                    // aimed at that repository.
                    var signal = touch.signal
                    if signal == .pullRequest, opened == nil { signal = .change }
                    record(projectID, checkout: checkout, signal: signal,
                           path: locator.resolved(touch.path),
                           pullRequest: signal == .pullRequest ? opened : nil)
                    if signal == .pullRequest { openedPlaced = true }
                }
                // A pull request opened with `--repo`, from the session's own folder,
                // names its repository only in the link.
                if let opened, !openedPlaced, let projectID = locator.project(for: opened) {
                    record(projectID, checkout: hits[projectID]?.checkout ?? locator.path(of: projectID),
                           signal: .pullRequest, path: opened.url, pullRequest: opened)
                }
            }
        }

        return hits.values.map { hit in
            var hit = hit
            hit.madeWorktree = made.contains(hit.checkout)
            return hit
        }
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
            return shellReach(command(of: tool), from: directory)
        default:
            return CallReach()
        }
    }

    // Git commands that leave the checkout, its history or its remote different.
    private static let changingGit: Set<String> = [
        "add", "am", "apply", "checkout", "cherry-pick", "commit", "merge", "mv", "pull",
        "push", "rebase", "reset", "restore", "revert", "rm", "stash", "switch", "tag", "worktree"
    ]

    // Commands that write to the paths they are given.
    private static let writers: Set<String> = [
        "chmod", "cp", "install", "ln", "mkdir", "mv", "patch", "rm", "rmdir", "tee", "touch",
        "truncate"
    ]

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

            for word in words where word.isRedirect {
                guard !word.text.hasPrefix("/dev/"), let path = absolute(word.text, from: here) else { continue }
                reach.touches.append(Touch(path: path, signal: .change))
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
                reach.touches.append(Touch(path: at, signal: changingGit.contains(subcommand) ? .change : .read))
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
                for argument in plain where !argument.hasPrefix("-") && looksLikePath(argument) {
                    guard let path = absolute(argument, from: here) else { continue }
                    reach.touches.append(Touch(path: path, signal: writes ? .change : .read))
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
    private var remotes: [UUID: [String]] = [:]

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
        guard let owner = pullRequest.owner?.lowercased(),
              let repository = pullRequest.repository?.lowercased() else { return nil }
        let slug = owner + "/" + repository
        return candidates.first { candidate in
            remoteURLs(of: candidate).contains { url in
                var url = url.lowercased()
                if url.hasSuffix(".git") { url = String(url.dropLast(4)) }
                return url.hasSuffix("/" + slug) || url.hasSuffix(":" + slug)
            }
        }?.id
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
        guard let text = try? String(contentsOfFile: marker, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else {
            return nil
        }
        var gitDirectory = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        if !gitDirectory.hasPrefix("/") { gitDirectory = directory + "/" + gitDirectory }
        let common: String
        if let relative = try? String(contentsOfFile: gitDirectory + "/commondir", encoding: .utf8) {
            let trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
            common = trimmed.hasPrefix("/") ? trimmed : gitDirectory + "/" + trimmed
        } else if let range = gitDirectory.range(of: "/worktrees/", options: .backwards) {
            common = String(gitDirectory[..<range.lowerBound])
        } else {
            return nil
        }
        let repository = resolved(common)
        guard let candidate = candidates.first(where: { $0.path + "/.git" == repository }) else {
            return nil
        }
        return (candidate.id, directory)
    }

    private func remoteURLs(of candidate: ProjectReach.Candidate) -> [String] {
        if let cached = remotes[candidate.id] { return cached }
        let config = (try? String(contentsOfFile: candidate.path + "/.git/config", encoding: .utf8)) ?? ""
        let urls = config.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "url" else { return nil }
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
        remotes[candidate.id] = urls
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
