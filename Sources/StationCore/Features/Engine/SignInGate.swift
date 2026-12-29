import Foundation

// Checks sign-in attempts one at a time, and waits after each wrong one before it looks at
// the next. Someone guessing gets about one try a second, however many sockets they open
// at once. A right answer is checked at once when nothing is in front of it.
@MainActor
package final class SignInGate {
    // Attempts past this many are turned away unchecked. That says nothing about the
    // secret, and it keeps a flood of sockets from piling up here.
    package static let queueLimit = 16

    private let penalty: Duration
    private var waiting: [() -> Bool] = []
    private var cooling = false

    package init(penalty: Duration = .seconds(1)) {
        self.penalty = penalty
    }

    // `check` runs when its turn comes, so it reads the state as it is then, and returns
    // whether the attempt was right. Returns false when the queue is full and the attempt
    // was not taken.
    package func submit(_ check: @escaping () -> Bool) -> Bool {
        guard waiting.count < Self.queueLimit else { return false }
        waiting.append(check)
        runWaiting()
        return true
    }

    package func clear() {
        waiting.removeAll()
    }

    private func runWaiting() {
        while !cooling, !waiting.isEmpty {
            guard !waiting.removeFirst()() else { continue }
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
