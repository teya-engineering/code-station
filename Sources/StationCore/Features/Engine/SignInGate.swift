import Foundation

// Checks sign-in attempts one at a time, and waits after each wrong one before it looks at
// the next. Someone guessing gets about one try a second, however many sockets they open
// at once. A right answer is checked at once when nothing is in front of it.
@MainActor
package final class SignInGate {
    package enum Outcome {
        case right
        case wrong
        // The attempt went away while it waited, so there was nothing to check and
        // nothing to wait for.
        case gone
    }

    // Attempts past this many are turned away unchecked. That says nothing about the
    // secret, and it keeps a flood of sockets from piling up here.
    package static let queueLimit = 16

    private let penalty: Duration
    private var waiting: [() -> Outcome] = []
    private var cooling = false

    package init(penalty: Duration = .seconds(1)) {
        self.penalty = penalty
    }

    // `check` runs when its turn comes, so it reads the state as it is then. Every check
    // that is taken runs, even after the thing it guards has stopped, so whoever waits on
    // it always hears back. Returns false when the queue is full and the attempt was not
    // taken.
    package func submit(_ check: @escaping () -> Outcome) -> Bool {
        guard waiting.count < Self.queueLimit else { return false }
        waiting.append(check)
        runWaiting()
        return true
    }

    private func runWaiting() {
        while !cooling, !waiting.isEmpty {
            guard waiting.removeFirst()() == .wrong else { continue }
            cooling = true
            Task { [weak self, penalty] in
                try? await Task.sleep(for: penalty)
                guard let self else { return }
                self.cooling = false
                self.runWaiting()
            }
        }
    }
}
