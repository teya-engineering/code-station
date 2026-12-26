import SwiftUI
import StationCore

// The boards with a message up, above the sidebar's footer, so what the sessions are
// telling each other can be read from anywhere in the app. A row opens its board in a
// small panel.
struct BoardSidebarStrip: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The board whose panel is open.
    @State private var open: UUID?
    @State private var zone = ClickAwayZone()

    var body: some View {
        let busy = boards.busyBoards
        if let first = boards.boards.first {
            let shown = busy.isEmpty ? [first.id] : busy.map(\.id)
            VStack(spacing: Space.xxs) {
                if busy.isEmpty {
                    row(first, quiet: true)
                } else {
                    ForEach(busy) { board in row(board, quiet: false) }
                    hour(busy[0])
                }
            }
            .padding(Space.xs)
            .cardSurface()
            .motion(Motion.reveal, value: shown)
            // A row that has gone takes its panel with it. Forgetting the board here keeps
            // the panel from coming back by itself when the board is next in use.
            .onChange(of: shown) { _, shown in
                if let open, !shown.contains(open) { self.open = nil }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Message boards")
        }
    }

    private func row(_ board: MessageBoard, quiet: Bool) -> some View {
        let isOpen = open == board.id
        let newest = quiet ? nil : board.newest
        return BoardStripRow(board: board,
                             tint: boards.tint(of: board, in: store),
                             boardCount: quiet ? boards.boards.count : nil,
                             author: newest.map { boards.name(of: $0.by, in: store) },
                             selected: !quiet && store.selection == .board(board.id),
                             open: isOpen) {
            open = isOpen ? nil : board.id
        }
        .clickAwayMember(zone)
        .onExitCommand { open = nil }
        .overlay(alignment: .topLeading) {
            ZStack {
                if isOpen {
                    BoardPeek(boardID: board.id, onClose: { open = nil })
                        .clickAway(zone) { open = nil }
                        .onExitCommand { open = nil }
                        .transition(.popover(reduceMotion: reduceMotion))
                }
            }
            .fixedSize()
            // Stands above the row without taking room in the strip.
            .alignmentGuide(.top) { $0[.bottom] + Space.md }
        }
        .transition(.unfold(reduceMotion: reduceMotion))
    }

    private func hour(_ board: MessageBoard) -> some View {
        let hour = BoardHour(board, now: .now, boards: boards, store: store)
        return HourTrack(spans: hour.spans, window: hour.window)
            .padding(.horizontal, Space.md)
            .padding(.top, Space.xxs)
            .padding(.bottom, Space.xs)
    }
}

// One board in the strip: its newest message and when the next one comes down. With
// `boardCount` set it stands for every board instead, and says they are all quiet.
private struct BoardStripRow: View {
    let board: MessageBoard
    let tint: Theme.ProjectTint
    var boardCount: Int?
    // Who posted the newest message.
    var author: String?
    let selected: Bool
    let open: Bool
    let action: () -> Void

    private var newest: MessageBoard.Message? { boardCount == nil ? board.newest : nil }
    private var count: Int { board.messages.count }

    private var name: String { boardCount == nil ? board.name : "Message boards" }

    private var line: String {
        if let boardCount {
            return boardCount == 1 ? "1 board, no messages" : "\(boardCount) boards, no messages"
        }
        guard let newest else { return "No messages" }
        return ([author, newest.text] as [String?]).compactMap { $0 }.joined(separator: ": ")
    }

    private var spoken: String {
        boardCount != nil ? "\(name), \(line)" : "\(name), \(MessageBoardWords.messages(count)), \(line)"
    }

    private var fill: Color {
        if selected { return Theme.selectionWash }
        return open ? Theme.field : .clear
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                BoardTile(side: BoardMetrics.tile, tint: tint)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(name)
                        .font(Typography.label)
                        .lineLimit(1)
                    HStack(spacing: Space.xs) {
                        if newest != nil { RunningDot() }
                        Text(line)
                            .font(Font.mono(Typography.Size.micro))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentTransition(.opacity)
                    }
                }
                Spacer(minLength: Space.xs)
                end
            }
            .padding(.leading, Space.sm)
            .padding(.trailing, Space.md)
            .padding(.vertical, Space.xs)
            .frame(minHeight: ControlHeight.xl)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(fill))
            .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
            // The click on this row is what opens its panel, and a motion outside a
            // button never reaches its label on its own click.
            .motion(Motion.control, value: open)
            .motion(Motion.control, value: selected)
            .motion(Motion.control, value: line)
            .motion(Motion.pop, value: count)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset, active: !selected && !open)
        .sidebarFocusRing()
        .accessibilityLabel(spoken)
        .accessibilityValue(open ? "Panel open" : "")
        .accessibilityHint("Shows the board in a panel")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    // The soonest any message comes down, and how many are up when there is more than one.
    @ViewBuilder private var end: some View {
        if boardCount != nil {
            BoardCountChip(count: 0)
        } else {
            HStack(spacing: Space.sm) {
                if let next = board.nextExpiry {
                    TickingReading(since: next, reading: { MessageBoardWords.span($0.timeIntervalSince($1)) }) {
                        Text($0)
                            .font(Typography.data.weight(.semibold))
                            .monospacedDigit()
                    }
                    .appTooltip("Until the next message expires")
                }
                if count > 1 {
                    Text(verbatim: "\(count)")
                        .font(Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .padding(.horizontal, Space.xs)
                        .frame(minWidth: Space.xl, minHeight: Space.xl)
                        .background(Capsule().fill(Theme.field))
                        .appTooltip("\(count) messages")
                        .transition(.fadeIn)
                }
            }
        }
    }
}
