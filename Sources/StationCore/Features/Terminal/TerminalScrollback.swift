import Foundation

// Each shell keeps its own history in memory, so the upper limit applies to every tab.
package enum TerminalScrollback {
    package static let range = 500...100_000
    package static let step = 500
    package static let fallback = 10_000

    package static func resolved(_ lines: Int) -> Int {
        min(max(lines, range.lowerBound), range.upperBound)
    }
}
