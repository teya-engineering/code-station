import SwiftUI
import StationCore

// What a session's own page shows of its message boards: the pill that says which boards
// it knows, its seat in the dock with the panel under it, and the ribbon over the composer
// while it waits. Each part reads the boards itself, so the session page is not drawn
// again when a queue moves.

// MARK: - Knows about

// The first line of a transcript whose session knows a board. The prompt the agent was
// given sits behind it, since that is the only place the person can read it back.
struct BoardKnowsPill: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID

    @State private var showsPrompt = false

    var body: some View {
        if let boards {
            let known = boards.boards(knownTo: sessionID)
            if !known.isEmpty {
                VStack(spacing: Space.md) {
                    pill(known, told: boards.toldAt(sessionID))
                    if showsPrompt {
                        prompts(known, in: boards)
                            .transition(.unfold(reduceMotion: reduceMotion))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func pill(_ known: [MessageBoard], told: Date?) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: BoardMetrics.glyph)
                .font(Typography.caption)
                .foregroundStyle(Theme.boardInk)
                .accessibilityHidden(true)
            words(known)
                .lineLimit(1)
                .truncationMode(.middle)
            if let told {
                Text(told.formatted(date: .omitted, time: .shortened))
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
            }
            InlineLink(title: showsPrompt ? "Hide the prompt" : "Show the prompt",
                       size: Typography.Size.caption) {
                withAnimation(reduceMotion ? nil : showsPrompt ? Motion.leave : Motion.reveal) {
                    showsPrompt.toggle()
                }
            }
            .accessibilityValue(showsPrompt ? "Expanded" : "Collapsed")
        }
        .font(Typography.caption)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .background(Theme.field, in: Capsule())
    }

    private func words(_ known: [MessageBoard]) -> Text {
        let names = MessageBoardWords.list(known.map(\.name))
        let lead = Text("Knows about ").foregroundStyle(.secondary)
        guard known.count > 1 else {
            return lead + Text(names).fontWeight(.semibold).foregroundStyle(.primary)
        }
        return lead + Text("\(known.count) boards").fontWeight(.semibold).foregroundStyle(.primary)
            + Text(": \(names)").foregroundStyle(.secondary)
    }

    private func prompts(_ known: [MessageBoard], in boards: MessageBoardStore) -> some View {
        VStack(spacing: Space.md) {
            ForEach(known) { board in
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        BoardTile(side: BoardMetrics.rowTile, tint: boards.tint(of: board, in: store))
                        Text(board.name)
                            .font(Typography.label)
                            .lineLimit(1)
                        Spacer(minLength: Space.md)
                        InlineLink(title: "Open the board", size: Typography.Size.caption, icon: "arrow.right") {
                            store.selectBoard(board.id)
                        }
                    }
                    Text(board.prompt)
                        .font(Typography.detail)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Tools: " + MessageBoardToolCall.Action.allCases.map(\.rawValue).joined(separator: ", "))
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Space.lg)
                .padding(.leading, Space.xl)
                .padding(.trailing, Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.sunken, in: RoundedRectangle(cornerRadius: Radius.control))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.board)
                        .frame(width: Space.xxs)
                        .padding(.vertical, Space.md)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("The prompt for \(board.name)")
            }
        }
        .frame(maxWidth: BoardMetrics.peekWidth * 2)
    }
}

// MARK: - Dock seat

// Whether a session's board panel is open and where its seat sits, so the panel can be
// hung under the seat from further up the page.
@Observable @MainActor
final class BoardSeatModel {
    var isOpen = false
    var frame = CGRect.zero
    @ObservationIgnored let zone = ClickAwayZone()
}

// The Board seat in a session's dock, there only while the session knows a board. It
// carries the session's place while it waits and a running dot while it uses the board.
struct BoardDockSeat: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?

    let sessionID: UUID
    let model: BoardSeatModel
    var showsWord = true

    var body: some View {
        let known = boards?.boards(knownTo: sessionID) ?? []
        Group {
            if !known.isEmpty {
                let standing = boards?.standing(of: sessionID)
                let using = standing != nil && standing?.isWaiting == false
                HeaderDockSeat(icon: BoardMetrics.glyph,
                               word: "Board",
                               isOpen: model.isOpen,
                               count: place(of: standing),
                               showsWord: showsWord,
                               detail: standing?.line
                                   ?? "Knows about \(MessageBoardWords.list(known.map(\.name)))",
                               isWorking: using,
                               status: standing?.line) {
                    model.isOpen.toggle()
                }
                .overlay(alignment: .topTrailing) {
                    if using {
                        RunningDot()
                            .padding(Space.xs)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .motion(Motion.pop, value: using)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(SecondOpinionAskCard.space))
                } action: { model.frame = $0 }
                .clickAwayMember(model.zone)
                .transition(.opacity)
                .accessibilityIdentifier("board-seat")
            }
        }
        // A panel left open over a seat that has gone would keep hold of Escape.
        .onChange(of: known.isEmpty) { _, none in
            if none { model.isOpen = false }
        }
    }

    private func place(of standing: MessageBoardStanding?) -> Int? {
        guard case .waiting(_, let place, _) = standing else { return nil }
        return place
    }
}

