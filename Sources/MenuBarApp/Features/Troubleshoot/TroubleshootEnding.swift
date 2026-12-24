import Foundation
import StationCore

// Why a case is at rest, and what the top of its board says about it: there is a diagnosis
// to read, the agent ended its turn without one, it asked something, the person stopped it,
// or the run broke. There is none while the agent works, since then nothing is waiting on
// the person. Everything in it is read off the transcript and the runner, so the card, the
// band and the conversation's tab all say the same thing.
struct TroubleshootEnding: Equatable {
    enum Kind: Equatable {
        case found, reply, question, stoppedByYou, failed
    }

    // The one thing the ending asks the person to do.
    enum Action: Equatable {
        case readDiagnosis, resume, retry, answer

        var title: String {
            switch self {
            case .readDiagnosis: "Read the diagnosis"
            case .resume: "Resume"
            case .retry: "Try again"
            case .answer: "Answer"
            }
        }

        var icon: String? {
            switch self {
            case .readDiagnosis, .answer: nil
            case .resume: "play.fill"
            case .retry: "arrow.clockwise"
            }
        }
    }

    // The smaller thing offered under it. Each one opens the conversation.
    enum Quiet: Equatable {
        case followUp, wholeReply, askSomething, conversation

        var title: String {
            switch self {
            case .followUp: "Ask a follow-up"
            case .wholeReply: "Read the whole reply"
            case .askSomething: "Ask something"
            case .conversation: "Read the conversation"
            }
        }
    }

    // What the agent waits on the person for.
    struct Asked: Equatable {
        var words: String
        // A question the agent wrote, as opposed to a call it asks leave to make.
        var isQuestion = true
        var at: Date
    }

    // What the runner knows about the run. Only the outcome of the last turn is kept in
    // memory, so after a relaunch a stopped run and one that ended by itself read the same.
    struct Run: Equatable {
        // The brief has gone to the agent.
        var sent = false
        var busy = false
        var asked: Asked?
        var failure: String?
        var stoppedByPerson = false
        // How long the last turn ran.
        var lasted: TimeInterval?
    }

    struct Leads: Equatable {
        var supported = 0
        var open = 0
        var ruledOut = 0

        var isEmpty: Bool { supported == 0 && open == 0 && ruledOut == 0 }
    }

    var kind: Kind
    // The report of this diagnosis has been opened, which folds the card to one row.
    var read = false
    var diagnosis: TroubleshootDiagnosisSpec?
    // From the brief going out to the diagnosis being written.
    var took: TimeInterval?
    // What the card quotes: the agent's reply, what it asked or the error.
    var said: String?
    // The message the quoted reply is in, so the conversation can open on it.
    var replyID: UUID?
    var asked: Asked?
    var lasted: TimeInterval?
    var evidence = 0
    var leads = Leads()
    var ruledOut = 0
    // When the thing the ending is about was written or asked.
    var stamp: Date?

    // What tells one ending from the next: a card that takes another's place arrives,
    // where the same one read again only changes what it says.
    struct Arrival: Equatable {
        let kind: Kind
        let read: Bool
        let stamp: Date?
    }

    var arrival: Arrival { Arrival(kind: kind, read: read, stamp: stamp) }

