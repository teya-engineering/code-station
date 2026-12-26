import SwiftUI
import StationCore

// The boards with a job running or waiting, above the sidebar's footer, so the state of a
// board can be read from anywhere in the app. A row opens its board in a small panel.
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
        let lead = quiet ? nil : board.lead
        return BoardStripRow(board: board,
                             tint: boards.tint(of: board, in: store),
                             boardCount: quiet ? boards.boards.count : nil,
                             leadName: lead.map { boards.name(of: $0.by, in: store) },
                             leadPlace: lead.flatMap { boards.placeName(of: $0.by) },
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

// One board in the strip: who is using it and for how long, and how many are waiting.
// With `boardCount` set it stands for every board instead, and says they are all free.
private struct BoardStripRow: View {
    let board: MessageBoard
    let tint: Theme.ProjectTint
    var boardCount: Int?
    var leadName: String?
    var leadPlace: String?
    let selected: Bool
    let open: Bool
    let action: () -> Void

    private var lead: MessageBoard.Job? { boardCount == nil ? board.lead : nil }
    private var stuck: Bool { lead.map { board.isStuck($0, now: .now) } ?? false }
    private var waiting: Int { board.waiting.count }

    private var name: String { boardCount == nil ? board.name : "Message boards" }

    private var line: String {
        if let boardCount {
            return boardCount == 1 ? "1 board, free" : "\(boardCount) boards, all free"
        }
        if lead != nil {
            return ([leadPlace, leadName] as [String?]).compactMap { $0 }.joined(separator: ", ")
        }
        return "\(board.paused ? "Paused" : "Free"), \(waiting) waiting"
    }

    private var spoken: String {
        if boardCount != nil { return "\(name), \(line)" }
        var parts = [name]
        if let lead {
            let time = MessageBoardWords.span(Date.now.timeIntervalSince(lead.startedAt))
            parts.append(stuck ? "stuck for \(time)" : "in use for \(time)")
        } else {
            parts.append(board.paused ? "paused" : "free")
        }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        return parts.joined(separator: ", ")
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
                        if lead != nil {
                            if stuck {
                                Circle().fill(Theme.attention).frame(width: Space.sm, height: Space.sm)
                            } else {
                                RunningDot()
                            }
                        }
                        Text(line)
                            .font(Font.mono(Typography.Size.micro))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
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
            .motion(Motion.pop, value: waiting)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset, active: !selected && !open)
        .sidebarFocusRing()
        .accessibilityLabel(spoken)
        .accessibilityValue(open ? "Panel open" : "")
        .accessibilityHint("Shows the board in a panel")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var end: some View {
        if boardCount != nil {
            BoardStateChip(standing: .free)
        } else {
            HStack(spacing: Space.sm) {
                if let lead {
                    TickingReading(since: lead.startedAt,
                                   reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                        Text($0)
                            .font(Typography.data.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(stuck ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.primary))
                    }
                }
                if waiting > 0 {
                    Text(verbatim: "+\(waiting)")
                        .font(Typography.micro)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .padding(.horizontal, Space.xs)
                        .frame(minWidth: Space.xl, minHeight: Space.xl)
                        .background(Capsule().fill(Theme.field))
                        .appTooltip("\(waiting) waiting")
                        .transition(.fadeIn)
                }
            }
        }
    }
}
