// A button in a session's header that the person can choose to hide.
package enum HeaderButton: String, CaseIterable, Hashable {
    case swarm
    case preview

    package var title: String {
        switch self {
        case .swarm: "Swarm"
        case .preview: "Browser preview"
        }
    }

    package var icon: String {
        switch self {
        case .swarm: "point.3.connected.trianglepath.dotted"
        case .preview: "globe"
        }
    }

    package var detail: String {
        switch self {
        case .swarm: "Starts a team of agents on one task. A session already in a swarm keeps the button, since it opens the board."
        case .preview: "Opens the running app in place of the conversation."
        }
    }
}

// Where the second opinion is offered in a session: on the header's dock, under the
// agent's answers and plans in the conversation, both, or neither. The Changes tab keeps
// its own way to ask, since a review of the changes starts there.
package enum SecondOpinionPlacement: String, CaseIterable, Hashable {
    case everywhere, topBar, messages, hidden

    package var title: String {
        switch self {
        case .everywhere: "Show everywhere"
        case .topBar: "Only in the top bar"
        case .messages: "Only in messages"
        case .hidden: "Do not show"
        }
    }

    package var showsInTopBar: Bool { self == .everywhere || self == .topBar }
    package var showsInMessages: Bool { self == .everywhere || self == .messages }
}
