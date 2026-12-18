import Foundation

// Subjects and file scopes share the existing review routes. The ask presents the
// subject separately from its comparison and supporting context.
package enum SecondOpinionStop: Hashable, CaseIterable {
    case file, answer, sinceReview, uncommitted, branch, design, conversation

    // Where the results land: a card under the answer, findings on the diff, or notes
    // pinned on the design.
    package enum Kind: Hashable {
        case chat, changes, design
    }

    package var kind: Kind {
        switch self {
        case .answer, .conversation: .chat
        case .file, .sinceReview, .uncommitted, .branch: .changes
        case .design: .design
        }
    }
}

// Where the ask was opened from. Each way in proposes its own subject first.
package enum SecondOpinionOrigin: Equatable {
    case header, answer
}

// Everything the ask needs to know about the session, read once as it opens.
package struct SecondOpinionAskFacts: Equatable {
    package struct Answer: Equatable {
        package var subject: ChatSecondOpinion.Subject
        // The answer the person pointed at, rather than the latest one.
        package var picked: Bool

        package init(subject: ChatSecondOpinion.Subject, picked: Bool) {
            self.subject = subject
            self.picked = picked
        }
    }

    package struct File: Equatable, Identifiable, Sendable {
        package enum Change: Equatable, Sendable {
            case edited, new, deleted

            package init(_ kind: GitStatusKind) {
                switch kind {
                case .added, .untracked: self = .new
                case .deleted: self = .deleted
                default: self = .edited
                }
            }
        }

        package var root: String
        package var path: String
        package var added: Int
        package var removed: Int
        package var change = Change.edited

        package init(root: String, path: String, added: Int, removed: Int, change: Change = .edited) {
            self.root = root
            self.path = path
            self.added = added
            self.removed = removed
            self.change = change
        }

        package var id: String { root + "\u{0}" + path }
        package var name: String { (path as NSString).lastPathComponent }
        package var lines: Int { added + removed }
    }

    // What the branch changes from the base the Changes screen compares it with,
    // committed or not.
    package struct Branch: Equatable {
        // The base's name, such as origin/main.
        package var base: String
        package var files: [File]
        package var bases: [String: String] = [:]

        package init(base: String, files: [File], bases: [String: String] = [:]) {
            self.base = base
            self.files = files
            self.bases = bases
        }
    }

    package struct Turn: Equatable {
        package var fromPerson: Bool
        package var text: String

        package init(fromPerson: Bool, text: String) {
            self.fromPerson = fromPerson
            self.text = text
        }
    }

    package var origin: SecondOpinionOrigin = .header
    package var answer: Answer?
    // Every uncommitted file, in every project the session works in.
    package var files: [File] = []
    // Nil while the Changes screen compares with the last commit, or when the branch
    // changes nothing that is not also uncommitted.
    package var branch: Branch?
    // The file picked on the Changes screen, which a review can be held to. While that
    // screen compares with a base, its counts are against the base too.
    package var file: File?
    // A review has been sent, so what changed after it can be read on its own.
    package var canReadSince = false
    // The design's screen titles. Nil when there is no design to look at.
    package var designScreens: [String]?
    package var turns: [Turn] = []
    // The page in view is the design, so the header's ask is about it.
    package var showsDesign = false
    package var showsChanges = false
    package var repositories: [ReviewRepository] = []
    package var compareRefs: [String: String] = [:]
    package var headRoots: Set<String> = []
    package var reviewTrees: [String: String] = [:]

    package init(origin: SecondOpinionOrigin = .header, answer: Answer? = nil, files: [File] = [], branch: Branch? = nil, file: File? = nil, canReadSince: Bool = false, designScreens: [String]? = nil, turns: [Turn] = [], showsDesign: Bool = false, showsChanges: Bool = false, repositories: [ReviewRepository] = [], compareRefs: [String: String] = [:], headRoots: Set<String> = [], reviewTrees: [String: String] = [:]) {
        self.origin = origin
        self.answer = answer
        self.files = files
        self.branch = branch
        self.file = file
        self.canReadSince = canReadSince
        self.designScreens = designScreens
        self.turns = turns
        self.showsDesign = showsDesign
        self.showsChanges = showsChanges
        self.repositories = repositories
        self.compareRefs = compareRefs
        self.headRoots = headRoots
        self.reviewTrees = reviewTrees
    }
}

