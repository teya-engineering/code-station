import Foundation

// What Stats keeps about one session: when it worked, when it was prompted, what its
// calls were and what it cost. Never a word of what was written. A digest is small enough
// to keep after the session itself is gone, which is what lets a person keep the stats of
// the sessions they clean up when they ask for that.

// Who a session's time belongs to: the workspace it ran in, or else its project. Named at
// the time the digest was made, so a digest that outlives its project still has a name.
package struct StatsSubject: Codable, Hashable, Sendable {
    package var id: UUID
    package var name: String
    package var isWorkspace: Bool

    package init(id: UUID, name: String, isWorkspace: Bool) {
        self.id = id
        self.name = name
        self.isWorkspace = isWorkspace
    }
}

package struct StatsDigest: Codable, Equatable, Sendable {
    package struct Span: Codable, Equatable, Sendable {
        package var start: Date
        package var end: Date

        package init(start: Date, end: Date) {
            self.start = start
            self.end = end
        }

        package var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }

        package func clipped(to window: DateInterval) -> Span? {
            let start = max(start, window.start)
            let end = min(end, window.end)
            guard end > start else { return nil }
            return Span(start: start, end: end)
        }
    }

    package struct Prompt: Codable, Equatable, Sendable {
        package var date: Date
        package var dictated = false
        // Sent into a turn already running rather than starting one.
        package var steered = false
        // How long the person took to answer the turn before it, when the answer came
        // soon enough to have been a reply rather than a return to the work later.
        package var replySeconds: TimeInterval?

        package init(date: Date, dictated: Bool = false, steered: Bool = false, replySeconds: TimeInterval? = nil) {
            self.date = date
            self.dictated = dictated
            self.steered = steered
            self.replySeconds = replySeconds
        }
    }

    // One of the agent's turns: when it opened and how long it worked.
    package struct Turn: Codable, Equatable, Sendable {
        package var start: Date
        package var seconds: TimeInterval
    }

    // The calls and changes of one calendar day. Kept by day rather than one by one: a
    // long session makes thousands of calls, and no stat asks for them at a finer grain.
    package struct Day: Codable, Equatable, Sendable {
        package var day: Date
        package var tools: [String: Int] = [:]
        package var failedCalls = 0
        package var added = 0
        package var removed = 0

        package init(day: Date, tools: [String: Int] = [:], failedCalls: Int = 0, added: Int = 0, removed: Int = 0) {
            self.day = day
            self.tools = tools
            self.failedCalls = failedCalls
            self.added = added
            self.removed = removed
        }
    }

    // What the session record says about itself, as opposed to what its turns say.
    package struct Header: Codable, Equatable, Sendable {
        package var id: UUID
        package var title: String
        package var subject: StatsSubject
        package var agent: AgentKind
        package var mode: SessionMode
        package var createdAt: Date
        package var usage: SessionUsage?
        package var pullRequests = 0
        package var usesWorktree = false

        package init(id: UUID, title: String, subject: StatsSubject, agent: AgentKind, mode: SessionMode, createdAt: Date, usage: SessionUsage? = nil, pullRequests: Int = 0, usesWorktree: Bool = false) {
            self.id = id
            self.title = title
            self.subject = subject
            self.agent = agent
            self.mode = mode
            self.createdAt = createdAt
            self.usage = usage
            self.pullRequests = pullRequests
            self.usesWorktree = usesWorktree
        }
    }

    package var header: Header
    package var spans: [Span] = []
    package var turns: [Turn] = []
    package var prompts: [Prompt] = []
    package var days: [Day] = []

    package init(header: Header, spans: [Span] = [], turns: [Turn] = [], prompts: [Prompt] = [], days: [Day] = []) {
        self.header = header
        self.spans = spans
        self.turns = turns
        self.prompts = prompts
        self.days = days
    }

    package var id: UUID { header.id }
    package var subject: StatsSubject { header.subject }
    package var activeSeconds: TimeInterval { spans.reduce(0) { $0 + $1.seconds } }
    package var lastActive: Date {
        max(header.createdAt, spans.last?.end ?? .distantPast, prompts.last?.date ?? .distantPast)
    }

    // How much of the session's time fell inside the window, as a fraction. The cost and
    // tokens a session reports are totals with no date, so they are spread over the days
    // by the time the agent worked on each. A session that never worked is placed on the
    // day it was made.
    package func share(of window: DateInterval) -> Double {
        let total = activeSeconds
        guard total > 0 else { return window.contains(header.createdAt) ? 1 : 0 }
        let inside = spans.compactMap { $0.clipped(to: window) }.reduce(0) { $0 + $1.seconds }
        return inside / total
    }
}

