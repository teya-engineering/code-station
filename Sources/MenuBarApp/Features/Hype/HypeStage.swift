import SwiftUI

// Which sessions are being watched in Hype mode. It is kept for as long as the app runs
// and per session, so going to another session and back finds the stage as it was left,
// and a session that was never switched over stays a transcript.
@MainActor @Observable
final class HypeMode {
    static let shared = HypeMode()

    private var sessions: Set<UUID> = []

    func isOn(_ sessionID: UUID) -> Bool { sessions.contains(sessionID) }

    func set(_ on: Bool, for sessionID: UUID) {
        if on { sessions.insert(sessionID) } else { sessions.remove(sessionID) }
    }
}

// What the person is doing on the stage: looking back at an earlier moment, pointing at
// something, holding a file's card open, reading messages.
@MainActor @Observable
final class HypeStageState {
    nonisolated static let coordinateSpace = "hype-stage"
    // The event a replay stops at. Nil shows the turn as it is now.
    var scrub: Int?
    var hoveredEvent: String?
    var hoveredFile: String?
    var pinned: String?
    var historyOpen = false
    var messageID: String?
    @ObservationIgnored var mapFrame = CGRect.zero
    @ObservationIgnored var requestFrame = CGRect.zero
    // Each new value plays its moment on the map once.
    var failures = 0
    var finishes = 0
    var ignitions = 0
    // How long files wait before they land when the stage opens, so the marks flying in
    // from the transcript get there first. Read once, by the first drawing of the map.
    @ObservationIgnored var arrivals: TimeInterval = 0
    // Counts the prompt bubble landing on its plate.
    var plateLandings = 0

    // A search's result is read once it is in: the text is long and never changes.
    @ObservationIgnored private var hits: [String: [String]] = [:]

    // The turn the replay, the pin and the history belong to.
    @ObservationIgnored private var promptID: UUID?

    // A replay only means something for the turn it was started in. The index is checked
    // each time it is read, since the turn can change while the stage is put away.
    func replay(in turn: HypeTurn) -> Int? {
        guard turn.phase != .asking else { return nil }
        if let messageID, let message = turn.updates.first(where: { $0.id == messageID }) {
            return min(message.eventIndex, turn.lastIndex)
        }
        return scrub.flatMap { turn.events.indices.contains($0) && $0 < turn.lastIndex ? $0 : nil }
    }

    func caption(in turn: HypeTurn) -> HypeTurn.Message? {
        if let messageID, let message = turn.updates.first(where: { $0.id == messageID }) { return message }
        if let replay = replay(in: turn) {
            let date = turn.events.indices.contains(replay) ? turn.started.addingTimeInterval(turn.events[replay].start) : turn.started
            return turn.updates.last { $0.eventIndex <= replay && $0.date <= date }
        }
        return turn.updates.last
    }

    func moveMessage(_ direction: Int, in turn: HypeTurn) {
        guard turn.phase != .asking else { return }
        let updates = turn.updates
        let current = caption(in: turn).flatMap { message in updates.firstIndex { $0.id == message.id } } ?? -1
        let next = current + direction
        guard updates.indices.contains(next) else { return }
        scrub = nil
        messageID = next == updates.count - 1 ? nil : updates[next].id
    }

    func returnToLive() {
        scrub = nil
        messageID = nil
    }

    // Called when the stage shows a turn. Whatever was left open for another turn is
    // put away.
    func follow(_ turn: HypeTurn) {
        guard promptID != turn.promptID else { return }
        promptID = turn.promptID
        returnToLive()
        pinned = nil
        historyOpen = false
    }

    // A question from the agent takes the stage: the turn is stopped until it is answered,
    // so nothing may stand in front of it.
    func makeWayForQuestion() {
        returnToLive()
        pinned = nil
        historyOpen = false
    }

    var claimsEscape: Bool { pinned != nil || scrub != nil || messageID != nil || historyOpen }

