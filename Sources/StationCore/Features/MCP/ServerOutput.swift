import Foundation

// Readings taken off what a server prints while Code Station runs it.
package enum ServerOutput {
    // The last line with something on it, for the folded Output row.
    package static func lastLine(in log: String) -> String? {
        log.split(whereSeparator: \.isNewline)
            .last { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // The line most likely to name why a start failed: the last one that reads as an
    // error. A stack trace's indented frames and the exit line the app adds say less than
    // the line above them, so they are passed over.
    package static func faultLine(in log: String) -> String? {
        let lines = log.split(whereSeparator: \.isNewline).map(String.init)
        let candidates = lines.filter { line in
            guard let first = line.first, !first.isWhitespace, !line.hasPrefix("Exited") else { return false }
            let lower = line.lowercased()
            return faultWords.contains { lower.contains($0) }
        }
        return candidates.last?.trimmingCharacters(in: .whitespaces)
    }

    private static let faultWords = ["error", "failed", "fatal", "cannot", "can't", "could not",
                                     "no such", "not found", "denied", "refused", "panic", "exception"]

    // How long a server has been up, as short as it reads: "for 42s", "for 3 min",
    // "for 2 h 14 min".
    package static func uptime(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        if seconds < 60 { return "for \(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "for \(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "for \(hours) h" : "for \(hours) h \(rest) min"
    }
}
