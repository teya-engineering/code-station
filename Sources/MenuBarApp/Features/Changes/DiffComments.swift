import Foundation

// Where a diff that takes comments keeps room for them. It is handed to the builder off
// the main thread, so it carries only the ids of the lines a thread hangs from; the cards
// themselves are views laid over those rows.
struct DiffComments: Sendable, Equatable {
    var threads: Set<Int> = []

    static func key(_ anchor: DiffAnchor) -> String { "\(anchor.side.rawValue):\(anchor.line)" }

    static func anchor(_ key: String) -> DiffAnchor? {
        let parts = key.split(separator: ":")
        guard parts.count == 2, let side = ReviewSide(rawValue: String(parts[0])),
              let line = Int(parts[1]) else { return nil }
        return DiffAnchor(side: side, line: line)
    }

    // Every line a run covers, for drawing the run picked out.
    static func keys(_ anchor: DiffAnchor) -> Set<String> {
        Set((anchor.line...(anchor.lastLine ?? anchor.line)).map {
            key(DiffAnchor(side: anchor.side, line: $0))
        })
    }
}
