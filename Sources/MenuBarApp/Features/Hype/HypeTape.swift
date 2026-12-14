import SwiftUI

// Where everything on the tape stands at one moment. The drawing, the pointer and the
// call card all ask this, so a block is picked exactly where it is drawn.
struct HypeTapeLayout: Equatable {
    // The lens under the pointer. It pulls the tape apart round its centre and leaves
    // both of its ends where they were, so nothing outside it moves.
    struct Lens: Equatable {
        var centre: CGFloat
        var strength: CGFloat = 1
    }

    var width: CGFloat
    // How long the turn has run, and how much time the tape shows.
    var total: TimeInterval
    var span: TimeInterval
    var lens: Lens?

    init(total: TimeInterval, ended: Bool, width: CGFloat, lens: Lens? = nil) {
        self.width = width
        self.total = max(0, total)
        // A turn that is over fills the line. One still going keeps room ahead of it.
        span = max(StageMetrics.tapeMinSpan, ended ? self.total : self.total * StageMetrics.tapeLead)
        self.lens = lens
    }

    func warp(_ x: CGFloat) -> CGFloat {
        guard let lens, lens.strength > 0.002 else { return x }
        let reach = StageMetrics.tapeLensReach
        let offset = x - lens.centre
        guard abs(offset) < reach else { return x }
        let pull = StageMetrics.tapeLensStrength * lens.strength
        let share = abs(offset) / reach
        return lens.centre + (offset < 0 ? -1 : 1) * reach * (pull + 1) * share / (pull * share + 1)
    }

    // How deep inside the lens a point is, from none at its ends to all at its centre.
    func nearness(_ x: CGFloat) -> CGFloat {
        guard let lens else { return 0 }
        let share = min(1, abs(x - lens.centre) / StageMetrics.tapeLensReach)
        let fall = cos(share * .pi / 2)
        return fall * fall * lens.strength
    }

    func x(_ time: TimeInterval) -> CGFloat {
        warp(CGFloat(min(max(time, 0), span) / span) * width)
    }

    // The live edge: the end of the turn so far.
    var live: CGFloat { x(total) }

    func frame(of event: HypeTurn.Event) -> (x: CGFloat, width: CGFloat) {
        let start = min(event.start, span)
        let end = min(max(event.end ?? total, start), span)
        let from = x(start)
        return (from, max(StageMetrics.tapeMinBlock, x(end) - from))
    }

    // Where the head stands: at the end of the call a replay is stopped on, or at the
    // live edge.
    func head(scrub: Int?, in events: [HypeTurn.Event]) -> CGFloat {
        guard let scrub, events.indices.contains(scrub) else { return live }
        let frame = frame(of: events[scrub])
        return frame.x + frame.width
    }

    // The call under a point on the tape. A call wins over the thought it cut short.
    func index(at x: CGFloat, in events: [HypeTurn.Event]) -> Int? {
        let under = events.indices.filter { index in
            let frame = frame(of: events[index])
            return x >= frame.x - Space.xxs && x <= frame.x + frame.width + Space.xxs
        }
        return under.last { events[$0].isCall } ?? under.last
    }

    // The time between two marks that carry a reading, picked so they never crowd.
    var rulerStep: TimeInterval {
        let steps: [TimeInterval] = [5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
        return steps.first { CGFloat($0 / span) * width >= StageMetrics.tapeTickGap } ?? 3600
    }

    var minorStep: TimeInterval {
        let step = rulerStep
        return step / (step.truncatingRemainder(dividingBy: 4) == 0 ? 4 : 5)
    }
}

// Everything the tape draws at one moment. A value, so the drawing is only touched when
// something on it really changed.
struct HypeTapeScene: Equatable {
    enum Tone: Equatable {
        case ink, failed, done
        case kind(Theme.CallKind)

        var colour: Color {
            switch self {
            case .ink: Theme.Stage.ink
            case .failed: Theme.CallKind.failed
            case .done: Theme.CallKind.done
            case .kind(let kind): kind.colour
            }
        }
    }

    enum Phase: Equatable {
        case live, asking
        // Over, and whether it ended well. Only a turn that did is celebrated.
        case ended(well: Bool)
    }

    struct Chapter: Equatable {
        enum Place: Equatable { case past, current, later }
        var step: Int
        var title: String
        var start: TimeInterval
        var place = Place.past
    }

    // What the tab riding the head says.
    struct Flag: Equatable {
        enum Time: Equatable {
            case none
            case fixed(String)
            // Counts up from this many seconds into the turn.
            case since(TimeInterval)
        }
        var verb: String
        var subject: String
        var tone = Tone.ink
        var time = Time.none
    }