    // Escape puts away the nearest surface before leaving replay.
    func escape() {
        if historyOpen {
            historyOpen = false
        } else if pinned != nil {
            pinned = nil
        } else {
            returnToLive()
        }
    }

    // A click on a call replays the turn up to it, and a click on the same call goes back.
    func pick(_ index: Int, in turn: HypeTurn) {
        if scrub == index { returnToLive() } else { scrub(to: index, in: turn) }
    }

    // Stops the replay on a call without the toggle, for a drag along the tape or a
    // step by key. The newest call is the live edge.
    func scrub(to index: Int, in turn: HypeTurn) {
        guard turn.phase != .asking else { return }
        messageID = nil
        scrub = index >= turn.lastIndex ? nil : index
    }

    func hits(of tool: ToolUse, projectPath: String) -> [String] {
        guard tool.result != nil else { return [] }
        if let known = hits[tool.id] { return known }
        let found = HypeTurn.hits(in: tool, projectPath: projectPath)
        hits[tool.id] = found
        return found
    }
}

// A turn the runner is having trouble with. The map has no drawing for these, so the
// stage says them in words and shows the runner's own notice.
enum HypeTrouble: Equatable {
    case reconnecting
    case stalled
    // The turn has answered and a background task it started is still going.
    case waitingOnTask

    var word: String {
        switch self {
        case .reconnecting: "Reconnecting"
        case .stalled: "Not responding"
        case .waitingOnTask: "Waiting on a background task"
        }
    }

    init?(_ state: SessionState) {
        switch state {
        case .reconnecting: self = .reconnecting
        case .stalled: self = .stalled
        case .waiting: self = .waitingOnTask
        default: return nil
        }
    }
}

extension HypeMapScene.Work {
    init(phase: HypeTurn.Phase, active: HypeTurn.Event?, replaying: Bool) {
        if !replaying {
            switch phase {
            case .empty: self = .dormant; return
            case .asking: self = .waiting; return
            case .done: self = .done; return
            case .stopped: self = .stopped; return
            case .failed: self = .failed; return
            case .running: break
            }
        }
        // Between two calls the agent is working out what to do next.
        guard let active, replaying || active.status == .running else { self = .thinking; return }
        if active.status == .failed { self = .failed; return }
        self = switch active.kind {
        case .thinking: .thinking
        case .read: .reading
        case .search: .searching
        case .change: .changing
        case .command: .command
        case .waiting: .waiting
        case .other: .other
        }
    }

    // The state in a word, so it is told apart without colour or motion.
    var word: String {
        switch self {
        case .dormant: "Idle"
        case .thinking: "Thinking"
        case .reading: "Reading"
        case .searching: "Searching"
        case .changing: "Changing"
        case .command: "Running a command"
        case .other: "Calling a tool"
        case .waiting: "Needs you"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed: "Failed"
        }
    }
}

extension HypeMapScene {
    // So many names that they would run into each other are left to the pointer.
    static let nameLimit = 14

    init(turn: HypeTurn, snapshot: HypeTurn.Snapshot, layout: HypeMapLayout, geometry: HypeMapGeometry,
         replaying: Bool, hoveredFile: String?, hoveredEvent: HypeTurn.Event?) {
        self.geometry = geometry
        work = Work(phase: turn.phase, active: snapshot.active, replaying: replaying)
        isLive = !replaying
        sectors = layout.sectors

        let active = snapshot.active
        let atWork = active.map { replaying ? $0.isCall : $0.status == .running } ?? false
        let inHand = atWork ? active.flatMap { $0.file ?? $0.touches.first?.path } : nil
        var lit: Set<String> = []
        if let hoveredFile { lit.insert(hoveredFile) }
        if let hoveredEvent {
            lit.formUnion(hoveredEvent.touches.map(\.path))
            if let file = hoveredEvent.file { lit.insert(file) }
        }
        let crowded = snapshot.files.count { $0.isTouched } > Self.nameLimit
        files = snapshot.files.compactMap { file in
            guard let node = layout.nodes[file.path] else { return nil }
            return File(path: file.path, node: node, reads: file.reads, edits: file.edits,
                        added: file.added, removed: file.removed,
                        isActive: file.path == inHand, isLit: lit.contains(file.path),
                        showsName: !crowded || file.edits > 0)
        }
        let shown = Set(files.map(\.path))
        if let inHand, shown.contains(inHand) {
            beam = inHand
            beamIsWork = true
        } else if let pointed = lit.sorted().first(where: shown.contains) {
            beam = pointed
        }
        litSector = (beam ?? hoveredFile).flatMap { layout.nodes[$0]?.sector }
    }
}

