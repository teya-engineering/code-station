import SwiftUI
import StationCore

// What a session's own page shows of its message boards: the pill that says which boards
// it knows, and its seat in the dock with the panel under it. Each part reads the boards
// itself, so the session page is not drawn again when a message goes up or comes down.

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
// counts the messages the session has up.
struct BoardDockSeat: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?

    let sessionID: UUID
    let model: BoardSeatModel
    var showsWord = true

    var body: some View {
        let known = boards?.boards(knownTo: sessionID) ?? []
        Group {
            if !known.isEmpty {
                let mine = boards?.messages(of: sessionID) ?? []
                let line = mine.first.map {
                    mine.count == 1 ? "Has a message on \($0.board.name)" : "Has \(mine.count) messages up"
                }
                HeaderDockSeat(icon: BoardMetrics.glyph,
                               word: "Board",
                               isOpen: model.isOpen,
                               count: mine.isEmpty ? nil : mine.count,
                               showsWord: showsWord,
                               detail: line ?? "Knows about \(MessageBoardWords.list(known.map(\.name)))",
                               status: line) {
                    model.isOpen.toggle()
                }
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
}

// The panel the Board seat opens, hung under the seat over whatever the pane shows. It
// is laid over the whole pane so it can reach past the header it was opened from.
struct BoardSeatLayer: View {
    @Environment(MessageBoardStore.self) private var boards: MessageBoardStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    let model: BoardSeatModel

    // A board the session has a message on, or the first one it knows.
    private var boardID: UUID? {
        guard let boards else { return nil }
        return boards.messages(of: sessionID).first?.board.id ?? boards.boards(knownTo: sessionID).first?.id
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                if model.isOpen, let boardID {
                    BoardPeek(boardID: boardID, me: sessionID) { model.isOpen = false }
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