// The panel the Board seat opens, hung under the seat over whatever the pane shows. It
// is laid over the whole pane so it can reach past the header it was opened from.
struct BoardSeatLayer: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    let model: BoardSeatModel
    var note: TransientNote?

    // The board the session is on, or the first one it knows.
    private var boardID: UUID? {
        guard let boards else { return nil }
        return boards.standing(of: sessionID)?.board.id ?? boards.boards(knownTo: sessionID).first?.id
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if model.isOpen, let boardID {
                    BoardPeek(boardID: boardID, me: sessionID, note: note) { model.isOpen = false }
                        .clickAway(model.zone) { model.isOpen = false }
                        .offset(SessionView.place(CGSize(width: BoardMetrics.peekWidth, height: 0),
                                                  under: model.frame, in: proxy.size, trailing: true))
                        .transition(.popover(reduceMotion: reduceMotion))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .motion(model.isOpen ? Motion.arrive : Motion.leave, value: model.isOpen)
    }
}

// Escape puts the board panel away. It is only there while the panel is open, so the key
// goes back to whatever else wants it the rest of the time.
struct BoardSeatEscape: View {
    let model: BoardSeatModel

    var body: some View {
        if model.isOpen {
            Button("") { model.isOpen = false }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Waiting ribbon

// Sits over the composer while the session waits for its turn: where it stands, what it
// is waiting behind, and the ways out. A waiting session has no turn running, so without
// this the page would look as if the agent had simply stopped.
struct BoardWaitingRibbon: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    var note: TransientNote?

    var body: some View {
        if let boards, case .waiting(let board, let place, let waiter) = boards.standing(of: sessionID) {
            let tint = boards.tint(of: board, in: store)
            let line = MessageBoardWords.waitingLine(board: board.name, place: place)
            let ahead = behind(on: board, in: boards)
            let actions = BoardActions(boards: boards, store: store, dialogs: dialogs, note: note)
            HStack(spacing: Space.lg) {
                BoardTile(side: BoardMetrics.headerTile, tint: tint)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.md) {
                        Text(line)
                            .font(Typography.label)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                        QueueMark(place: place)
                        TickingReading(since: waiter.since,
                                       reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                            Text($0)
                                .font(Typography.data)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Text(ahead)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .motion(Motion.control, value: place)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line). \(ahead)")
                Spacer(minLength: Space.md)
                HStack(spacing: Space.md) {
                    InlineLink(title: "Stop waiting", size: Typography.Size.caption) {
                        actions.stopWaiting(sessionID, on: board)
                    }
                    ActionButton(title: "Start now", tone: .outlined, height: ControlHeight.sm,
                                 size: Typography.Size.caption) {
                        actions.askStartNow(waiter, on: board)
                    }
                    ActionButton(title: "Open the board", tone: .outlined, height: ControlHeight.sm,
                                 size: Typography.Size.caption) {
                        store.selectBoard(board.id)
                    }
                }
            }
            .padding(.leading, Space.lg)
            .padding([.vertical, .trailing], Space.md)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(tint.colour.opacity(0.1)))
            .surface(Theme.card, cornerRadius: Radius.card, border: tint.ring)
            .transition(.unfold(reduceMotion: reduceMotion))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Message board, \(board.name)")
        }
    }

    // What the session is waiting behind, in a few words.
    private func behind(on board: MessageBoard, in boards: MessageBoardStore) -> String {
        guard let job = board.lead else { return MessageBoardWords.eta(board, now: .now) }
        let usual = board.usualDuration(of: job.command)
            .map { ", usually about \(MessageBoardWords.spanWords($0))" } ?? ""
        return "\u{201C}\(boards.name(of: job.by, in: store))\u{201D} is running\(usual)"
    }
}

// MARK: - Call rows

extension MessageBoardToolCall {
    // The few words a finished board call's row ends on, read from what the board
    // answered. Nil when the answer covers more than one board, or says nothing a row
    // could shorten.
    func outcome(of result: String?) -> String? {
        guard let result, !result.isEmpty else { return nil }
        switch action {
        case .join:
            guard result.contains("in the queue"), let you = result.range(of: "You are ") else {
                return result.contains("your turn") ? "your turn" : nil
            }
            return "waiting, \(result[you.upperBound...].prefix { !$0.isWhitespace }) in queue"
        case .check:
            let lines = result.split(separator: "\n")
            guard lines.count(where: { $0.hasSuffix(" at a time)") }) == 1 else { return nil }
            let waiting = lines.count { line in
                let digits = line.prefix { $0.isNumber }
                return !digits.isEmpty && line.dropFirst(digits.count).hasPrefix(". ")
            }
            let state = result.contains(" is in use by ") || result.contains("You are using it")
                ? "in use" : result.contains("paused the queue") ? "paused" : "free"
            return waiting > 0 ? "\(state), \(waiting) waiting" : state
        case .leave, .note, .unpin:
            return nil
        }
    }
}
