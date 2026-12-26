import AppKit
import SwiftUI
import StationCore

// A message board's own page: the queue, the last hour, the pinned notes and today's
// activity, with the things that can be changed about the board on a rail beside them.
// The app shows the queue and lets the person move it. It never stops a job.
struct BoardPage: View {
    let boardID: UUID

    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var note = TransientNote()
    // Read again a few times a minute, so the chart and the stuck warning keep up without
    // a clock that lays the page out every second.
    @State private var now = Date()
    @State private var pinning = false
    @State private var lit: UUID?
    @State private var reveal: String?
    @State private var reveals = 0
    @State private var renames = 0

    private var actions: BoardActions {
        BoardActions(boards: boards, store: store, dialogs: dialogs, note: note)
    }

    var body: some View {
        if let board = boards.board(boardID) {
            VStack(spacing: 0) {
                header(board)
                band(board)
                SettingsRail(revealID: reveal, revealTrigger: reveals) {
                    main(board)
                } rail: {
                    BoardRail(board: board, note: note, flashed: reveal, flashes: reveals)
                }
            }
            .background(Theme.background)
            .headerNote(note, top: Theme.headerHeight + Space.md, trailing: Space.xxxl)
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    now = Date()
                }
            }
            .onChange(of: board.running.map(\.id)) { now = Date() }
        } else {
            PaneMessage(icon: BoardMetrics.glyph, title: "This board is gone",
                        detail: "Open another one from Home.") {
                ActionButton(title: "Go to Home", tone: .outlined) { store.selectHome() }
            }
        }
    }

    // MARK: - Header

    private func header(_ board: MessageBoard) -> some View {
        let idle = board.isIdle
        return HStack(spacing: Space.lg) {
            BoardTile(side: BoardMetrics.headerTile, tint: boards.tint(of: board, in: store))
            RenameableTitle(name: board.name, tooltip: "Rename \(board.name)", editRequest: renames) {
                boards.rename(board.id, to: $0)
            }
            .layoutPriority(1)
            reachPill(board)

            Spacer(minLength: Space.lg)

            HStack(spacing: Space.md) {
                ActionButton(title: board.paused ? "Resume queue" : "Pause queue", tone: .outlined,
                             size: Typography.Size.detail,
                             icon: board.paused ? "play.fill" : "pause.fill") {
                    actions.setPaused(!board.paused, on: board)
                }
                .disabled(idle && !board.paused)
                .appTooltip(idle && !board.paused ? "Nothing is waiting" : nil)
                ActionButton(title: "Pin a note", tone: .green, size: Typography.Size.detail, icon: "pin.fill") {
                    pinning = true
                }
                .appTooltip("Sessions will see it the next time they check the board.")
                GlyphButton(icon: "ellipsis")
                    .appMenu { menu(board) }
                    .appTooltip("More")
                    .accessibilityLabel("More board actions")
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand()
    }

    // Who the board reaches, as a button that leads to the card where that is changed.
    private func reachPill(_ board: MessageBoard) -> some View {
        Button { show("members") } label: {
            HStack(spacing: Space.sm) {
                HStack(spacing: -Space.xs) {
                    ForEach(board.places.prefix(4), id: \.self) { placeID in
                        PlaceTile(placeID: placeID, side: BoardMetrics.rowTile)
                    }
                }
                RollingText(MessageBoardWords.reach(board, ownerName: boards.ownerName(of: board)),
                            font: Typography.detail)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.md)
            .cardSurface(cornerRadius: Radius.control)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            .motion(Motion.control, value: board.places)
        }
        .buttonStyle(.plain)
        .hoverLift(amount: Motion.smallLift)
        .appTooltip(MessageBoardWords.list(board.places.compactMap(boards.name(of:))))
        .accessibilityLabel("\(MessageBoardWords.reach(board, ownerName: boards.ownerName(of: board))). Show who uses this board")
    }

    private func menu(_ board: MessageBoard) -> [MenuEntry] {
        [
            .item("Copy the prompt", icon: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(board.prompt, forType: .string)
                note.show("Prompt copied.", icon: "doc.on.doc")
            },
            .item("Rename", icon: "pencil") { renames += 1 },
            .item("Clear activity", icon: "trash", disabled: board.events.isEmpty) {
                boards.clearActivity(of: board.id)
                note.show("Activity cleared. Your pinned notes are still there.", icon: "trash")
            },
            .separator,
            .item("Delete board…", kind: .destructive, icon: "trash") {
                BoardRail.askDelete(board, boards: boards, store: store, dialogs: dialogs)
            }
        ]
    }

    private func show(_ card: String) {
        reveal = card
        reveals += 1
    }

    // MARK: - Status band

    private func band(_ board: MessageBoard) -> some View {
        let standing = board.standing(now: now)
        let jobs = board.jobsToday(now: now)
        let overlaps = board.overlapsToday(now: now)
        let longest = board.longestWaitToday(now: now)
        return HStack(spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                switch standing {
                case .inUse, .stuck:
                    if standing == .stuck {
                        Circle().fill(Theme.attention).frame(width: Space.sm, height: Space.sm)
                    } else {
                        RunningDot()
                    }
                    Text("In use for")
                    if let lead = board.lead {
                        TickingReading(since: lead.startedAt,
                                       reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                            Text($0).font(Typography.data.weight(.semibold))
                        }
                    }
                    if standing == .stuck { Text("much longer than usual") }
                case .free, .paused:
                    Circle().fill(Theme.dotOff).frame(width: Space.sm, height: Space.sm)
                    Text(standing == .paused ? "Paused" : "Free").fontWeight(.semibold)
                }
            }
            .foregroundStyle(standing == .stuck ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.primary))
            .accessibilityElement(children: .combine)
            StatusRule()
            count(board.waiting.count, "waiting", "waiting")
            StatusRule()
            count(jobs, "job today", "jobs today")
            StatusRule()
            count(overlaps, "overlap", "overlaps")
                .appTooltip("How many times two jobs ran at the same time today")
            StatusRule()
            if longest >= 1 {
                HStack(spacing: Space.xs) {
                    Text("Longest wait").foregroundStyle(.secondary)
                    Text(MessageBoardWords.span(longest)).font(Typography.data.weight(.semibold))
                        .contentTransition(.numericText())
                }
            } else {
                Text("No waits today").foregroundStyle(.secondary)
            }

            Spacer(minLength: Space.lg)

            Label("New sessions know about this board", systemImage: "megaphone")
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .font(Typography.detail)
        .lineLimit(1)
        .motion(Motion.control, value: standing)
        .motion(Motion.control, value: board.waiting.count)
        .motion(Motion.control, value: jobs)
        .statusBand(padding: Space.xxxl)
    }

    private func count(_ value: Int, _ one: String, _ many: String) -> some View {
        HStack(spacing: Space.xs) {
            Text(verbatim: "\(value)")
                .font(Typography.data.weight(.semibold))
                .contentTransition(.numericText())
            Text(value == 1 ? one : many).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Main column

    @ViewBuilder
    private func main(_ board: MessageBoard) -> some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            if board.isUntouched {
                empty(board)
                BoardNotes(board: board, note: note, pinning: $pinning, showsEmptyHint: false)
            } else {
                BoardQueueCard(board: board, now: now, note: note)
                    .arrivesInTurn(0)

                SectionRule(title: "LAST HOUR") { chartKey }
                    .arrivesInTurn(1)
                lanes(board)
                    .arrivesInTurn(2)

                BoardNotes(board: board, note: note, pinning: $pinning, showsEmptyHint: true)
                    .arrivesInTurn(3)

                BoardActivity(board: board, now: now, lit: lit)
                    .arrivesInTurn(4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.reveal, value: board.isUntouched)
    }

    private func empty(_ board: MessageBoard) -> some View {
        let places = MessageBoardWords.list(board.places.compactMap(boards.name(of:)))
        return VStack(spacing: Space.lg) {
            BoardTile(side: BoardMetrics.emptyTile, tint: boards.tint(of: board, in: store))
            Text("Nothing here yet")
                .font(Typography.display)
                .accessibilityAddTraits(.isHeader)
            Text(places.isEmpty
                 ? "No project uses this board yet. Add one, and its new sessions will hear about the board when they start."
                 : "New sessions in \(places) will hear about this board when they start. The first one to ask goes ahead, and the others wait.")
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.md) {
                ActionButton(title: "Pin a note", tone: .green, icon: "pin.fill") { pinning = true }
                ActionButton(title: "See the prompt", tone: .outlined) { show("prompt") }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxxl * 2)
        .transition(.fadeIn)
    }

    private var chartKey: some View {
        HStack(spacing: Space.lg) {
            keyMark("Running", Theme.board, height: BoardMetrics.rib)
            keyMark("Waiting", Theme.board.opacity(0.3), height: BoardMetrics.track)
            keyMark("Failed", Theme.deletion, height: BoardMetrics.rib)
        }
        .accessibilityHidden(true)
    }

    private func keyMark(_ word: String, _ colour: Color, height: CGFloat) -> some View {
        HStack(spacing: Space.xs) {
            RoundedRectangle(cornerRadius: Radius.tag / 2)
                .fill(colour)
                .frame(width: Space.lg, height: height)
            Text(word).font(Typography.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func lanes(_ board: MessageBoard) -> some View {
        let hour = BoardHour(board, now: now, boards: boards, store: store)
        if hour.lanes.isEmpty {
            Text("Nothing ran in the last hour.")
                .font(Typography.detail)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
        } else {
            let actors = Dictionary(uniqueKeysWithValues: hour.lanes.map { ($0.id, $0.actor) })
            HourLanes(lanes: hour.lanes.map {
                          HourLane(id: $0.id, name: boards.name(of: $0.actor, in: store), spans: $0.spans)
                      },
                      window: hour.window, lit: $lit,
                      onOpen: { id in
                          if store.session(id) != nil { store.selectSession(id) }
                      }) { lane in
                HStack(spacing: Space.md) {
                    if let actor = actors[lane.id] { ActorTile(actor: actor, side: BoardMetrics.rowTile) }
                    Text(lane.name)
                        .font(Typography.detail)
                        .lineLimit(1)
                }
                .padding(.horizontal, Space.xs)
            }
        }
    }
}

// MARK: - Notes

// The pinned notes, newest first, with the box that pins a new one.
struct BoardNotes: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let note: TransientNote
    @Binding var pinning: Bool
    // A board nobody has used yet says so once, above this list.
    let showsEmptyHint: Bool

    @State private var draft = ""
    @State private var refusals = 0
    @FocusState private var focused: Bool

    private var notes: [MessageBoard.Note] { board.notes.sorted { $0.date > $1.date } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if showsEmptyHint || !notes.isEmpty {
                SectionRule(title: "PINNED") {
                    if !notes.isEmpty {
                        Text(verbatim: "\(notes.count)")
                            .font(Typography.data)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
            }
            if pinning {
                pinBox
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
            ForEach(notes) { pinned in
                NoteRow(pinned: pinned, name: boards.name(of: pinned.by, in: store)) { unpin(pinned) }
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
            if notes.isEmpty, showsEmptyHint, !pinning {
                Text("No notes yet. Pin one when every session should know something, like “don't touch the database until 3”.")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            }
        }
        .motion(pinning ? Motion.reveal : Motion.leave, value: pinning)
        .motion(Motion.reveal, value: notes.map(\.number))
        .onChange(of: pinning) { _, open in
            if open { focused = true } else { draft = "" }
        }
    }

    private var pinBox: some View {
        HStack(spacing: Space.md) {
            PersonTile(side: BoardMetrics.tile)
            TextField("Write a note for every session on this board", text: $draft)
                .textFieldStyle(.plain)
                .font(Typography.body)
                .focused($focused)
                .onSubmit(pin)
                .onExitCommand { pinning = false }
                .onChange(of: draft) { _, text in
                    if text.count > MessageBoard.noteLimit { draft = String(text.prefix(MessageBoard.noteLimit)) }
                }
                .accessibilityLabel("Note")
            ActionButton(title: "Cancel", tone: .outlined, height: ControlHeight.sm,
                         size: Typography.Size.caption) { pinning = false }
            ActionButton(title: "Pin it", tone: .green, height: ControlHeight.sm,
                         size: Typography.Size.caption, action: pin)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .fieldSurface()
        .shakes(refusals)
    }

    private func pin() {
        guard !draft.isBlank else {
            withAnimation(reduceMotion ? nil : Motion.shake) { refusals += 1 }
            focused = true
            return
        }
        switch boards.pin(draft, on: board.id) {
        case .success:
            pinning = false
            note.show("Pinned. Sessions will see it the next time they check \(board.name).", icon: "pin.fill")
        case .failure(let failure):
            note.show(failure.message, icon: "exclamationmark.triangle")
        }
    }

    private func unpin(_ pinned: MessageBoard.Note) {
        guard let gone = boards.unpin(pinned.number, on: board.id) else { return }
        note.show("Note #\(gone.number) unpinned.", icon: "pin.slash",
                  action: HeaderNote.Action(title: "Undo") { [boards, note] in
                      boards.restore(gone, on: board.id)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }
}

private struct NoteRow: View {
    let pinned: MessageBoard.Note
    let name: String
    let onUnpin: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            ActorTile(actor: pinned.by, side: BoardMetrics.rowTile)
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.md) {
                    Text(name)
                        .font(Typography.label)
                        .lineLimit(1)
                    Text(pinned.date, format: .dateTime.hour().minute())
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                    Text(verbatim: "#\(pinned.number)")
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                }
                Text(pinned.text)
                    .font(Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: Space.md)
            GlyphButton(icon: "pin.slash", side: ControlHeight.sm, action: onUnpin)
                .appTooltip("Unpin")
                .accessibilityLabel("Unpin note \(pinned.number)")
                .opacity(hovering ? 1 : 0.45)
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
    }
}

// MARK: - Activity

// What happened on the board today, newest first.
struct BoardActivity: View {
    enum Filter: String, CaseIterable {
        case all = "All", jobs = "Jobs", notes = "Notes"
    }

    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let board: MessageBoard
    let now: Date
    // The run a bar on the chart is pointing at, whose rows light up here.
    let lit: UUID?

    @State private var filter = Filter.all

    private var events: [MessageBoard.Event] {
        board.eventsToday(now: now)
            .filter { event in
                switch filter {
                case .all: true
                case .jobs: event.kind == .job
                case .notes: event.kind == .note
                }
            }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            SectionRule(title: "ACTIVITY") {
                Text("Today").font(Typography.caption).foregroundStyle(.tertiary)
                HStack(spacing: Space.xs) {
                    ForEach(Filter.allCases, id: \.self) { choice in
                        ChoicePill(title: choice.rawValue, selected: filter == choice,
                                   height: ControlHeight.sm) { filter = choice }
                    }
                }
            }
            let rows = events
            if rows.isEmpty {
                Text("Nothing here yet.")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { event in
                        row(event)
                            .transition(.fadeIn)
                    }
                }
                // A new filter is a new list, so it lifts in as one.
                .id(filter)
                .transition(.fadeIn)
                .motion(Motion.reveal, value: rows.map(\.id))
            }
        }
        .motion(Motion.reveal, value: filter)
    }

    private func row(_ event: MessageBoard.Event) -> some View {
        let isLit = lit != nil && event.run == lit
        return HStack(spacing: Space.md) {
            Text(event.date, format: .dateTime.hour().minute())
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .frame(width: ActivityMetrics.verbWidth, alignment: .leading)
            ActorTile(actor: event.by, side: BoardMetrics.rowTile)
            Text(boards.name(of: event.by, in: store))
                .font(Typography.label)
                .lineLimit(1)
                .layoutPriority(1)
            Text(event.verb)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            if let command = event.command, !command.isEmpty {
                Text(command)
                    .font(Typography.code)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.md)
            if let end = event.end, !end.isEmpty {
                Text(end)
                    .font(Typography.detail)
                    .foregroundStyle(event.failed ? AnyShapeStyle(Theme.deletionText) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            if let duration = event.duration {
                Text(MessageBoardWords.span(duration))
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, Space.sm)
        .frame(height: ControlHeight.lg)
        .background(RoundedRectangle(cornerRadius: Radius.inset)
            .fill(Theme.board.opacity(isLit ? 0.14 : 0)))
        .motion(Motion.hover, value: isLit)
        .accessibilityElement(children: .combine)
    }
}
