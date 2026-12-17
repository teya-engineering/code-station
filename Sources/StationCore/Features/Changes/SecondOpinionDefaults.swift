import Foundation

// What an ask for a second opinion starts from, set on its own Settings tab. Tune can
// still change any of it for one ask, and that change stays with the ask.
package struct SecondOpinionDefaults: Equatable {
    package enum ChatSubject: String, Codable, CaseIterable {
        case answer, conversation

        package var title: String { self == .answer ? "Last answer" : "Whole chat" }
    }

    package enum Comparison: String, Codable, CaseIterable {
        case changesTab, head, branch

        package var title: String {
            switch self {
            case .changesTab: "Follow the Changes tab"
            case .head: "Always start with HEAD"
            case .branch: "Always start with the base branch"
            }
        }

        package var detail: String {
            switch self {
            case .changesTab: "Use the comparison selected in Changes."
            case .head: "Only uncommitted edits since the latest commit."
            case .branch: "Committed and uncommitted work since the branch point, using the selected remote branch."
            }
        }
    }

    // A usual reviewer. One left unticked keeps its model and effort, so ticking it
    // again brings back the same seat.
    package struct Seat: Equatable, Codable {
        package var reviewer: SecondOpinion.Reviewer
        package var on = true

        package init(reviewer: SecondOpinion.Reviewer, on: Bool = true) {
            self.reviewer = reviewer
            self.on = on
        }
    }

    package var seats: [Seat] = []
    package var chatFocus = Set(ChatSecondOpinion.Focus.standard)
    package var changesFocus = Set(SecondOpinion.Focus.standard)
    package var designFocus = Set(DesignSecondOpinion.Focus.standard)
    package var chatReading = ChatSecondOpinion.Reading()
    package var designReading = DesignSecondOpinion.Reading()
    package var chatSubject = ChatSubject.answer
    package var comparison = Comparison.changesTab
    // Off unless the person turns it on: a tool on an MCP server can act, not only read.
    package var usesServers = false

    package init(seats: [Seat] = [],
                 chatFocus: Set<ChatSecondOpinion.Focus> = Set(ChatSecondOpinion.Focus.standard),
                 changesFocus: Set<SecondOpinion.Focus> = Set(SecondOpinion.Focus.standard),
                 designFocus: Set<DesignSecondOpinion.Focus> = Set(DesignSecondOpinion.Focus.standard),
                 chatReading: ChatSecondOpinion.Reading = ChatSecondOpinion.Reading(),
                 designReading: DesignSecondOpinion.Reading = DesignSecondOpinion.Reading(),
                 chatSubject: ChatSubject = .answer, comparison: Comparison = .changesTab,
                 usesServers: Bool = false) {
        self.seats = seats
        self.chatFocus = chatFocus
        self.changesFocus = changesFocus
        self.designFocus = designFocus
        self.chatReading = chatReading
        self.designReading = designReading
        self.chatSubject = chatSubject
        self.comparison = comparison
        self.usesServers = usesServers
    }

    // The seats an ask opens with.
    package var lineup: [SecondOpinion.Reviewer] { seats.filter(\.on).map(\.reviewer) }

    // These seats become the ones asked. A usual seat left out stays listed, unticked,
    // so its model and effort are still there to tick again.
    package mutating func makeUsual(_ lineup: [SecondOpinion.Reviewer]) {
        let asked = SecondOpinionAsk.seated(lineup)
        let kept = seats.filter { !asked.contains($0.reviewer) }.map { Seat(reviewer: $0.reviewer, on: false) }
        seats = asked.map { Seat(reviewer: $0) }
            + kept.prefix(max(0, SecondOpinion.Reviewer.maxSeats - asked.count))
    }

    // Another seat for an agent, on a model no seat of it uses yet when there is one,
    // so two seats on one agent read the work twice rather than the same way twice.
    package mutating func addSeat(_ agent: AgentKind, models: [String?], effort: String?) {
        guard seats.count < SecondOpinion.Reviewer.maxSeats else { return }
        let taken = Set(seats.filter { $0.reviewer.agent == agent }.map(\.reviewer.model))
        let model = models.first { !taken.contains($0) } ?? models.first ?? nil
        seats.append(Seat(reviewer: SecondOpinion.Reviewer(agent: agent, model: model, effort: effort)))
    }

    // Whether this seat is a second one for its agent, which can be removed. The first
    // seat of each agent stays and is only ticked or unticked.
    package func isExtraSeat(at index: Int) -> Bool {
        seats.indices.contains(index)
            && seats[..<index].contains { $0.reviewer.agent == seats[index].reviewer.agent }
    }

    // Turning off the last thing to look for would leave an ask with nothing to do.
    package static func toggled<Item: Hashable>(_ item: Item, in set: Set<Item>) -> Set<Item>? {
        guard set.contains(item) else { return set.union([item]) }
        guard set.count > 1 else { return nil }
        return set.subtracting([item])
    }
}

