import SwiftUI

// The label over each part of the stage.
private struct StageLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .capsText()
            .foregroundStyle(Theme.Stage.tertiaryInk)
    }
}

// MARK: - You asked

// The prompt the turn is answering, kept in sight on the user bubble's own colour.
struct HypeAskedPlate: View {
    let prompt: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            StageLabel(text: "You asked")
            Text(prompt.trimmed)
                .font(Typography.detail)
                .foregroundStyle(Theme.Stage.ink)
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.card)
        .surface(Theme.Stage.asked, cornerRadius: Radius.card, border: Theme.Stage.rule)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Plan

// The agent's own todo list. A tick for a step that is done, a breathing ring for the one
// in hand with dashes running down the line under it, and words for anything left undone.
struct HypePlan: View {
    let plan: HypeTurn.Plan
    let snapshot: HypeTurn.Snapshot
    let turn: HypeTurn
    let replaying: Bool
    let hue: Color

    private var asking: Bool { turn.phase == .asking && !replaying }
    // A turn that ended early leaves the rest of its plan undone.
    private var cutShort: Bool { !replaying && (turn.phase == .stopped || turn.phase == .failed) }
    // A turn that is over has no step in hand, whatever its list was left saying.
    private var working: Bool { replaying || !turn.phase.hasEnded }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                StageLabel(text: "Plan")
                Spacer()
                Text("\(plan.doneCount) of \(plan.steps.count)")
                    .font(Typography.data)
                    .foregroundStyle(Theme.Stage.tertiaryInk)
                    .contentTransition(.numericText())
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                    row(step, index: index, isLast: index == plan.steps.count - 1)
                }
            }
        }
        .motion(Motion.control, value: plan)
    }

    private func row(_ step: HypeTurn.Step, index: Int, isLast: Bool) -> some View {
        let notRun = cutShort && step.state != .done
        let current = step.state == .current && !notRun
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                mark(step, current: current)
                    .frame(width: StageMetrics.planMark, height: StageMetrics.planMark)
                if !isLast {
                    Hairline(Theme.Stage.rule, axis: .vertical)
                        .frame(maxHeight: .infinity)
                        .overlay {
                            if current && working && !asking { FlowingDashes(colour: hue, lineWidth: StageMetrics.line) }
                        }
                }
            }
            .frame(width: StageMetrics.planGutter)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(step.title)
                    .font(Typography.detail)
                    .foregroundStyle(step.state == .pending || notRun ? Theme.Stage.secondaryInk : Theme.Stage.ink)
                    .strikethrough(notRun)
                    .lineLimit(2)
                if let note = note(step, index: index, notRun: notRun, current: current) {
                    Text(note)
                        .font(Typography.caption)
                        .foregroundStyle(current && asking ? Theme.CallKind.waiting.colour : Theme.Stage.tertiaryInk)
                }
            }
            .padding(.bottom, isLast ? 0 : Space.lg)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityValue(notRun ? "not run" : step.state == .done ? "done" : current ? "in progress" : "to do")
    }

    private func note(_ step: HypeTurn.Step, index: Int, notRun: Bool, current: Bool) -> String? {
        if notRun { return "not run" }
        if current && asking { return "waiting for you" }
        guard let calls = snapshot.stepCalls[index], calls > 0 else { return nil }
        return calls == 1 ? "1 call" : "\(calls) calls"
    }

    @ViewBuilder
    private func mark(_ step: HypeTurn.Step, current: Bool) -> some View {
        if step.state == .done {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: StageMetrics.planMark))
                .foregroundStyle(Theme.CallKind.done)
                .transition(.opacity)
        } else if current && !working {
            Circle()
                .fill(Theme.Stage.secondaryInk)
                .padding(Space.xs)
        } else if current {
            PulsingDot(colour: asking ? Theme.CallKind.waiting.colour : hue, size: Space.md)
        } else {
            Circle()
                .stroke(Theme.Stage.tertiaryInk, lineWidth: 1)
                .padding(Space.xxs)
        }
    }
}

// MARK: - Readings

