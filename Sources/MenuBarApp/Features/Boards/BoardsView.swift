import SwiftUI
import StationCore

// Every message board in one place, opened from the Tools library: what is up on each
// one, its last hour, and the way to its own page. A new shared board is made here too.
// The page lists boards and leads to them. Posting, the prompt and who uses a board are
// still changed on the board's own page.
struct BoardsView: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Filter: CaseIterable {
        case all, busy, quiet

        var title: String {
            switch self {
            case .all: "All"
            case .busy: "With messages"
            case .quiet: "Quiet"
            }
        }
    }

    @State private var note = TransientNote()
    // Read again a few times a minute, so the expiry bars and the last hour keep up
    // without a clock that lays the page out every second.
    @State private var now = Date()
    @State private var filter = Filter.all
    // The boards whose other messages are unfolded.
    @State private var unfolded: Set<UUID> = []
    // The row the eye is sent to: a board just made, or the one a chip points at.
    @State private var lit: UUID?
    @State private var lights = 0
    @State private var width: CGFloat = 0

    // One board has nothing to filter, so the pills are left out and it always shows.
    private var activeFilter: Filter { boards.boards.count > 1 ? filter : .all }

    // This Mac keeps first place, since it is the one that is always there. After it
    // come the boards with a message up.
    private var shown: [MessageBoard] {
        boards.boards
            .filter { board in
                switch activeFilter {
                case .all: true
                case .busy: !board.isQuiet
                case .quiet: board.isQuiet
                }
            }
            .enumerated()
            .sorted { a, b in
                let (left, right) = (rank(a.element), rank(b.element))
                return left == right ? a.offset < b.offset : left < right
            }
            .map(\.element)
    }

    private func rank(_ board: MessageBoard) -> Int {
        board.isMain ? 0 : board.isQuiet ? 2 : 1
    }

    private var stacks: Bool { width > 0 && width < BoardMetrics.listStacks }

    var body: some View {
        VStack(spacing: 0) {
            ToolPageHeader(title: "Message boards") {
                ActionButton(title: "New shared board", tone: .green, height: ControlHeight.md, icon: "plus") {
                    newBoard(nil)
                }
            }
            .zIndex(1)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        ToolBanner(scene: .boards, title: "Message boards",
                                   subtitle: "So your sessions don't all run tests at once.") { chips }
                        rule
                            .padding(.top, Space.md)
                        list
                        if !boards.boards.contains(where: \.hasHadMessages) {
                            BoardsHowCard(stacks: stacks)
                                .arrivesInTurn(shown.count + 1)
                                .transition(.unfold(reduceMotion: reduceMotion))
                        }
                        slot
                            .arrivesInTurn(shown.count + 2)
                    }
                    .padding(Space.xxxl)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .motion(Motion.reveal, value: boards.boards.contains(where: \.hasHadMessages))
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: lights) {
                    guard let lit else { return }
                    withAnimation(reduceMotion ? nil : Motion.reveal) { scroller.scrollTo(lit, anchor: .center) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .headerNote(note, top: Theme.headerHeight + Space.md, trailing: Space.xxxl)
        .task { await keepTime() }
        .onChange(of: boards.boards.map(\.messages)) { now = Date() }
    }

    // Wakes a few times a minute, and also at the moment a message enters its last
    // minute, so its bar turns amber on time.
    private func keepTime() async {
        while !Task.isCancelled {
            let date = Date()
            let turns = boards.boards.flatMap(\.messages)
                .compactMap { $0.expiresAt?.addingTimeInterval(-BoardMetrics.lastStretch).timeIntervalSince(date) }
                .filter { $0 > 0 }
            let wait = min(15, (turns.min() ?? 15) + 0.5)
            try? await Task.sleep(for: .seconds(wait))
            now = Date()
        }
    }

    // MARK: - Banner

    private var chips: some View {
        let up = boards.boards.reduce(0) { $0 + $1.messages.count }
        let expired = boards.expiredLately()
        return HStack(spacing: Space.md) {
            BannerChip(text: up > 0 ? "\(counted(up, "message")) up" : "No messages",
                       dot: up > 0 ? Theme.dotOn : Theme.dotOff,
                       hint: up > 0 ? "Show the boards with a message up"
                                    : "Nobody has said they're using anything") {
                filter = up > 0 ? .busy : .all
            }
            .arrivesInTurn(0)
            BannerChip(text: counted(boards.boards.count, "board"), icon: BoardMetrics.glyph,
                       hint: "Show every board") {
                filter = .all
            }
            .arrivesInTurn(1)
            if expired.count > 0 {
                BannerChip(text: "\(MessageBoardWords.expiredOnOwn(expired.count)) in 24h", icon: "hourglass",
                           tone: .waiting,
                           hint: "Messages that ran out of time before anyone removed them. Shows the board it happened on.") {
                    if let board = expired.board { light(board) }
                }
                .arrivesInTurn(2)
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: expired.count > 0)
    }

    // MARK: - List

    private var rule: some View {
        let count = boards.boards.count
        return SectionRule(title: "BOARDS") {
            Text(verbatim: "\(count)")
                .font(Typography.data)
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
                .motion(Motion.control, value: count)
                .accessibilityLabel(counted(count, "board"))
            if count > 1 {
                HStack(spacing: Space.sm) {
                    ForEach(Filter.allCases, id: \.self) { choice in
                        ChoicePill(title: choice.title, selected: filter == choice, height: ControlHeight.sm) {
                            filter = choice
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Which boards to show")
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: count > 1)
    }

    private var list: some View {
        let rows = shown
        return VStack(spacing: Space.md) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, board in
                BoardListRow(board: board, now: now, width: width,
                             showsRest: Binding(get: { unfolded.contains(board.id) },
                                                set: { on in
                                                    if on { unfolded.insert(board.id) } else { unfolded.remove(board.id) }
                                                }),
                             note: note,
                             flash: lit == board.id ? lights : nil,
                             onDeleted: { note.show("\(board.name) is deleted.", icon: "trash") })
                    .id(board.id)
                    .arrivesInTurn(index + 1)
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
            if rows.isEmpty {
                Text(activeFilter == .busy ? "No board has a message up right now."
                                           : "Every board has a message up right now.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(Space.xxxl)
                    .dashedSlot(Theme.border, cornerRadius: Radius.floating)
                    .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: rows.map(\.id))
    }

    // MARK: - One more board

    // The kinds of board that have not been made yet. One that has is taken off the slot.
    private var freePresets: [MessageBoardPreset] {
        let taken = Set(boards.boards.map(\.name))
        return MessageBoardPreset.all.filter { !taken.contains($0.name) }
    }

    private var slot: some View {
        let free = freePresets
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
                            : AnyLayout(HStackLayout(spacing: Space.lg))
        return layout {
            HStack(spacing: Space.lg) {
                Image(systemName: "plus")
                    .font(Typography.body.weight(.medium))
                    .foregroundStyle(Theme.boardInk)
                    .frame(width: BoardMetrics.listTile, height: BoardMetrics.listTile)
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(Theme.board.opacity(0.3)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Do your sessions share something else?")
                        .font(Typography.body.weight(.semibold))
                    Text("Make a board for it, so they know when to wait.")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                if !stacks { Spacer(minLength: Space.lg) }
            }
            FlowRow(spacing: Space.sm) {
                ForEach(free) { preset in
                    ActionButton(title: preset.title, tone: .outlined, height: ControlHeight.md, icon: "plus") {
                        newBoard(preset)
                    }
                    .accessibilityLabel("New board for \(MessageBoardWords.inSentence(preset.title))")
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(Motion.leave)))
                }
            }
            .motion(Motion.leave, value: free.map(\.id))
        }
        .padding(.horizontal, Space.xl)
        .padding(.vertical, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashedSlot(Theme.board.opacity(0.5), cornerRadius: Radius.floating, filled: true)
    }

    // MARK: - Actions

    private func newBoard(_ preset: MessageBoardPreset?) {
        NewBoardDialog.show(preselecting: nil, preset: preset, dialogs: dialogs, boards: boards, store: store,
                            note: note) { board in
            // The row has to be on the page before it can be washed, so it is lit a beat
            // after the list has taken the new board in.
            Task { @MainActor in light(board.id) }
        }
    }

    // Shows every board, scrolls to one and rings it once.
    private func light(_ boardID: UUID) {
        filter = .all
        lit = boardID
        lights += 1
    }
}

// MARK: - Row

// One board on the page: who it is for, the messages that are up, its last hour, and its
// options. The whole row opens the board. The switch, the More button and the link to
// the other messages are buttons of their own inside it.
private struct BoardListRow: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let now: Date
    // The room the list has, which decides what the row drops.
    let width: CGFloat
    @Binding var showsRest: Bool
    let note: TransientNote
    // Goes up each time the row is the one to look at.
    let flash: Int?
    let onDeleted: () -> Void

    @State private var hovering = false

    private var messages: [MessageBoard.Message] { board.messages.sorted { $0.postedAt > $1.postedAt } }
    private var reach: String { MessageBoardWords.reach(board, ownerName: boards.ownerName(of: board)) }
    private var stacks: Bool { width > 0 && width < BoardMetrics.listStacks }
    private var showsDay: Bool { width == 0 || width >= BoardMetrics.listDropsDay }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.floating)
        content
            .padding(.vertical, Space.lg)
            .padding(.leading, Space.xl)
            .padding(.trailing, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(shape)
            // The words and marks of the row lie over the button below and would take
            // its clicks, so a click on them opens the board from here.
            .onTapGesture(perform: open)
            .background {
                // The row as a button, for the keyboard and for assistive tech.
                Button(action: open) { shape.fill(Theme.card) }
                    .buttonStyle(.plain)
                    .controlFocusRing(Radius.floating)
                    .accessibilityLabel(spoken)
                    .accessibilityHint("Opens the board")
            }
            .overlay(shape.stroke(hovering ? Theme.board.opacity(0.48) : Theme.border).allowsHitTesting(false))
            .elevation(hovering ? Elevation.floating : Elevation.none)
            // The row holds clocks and a menu button drawn by AppKit, which cannot be
            // scaled, so it rises by a step instead of swelling.
            .offset(y: hovering && !reduceMotion ? -Space.xxs : 0)
            .motion(Motion.hover, value: hovering)
            .onPointerHover { hovering = $0 }
            .washes(on: flash, colour: Theme.board, strength: 0.25, cornerRadius: Radius.floating, outset: 0,
                    active: flash != nil)
            .jumpRing(flash, cornerRadius: Radius.floating)
            .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        if stacks {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(spacing: Space.md) {
                    identity
                    Spacer(minLength: Space.md)
                    end
                }
                onBoard
            }
        } else {
            HStack(alignment: .center, spacing: Space.xxl) {
                identity
                    .frame(width: BoardMetrics.listName, alignment: .leading)
                onBoard
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsDay {
                    day
                        .frame(width: BoardMetrics.listDay, alignment: .leading)
                }
                end
                    .frame(width: BoardMetrics.listEnd, alignment: .trailing)
            }
        }
    }

    // MARK: Who it is for

    private var identity: some View {
        let places = board.places
        let names = MessageBoardWords.list(places.compactMap(boards.name(of:)))
        return HStack(spacing: Space.lg) {
            BoardTile(side: BoardMetrics.listTile, tint: boards.tint(of: board, in: store))
                .saturation(board.isOff ? 0 : 1)
                .opacity(board.isOff ? 0.55 : 1)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    CutLine(board.name)
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(board.isOff ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    if board.isOff {
                        MonoChip(text: "OFF")
                            .transition(.fadeIn)
                    }
                }
                HStack(spacing: Space.sm) {
                    HStack(spacing: -Space.xs) {
                        ForEach(places.prefix(4), id: \.self) { placeID in
                            PlaceTile(placeID: placeID, side: BoardMetrics.rowTile)
                        }
                    }
                    .saturation(board.isOff ? 0 : 1)
                    .opacity(board.isOff ? 0.55 : 1)
                    Text(reach)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .appTooltip(names.isEmpty ? "No project uses this board yet" : names)
            }
        }
        .motion(Motion.control, value: board.isOff)
        // The row's own button says all of this.
        .accessibilityHidden(true)
    }

    // MARK: What is up

    private var onBoard: some View {
        let all = messages
        let rest = all.dropFirst(BoardMetrics.platesShown)
        return VStack(alignment: .leading, spacing: Space.sm) {
            if all.isEmpty {
                quiet
                    .transition(.fadeIn)
            } else {
                ForEach(showsRest ? all : Array(all.prefix(BoardMetrics.platesShown))) { message in
                    BoardMessagePlate(message: message, now: now)
                        .transition(.unfold(reduceMotion: reduceMotion))
                }
                if !rest.isEmpty {
                    more(rest.count)
                }
                if board.isOff {
                    Label(MessageBoardWords.staysWhileOff(all.count), systemImage: "info.circle")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.fadeIn)
                }
            }
        }
        .motion(Motion.reveal, value: all.map(\.number))
        .motion(Motion.control, value: board.isOff)
    }

    // The link that unfolds the other messages inside the row. The row shows a few, so a
    // busy board does not push the others off the screen.
    private func more(_ count: Int) -> some View {
        Button { showsRest.toggle() } label: {
            HStack(spacing: Space.xs) {
                Text(showsRest ? "Show less" : "\(count) more")
                    .font(Typography.label)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(Typography.micro)
                    .rotationEffect(.degrees(showsRest && !reduceMotion ? 180 : 0))
            }
            .foregroundStyle(Theme.accent)
            .frame(height: ControlHeight.xs)
            .contentShape(Rectangle())
            .motion(Motion.control, value: showsRest)
        }
        .buttonStyle(.plain)
        .controlFocusRing(Radius.tag)
        .accessibilityLabel(showsRest ? "Show only the newest messages on \(board.name)"
                                      : "Show \(counted(count, "more message")) on \(board.name)")
    }

    private var quiet: some View {
        let tone = board.isOff ? Theme.secondaryText : Theme.dotOnText
        return HStack(spacing: Space.lg) {
            Image(systemName: board.isOff ? "pause" : "checkmark")
                .font(Typography.label)
                .foregroundStyle(tone)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: BoardMetrics.listSeal, height: BoardMetrics.listSeal)
                .background(Circle().fill(tone.opacity(0.12)))
                .overlay(Circle().stroke(tone.opacity(0.3)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(board.isOff ? "Turned off" : "No messages")
                    .font(Typography.body.weight(.semibold))
                Text(board.isOff ? "New sessions won't hear about it." : board.lastUsed)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentTransition(.opacity)
        }
        .frame(minHeight: ControlHeight.xl)
        .accessibilityElement(children: .combine)
    }

    // MARK: The day

    private var day: some View {
        let hour = BoardHour(board, now: now, boards: boards, store: store)
        let posted = board.postedLately(now: now)
        let expired = board.expiredLately(now: now)
        return VStack(alignment: .leading, spacing: Space.xs) {
            // The last hour is left out when nothing was posted in it, since an empty
            // track says nothing.
            if !hour.spans.isEmpty {
                HourTrack(spans: hour.spans, window: hour.window)
                    .wipesIn()
                HStack {
                    Text("an hour ago")
                    Spacer(minLength: Space.md)
                    Text("now")
                }
                .font(Font.mono(Typography.Size.micro))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            }
            HStack(spacing: Space.md) {
                Text(posted == 0 ? "Nothing posted in 24h" : "\(posted) posted in 24h")
                    .foregroundStyle(.tertiary)
                    .contentTransition(.numericText())
                if expired > 0 {
                    Text(MessageBoardWords.expiredOnOwn(expired))
                        .foregroundStyle(Theme.attentionText)
                        .contentTransition(.numericText())
                        .appTooltip("Ran out of time in the last 24 hours before anyone removed \(expired == 1 ? "it" : "them")")
                        .transition(.fadeIn)
                }
            }
            .font(Typography.caption)
            .lineLimit(1)
            .padding(.top, Space.xs)
            .motion(Motion.control, value: posted)
            .motion(Motion.control, value: expired)
        }
    }

    // MARK: Options

    private var end: some View {
        HStack(spacing: Space.xxs) {
            if board.isMain {
                Toggle(isOn: Binding(get: { !board.isOff },
                                     set: { BoardActions.turn(board, on: $0, boards: boards, note: note) })) {
                    EmptyView()
                }
                .toggleStyle(.appSwitch)
                .appTooltip(board.isOff ? "Turn on. New sessions will hear about it again."
                                        : "Turn off. New sessions won't hear about it.")
                .accessibilityLabel("Tell new sessions about \(board.name)")
                .padding(.trailing, Space.md)
            }
            GlyphButton(icon: "ellipsis")
                .appMenu { menu }
                .appTooltip("More")
                .accessibilityLabel("More actions for \(board.name)")
            Image(systemName: "chevron.right")
                .font(Typography.micro.weight(.semibold))
                .foregroundStyle(hovering ? AnyShapeStyle(Theme.boardInk) : AnyShapeStyle(.tertiary))
                .offset(x: hovering && !reduceMotion ? Space.xxs : 0)
                .frame(width: ControlHeight.xs)
                .accessibilityHidden(true)
        }
    }

    private var menu: [MenuEntry] {
        BoardActions.menu(for: board, boards: boards, store: store, dialogs: dialogs, note: note,
                          open: open,
                          post: { boards.open(board.id, starting: .posting) },
                          rename: { boards.open(board.id, starting: .renaming) },
                          deleted: onDeleted)
    }

    private func open() { store.selectBoard(board.id) }

    private var spoken: String {
        var parts = [board.name, reach, MessageBoardWords.messages(board.messages.count)]
        if board.isOff { parts.append("turned off") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - How a board is used

// The three steps a session follows, shown until the first message is posted. After
// that the rows explain themselves.
private struct BoardsHowCard: View {
    let stacks: Bool

    private struct Step: Identifiable {
        let id: Int
        let title: String
        let detail: String
        let tool: MessageBoardToolCall.Action
    }

    private static let steps = [
        Step(id: 1, title: "It reads the board",
             detail: "Before something heavy, like the full tests or a big build. If the Mac is already busy, it waits.",
             tool: .read),
        Step(id: 2, title: "It posts what it's running",
             detail: "And how long that should take, with a minute or two to spare.", tool: .post),
        Step(id: 3, title: "It removes the message",
             detail: "As soon as the job ends. If it forgets, the message expires by itself.", tool: .remove),
    ]

    var body: some View {
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xl))
                            : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        VStack(alignment: .leading, spacing: Space.xs) {
            Text("How a session uses a board")
                .font(Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("New sessions get the board's prompt when they start. After that it's up to the agent. The app shows the messages, but it never stops a job.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            layout {
                ForEach(Self.steps) { step in
                    self.step(step)
                        .arrivesInTurn(step.id + 2)
                }
            }
            .padding(.top, Space.lg)
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
    }

    private func step(_ step: Step) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: 0) {
                Text(verbatim: "\(step.id)")
                    .font(Typography.data.weight(.semibold))
                    .foregroundStyle(Theme.boardInk)
                    .frame(width: BoardMetrics.stepMark, height: BoardMetrics.stepMark)
                    .overlay(Circle().stroke(Theme.board, lineWidth: BoardMetrics.markStroke))
                // A line runs on to the next step, so the three read as one order.
                if !stacks, step.id < Self.steps.count {
                    Rectangle()
                        .fill(Theme.board.opacity(0.4))
                        .frame(height: BoardMetrics.markStroke)
                        .wipesIn(after: Motion.stagger * Double(step.id + 3))
                }
            }
            .accessibilityHidden(true)
            Group {
                Text(step.title)
                    .font(Typography.body.weight(.semibold))
                    .padding(.top, Space.xs)
                Text(step.detail)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                MonoChip(text: step.tool.rawValue, tint: Theme.boardInk)
            }
            .padding(.trailing, stacks ? 0 : Space.xxxl)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(step.id). \(step.title). \(step.detail)")
    }
}