// Each list is read item by item, so an item a later version drops does not throw away
// the whole of the person's settings.
extension SecondOpinionDefaults: Codable {
    private enum CodingKeys: String, CodingKey {
        case seats, chatFocus, changesFocus, designFocus
        case chatFiles, chatConversation, designSource, designConversation, usesServers
        case chatSubject, comparison
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fresh = SecondOpinionDefaults()
        seats = (try? values.decodeIfPresent([Seat].self, forKey: .seats)) ?? []
        func focus<Item: RawRepresentable>(_ key: CodingKeys, _ standard: Set<Item>) -> Set<Item>
            where Item.RawValue == String {
            guard let raw = try? values.decodeIfPresent([String].self, forKey: key) else { return standard }
            let items = Set(raw.compactMap(Item.init(rawValue:)))
            return items.isEmpty ? standard : items
        }
        chatFocus = focus(.chatFocus, fresh.chatFocus)
        changesFocus = focus(.changesFocus, fresh.changesFocus)
        designFocus = focus(.designFocus, fresh.designFocus)
        chatReading = ChatSecondOpinion.Reading(
            files: (try? values.decodeIfPresent(Bool.self, forKey: .chatFiles)) ?? fresh.chatReading.files,
            conversation: (try? values.decodeIfPresent(Bool.self, forKey: .chatConversation))
                ?? fresh.chatReading.conversation)
        designReading = DesignSecondOpinion.Reading(
            source: (try? values.decodeIfPresent(Bool.self, forKey: .designSource)) ?? fresh.designReading.source,
            conversation: (try? values.decodeIfPresent(Bool.self, forKey: .designConversation))
                ?? fresh.designReading.conversation)
        usesServers = (try? values.decodeIfPresent(Bool.self, forKey: .usesServers)) ?? fresh.usesServers
        chatSubject = (try? values.decodeIfPresent(ChatSubject.self, forKey: .chatSubject)) ?? fresh.chatSubject
        comparison = (try? values.decodeIfPresent(Comparison.self, forKey: .comparison)) ?? fresh.comparison
    }

    package func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(seats, forKey: .seats)
        try values.encode(ChatSecondOpinion.Focus.allCases.filter(chatFocus.contains).map(\.rawValue), forKey: .chatFocus)
        try values.encode(SecondOpinion.Focus.allCases.filter(changesFocus.contains).map(\.rawValue), forKey: .changesFocus)
        try values.encode(DesignSecondOpinion.Focus.allCases.filter(designFocus.contains).map(\.rawValue), forKey: .designFocus)
        try values.encode(chatReading.files, forKey: .chatFiles)
        try values.encode(chatReading.conversation, forKey: .chatConversation)
        try values.encode(designReading.source, forKey: .designSource)
        try values.encode(designReading.conversation, forKey: .designConversation)
        try values.encode(usesServers, forKey: .usesServers)
        try values.encode(chatSubject, forKey: .chatSubject)
        try values.encode(comparison, forKey: .comparison)
    }
}
