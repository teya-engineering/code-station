import Foundation

package final class TerminalOutputBuffer: @unchecked Sendable {
    private let condition = NSCondition()
    private let capacity: Int
    private var pending = Data()
    private var closed = false

    package init(capacity: Int = 256 * 1024) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    // Called only from the PTY's read queue. Blocking here lets the kernel's terminal
    // buffer slow the writer without blocking the UI or discarding escape sequences.
    package func append(_ data: Data) -> Bool {
        precondition(data.count <= capacity)
        condition.lock()
        defer { condition.unlock() }
        while !closed, pending.count + data.count > capacity { condition.wait() }
        guard !closed, !data.isEmpty else { return false }
        let needsFlush = pending.isEmpty
        pending.append(data)
        return needsFlush
    }

    package func drain() -> Data {
        condition.lock()
        defer { condition.unlock() }
        let data = pending
        pending = Data()
        condition.broadcast()
        return data
    }

    package func close() {
        condition.lock()
        defer { condition.unlock() }
        closed = true
        pending = Data()
        condition.broadcast()
    }
}
