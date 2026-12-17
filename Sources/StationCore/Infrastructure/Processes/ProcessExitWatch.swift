#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import Synchronization

// Calls back once a child process exits, without collecting its exit status, so the
// handler can still wait for it. Once cancelled the handler never runs, and the exit is
// left to whoever stopped the process.
package final class ProcessExitWatch: Sendable {
    #if canImport(Darwin)
    private let source: any DispatchSourceProcess
    #else
    private let cancelled = Mutex(false)
    #endif

    private init(pid: pid_t, queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
        #if canImport(Darwin)
        source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler(handler: handler)
        #else
        // Linux has no dispatch source for an exit, so a thread waits for it. WNOWAIT
        // leaves the exit uncollected, as the Mac's source does.
        Thread.detachNewThread { [self] in
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
            queue.async { [self] in
                if !cancelled.withLock({ $0 }) { handler() }
            }
        }
        #endif
    }

    package static func start(pid: pid_t, queue: DispatchQueue,
                              handler: @escaping @Sendable () -> Void) -> ProcessExitWatch {
        let watch = ProcessExitWatch(pid: pid, queue: queue, handler: handler)
        #if canImport(Darwin)
        watch.source.resume()
        #endif
        return watch
    }

    package func cancel() {
        #if canImport(Darwin)
        source.cancel()
        #else
        cancelled.withLock { $0 = true }
        #endif
    }
}
