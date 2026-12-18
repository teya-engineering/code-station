import Foundation

// What Linux says about its processes, read from /proc. A Mac answers the same questions
// through sysctl and libproc, and has no /proc, so there every reading comes back empty.
package enum ProcFS {
    package struct Stat: Equatable {
        package var pid: pid_t
        package var parent: pid_t
        package var group: pid_t
        // Clock ticks after boot. Only ever compared, to tell a process from a later one
        // that was given the same number.
        package var startTicks: Int64
    }

    package static func stat(of pid: pid_t) -> Stat? {
        guard let text = read("/proc/\(pid)/stat") else { return nil }
        return parseStat(text)
    }

    // The name in brackets may hold spaces and brackets of its own, so the fields are
    // counted from the last closing bracket. After it come the state, the parent, the
    // group, and seventeen fields on, the start time.
    package static func parseStat(_ text: String) -> Stat? {
        guard let close = text.lastIndex(of: ")"),
              let pid = pid_t(text[..<close].split(separator: " ").first ?? "") else { return nil }
        let fields = text[text.index(after: close)...].split(separator: " ")
        guard fields.count > 19,
              let parent = pid_t(fields[1]), let group = pid_t(fields[2]),
              let start = Int64(fields[19]) else { return nil }
        return Stat(pid: pid, parent: parent, group: group, startTicks: start)
    }

    package static func processes() -> [Stat] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        return names.compactMap { pid_t($0) }.compactMap { stat(of: $0) }
    }

    // Resident memory plus what has gone to swap, so a process cannot look smaller just
    // because the machine is short of memory and pushed some of it out.
    package static func memoryBytes(of pid: pid_t) -> UInt64? {
        let fields = memoryFields(of: pid)
        guard let resident = fields["VmRSS"] else { return nil }
        return resident + (fields["VmSwap"] ?? 0)
    }

    package static func memoryFields(of pid: pid_t) -> [String: UInt64] {
        read("/proc/\(pid)/status").map(statusFields) ?? [:]
    }

    // The "Vm" lines of a status file, in bytes. The kernel writes them in kB.
    package static func statusFields(_ text: String) -> [String: UInt64] {
        var fields: [String: UInt64] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].hasPrefix("Vm"),
                  let kilobytes = UInt64(parts[1].split(whereSeparator: \.isWhitespace).first ?? "")
            else { continue }
            fields[String(parts[0])] = kilobytes * 1_024
        }
        return fields
    }

    package static func name(of pid: pid_t) -> String? {
        if let path = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe"),
           !path.isEmpty {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        let name = read("/proc/\(pid)/comm")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }

    // Files under /proc report a size of zero, so they are read to the end rather than
    // by their size.
    private static func read(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}
