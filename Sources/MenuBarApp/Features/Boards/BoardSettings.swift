import SwiftUI
import StationCore

struct BoardSummary: View {
    let placeID: UUID
    let boards: MessageBoardStore
    let metrics: SessionOverviewMetrics
    let note: TransientNote

    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs

    var body: some View {
        let names = boards.boardsTold(in: placeID).map(\.name)
        let off = names.isEmpty
        let action = boards.boards(on: placeID).isEmpty ? "Set up boards" : "Manage boards"
        return HStack(spacing: Space.lg) {
            BoardTile(side: ControlHeight.xl)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.md) {
                    Text("Message boards").font(Typography.body.weight(.semibold))
                    MonoChip(text: off ? "Off" : "\(names.count) on", tint: off ? nil : Theme.addition, mono: false)
                }
                Text(off ? "Let sessions coordinate builds and tests so they don’t run at the same time."
                     : "New sessions share updates on \(MessageBoardWords.list(names)).")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            ActionButton(title: action, tone: .outlined, height: ControlHeight.md) {
                BoardSettings.show(for: placeID, note: note, store: store, boards: boards, dialogs: dialogs)
            }
            .controlFocusRing()
            .accessibilityLabel(action)
        }
        .padding(.vertical, Space.md)
        .padding(.horizontal, metrics.rowInset)
        .frame(minHeight: metrics.boardHeight)
        .cardSurface()
        .motion(Motion.control, value: names)
    }
}

struct BoardSettings: View {
    static func show(for placeID: UUID, note: TransientNote, store: ProjectStore,
                     boards: MessageBoardStore, dialogs: DialogPresenter) {
        let card = BoardSettings(placeID: placeID, note: note)
            .environment(store).environment(boards)
        dialogs.show(Dialog(title: "Message boards", content: AnyView(card), actions: [],
                            width: FormMetrics.dialogWidth, isModal: true, framesItself: true,
                            fitsWindow: true, hugsContent: true))
    }

    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let placeID: UUID
    let note: TransientNote

    @State private var told = false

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
                        on: own.map { boards.uses(placeID, $0) } == true)
        return [first] + boards.sharedBoards.map {
            Row(id: $0.id.uuidString, board: $0, name: $0.name, own: false, on: boards.uses(placeID, $0))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: "Message boards") {
                GlyphButton(icon: "xmark") { dialogs.dismiss() }
                    .accessibilityLabel("Close message board settings")
            }
            .padding([.horizontal, .top], Space.pane)
            ScrollView {
                list.padding(Space.pane)
                    .accessibilityElement(children: .contain)
            }
            SheetFooter(dismissTitle: "Done", dismissTone: .green, dismiss: dialogs.dismiss) { EmptyView() }
        }
        .background(Theme.card)
        .focusBoundary()
        .onDisappear { dialogs.restoreFocus() }
    }

    private var list: some View {
        let untold = boards.untold(in: placeID)
        return VStack(alignment: .leading, spacing: Space.lg) {
            Text("Choose one board for new sessions to coordinate builds and tests. Turning on a board switches off the current one for this \(kind).")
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
                                    note: note)
            }
            if !untold.isEmpty {
                untoldStrip(untold)
                    .transition(.unfold(reduceMotion: reduceMotion))
            } else if told {
                Label("Existing sessions will hear about this board with their next message.", systemImage: "checkmark")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.addition)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            }
        }
        .motion(Motion.flightAcross(), value: untold.isEmpty)
    }

    private func line(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.md) {
                Button {
                    if !row.on {
                        set(true, for: row)
                    } else if let board = row.board {
                        dialogs.dismiss()
                        store.selectBoard(board.id)
                    }
                } label: {
                    HStack(spacing: Space.md) {
                        BoardTile(side: BoardMetrics.headerTile, tint: tint(of: row))
                            .saturation(row.on ? 1 : 0)
                            .opacity(row.on ? 1 : 0.5)
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            HStack(spacing: Space.sm) {
                                Text(row.name)
                                    .font(Typography.label)
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                if row.on, let board = row.board, !board.isQuiet {
                                    BoardCountChip(count: board.messages.count)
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
                .hoverFill(cornerRadius: Radius.inset)
                .controlFocusRing()
                .appTooltip(row.on ? "Open \(row.name)" : nil)
                .accessibilityLabel(row.on ? "Open the board \(row.name)" : "Turn on \(row.name)")

                Toggle(isOn: Binding(get: { row.on }, set: { set($0, for: row) })) { EmptyView() }
                    .toggleStyle(.appSwitch)
                    .accessibilityLabel("Tell new sessions about \(row.name)")
            }
            if row.on, let board = row.board, !board.isQuiet {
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
            if row.on, let board = row.board, let newest = board.newest {
                Circle()
                    .fill(Theme.dotOn)
                    .frame(width: Space.sm, height: Space.sm)
                Text("\(boards.name(of: newest.by, in: store)): \(newest.text)")
                    .lineLimit(1)
            } else {
                Text(summary(of: row))
                    .lineLimit(1)
            }
        }
        .font(Typography.data)
        .foregroundStyle(.secondary)
    }

    private func summary(of row: Row) -> String {
        if row.on, row.board?.isOff == true { return MessageBoardWords.offReading }
        guard row.on, let board = row.board else {
            if row.own { return "A board just for this \(kind)" }
            let others = row.board?.places.count ?? 0
            return others == 0 ? "Not used yet" : "Used by \(counted(others, "other"))"
        }
        return row.own ? "Just this \(kind), no messages" : "No messages, shared by \(board.places.count)"
    }

    private func tint(of row: Row) -> Theme.ProjectTint {
        if let board = row.board { return boards.tint(of: board, in: store) }
        return isWorkspace ? Theme.workspaceTint : Theme.projectTint(for: placeName)
    }

    private func untoldStrip(_ sessions: [ChatSession]) -> some View {
        let one = sessions.count == 1
        let action = "Tell existing sessions"
        let on = boards.boardsTold(in: placeID)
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
            ActionButton(title: action, tone: .outlined, height: ControlHeight.sm,
                         size: Typography.Size.caption) { tell(sessions) }
                .accessibilityLabel(action)
                .controlFocusRing()
        }
        .padding(.vertical, Space.md)
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.md)
        .surface(Theme.attention.opacity(0.11), cornerRadius: Radius.control, border: Theme.attentionEdge)
    }

    // MARK: - Actions

    private func set(_ on: Bool, for row: Row) {
        told = false
        if row.own, on {
            boards.turnOnOwnBoard(for: placeID)
        } else if let board = row.board {
            boards.setPlace(placeID, on: on, for: board.id)
        }
    }

    private func tell(_ sessions: [ChatSession]) {
        boards.tellNow(sessions.map(\.id))
        told = true
    }
}