// The map, request and captions read one turn. The transcript remains mounted underneath.
struct HypeStage<Ask: View>: View {
    let turn: HypeTurn
    @Bindable var state: HypeStageState
    let agent: String
    let contextFraction: Double?
    let projectPath: String
    let textScale: CGFloat
    let diff: (_ eventID: String, _ path: String) -> [ToolPresentation.Line]
    let reviewChanges: () -> Void
    let openChange: (String) -> Void
    let showInExplorer: (String) -> Void
    let allowsReturn: Bool
    let allow: (() -> Void)?
    @ViewBuilder let ask: () -> Ask
    var trouble: HypeTrouble? = nil
    var canReview = false
    var notices: AnyView? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @State private var requestDialogID: UUID?
    @FocusState private var messagesFocused: Bool

    private var replaying: Bool { state.replay(in: turn) != nil }

    var body: some View {
        let snapshot = turn.snapshot(upTo: state.replay(in: turn))
        let layout = HypeMapLayout(files: turn.snapshot().files.map(\.path))
        GeometryReader { proxy in
            let showsPlan = proxy.size.width >= StageMetrics.planMinWidth
            ZStack(alignment: .topTrailing) {
                RadialGradient(colors: [Theme.Stage.lit, Theme.Stage.dim, Theme.Stage.surface],
                               center: .center, startRadius: 0, endRadius: max(proxy.size.width, proxy.size.height))
                VStack(spacing: 0) {
                    if turn.phase != .empty {
                        request(snapshot, showsPlan: showsPlan)
                            .padding(.horizontal, Space.xxl)
                            .padding(.top, Space.xxl)
                    }
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: Space.lg) {
                                map(snapshot, layout: layout, showsPlan: showsPlan)
                                    .frame(height: Self.mapHeight(in: proxy.size,
                                                                 focused: turn.phase.hasEnded || turn.phase == .asking))
                                    .onGeometryChange(for: CGRect.self) {
                                        $0.frame(in: .named(HypeStageState.coordinateSpace))
                                    } action: { state.mapFrame = $0 }
                                HypeCaption(turn: turn, state: state, agent: agent, projectPath: projectPath,
                                            textScale: textScale, trouble: trouble, canReview: canReview,
                                            reviewChanges: reviewChanges, notices: notices,
                                            readingHeight: turn.phase.hasEnded ? StageMetrics.answerReadingHeight : ScrollCap.short,
                                            ask: ask)
                                    .frame(maxWidth: StageMetrics.captionWidth)
                                    .id("caption")
                                if turn.phase != .empty {
                                    HStack(spacing: Space.sm) {
                                        Spacer(minLength: 0)
                                        ActionButton(title: "Messages", tone: .outlined, height: ControlHeight.md,
                                                     icon: "text.bubble") {
                                            state.pinned = nil
                                            state.historyOpen.toggle()
                                        }
                                        .disabled(turn.phase == .asking)
                                        .focused($messagesFocused)
                                        .overlay { FocusRingStroke(focused: messagesFocused) }
                                        .accessibilityHint("Read the full messages and calls in this turn")
                                        CountBadge(count: turn.messages.count)
                                    }
                                }
                            }
                            .padding(Space.xxl)
                            .frame(maxWidth: .infinity)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .onChange(of: askID, initial: true) { _, ask in
                            if ask != nil || turn.phase.hasEnded { scroll.scrollTo("caption", anchor: .bottom) }
                        }
                        .onChange(of: turn.phase) { _, phase in
                            if phase.hasEnded && !replaying { scroll.scrollTo("caption", anchor: .bottom) }
                        }
                    }
                    if turn.phase != .empty {
                        HypeTape(turn: turn, now: .now, state: state)
                    }
                }
                .disabled(state.historyOpen || state.pinned != nil)
                .accessibilityHidden(state.historyOpen || state.pinned != nil)
                .allowsHitTesting(!state.historyOpen && state.pinned == nil)
                fileCard(in: proxy.size)
                if state.historyOpen && turn.phase != .asking {
                    HypeHistory(turn: turn, state: state, agent: agent, projectPath: projectPath,
                                textScale: textScale)
                        .frame(width: min(StageMetrics.historyWidth, max(0, proxy.size.width - Space.xxl * 2)))
                        .padding(Space.xxl)
                        .padding(.bottom, StageMetrics.tapeHeight)
                        .transition(.drawer(from: .trailing, reduceMotion: reduceMotion))
                }
            }
            .motion(Motion.reveal, value: state.historyOpen)
            .motion(Motion.reveal, value: state.pinned)
            .coordinateSpace(name: HypeStageState.coordinateSpace)
        }
        .clipped()
        .background(Theme.Stage.surface)
        .background(shortcuts)
        .environment(\.textScale, textScale)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hype mode. A live map of this turn.")
        .onAppear {
            state.follow(turn)
            if turn.phase == .asking { makeWayForQuestion() }
            state.ignitions += 1
        }
        .onChange(of: askID) { _, new in
            if new != nil { makeWayForQuestion() }
        }
        .task {
            try? await Task.sleep(for: .seconds(Motion.stageOpenDuration))
            state.arrivals = 0
        }
        .onChange(of: turn.snapshot().fails) { old, new in
            if new > old { state.failures += 1 }
        }
        .onChange(of: turn.phase) { old, new in
            if !old.hasEnded, old != .empty, new == .done {
                state.finishes += 1
                AccessibilityNotification.Announcement("Turn complete. The answer is available in the stage caption and message history.").post()
            }
            if new == .failed { AccessibilityNotification.Announcement("Turn failed. Recovery actions are in the stage caption.").post() }
        }
        .onChange(of: trouble) { _, trouble in
            if let trouble { AccessibilityNotification.Announcement("System: \(trouble.word)").post() }
        }
        .onChange(of: turn.promptID) { _, _ in
            state.follow(turn)
            closeRequest()
        }
        .onChange(of: turn.messages.last?.id) { old, new in
            guard old != new, let message = turn.updates.last else { return }
            AccessibilityNotification.Announcement("New message from \(message.speaker(agent: agent))").post()
        }
        .onDisappear { closeRequest() }
    }

    private func request(_ snapshot: HypeTurn.Snapshot, showsPlan: Bool) -> some View {
        HStack(alignment: .top, spacing: Space.xxl) {
            HypeAskedPlate(prompt: turn.prompt, readRequest: showRequest)
                .frame(maxWidth: StageMetrics.requestWidth)
                .landingRings(state.plateLandings > 0 ? state.plateLandings : nil,
                              colour: Theme.Stage.ink, cornerRadius: Radius.card,
                              reach: StageMetrics.plateReach)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .named(HypeStageState.coordinateSpace))
                } action: { state.requestFrame = $0 }
            if showsPlan {
                Spacer(minLength: 0)
                HypeReadings(turn: turn, snapshot: snapshot, replaying: replaying,
                             contextFraction: contextFraction)
                    .frame(width: StageMetrics.readingsWidth)
            }
        }
    }

    private var askID: String? { turn.phase == .asking ? turn.events.last?.id : nil }

    private func makeWayForQuestion() {
        state.makeWayForQuestion()
        closeRequest()
        AccessibilityNotification.Announcement("\(agent) needs your answer in the stage caption.").post()
    }

    private func closeRequest() {
        if let requestDialogID, dialogs.current?.id == requestDialogID { dialogs.dismiss() }
        requestDialogID = nil
    }

    private func showRequest() {
        guard let request = turn.messages.first else { return }
        let dialog = Dialog(title: "Your request",
                            content: AnyView(HypeMessageBody(message: request, projectPath: projectPath,
                                                             textScale: textScale)),
                            actions: [.init(label: "Done", kind: .cancel)],
                            width: StageMetrics.captionWidth, isModal: true, fitsWindow: true)
        requestDialogID = dialog.id
        dialogs.show(dialog)
    }

    // MARK: - Map

    nonisolated static func mapHeight(in size: CGSize, focused: Bool = false) -> CGFloat {
        if focused { return StageMetrics.focusedMapHeight }
        return min(StageMetrics.mapMaxHeight,
            max(StageMetrics.mapMinHeight, size.height - StageMetrics.captionReserve - StageMetrics.tapeHeight))
    }

    nonisolated static func geometry(in size: CGSize, showsPlan: Bool) -> HypeMapGeometry {
        let sides = showsPlan ? (StageMetrics.sideColumn + Space.xl) * 2 : 0
        let room = max(0, size.width - sides)
        let scale = min(StageMetrics.maxScale, room / StageMetrics.mapWidth, size.height / StageMetrics.mapHeight)
        let top = max(0, (size.height - StageMetrics.mapHeight * scale) / 2)
        return HypeMapGeometry(centre: CGPoint(x: size.width / 2, y: top + StageMetrics.mapRise * scale), scale: scale)
    }

    private func map(_ snapshot: HypeTurn.Snapshot, layout: HypeMapLayout, showsPlan: Bool) -> some View {
        GeometryReader { proxy in
            let geometry = Self.geometry(in: proxy.size, showsPlan: showsPlan)
            let hovered = state.hoveredEvent.flatMap { id in turn.events.first { $0.id == id } }
            let scene = scene(snapshot, layout, geometry, hovered)
            ZStack(alignment: .topLeading) {
                HypeMap(scene: scene)
                ForEach(scene.files, id: \.path) { file in
                    HypeFileTarget(path: file.path, selected: state.pinned == file.path) {
                        state.pinned = file.path
                    } hover: { inside in
                        if inside { state.hoveredFile = file.path }
                        else if state.hoveredFile == file.path { state.hoveredFile = nil }
                    }
                    .position(geometry.point(file.node))
                }
                if let tip = state.hoveredFile.flatMap(snapshot.file), state.pinned == nil,
                   let node = layout.nodes[tip.path] {
                    Text(tip.path)
                        .font(Typography.data)
                        .foregroundStyle(Theme.Stage.ink)
                        .padding(Space.sm)
                        .surface(Theme.Stage.card, cornerRadius: Radius.control, border: Theme.Stage.rule)
                        .frame(maxWidth: min(StageMetrics.cardWidth, proxy.size.width))
                        .position(x: proxy.size.width / 2, y: max(Space.lg, geometry.point(node).y - Space.xxxl))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if showsPlan && turn.phase != .empty {
                    HStack(alignment: .top) {
                        work(snapshot, scene)
                            .frame(width: StageMetrics.sideColumn, alignment: .leading)
                        Spacer(minLength: 0)
                        if let plan = snapshot.plan {
                            ScrollView {
                                HypePlan(plan: plan, snapshot: snapshot, turn: turn, replaying: replaying, hue: scene.colour)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(width: StageMetrics.sideColumn)
                        }
                    }
                    .padding(.top, Space.xl)
                }
            }
            .motion(Motion.hover, value: state.hoveredFile)
        }
    }

    private func scene(_ snapshot: HypeTurn.Snapshot, _ layout: HypeMapLayout, _ geometry: HypeMapGeometry,
                       _ hovered: HypeTurn.Event?) -> HypeMapScene {
        var scene = HypeMapScene(turn: turn, snapshot: snapshot, layout: layout, geometry: geometry,
                                 replaying: replaying, hoveredFile: state.hoveredFile ?? state.pinned,
                                 hoveredEvent: hovered)
        if state.arrivals > 0 {
            for index in scene.files.indices { scene.files[index].delay = state.arrivals }
        }
        if trouble == .stalled, !replaying { scene.work = .waiting }
        scene.failures = state.failures
        scene.finishes = state.finishes
        scene.ignitions = state.ignitions
        return scene
    }

    private func work(_ snapshot: HypeTurn.Snapshot, _ scene: HypeMapScene) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Label(replaying ? "Replay" : trouble?.word ?? scene.work.word, systemImage: "circle.fill")
                .font(Typography.caption)
                .foregroundStyle(scene.colour)
                .contentTransition(.opacity)
            if let active = snapshot.active, active.isCall {
                Text(active.subject.isEmpty ? active.verb : active.subject)
                    .font(Typography.data)
                    .foregroundStyle(Theme.Stage.ink)
                    .lineLimit(4)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if let end = active.end {
                    Text(ElapsedTime.duration(end - active.start))
                        .font(Typography.data)
                        .foregroundStyle(Theme.Stage.secondaryInk)
                } else {
                    TickingReading(since: turn.started.addingTimeInterval(active.start),
                                   reading: { since, now in ElapsedTime.duration(now.timeIntervalSince(since)) }) { text in
                        Text(text).font(Typography.data).foregroundStyle(Theme.Stage.secondaryInk)
                    }
                }
                if let tail = active.tail ?? (active.outcome.isEmpty ? nil : active.outcome) {
                    Text(tail)
                        .font(Typography.caption)
                        .foregroundStyle(active.status == .failed ? Theme.CallKind.failed : Theme.Stage.secondaryInk)
                        .lineLimit(3)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func fileCard(in size: CGSize) -> some View {
        if turn.phase != .asking, let path = state.pinned, let file = turn.snapshot().file(path) {
            MenuContentScrollView(maxHeight: max(0, size.height - Space.xxl * 2)) {
                HypeFileCard(file: file, turn: turn, diff: diff,
                             openChange: { openChange(path) },
                             showInExplorer: { showInExplorer(path) }) { state.pinned = nil }
            }
            .frame(width: min(StageMetrics.cardWidth, max(0, size.width - Space.xxl * 2)))
            .focusBoundary(active: dialogs.current == nil && !menus.isOpen)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.popover(reduceMotion: reduceMotion))
        }
    }

    @ViewBuilder private var shortcuts: some View {
        if state.claimsEscape, dialogs.current == nil {
            Button("") { state.escape() }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
        if let allow, allowsReturn, turn.phase == .asking, dialogs.current == nil {
            Button("") { allow() }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

private struct HypeFileTarget: View {
    let path: String
    let selected: Bool
    let action: () -> Void
    let hover: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Color.clear
                .frame(width: StageMetrics.nodeReach * 2, height: StageMetrics.nodeReach * 2)
                .contentShape(Rectangle())
                .overlay { FocusRingStroke(focused: focused || selected) }
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onPointerHover(hover)
        .onChange(of: focused) { _, focused in hover(focused) }
        .accessibilityLabel("Inspect \(path)")
    }
}

extension HypeStage {
    func with(trouble: HypeTrouble?, canReview: Bool, notices: AnyView) -> HypeStage {
        var stage = self
        stage.trouble = trouble
        stage.canReview = canReview
        stage.notices = notices
        return stage
    }
}
