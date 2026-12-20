import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SwarmRunSummaryTests {
    private func run(_ task: String, workers: [String]) -> Swarm {
        let lead = Swarm.Member(name: "coordinator", role: .coordinator, sessionID: UUID(), agent: .codex, token: task)
        var swarm = Swarm(id: lead.sessionID, task: task, coordinator: lead)
        for name in workers {
            swarm.add(.init(name: name, role: .worker, sessionID: UUID(), agent: .codex, token: task + name))
        }
        return swarm
    }

    private var request: PermissionRequest {
        PermissionRequest(id: "request", toolName: "Bash", title: "Run checks",
                          subject: "swift test", detail: "", input: Data(),
                          suggestions: nil, alwaysTitle: nil, questions: [])
    }

    @Test func eachRunSaysHowItIsDoing() throws {
        var busy = run("Busy", workers: ["api", "ui"])
        _ = try busy.post(from: "coordinator", text: "Go", to: ["api"]).get()
        let asking = run("Asking", workers: ["fix-1", "fix-2"])
        var held = run("Held", workers: ["docs"])
        held.mergesHeld = true
        var stopped = run("Stopped", workers: ["docs"])
        stopped.recordStop(of: ["docs"])
        var done = run("Done", workers: ["docs"])
        done.recordMerge(of: "docs", commits: 1, added: 3, removed: 1)
        done.remove("docs")
        let idle = run("Idle", workers: ["docs"])

        let active: Set<UUID> = Set(busy.team.map(\.sessionID) + asking.team.map(\.sessionID) + [held.team[0].sessionID])
        let askers: Set<UUID> = Set(asking.team.map(\.sessionID))
        let runs = [busy, asking, held, stopped, done, idle].map {
            SwarmRunSummary($0, state: { $0.state(busy: active.contains($0.sessionID)) },
                            question: { askers.contains($0) ? request : nil })
        }

        #expect(runs.map(\.status) == [
            .working(2), .asking(member: "fix-1", others: 1), .mergesHeld, .stopped, .finished, .waiting
        ])
        #expect(runs[0].line == "2 working, 1 post")
        #expect(runs[1].line == "@fix-1 and 1 other wait for you")
        #expect(runs[5].line == "Waiting, 0 posts")
    }

    // The stop on the rail, the line on the sidebar card and the marker in the chat all
    // read one standing, so they cannot disagree.
    @Test func eachRunHasOneStandingInAFewWords() throws {
        let busy = run("Busy", workers: ["api", "ui"])
        let asking = run("Asking", workers: ["fix-1", "fix-2"])
        var done = run("Done", workers: ["docs", "tests"])
        done.recordMerge(of: "docs", commits: 1, added: 3, removed: 1)
        done.remove("docs")
        done.remove("tests")
        let idle = run("Idle", workers: ["docs"])
        let active = Set(busy.team.map(\.sessionID))
        let askers = Set(asking.team.map(\.sessionID))
        func summary(_ swarm: Swarm) -> SwarmRunSummary {
            SwarmRunSummary(swarm, state: { $0.state(busy: active.contains($0.sessionID)) },
                            question: { askers.contains($0) ? request : nil })
        }

        #expect(summary(busy).standing() == SwarmStanding(words: "2 working", tone: .working))
        #expect(summary(asking).standing() == SwarmStanding(words: "2 need you", tone: .needsYou))
        #expect(summary(done).standing() == SwarmStanding(words: "Finished", tone: .finished))
        #expect(summary(done).standing(long: true) == SwarmStanding(words: "Finished, 1 merged", tone: .finished))
        #expect(summary(idle).standing() == SwarmStanding(words: "Standing by", tone: .quiet))
    }

    // A swarm a session owns is not over when its team stands down: its result waits to
    // be handed back, and the words follow it into the chat.
    @Test func aHostedRunSaysWhereItsResultIs() {
        var done = run("Done", workers: ["docs"])
        done.host = UUID()
        done.recordMerge(of: "docs", commits: 1, added: 3, removed: 1)
        done.remove("docs")
        func summary(_ swarm: Swarm, sending: Bool = false) -> SwarmRunSummary {
            SwarmRunSummary(swarm, state: { _ in .waiting }, question: { _ in nil }, sending: sending)
        }

        #expect(summary(done).standing() == SwarmStanding(words: "Ready to hand back", tone: .needsYou))
        #expect(summary(done).needsYou)
        #expect(summary(done, sending: true).standing() == SwarmStanding(words: "Handing back", tone: .working))
        #expect(!summary(done, sending: true).needsYou)

        done.handedBackAt = Date()
        #expect(summary(done).standing() == SwarmStanding(words: "Handed back", tone: .finished))
        #expect(summary(done).standing(long: true) == SwarmStanding(words: "Handed back, 1 merged", tone: .finished))
        #expect(!summary(done).needsYou)
    }

    @Test func aRunIsCalledByTheNameThePersonGaveIt() {
        var swarm = run("Move payment retries onto the outbox", workers: ["api"])
        #expect(SwarmRunSummary(swarm, state: { _ in .waiting }, question: { _ in nil }).title
                == "Move payment retries onto the outbox")
        swarm.name = "Outbox relay"
        #expect(SwarmRunSummary(swarm, state: { _ in .waiting }, question: { _ in nil }).title == "Outbox relay")
    }

    @Test func removedMembersNeverCountAsAsking() {
        var swarm = run("Gone", workers: ["api"])
        let gone = swarm.team[0].sessionID
        swarm.remove("api")
        let summary = SwarmRunSummary(swarm, state: { _ in .active }, question: { $0 == gone ? request : nil })
        #expect(!summary.needsYou)
    }
}
