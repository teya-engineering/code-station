import Foundation

package enum SecondOpinionLineup {
    // What a tile says about its reviewer. Every mark sits beside words that say the same.
    package enum Mark: Equatable {
        case working, done, failed, findings
    }

    // Who would read it: every installed agent but the one that wrote the work.
    package static func reviewers(installed: [AgentKind], author: AgentKind) -> [AgentKind] {
        installed.filter { $0 != author }
    }

    // The agents worth installing to have someone to ask, for when nobody is.
    package static func installHint(author: AgentKind) -> String {
        let names = AgentKind.allCases.filter { $0 != author }.map(\.title)
        let listed = names.count > 2
            ? names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
            : names.joined(separator: " or ")
        return "Install \(listed) to ask for a second opinion"
    }

    // The tiles for where things stand. Once asked, the lineup is whoever was asked.
    package static func agents(lineup: [AgentKind], runs: [SecondOpinionRun], status: SecondOpinionStatus) -> [AgentKind] {
        if case .ready(let agents, _) = status, !agents.isEmpty { return agents }
        guard status != .ask else { return lineup }
        let asked = runs.map(\.agent).uniqued()
        return asked.isEmpty ? lineup : asked
    }

    package static func marks(runs: [SecondOpinionRun], status: SecondOpinionStatus) -> [AgentKind: Mark] {
        switch status {
        case .ask, .settled:
            return [:]
        case .ready(let agents, _):
            return Dictionary(uniqueKeysWithValues: agents.map { ($0, .findings) })
        case .reviewing, .failed:
            // An agent on two seats wears whichever mark says the most: still working
            // outranks stopped, which outranks done.
            var marks: [AgentKind: Mark] = [:]
            for run in runs {
                let mark: Mark = switch run.state {
                case .running: .working
                case .failed: .failed
                case .finished: .done
                }
                switch (marks[run.agent], mark) {
                case (.working?, _), (.failed?, .done): continue
                default: marks[run.agent] = mark
                }
            }
            return marks
        }
    }

    // The chip's words while the run is going.
    package static func readingWords(runs: [SecondOpinionRun]) -> String {
        let running = runs.filter(\.isRunning)
        if running.count == 1, running.count < runs.count {
            return "\(running[0].agent.title) is still reading"
        }
        if running.count == 1 { return running[0].activity }
        return "\(names(running.map(\.agent).uniqued())) are reading"
    }

    // How far the run has got, by reviewers done out of reviewers asked.
    package static func progress(runs: [SecondOpinionRun]) -> Double? {
        guard runs.count > 1 else { return nil }
        return Double(runs.count { !$0.isRunning }) / Double(runs.count)
    }

    package static func settledWords(kept: Int, dismissed: Int) -> String {
        kept + dismissed == 0 ? "Nothing to raise" : "\(kept) kept, \(dismissed) dismissed"
    }

    package static func names(_ agents: [AgentKind]) -> String {
        let titles = agents.map(\.title)
        guard titles.count > 1 else { return titles.first ?? "" }
        return titles.dropLast().joined(separator: ", ") + " and " + titles.last!
    }
}