// The turn in figures: how long, how full the context is, how many calls, and how much
// was changed.
struct HypeReadings: View {
    let turn: HypeTurn
    let snapshot: HypeTurn.Snapshot
    let replaying: Bool
    let contextFraction: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    StageLabel(text: replaying ? "At" : "Elapsed")
                    elapsed
                }
                Spacer()
                if let contextFraction {
                    ProgressRing(fraction: contextFraction, size: StageMetrics.contextRing, lineWidth: Space.xs)
                        .overlay {
                            Text("\(Int((contextFraction * 100).rounded()))%")
                                .font(Typography.micro)
                                .foregroundStyle(Theme.Stage.secondaryInk)
                        }
                        .accessibilityElement()
                        .accessibilityLabel("Context")
                        .accessibilityValue("\(Int((contextFraction * 100).rounded())) percent used")
                }
            }
            HStack(alignment: .top, spacing: Space.xl) {
                figure("Calls", "\(snapshot.calls)")
                figure("Files", "\(snapshot.changedFiles)")
                VStack(alignment: .leading, spacing: Space.xxs) {
                    StageLabel(text: "Lines")
                    HStack(spacing: Space.xs) {
                        Text(verbatim: "+\(snapshot.added)").foregroundStyle(Theme.CallKind.change.colour)
                        Text(verbatim: "−\(snapshot.removed)").foregroundStyle(Theme.CallKind.failed)
                    }
                    .font(.mono(Typography.Size.body, .semibold))
                    .contentTransition(.numericText())
                }
                .accessibilityElement(children: .combine)
            }
        }
        .motion(Motion.control, value: snapshot.calls)
    }

    @ViewBuilder private var elapsed: some View {
        let label: (String) -> Text = { text in
            Text(text)
                .font(.serif(Typography.Size.display))
                .monospacedDigit()
                .foregroundStyle(Theme.Stage.ink)
        }
        if replaying, let active = snapshot.active {
            label(HypeTurn.clock(active.start))
        } else if turn.phase.hasEnded {
            label(HypeTurn.clock(turn.elapsed(at: .now)))
        } else {
            TickingReading(since: turn.started,
                           reading: { since, now in HypeTurn.clock(now.timeIntervalSince(since)) },
                           label: label)
        }
    }

    private func figure(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            StageLabel(text: name)
            Text(value)
                .font(.serif(Typography.Size.title))
                .monospacedDigit()
                .foregroundStyle(Theme.Stage.ink)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Calls

// Every call of the turn as a row, in the order it was made and with the outcome its
// receipt in the transcript ends on. This is the map said as a list, so it is the part a
// keyboard and a screen reader use.
struct HypeCalls: View {
    let turn: HypeTurn
    @Bindable var state: HypeStageState

    var body: some View {
        let calls = Array(turn.events.enumerated()).filter { $0.element.isCall }
        VStack(alignment: .leading, spacing: Space.sm) {
            StageLabel(text: "Calls")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(calls, id: \.element.id) { index, event in
                            HypeCallRow(event: event,
                                        isPicked: state.replay(in: turn) == index,
                                        isLit: lit(event),
                                        isLater: state.replay(in: turn).map { index > $0 } ?? false) {
                                state.pick(index, in: turn)
                            } hover: { inside in
                                if inside {
                                    state.hoveredEvent = event.id
                                } else if state.hoveredEvent == event.id {
                                    state.hoveredEvent = nil
                                }
                            }
                            .id(event.id)
                        }
                    }
                }
                // A long list fades out at the top, where the oldest calls run under.
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .black, location: calls.count > 6 ? 0.08 : 0)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .onChange(of: calls.last?.element.id, initial: true) { _, last in
                    // The newest call stays in sight unless the person is looking back.
                    guard state.replay(in: turn) == nil, let last else { return }
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }

    private func lit(_ event: HypeTurn.Event) -> Bool {
        if state.hoveredEvent == event.id { return true }
        guard let file = state.hoveredFile else { return false }
        return event.file == file || event.touches.contains { $0.path == file }
    }
}

private struct HypeCallRow: View {
    let event: HypeTurn.Event
    let isPicked: Bool
    let isLit: Bool
    let isLater: Bool
    let action: () -> Void
    let hover: (Bool) -> Void

    @FocusState private var focused: Bool

    private var colour: Color { event.status == .failed ? Theme.CallKind.failed : event.kind.colour }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                Text(event.verb)
                    .capsText()
                    .foregroundStyle(colour)
                    .lineLimit(1)
                    .frame(width: StageMetrics.callVerb, alignment: .leading)
                Text(event.subject)
                    .font(Typography.data)
                    .foregroundStyle(Theme.Stage.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                outcome
            }
            .padding(.horizontal, Space.md)
            .frame(height: StageMetrics.callRow)
            .background(isPicked || isLit ? Theme.Stage.hover : .clear, in: RoundedRectangle(cornerRadius: Radius.inset))
            .overlay(alignment: .leading) {
                if isPicked {
                    Capsule().fill(colour).frame(width: Space.xxs).padding(.vertical, Space.sm)
                }
            }
            .overlay(alignment: .bottom) {
                if event.status == .running {
                    CometLine(colour: colour).frame(height: StageMetrics.line)
                }
            }
            .overlay { FocusRingStroke(focused: focused) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .opacity(isLater ? 0.38 : 1)
        .onPointerHover(hover)
        .motion(Motion.hover, value: isLit)
        .motion(Motion.control, value: isPicked)
        .accessibilityLabel(event.spoken)
        .accessibilityHint(isPicked ? "Goes back to live" : "Replays this moment")
        .accessibilityAddTraits(isPicked ? [.isSelected] : [])
    }