    // The diagnosis outranks how the last turn went: a follow-up that was stopped or broke
    // leaves the report as the thing to read. A question outranks even that, since a turn
    // is being held open for the answer.
    static func read(_ run: Run, found: TroubleshootCase, messages: [ChatMessage],
                     took: TimeInterval? = nil, read: Bool = false) -> TroubleshootEnding? {
        guard run.sent else { return nil }
        let standing = found.standing
        let supported = standing.filter { $0.state == .supported }.count
        var ending = TroubleshootEnding(kind: .reply, lasted: run.lasted, evidence: found.evidence.count,
                                        leads: Leads(supported: supported, open: standing.count - supported,
                                                     ruledOut: found.ruledOut.count))
        if let asked = run.asked {
            ending.kind = .question
            ending.asked = asked
            ending.said = asked.words.trimmed.nilIfBlank
            ending.stamp = asked.at
            return ending
        }
        guard !run.busy else { return nil }
        if let diagnosis = found.diagnosis {
            ending.kind = .found
            ending.read = read
            ending.diagnosis = diagnosis
            ending.took = took
            ending.ruledOut = found.ruledOutRows.count
            ending.stamp = found.diagnosedAt
            return ending
        }
        let reply = messages.last { $0.role == .assistant }
        ending.stamp = messages.last?.date
        if let failure = run.failure {
            ending.kind = .failed
            ending.said = failure.trimmed.nilIfBlank
        } else if run.stoppedByPerson {
            ending.kind = .stoppedByYou
        } else {
            ending.said = reply.flatMap { prose(of: $0.text) }
            ending.replyID = reply?.id
        }
        return ending
    }

