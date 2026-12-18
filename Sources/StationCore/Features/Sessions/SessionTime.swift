import Foundation

// One stretch of time a session can be proved to have been worked on: a single turn,
// from the moment the reply was opened to the last thing inside it that reported in.
// Time is read this way rather than from a session's first message to its last, so a
// session left open overnight does not count as twelve hours of work.
package struct TimeSpan: Equatable, Sendable {
    package var start: Date
    package var end: Date

    package var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }

    package func clipped(to window: DateInterval) -> TimeSpan? {
        let start = Swift.max(start, window.start)
        let end = Swift.min(end, window.end)
        guard end > start else { return nil }
        return TimeSpan(start: start, end: end)
    }
}

// Only what a stored turn says about when it worked and what it wrote. A transcript
// holds every message, call, result and patch a session ever produced, and rebuilding
// all of that to answer those two questions would cost more than the answers are worth.
//
// Every field is optional, since a conversation written before the app kept it is still
// read back.
package struct TurnTimes: Decodable, Sendable {
    package struct Call: Decodable, Sendable {
        package var name: String?
        package var input: String?
        package var isError: Bool?
        // What the call left behind on disk when its input did not describe the change.
        package var written: WrittenChange?
        package var startedAt: Date?
        package var finishedAt: Date?

        package init(name: String? = nil, input: String? = nil, isError: Bool? = nil, written: WrittenChange? = nil, startedAt: Date? = nil, finishedAt: Date? = nil) {
            self.name = name
            self.input = input
            self.isError = isError
            self.written = written
            self.startedAt = startedAt
            self.finishedAt = finishedAt
        }
    }

    package var role: MessageRole
    package var date: Date
    package var tools: [Call]?
}

// One change a session made, at the moment the call that made it reported in. Dated so
// a day can be asked what was written in it, rather than what every session that ran in
// it has written since it began.
package struct DatedChange: Equatable, Sendable {
    package var date: Date
    package var added: Int
    package var removed: Int

    package init(date: Date, added: Int, removed: Int) {
        self.date = date
        self.added = added
        self.removed = removed
    }
}

package enum SessionTime {
    // A turn that only wrote text leaves no call to time it by, and crediting it with
    // nothing would drop it out of the day altogether.
    package static let quietTurn: TimeInterval = 30

    // A turn can stall with nothing running, such as an agent left waiting or a Mac
    // gone to sleep mid-turn, and pick up hours later. A silence this long between calls
    // is not work, while a long call still counts in full, since it covers its own time.
    package static let idleGap: TimeInterval = 15 * 60

    // The turns of one conversation as spans, oldest first. Only the agent's turns
    // count: a prompt is a moment rather than a stretch of work.
    package static func spans(of turns: [TurnTimes]) -> [TimeSpan] {
        var spans: [TimeSpan] = []
        for turn in turns where turn.role == .assistant {
            var pieces = [TimeSpan(start: turn.date, end: turn.date)]
            for call in turn.tools ?? [] {
                // A call still running has only a start, and that is still evidence the
                // turn was working at least up to then.
                guard let began = call.startedAt ?? call.finishedAt else { continue }
                pieces.append(TimeSpan(start: began, end: max(began, call.finishedAt ?? began)))
            }
            var stretches: [TimeSpan] = []
            for piece in pieces.sorted(by: { $0.start < $1.start }) {
                if let last = stretches.last, piece.start <= last.end.addingTimeInterval(idleGap) {
                    stretches[stretches.count - 1].end = max(last.end, piece.end)
                } else {
                    stretches.append(piece)
                }
            }
            for var stretch in stretches {
                if stretch.end <= stretch.start {
                    stretch.end = stretch.start.addingTimeInterval(quietTurn)
                }
                spans.append(stretch)
            }
        }
        return merged(spans)
    }

    // Every change the turns made, dated by the call that made it. A call is dated by
    // the moment it reported in: one still running has no time to file a change under,
    // and its input describes a change that has not landed yet.
    //
    // The counts are read the way the rest of the app reads them, so a number on Home
    // and the number on the call's own row cannot disagree. The reading is not put
    // through ToolPresentationCache, whose budget is there to hold the calls being
    // drawn, not every call of every session a scan happens to pass over.
    package static func changes(of turns: [TurnTimes], projectPath: String) -> [DatedChange] {
        var changes: [DatedChange] = []
        for turn in turns {
            for call in turn.tools ?? [] where call.isError != true {
                guard let finishedAt = call.finishedAt else { continue }
                let tool = ToolUse(id: "", name: call.name ?? "", input: call.input ?? "",
                                   result: "", written: call.written)
                let reading = ToolPresentation(tool: tool, projectPath: projectPath)
                let added = reading.added ?? 0
                let removed = reading.removed ?? 0
                guard added > 0 || removed > 0 else { continue }
                changes.append(DatedChange(date: finishedAt, added: added, removed: removed))
            }
        }
        return changes
    }

    // A conversation held in memory, read as the slim shape a stored one is read as. It
    // makes no difference to anything downstream which of the two a reading came from.
    package static func turns(of messages: [ChatMessage]) -> [TurnTimes] {
        messages.map { message in
            TurnTimes(role: message.role, date: message.date,
                      tools: message.tools.map {
                          TurnTimes.Call(name: $0.name, input: $0.input, isError: $0.isError,
                                         written: $0.written, startedAt: $0.startedAt,
                                         finishedAt: $0.finishedAt)
                      })
        }
    }

    // The union of the spans. Two turns that overlap are one stretch of work, and the
    // gaps between the rest are half of what the ribbon has to say.
    package static func merged(_ spans: [TimeSpan]) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            if let last = result.last, span.start <= last.end {
                result[result.count - 1].end = max(last.end, span.end)
            } else {
                result.append(span)
            }
        }
        return result
    }
}
