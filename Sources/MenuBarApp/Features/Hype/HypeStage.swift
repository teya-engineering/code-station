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
// something, holding a file's card open, reading the answer.
@MainActor @Observable
final class HypeStageState {
    // The event a replay stops at. Nil shows the turn as it is now.
    var scrub: Int?
    var hoveredEvent: String?
    var hoveredFile: String?
    var pinned: String?
    var drawerOpen = false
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

    // The turn the replay, the pin and the answer belong to.
    @ObservationIgnored private var promptID: UUID?

    // A replay only means something for the turn it was started in. The index is checked
    // each time it is read, since the turn can change while the stage is put away.
    func replay(in turn: HypeTurn) -> Int? {
        scrub.flatMap { turn.events.indices.contains($0) && $0 < turn.lastIndex ? $0 : nil }
    }

    // Called when the stage shows a turn. Whatever was left open for another turn is
    // put away.
    func follow(_ turn: HypeTurn) {
        guard promptID != turn.promptID else { return }
        promptID = turn.promptID
        scrub = nil
        pinned = nil
        drawerOpen = false
    }

    // A question from the agent takes the stage: the turn is stopped until it is answered,
    // so nothing may stand in front of it.
    func makeWayForQuestion() {
        scrub = nil
        pinned = nil
        drawerOpen = false
    }

    var claimsEscape: Bool { pinned != nil || scrub != nil || drawerOpen }

    // Escape puts away the nearest thing first: the card, then the replay, then the answer.
    func escape() {
        if pinned != nil {
            pinned = nil
        } else if scrub != nil {
            scrub = nil
        } else {
            drawerOpen = false
        }
    }