    // A reply as one run of words, for a quote that stops after a few lines. The blocks a
    // reply draws, such as a chart or a lead, are left out: the board already shows them.
    static func prose(of reply: String) -> String? {
        MessageSegment.split(reply)
            .filter { !$0.isCode }
            .flatMap { $0.text.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .nilIfBlank
    }

    // Whether the report of a diagnosis has been opened. The transcript is the only record
    // of a case, so this is kept while the app runs: `opened` is the date of the diagnosis
    // whose report was last on show, and one written later is unread again. Drafting the
    // fix is done from the report, so a diagnosis that was handed off has been read.
    static func isRead(diagnosedAt: Date?, opened: Date?, handedOffAt: Date?) -> Bool {
        guard let diagnosedAt else { return false }
        if let opened, opened >= diagnosedAt { return true }
        if let handedOffAt, handedOffAt >= diagnosedAt { return true }
        return false
    }

    // MARK: - In words

    var title: String {
        switch kind {
        case .found: "The diagnosis is ready"
        case .reply: "The agent stopped without a diagnosis"
        case .question: asked?.isQuestion == false ? "The agent needs your go-ahead" : "The agent has a question"
        case .stoppedByYou: "You stopped the investigation"
        case .failed: "The run ended with an error"
        }
    }

    // The fact beside the title: how long it took and how much was found. A question says
    // how long it has waited instead, which `waited` fills in.
    func detail(waited: String? = nil) -> String {
        let pieces = "\(counted(evidence, "piece")) of evidence"
        switch kind {
        case .found:
            return TroubleshootReport.summary(took: took, evidence: evidence)
        case .question:
            guard let waited else { return "It waits for your answer" }
            return "It has waited \(waited) for your answer"
        case .stoppedByYou:
            guard let lasted else { return "With \(pieces)" }
            return "At \(TroubleshootClock.elapsed(lasted)), with \(pieces)"
        case .reply, .failed:
            guard let lasted else { return "With \(pieces)" }
            return "After \(TroubleshootClock.elapsed(lasted)), with \(pieces)"
        }
    }

    // What stands in for a quote when there is nothing to quote.
    var note: String? {
        switch kind {
        case .stoppedByYou:
            "What was found so far stays on the board. Resume, and the agent carries on from where it stopped."
        case .reply where said == nil:
            "It left no reply. Resume, and the agent carries on from where it stopped."
        case .failed where said == nil:
            "The agent did not say why. Try again, or read the conversation for what it did last."
        case .found, .reply, .question, .failed:
            nil
        }
    }

    var action: Action {
        switch kind {
        case .found: .readDiagnosis
        case .reply, .stoppedByYou: .resume
        case .question: .answer
        case .failed: .retry
        }
    }

    var quiet: Quiet? {
        switch kind {
        case .found: .followUp
        case .reply: said == nil ? .conversation : .wholeReply
        case .question: nil
        case .stoppedByYou: .askSomething
        case .failed: .conversation
        }
    }

    var tone: CaseEndingTone {
        switch kind {
        case .found: .found
        case .reply, .question: .needsYou
        case .stoppedByYou: .quiet
        case .failed: .failed
        }
    }

    // The mark on the card. A diagnosis wears the seal instead.
    var symbol: String? {
        switch kind {
        case .found: nil
        case .reply: "text.bubble"
        case .question: "questionmark"
        case .stoppedByYou: "stop.fill"
        case .failed: "exclamationmark.triangle"
        }
    }

    // The facts under a diagnosis: the next steps, with the first one named.
    var nextSteps: (count: String, first: String)? {
        guard let steps = diagnosis?.nextSteps, let first = steps.first else { return nil }
        return (counted(steps.count, "next step"), first.title)
    }

    // The line on the conversation's tab while no turn runs. It names how the case stands
    // and what the conversation is for now, and it is never "done": a diagnosis can still
    // be asked about, and anything else waits on the person. A run that broke says so
    // even over a diagnosis, since the tab is where the conversation that broke lives.
    static func tabLine(_ ending: TroubleshootEnding?, failed: Bool) -> FloatingConversationLayout.RestingLine? {
        guard let ending else { return nil }
        if failed, ending.kind != .question { return .init(words: "Ended with an error", tone: .failed) }
        return switch ending.kind {
        case .found: .init(words: "Diagnosed. Ask a follow-up")
        case .reply: .init(words: "Stopped without a diagnosis", tone: .needsYou)
        case .question: .init(words: "Needs you", tone: .needsYou)
        case .stoppedByYou: .init(words: "Stopped by you")
        case .failed: .init(words: "Ended with an error", tone: .failed)
        }
    }

    // What the sidebar says under a case that has its diagnosis.
    static func sidebarLine(read: Bool) -> String {
        read ? "Diagnosed" : "Diagnosis ready"
    }
}

// Where the ending card stands against the reader's place on the board. A new ending lands
// in front of a reader at the top. Further down, the board is theirs: a card with no place
// yet is held back, one that has a place is swapped where it stands, and the room it takes
// holds still, so nothing moves under the pointer.
struct TroubleshootEndingPlace: Equatable {
    // The card that is landing, counted so each landing is played once. Nil for a card
    // that is simply there.
    private(set) var landing: Int?
    // A card that arrived while the reader was further down. It is drawn once they are back.
    private(set) var held = false
    // The room the card's place keeps while the reader is further down.
    private(set) var pinned: CGFloat?
    private(set) var past = false
    private var landings = 0
    private var atTop = true

    // The card is out of the reader's sight, which is when the band has to offer what the
    // card offers.
    var away: Bool { held || past }

    // Answers whether the ending arrived out of the reader's sight, so they can be told.
    mutating func arrived(_ new: TroubleshootEnding.Arrival?, replacing old: TroubleshootEnding.Arrival?,
                          fresh: Bool) -> Bool {
        guard let new else {
            held = false
            return false
        }
        guard atTop else {
            if old == nil || held { held = true }
            // A report folding to its row once read is nothing new to tell.
            return !(new.kind == .found && new.read)
        }
        held = false
        // The row a read diagnosis folds to is a smaller form of what was there.
        if fresh, !(new.kind == .found && new.read) {
            land()
        } else {
            landing = nil
        }
        return false
    }

    // Follows the reader as they scroll, given how tall the card's place is.
    mutating func follow(offset: CGFloat, height: CGFloat) {
        let top = offset <= CaseMetrics.endingPeek
        if top != atTop {
            atTop = top
            if top {
                pinned = nil
                if held {
                    held = false
                    land()
                }
            } else {
                pinned = height
            }
        }
        past = height > 0 && offset > height - CaseMetrics.endingPeek
    }

    private mutating func land() {
        landings += 1
        landing = landings
    }
}
