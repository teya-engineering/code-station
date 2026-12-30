import SwiftUI
import StationCore

// What a session's own page shows of its message boards: its seat in the dock with the
// panel under it. Each part reads the boards itself, so the session page is not drawn
// again when a message goes up or comes down.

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
