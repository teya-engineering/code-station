import Foundation
import StationCore

// What the agent writes in its replies so the case board can be drawn: each suspicion as
// a lead, which lead a piece of evidence speaks to, and the diagnosis at the end. All of
// it is optional. A reply without any of it is still a reply, and the board then shows
// the evidence with no lead over it.

// One thing that could explain the problem. The agent writes the block again with the
// same id when the lead changes, so the last one written is how the lead stands.
struct TroubleshootLeadSpec: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case checking
        case supported
        case ruledOut

        var word: String {
            switch self {
            case .checking: "Checking"
            case .supported: "Supported"
            case .ruledOut: "Ruled out"
            }
        }

        // Agents spell a state in more than one way. A word that is not known reads as
        // still being checked, which is the state that claims the least.
        init(_ text: String?) {
            let letters = (text ?? "").lowercased().filter(\.isLetter)
            switch letters {
            case "supported", "confirmed", "holds", "yes": self = .supported
            case "ruledout", "out", "rejected", "no": self = .ruledOut
            default: self = .checking
            }
        }
    }

    let id: String
    let title: String?
    let state: State
    let why: String?

    static let fenceLanguage = "lead"

    static func parse(_ json: String) -> Self? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)),
              let id = wire.id?.text?.trimmed.nilIfBlank else { return nil }
        return TroubleshootLeadSpec(id: id, title: wire.title?.trimmed.nilIfBlank,
                                    state: State(wire.state), why: wire.why?.trimmed.nilIfBlank)
    }

    private struct Wire: Decodable {
        let id: LooseText?
        let title: String?
        let state: String?
        let why: String?
    }
}

// Where a chart, trace or logs block belongs on the board. The three fields ride on the
// block's own JSON and are read apart from it, so a block draws the same with or without
// them.
struct TroubleshootEvidenceTag: Equatable, Sendable {
    // A short name the agent made up, which the diagnosis uses to point at the block.
    var ref: String?
    var lead: String?
    // What the block shows, in one line.
    var reading: String?

    static func read(_ json: String) -> Self {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)) else { return Self() }
        return Self(ref: wire.ref?.text?.trimmed.nilIfBlank,
                    lead: wire.lead?.text?.trimmed.nilIfBlank,
                    reading: wire.reading?.trimmed.nilIfBlank)
    }

    private struct Wire: Decodable {
        let ref: LooseText?
        let lead: LooseText?
        let reading: String?
    }
}

// The agent's answer: the cause, the few figures that lead from it to the harm, what was
// ruled out and what to do next. Only the cause has to be there.
struct TroubleshootDiagnosisSpec: Equatable, Sendable {
    struct Figure: Equatable, Sendable {
        let value: String
        let label: String
        let evidence: String?
        // The figure that is the harm itself, which is the only one drawn in red.
        let isBad: Bool
    }

    struct RuledOut: Equatable, Sendable {
        let title: String
        let why: String?
        let evidence: String?
    }

    struct Step: Equatable, Sendable {
        let title: String
        let detail: String?
        let command: String?
        // The step that is a change to this project's code, which is the one the agent
        // can draft once the person lets it edit.
        var isFix = false
    }

    enum Confidence: Int, Equatable, Sendable {
        case low = 1, medium, high

        var word: String {
            switch self {
            case .low: "Low"
            case .medium: "Medium"
            case .high: "High"
            }
        }

        init?(_ text: String?) {
            switch (text ?? "").lowercased().filter(\.isLetter) {
            case "low": self = .low
            case "medium", "moderate": self = .medium
            case "high": self = .high
            default: return nil
            }
        }
    }

    let cause: String
    let detail: String?
    let chain: [Figure]
    // Evidence the diagnosis rests on beyond what its figures name.
    let evidence: [String]
    let ruledOut: [RuledOut]
    let nextSteps: [Step]
    let confidence: Confidence?
    let confidenceWhy: String?

    static let fenceLanguage = "diagnosis"
    // Three figures read as one chain. More than that is a table, which the report is not.
    static let chainLimit = 3
    static let stepLimit = 8

    // Every piece of evidence the diagnosis points at, figures first, each once.
    var references: [String] {
        var seen = Set<String>()
        return (chain.compactMap(\.evidence) + evidence).filter { seen.insert($0).inserted }
    }