    var events: [HypeTurn.Event] = []
    var started = Date.distantPast
    // How long the turn ran, once it is over.
    var ended: TimeInterval?
    var phase = Phase.live
    // The event a replay is stopped on.
    var scrub: Int?
    var lit: Set<String> = []
    var chapters: [Chapter] = []
    var flag: Flag?
    var headTone = Tone.ink
    // Each new value plays the finish once.
    var finishes = 0

    static func tone(of event: HypeTurn.Event) -> Tone {
        event.status == .failed ? .failed : .kind(event.kind)
    }

    init() {}

    init(turn: HypeTurn, now: Date, scrub: Int?, hoveredEvent: String?, hoveredFile: String?, finishes: Int) {
        events = turn.events
        started = turn.started
        ended = turn.phase.hasEnded ? turn.elapsed(at: now) : nil
        phase = turn.phase.hasEnded ? .ended(well: turn.phase == .done) : turn.phase == .asking ? .asking : .live
        self.scrub = scrub
        self.finishes = finishes

        // Blocks that touch the same file light together, with the file on the map.
        var files: Set<String> = []
        if let hoveredFile { files.insert(hoveredFile) }
        if let hovered = hoveredEvent.flatMap({ id in events.first { $0.id == id } }) {
            lit.insert(hovered.id)
            if let file = hovered.file { files.insert(file) }
            files.formUnion(hovered.touches.map(\.path))
        }
        if let scrub, events.indices.contains(scrub) { lit.insert(events[scrub].id) }
        if !files.isEmpty {
            for event in events
            where event.file.map(files.contains) == true || event.touches.contains(where: { files.contains($0.path) }) {
                lit.insert(event.id)
            }
        }

        let starts = turn.stepStarts
        chapters = starts.enumerated().map { place, start in
            let title = turn.plans.last { $0.at <= start.event }
                .flatMap { $0.steps.indices.contains(start.step) ? $0.steps[start.step].title : nil }
            var chapter = Chapter(step: start.step, title: title ?? "Step \(start.step + 1)",
                                  start: events[start.event].start)
            let next = place + 1 < starts.count ? starts[place + 1].event : nil
            if let scrub {
                chapter.place = start.event > scrub ? .later : next.map { $0 > scrub } ?? true ? .current : .past
            } else {
                chapter.place = next == nil ? .current : .past
            }
            return chapter
        }

        if let scrub, events.indices.contains(scrub) {
            let event = events[scrub]
            let calls = events.indices.filter { events[$0].isCall }
            headTone = Self.tone(of: event)
            flag = Flag(verb: event.verb,
                        subject: "call \(calls.count { $0 <= scrub }) of \(calls.count)",
                        tone: headTone,
                        time: .fixed(HypeTurn.clock(min(event.end ?? event.start, turn.elapsed(at: now)))))
        } else if case .ended(let well) = phase {
            headTone = well ? .done : .ink
        } else if let active = turn.snapshot().active, active.status == .running {
            headTone = .kind(active.kind)
            let subject = switch active.kind {
            case .thinking: "thinking"
            case .waiting: "waiting for you"
            default: active.subject
            }
            flag = Flag(verb: active.verb, subject: subject, tone: headTone, time: .since(active.start))
        } else {
            // Between two calls the agent is working out what to do next.
            flag = Flag(verb: "THINK", subject: "thinking")
        }
    }
}

// The whole turn on one line of time, in three rows: the steps of the plan as chapters,
// a block for each call as wide as the call was long and in the colour of its kind, and
// a ruler under them. It is read only: a click or a drag replays the turn up to a call.
struct HypeTape: View {
    let turn: HypeTurn
    let now: Date
    @Bindable var state: HypeStageState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var total: TimeInterval { turn.elapsed(at: now) }
    // The replay's place, checked against this turn.
    private var scrub: Int? { state.replay(in: turn) }

    var body: some View {
        HStack(spacing: Space.xxl) {
            info
                .frame(width: StageMetrics.tapeInfo, alignment: .leading)
            HypeTapeTrack(turn: turn, now: now, state: state)
            word
                .frame(width: StageMetrics.tapeState, alignment: .trailing)
        }
        .padding(.horizontal, Space.xxxl)
        .frame(height: StageMetrics.tapeHeight)
        .background(Theme.Stage.deep.opacity(0.72))
        .overlay(alignment: .top) { Hairline(Theme.Stage.rule) }
    }

    // MARK: - Clock