    func pick(_ index: Int, in turn: HypeTurn) {
        scrub = scrub == index || index >= turn.lastIndex ? nil : index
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

// The stage Hype mode draws in place of the transcript: the turn as a map, with the plan,
// the calls, the readings and a tape of the whole turn round it. It reads the turn it is
// given and changes nothing in the session.
struct HypeStage<Ask: View>: View {
    let turn: HypeTurn
    @Bindable var state: HypeStageState
    let agent: String
    let contextFraction: Double?
    let projectPath: String
    let textScale: CGFloat
    // The first lines of what a call changed in a file, for the file's card.
    let diff: (_ eventID: String, _ path: String) -> [ToolPresentation.Line]
    let reviewChanges: () -> Void
    let openChange: (String) -> Void
    let showInExplorer: (String) -> Void
    // Whether Return may answer the permission ask, which it may not while it is typing.
    let allowsReturn: Bool
    let allow: (() -> Void)?
    @ViewBuilder let ask: () -> Ask
    // What the runner says about the turn beyond running or done, and the way out of it.
    var trouble: HypeTrouble? = nil
    var canReview = false
    var notices: AnyView? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shake: CGFloat = 0

    private var replaying: Bool { state.replay(in: turn) != nil }

    var body: some View {
        let snapshot = turn.snapshot(upTo: state.replay(in: turn))
        let layout = HypeMapLayout(files: turn.snapshot().files.map(\.path))
        let now = Date()
        GeometryReader { proxy in
            let showsPlan = proxy.size.width >= StageMetrics.planMinWidth
            let geometry = Self.geometry(in: proxy.size, showsPlan: showsPlan, drawer: state.drawerOpen)
            let hovered = state.hoveredEvent.flatMap { id in turn.events.first { $0.id == id } }
            let scene = scene(snapshot, layout, geometry, hovered)
            ZStack(alignment: .topLeading) {
                RadialGradient(colors: [Theme.Stage.lit, Theme.Stage.dim, Theme.Stage.deep],
                               center: UnitPoint(x: geometry.core.x / max(proxy.size.width, 1),
                                                 y: geometry.core.y / max(proxy.size.height, 1)),
                               startRadius: 0, endRadius: max(proxy.size.width, proxy.size.height))
                HypeMap(scene: scene)
                pointer(scene)
                if let tip = state.hoveredFile.flatMap(snapshot.file), state.pinned == nil,
                   let node = layout.nodes[tip.path] {
                    fileTip(tip)
                        .fixedSize()
                        .position(x: geometry.point(node).x, y: geometry.point(node).y - Space.xxxl - Space.lg)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                VStack(spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        if showsPlan && turn.phase != .empty {
                            VStack(alignment: .leading, spacing: Space.xl) {
                                HypeAskedPlate(prompt: turn.prompt)
                                    .landingRings(state.plateLandings > 0 ? state.plateLandings : nil,
                                                  colour: Theme.Stage.ink, cornerRadius: Radius.card, reach: StageMetrics.plateReach)
                                if let plan = snapshot.plan {
                                    HypePlan(plan: plan, snapshot: snapshot, turn: turn, replaying: replaying,
                                             hue: scene.colour)
                                }
                            }
                            .frame(width: StageMetrics.leftColumn, alignment: .leading)
                        }
                        Spacer(minLength: 0)
                        if !state.drawerOpen && turn.phase != .empty {
                            VStack(alignment: .leading, spacing: Space.xl) {
                                HypeReadings(turn: turn, snapshot: snapshot, replaying: replaying,
                                             contextFraction: contextFraction)
                                HypeCalls(turn: turn, state: state)
                            }
                            .frame(width: StageMetrics.rightColumn, alignment: .leading)
                            .transition(.opacity)
                        }
                    }
                    .padding(Space.xxl)
                    .frame(maxHeight: .infinity, alignment: .top)
                    if turn.phase != .empty {
                        HypeTape(turn: turn, now: now, state: state)
                    }
                }
                centre(snapshot, scene)
                    .frame(width: min(StageMetrics.centreWidth, proxy.size.width - Space.xxl * 2))
                    .position(x: geometry.centre.x, y: geometry.foot)
                    .offset(y: Space.xxxl * 2)
                card(snapshot, in: proxy.size, geometry: geometry)
                if let notices {
                    notices
                        .frame(width: min(StageMetrics.cardWidth, proxy.size.width - Space.xxl * 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, StageMetrics.tapeHeight + Space.lg)
                }
                if state.drawerOpen {
                    HypeAnswer(turn: turn, snapshot: turn.snapshot(), agent: agent, projectPath: projectPath,
                               textScale: textScale, canReview: canReview, reviewChanges: reviewChanges) { state.drawerOpen = false }
                        .frame(width: min(StageMetrics.drawerWidth, proxy.size.width - Space.xxxl * 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        // The tape stays whole under it, so a replay can still be started.
                        .padding(.bottom, StageMetrics.tapeHeight)
                        .transition(.drawer(from: .trailing, reduceMotion: reduceMotion))
                }
            }
            .motion(Motion.stageShift, value: state.drawerOpen)
            .motion(Motion.reveal, value: state.pinned)
            .motion(Motion.hover, value: state.hoveredFile)
        }
        .clipped()
        .background(Theme.Stage.surface)
        .background(shortcuts)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hype mode. A live map of this turn.")
        .onAppear {
            state.follow(turn)
            if turn.phase == .asking { state.makeWayForQuestion() }
            state.ignitions += 1
        }
        .onChange(of: askID) { _, new in
            if new != nil { state.makeWayForQuestion() }
        }
        .task {
            // Files that turn up later land at once.
            try? await Task.sleep(for: .seconds(Motion.stageOpenDuration))
            state.arrivals = 0
        }
        .onChange(of: turn.snapshot().fails) { old, new in
            guard new > old else { return }
            state.failures += 1
            if !reduceMotion { withAnimation(Motion.shake) { shake += 1 } }
        }
        .onChange(of: turn.phase) { old, new in
            // The answer comes out by itself only for a turn seen ending, so opening the
            // stage on an old turn shows the map first.
            guard !old.hasEnded, old != .empty, new.hasEnded else {
                if !new.hasEnded { state.drawerOpen = false }
                return
            }
            if new == .done { state.finishes += 1 }
            state.scrub = nil
            if !turn.answer.isEmpty { state.drawerOpen = true }
        }
        .onChange(of: turn.promptID) { _, _ in state.follow(turn) }
    }

    // The question the turn is stopped on, so a second one arriving is seen as new.
    private var askID: String? {
        turn.phase == .asking ? turn.events.last?.id : nil
    }

    // MARK: - Map

    // The map keeps clear of the columns and of the answer when it is out, and is drawn
    // smaller in a small pane rather than cut off.
    static func geometry(in size: CGSize, showsPlan: Bool, drawer: Bool) -> HypeMapGeometry {
        let left = showsPlan ? StageMetrics.leftColumn : 0
        let right = drawer ? min(StageMetrics.drawerWidth, size.width - Space.xxxl * 2) : StageMetrics.rightColumn
        let room = max(0, size.width - left - right)
        let height = max(0, size.height - StageMetrics.tapeHeight)
        let fit = min(room / StageMetrics.mapWidth, height / StageMetrics.mapHeight)
        let scale = min(StageMetrics.maxScale, max(StageMetrics.minScale, fit))
        let top = max(0, (height - StageMetrics.mapHeight * scale) / 2)
        return HypeMapGeometry(centre: CGPoint(x: left + room / 2, y: top + StageMetrics.mapRise * scale),
                               scale: scale)
    }

    private func scene(_ snapshot: HypeTurn.Snapshot, _ layout: HypeMapLayout, _ geometry: HypeMapGeometry,
                       _ hovered: HypeTurn.Event?) -> HypeMapScene {
        var scene = HypeMapScene(turn: turn, snapshot: snapshot, layout: layout, geometry: geometry,
                                 replaying: replaying, hoveredFile: state.hoveredFile ?? state.pinned,
                                 hoveredEvent: hovered)
        if state.arrivals > 0 {
            for index in scene.files.indices { scene.files[index].delay = state.arrivals }
        }
        // An agent gone quiet is waiting on the person, not thinking.
        if trouble == .stalled, !replaying { scene.work = .waiting }
        scene.failures = state.failures
        scene.finishes = state.finishes
        scene.ignitions = state.ignitions
        return scene
    }

    // The map is one drawing, so the pointer is matched to the nearest file by hand.
    private func pointer(_ scene: HypeMapScene) -> some View {
        func file(at point: CGPoint) -> String? {
            let reach = StageMetrics.nodeReach
            return scene.files
                .map { (path: $0.path, at: scene.geometry.point($0.node)) }
                .map { (path: $0.path, distance: hypot($0.at.x - point.x, $0.at.y - point.y)) }
                .filter { $0.distance <= reach }
                .min { $0.distance < $1.distance }?.path
        }
        return Color.clear
            .contentShape(Rectangle())
            .onPointerMove { point in
                let over = point.flatMap(file(at:))
                if state.hoveredFile != over { state.hoveredFile = over }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                let path = file(at: tap.location)
                state.pinned = state.pinned == path ? nil : path
            })
            .accessibilityHidden(true)
    }

    private func fileTip(_ file: HypeTurn.FileState) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(file.path)
                .font(Typography.data)
                .foregroundStyle(Theme.Stage.ink)
            Text(file.facts)
                .font(Typography.caption)
                .foregroundStyle(Theme.Stage.secondaryInk)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .surface(Theme.Stage.card, cornerRadius: Radius.control, border: Theme.Stage.rule)
    }

    // MARK: - Centre

    // What is in hand right now, in full: the state in a word, the call or the agent's
    // sentence, and how long it has taken.
    @ViewBuilder
    private func centre(_ snapshot: HypeTurn.Snapshot, _ scene: HypeMapScene) -> some View {
        let active = snapshot.active
        let asking = turn.phase == .asking
        Tweened(progress: shake) { progress in
            VStack(spacing: Space.md) {
                if turn.phase == .empty {
                    Text("Ask \(agent) anything to light the map.")
                        .font(Typography.title)
                        .foregroundStyle(Theme.Stage.secondaryInk)
                } else if !asking && state.pinned == nil {
                    HStack(spacing: Space.md) {
                        Circle()
                            .fill(scene.colour)
                            .frame(width: Space.sm, height: Space.sm)
                        Text(replaying ? "Replay, \(position(snapshot))" : trouble?.word ?? scene.work.word)
                            .capsText()
                            .foregroundStyle(scene.colour)
                            .contentTransition(.opacity)
                        timing(active)
                    }
                    if let active { subject(active, snapshot) }
                    if !replaying, turn.phase.hasEnded, !state.drawerOpen, !turn.answer.isEmpty {
                        ActionButton(title: "Read the answer", tone: .outlined, height: ControlHeight.md,
                                     trailingIcon: "arrow.right") { state.drawerOpen = true }
                            .padding(.top, Space.xs)
                    }
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .offset(x: TurnMotion.shake(TurnMotion.stage(progress)))
        }
        .motion(Motion.reveal, value: snapshot.active?.id)
        .accessibilityElement(children: .combine)
    }

    private func position(_ snapshot: HypeTurn.Snapshot) -> String {
        "call \(snapshot.calls) of \(turn.snapshot().calls)"
    }

    @ViewBuilder
    private func timing(_ active: HypeTurn.Event?) -> some View {
        if !replaying, turn.phase.hasEnded {
            reading(HypeTurn.clock(turn.elapsed(at: .now)))
        } else if let active {
            if let end = active.end {
                reading(ElapsedTime.duration(end - active.start))
            } else {
                TickingReading(since: turn.started.addingTimeInterval(active.start),
                               reading: { since, now in ElapsedTime.duration(now.timeIntervalSince(since)) },
                               label: reading)
            }
        }
    }

    private func reading(_ text: String) -> some View {
        Text(text)
            .font(Typography.data)
            .monospacedDigit()
            .foregroundStyle(Theme.Stage.tertiaryInk)
    }

    @ViewBuilder
    private func subject(_ active: HypeTurn.Event, _ snapshot: HypeTurn.Snapshot) -> some View {
        if let say = active.say {
            Text(say)
                .font(.serif(Typography.Size.title))
                .foregroundStyle(Theme.Stage.ink)
                .lineLimit(3)
        } else {
            Text(active.subject.isEmpty ? active.verb : active.subject)
                .font(.mono(Typography.Size.wordmark, .medium))
                .foregroundStyle(Theme.Stage.ink)
                .lineLimit(2)
                .truncationMode(.middle)
            if let tail = active.tail {
                Text(tail)
                    .font(Typography.data)
                    .foregroundStyle(Theme.Stage.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if !active.outcome.isEmpty, active.status != .running {
                Text(active.outcome)
                    .font(Typography.data)
                    .foregroundStyle(active.status == .failed ? Theme.CallKind.failed : Theme.Stage.secondaryInk)
                    .lineLimit(1)
            }
            if !snapshot.say.isEmpty {
                Text(snapshot.say)
                    .font(.serif(Typography.Size.body, .regular))
                    .foregroundStyle(Theme.Stage.secondaryInk)
                    .lineLimit(2)
            }
        }
    }

    // MARK: - Cards

    // One card at a time takes the middle of the stage: the question the turn is stopped
    // on, or the file the person pinned.
    @ViewBuilder
    private func card(_ snapshot: HypeTurn.Snapshot, in size: CGSize, geometry: HypeMapGeometry) -> some View {
        let width = min(StageMetrics.cardWidth, size.width - Space.xxl * 2)
        let room = max(0, size.height - StageMetrics.tapeHeight - Space.xxl * 2)
        Group {
            // The question comes first: the turn cannot go on until it is answered.
            if turn.phase == .asking {
                ScrollView {
                    ask()
                }
                .scrollBounceBehavior(.basedOnSize)
                .padding(Space.card)
                .surface(Theme.Stage.card, cornerRadius: Radius.floating, border: Theme.Stage.rule)
                .transition(.popover(reduceMotion: reduceMotion))
            } else if let path = state.pinned, let file = turn.snapshot().file(path) {
                HypeFileCard(file: file, turn: turn, diff: diff,
                             openChange: { openChange(path) },
                             showInExplorer: { showInExplorer(path) }) { state.pinned = nil }
                    .transition(.popover(reduceMotion: reduceMotion))
            }
        }
        .frame(width: width)
        .frame(maxHeight: room)
        .fixedSize(horizontal: false, vertical: true)
        .position(x: geometry.centre.x, y: Space.xxl + room / 2)
        .motion(Motion.reveal, value: turn.phase == .asking)
    }

    // MARK: - Keys

    // Escape and Return are taken only while the stage has a use for them, so the turn
    // can still be stopped with Escape the rest of the time.
    @ViewBuilder private var shortcuts: some View {
        if state.claimsEscape {
            Button("") { state.escape() }
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
        if let allow, allowsReturn, turn.phase == .asking {
            Button("") { allow() }
                .keyboardShortcut(.return, modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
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