    static func parse(_ json: String) -> Self? {
        guard let wire = try? JSONDecoder().decode(Wire.self, from: Data(json.utf8)),
              let cause = wire.cause?.trimmed.nilIfBlank else { return nil }
        let chain = (wire.chain ?? []).compactMap { figure -> Figure? in
            guard let value = figure.value?.text?.trimmed.nilIfBlank else { return nil }
            return Figure(value: value, label: figure.label?.trimmed ?? "",
                          evidence: figure.evidence?.text?.trimmed.nilIfBlank,
                          isBad: figure.bad ?? false)
        }
        let ruledOut = (wire.ruled_out ?? []).compactMap { row -> RuledOut? in
            guard let title = row.title?.trimmed.nilIfBlank else { return nil }
            return RuledOut(title: title, why: row.why?.trimmed.nilIfBlank,
                            evidence: row.evidence?.text?.trimmed.nilIfBlank)
        }
        let steps = (wire.next_steps ?? []).compactMap { step -> Step? in
            guard let title = step.title?.trimmed.nilIfBlank else { return nil }
            return Step(title: title, detail: step.detail?.trimmed.nilIfBlank,
                        command: step.command?.trimmed.nilIfBlank, isFix: step.fix ?? false)
        }
        return TroubleshootDiagnosisSpec(
            cause: cause, detail: wire.detail?.trimmed.nilIfBlank,
            chain: Array(chain.prefix(chainLimit)),
            evidence: (wire.evidence ?? []).compactMap { $0.text?.trimmed.nilIfBlank },
            ruledOut: ruledOut, nextSteps: Array(steps.prefix(stepLimit)),
            confidence: Confidence(wire.confidence),
            confidenceWhy: wire.confidence_why?.trimmed.nilIfBlank)
    }

    private struct Wire: Decodable {
        struct Figure: Decodable {
            let value: LooseText?
            let label: String?
            let evidence: LooseText?
            let bad: Bool?
        }
        struct RuledOut: Decodable {
            let title: String?
            let why: String?
            let evidence: LooseText?
        }
        struct Step: Decodable {
            let title: String?
            let detail: String?
            let command: String?
            let fix: Bool?
        }
        let cause: String?
        let detail: String?
        let chain: [Figure]?
        let evidence: [LooseText]?
        let ruled_out: [RuledOut]?
        let next_steps: [Step]?
        let confidence: String?
        let confidence_why: String?
    }
}

// A name or a figure the agent may write as text or as a bare number. Both read as text,
// so `"value": 38` does not cost the whole block.
private struct LooseText: Decodable {
    let text: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            self.text = text
        } else if let number = try? container.decode(Int64.self) {
            self.text = String(number)
        } else if let number = try? container.decode(Double.self) {
            self.text = String(number)
        } else {
            self.text = nil
        }
    }
}

enum TroubleshootBlocks {
    // Told to the agent with a diagnosis brief, after the shapes of the evidence blocks
    // it files. The examples are short on purpose: the agent copies their shape.
    static let agentInstructions = """
        Keep a case board as you work. It is drawn from what you write in your replies.

        Write each suspicion down as a lead, in a fenced block that holds JSON, as soon \
        as you have it and before you check it:

        ```\(TroubleshootLeadSpec.fenceLanguage)
        {"id":"pool","title":"The connection pool is too small since 2.41.0",\
        "state":"checking","why":"Timeouts start two minutes after the rollout."}
        ```

        - "id" is a short name you make up and keep. Write the block again with the same \
        "id" when the lead changes. "state" is "checking", "supported" or "ruled_out", and \
        "why" is one sentence on what the evidence showed.
        - A lead is one thing that could explain the problem. A lead the person suggests \
        is written down and checked the same way.

        File evidence under the lead it speaks to. Every chart, trace and logs block \
        takes three more optional fields: "lead" (the lead's id), "ref" (a short name you \
        make up, such as "e3", so the diagnosis can point at the block) and "reading" (one \
        line on what it shows, such as "p99 goes from 180 ms to 2.1 s at 14:05").

        When a lead holds up, end with the diagnosis in one block:

        ```\(TroubleshootDiagnosisSpec.fenceLanguage)
        {"cause":"One sentence that names the root cause.",\
        "detail":"Two or three sentences on how it leads to what was seen.",
         "chain":[{"value":"2.41.0","label":"rolled out at 14:03","evidence":"e1"},\
        {"value":"10 to 4","label":"connections in the pool","evidence":"e2"},\
        {"value":"38%","label":"of checkouts time out","evidence":"e3","bad":true}],
         "ruled_out":[{"title":"A slow database","why":"Query times did not move.",\
        "evidence":"e4"}],
         "next_steps":[{"title":"Roll back payments-api","detail":"Stops the timeouts \
        while the fix is made.","command":"kubectl -n payments rollout undo deploy/payments-api"},\
        {"title":"Read the pool size from configuration","detail":"So a release cannot \
        change it by accident.","fix":true}],
         "confidence":"high","confidence_why":"Three readings agree."}
        ```

        - "chain" is at most \(TroubleshootDiagnosisSpec.chainLimit) figures, in the order \
        the cause leads to the harm, each naming the "ref" of the evidence it rests on. \
        Mark the figure that is the harm with "bad".
        - "next_steps" are for the person to take. Give a "command" only when it is exact \
        and safe to copy, and do not run it. Mark with "fix" the one step that is a change \
        to this project's code.
        - "confidence" is "low", "medium" or "high". Everything but "cause" may be left out.
        - Write the diagnosis once, when you are done.
        """
}
