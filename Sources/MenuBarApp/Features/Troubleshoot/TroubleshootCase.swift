import Foundation
import StationCore

// A diagnosis as the board draws it: the leads, the evidence under each, the timeline they
// share and the answer. All of it is read off the transcript, which stays the only record,
// so the board cannot say something the conversation does not.
struct TroubleshootCase {
    struct Lead: Identifiable, Equatable {
        let id: String
        var title: String
        var state: TroubleshootLeadSpec.State
        var why: String?
        // When the agent last wrote it, which is when it took the state it has.
        var changedAt: Date
    }

    struct Evidence: Identifiable {
        let item: TroubleshootEvidence.Item
        // Its place in the order the evidence was found, from one. The board and the
        // diagnosis both call it by this number.
        let number: Int
        // The lead it is filed under, when that lead exists.
        let leadID: String?

        var id: String { item.id }
    }

    let leads: [Lead]
    let evidence: [Evidence]
    let diagnosis: TroubleshootDiagnosisSpec?
    let diagnosedAt: Date?

    var isEmpty: Bool { leads.isEmpty && evidence.isEmpty && diagnosis == nil }

    // Leads still open or holding up come first, in the order they were written, so the
    // list does not reshuffle each time one changes. The ones ruled out fold under them.
    var standing: [Lead] { leads.filter { $0.state != .ruledOut } }
    var ruledOut: [Lead] { leads.filter { $0.state == .ruledOut } }

    // Evidence the agent filed under no lead, or under one it never wrote down. It still
    // counts, so the board keeps a place for it.
    var unfiled: [Evidence] { evidence.filter { $0.leadID == nil } }

    func evidence(under leadID: String?) -> [Evidence] {
        evidence.filter { $0.leadID == leadID }
    }

    func lead(_ id: String?) -> Lead? { leads.first { $0.id == id } }

    // The piece a diagnosis points at. Agents name evidence by the short name they gave
    // it, and some fall back on its number on the board.
    func evidence(named reference: String?) -> Evidence? {
        guard let reference = reference?.trimmed.nilIfBlank else { return nil }
        if let named = evidence.first(where: { $0.item.tag.ref?.caseInsensitiveCompare(reference) == .orderedSame }) {
            return named
        }
        guard let number = Int(reference.trimmingCharacters(in: CharacterSet(charactersIn: "#eE"))) else {
            return nil
        }
        return evidence.first { $0.number == number }
    }

    // What the diagnosis rests on: the pieces it names, or everything filed under the
    // leads that held up when it names none.
    var restsOn: [Evidence] {
        let named = (diagnosis?.references ?? []).compactMap { evidence(named: $0) }
        if !named.isEmpty { return named }
        let supported = Set(leads.filter { $0.state == .supported }.map(\.id))
        return evidence.filter { $0.leadID.map(supported.contains) ?? false }
    }

    // What was ruled out, as the diagnosis tells it. A lead the agent ruled out on the
    // way is added when the diagnosis leaves it out, so nothing checked goes unsaid.
    var ruledOutRows: [TroubleshootDiagnosisSpec.RuledOut] {
        var rows = diagnosis?.ruledOut ?? []
        for lead in ruledOut where !rows.contains(where: { $0.title.caseInsensitiveCompare(lead.title) == .orderedSame }) {
            rows.append(.init(title: lead.title, why: lead.why, evidence: nil))
        }
        return rows
    }

    // What the agent is fetching right now, for the place its result will take on the
    // board. Agents name an MCP call "mcp__<server>__<tool>", and a call with no result
    // yet is still out.
    struct Fetching: Equatable {
        let title: String
        let server: String
    }

    static func fetching(in messages: [ChatMessage]) -> Fetching? {
        guard let last = messages.last, last.role == .assistant,
              let call = last.tools.last(where: { $0.result == nil }) else { return nil }
        let parts = call.name.components(separatedBy: "__")
        guard parts.count == 3, parts[0] == "mcp" else { return nil }
        let words = parts[2].replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return Fetching(title: words.prefix(1).uppercased() + words.dropFirst(), server: parts[1])
    }

