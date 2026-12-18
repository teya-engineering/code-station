import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct SwarmRunSwitcherTests {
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
        let switcher = SwarmRunSwitcher(current: busy.id, swarms: [busy, asking, held, stopped, done, idle],
                                        state: { $0.state(busy: active.contains($0.sessionID)) },
                                        question: { askers.contains($0) ? request : nil })

        #expect(switcher.runs.map(\.status) == [
            .working(2), .asking(member: "fix-1", others: 1), .mergesHeld, .stopped, .finished, .waiting
        ])
        #expect(switcher.runs[0].line == "2 working, 1 post")
        #expect(switcher.runs[1].line == "@fix-1 and 1 other wait for you")
        #expect(switcher.runs[5].line == "Waiting, 0 posts")
    }

    @Test func titleIsMarkedOnlyWhenAnotherRunWaitsOnThePerson() {
        let open = run("Open", workers: ["api"])
        let other = run("Other", workers: ["ui"])
        let asker = open.team[0].sessionID
        func switcher(asking: Set<UUID>) -> SwarmRunSwitcher {
            SwarmRunSwitcher(current: open.id, swarms: [open, other], state: { _ in .waiting },
                             question: { asking.contains($0) ? request : nil })
        }

        // The open run's own question has the decision strip, so it does not mark the title.
        #expect(switcher(asking: [asker]).markLabel == nil)
        #expect(switcher(asking: [other.team[0].sessionID]).markLabel == "Another swarm is waiting for you")
        #expect(switcher(asking: [other.team[0].sessionID]).othersAsking.map(\.id) == [other.id])
    }

    @Test func removedMembersNeverCountAsAsking() {
        var swarm = run("Gone", workers: ["api"])
        let gone = swarm.team[0].sessionID
        swarm.remove("api")
        let summary = SwarmRunSummary(swarm, state: { _ in .active }, question: { $0 == gone ? request : nil })
        #expect(!summary.needsYou)
    }
}
