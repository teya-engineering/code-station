import SwiftUI
import StationCore

private enum BoardHomeMetrics {
    // Tall enough for a board with a job running, so a quiet board beside it in the same
    // row does not end short.
    static let cardHeight: CGFloat = 188
    static let cardWidth = BoardMetrics.peekWidth
    static let plateTile = ControlHeight.lg
    static let seal = ControlHeight.xl
    static let waitingShown = 3
}

// Every message board on Home, the busy ones first: who is running, who is waiting, and
// the newest note, so the queue can be read without opening a board.
struct BoardHomeSection: View {
    @Environment(MessageBoardStore.self) private var boards
    // Opens the New shared board dialog. The button is left out where there is none.
    var onNewBoard: (() -> Void)?

    var body: some View {
        let shown = boards.busyBoards + boards.boards.filter(\.isIdle)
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

    private var newestNote: MessageBoard.Note? { board.notes.max { $0.date < $1.date } }

    var body: some View {
        let now = Date.now
        let shape = RoundedRectangle(cornerRadius: Radius.floating)
        Button { store.selectBoard(board.id) } label: {
            VStack(alignment: .leading, spacing: Space.lg) {
                head(now)
                if let job = board.lead {
                    plate(job)
                } else if let note = newestNote {
                    quote(note)
                } else {
                    free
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
            BoardStateChip(standing: board.standing(now: now), since: board.lead?.startedAt)
        }
    }

    // The job that is running: whose it is, what it runs and for how long.
    private func plate(_ job: MessageBoard.Job) -> some View {
        let tint = boards.tint(of: job.by, in: store)
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        let detail = ([boards.placeName(of: job.by), job.command.isEmpty ? nil : job.command] as [String?])
            .compactMap { $0 }.joined(separator: ", ")
        return HStack(spacing: Space.lg) {
            ActorTile(actor: job.by, side: BoardHomeMetrics.plateTile)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(boards.name(of: job.by, in: store))
                    .font(Typography.label)
                    .lineLimit(1)
                Text(detail)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: Space.xxs) {
                TickingReading(since: job.startedAt, reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                    Text($0)
                        .font(Typography.heading)
                        .monospacedDigit()
                }
                if let usual = board.usualDuration(of: job.command) {
                    Text("usually \(MessageBoardWords.spanWords(usual))")
                        .font(Typography.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(shape.fill(tint.colour.opacity(0.07)))
        .overlay(shape.stroke(tint.colour.opacity(0.2)))
    }

    private var free: some View {
        let tone = board.paused ? Theme.secondaryText : Theme.dotOnText
        return HStack(spacing: Space.lg) {
            Image(systemName: board.paused ? "pause.fill" : "checkmark")
                .font(.system(size: Typography.Size.wordmark, weight: .medium))
                .foregroundStyle(tone)
                .frame(width: BoardHomeMetrics.seal, height: BoardHomeMetrics.seal)
                .background(Circle().fill(tone.opacity(0.12)))
                .overlay(Circle().stroke(tone.opacity(0.3)))
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(board.paused ? "Paused" : "Free")
                    .font(Typography.title)
                Text(lastUsed)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var lastUsed: String {
        guard let last = board.history.max(by: { $0.endedAt < $1.endedAt }) else { return "Nothing has used it yet" }
        return "Last used at \(last.endedAt.formatted(date: .omitted, time: .shortened)) by \(boards.name(of: last.by, in: store))"
    }

    private func quote(_ note: MessageBoard.Note) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(note.text)
                .font(Typography.detail)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(boards.name(of: note.by, in: store)), \(note.date.formatted(date: .omitted, time: .shortened))")
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.sunken))
        .overlay(alignment: .leading) {
            Capsule()
                .fill(boards.tint(of: note.by, in: store).colour)
                .frame(width: Space.xxs)
                .padding(.vertical, Space.md)
        }
    }

    // The last hour is left out when nothing ran in it, since an empty track says nothing.
    @ViewBuilder
    private func hour(_ now: Date) -> some View {
        let hour = BoardHour(board, now: now, boards: boards, store: store)
        if hour.spans.contains(where: { $0.kind != .waited }) {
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

    private func foot(_ now: Date) -> some View {
        HStack(spacing: Space.md) {
            if !board.waiting.isEmpty {
                HStack(spacing: Space.sm) {
                    HStack(spacing: -Space.xs) {
                        ForEach(board.waiting.prefix(BoardHomeMetrics.waitingShown)) { waiter in
                            ActorTile(actor: waiter.by, side: BoardMetrics.rowTile)
                        }
                    }
                    Text("\(board.waiting.count) waiting")
                }
            }
            if !board.waiting.isEmpty && !board.notes.isEmpty {
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: 1, height: Space.lg)
            }
            if !board.notes.isEmpty {
                HStack(spacing: Space.xs) {
                    Image(systemName: "pin")
                        .font(.system(size: Typography.Size.caption))
                    Text(counted(board.notes.count, "note"))
                }
            }
            Spacer(minLength: Space.md)
            Text(jobsLine(now))
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .font(Typography.detail)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(minHeight: BoardMetrics.rowTile)
    }

    private func jobsLine(_ now: Date) -> String {
        let jobs = board.jobsToday(now: now)
        guard jobs > 0 else { return "No jobs today" }
        let line = "\(counted(jobs, "job")) today"
        return jobs > 1 && board.overlapsToday(now: now) == 0 ? line + ", none at the same time" : line
    }

    private func spoken(_ now: Date) -> String {
        var parts = [board.name, reach]
        if let job = board.lead {
            let stuck = board.isStuck(job, now: now) ? ", longer than usual" : ""
            parts.append("\(boards.name(of: job.by, in: store)) is using it\(stuck)")
        } else {
            parts.append(board.paused ? "Paused" : "Free")
        }
        if !board.waiting.isEmpty { parts.append("\(board.waiting.count) waiting") }
        if !board.notes.isEmpty { parts.append(counted(board.notes.count, "note")) }
        return parts.joined(separator: ", ")
    }
}

// A board named in the middle of a sentence, as a small button that opens it.
struct BoardInlineLink: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let board: MessageBoard

    @State private var hovering = false

    var body: some View {
        let tint = boards.tint(of: board, in: store)
        let shape = RoundedRectangle(cornerRadius: Radius.inset)
        Button { store.selectBoard(board.id) } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: BoardMetrics.glyph)
                    .font(.system(size: Typography.Size.caption, weight: .medium))
                Text(board.name)
                    .font(Typography.label)
                    .lineLimit(1)
            }
            .foregroundStyle(tint.ink)
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.xs)
            .background(shape.fill(Theme.card.opacity(hovering ? 1 : 0.82)))
            .overlay(shape.stroke(tint.colour.opacity(0.34)))
            .contentShape(shape)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .accessibilityLabel("Open the board, \(board.name)")
    }
}

// Home's summary line while any working session is on a board. It reads as one sentence,
// with each board named as a link.
struct BoardBannerLine: View {
    let map: HomeWorkMap
    // What the sentence closes on, such as "You're all caught up."
    let ending: String

    private struct Mention: Identifiable {
        let board: MessageBoard
        var count: Int
        var id: UUID { board.id }
    }

    var body: some View {
        let queued = map.active.filter { $0.tone == .waiting && $0.board?.isWaiting == true }
        // Sessions using a board are already counted as working, so they are only named
        // when nothing is waiting for one.
        let named = queued.isEmpty ? map.active.filter { $0.board != nil } : queued
        let mentions = tally(named)
        let verb = queued.isEmpty ? "using" : "waiting for"
        FlowRow(spacing: 0, lineSpacing: Space.xxs) {
            ForEach(Array(mentions.enumerated()), id: \.element.id) { index, mention in
                words((index == 0 ? opening(queued: queued.count) : "") + ", \(mention.count) \(verb)")
                BoardInlineLink(board: mention.board)
                    .padding(.leading, Space.xs)
            }
            words((mentions.isEmpty ? opening(queued: queued.count) : "") + ". " + ending)
        }
        .accessibilityElement(children: .contain)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(Typography.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(height: ControlHeight.xs)
    }

    private func opening(queued: Int) -> String {
        let tasks = map.backgroundWaitCount - queued
        let working = "\(counted(map.runningCount, "session")) working"
        return tasks > 0 ? working + ", \(tasks) waiting on a task" : working
    }

    private func tally(_ sessions: [HomeLive]) -> [Mention] {
        var mentions: [Mention] = []
        for board in sessions.compactMap({ $0.board?.board }) {
            if let index = mentions.firstIndex(where: { $0.id == board.id }) {
                mentions[index].count += 1
            } else {
                mentions.append(Mention(board: board, count: 1))
            }
        }
        return mentions
    }
}

// Where a session stands on a board, on its pill on the work map. It is plain SwiftUI with
// no clock and no tooltip, because the pill it sits on swells under the pointer.
struct BoardPillChip: View {
    let standing: MessageBoardStanding

    private var words: String {
        if case .waiting(_, let place, _) = standing {
            return "\(MessageBoardWords.ordinal(place)) in queue"
        }
        return "IN USE"
    }

    var body: some View {
        let tone = standing.isWaiting ? Theme.secondaryText : Theme.dotOnText
        HStack(spacing: Space.xs) {
            Image(systemName: BoardMetrics.glyph)
                .font(.system(size: Typography.Size.micro, weight: .semibold))
            Text(words)
                .font(Typography.caps)
                .kerning(Typography.capsKerning / 2)
        }
        .foregroundStyle(tone)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, Space.sm)
        .frame(height: ControlHeight.xs)
        .background(RoundedRectangle(cornerRadius: Radius.tag).fill(tone.opacity(0.12)))
        .accessibilityHidden(true)
    }
}
