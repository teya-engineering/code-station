import SwiftUI
import StationCore

// The tile of a project or a workspace, found from its id. A place that has since been
// removed draws a board tile, so a row about it keeps its shape.
struct PlaceTile: View {
    @Environment(ProjectStore.self) private var store

    let placeID: UUID?
    var side: CGFloat = BoardMetrics.tile

    var body: some View {
        if let placeID, let project = store.project(placeID) {
            SidebarIdentityTile(avatar: project.sidebarAvatar, name: project.name,
                                tint: Theme.projectTint(for: project.name),
                                dashed: project.kind == .adHoc, side: side)
                .accessibilityHidden(true)
        } else if let placeID, let workspace = store.workspace(placeID) {
            SidebarIdentityTile(avatar: workspace.sidebarAvatar, name: workspace.name,
                                tint: Theme.workspaceTint, stacked: true,
                                ghostBack: workspace.projectIDs.isEmpty, side: side)
                .accessibilityHidden(true)
        } else {
            BoardTile(side: side)
        }
    }
}

// Who did something on a board: the person, or the place a session works in.
struct ActorTile: View {
    let actor: MessageBoard.Actor
    var side: CGFloat = BoardMetrics.tile

    var body: some View {
        if actor.isPerson {
            PersonTile(side: side)
        } else {
            PlaceTile(placeID: actor.placeID, side: side)
        }
    }
}

extension MessageBoard {
    // When a quiet board last had a message, as its card and its row say it.
    var lastUsed: String {
        guard let last = gone.max(by: { $0.endedAt < $1.endedAt }) else { return "Nothing has been posted yet" }
        return "Last one came down at \(last.endedAt.formatted(date: .omitted, time: .shortened))"
    }
}

extension MessageBoardStore {
    // The tile a board wears: its own colour when shared, its project's when it belongs
    // to one.
    func tint(of board: MessageBoard, in store: ProjectStore) -> Theme.ProjectTint {
        guard let owner = board.owner else { return Theme.boardTint }
        if store.workspace(owner) != nil { return Theme.workspaceTint }
        return store.project(owner).map { Theme.projectTint(for: $0.name) } ?? Theme.boardTint
    }

    // The colour of the place an actor works in, for a bar or a plate that is theirs.
    func tint(of actor: MessageBoard.Actor, in store: ProjectStore) -> Theme.ProjectTint {
        guard let placeID = actor.placeID else { return Theme.boardTint }
        if store.workspace(placeID) != nil { return Theme.workspaceTint }
        return store.project(placeID).map { Theme.projectTint(for: $0.name) } ?? Theme.boardTint
    }

    // A session is named by its title while it is still there, and by the name it
    // joined with once it has gone.
    func name(of actor: MessageBoard.Actor, in store: ProjectStore) -> String {
        actor.sessionID.flatMap(store.session)?.title ?? actor.name
    }

    func placeName(of actor: MessageBoard.Actor) -> String? {
        actor.placeID.flatMap(name(of:))
    }
}

// One message as a small row: who posted it, what it says and when it comes down. The
// peek, the Home card and the sidebar all read a message this way.
struct BoardMessageLine: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let message: MessageBoard.Message
    // Set where the row is shown from the session that posted it.
    var mine = false
    var lines = 2
    // The time the row was last read at, where the row marks a message's last minute.
    var now: Date?

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            ActorTile(actor: message.by, side: BoardMetrics.rowTile)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(message.text)
                    .font(Typography.detail)
                    .lineLimit(lines)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.xs) {
                    Text(([mine ? "This session" : boards.name(of: message.by, in: store),
                           mine ? nil : boards.placeName(of: message.by)] as [String?])
                        .compactMap { $0 }.joined(separator: ", "))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("·")
                    ExpiryReading(message: message, font: Typography.caption,
                                  warns: now.flatMap { message.timeLeft(now: $0) }.map { $0 < BoardMetrics.lastStretch } ?? false)
                        .fixedSize()
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// A message on a plate of its author's colour, the way a board's card and its row show
// the messages that are up. With `now` set, a thin bar along the bottom says how much of
// its time is left.
struct BoardMessagePlate: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let message: MessageBoard.Message
    var now: Date?
    var lines = 2

    var body: some View {
        let tint = boards.tint(of: message.by, in: store)
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        BoardMessageLine(message: message, lines: lines, now: now)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(tint.colour.opacity(0.07)))
            .overlay(alignment: .bottom) {
                if let now { ExpiryBar(message: message, now: now, tint: tint) }
            }
            .clipShape(shape)
            .overlay(shape.stroke(tint.colour.opacity(0.2)))
    }
}