    private var info: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(scrub == nil ? "Turn" : "Replay")
                .capsText()
                .foregroundStyle(scrub == nil ? Theme.Stage.tertiaryInk : Theme.CallKind.waiting.colour)
                .contentTransition(.opacity)
            clock
            // The live time, kept under a replay's own so the turn is never lost sight of.
            ticking(prefix: "of ") { text in
                Text(text)
                    .font(Typography.data)
                    .monospacedDigit()
                    .foregroundStyle(Theme.Stage.tertiaryInk)
            }
            .opacity(scrub == nil ? 0 : 1)
            .accessibilityHidden(scrub == nil)
        }
        .motion(Motion.control, value: scrub == nil)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var clock: some View {
        let label: (String) -> AnyView = { text in
            AnyView(Text(text)
                .font(.mono(Typography.Size.display, .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.Stage.ink)
                .contentTransition(.numericText())
                .motion(Motion.control, value: text))
        }
        if let scrub, turn.events.indices.contains(scrub) {
            label(HypeTurn.clock(min(turn.events[scrub].end ?? turn.events[scrub].start, total)))
        } else {
            ticking(label: label)
        }
    }

    // The turn's own time: counting while it runs, still once it is over.
    @ViewBuilder
    private func ticking<Label: View>(prefix: String = "", label: @escaping (String) -> Label) -> some View {
        if turn.phase.hasEnded {
            label(prefix + HypeTurn.clock(total))
        } else {
            TickingReading(since: turn.started,
                           reading: { since, now in prefix + HypeTurn.clock(now.timeIntervalSince(since)) },
                           label: label)
        }
    }

    // MARK: - State

    // Live, needs you, ended, or the way back from a replay. Always a word, never only
    // a colour.
    @ViewBuilder private var word: some View {
        Group {
            if scrub != nil {
                ActionButton(title: "Return to live", tone: .outlined, height: ControlHeight.md,
                             shortcut: "esc") { state.returnToLive() }
                    .transition(.popover(reduceMotion: reduceMotion))
            } else {
                HStack(spacing: Space.md) {
                    switch turn.phase {
                    case .done:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: StageMetrics.tapeMark))
                            .foregroundStyle(Theme.CallKind.done)
                    case .stopped, .failed, .empty:
                        Circle().fill(Theme.Stage.tertiaryInk).frame(width: Space.md, height: Space.md)
                    case .asking:
                        PulsingDot(colour: Theme.CallKind.waiting.colour, size: Space.md)
                    case .running:
                        PulsingDot(colour: Theme.CallKind.done, size: Space.md)
                    }
                    Text(turn.phase.hasEnded ? "Ended" : turn.phase == .asking ? "Needs you" : "Live")
                        .capsText()
                        .foregroundStyle(turn.phase == .asking ? Theme.CallKind.waiting.colour : Theme.Stage.secondaryInk)
                }
                .id(turn.phase)
                .transition(.popover(reduceMotion: reduceMotion))
                .accessibilityElement(children: .combine)
            }
        }
        .motion(Motion.reveal, value: scrub == nil)
        .motion(Motion.reveal, value: turn.phase)
    }
}

// The line of time itself. The drawing is Core Animation's, so the lens and the live
// edge cost SwiftUI nothing per frame. This takes the pointer and the keys and shows the
// card for the call under the pointer.
private struct HypeTapeTrack: View {
    let turn: HypeTurn
    let now: Date
    @Bindable var state: HypeStageState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var pointer: CGFloat?
    // The call a drag last stopped on. Nil while nothing is being dragged.
    @State private var dragged: Int?

    private var total: TimeInterval { turn.elapsed(at: now) }
    private var scrub: Int? { state.replay(in: turn) }
    private var asking: Bool { turn.phase == .asking }
    private var callIndices: [Int] { turn.events.indices.filter { turn.events[$0].isCall } }

    // A question stops the turn, so the tape spreads for nobody until it is answered.
    private var lensPointer: CGFloat? { reduceMotion || asking ? nil : pointer }

