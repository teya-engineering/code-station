import Foundation
import Synchronization

package final class StreamBatcher: Sendable {
    package init() {}
    package struct Batch: Sendable {
        package var events: [StreamEvent] = []
        package var stderr = ""
        package var stdoutActivity = false
        package var stdoutClosed = false
        package var stderrClosed = false
    }

    private struct State: Sendable {
        package var pending = Batch()
        package var flushScheduled = false
    }
    private let state = Mutex(State())

    package func append(events: [StreamEvent] = [], stderr: String = "",
                stdoutActivity: Bool = false, stdoutClosed: Bool = false,
                stderrClosed: Bool = false) -> Bool {
        state.withLock { state in
            state.pending.events.append(contentsOf: events)
            state.pending.stderr += stderr
            state.pending.stdoutActivity = state.pending.stdoutActivity || stdoutActivity
            state.pending.stdoutClosed = state.pending.stdoutClosed || stdoutClosed
            state.pending.stderrClosed = state.pending.stderrClosed || stderrClosed
            guard !state.flushScheduled else { return false }
            state.flushScheduled = true
            return true
        }
    }

    package func drain() -> Batch {
        state.withLock { state in
            let batch = state.pending
            state = State()
            return batch
        }
    }
}