    @ViewBuilder private var outcome: some View {
        if event.status == .done, let added = event.added, let removed = event.removed {
            HStack(spacing: Space.xs) {
                Text(verbatim: "+\(added)").foregroundStyle(Theme.CallKind.change.colour)
                Text(verbatim: "−\(removed)").foregroundStyle(Theme.CallKind.failed)
            }
            .font(.mono(Typography.Size.micro, .semibold))
        } else {
            Text(event.outcome)
                .font(.mono(Typography.Size.micro))
                .foregroundStyle(event.status == .failed ? Theme.CallKind.failed : Theme.Stage.tertiaryInk)
                .lineLimit(1)
        }
    }
}

// MARK: - Tape

// The whole turn on one line of time. A block for each call, as wide as the call was
// long and in the colour of its kind, with a numbered flag where each step of the plan
// began. Where a block stands is worked out when the turn changes, not on a clock, so the
// tape costs nothing while a call runs.
struct HypeTape: View {
    let turn: HypeTurn
    let now: Date
    @Bindable var state: HypeStageState

    @FocusState private var focused: Bool

    private var total: TimeInterval { turn.elapsed(at: now) }
    private var span: TimeInterval {
        max(StageMetrics.tapeMinSpan, turn.phase.hasEnded ? total : total * StageMetrics.tapeLead)
    }
    // The replay's place, checked against this turn.
    private var scrub: Int? { state.replay(in: turn) }
    private var callIndices: [Int] { turn.events.indices.filter { turn.events[$0].isCall } }

