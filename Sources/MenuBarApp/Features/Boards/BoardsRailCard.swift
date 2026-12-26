import SwiftUI
import StationCore

// The boards of one project or workspace, on its settings rail: a switch for each board
// its new sessions could know about, a way to make a shared one, and a way to tell the
// sessions that were already open.
struct BoardsRailCard: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let placeID: UUID
    let note: TransientNote

    @State private var washes = 0

    // One board the place could be on. The place's own board has a row before it has
    // been made, so there is always a switch that makes it.
    private struct Row: Identifiable {
        let id: String
        let board: MessageBoard?
        let name: String
        let own: Bool
        let on: Bool
    }

    private var isWorkspace: Bool { store.workspace(placeID) != nil }
    private var kind: String { isWorkspace ? "workspace" : "project" }
    private var placeName: String { boards.name(of: placeID) ?? "" }

    private var rows: [Row] {
        let own = boards.ownBoard(of: placeID)
        let first = Row(id: "own", board: own, name: own?.name ?? placeName, own: true,
                        on: own?.places.contains(placeID) == true)
        return [first] + boards.sharedBoards.map {
            Row(id: $0.id.uuidString, board: $0, name: $0.name, own: false, on: $0.places.contains(placeID))
        }
    }

    // The shared board every Mac starts with, or the oldest shared one once that is gone.
    private var boardToJoin: MessageBoard? {
        boards.sharedBoards.first { $0.name == MessageBoardStore.firstBoardName } ?? boards.sharedBoards.first
    }

    var body: some View {
        let count = boards.boards(on: placeID).count
        RailCard(title: "Message boards") {
            RailReading(text: count == 0 ? "Off" : "\(count) on")
                .motion(Motion.control, value: count)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if count == 0 {
                    off.transition(.fadeIn)
                } else {
                    list.transition(.fadeIn)
                }
            }
            .motion(Motion.reveal, value: count == 0)
        }
        .washes(on: washes, colour: Theme.board, strength: 0.3, cornerRadius: Radius.floating, outset: 0)
    }

    // MARK: - Off

    private var off: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            picture
            Text("Sessions in this \(kind) don't know about each other. With a board, they can take turns running tests and leave each other notes.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: Space.md) {
                ActionButton(title: "Turn on a board", tone: .green, height: ControlHeight.md) { turnOnOwn() }
                if let board = boardToJoin {
                    ActionButton(title: "Join \(board.name)", tone: .outlined, height: ControlHeight.md,
                                 icon: BoardMetrics.glyph, iconTint: Theme.boardInk) { join(board) }
                }
            }
        }
    }

    // An empty slot for a board, with the place's sessions lined up beside it.
    private var picture: some View {
        let sessions = store.userSessions.count { $0.containerID == placeID }
        let dashes = StrokeStyle(lineWidth: BoardMetrics.markStroke, dash: [Space.xs, Space.xs])
        return HStack(spacing: Space.md) {
            Image(systemName: BoardMetrics.glyph)
                .font(.system(size: Typography.Size.title, weight: .medium))
                .foregroundStyle(Theme.boardInk)
                .frame(width: ControlHeight.xl, height: ControlHeight.xl)
                .overlay(RoundedRectangle(cornerRadius: Radius.card)
                    .strokeBorder(Theme.board.opacity(0.6), style: dashes))
            SlotRule()
                .stroke(Color.primary.opacity(0.3), style: dashes)
                .frame(height: BoardMetrics.markStroke)
            ForEach(0..<min(max(sessions, 2), 4), id: \.self) { _ in
                PlaceTile(placeID: placeID)
            }
        }
        .padding(.horizontal, Space.xl)
        .frame(maxWidth: .infinity)
        .frame(height: BoardMetrics.emptyTile + Space.xxl * 2)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.sunken))
        .accessibilityHidden(true)
    }

    // MARK: - On

    private var list: some View {
        let untold = boards.untold(in: placeID)
        return VStack(alignment: .leading, spacing: Space.lg) {
            Text("New sessions in this \(kind) will know about these boards.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    line(row)
                        .arrivesInTurn(index)
                }
            }
            ActionButton(title: "New shared board…", tone: .outlined, height: ControlHeight.md, icon: "plus") {
                NewBoardDialog.show(preselecting: placeID, dialogs: dialogs, boards: boards, store: store,
                                    note: note) { _ in washes += 1 }
            }
            if !untold.isEmpty {
                untoldStrip(untold)
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
        }
        .motion(Motion.control, value: untold.isEmpty)
    }

    private func line(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.md) {
                Button {
                    if let board = row.board { store.selectBoard(board.id) }
                } label: {
                    HStack(spacing: Space.md) {
                        BoardTile(side: BoardMetrics.headerTile, tint: tint(of: row))
                            .saturation(row.on ? 1 : 0)
                            .opacity(row.on ? 1 : 0.5)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            HStack(spacing: Space.sm) {
                                Text(row.name)
                                    .font(Typography.label)
                                    .foregroundStyle(row.on ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                if row.on, let board = row.board, let lead = board.lead {
                                    BoardStateChip(standing: board.standing(now: .now), since: lead.startedAt)
                                }
                            }
                            state(of: row)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Space.xs)
                    .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
                    .motion(Motion.control, value: row.on)
                }
                .buttonStyle(.plain)
                .disabled(!row.on)
                .hoverFill(cornerRadius: Radius.inset, active: row.on)
                .appTooltip(row.on ? "Open \(row.name)" : nil)
                .accessibilityLabel(row.on ? "Open the board \(row.name)" : row.name)

                Toggle(isOn: Binding(get: { row.on }, set: { set($0, for: row) })) { EmptyView() }
                    .toggleStyle(.appSwitch)
                    .accessibilityLabel("Tell new sessions about \(row.name)")
            }
            if row.on, let board = row.board, board.lead != nil {
                let hour = BoardHour(board, now: .now, boards: boards, store: store)
                HourTrack(spans: hour.spans, window: hour.window)
                    .padding(.leading, BoardMetrics.headerTile + Space.md + Space.xs)
                    .padding(.trailing, Space.xs)
                    .padding(.bottom, Space.xs)
            }
        }
    }

    private func state(of row: Row) -> some View {
        HStack(spacing: Space.xs) {
            if row.on, !row.own, let board = row.board, let lead = board.lead {
                Circle()
                    .fill(board.isStuck(lead, now: .now) ? Theme.attention : Theme.dotOn)
                    .frame(width: Space.sm, height: Space.sm)
                Text(boards.name(of: lead.by, in: store))
                    .lineLimit(1)
                if !board.waiting.isEmpty {
                    Text(verbatim: "+\(board.waiting.count)")
                        .fixedSize()
                }
            } else {
                Text(summary(of: row))
                    .lineLimit(1)
            }
        }
        .font(Typography.data)
        .foregroundStyle(.tertiary)
    }

    private func summary(of row: Row) -> String {
        guard row.on, let board = row.board else {
            if row.own { return "A board just for this \(kind)" }
            let others = row.board?.places.count ?? 0
            return others == 0 ? "Not used yet" : "Used by \(counted(others, "other"))"
        }
        if row.own {
            return "Just this \(kind), " + (board.notes.isEmpty ? "no notes yet" : counted(board.notes.count, "note"))
        }
        return "\(board.paused ? "Paused" : "Free"), shared by \(board.places.count)"
    }

    private func tint(of row: Row) -> Theme.ProjectTint {
        if let board = row.board { return boards.tint(of: board, in: store) }
        return isWorkspace ? Theme.workspaceTint : Theme.projectTint(for: placeName)
    }

    private func untoldStrip(_ sessions: [ChatSession]) -> some View {
        let one = sessions.count == 1
        let on = boards.boards(on: placeID)
        return HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("\(counted(sessions.count, "session")) \(one ? "doesn't" : "don't") know about \(on.count == 1 ? on[0].name : "the boards").")
                    .font(Typography.label)
                    .foregroundStyle(Theme.attentionText)
                Text("\(one ? "It" : "They") started before you turned \(on.count == 1 ? "it" : "them") on.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ActionButton(title: one ? "Tell it now" : "Tell them now", tone: .outlined, height: ControlHeight.sm,
                         size: Typography.Size.caption) { tell(sessions) }
        }
        .padding(.vertical, Space.md)
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.md)
        .surface(Theme.attention.opacity(0.11), cornerRadius: Radius.control, border: Theme.attentionEdge)
    }

    // MARK: - Actions

    private func set(_ on: Bool, for row: Row) {
        if row.own, on {
            boards.turnOnOwnBoard(for: placeID)
        } else if let board = row.board {
            boards.setPlace(placeID, on: on, for: board.id)
        }
        note.show(on ? "New sessions in \(placeName) will know about \(row.name)."
                     : "New sessions in \(placeName) won't hear about \(row.name). Sessions that are already open still know about it.",
                  icon: on ? "checkmark" : "minus", staysFor: .seconds(4))
    }

    private func turnOnOwn() {
        let existed = boards.ownBoard(of: placeID) != nil
        guard let board = boards.turnOnOwnBoard(for: placeID) else { return }
        washes += 1
        note.show(existed ? "New sessions in \(placeName) will know about \(board.name)."
                          : "Board created. New sessions in \(placeName) will know about it.",
                  icon: "checkmark",
                  action: HeaderNote.Action(title: "Undo") { [boards, note, placeID] in
                      if existed {
                          boards.setPlace(placeID, on: false, for: board.id)
                      } else {
                          boards.delete(board.id)
                      }
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    private func join(_ board: MessageBoard) {
        boards.setPlace(placeID, on: true, for: board.id)
        washes += 1
        note.show("Added \(placeName) to \(board.name). New sessions here will know about it.", icon: "checkmark",
                  action: HeaderNote.Action(title: "Undo") { [boards, note, placeID] in
                      boards.setPlace(placeID, on: false, for: board.id)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    // An agent's tools are fixed when its process starts, so the prompt reaches a session
    // with its next message, and the note says so.
    private func tell(_ sessions: [ChatSession]) {
        let on = boards.boards(on: placeID)
        let what = on.count == 1 ? on[0].name : "the boards"
        boards.tellNow(sessions.map(\.id))
        note.show("\(counted(sessions.count, "session")) will hear about \(what) with \(sessions.count == 1 ? "its" : "their") next message.",
                  icon: "checkmark", staysFor: .seconds(4))
    }
}

private struct SlotRule: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
