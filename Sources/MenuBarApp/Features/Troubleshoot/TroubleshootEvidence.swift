import Foundation
import StationCore

// What a diagnosis has found so far, read off its transcript: the traces and log lines the
// agent drew, the Grafana results it fetched, and its charts. Nothing here is fetched; the
// transcript is the only source, so the board always agrees with the conversation.
enum TroubleshootEvidence {
    enum Kind {
        // A trace the agent wrote out in a reply.
        case trace(TranscriptTraceSpec)
        // A trace read whole from the agent's own Tempo call.
        case fetchedTrace(TraceToolCall, Trace)
        case logs(TranscriptLogsSpec)
        case query(GrafanaRendering)
        case chart(TranscriptChartSpec)

        var isTrace: Bool {
            switch self {
            case .trace, .fetchedTrace: true
            case .logs, .query, .chart: false
            }
        }

        var traceID: String? {
            switch self {
            case .trace(let spec): spec.trace.traceID
            case .fetchedTrace(_, let trace): trace.traceID
            case .logs, .query, .chart: nil
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let messageID: UUID
        // The call it came from, for evidence that is a call's result rather than a block
        // in a reply.
        let toolID: String?
        let date: Date
        let kind: Kind
        // Where the agent filed it. Empty for a call's result, which carries no fields
        // of the agent's own.
        var tag = TroubleshootEvidenceTag()
    }

    @MainActor
    static func items(in messages: [ChatMessage]) -> [Item] {
        let all = messages.filter { $0.role == .assistant }.flatMap { MessageEvidence.read($0).items }
        // The agent usually draws a trace it has just fetched. The fetched one is whole and
        // exactly what Tempo said, so a drawing of the same trace is left out beside it.
        let fetched = Set(all.compactMap { item -> String? in
            if case .fetchedTrace(_, let trace) = item.kind { trace.traceID } else { nil }
        })
        // The drawing is where the agent said which lead the trace speaks to, so that
        // goes to the fetched one in its place.
        var drawnTags: [String: TroubleshootEvidenceTag] = [:]
        for item in all {
            guard case .trace(let spec) = item.kind, fetched.contains(spec.trace.traceID),
                  item.tag != TroubleshootEvidenceTag() else { continue }
            drawnTags[spec.trace.traceID] = item.tag
        }
        return all.compactMap { item in
            switch item.kind {
            case .trace(let spec):
                return spec.trace.traceID.isEmpty || !fetched.contains(spec.trace.traceID) ? item : nil
            case .fetchedTrace(_, let trace):
                var filed = item
                if let tag = drawnTags[trace.traceID] { filed.tag = tag }
                return filed
            case .logs, .query, .chart:
                return item
            }
        }
    }

    // Each lead as it was written, oldest first, with when. The same lead shows up once
    // for every time the agent wrote it again.
    @MainActor
    static func leads(in messages: [ChatMessage]) -> [(spec: TroubleshootLeadSpec, date: Date)] {
        messages.filter { $0.role == .assistant }.flatMap { message in
            MessageEvidence.read(message).leads.map { (spec: $0, date: message.date) }
        }
    }

    // The last diagnosis written. An agent asked to look again writes a new one, and the
    // new one is the answer.
    @MainActor
    static func diagnosis(in messages: [ChatMessage]) -> (spec: TroubleshootDiagnosisSpec, date: Date)? {
        for message in messages.reversed() where message.role == .assistant {
            if let spec = MessageEvidence.read(message).diagnosis { return (spec, message.date) }
        }
        return nil
    }

    @MainActor
    static func count(in messages: [ChatMessage]) -> Int { items(in: messages).count }
}

// What one reply adds to the case, kept while the reply stays as it is. The board asks on
// every redraw, and a streaming reply redraws many times a second.
@MainActor
private enum MessageEvidence {
    struct Reading {
        var items: [TroubleshootEvidence.Item] = []
        var leads: [TroubleshootLeadSpec] = []
        var diagnosis: TroubleshootDiagnosisSpec?
    }

    private struct Entry {
        let signature: Signature
        let reading: Reading
    }

    private struct Signature: Equatable {
        let textLength: Int
        let toolCount: Int
        let resultLength: Int
    }

    private static var entries: [UUID: Entry] = [:]
    private static let limit = 2_000

    static func read(_ message: ChatMessage) -> Reading {
        let signature = Signature(
            textLength: message.text.utf8.count,
            toolCount: message.tools.count,
            resultLength: message.tools.reduce(0) { $0 + ($1.result?.utf8.count ?? 0) })
        if let entry = entries[message.id], entry.signature == signature { return entry.reading }
        let reading = parse(message)
        if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
        entries[message.id] = Entry(signature: signature, reading: reading)
        return reading
    }

    private static func parse(_ message: ChatMessage) -> Reading {
        var reading = Reading()
        var items: [TroubleshootEvidence.Item] = []
        for tool in message.tools {
            let kind: TroubleshootEvidence.Kind? = switch ToolRenderingCache.rendering(of: tool) {
            case .grafana(let rendering): .query(rendering)
            case .trace(.trace(let call, let trace)): .fetchedTrace(call, trace)
            case .trace(.truncated), .none: nil
            }
            if let kind {
                items.append(.init(id: "\(message.id)-tool-\(tool.id)", messageID: message.id,
                                   toolID: tool.id, date: tool.finishedAt ?? message.date,
                                   kind: kind))
            }
        }
        for segment in MessageSegment.split(message.text) where segment.isDrawn && !segment.isOpen {
            if segment.isLead {
                if let lead = TroubleshootLeadSpec.parse(segment.text) { reading.leads.append(lead) }
                continue
            }
            if segment.isDiagnosis {
                if let diagnosis = TroubleshootDiagnosisSpec.parse(segment.text) { reading.diagnosis = diagnosis }
                continue
            }
            let kind: TroubleshootEvidence.Kind?
            if segment.isTrace, case .success(let spec) = TranscriptTraceSpec.parse(segment.text) {
                kind = .trace(spec)
            } else if segment.isLogs, case .success(let spec) = TranscriptLogsSpec.parse(segment.text) {
                kind = .logs(spec)
            } else if segment.isChart, case .success(let spec) = TranscriptChartSpec.parse(segment.text) {
                kind = .chart(spec)
            } else {
                kind = nil
            }
            if let kind {
                items.append(.init(id: "\(message.id)-block-\(segment.id)", messageID: message.id,
                                   toolID: nil, date: message.date, kind: kind,
                                   tag: TroubleshootEvidenceTag.read(segment.text)))
            }
        }
        reading.items = items
        return reading
    }
}
