import Foundation
import Testing
@testable import StationCore

@MainActor
struct SignInGateTests {
    @Test func rightAttemptsAreCheckedAtOnce() {
        let gate = SignInGate(penalty: .seconds(60))
        var checked = 0

        for _ in 0..<3 {
            #expect(gate.submit { checked += 1; return .right })
        }

        #expect(checked == 3)
    }

    @Test func aWrongAttemptHoldsUpTheNextOneForThePenalty() async throws {
        let gate = SignInGate(penalty: .milliseconds(300))
        var checkedAt: [ContinuousClock.Instant] = []
        let clock = ContinuousClock()

        _ = gate.submit { checkedAt.append(clock.now); return .wrong }
        _ = gate.submit { checkedAt.append(clock.now); return .wrong }
        _ = gate.submit { checkedAt.append(clock.now); return .right }
        #expect(checkedAt.count == 1, "the second waits for the first one's penalty")

        try #require(await waitUntil { checkedAt.count == 3 })
        #expect(checkedAt[1] - checkedAt[0] >= .milliseconds(300))
        #expect(checkedAt[2] - checkedAt[1] >= .milliseconds(300))
    }

    @Test func anAttemptThatWentAwayCostsNoWait() {
        let gate = SignInGate(penalty: .seconds(60))
        var checked = 0

        _ = gate.submit { .gone }
        _ = gate.submit { checked += 1; return .right }

        #expect(checked == 1)
    }

    @Test func aFullQueueTurnsAttemptsAwayUnchecked() async {
        let gate = SignInGate(penalty: .seconds(60))
        var checked = 0

        _ = gate.submit { checked += 1; return .wrong }
        for _ in 0..<SignInGate.queueLimit {
            #expect(gate.submit { checked += 1; return .right })
        }

        #expect(!gate.submit { checked += 1; return .right })
        #expect(checked == 1)
    }
}
