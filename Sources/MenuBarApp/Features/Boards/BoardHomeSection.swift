import SwiftUI
import StationCore

private enum BoardHomeMetrics {
    // Tall enough for a board with a message up, so a quiet board beside it in the same
    // row does not end short.
    static let cardHeight: CGFloat = 188
    static let cardWidth = BoardMetrics.peekWidth
    static let seal = ControlHeight.xl
    static let authorsShown = 3
}

// Every message board on Home, the ones with messages first, so what the sessions are
// telling each other can be read without opening a board.
struct BoardHomeSection: View {
    @Environment(MessageBoardStore.self) private var boards
    // Opens the New shared board dialog. The button is left out where there is none.
    var onNewBoard: (() -> Void)?

    var body: some View {
        let shown = boards.busyBoards + boards.boards.filter(\.isQuiet)
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                    Text("Message boards")
                        .font(Typography.display)
                        .accessibilityAddTraits(.isHeader)
                    Text("So your sessions don't all run tests at once.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: Space.lg)
                    if let onNewBoard {
                        ActionButton(title: "New shared board", tone: .outlined, height: ControlHeight.sm,
                                     size: Typography.Size.detail, icon: "plus", action: onNewBoard)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: BoardHomeMetrics.cardWidth),
                                             spacing: Space.lg, alignment: .top)],
                          alignment: .leading, spacing: Space.lg) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, board in
                        BoardHomeCard(board: board)
                            .arrivesInTurn(index)
                    }
                }
            }
        }
    }
}

private struct BoardHomeCard: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard

    @State private var hovering = false

    private var reach: String {
        MessageBoardWords.reach(board, ownerName: boards.ownerName(of: board))
    }

    var body: some View {
        let now = Date.now
        let shape = RoundedRectangle(cornerRadius: Radius.floating)
        Button { store.selectBoard(board.id) } label: {
            VStack(alignment: .leading, spacing: Space.lg) {
                head(now)
                if let message = board.newest {
                    plate(message)
                } else {
                    quiet
                }
                hour(now)
                Spacer(minLength: 0)
                foot(now)
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, minHeight: BoardHomeMetrics.cardHeight, alignment: .topLeading)
            .background(shape.fill(Theme.card))
            .overlay(shape.stroke(hovering ? Theme.board.opacity(0.48) : Theme.border))
            .elevation(hovering ? Elevation.floating : Elevation.none)
            .contentShape(shape)
            // The card holds clocks drawn by AppKit, which cannot be scaled, so it rises
            // by a step instead of swelling.
            .offset(y: hovering && !reduceMotion ? -Space.xxs : 0)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .reportsPointerOverControl(hovering)
        .accessibilityLabel(spoken(now))
        .accessibilityHint("Opens the board")
    }

    private func head(_ now: Date) -> some View {
        HStack(spacing: Space.md) {
            BoardTile(tint: boards.tint(of: board, in: store))
            Text(board.name)
                .font(Typography.body.weight(.semibold))
                .lineLimit(1)
                .layoutPriority(1)
            Text(reach)
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: Space.md)
            BoardCountChip(count: board.messages.count)
        }
    }

    // The newest message: whose it is, what it says and when it comes down.
    private func plate(_ message: MessageBoard.Message) -> some View {
        let tint = boards.tint(of: message.by, in: store)
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        return BoardMessageLine(message: message)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(tint.colour.opacity(0.07)))
            .overlay(shape.stroke(tint.colour.opacity(0.2)))
    }

    private var quiet: some View {
        let tone = Theme.dotOnText
        return HStack(spacing: Space.lg) {
            Image(systemName: "checkmark")
                .font(.system(size: Typography.Size.wordmark, weight: .medium))
                .foregroundStyle(tone)
                .frame(width: BoardHomeMetrics.seal, height: BoardHomeMetrics.seal)
                .background(Circle().fill(tone.opacity(0.12)))
                .overlay(Circle().stroke(tone.opacity(0.3)))
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("No messages")
                    .font(Typography.title)
                Text(lastUsed)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var lastUsed: String {
        guard let last = board.gone.max(by: { $0.endedAt < $1.endedAt }) else { return "Nothing has been posted yet" }
        return "Last one came down at \(last.endedAt.formatted(date: .omitted, time: .shortened))"
    }

    // The last hour is left out when nothing was posted in it, since an empty track says nothing.
    @ViewBuilder
    private func hour(_ now: Date) -> some View {
        let hour = BoardHour(board, now: now, boards: boards, store: store)
        if !hour.spans.isEmpty {
            VStack(spacing: Space.xs) {
                HourTrack(spans: hour.spans, window: hour.window)
                    .wipesIn()
                HStack {
                    Text("an hour ago")
                    Spacer(minLength: Space.md)
                    Text("now")
                }
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.tertiary)
            }
        }
    }

    // Who else has a message up, beside the one the card shows.
    private func foot(_ now: Date) -> some View {
        let rest = board.messages.sorted { $0.postedAt > $1.postedAt }.dropFirst()
        let posted = board.postedToday(now: now)
        return HStack(spacing: Space.md) {
            if !rest.isEmpty {
                HStack(spacing: Space.sm) {
                    HStack(spacing: -Space.xs) {
                        ForEach(rest.prefix(BoardHomeMetrics.authorsShown)) { message in
                            ActorTile(actor: message.by, side: BoardMetrics.rowTile)
                        }
                    }
                    Text("\(rest.count) more")
                }
            }
            Spacer(minLength: Space.md)
            Text(posted == 0 ? "Nothing posted today" : "\(posted) posted today")
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .font(Typography.detail)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(minHeight: BoardMetrics.rowTile)
    }

    private func spoken(_ now: Date) -> String {
        var parts = [board.name, reach, MessageBoardWords.messages(board.messages.count)]
        if let message = board.newest {
            parts.append("\(boards.name(of: message.by, in: store)): \(message.text)")
        }
        return parts.joined(separator: ", ")
    }
}