// A board in a small panel: the messages that are up, the other boards and a way to the
// board's page. The sidebar strip opens it over any board; a session's dock opens it over
// a board that session knows, with its own messages marked.
struct BoardPeek: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State var boardID: UUID
    // The session the panel was opened from, when it was opened from one.
    var me: UUID?
    let onClose: () -> Void

    private static let shown = 4

    var body: some View {
        if let board = boards.board(boardID) {
            let newest = board.messages.sorted { $0.postedAt > $1.postedAt }
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(spacing: Space.md) {
                    BoardTile(side: BoardMetrics.headerTile, tint: boards.tint(of: board, in: store))
                    Text(board.name)
                        .font(Typography.title)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    Spacer(minLength: Space.md)
                    BoardCountChip(count: board.messages.count)
                }
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(newest.prefix(Self.shown)) { message in
                        BoardMessageLine(message: message, mine: me != nil && message.sessionID == me, lines: 3)
                            .padding(Space.md)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fieldSurface()
                            .transition(.unfold(reduceMotion: reduceMotion))
                    }
                    if newest.count > Self.shown {
                        Text("and \(newest.count - Self.shown) more")
                            .font(Typography.caption)
                            .foregroundStyle(.tertiary)
                    }
                    if newest.isEmpty {
                        Label("No messages. Nobody has said they're using it.", systemImage: "checkmark")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
                    }
                }
                .motion(Motion.reveal, value: newest.map(\.number))
                if me == nil { others(board) }
                HStack {
                    Spacer(minLength: Space.md)
                    InlineLink(title: "Open the board", size: Typography.Size.detail, icon: "arrow.right") {
                        onClose()
                        store.selectBoard(board.id)
                    }
                }
            }
            .padding(Space.xl)
            .frame(width: BoardMetrics.peekWidth, alignment: .leading)
            .cardSurface(cornerRadius: Radius.floating)
            .elevation(.floating)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Message board, \(board.name)")
        }
    }

    @ViewBuilder
    private func others(_ board: MessageBoard) -> some View {
        let rest = boards.boards.filter { $0.id != board.id }
        if !rest.isEmpty {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("OTHER BOARDS").capsText().foregroundStyle(.tertiary)
                    .padding(.bottom, Space.xs)
                ForEach(rest) { other in
                    let summary = MessageBoardWords.messages(other.messages.count).lowercased()
                    Button { boardID = other.id } label: {
                        HStack(spacing: Space.md) {
                            BoardTile(side: BoardMetrics.rowTile, tint: boards.tint(of: other, in: store))
                            Text(other.name)
                                .font(Typography.detail)
                                .lineLimit(1)
                            Spacer(minLength: Space.md)
                            Text(summary)
                                .font(Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, Space.sm)
                        .frame(height: ControlHeight.md)
                        .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
                    }
                    .buttonStyle(.plain)
                    .hoverFill(cornerRadius: Radius.inset)
                    .accessibilityLabel("Show \(other.name), \(summary)")
                }
            }
            .motion(Motion.reveal, value: boardID)
        }
    }
}

// A board's last hour, sorted into one lane for each author: a bar for as long as each
// message was up.
struct BoardHour {
    struct Lane: Identifiable {
        let id: UUID
        let actor: MessageBoard.Actor
        var spans: [HourSpan]
    }

    let window: HourWindow
    private(set) var lanes: [Lane] = []

    var spans: [HourSpan] { lanes.flatMap(\.spans) }

    @MainActor
    init(_ board: MessageBoard, now: Date, boards: MessageBoardStore, store: ProjectStore) {
        window = HourWindow(now: now)
        let clock = Date.FormatStyle(date: .omitted, time: .shortened)

        func add(_ message: MessageBoard.Message, to end: Date?, kind: HourSpan.Kind, tip: String) {
            let span = HourSpan(id: "message-\(message.number)", key: message.number, from: message.postedAt,
                                to: end, kind: kind, tint: boards.tint(of: message.by, in: store),
                                tip: "\(tip) \(message.text)")
            // The person has no session, so their messages share the board's own lane.
            let id = message.sessionID ?? board.id
            if let index = lanes.firstIndex(where: { $0.id == id }) {
                lanes[index].spans.append(span)
            } else {
                lanes.append(Lane(id: id, actor: message.by, spans: [span]))
            }
        }

        for gone in board.gone(since: window.start).sorted(by: { $0.message.postedAt < $1.message.postedAt }) {
            add(gone.message, to: gone.endedAt, kind: gone.end == .expired ? .expired : .stood,
                tip: "\(gone.message.postedAt.formatted(clock)) to \(gone.endedAt.formatted(clock)), "
                    + "\(MessageBoardWords.ending(of: gone)) after \(MessageBoardWords.span(gone.stood)).")
        }
        for message in board.messages {
            add(message, to: nil, kind: .stood, tip: "Up since \(message.postedAt.formatted(clock)).")
        }
    }
}
