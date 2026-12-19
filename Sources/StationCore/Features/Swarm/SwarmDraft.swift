import Foundation

// The swarm a person is setting up in the New swarm dialog: the brief and the team.
package struct SwarmDraft: Equatable {
    // The team Auto stands for until the coordinator has picked one.
    package static let autoWorkers = 3
    // How long the task of a swarm that has just started still counts as arriving.
    package static let briefingHold: TimeInterval = 2

    package var task = ""
    // The name the swarm takes, given by the app as the swarm starts.
    package var name = ""
    // The session that will own the swarm, set once a coordinator of its own is made.
    package var host: UUID?
    // Screenshots and files that go to the coordinator with the brief.
    package var attachments: [Attachment] = []
    // Nil leaves the number of workers to the coordinator.
    package var workers: Int?
    package var agent: AgentKind
    package var verifies = true
    package var verifierAgent: AgentKind
    // Why the last try to start was refused.
    package var refusal: String?
    // The session's agent is writing the brief from the chat. The brief as it stood when
    // that began is kept, so a reply never writes over words the person typed meanwhile.
    package var drafting = false
    package var taskAtDraft = ""
    // A brief the agent wrote while the person was typing their own, waiting for them to
    // take it or leave it.
    package var offeredBrief: String?
    // How many briefs have landed in the field, so the field can play each arrival.
    package var draftsLanded = 0

    // The verifier starts on another agent where one is installed, which is what makes
    // its check an independent one.
    package init(lead: AgentKind, installed: [AgentKind]) {
        agent = lead
        verifierAgent = installed.first { $0 != lead && !$0.isBeta } ?? installed.first { $0 != lead } ?? lead
    }

    // Puts the agent's brief in the field, unless the person changed the field while it
    // was being written. Then it waits to be taken instead.
    package mutating func land(_ brief: String) {
        drafting = false
        if task == taskAtDraft {
            task = brief
            offeredBrief = nil
            draftsLanded += 1
        } else {
            offeredBrief = brief
        }
    }

    package mutating func takeOfferedBrief() {
        guard let offeredBrief else { return }
        task = offeredBrief
        self.offeredBrief = nil
        refusal = nil
        draftsLanded += 1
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

    // A verifier on the workers' own agent is no independent check.
    package var verifierRepeatsWorkers: Bool { verifies && verifierAgent == agent }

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
