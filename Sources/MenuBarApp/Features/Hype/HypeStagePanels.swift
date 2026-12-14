import SwiftUI

// The label over each part of the stage.
struct StageLabel: View {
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
    let readRequest: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            PersonTile(side: ControlHeight.sm)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("You asked")
                    .font(Typography.label)
                Text(prompt.trimmed)
                    .scaledText(Typography.Size.body)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.Stage.ink)
            GlyphButton(icon: "arrow.up.left.and.arrow.down.right", action: readRequest)
                .appTooltip("Read the full request")
                .accessibilityLabel("Read the full request")
                .focused($focused)
                .overlay { FocusRingStroke(focused: focused) }
        }
        .padding(Space.card)
        .surface(Theme.Stage.asked, cornerRadius: Radius.card, border: Theme.Stage.rule)
        .accessibilityElement(children: .contain)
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
        VStack(alignment: .trailing, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Spacer(minLength: 0)
                Text("\(snapshot.changedFiles)")
                    .font(Typography.title)
                    .foregroundStyle(Theme.Stage.ink)
                Text(snapshot.changedFiles == 1 ? "file changed" : "files changed")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.secondaryInk)
                DiffPair(added: snapshot.added, removed: snapshot.removed)
            }
            HStack(spacing: Space.md) {
                Spacer(minLength: 0)
                Text(counted(snapshot.calls, "call"))
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.secondaryInk)
                elapsed
                if let contextFraction {
                    ProgressRing(fraction: contextFraction, size: ControlHeight.sm, lineWidth: Space.xxs)
                        .accessibilityElement()
                        .accessibilityLabel("Context")
                        .accessibilityValue("\(Int((contextFraction * 100).rounded())) percent used")
                        .appTooltip("Context: \(Int((contextFraction * 100).rounded()))% used")
                }
            }
        }
        .contentTransition(.numericText())
        .motion(Motion.control, value: snapshot.calls)
    }

    @ViewBuilder private var elapsed: some View {
        let label: (String) -> Text = { text in
            Text(text)
                .font(Typography.data)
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
    @FocusState private var focused: Control?
    private enum Control: Hashable { case close, change, explorer }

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
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(file.facts)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.Stage.secondaryInk)
                }
                Spacer()
                GlyphButton(icon: "xmark", side: ControlHeight.sm, action: close)
                    .accessibilityLabel("Unpin the file")
                    .focused($focused, equals: .close)
                    .overlay { FocusRingStroke(focused: focused == .close) }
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
            FlowRow(spacing: Space.md) {
                if file.edits > 0 {
                    ActionButton(title: "Open the change", height: ControlHeight.md, action: openChange)
                        .focused($focused, equals: .change)
                        .overlay { FocusRingStroke(focused: focused == .change) }
                }
                ActionButton(title: "Show in Explorer", tone: .outlined, height: ControlHeight.md,
                             action: showInExplorer)
                    .focused($focused, equals: .explorer)
                    .overlay { FocusRingStroke(focused: focused == .explorer) }
                Text("Esc unpins")
                    .font(Typography.caption)
                    .foregroundStyle(Theme.Stage.tertiaryInk)
            }
        }
        .padding(Space.xl)
        .surface(Theme.Stage.card, cornerRadius: Radius.floating, border: Theme.Stage.rule)
        .background(Theme.Stage.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File \(file.path)")
        .onAppear { focused = .close }
    }

    private func colour(of line: ToolPresentation.Line) -> Color {
        switch line.kind {
        case .addition: Theme.CallKind.change.colour
        case .deletion: Theme.CallKind.failed
        case .context, .gap: Theme.Stage.secondaryInk
        }
    }
}
