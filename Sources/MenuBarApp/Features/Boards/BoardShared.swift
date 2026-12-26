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

// The questions a board asks before the person changes its queue by hand, and the note
// each answer leaves. They live in one place so the board page, the peek and a session's
// own ribbon ask in the same words.
@MainActor
struct BoardActions {
    let boards: MessageBoardStore
    let store: ProjectStore
    let dialogs: DialogPresenter
    var note: TransientNote?

    private func subject(of actor: MessageBoard.Actor) -> Dialog.Impact.Subject? {
        guard let placeID = actor.placeID, let name = boards.name(of: placeID) else { return nil }
        return Dialog.Impact.Subject(name: name, kind: store.workspace(placeID) != nil ? .workspace : .project)
    }

    func askStartNow(_ waiter: MessageBoard.Waiter, on board: MessageBoard) {
        guard let sessionID = waiter.sessionID else { return }
        let name = boards.name(of: waiter.by, in: store)
        var rows = [Dialog.Impact.Row(title: "\(name) starts now", detail: "", icon: "arrow.right")]
        for job in board.running {
            rows.append(Dialog.Impact.Row(title: "\(boards.name(of: job.by, in: store)) keeps running",
                                          detail: "", kept: true))
        }
        dialogs.show(.impact("Start \(name) now?",
                             message: waiter.command.isEmpty
                                 ? "It will skip the queue and start right away."
                                 : "It will skip the queue and run \(waiter.command) right away.",
                             subject: subject(of: waiter.by),
                             rows: rows,
                             warning: board.running.isEmpty
                                 ? nil
                                 : "Both jobs will run at the same time, so they may be slow or flaky.",
                             action: "Start now", kind: .primary) {
            boards.startNow(sessionID, on: board.id)
            note?.show("\(name) started without waiting.", icon: "play.fill")
        })
    }

    func askFree(_ job: MessageBoard.Job, on board: MessageBoard) {
        let name = boards.name(of: job.by, in: store)
        let next = board.paused ? nil : board.waiting.first
        var rows = [
            Dialog.Impact.Row(title: "\(name) loses its spot on \(board.name)", detail: ""),
            Dialog.Impact.Row(title: job.command.isEmpty ? "Its job keeps running" : "\(job.command) keeps running",
                              detail: "", kept: true)
        ]
        if let next {
            rows.append(Dialog.Impact.Row(title: "\(boards.name(of: next.by, in: store)) starts right away",
                                          detail: "", icon: "arrow.right"))
        }
        dialogs.show(.impact("Free \(board.name) now?",
                             message: "\(name) keeps running. This only lets the next session start.",
                             subject: subject(of: job.by),
                             rows: rows,
                             warning: next == nil
                                 ? nil
                                 : "Both jobs will run at the same time until the first one finishes.",
                             action: "Free it now", kind: .primary) {
            boards.freeNow(job.id, on: board.id)
        })
    }

    func stopWaiting(_ sessionID: UUID, on board: MessageBoard) {
        boards.stopWaiting(sessionID, on: board.id)
        note?.show("No longer waiting for \(board.name).", icon: "xmark")
    }

    func setPaused(_ paused: Bool, on board: MessageBoard) {
        boards.setPaused(paused, for: board.id)
        if paused {
            note?.show("Queue paused. The job that's running can still finish.", icon: "pause.fill",
                       action: HeaderNote.Action(title: "Undo") { [boards, note] in
                           boards.setPaused(false, for: board.id)
                           note?.dismiss()
                       })
        } else {
            note?.show("Queue resumed.", icon: "play.fill")
        }
    }
}

