import SwiftUI
import StationCore

// The queue itself: what is running now on one side, who is waiting on the other.
struct BoardQueueCard: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let now: Date
    let note: TransientNote

    // Moved on only when the person made the queue move, so a job that finished on its
    // own lands quietly.
    @State private var landings = 0

    private var actions: BoardActions {
        BoardActions(boards: boards, store: store, dialogs: dialogs, note: note)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            if board.isIdle {
                freeLine
                    .transition(.fadeIn)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: Space.xxl) {
                        runningColumn.frame(minWidth: BoardMetrics.plateHeight * 2, maxWidth: .infinity, alignment: .leading)
                        waitingColumn.frame(minWidth: BoardMetrics.plateHeight * 1.5, maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: Space.xl) {
                        runningColumn
                        waitingColumn
                    }
                }
                .transition(.fadeIn)
            }
            if board.paused {
                pausedStrip
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
        .motion(Motion.control, value: board.running.map(\.id))
        .motion(Motion.control, value: board.waiting.map(\.id))
        .motion(Motion.reveal, value: board.paused)
        .motion(Motion.reveal, value: board.isIdle)
        .onChange(of: boards.moves[board.id]) { _, move in
            if move?.byPerson == true, move?.started.isEmpty == false { landings += 1 }
        }
    }

    // MARK: - Free

    private var freeLine: some View {
        let last = board.history.max { $0.endedAt < $1.endedAt }
        return HStack(alignment: .top, spacing: Space.lg) {
            Image(systemName: "checkmark")
                .font(Typography.label)
                .foregroundStyle(Theme.dotOnText)
                .frame(width: ControlHeight.lg, height: ControlHeight.lg)
                .background(Circle().fill(Theme.dotOn.opacity(0.14)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("\(board.name) is free")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text((board.paused
                      ? "The queue is paused, so new jobs will wait."
                      : "Nothing is running, so the next session can start right away.")
                     + (last.map {
                         " Last used by \(boards.name(of: $0.by, in: store)), until \($0.endedAt.formatted(date: .omitted, time: .shortened))."
                     } ?? ""))
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Running now

    private var runningColumn: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                if board.running.isEmpty {
                    Text("NOTHING RUNNING").capsText().foregroundStyle(.secondary)
                } else {
                    if board.standing(now: now) == .stuck {
                        Circle().fill(Theme.attention).frame(width: Space.sm, height: Space.sm)
                    } else {
                        RunningDot()
                    }
                    Text("RUNNING NOW").capsText().foregroundStyle(.secondary)
                }
                Spacer(minLength: Space.md)
                RollingText(MessageBoardWords.rule(board.jobsAtOnce), font: Typography.caption)
                    .foregroundStyle(.tertiary)
            }
            if board.running.isEmpty {
                slot(icon: "pause.fill",
                     text: board.waiting.first.map {
                         "Nothing is running. Resume the queue to let \(boards.name(of: $0.by, in: store)) start."
                     } ?? "Nothing is running.")
                    .frame(minHeight: BoardMetrics.plateHeight)
            } else {
                ForEach(board.running) { job in
                    BoardPlate(board: board, job: job, now: now, landings: landings) {
                        actions.askFree(job, on: board)
                    }
                    .transition(.land(reduceMotion: reduceMotion))
                }
            }
        }
    }

    // MARK: - Waiting

    private var waitingColumn: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Text("WAITING").capsText().foregroundStyle(.secondary)
                Text(verbatim: "\(board.waiting.count)")
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
            }
            if board.waiting.isEmpty {
                slot(icon: "checkmark", text: "Nobody is waiting.")
            } else {
                VStack(spacing: Space.xxs) {
                    ForEach(Array(board.waiting.enumerated()), id: \.element.id) { index, waiter in
                        QueueRow(waiter: waiter, place: index + 1,
                                 name: boards.name(of: waiter.by, in: store),
                                 placeName: boards.placeName(of: waiter.by)) {
                            if index == 0 {
                                actions.askStartNow(waiter, on: board)
                            } else if let sessionID = waiter.sessionID {
                                boards.moveToFront(sessionID, on: board.id)
                            }
                        }
                        .transition(.unfold(reduceMotion: reduceMotion))
                    }
                }
                HStack(spacing: Space.sm) {
                    Image(systemName: "clock")
                    RollingText(MessageBoardWords.eta(board, now: now), font: Typography.caption)
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func slot(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(Typography.detail)
            .foregroundStyle(.tertiary)
            .padding(Space.lg)
            .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }

    private var pausedStrip: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "pause.fill")
            Text(board.running.isEmpty
                 ? "Queue paused. Nothing will start until you resume it."
                 : "Queue paused. This job can finish, but nothing else will start.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.md)
            ActionButton(title: "Resume queue", tone: .green, height: ControlHeight.sm,
                         size: Typography.Size.caption) {
                actions.setPaused(false, on: board)
            }
        }
        .font(Typography.detail)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .fieldSurface()
    }
}

