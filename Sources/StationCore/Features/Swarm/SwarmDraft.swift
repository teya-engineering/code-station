import Foundation

// The swarm a person is setting up in a session's band: the brief and the team.
package struct SwarmDraft: Equatable {
    // The team Auto stands for until the coordinator has picked one.
    package static let autoWorkers = 3
    // The longest the band holds a started draft to say its team is being briefed.
    package static let briefingHold: TimeInterval = 2

    package var task = ""
    // Screenshots and files that go to the coordinator with the brief.
    package var attachments: [Attachment] = []
    // Nil leaves the number of workers to the coordinator.
    package var workers: Int?
    package var agent: AgentKind
    package var verifies = true
    package var verifierAgent: AgentKind
    // Start was pressed while a turn was running, so the swarm starts when that turn ends.
    package var queued = false
    // Why the last try to start was refused.
    package var refusal: String?
    // When the swarm started. The band holds the draft a moment longer to say the team is
    // being briefed.
    package var briefedAt: Date?

    // The verifier starts on another agent where one is installed, which is what makes
    // its check an independent one.
    package init(lead: AgentKind, installed: [AgentKind]) {
        agent = lead
        verifierAgent = installed.first { $0 != lead && !$0.isBeta } ?? installed.first { $0 != lead } ?? lead
    }

    package var hints: Swarm.TeamHints {
        Swarm.TeamHints(workers: workers, workerAgent: agent, verifierAgent: verifies ? verifierAgent : nil)
    }

    // The number the stepper shows. While the coordinator decides, it is the team a step
    // would start from.
    package var shownWorkers: Int { workers ?? Self.autoWorkers }

    package enum Pattern: String, CaseIterable {
        case automatic = "Automatic"
        case parallel = "Parallel work"
        case review = "Independent review"
    }

    package var pattern: Pattern? {
        guard verifies else { return nil }
        switch workers {
        case nil: return .automatic
        case Self.autoWorkers: return .parallel
        case 1: return .review
        default: return nil
        }
    }

    package mutating func choose(_ pattern: Pattern, installed: [AgentKind]) {
        verifies = true
        switch pattern {
        case .automatic: workers = nil
        case .parallel: workers = Self.autoWorkers
        case .review:
            workers = 1
            if verifierRepeatsWorkers {
                verifierAgent = SwarmDraft(lead: agent, installed: installed).verifierAgent
            }
        }
        refusal = nil
    }

    // Whether the band still holds this draft to say its team is being briefed.
    package func isBriefing(now: Date = Date()) -> Bool {
        briefedAt.map { now.timeIntervalSince($0) < Self.briefingHold } ?? false
    }

    package var workersNote: String {
        switch workers {
        case nil: "the coordinator decides how many"
        case 1?: "one worktree"
        case let count?: "\(count) worktrees, one each"
        }
    }

    // A verifier on the workers' own agent is no independent check.
    package var verifierRepeatsWorkers: Bool { verifies && verifierAgent == agent }

    package var verifierNote: String {
        if !verifies { return "off" }
        return verifierRepeatsWorkers ? "same agent as the workers" : "checks before each merge"
    }

    // One step on the stepper. A step while the coordinator has the count takes it back:
    // up keeps the team shown, down takes one off it.
    package mutating func stepWorkers(_ by: Int) {
        let choices = Swarm.TeamHints.workerChoices
        let next = workers.map { $0 + by } ?? (by > 0 ? Self.autoWorkers : Self.autoWorkers + by)
        workers = min(max(next, choices.lowerBound), choices.upperBound)
    }

    // Auto hands the count to the coordinator, and turned off it leaves a middling team
    // to adjust from.
    package mutating func toggleAuto() {
        workers = workers == nil ? Self.autoWorkers : nil
    }
}
