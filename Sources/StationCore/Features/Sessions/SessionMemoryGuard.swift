#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

// How much memory one turn's processes may hold together before the app stops it. The
// automatic choice leaves most of the machine to everything else, which is right for a
// turn that runs away; a fixed choice suits work that genuinely needs a large build.
package enum SessionMemoryLimit: Int, CaseIterable, Identifiable, Sendable {
    case automatic = 0
    case twoGB = 2
    case fourGB = 4
    case eightGB = 8
    case twelveGB = 12
    case sixteenGB = 16
    case twentyFourGB = 24
    case thirtyTwoGB = 32
    case sixtyFourGB = 64

    package static let fallback = SessionMemoryLimit.automatic

    // A limit the machine could never reach would never stop anything, so it is not
    // offered. Automatic is always there because it is a share of whatever RAM exists.
    package static func choices(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory)
        -> [SessionMemoryLimit] {
        allCases.filter { $0 == .automatic || $0.bytes(physicalMemory: physicalMemory) <= physicalMemory }
    }

    package static func resolved(_ rawValue: Int) -> SessionMemoryLimit {
        SessionMemoryLimit(rawValue: rawValue) ?? fallback
    }

    package var id: Int { rawValue }

    package var title: String {
        self == .automatic ? "Automatic" : "\(rawValue) GB"
    }

    package func bytes(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> UInt64 {
        guard self != .automatic else {
            return min(8 * 1_024 * 1_024 * 1_024, physicalMemory / 4)
        }
        return UInt64(rawValue) * 1_024 * 1_024 * 1_024
    }

    package func detail(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String? {
        guard self == .automatic else { return nil }
        let bytes = Int64(bytes(physicalMemory: physicalMemory))
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

// The CLI can start builds in other process groups. Remember their identities while
// they belong to the turn so that changing groups or losing a parent does not hide them.
package final class SessionMemoryGuard: @unchecked Sendable {
    package struct Violation: Sendable {
        package let bytes: UInt64
        package let limit: UInt64
        package let largestPID: pid_t
        package let largestBytes: UInt64
        package let largestProcessName: String?

        package var message: String {
            let used = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
            let allowed = ByteCountFormatter.string(fromByteCount: Int64(limit), countStyle: .memory)
            let largestUsed = ByteCountFormatter.string(fromByteCount: Int64(largestBytes),
                                                       countStyle: .memory)
            let process = largestProcessName.map { "\($0) (PID \(largestPID))" }
                ?? "PID \(largestPID)"
            return "Stopped to protect your Mac: this session's agent and child processes used "
                + "\(used), exceeding the \(allowed) memory limit. "
                + "Largest process: \(process) used \(largestUsed). Review this process before trying again."
        }
    }

    package struct ProcessEntry {
        package let identity: ProcessIdentity
        package let parentPID: pid_t
        package let group: pid_t

        package init(identity: ProcessIdentity, parentPID: pid_t, group: pid_t) {
            self.identity = identity
            self.parentPID = parentPID
            self.group = group
        }
    }

    package struct ProcessTree {
        package let root: ProcessIdentity
        private var tracked: [pid_t: ProcessIdentity]

        package init(root: ProcessIdentity) {
            self.root = root
            tracked = [root.pid: root]
        }

        package mutating func members(in processes: [ProcessEntry]) -> [ProcessEntry] {
            var owned = Dictionary(uniqueKeysWithValues: processes.compactMap { process in
                tracked[process.identity.pid] == process.identity
                    ? (process.identity.pid, process) : nil
            })
            // A child can be reparented between samples. The isolated group still names
            // our work, but only while a known member proves that the group is still ours.
            if owned.values.contains(where: { $0.group == root.pid }) {
                for process in processes where process.group == root.pid {
                    owned[process.identity.pid] = process
                }
            }
            var added = true
            while added {
                added = false
                for process in processes where owned[process.identity.pid] == nil {
                    guard let parent = owned[process.parentPID],
                          parent.identity.startedAt <= process.identity.startedAt else { continue }
                    owned[process.identity.pid] = process
                    added = true
                }
            }
            tracked = owned.mapValues(\.identity)
            return Array(owned.values)
        }
    }

    private let lock = NSLock()
    private let timer: DispatchSourceTimer
    private let byteLimit: UInt64
    private let onLimit: @Sendable (Violation) -> Void
    private let registry: ShellRegistry?
    private var stopped = false
    private var recordedViolation: Violation?
    // Only the timer's serial queue touches the tree.
    private var tree: ProcessTree
    // The turn's own leaders, kept for whoever ends the turn. Read from the main actor,
    // written by the timer, so it lives under the lock rather than beside the tree.
    private var leaders: [ProcessIdentity] = []

    package init?(processGroup: pid_t, limit: UInt64, registry: ShellRegistry? = nil,
          onLimit: @escaping @Sendable (Violation) -> Void) {
        guard processGroup > 1, processGroup != getpgrp(),
              let root = ProcessIdentity.of(processGroup) else { return nil }
        tree = ProcessTree(root: root)
        byteLimit = limit
        self.registry = registry
        self.onLimit = onLimit
        timer = DispatchSource.makeTimerSource(
            queue: DispatchQueue(label: "session-memory-\(processGroup)", qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: .milliseconds(250),
                       leeway: .milliseconds(25))
        timer.setEventHandler { @Sendable [weak self] in self?.sample() }
        timer.resume()
    }

    deinit { timer.cancel() }

    package var violation: Violation? { lock.withLock { recordedViolation } }

    // The process groups this turn started that killing the CLI's own group would miss.
    // A command the CLI runs leads a group of its own, so it survives its parent and is
    // reparented away, which leaves the tree as the only thing that still names it.
    package var startedGroups: [ProcessIdentity] { lock.withLock { leaders } }

    // Synchronizes with a limit crossing, so exit handling cannot mistake a memory stop
    // for a normal completion and start another turn before the UI callback arrives.
    @discardableResult
    package func stop() -> Violation? {
        lock.withLock {
            stopped = true
            timer.cancel()
            return recordedViolation
        }
    }

    private func sample() {
        guard !lock.withLock({ stopped }), let processes = Self.processes() else { return }
        let members = tree.members(in: processes)
        noteLeaders(among: members)
        var total: UInt64 = 0
        var largest: (identity: ProcessIdentity, bytes: UInt64) = (tree.root, 0)
        for process in members {
            guard let bytes = Self.footprint(of: process.identity) else { continue }
            total += bytes
            if bytes > largest.bytes { largest = (process.identity, bytes) }
        }
        guard total > byteLimit else { return }
        let violation = Violation(bytes: total, limit: byteLimit,
                                  largestPID: largest.identity.pid, largestBytes: largest.bytes,
                                  largestProcessName: Self.processName(of: largest.identity))
        let shouldReport = lock.withLock {
            guard !stopped else { return false }
            recordedViolation = violation
            stopped = true
            timer.cancel()
            // Do this off the main actor: memory can grow fast enough that waiting for
            // the UI, or allowing a graceful shutdown, exhausts the machine first.
            if members.contains(where: {
                $0.group == tree.root.pid && $0.identity.isAlive
                    && getpgid($0.identity.pid) == tree.root.pid
            }) {
                CommandRunner.signalProcessGroup(tree.root.pid, signal: SIGKILL)
            }
            for process in members where process.identity.pid > 1 && process.identity.isAlive {
                kill(process.identity.pid, SIGKILL)
            }
            return true
        }
        if shouldReport { onLimit(violation) }
    }

    // Keeps the written-down list level with what is actually running. A note is worth
    // writing only for a group leader: the rest of the turn's processes go when the group
    // they sit in goes, and the CLI's own group is already stopped by whoever stops it.
    private func noteLeaders(among members: [ProcessEntry]) {
        let found = Self.groupLeaders(among: members, root: tree.root.pid)
        let known = lock.withLock { leaders }
        guard found != known else { return }
        lock.withLock { leaders = found }
        guard let registry else { return }
        let foundPIDs = Set(found.map(\.pid))
        for leader in found where !known.contains(leader) { registry.record(leader) }
        for leader in known where !foundPIDs.contains(leader.pid) { registry.forget(leader) }
    }

    // A leader is a process whose group is its own, which is what a command run on its
    // own becomes. The CLI's group is left out: whoever stops the turn signals that one
    // already, and it is the only group that goes down with its parent.
    //
    // Sorted because the tree hands its members back in whatever order they sit in a
    // dictionary. Two readings of one unchanged set have to look equal, or the check for
    // what is new and what has gone would run against a fresh order every quarter second.
    package static func groupLeaders(among members: [ProcessEntry], root: pid_t) -> [ProcessIdentity] {
        members
            .filter { $0.identity.pid == $0.group && $0.group != root }
            .map(\.identity)
            .sorted { $0.pid < $1.pid }
    }

    package static func footprint(of process: ProcessIdentity) -> UInt64? {
        #if os(Linux)
        guard let bytes = ProcFS.memoryBytes(of: process.pid), process.isAlive else { return nil }
        return bytes
        #else
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(process.pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0, process.isAlive else { return nil }
        // Footprint includes compressed memory, which disappears from an RSS reading
        // just when the machine is struggling to free RAM.
        return usage.ri_phys_footprint
        #endif
    }

    // Capture the executable before stopping it; a PID alone cannot identify it afterward.
    package static func processName(of process: ProcessIdentity) -> String? {
        #if os(Linux)
        guard let name = ProcFS.name(of: process.pid), process.isAlive else { return nil }
        return name
        #else
        // Swift cannot import PROC_PIDPATHINFO_MAXSIZE, which is four times MAXPATHLEN.
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let size = UInt32(buffer.count)
        let hasPath = proc_pidpath(process.pid, &buffer, size) > 0
        if !hasPath {
            buffer = [UInt8](repeating: 0, count: buffer.count)
            guard proc_name(process.pid, &buffer, size) > 0 else { return nil }
        }
        guard process.isAlive else { return nil }
        let value = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        let name = hasPath ? URL(fileURLWithPath: value).lastPathComponent : value
        return name.isEmpty ? nil : name
        #endif
    }

    package static func processes() -> [ProcessEntry]? {
        #if os(Linux)
        let entries = ProcFS.processes()
        guard !entries.isEmpty else { return nil }
        return entries.map {
            ProcessEntry(identity: ProcessIdentity(pid: $0.pid, startedAt: $0.startTicks),
                         parentPID: $0.parent, group: $0.group)
        }
        #else
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        let stride = MemoryLayout<kinfo_proc>.stride
        // Process creation can outgrow the buffer between the size query and the read.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
            var entries = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 64)
            size = entries.count * stride
            let result = entries.withUnsafeMutableBytes {
                sysctl(&mib, 4, $0.baseAddress, &size, nil, 0)
            }
            if result != 0 {
                if errno == ENOMEM { continue }
                return nil
            }
            return entries.prefix(size / stride).map { entry in
                let started = entry.kp_proc.p_starttime
                return ProcessEntry(identity: ProcessIdentity(
                    pid: entry.kp_proc.p_pid,
                    startedAt: Int64(started.tv_sec) * 1_000_000 + Int64(started.tv_usec)),
                    parentPID: entry.kp_eproc.e_ppid, group: entry.kp_eproc.e_pgid)
            }
        }
        return nil
        #endif
    }
}