// One job that is running: who it is, what it runs, how long it has been going and how
// that compares with the times before. Freeing it only gives its spot away.
private struct BoardPlate: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let board: MessageBoard
    let job: MessageBoard.Job
    let now: Date
    let landings: Int
    let onFree: () -> Void

    private var session: ChatSession? { job.sessionID.flatMap(store.session) }
    private var tint: Theme.ProjectTint { boards.tint(of: job.by, in: store) }
    private var stuck: Bool { board.isStuck(job, now: now) }
    private var elapsed: TimeInterval { now.timeIntervalSince(job.startedAt) }
    private var usual: TimeInterval? { board.usualDuration(of: job.command) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            who
            if !job.command.isEmpty {
                HStack(spacing: Space.sm) {
                    Text("$").foregroundStyle(.tertiary)
                    Text(job.command)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .font(Typography.code)
                .padding(.horizontal, Space.md)
                .frame(maxWidth: .infinity, minHeight: ControlHeight.md, alignment: .leading)
                .fieldSurface(cornerRadius: Radius.inset)
            }
            clock
            if stuck { warning }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card)
            .fill((stuck ? Theme.attention : tint.colour).opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card)
            .strokeBorder((stuck ? Theme.attention : tint.colour).opacity(0.3)))
        .landingRings(landings == 0 ? nil : landings, colour: tint.colour, cornerRadius: Radius.card,
                      reach: 1.2, single: true)
        .washes(on: landings, colour: tint.colour, strength: 0.2, cornerRadius: Radius.card, outset: 0,
                active: landings > 0)
        .motion(Motion.control, value: stuck)
    }

    private var who: some View {
        HStack(alignment: .top, spacing: Space.md) {
            ActorTile(actor: job.by, side: BoardMetrics.headerTile)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(boards.name(of: job.by, in: store))
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.sm) {
                    if let session {
                        RoundedRectangle(cornerRadius: Radius.tag / 2)
                            .fill(session.agent.tint)
                            .frame(width: Space.md, height: Space.md)
                    }
                    Text(([session?.agent.title, boards.placeName(of: job.by), session?.worktreeBranch]
                          as [String?]).compactMap { $0 }.joined(separator: " · "))
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: Space.md)
            if let session {
                InlineLink(title: "Open", size: Typography.Size.detail, icon: "chevron.right") {
                    store.selectSession(session.id)
                }
                .accessibilityLabel("Open \(session.title)")
            }
        }
    }

    private var clock: some View {
        HStack(alignment: .bottom, spacing: Space.xl) {
            TickingReading(since: job.startedAt, reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                Text($0)
                    .font(.mono(BoardMetrics.figure, .medium))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(stuck ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.primary))
            }
            .accessibilityLabel("Running for \(MessageBoardWords.spanWords(elapsed))")
            if let usual {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("usually takes about \(MessageBoardWords.spanWords(usual))")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Meter(fraction: elapsed / (usual / BoardMetrics.usualShare),
                          colour: stuck || elapsed > usual ? Theme.attention : tint.colour,
                          height: BoardMetrics.track)
                        .frame(width: BoardMetrics.meterWidth)
                        .motion(Motion.draw, value: now)
                }
                .padding(.bottom, Space.sm)
                .appTooltip("Based on how long this command took before")
            }
            Spacer(minLength: Space.md)
            ActionButton(title: "Free it now", tone: .outlined, size: Typography.Size.detail, action: onFree)
                .appTooltip("Lets the next session start. It doesn't stop this job.")
                .padding(.bottom, Space.xs)
        }
    }

    private var warning: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text((usual.map { "This is taking \(MessageBoardWords.spanWords(max(0, elapsed - $0))) longer than usual." }
                  ?? "This has been running for more than \(board.warnAfterMinutes) min.")
                 + " It might be stuck. Check the session, or free it so the next one can start.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typography.detail)
        .foregroundStyle(Theme.warningText)
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.warningBackground))
        .transition(.fadeIn)
    }
}

// One session in the queue. Its action stays in the row so the keyboard can reach it,
// and gains its outline while the row is pointed at.
private struct QueueRow: View {
    let waiter: MessageBoard.Waiter
    let place: Int
    let name: String
    let placeName: String?
    let act: () -> Void

    @State private var hovering = false

    private var action: String { place == 1 ? "Start now" : "Move to front" }

    var body: some View {
        HStack(spacing: Space.md) {
            QueueMark(place: place)
            ActorTile(actor: waiter.by, side: BoardMetrics.tile)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(name)
                    .font(Typography.label)
                    .lineLimit(1)
                HStack(spacing: Space.xs) {
                    if let placeName {
                        Text(placeName).lineLimit(1)
                        Text("·")
                    }
                    Text("waiting")
                    TickingReading(since: waiter.since,
                                   reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                        Text($0).font(Typography.data)
                    }
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.md)
            ActionButton(title: action, tone: .quiet(outlined: hovering), height: ControlHeight.sm,
                         size: Typography.Size.caption, action: act)
                .accessibilityLabel("\(action), \(name)")
        }
        .padding(.horizontal, Space.sm)
        .frame(minHeight: ControlHeight.xl + Space.md)
        .hoverFill(cornerRadius: Radius.control)
        .onPointerHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }
}
