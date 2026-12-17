import Foundation

// The swarm a person is setting up in a session's band: the brief and the team.
struct SwarmDraft: Equatable {
    // The team Auto stands for until the coordinator has picked one.
    static let autoWorkers = 3
    // The longest the band holds a started draft to say its team is being briefed.
    static let briefingHold: TimeInterval = 2

    var task = ""
    // Screenshots and files that go to the coordinator with the brief.
    var attachments: [Attachment] = []
    // Nil leaves the number of workers to the coordinator.
    var workers: Int?
    var agent: AgentKind
    var verifies = true
    var verifierAgent: AgentKind
    // Start was pressed while a turn was running, so the swarm starts when that turn ends.
    var queued = false
    // Why the last try to start was refused.
    var refusal: String?
    // When the swarm started. The band holds the draft a moment longer to say the team is
    // being briefed.
    var briefedAt: Date?

    // The verifier starts on another agent where one is installed, which is what makes
    // its check an independent one.
    init(lead: AgentKind, installed: [AgentKind]) {
        agent = lead
        verifierAgent = installed.first { $0 != lead && !$0.isBeta } ?? installed.first { $0 != lead } ?? lead
    }

    var hints: Swarm.TeamHints {
        Swarm.TeamHints(workers: workers, workerAgent: agent, verifierAgent: verifies ? verifierAgent : nil)
    }

    // The number the stepper shows. While the coordinator decides, it is the team a step
    // would start from.
    var shownWorkers: Int { workers ?? Self.autoWorkers }

    // Whether the band still holds this draft to say its team is being briefed.
    func isBriefing(now: Date = Date()) -> Bool {
        briefedAt.map { now.timeIntervalSince($0) < Self.briefingHold } ?? false
    }

    var workersNote: String {
        switch workers {
        case nil: "the coordinator decides how many"
        case 1?: "one worktree"
        case let count?: "\(count) worktrees, one each"
        }
    }

    // A verifier on the workers' own agent is no independent check.
    var verifierRepeatsWorkers: Bool { verifies && verifierAgent == agent }

    var verifierNote: String {
        if !verifies { return "off" }
        return verifierRepeatsWorkers ? "same agent as the workers" : "checks before each merge"
    }

    // One step on the stepper. A step while the coordinator has the count takes it back:
    // up keeps the team shown, down takes one off it.
    mutating func stepWorkers(_ by: Int) {
        let choices = Swarm.TeamHints.workerChoices
        let next = workers.map { $0 + by } ?? (by > 0 ? Self.autoWorkers : Self.autoWorkers + by)
        workers = min(max(next, choices.lowerBound), choices.upperBound)
    }

    // Auto hands the count to the coordinator, and turned off it leaves a middling team
    // to adjust from.
    mutating func toggleAuto() {
        workers = workers == nil ? Self.autoWorkers : nil
    }
}
