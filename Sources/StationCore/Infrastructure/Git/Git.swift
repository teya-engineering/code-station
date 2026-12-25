import Foundation
import Synchronization

// The one way the app starts git. Every part of the app that runs git goes through this
// runner, so they all behave the same way: same lookup, same environment, same pipe
// handling.
package enum Git {
    package static let outputByteLimit = 8 << 20

    package struct Tool: Sendable {
        package var path: String
        package var searchPath: String
    }

    // ProcessManager owns executable lookup, and a Finder launched app has almost no PATH,
    // so reuse it rather than assuming /usr/bin/git exists.
    package static func tool() -> Tool? {
        guard let path = ProcessManager.resolve("git") else { return nil }
        return Tool(path: path, searchPath: ProcessManager.searchPath)
    }

    package struct Output: Sendable {
        package var text = ""
        package var errorText = ""
        package var status: Int32 = -1
        package var truncated = false
        // The command was stopped for running past its timeout, which says the other end
        // was slow rather than that it said no.
        package var timedOut = false

        package init(text: String = "", errorText: String = "", status: Int32 = -1, truncated: Bool = false, timedOut: Bool = false) {
            self.text = text
            self.errorText = errorText
            self.status = status
            self.truncated = truncated
            self.timedOut = timedOut
        }

        package var ok: Bool { status == 0 }
        // Most answers are one line, and git ends every one of them with a newline.
        package var trimmedText: String { text.trimmed }
        package var failureMessage: String {
            let trimmed = errorText.trimmed
            return trimmed.isEmpty ? "git exited with code \(status)." : trimmed
        }

        // The two numbers `rev-list --left-right --count ours...theirs` prints: commits
        // only ours has, then commits only theirs has. Every caller names the local side
        // first so the pair reads the same way everywhere. Nil when git could not say.
        package var aheadBehind: (ahead: Int, behind: Int)? {
            let counts = text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
            guard ok, counts.count == 2 else { return nil }
            return (counts[0], counts[1])
        }
    }

    // `directory` is nil for callers that steer git with `-C` instead: the folder they
    // target may no longer exist, and a missing working directory would keep the
    // process from launching at all.
    package static func run(_ tool: Tool, _ arguments: [String], in directory: URL? = nil,
                    timeout: TimeInterval? = nil,
                    captureByteLimit: Int = Git.outputByteLimit,
                    environment extra: [String: String] = [:],
                    outputChunkHandler: (@Sendable (Data) -> Void)? = nil) -> Output {
        var environment = GitEnvironment.nonInteractive(searchPath: tool.searchPath)
        // What a caller adds wins over the shared settings. A snapshot sends
        // GIT_INDEX_FILE, an index of its own to record into, so that recording cannot
        // disturb the one the reader's own staged work lives in.
        environment.merge(extra) { _, override in override }

        do {
            return try Output(CommandRunner.runBlocking(
                executable: tool.path,
                arguments: arguments,
                currentDirectory: directory,
                environment: environment,
                outputChunkHandler: outputChunkHandler,
                timeout: timeout.map { .seconds($0) },
                outputByteLimit: captureByteLimit
            ))
        } catch {
            return Output(failing: error)
        }
    }

    // The same run for a caller that stops at the first command git refuses.
    @discardableResult
    package static func check(_ tool: Tool, _ arguments: [String], in directory: URL? = nil,
                      environment: [String: String] = [:]) throws(GitFailure) -> Output {
        let output = run(tool, arguments, in: directory, environment: environment)
        guard output.ok else { throw GitFailure(message: output.failureMessage) }
        return output
    }

    // The same run for a command the caller may give up on, such as a fetch the user
    // stops: cancelling the calling task stops git and everything it started.
    package static func runCancellable(_ tool: Tool, _ arguments: [String], in directory: URL? = nil,
                               timeout: TimeInterval? = nil) async -> Output {
        do {
            return try await Output(CommandRunner.run(
                executable: tool.path,
                arguments: arguments,
                currentDirectory: directory,
                environment: GitEnvironment.nonInteractive(searchPath: tool.searchPath),
                timeout: timeout.map { .seconds($0) },
                outputByteLimit: Git.outputByteLimit
            ))
        } catch {
            return Output(failing: error)
        }
    }

    // Git is slow enough on a big repo to be felt, so it runs on a serial background
    // queue rather than the main thread or an unbounded number of shared workers.
    //
    // A read that is replaced by a newer one is cancelled, but by then its work may sit in
    // the queue in front of the newer read. A caller that passes `skipped` gets it back
    // instead when its task was cancelled before the work's turn came, so the queue moves
    // on to work someone still waits for.
    package static func offMain<T: Sendable>(lane: Lane = .background, skipped: T? = nil,
                                     _ work: @escaping @Sendable () -> T) async -> T {
        let cancelled = CancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let queue = switch lane {
                case .interactive: interactiveQueue
                case .background: backgroundQueue
                case .slow: slowQueue
                }
                queue.async {
                    if let skipped, cancelled.isSet {
                        continuation.resume(returning: skipped)
                    } else {
                        continuation.resume(returning: work())
                    }
                }
            }
        } onCancel: {
            cancelled.set()
        }
    }

    private final class CancelFlag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool { value.load(ordering: .relaxed) }
        func set() { value.store(true, ordering: .relaxed) }
    }

    // Git commands use blocking process and pipe calls. Serial queues keep those calls
    // from exhausting the shared dispatch pool when many folders need inspection.
    //
    // There are three. Reads a person is watching for must not wait behind the periodic
    // sweep over every repository in the sidebar, and neither may wait behind work that
    // can take many seconds: a fetch, a call to GitHub, sizing a folder on disk. The
    // interactive and slow lanes never change the index or the working tree, and
    // GIT_OPTIONAL_LOCKS=0 means lanes in the same repository cannot fight over the
    // index, so running them side by side is safe. Anything that changes a checkout
    // stays on the background lane, where it runs one at a time.
    package enum Lane: Sendable { case interactive, background, slow }

    private static let backgroundQueue = DispatchQueue(
        label: "com.teya.code-station.git",
        qos: .userInitiated
    )
    private static let interactiveQueue = DispatchQueue(
        label: "com.teya.code-station.git.interactive",
        qos: .userInitiated
    )
    private static let slowQueue = DispatchQueue(
        label: "com.teya.code-station.git.slow",
        qos: .userInitiated
    )

    // MARK: - Shared commands

    // What a caller says when git itself is missing. The two wordings belong to different
    // screens.
    package static let notFoundMessage = "Could not find git on PATH."
    package static let unavailableMessage = "Git is unavailable."

    // The tree every repository has with nothing in it, which stands in for the last
    // commit in a repository that has none yet.
    package static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    // Keeps a repository's own diff drivers from running, so a diff is always git's own
    // output.
    package static let plainDiff = ["--no-ext-diff", "--no-textconv"]
    // A patch the app reads names its sides a/ and b/, whatever diff.noprefix or
    // diff.mnemonicPrefix the user has set.
    package static let patchPrefixes = ["--src-prefix=a/", "--dst-prefix=b/"]

    // The branch HEAD is on. Fails without a message on a detached head, which is on none.
    package static func currentBranch(_ tool: Tool, in directory: URL) -> Output {
        run(tool, ["symbolic-ref", "--quiet", "--short", "HEAD"], in: directory)
    }

    // The files a stopped merge, rebase or stash left with conflicts to resolve.
    package static func conflictedPaths(_ tool: Tool, in directory: URL) -> [String] {
        let output = run(tool, ["diff", "--name-only", "--diff-filter=U", "-z"], in: directory)
        return output.ok ? output.text.split(separator: "\0").map(String.init) : []
    }
}

// What git said when a command it was asked to run failed.
package struct GitFailure: LocalizedError, Sendable {
    package let message: String

    package init(message: String) {
        self.message = message
    }
    package var errorDescription: String? { message }
}

extension Git.Output {
    // What a command that ran had to say.
    fileprivate init(_ output: CommandRunner.Output) {
        text = output.output
        errorText = output.errorOutput
        status = output.status
        truncated = output.outputTruncated || output.errorOutputTruncated
    }

    // A command that never gave an answer: it could not start, or was stopped.
    fileprivate init(failing error: any Error) {
        errorText = error.localizedDescription
        timedOut = error as? CommandRunner.RunError == .timedOut
    }
}
