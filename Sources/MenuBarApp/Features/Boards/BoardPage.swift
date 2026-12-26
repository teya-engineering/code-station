import AppKit
import SwiftUI
import StationCore

// A message board's own page: the messages that are up, the last hour and the messages
// that came down in the last day, with the things that can be changed about the board on a rail
// beside them. The app shows what sessions posted. It never stops a job.
struct BoardPage: View {
    let boardID: UUID

    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var note = TransientNote()
    // Read again a few times a minute, so the chart and the expiry bars keep up without
    // a clock that lays the page out every second.
    @State private var now = Date()
    @State private var posting = false
    @State private var lit: Int?
    @State private var reveal: String?
    @State private var reveals = 0
    @State private var renames = 0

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
            .onChange(of: board.messages) { now = Date() }
            .onAppear {
                switch boards.takePageStart(for: boardID) {
                case .posting: posting = true
                case .renaming: renames += 1
                case nil: break
                }
            }
        } else {
            PaneMessage(icon: BoardMetrics.glyph, title: "This board is gone",
                        detail: "Open another one from Home.") {
                ActionButton(title: "Go to Home", tone: .outlined) { store.selectHome() }
            }
        }
    }

    // MARK: - Header

    private func header(_ board: MessageBoard) -> some View {
        HStack(spacing: Space.lg) {
            BoardTile(side: BoardMetrics.headerTile, tint: boards.tint(of: board, in: store))
            Group {
                if board.isMain {
                    Text(board.name)
                        .font(Typography.title)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                } else {
                    RenameableTitle(name: board.name, tooltip: "Rename \(board.name)", editRequest: renames) {
                        boards.rename(board.id, to: $0)
                    }
                }
            }
            .layoutPriority(1)
            reachPill(board)

            Spacer(minLength: Space.lg)

            HStack(spacing: Space.md) {
                ActionButton(title: "Post a message", tone: .green, size: Typography.Size.detail,
                             icon: "square.and.pencil") {
                    posting = true
                }
                .appTooltip("Sessions will see it the next time they read the board.")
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
        let places = board.places
        return Button { show("members") } label: {
            HStack(spacing: Space.sm) {
                HStack(spacing: -Space.xs) {
                    ForEach(places.prefix(4), id: \.self) { placeID in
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
            .motion(Motion.control, value: places)
        }
        .buttonStyle(.plain)
        .hoverLift(amount: Motion.smallLift)
        .appTooltip(MessageBoardWords.list(places.compactMap(boards.name(of:))))
        .accessibilityLabel("\(MessageBoardWords.reach(board, ownerName: boards.ownerName(of: board))). Show who uses this board")
    }

    private func menu(_ board: MessageBoard) -> [MenuEntry] {
        BoardActions.menu(for: board, boards: boards, store: store, dialogs: dialogs, note: note,
                          post: { posting = true }, rename: { renames += 1 })
    }

    private func show(_ card: String) {
        reveal = card
        reveals += 1
    }

    // MARK: - Status band

    private func band(_ board: MessageBoard) -> some View {
        let up = board.messages.count
        let posted = board.postedLately(now: now)
        let expired = board.expiredLately(now: now)
        let most = board.mostAtOnce(now: now)
        return HStack(spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                if up > 0 {
                    RunningDot()
                } else {
                    Circle().fill(Theme.dotOff).frame(width: Space.sm, height: Space.sm)
                }
                Text(MessageBoardWords.messages(up))
                    .fontWeight(.semibold)
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .combine)
            StatusRule()
            count(posted, "posted in 24h", "posted in 24h")
            if most > 1 {
                StatusRule()
                    .transition(.fadeIn)
                count(most, "at once at most", "at once at most")
                    .appTooltip("The most messages that were up at the same time in the last 24 hours")
                    .transition(.fadeIn)
            }
            StatusRule()
            count(expired, "expired on its own", "expired on their own")
                .appTooltip("Messages that ran out of time in the last 24 hours before anyone removed them")

            Spacer(minLength: Space.lg)

            Label(board.isOff ? "Off. New sessions won't hear about this board"
                              : "New sessions know about this board",
                  systemImage: board.isOff ? "power" : "megaphone")
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .contentTransition(.opacity)
                .motion(Motion.control, value: board.isOff)
        }
        .font(Typography.detail)
        .lineLimit(1)
        .motion(Motion.control, value: up)
        .motion(Motion.control, value: posted)
        .motion(Motion.control, value: most)
        .motion(Motion.control, value: expired)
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
                BoardMessages(board: board, now: now, note: note, lit: lit, posting: $posting, showsRule: false)
            } else {
                BoardMessages(board: board, now: now, note: note, lit: lit, posting: $posting, showsRule: true)
                    .arrivesInTurn(0)

                SectionRule(title: "LAST HOUR") { chartKey }
                    .arrivesInTurn(1)
                lanes(board)
                    .arrivesInTurn(2)

                BoardRecord(board: board, now: now, lit: lit)
                    .arrivesInTurn(3)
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
                 : "New sessions in \(places) will hear about this board when they start. They post here before they run something heavy, so the others know to wait.")
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ActionButton(title: "Post a message", tone: .green, icon: "square.and.pencil") { posting = true }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxxl * 2)
        .transition(.fadeIn)
    }

    private var chartKey: some View {
        HStack(spacing: Space.lg) {
            keyMark("Removed when done", Theme.board)
            keyMark("Expired on its own", Theme.board.opacity(0.4))
        }
        .accessibilityHidden(true)
    }

    private func keyMark(_ word: String, _ colour: Color) -> some View {
        HStack(spacing: Space.xs) {
            RoundedRectangle(cornerRadius: Radius.tag / 2)
                .fill(colour)
                .frame(width: Space.lg, height: BoardMetrics.rib)
            Text(word).font(Typography.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func lanes(_ board: MessageBoard) -> some View {
        let hour = BoardHour(board, now: now, boards: boards, store: store)
        if hour.lanes.isEmpty {
            Text("No messages in the last hour.")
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

// MARK: - Messages

// How long a message the person posts stays up.
private enum PostLife: Hashable, CaseIterable {
    case quarter, hour, afternoon, untilRemoved

    var title: String {
        switch self {
        case .quarter: "15 min"
        case .hour: "1 hour"
        case .afternoon: "4 hours"
        case .untilRemoved: "Until I remove it"
        }
    }

    var minutes: Int? {
        switch self {
        case .quarter: 15
        case .hour: 60
        case .afternoon: 240
        case .untilRemoved: nil
        }
    }
}

// The messages that are up, newest first, with the box that posts a new one.
struct BoardMessages: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let now: Date
    let note: TransientNote
    // The message a bar on the chart is pointing at.
    let lit: Int?
    @Binding var posting: Bool
    // A board nobody has used yet says so once, above this list.
    let showsRule: Bool

    @State private var draft = ""
    @State private var life = PostLife.hour
    @State private var refusals = 0
    @FocusState private var focused: Bool

    private var messages: [MessageBoard.Message] { board.messages.sorted { $0.postedAt > $1.postedAt } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if showsRule {
                SectionRule(title: "ON THE BOARD") {
                    if !messages.isEmpty {
                        Text(verbatim: "\(messages.count)")
                            .font(Typography.data)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
            }
            if posting {
                postBox
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
            ForEach(messages) { message in
                MessageCard(message: message, now: now, lit: lit == message.number) { remove(message) }
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
            if messages.isEmpty, showsRule, !posting {
                Label("No messages. Nobody has said they're using \(MessageBoardWords.inSentence(board.name)).",
                      systemImage: "checkmark")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: ControlHeight.xl, alignment: .leading)
                    .transition(.fadeIn)
            }
        }
        .motion(posting ? Motion.reveal : Motion.leave, value: posting)
        .motion(Motion.reveal, value: messages.map(\.number))
        .onChange(of: posting) { _, open in
            if open { focused = true } else { draft = "" }
        }
    }

    private var postBox: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                PersonTile(side: BoardMetrics.tile)
                TextField("Write a message for every session on this board", text: $draft)
                    .textFieldStyle(.plain)
                    .font(Typography.body)
                    .focused($focused)
                    .onSubmit(post)
                    .onExitCommand { posting = false }
                    .onChange(of: draft) { _, text in
                        if text.count > MessageBoard.messageLimit { draft = String(text.prefix(MessageBoard.messageLimit)) }
                    }
                    .accessibilityLabel("Message")
            }
            FlowRow(spacing: Space.sm) {
                Text("Keep it up for")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(height: ControlHeight.sm)
                ForEach(PostLife.allCases, id: \.self) { choice in
                    ChoicePill(title: choice.title, selected: life == choice, height: ControlHeight.sm) {
                        life = choice
                    }
                }
                Spacer(minLength: Space.md)
                ActionButton(title: "Cancel", tone: .outlined, height: ControlHeight.sm,
                             size: Typography.Size.caption) { posting = false }
                ActionButton(title: "Post", tone: .green, height: ControlHeight.sm,
                             size: Typography.Size.caption, action: post)
            }
        }
        .padding(Space.md)
        .fieldSurface()
        .shakes(refusals)
    }

    private func post() {
        guard !draft.isBlank else {
            withAnimation(reduceMotion ? nil : Motion.shake) { refusals += 1 }
            focused = true
            return
        }
        switch boards.post(draft, minutes: life.minutes, on: board.id) {
        case .success:
            posting = false
            note.show("Posted. Sessions will see it the next time they read \(board.name).", icon: "checkmark")
        case .failure(let failure):
            note.show(failure.message, icon: "exclamationmark.triangle")
        }
    }

    private func remove(_ message: MessageBoard.Message) {
        guard let gone = boards.remove(message.number, on: board.id) else { return }
        note.show("Message removed.", icon: "xmark",
                  action: HeaderNote.Action(title: "Undo") { [boards, note] in
                      boards.restore(gone, on: board.id)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }
}

// One message that is up: who posted it, what it says, and how much of its time is left.
private struct MessageCard: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store

    let message: MessageBoard.Message
    let now: Date
    let lit: Bool
    let onRemove: () -> Void

    @State private var hovering = false

    private var session: ChatSession? { message.sessionID.flatMap(store.session) }
    private var tint: Theme.ProjectTint { boards.tint(of: message.by, in: store) }

    var body: some View {
        let name = boards.name(of: message.by, in: store)
        HStack(alignment: .top, spacing: Space.md) {
            ActorTile(actor: message.by, side: BoardMetrics.headerTile)
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.md) {
                    Text(name)
                        .font(Typography.label)
                        .lineLimit(1)
                    if let place = boards.placeName(of: message.by) {
                        Text(place)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(message.postedAt, format: .dateTime.hour().minute())
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                }
                Text(message.text)
                    .font(Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                expiry
            }
            Spacer(minLength: Space.md)
            HStack(spacing: Space.sm) {
                if let session {
                    InlineLink(title: "Open", size: Typography.Size.detail, icon: "chevron.right") {
                        store.selectSession(session.id)
                    }
                    .accessibilityLabel("Open \(session.title)")
                }
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: onRemove)
                    .appTooltip(message.by.isPerson ? "Remove" : "Remove it for \(name)")
                    .accessibilityLabel("Remove the message from \(name)")
                    .opacity(hovering ? 1 : 0.45)
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(tint.colour.opacity(lit ? 0.16 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).strokeBorder(tint.colour.opacity(0.26)))
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.hover, value: lit)
    }

    // The bar drains as the message's time runs out, so how close it is to coming down
    // can be read without the numbers.
    @ViewBuilder private var expiry: some View {
        HStack(spacing: Space.md) {
            if let share = message.shareLeft(now: now) {
                Meter(fraction: share, colour: tint.colour, height: BoardMetrics.track)
                    .frame(width: BoardMetrics.expiryMeter)
                    .motion(Motion.draw, value: now)
                    .accessibilityHidden(true)
                ExpiryReading(message: message)
            } else {
                Image(systemName: "pin.fill")
                    .accessibilityHidden(true)
                Text("Stays until you remove it")
            }
        }
        .font(Typography.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Last 24 hours

// The messages that came down in the last day, newest first, with how each one ended.
// A page holds a fixed number, so a busy board does not build hundreds of rows.
struct BoardRecord: View {
    static let pageSize = 25

    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let now: Date
    // The message a bar on the chart is pointing at, whose row lights up here.
    let lit: Int?

    @State private var page = 1
    // Which way the last page turn went, so the new rows slide in from that side.
    @State private var travel: Edge?

    var body: some View {
        let all = board.goneLately(now: now)
        let window = PageWindow(total: all.count, page: page, size: Self.pageSize)
        let rows = all[window.range]
        let today = Calendar.current.startOfDay(for: now)
        VStack(alignment: .leading, spacing: Space.md) {
            SectionRule(title: "LAST 24 HOURS") {
                if !all.isEmpty {
                    Text(verbatim: "\(all.count)")
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                }
            }
            if all.isEmpty {
                Text("No message has come down in the last 24 hours.")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, gone in
                        let previous = index > 0 ? rows[rows.startIndex + index - 1] : nil
                        // The time alone reads as today, so the first of yesterday's rows on a
                        // page says where yesterday starts.
                        let startsYesterday = gone.message.postedAt < today
                            && (previous.map { $0.message.postedAt >= today } ?? true)
                        VStack(alignment: .leading, spacing: 0) {
                            if startsYesterday {
                                Text("Yesterday")
                                    .font(Typography.caption)
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, Space.sm)
                                    .frame(height: ControlHeight.md, alignment: .bottom)
                            }
                            row(gone)
                        }
                        .transition(.listRow(index: index, from: travel, reduceMotion: reduceMotion))
                    }
                }
                .frame(minHeight: window.last > 1 ? ControlHeight.lg * CGFloat(Self.pageSize) : nil, alignment: .top)
                .motion(Motion.flightAcross(), value: rows.map(\.id))
                if window.last > 1 {
                    CompactPager(window: window, items: "messages", compact: false) { next in
                        travel = next > window.page ? .trailing : .leading
                        page = next
                    }
                    .padding(.horizontal, Space.sm)
                    .transition(.fadeIn)
                }
            }
        }
        .motion(Motion.reveal, value: window.last > 1)
        .onChange(of: window) { old, current in
            // New messages coming down shift the rows without a page turn, so they arrive
            // from below like any other new row.
            if old.page == current.page { travel = nil }
            if page != current.page { page = current.page }
            if old.page != current.page {
                AccessibilityNotification.Announcement(current.reading + " messages").post()
            }
        }
    }

    private func row(_ gone: MessageBoard.Gone) -> some View {
        let isLit = lit == gone.message.number
        return HStack(spacing: Space.md) {
            Text(gone.message.postedAt, format: .dateTime.hour().minute())
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .frame(width: ActivityMetrics.verbWidth, alignment: .leading)
            ActorTile(actor: gone.message.by, side: BoardMetrics.rowTile)
            Text(boards.name(of: gone.message.by, in: store))
                .font(Typography.label)
                .lineLimit(1)
                .layoutPriority(1)
            Text(gone.message.text)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Space.md)
            Text("\(MessageBoardWords.ending(of: gone)) after")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(MessageBoardWords.span(gone.stood))
                .font(Typography.data)
                .foregroundStyle(.tertiary)
                .layoutPriority(1)
        }
        .padding(.horizontal, Space.sm)
        .frame(height: ControlHeight.lg)
        .background(RoundedRectangle(cornerRadius: Radius.inset)
            .fill(Theme.board.opacity(isLit ? 0.14 : 0)))
        .motion(Motion.hover, value: isLit)
        .accessibilityElement(children: .combine)
    }
}