package enum SecondOpinionAsk {
    // MARK: Stops

    package static func stops(_ facts: SecondOpinionAskFacts) -> [SecondOpinionStop] {
        var stops: [SecondOpinionStop] = []
        if facts.file != nil { stops.append(.file) }
        if facts.answer != nil { stops.append(.answer) }
        if facts.canReadSince { stops.append(.sinceReview) }
        if !facts.files.isEmpty || !facts.repositories.isEmpty { stops.append(.uncommitted) }
        if facts.branch?.files.isEmpty == false { stops.append(.branch) }
        if facts.designScreens != nil { stops.append(.design) }
        if facts.turns.contains(where: { !$0.fromPerson }) { stops.append(.conversation) }
        return stops
    }

    // What a click proposes before the person changes anything. Under an answer it is
    // that answer. From the header it is named by where the work stands: a plan
    // waiting on an answer first, then the design when it is on screen, then the changes
    // as the Changes screen compares them: the whole branch when it shows that, else the
    // uncommitted changes, so a review never misses work that is not committed yet.
    package static func initialStop(_ facts: SecondOpinionAskFacts, defaults: SecondOpinionDefaults? = nil) -> SecondOpinionStop? {
        let stops = stops(facts)
        if let defaults, facts.origin == .header, !facts.showsChanges, !facts.showsDesign,
           facts.answer?.subject.kind != .plan, facts.answer != nil {
            return defaults.chatSubject == .conversation && stops.contains(.conversation) ? .conversation : .answer
        }
        let preferred: [SecondOpinionStop] = switch facts.origin {
        case .answer: [.answer]
        case .header:
            (facts.answer?.subject.kind == .plan ? [.answer] : [])
                + (facts.showsDesign ? [.design] : [])
                + [.branch, .uncommitted, .answer, .design]
        }
        return preferred.first(where: stops.contains) ?? stops.first
    }

    // MARK: Words

    // The short label used when choosing a subject or scope.
    package static func stopTitle(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts) -> String {
        switch stop {
        case .file: "This file"
        case .answer:
            facts.answer?.subject.kind == .plan ? "This plan" : facts.answer?.picked == true ? "This answer" : "Last answer"
        case .sinceReview: "Since review"
        case .uncommitted: "Not committed"
        case .branch: "Whole branch"
        case .design: "Design"
        case .conversation: "Whole chat"
        }
    }

    // The subject's name in the preview.
    package static func title(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts) -> String {
        switch stop {
        case .file: facts.file?.name ?? "This file"
        case .answer:
            facts.answer?.subject.kind == .plan ? "This plan" : facts.answer?.picked == true ? "This answer" : "The last answer"
        case .sinceReview: "Since your last review"
        case .uncommitted: "Uncommitted changes"
        case .branch: "Changes from " + (facts.branch?.base ?? "the base")
        case .design: "The design"
        case .conversation: "The whole conversation"
        }
    }

    // The fact beside the name. Code also shows its lines added and removed.
    package static func fact(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts) -> String? {
        switch stop {
        case .file: nil
        case .answer: "and what you asked"
        case .sinceReview: "only what changed after it was sent"
        case .uncommitted: counted(facts.files.count, "file")
        case .branch: counted(facts.branch?.files.count ?? 0, "file")
        case .design: counted(facts.designScreens?.count ?? 0, "screen") + ", light and dark"
        case .conversation:
            counted(facts.turns.count(where: { !$0.fromPerson }), "turn") + ", checked against what you asked"
        }
    }

    // The subject as it reads inside a sentence.
    package static func phrase(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts) -> String {
        switch stop {
        case .file: facts.file?.name ?? "this file"
        case .answer:
            facts.answer?.subject.kind == .plan ? "this plan" : facts.answer?.picked == true ? "this answer" : "the last answer"
        case .sinceReview: "what changed since your last review"
        case .uncommitted: "the uncommitted changes"
        case .branch: "everything this branch changes from " + (facts.branch?.base ?? "its base")
        case .design: "the design"
        case .conversation: "the whole conversation"
        }
    }

    // The sentence a click proposes, for the tooltip on each way in.
    package static func proposal(_ stop: SecondOpinionStop?, facts: SecondOpinionAskFacts,
                         reviewers: [AgentKind]) -> String {
        guard let stop else { return "Nothing to review yet" }
        guard !reviewers.isEmpty else { return "Another agent reviews " + phrase(stop, facts: facts) }
        return SecondOpinionLineup.names(reviewers) + (reviewers.count > 1 ? " review " : " reviews ")
            + phrase(stop, facts: facts)
    }

    // The files the preview lists for a code stop. The branch and a file picked on it are
    // counted against the base, the rest against the last commit.
    package static func files(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts) -> [SecondOpinionAskFacts.File] {
        switch stop {
        case .branch, .file: facts.branch?.files ?? facts.files
        default: facts.files
        }
    }

    // The files a stop covers, which the preview lights. Nil for a stop that is not code.
    package static func litFiles(_ stop: SecondOpinionStop, facts: SecondOpinionAskFacts,
                         sinceReview: Set<String>?) -> Set<String>? {
        switch stop {
        case .file: facts.file.map { [$0.id] } ?? []
        case .uncommitted: Set(facts.files.map(\.id))
        case .branch: Set((facts.branch?.files ?? []).map(\.id))
        case .sinceReview: sinceReview ?? []
        case .answer, .design, .conversation: nil
        }
    }

    // MARK: The button

    // Each seat once, in the order picked. Two seats can run one agent on two models.
    package static func seated(_ lineup: [SecondOpinion.Reviewer]) -> [SecondOpinion.Reviewer] {
        lineup.uniqued()
    }

    // The Ask button names who is asked. What is missing is said beside it, not on it.
    package static func askTitle(lineup: [SecondOpinion.Reviewer]) -> String {
        let chosen = seated(lineup)
        guard !chosen.isEmpty else { return "Ask" }
        let agents = chosen.map(\.agent).uniqued()
        if chosen.count == agents.count && agents.count <= 2 {
            return "Ask " + agents.map(\.title).joined(separator: " and ")
        }
        return "Ask \(chosen.count) reviewers"
    }

    // The one line at the foot of the preview that says what else the reviewers get.
    // It names only what is in, so nothing reads as a list of what was left out.
    package static func alsoIncluded(_ stop: SecondOpinionStop, chatReading: ChatSecondOpinion.Reading,
                             designReading: DesignSecondOpinion.Reading, usesServers: Bool) -> String? {
        var parts: [String] = []
        switch stop {
        case .file, .sinceReview, .uncommitted, .branch:
            parts.append("the project files around these changes")
        case .answer:
            if chatReading.files { parts.append("the project files the answer mentions") }
            if chatReading.conversation { parts.append("the earlier conversation") }
        case .conversation:
            if chatReading.files { parts.append("the project files the chat mentions") }
        case .design:
            if designReading.source { parts.append("the HTML, handoff and theme") }
            if designReading.conversation { parts.append("the design conversation") }
        }
        if usesServers { parts.append("your read-only MCP tools") }
        guard let last = parts.popLast() else { return nil }
        return "Plus " + (parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last)
    }

    // What the reviewers can reach, under the tray. With MCP servers open it says they
    // get only the tools a server marks read-only, since the mark is the server's word.
    package static func safety(_ kind: SecondOpinionStop.Kind, usesServers: Bool, author: AgentKind) -> String {
        let open = "They can use the tools your MCP servers mark read-only."
        switch (kind, usesServers) {
        case (.chat, false):
            return "Read-only, and without your MCP servers. \(author.title) sees nothing they say until you send it."
        case (.chat, true):
            return "They can read files but not change them. \(open) \(author.title) sees nothing they say until you send it."
        case (.changes, false):
            return "They can read files but not change them, and run without your MCP servers."
        case (.changes, true):
            return "They can read files but not change them. " + open
        case (.design, false):
            return "They look and read. They cannot change the design or use your MCP servers."
        case (.design, true):
            return "They look and read, and cannot change the design. " + open
        }
    }

    package static func blockedReason(lineup: [SecondOpinion.Reviewer], hasFocus: Bool) -> String? {
        guard !lineup.isEmpty else { return "Pick a reviewer." }
        guard hasFocus else { return "Pick something to look for." }
        return nil
    }
}