// A turn as Stats reads it off disk: TurnTimes plus the two marks a prompt carries.
package struct StatsTurn: Decodable, Sendable {
    package var role: MessageRole
    package var date: Date
    package var dictated: Bool?
    package var steered: Bool?
    package var tools: [TurnTimes.Call]?

    package init(role: MessageRole, date: Date, dictated: Bool? = nil, steered: Bool? = nil, tools: [TurnTimes.Call]? = nil) {
        self.role = role
        self.date = date
        self.dictated = dictated
        self.steered = steered
        self.tools = tools
    }

    package var times: TurnTimes { TurnTimes(role: role, date: date, tools: tools) }

    package static func of(_ messages: [ChatMessage]) -> [StatsTurn] {
        zip(messages, SessionTime.turns(of: messages)).map { message, times in
            StatsTurn(role: message.role, date: message.date, dictated: message.dictated,
                      steered: message.steered, tools: times.tools)
        }
    }
}

package enum StatsDigestBuilder {
    // A prompt sent longer than this after the turn it follows is a return to the work,
    // not a reply to it, so it says nothing about how long the person took to answer.
    package static let replyCap: TimeInterval = 30 * 60

    package static func digest(_ header: StatsDigest.Header, turns: [StatsTurn], projectPath: String,
                       calendar: Calendar = .current) -> StatsDigest {
        var digest = StatsDigest(header: header)
        let times = turns.map(\.times)
        digest.spans = SessionTime.spans(of: times).map { StatsDigest.Span(start: $0.start, end: $0.end) }

        var lastTurnEnd: Date?
        for turn in turns {
            switch turn.role {
            case .assistant:
                let spans = SessionTime.spans(of: [turn.times])
                let seconds = spans.reduce(0) { $0 + $1.seconds }
                digest.turns.append(StatsDigest.Turn(start: turn.date, seconds: seconds))
                if let end = spans.map(\.end).max() {
                    lastTurnEnd = max(lastTurnEnd ?? end, end)
                }
            case .user:
                let steered = turn.steered == true
                var reply: TimeInterval?
                if !steered, let lastTurnEnd {
                    let gap = turn.date.timeIntervalSince(lastTurnEnd)
                    if gap >= 0, gap <= replyCap { reply = gap }
                }
                digest.prompts.append(StatsDigest.Prompt(date: turn.date,
                                                         dictated: turn.dictated == true,
                                                         steered: steered,
                                                         replySeconds: reply))
            case .system, .instructions:
                break
            }
        }

        var days: [Date: StatsDigest.Day] = [:]
        func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }
        for turn in times {
            for call in turn.tools ?? [] {
                guard let name = call.name, !name.isEmpty,
                      let date = call.finishedAt ?? call.startedAt else { continue }
                let key = day(date)
                days[key, default: StatsDigest.Day(day: key)].tools[name, default: 0] += 1
                if call.isError == true { days[key, default: StatsDigest.Day(day: key)].failedCalls += 1 }
            }
        }
        for change in SessionTime.changes(of: times, projectPath: projectPath) {
            let key = day(change.date)
            days[key, default: StatsDigest.Day(day: key)].added += change.added
            days[key, default: StatsDigest.Day(day: key)].removed += change.removed
        }
        digest.days = days.values.sorted { $0.day < $1.day }
        return digest
    }
}

// Something Stats saw happen that leaves no trace in a transcript. Only written while
// stats are on, and only ever a time, a length and a tool's name.
package struct StatsEvent: Codable, Equatable, Sendable {
    package enum Kind: String, Codable, Sendable {
        // The agent asked, and the person answered.
        case answered
        // A turn came to an end.
        case turnEnded
    }

    package enum Outcome: String, Codable, Sendable { case finished, stopped, failed }

    package var kind: Kind
    package var sessionID: UUID
    package var subjectID: UUID?
    // When the question was asked, or when the turn began.
    package var date: Date
    package var seconds: TimeInterval
    package var tool: String?
    package var isQuestion: Bool?
    package var allowed: Bool?
    package var outcome: Outcome?

    package init(kind: Kind, sessionID: UUID, subjectID: UUID? = nil, date: Date, seconds: TimeInterval, tool: String? = nil, isQuestion: Bool? = nil, allowed: Bool? = nil, outcome: Outcome? = nil) {
        self.kind = kind
        self.sessionID = sessionID
        self.subjectID = subjectID
        self.date = date
        self.seconds = seconds
        self.tool = tool
        self.isQuestion = isQuestion
        self.allowed = allowed
        self.outcome = outcome
    }

    package var end: Date { date.addingTimeInterval(seconds) }
}