    var body: some View {
        HStack(spacing: Space.lg) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                StageLabel(text: "Turn")
                clock
            }
            .frame(width: StageMetrics.tapeInfo, alignment: .leading)
            track
            liveButton
        }
        .padding(.horizontal, Space.xxl)
        .frame(height: StageMetrics.tapeHeight)
        .background(Theme.Stage.deep.opacity(0.6))
        .overlay(alignment: .top) { Hairline(Theme.Stage.rule) }
    }

    @ViewBuilder private var clock: some View {
        let label: (String) -> Text = { text in
            Text(text)
                .font(.mono(Typography.Size.body, .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.Stage.ink)
        }
        if turn.phase.hasEnded {
            label(HypeTurn.clock(total))
        } else {
            TickingReading(since: turn.started,
                           reading: { since, now in HypeTurn.clock(now.timeIntervalSince(since)) },
                           label: label)
        }
    }

    private func frame(of event: HypeTurn.Event, in width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        let start = min(event.start, span)
        let end = min(max(event.end ?? total, start), span)
        return (CGFloat(start / span) * width,
                max(StageMetrics.tapeMinBlock, CGFloat((end - start) / span) * width))
    }

    // The call under a point on the tape. A call wins over the thought it cut short.
    private func index(at x: CGFloat, in width: CGFloat) -> Int? {
        let under = turn.events.indices.filter { index in
            let frame = frame(of: turn.events[index], in: width)
            return x >= frame.x - Space.xxs && x <= frame.x + frame.width + Space.xxs
        }
        return under.last { turn.events[$0].isCall } ?? under.last
    }

    private var track: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let middle = proxy.size.height / 2
            ZStack(alignment: .topLeading) {
                Hairline(Theme.Stage.rule)
                    .offset(y: middle)
                ForEach(Array(turn.events.enumerated()), id: \.element.id) { index, event in
                    let frame = frame(of: event, in: width)
                    let picked = scrub == index
                    let lit = picked || state.hoveredEvent == event.id || touches(event, state.hoveredFile)
                    let height = event.kind == .thinking ? StageMetrics.tapeThought
                        : lit ? StageMetrics.tapePicked : StageMetrics.tapeBlock
                    RoundedRectangle(cornerRadius: Space.xxs)
                        .fill(event.status == .failed ? Theme.CallKind.failed : event.kind.colour)
                        .opacity(dimmed(index) ? 0.25 : event.kind == .thinking ? 0.4 : event.kind == .waiting ? 0.6 : 0.9)
                        .frame(width: frame.width, height: height)
                        .offset(x: frame.x, y: middle - height / 2)
                }
                ForEach(turn.stepStarts, id: \.step) { start in
                    let frame = frame(of: turn.events[start.event], in: width)
                    Text("\(start.step + 1)")
                        .font(Typography.micro)
                        .foregroundStyle(Theme.Stage.ink)
                        .frame(width: StageMetrics.tapeFlag, height: StageMetrics.tapeFlag)
                        .background(Theme.Stage.lit, in: Circle())
                        .overlay { Circle().stroke(Theme.Stage.rule, lineWidth: 1) }
                        .offset(x: frame.x - StageMetrics.tapeFlag / 2,
                                y: middle - StageMetrics.tapePicked / 2 - StageMetrics.tapeFlag)
                }
                // Where the view stands in time: the end of the turn so far, or the
                // moment a replay is stopped at.
                let head = scrub.map { frame(of: turn.events[$0], in: width) }
                    .map { $0.x + $0.width } ?? CGFloat(min(total, span) / span) * width
                Capsule()
                    .fill(Theme.Stage.ink)
                    .frame(width: Space.xxs, height: StageMetrics.tapePicked + Space.md)
                    .offset(x: head, y: middle - (StageMetrics.tapePicked + Space.md) / 2)
            }
            .motion(Motion.control, value: scrub)
            .motion(Motion.hover, value: state.hoveredEvent)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .onPointerMove { point in
                let over = point.flatMap { index(at: $0.x, in: width) }.map { turn.events[$0].id }
                if state.hoveredEvent != over { state.hoveredEvent = over }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                guard let index = index(at: tap.location.x, in: width) else { return }
                state.pick(index, in: turn)
            })
        }
        .overlay { FocusRingStroke(focused: focused) }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onKeyPress(.home) { jump(to: callIndices.first) }
        .onKeyPress(.end) { jump(to: nil) }
        .accessibilityElement()
        .accessibilityLabel("Tape of the turn")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            _ = step(direction == .increment ? 1 : -1)
        }
    }

    private var spoken: String {
        let at = scrub ?? turn.lastIndex
        guard turn.events.indices.contains(at) else { return "empty" }
        let place = callIndices.filter { $0 <= at }.count
        return "\(scrub == nil ? "live" : "replay"), call \(place) of \(callIndices.count), \(turn.events[at].spoken)"
    }

    private func touches(_ event: HypeTurn.Event, _ file: String?) -> Bool {
        guard let file else { return false }
        return event.file == file || event.touches.contains { $0.path == file }
    }

    private func dimmed(_ index: Int) -> Bool {
        scrub.map { index > $0 } ?? false
    }

    private func step(_ direction: Int) -> KeyPress.Result {
        let calls = callIndices
        guard !calls.isEmpty else { return .ignored }
        let at = scrub ?? turn.lastIndex
        let next = direction < 0 ? calls.last { $0 < at } : calls.first { $0 > at }
        // Stepping past the newest call is going back to live.
        if let next { state.pick(next, in: turn) } else if direction > 0 { state.scrub = nil }
        return .handled
    }

    private func jump(to index: Int?) -> KeyPress.Result {
        if let index { state.scrub = index >= turn.lastIndex ? nil : index } else { state.scrub = nil }
        return .handled
    }

    @ViewBuilder private var liveButton: some View {
        if scrub != nil {
            ActionButton(title: turn.phase.hasEnded ? "Back to the end" : "Back to live",
                         tone: .outlined, height: ControlHeight.md) { state.scrub = nil }
                .frame(minWidth: StageMetrics.liveButton, alignment: .trailing)
        } else {
            HStack(spacing: Space.sm) {
                if turn.phase.hasEnded {
                    Circle().fill(Theme.Stage.tertiaryInk).frame(width: Space.sm, height: Space.sm)
                } else {
                    PulsingDot(colour: Theme.CallKind.done, size: Space.sm)
                }
                Text(turn.phase.hasEnded ? "Ended" : "Live")
                    .capsText()
                    .foregroundStyle(Theme.Stage.secondaryInk)
            }
            .frame(minWidth: StageMetrics.liveButton, alignment: .trailing)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Answer

// The reply the turn ended on, with what the turn cost and the two things most often done
// next. It slides out over the calls, and the map moves over to make room.
struct HypeAnswer: View {
    let turn: HypeTurn
    let snapshot: HypeTurn.Snapshot
    let agent: String
    let projectPath: String
    let textScale: CGFloat
    let canReview: Bool
    let reviewChanges: () -> Void
    let close: () -> Void

    private var title: String {
        switch turn.phase {
        case .stopped: "Stopped"
        case .failed: "Failed"
        default: "Answer"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                Text(title)
                    .capsText()
                    .foregroundStyle(turn.phase == .done ? Theme.CallKind.done : Theme.CallKind.waiting.colour)
                Text(agent)
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.tertiaryInk)
                Spacer()
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .accessibilityLabel("Close the answer")
            }
            .padding(.horizontal, Space.pane)
            .padding(.vertical, Space.lg)
            Hairline(Theme.Stage.rule)
            ScrollView {
                MarkdownProse(text: turn.answer, projectPath: projectPath, textScale: textScale) { segment in
                    MarkdownCodeBlock(segment: segment).equatable()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.pane)
            }
            Hairline(Theme.Stage.rule)
            HStack(alignment: .top, spacing: 0) {
                total("Took", HypeTurn.clock(turn.elapsed(at: .now)))
                total("Calls", "\(snapshot.calls)")
                total("Files", "\(snapshot.changedFiles)")
                total("Lines", "+\(snapshot.added) −\(snapshot.removed)")
            }
            .padding(.horizontal, Space.pane)
            .padding(.vertical, Space.lg)
            Hairline(Theme.Stage.rule)
            HStack(spacing: Space.md) {
                ActionButton(title: "Review changes", height: ControlHeight.md, action: reviewChanges)
                    .disabled(!canReview)
                CopyButton("Copy answer") { turn.answer }
                Spacer()
            }
            .padding(.horizontal, Space.pane)
            .padding(.vertical, Space.lg)
        }
        .background(Theme.Stage.card)
        .overlay(alignment: .leading) { Hairline(Theme.Stage.rule, axis: .vertical) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func total(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            StageLabel(text: name)
            Text(verbatim: value)
                .font(.serif(Typography.Size.wordmark))
                .monospacedDigit()
                .foregroundStyle(Theme.Stage.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - File card

// What happened to one file in this turn: each call that touched it, the first lines of
// what was changed, and the way to the full change.
struct HypeFileCard: View {
    let file: HypeTurn.FileState
    let turn: HypeTurn
    let diff: (_ eventID: String, _ path: String) -> [ToolPresentation.Line]
    let openChange: () -> Void
    let showInExplorer: () -> Void
    let close: () -> Void

    private var events: [HypeTurn.Event] {
        file.events.compactMap { turn.events.indices.contains($0) ? turn.events[$0] : nil }
    }

    var body: some View {
        let lines = events.last { $0.kind == .change }.map { diff($0.id, file.path) } ?? []
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(file.path)
                        .font(.mono(Typography.Size.body, .medium))
                        .foregroundStyle(Theme.Stage.ink)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Text(file.facts)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.Stage.secondaryInk)
                }
                Spacer()
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .accessibilityLabel("Unpin the file")
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(events) { event in
                    HStack(spacing: Space.md) {
                        Text(event.verb)
                            .capsText()
                            .foregroundStyle(event.status == .failed ? Theme.CallKind.failed : event.kind.colour)
                            .frame(width: StageMetrics.callVerb, alignment: .leading)
                        Text(HypeTurn.clock(event.start))
                            .font(Typography.data)
                            .foregroundStyle(Theme.Stage.tertiaryInk)
                        Text(event.outcome)
                            .font(Typography.data)
                            .foregroundStyle(Theme.Stage.secondaryInk)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        Text(verbatim: "\(line.marker) \(line.text)")
                            .font(Typography.data)
                            .foregroundStyle(colour(of: line))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(Space.md)
                .surface(Theme.Stage.well, cornerRadius: Radius.control, border: Theme.Stage.rule)
            }
            HStack(spacing: Space.md) {
                if file.edits > 0 {
                    ActionButton(title: "Open the change", height: ControlHeight.md, action: openChange)
                }
                ActionButton(title: "Show in Explorer", tone: .outlined, height: ControlHeight.md,
                             action: showInExplorer)
                Spacer()
                Text("Esc unpins")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.tertiaryInk)
            }
        }
        .padding(Space.xl)
        .surface(Theme.Stage.card, cornerRadius: Radius.floating, border: Theme.Stage.rule)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File \(file.path)")
    }

    private func colour(of line: ToolPresentation.Line) -> Color {
        switch line.kind {
        case .addition: Theme.CallKind.change.colour
        case .deletion: Theme.CallKind.failed
        case .context, .gap: Theme.Stage.secondaryInk
        }
    }
}