    @MainActor
    static func read(_ messages: [ChatMessage]) -> TroubleshootCase {
        var leads: [Lead] = []
        for written in TroubleshootEvidence.leads(in: messages) {
            let spec = written.spec
            if let index = leads.firstIndex(where: { $0.id == spec.id }) {
                if let title = spec.title { leads[index].title = title }
                leads[index].state = spec.state
                leads[index].why = spec.why ?? leads[index].why
                leads[index].changedAt = written.date
            } else {
                // A lead first written without a title is still a lead. Its id is the
                // only name it has, so that is what the board shows.
                leads.append(Lead(id: spec.id, title: spec.title ?? spec.id, state: spec.state,
                                  why: spec.why, changedAt: written.date))
            }
        }
        let known = Set(leads.map(\.id))
        let evidence = TroubleshootEvidence.items(in: messages).enumerated().map { index, item in
            Evidence(item: item, number: index + 1,
                     leadID: item.tag.lead.flatMap { known.contains($0) ? $0 : nil })
        }
        let diagnosis = TroubleshootEvidence.diagnosis(in: messages)
        return TroubleshootCase(leads: leads, evidence: evidence,
                                diagnosis: diagnosis?.spec, diagnosedAt: diagnosis?.date)
    }
}

// MARK: - One piece of evidence, in words

extension TroubleshootCase.Evidence {
    var kindWord: String {
        switch item.kind {
        case .trace, .fetchedTrace: "Trace"
        case .logs: "Logs"
        case .chart: "Chart"
        case .query(let rendering): rendering.call.kind == .lokiLogs ? "Log search" : "Query"
        }
    }

    var icon: String {
        switch item.kind {
        case .trace, .fetchedTrace: "point.3.connected.trianglepath.dotted"
        case .logs: "text.alignleft"
        case .chart: "chart.xyaxis.line"
        case .query(let rendering): rendering.call.kind == .lokiLogs ? "text.magnifyingglass" : "function"
        }
    }

    var title: String {
        switch item.kind {
        case .trace(let spec):
            spec.title ?? "Trace " + TroubleshootRecognised.shortened(spec.trace.traceID)
        case .fetchedTrace(_, let trace):
            "Trace " + TroubleshootRecognised.shortened(trace.traceID)
        case .logs(let spec):
            spec.title ?? spec.query ?? "Log lines"
        case .chart(let spec):
            spec.title ?? spec.series.first?.label ?? "Chart"
        case .query(let rendering):
            rendering.call.query.trimmed.nilIfBlank ?? kindWord
        }
    }

    // The agent's own line on what the piece shows, or what can be counted off it when
    // the agent gave none.
    var reading: String {
        if let said = item.tag.reading { return said }
        switch item.kind {
        case .trace(let spec): return Self.traceReading(spec.trace)
        case .fetchedTrace(_, let trace): return Self.traceReading(trace)
        case .logs(let spec): return counted(spec.entries.count, "line")
        case .chart(let spec):
            return spec.caption ?? (spec.kind == .stat ? "One reading" : counted(spec.series.count, "series", plural: "series"))
        case .query(let rendering):
            switch rendering.result {
            case .logs(let entries, _): return counted(entries.count, "line")
            case .samples(let samples, _): return counted(samples.count, "reading")
            case .series(let series, _): return counted(series.count, "series", plural: "series")
            case .empty: return "Nothing came back"
            }
        }
    }

    var server: String? {
        switch item.kind {
        case .trace(let spec): spec.server
        case .fetchedTrace(let call, _): call.server
        case .logs(let spec): spec.server
        case .chart(let spec): spec.server
        case .query(let rendering): rendering.call.server
        }
    }

    // A run of readings for the stub's thumbnail, when the piece has one to show.
    var sparkline: [Double] {
        switch item.kind {
        case .chart(let spec) where spec.kind != .stat:
            spec.series.first?.values ?? []
        case .query(let rendering):
            if case .series(let series, _) = rendering.result {
                series.first?.points.compactMap(\.value) ?? []
            } else { [] }
        case .trace, .fetchedTrace, .logs, .chart:
            []
        }
    }

    // The stretch of time the piece covers, for its mark on the timeline. A piece with
    // no clock time of its own has none.
    var moment: ClosedRange<Date>? {
        func range(_ dates: [Date]) -> ClosedRange<Date>? {
            guard let first = dates.min(), let last = dates.max() else { return nil }
            return first...last
        }
        func range(seconds: [Double]) -> ClosedRange<Date>? {
            range(seconds.filter { $0 > 0 }.map(Date.init(timeIntervalSince1970:)))
        }
        switch item.kind {
        case .trace(let spec): return Self.traceMoment(spec.trace)
        case .fetchedTrace(_, let trace): return Self.traceMoment(trace)
        case .logs(let spec): return range(spec.entries.compactMap(\.date))
        case .chart(let spec):
            guard spec.isTime else { return nil }
            return range(seconds: spec.series.flatMap { $0.points.compactMap(\.x.number) })
        case .query(let rendering):
            switch rendering.result {
            case .logs(let entries, _): return range(entries.compactMap(\.date))
            case .samples(let samples, _): return range(samples.compactMap(\.date))
            case .series(let series, _): return range(seconds: series.flatMap { $0.points.map(\.seconds) })
            case .empty: return nil
            }
        }
    }