// A board in a small panel: who is running, who is waiting, the newest notes and a way
// to the board's page. The sidebar strip opens it over any board; a session's dock opens
// it over the board that session is on, with that session's own way out of the queue.
struct BoardPeek: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State var boardID: UUID
    // The session the panel was opened from, when it was opened from one.
    var me: UUID?
    var note: TransientNote?
    let onClose: () -> Void

    private var actions: BoardActions {
        BoardActions(boards: boards, store: store, dialogs: dialogs, note: note)
    }

    var body: some View {
        if let board = boards.board(boardID) {
            VStack(alignment: .leading, spacing: Space.lg) {
                head(board)
                VStack(spacing: Space.xxs) {
                    ForEach(board.running) { job in runningRow(job, on: board) }
                    ForEach(Array(board.waiting.enumerated()), id: \.element.id) { index, waiter in
                        waitingRow(waiter, place: index + 1)
                    }
                    if board.isIdle {
                        Label(board.paused ? "Paused. Nothing is running." : "Free. Nothing is running.",
                              systemImage: board.paused ? "pause.fill" : "checkmark")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
                    }
                }
                .motion(Motion.control, value: board.waiting.map(\.id))
                .motion(Motion.control, value: board.running.map(\.id))
                if !board.notes.isEmpty { notes(board) }
                if me == nil { others(board) }
                foot(board)
            }
            .padding(Space.xl)
            .frame(width: BoardMetrics.peekWidth, alignment: .leading)
            .cardSurface(cornerRadius: Radius.floating)
            .elevation(.floating)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Message board, \(board.name)")
        }
    }

    private func head(_ board: MessageBoard) -> some View {
        HStack(spacing: Space.md) {
            BoardTile(side: BoardMetrics.headerTile, tint: boards.tint(of: board, in: store))
            Text(board.name)
                .font(Typography.title)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: Space.md)
            BoardStateChip(standing: board.standing(now: .now), since: board.lead?.startedAt)
        }
    }

    private func runningRow(_ job: MessageBoard.Job, on board: MessageBoard) -> some View {
        row(mark: {
                if board.isStuck(job, now: .now) {
                    Circle().fill(Theme.attention).frame(width: Space.sm, height: Space.sm)
                } else {
                    RunningDot()
                }
            },
            actor: job.by, command: job.command, since: job.startedAt, dim: false)
            .padding(Space.sm)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(boards.tint(of: job.by, in: store).colour.opacity(0.1)))
    }

    private func waitingRow(_ waiter: MessageBoard.Waiter, place: Int) -> some View {
        row(mark: { QueueMark(place: place) },
            actor: waiter.by, command: waiter.command, since: waiter.since, dim: true,
            mine: me != nil && waiter.sessionID == me)
            .padding(Space.sm)
            .transition(.unfold(reduceMotion: reduceMotion))
    }

    private func row<Mark: View>(@ViewBuilder mark: () -> Mark, actor: MessageBoard.Actor, command: String,
                                 since: Date, dim: Bool, mine: Bool = false) -> some View {
        HStack(spacing: Space.md) {
            mark().frame(width: BoardMetrics.mark)
            ActorTile(actor: actor, side: BoardMetrics.rowTile)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(boards.name(of: actor, in: store))
                    .font(Typography.label)
                    .lineLimit(1)
                Text(([mine ? "This session" : nil, boards.placeName(of: actor),
                       command.isEmpty ? nil : command] as [String?])
                    .compactMap { $0 }.joined(separator: ", "))
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.md)
            TickingReading(since: since, reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                Text($0)
                    .font(Typography.data)
                    .foregroundStyle(dim ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func notes(_ board: MessageBoard) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("PINNED").capsText().foregroundStyle(.tertiary)
            ForEach(board.notes.sorted { $0.date > $1.date }.prefix(2)) { pinned in
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(pinned.text)
                        .font(Typography.detail)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(boards.name(of: pinned.by, in: store)), \(pinned.date.formatted(date: .omitted, time: .shortened))")
                        .font(Typography.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fieldSurface()
            }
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
                    Button { boardID = other.id } label: {
                        HStack(spacing: Space.md) {
                            BoardTile(side: BoardMetrics.rowTile, tint: boards.tint(of: other, in: store))
                            Text(other.name)
                                .font(Typography.detail)
                                .lineLimit(1)
                            Spacer(minLength: Space.md)
                            Text(summary(of: other))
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
                    .accessibilityLabel("Show \(other.name), \(summary(of: other))")
                }
            }
            .motion(Motion.reveal, value: boardID)
        }
    }

    private func summary(of board: MessageBoard) -> String {
        if let lead = board.lead {
            return "in use \(MessageBoardWords.span(Date.now.timeIntervalSince(lead.startedAt)))"
        }
        if !board.waiting.isEmpty { return "\(board.waiting.count) waiting" }
        if !board.notes.isEmpty { return board.notes.count == 1 ? "1 note" : "\(board.notes.count) notes" }
        return "free"
    }

    private func foot(_ board: MessageBoard) -> some View {
        HStack(spacing: Space.md) {
            if let me, let waiter = board.waiting.first(where: { $0.sessionID == me }) {
                ActionButton(title: "Start now", tone: .outlined, height: ControlHeight.sm,
                             size: Typography.Size.caption) {
                    onClose()
                    actions.askStartNow(waiter, on: board)
                }
                InlineLink(title: "Stop waiting", size: Typography.Size.detail) {
                    onClose()
                    actions.stopWaiting(me, on: board)
                }
            } else if !board.isIdle || board.paused {
                InlineLink(title: board.paused ? "Resume queue" : "Pause queue", size: Typography.Size.detail) {
                    actions.setPaused(!board.paused, on: board)
                }
            }
            Spacer(minLength: Space.md)
            InlineLink(title: "Open the board", size: Typography.Size.detail, icon: "arrow.right") {
                onClose()
                store.selectBoard(board.id)
            }
        }
    }
}

// A board's last hour, sorted into one lane for each session that used it.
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

        func add(_ span: HourSpan, for actor: MessageBoard.Actor, fallback: UUID) {
            let id = actor.sessionID ?? fallback
            if let index = lanes.firstIndex(where: { $0.id == id }) {
                lanes[index].spans.append(span)
            } else {
                lanes.append(Lane(id: id, actor: actor, spans: [span]))
            }
        }

        func wait(before start: Date, lasting waited: TimeInterval, key: UUID, by actor: MessageBoard.Actor) {
            guard waited >= 1 else { return }
            add(HourSpan(id: "wait-\(key)", key: key, from: start.addingTimeInterval(-waited), to: start,
                         kind: .waited, tint: boards.tint(of: actor, in: store)),
                for: actor, fallback: key)
        }

        for run in board.runs(since: window.start).sorted(by: { $0.startedAt < $1.startedAt }) {
            wait(before: run.startedAt, lasting: run.waited, key: run.id, by: run.by)
            var tip = "\(run.startedAt.formatted(clock)) to \(run.endedAt.formatted(clock)). Ran for \(MessageBoardWords.span(run.duration))"
            if run.waited >= 1 { tip += " after waiting \(MessageBoardWords.span(run.waited))" }
            tip += "."
            if let said = run.said { tip += " \(said)." }
            add(HourSpan(id: "run-\(run.id)", key: run.id, from: run.startedAt, to: run.endedAt,
                         kind: run.failed ? .failed : .ran, tint: boards.tint(of: run.by, in: store), tip: tip),
                for: run.by, fallback: run.id)
        }
        for job in board.running {
            wait(before: job.startedAt, lasting: job.waited, key: job.id, by: job.by)
            add(HourSpan(id: "run-\(job.id)", key: job.id, from: job.startedAt,
                         tint: boards.tint(of: job.by, in: store),
                         tip: "Running since \(job.startedAt.formatted(clock))"),
                for: job.by, fallback: job.id)
        }
        for waiter in board.waiting {
            add(HourSpan(id: "wait-\(waiter.id)", key: waiter.id, from: waiter.since, kind: .waited,
                         tint: boards.tint(of: waiter.by, in: store)),
                for: waiter.by, fallback: waiter.id)
        }
    }
}
