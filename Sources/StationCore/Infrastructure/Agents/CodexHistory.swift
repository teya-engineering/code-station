import Foundation
import Synchronization

// Codex files every thread under the folder it ran in and never deletes one on its own.
// A worktree's folder is gone once the worktree is removed, so its threads, including the
// short helper runs and review subagents nobody sees, can no longer be resumed and only
// take space. Codex is asked to delete them through its app server, which keeps its own
// databases and its thread list in step, rather than by removing its files by hand.
package enum CodexHistory {
    private static let sourceKinds = ["cli", "vscode", "exec", "appServer", "subAgent",
                                      "subAgentReview", "subAgentCompact",
                                      "subAgentThreadSpawn", "subAgentOther", "unknown"]

    // Returns how many threads were deleted. Nothing is reported on failure: a thread
    // left behind costs disk, not correctness.
    @discardableResult
    package static func remove(folder: String,
                               executable: String? = ProcessManager.resolve(AgentKind.codex.command))
        async -> Int {
        guard let executable else { return 0 }
        let exchange = Exchange(folder: folder)
        _ = try? await CommandRunner.run(
            executable: executable, arguments: ["app-server"],
            environment: ProcessManager.environment(),
            input: exchange.start(),
            outputLineHandler: exchange.receive,
            timeout: .seconds(120),
            outputByteLimit: 65_536)
        return exchange.deleted
    }

    // Lists the folder's threads page by page, live ones and then archived ones, and
    // deletes them one at a time once the list is complete, so a delete never shifts a
    // page that is still being read.
    private final class Exchange: Sendable {
        private enum Phase { case starting, listing, deleting }

        private struct State {
            var framer = AgentMessageFramer(format: .jsonLines)
            var requestID = 0
            var phase = Phase.starting
            var archived = false
            var found: Set<String> = []
            var queue: [String] = []
            var deleted = 0
        }

        private let folder: String
        private let state = Mutex(State())

        init(folder: String) { self.folder = folder }

        var deleted: Int { state.withLock { $0.deleted } }

        func start() -> Data {
            state.withLock { request(&$0, "initialize",
                                     ["clientInfo": ["name": "code_station_cleanup", "version": "1"]]) }
        }

        func receive(_ line: String) -> CommandRunner.OutputLineAction {
            state.withLock { state in
                guard let data = line.data(using: .utf8),
                      let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      message["id"] as? Int == state.requestID else { return .none }
                let result = message["result"] as? [String: Any]

                switch state.phase {
                case .starting:
                    state.phase = .listing
                    let initialized = state.framer.frame(["jsonrpc": "2.0", "method": "initialized"]) ?? Data()
                    return .write(initialized + list(&state, cursor: nil))
                case .listing:
                    // A failed list ends the exchange: deleting part of a folder's threads
                    // on an answer that could not be read is worse than leaving them all.
                    guard let result else { return .finishProcess }
                    let rows = result["data"] as? [[String: Any]] ?? []
                    state.found.formUnion(rows.compactMap { $0["id"] as? String })
                    if let cursor = result["nextCursor"] as? String {
                        return .write(list(&state, cursor: cursor))
                    }
                    if !state.archived {
                        state.archived = true
                        return .write(list(&state, cursor: nil))
                    }
                    state.phase = .deleting
                    state.queue = state.found.sorted()
                    return nextDelete(&state)
                case .deleting:
                    if result != nil { state.deleted += 1 }
                    return nextDelete(&state)
                }
            }
        }

        private func nextDelete(_ state: inout State) -> CommandRunner.OutputLineAction {
            guard !state.queue.isEmpty else { return .finishProcess }
            let id = state.queue.removeFirst()
            return .write(request(&state, "thread/delete", ["threadId": id]))
        }

        private func list(_ state: inout State, cursor: String?) -> Data {
            var params: [String: Any] = ["cwd": [folder], "sourceKinds": sourceKinds,
                                         "archived": state.archived, "limit": 100]
            if let cursor { params["cursor"] = cursor }
            return request(&state, "thread/list", params)
        }

        private func request(_ state: inout State, _ method: String, _ params: [String: Any]) -> Data {
            state.requestID += 1
            return state.framer.frame(["jsonrpc": "2.0", "id": state.requestID,
                                       "method": method, "params": params]) ?? Data()
        }
    }
}