    private static func traceReading(_ trace: Trace) -> String {
        let spans = counted(trace.spans.count, "span")
        return trace.errorCount > 0 ? "\(spans), \(trace.errorCount) failed" : spans
    }

    // A trace written without a clock time counts its spans from zero, which is not a
    // moment on anyone's timeline.
    private static func traceMoment(_ trace: Trace) -> ClosedRange<Date>? {
        guard let first = trace.spans.map(\.startNanos).min(),
              let last = trace.spans.map(\.endNanos).max(),
              first > 1_000_000_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: Double(first) / 1e9)...Date(timeIntervalSince1970: Double(last) / 1e9)
    }
}

// MARK: - The timeline

// What happened and when, put together from evidence the agent already drew: the moments
// its charts name become flags, the first series of each time chart becomes a lane, and
// every piece of evidence with a clock time gets a mark.
struct TroubleshootTimeline: Equatable {
    typealias Flag = IncidentTimeline.Flag
    typealias Lane = IncidentTimeline.Lane
    typealias Point = IncidentTimeline.Point

    struct Mark: Equatable, Identifiable {
        let id: String
        let number: Int
        let from: Date
        let to: Date
        let leadID: String?
    }

    static let laneLimit = 3
    static let flagLimit = 6

    var flags: [Flag] = []
    var lanes: [Lane] = []
    var marks: [Mark] = []

    var isEmpty: Bool { flags.isEmpty && lanes.isEmpty && marks.isEmpty }

    // From the first thing known to the last. A single moment is given a minute each
    // side, so there is a line to place it on.
    var range: ClosedRange<Date>? {
        let dates = flags.map(\.at) + lanes.flatMap { $0.points.map(\.at) } + marks.flatMap { [$0.from, $0.to] }
        guard let first = dates.min(), let last = dates.max() else { return nil }
        return first == last ? first.addingTimeInterval(-60)...last.addingTimeInterval(60) : first...last
    }

    init(_ evidence: [TroubleshootCase.Evidence]) {
        for piece in evidence {
            if let moment = piece.moment {
                marks.append(Mark(id: piece.id, number: piece.number, from: moment.lowerBound,
                                  to: moment.upperBound, leadID: piece.leadID))
            }
            guard case .chart(let spec) = piece.item.kind, spec.isTime else { continue }
            for rule in spec.rules where rule.axis == .x && rule.value > 0 {
                guard let label = rule.label, flags.count < Self.flagLimit else { continue }
                let flag = Flag(at: Date(timeIntervalSince1970: rule.value), label: label, tone: rule.tone)
                if !flags.contains(where: { $0.id == flag.id }) { flags.append(flag) }
            }
            guard spec.kind == .line || spec.kind == .area, lanes.count < Self.laneLimit,
                  let series = spec.series.first(where: { $0.continues == nil }) else { continue }
            let label = spec.series.count == 1 ? spec.title ?? series.label : series.label
            let points = series.points.compactMap { point in
                point.x.number.map { Point(at: Date(timeIntervalSince1970: $0), value: point.y) }
            }
            if points.count > 1, !lanes.contains(where: { $0.label == label }) {
                lanes.append(Lane(label: label, unit: series.unit ?? spec.unit, points: points))
            }
        }
        flags.sort { $0.at < $1.at }
    }
}

// How the board writes a time of day. Evidence carries moments, and the board places and
// names them the way the charts beside it do: in the reader's own time zone.
enum TroubleshootClock {
    static func time(_ date: Date, in zone: TimeZone = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        style.timeZone = zone
        style.locale = Locale(identifier: "en_GB")
        return date.formatted(style)
    }

    // "6m 41s", "48s", "1h 12m": how long the diagnosis took.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded()))
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return "\(whole / 60)m \(whole % 60)s" }
        return "\(whole / 3600)h \(whole % 3600 / 60)m"
    }
}