    private func layout(in width: CGFloat) -> HypeTapeLayout {
        HypeTapeLayout(total: total, ended: turn.phase.hasEnded, width: width,
                       lens: lensPointer.map { .init(centre: $0) })
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(in: proxy.size.width)
            HypeTapeDrawing(scene: HypeTapeScene(turn: turn, now: now, scrub: scrub,
                                                 hoveredEvent: state.hoveredEvent, hoveredFile: state.hoveredFile,
                                                 finishes: state.finishes),
                            pointer: lensPointer, moving: !reduceMotion)
                .padding(.top, -StageMetrics.tapeFlagRoom)
                .padding(.horizontal, -StageMetrics.tapeBleed)
                .allowsHitTesting(false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onPointerMove { point in point.map { hover($0.x, layout) } ?? leave() }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag($0.location.x, layout) }
                    .onEnded { value in
                        dragged = nil
                        if !CGRect(origin: .zero, size: proxy.size).contains(value.location) { leave() }
                    })
                .overlay(alignment: .topLeading) { card(layout) }
        }
        .overlay {
            FocusRingStroke(focused: focused, cornerRadius: Radius.card)
                .padding(.vertical, Space.sm)
                .padding(.horizontal, -Space.md)
        }
        .focusable(!turn.events.isEmpty && !asking)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.home) { jump(to: callIndices.first) }
        .onKeyPress(.end) { jump(to: nil) }
        .accessibilityElement()
        .accessibilityLabel("Tape of the turn")
        .accessibilityValue(spoken)
        .accessibilityHint(asking ? "Answer the question to use the tape" : "")
        .accessibilityAdjustableAction { direction in
            _ = step(direction == .increment ? 1 : -1)
        }
    }

    // MARK: - Pointer

    private func hover(_ x: CGFloat, _ layout: HypeTapeLayout) {
        if pointer != x { pointer = x }
        // The centre of the lens stays put, so the call under the pointer is the same
        // one whether the tape is spread or not.
        let over = layout.index(at: x, in: turn.events).map { turn.events[$0].id }
        if state.hoveredEvent != over { state.hoveredEvent = over }
    }

    private func leave() {
        guard dragged == nil else { return }
        pointer = nil
        if state.hoveredEvent != nil { state.hoveredEvent = nil }
    }

    // A press picks the call under it, and picking it again returns to live. While the
    // press is held the replay follows the pointer along the tape.
    private func drag(_ x: CGFloat, _ layout: HypeTapeLayout) {
        guard !asking else { return }
        hover(min(max(x, 0), layout.width), layout)
        guard let index = layout.index(at: x, in: turn.events) else { return }
        if dragged == nil {
            state.pick(index, in: turn)
        } else if dragged != index {
            state.scrub(to: index, in: turn)
        }
        dragged = index
    }

    // MARK: - Keys

    private var spoken: String {
        let at = scrub ?? turn.lastIndex
        guard turn.events.indices.contains(at) else { return "empty" }
        let place = callIndices.filter { $0 <= at }.count
        return "\(scrub == nil ? "live" : "replay"), call \(place) of \(callIndices.count), \(turn.events[at].spoken)"
    }

    private func step(_ direction: Int) -> KeyPress.Result {
        let calls = callIndices
        guard !calls.isEmpty, !asking else { return .ignored }
        let at = scrub ?? turn.lastIndex
        let next = direction < 0 ? calls.last { $0 < at } : calls.first { $0 > at }
        // Stepping past the newest call is going back to live.
        if let next { state.scrub(to: next, in: turn) } else if direction > 0 { state.returnToLive() }
        return .handled
    }

    private func jump(to index: Int?) -> KeyPress.Result {
        guard !asking else { return .ignored }
        if let index { state.scrub(to: index, in: turn) } else { state.returnToLive() }
        return .handled
    }

    // MARK: - Call card

    @ViewBuilder
    private func card(_ layout: HypeTapeLayout) -> some View {
        let index = state.hoveredEvent.flatMap { id in turn.events.firstIndex { $0.id == id } }
        ZStack(alignment: .topLeading) {
            if let index {
                let frame = layout.frame(of: turn.events[index])
                let width = min(StageMetrics.tapeCard, layout.width)
                HypeTapeCard(event: turn.events[index], turn: turn, hint: hint(for: index))
                    .frame(width: width)
                    .offset(x: min(max(0, frame.x + frame.width / 2 - width / 2), layout.width - width))
                    .transition(.popover(reduceMotion: reduceMotion))
            }
        }
        // The card stands on the flag's room, clear of the tape and of the head's tab.
        .alignmentGuide(.top) { $0[.bottom] + StageMetrics.tapeFlagRoom + Space.md }
        .motion(Motion.reveal, value: index == nil)
        .motion(Motion.control, value: index)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func hint(for index: Int) -> String? {
        if asking { return "Answer the question to use the tape" }
        if scrub == index { return "Click again to return to live" }
        if index >= turn.lastIndex { return scrub == nil ? nil : "Click to return to live" }
        return "Click to replay the turn up to here"
    }
}

// What one call was: its verb and subject, when it began, how long it ran, how it
// ended, the step of the plan it belongs to, and what a click on it does.
private struct HypeTapeCard: View {
    let event: HypeTurn.Event
    let turn: HypeTurn
    let hint: String?

    private var running: Bool { event.status == .running }
    private var colour: Color { HypeTapeScene.tone(of: event).colour }

    // The state in a word, so a failed call is never told by red alone.
    private var status: String {
        switch event.status {
        case .running: event.kind == .waiting ? "waiting" : "running"
        case .failed: "failed"
        case .interrupted: "interrupted"
        case .done: "done"
        }
    }

    private var subject: String {
        if !event.subject.isEmpty { return event.subject }
        return event.say.flatMap { $0.isEmpty ? nil : $0 } ?? event.verb.capitalized
    }

    private var step: (number: Int, title: String)? {
        guard let step = event.step, let index = turn.events.firstIndex(where: { $0.id == event.id }),
              let plan = turn.plans.last(where: { $0.at <= index }), plan.steps.indices.contains(step) else { return nil }
        return (step + 1, plan.steps[step].title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                RoundedRectangle(cornerRadius: Space.xxs)
                    .fill(colour)
                    .frame(width: Space.md, height: Space.md)
                Text(event.verb)
                    .capsText()
                    .foregroundStyle(colour)
                Spacer(minLength: Space.md)
                Text(status)
                    .font(.mono(Typography.Size.micro, event.status == .failed ? .semibold : .regular))
                    .foregroundStyle(event.status == .failed ? Theme.CallKind.failed : Theme.Stage.tertiaryInk)
            }
            Text(subject)
                .font(.mono(Typography.Size.detail, .medium))
                .foregroundStyle(Theme.Stage.ink)
                .lineLimit(4)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.lg, verticalSpacing: Space.xxs) {
                GridRow {
                    name("Began")
                    HStack(spacing: Space.xs) {
                        value("\(HypeTurn.clock(event.start)), \(running ? "running for" : "ran")")
                        if let end = event.end, !running {
                            value(ElapsedTime.duration(end - event.start))
                        } else if running {
                            TickingReading(since: turn.started.addingTimeInterval(event.start),
                                           reading: { since, now in ElapsedTime.reading(now.timeIntervalSince(since)) },
                                           label: value)
                        }
                    }
                }
                if !running, !event.outcome.isEmpty {
                    GridRow {
                        name(event.added == nil ? "Result" : "Lines")
                        value(event.outcome)
                    }
                }
                if let step {
                    GridRow {
                        name("Step \(step.number)")
                        Text(step.title)
                            .font(Typography.caption)
                            .foregroundStyle(Theme.Stage.ink)
                            .lineLimit(2)
                    }
                }
            }
            if let hint {
                Hairline(Theme.Stage.rule)
                Text(hint)
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.secondaryInk)
            }
        }
        .padding(Space.card)
        .surface(Theme.Stage.card, cornerRadius: Radius.floating, border: Theme.Stage.rule)
        .background(Theme.Stage.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
        .elevation(.floating)
    }

    private func name(_ text: String) -> some View {
        Text(text)
            .font(Typography.caption)
            .foregroundStyle(Theme.Stage.tertiaryInk)
    }

    private func value(_ text: String) -> Text {
        Text(text)
            .font(Typography.data)
            .foregroundStyle(Theme.Stage.ink)
    }
}

private struct HypeTapeDrawing: NSViewRepresentable {
    let scene: HypeTapeScene
    let pointer: CGFloat?
    let moving: Bool

    func makeNSView(context: Context) -> HypeTapeView { HypeTapeView() }

    func updateNSView(_ view: HypeTapeView, context: Context) {
        let environment = context.environment
        func resolved(_ colour: Color) -> CGColor { colour.resolve(in: environment).cgColor }
        let kinds: [Theme.CallKind] = [.read, .search, .change, .command, .thinking, .waiting, .other]
        view.palette = .init(ink: resolved(Theme.Stage.ink),
                             card: resolved(Theme.Stage.card),
                             lit: resolved(Theme.Stage.lit),
                             onMark: resolved(Theme.Stage.onMark),
                             failed: resolved(Theme.CallKind.failed),
                             done: resolved(Theme.CallKind.done),
                             kinds: Dictionary(uniqueKeysWithValues: kinds.map { ($0, resolved($0.colour)) }),
                             isDark: environment.colorScheme == .dark)
        view.update(scene, moving: moving)
        view.point(at: pointer)
    }
}
