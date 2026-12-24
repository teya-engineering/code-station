import SwiftUI
import StationCore

// The parts a case board is built from: the mark that says how one thing stands, a row of
// the kit, a lead, a piece of evidence as one line, and the timeline they share. Sizes
// come from `CaseMetrics`.

// How one line of a case stands, as a small round mark. The shape says the state, so it
// never rests on colour: an empty ring is open, a ring that breathes is being looked at, a
// filled disc with a tick holds, a dash is ruled out, a dot wants a look and a dashed ring
// is switched off. Always write the state beside it as well.
struct CaseMark: View {
    enum State: Equatable {
        case open, checking, settled, ruledOut, attention, off
    }

    let state: State
    var tint: Color = Theme.accent
    // Whether the work behind a checking mark is paused, which holds the ring still.
    var held = false

    var body: some View {
        ZStack {
            switch state {
            case .open:
                Circle().strokeBorder(Theme.dotOff, lineWidth: CaseMetrics.markLine)
            case .checking:
                Breathing(active: !held) {
                    Circle().strokeBorder(tint, lineWidth: CaseMetrics.markLine)
                }
            case .settled:
                Circle().fill(tint)
                Image(systemName: "checkmark")
                    .font(.system(size: CaseMetrics.mark * 0.5, weight: .bold))
                    .foregroundStyle(Theme.onFill)
            case .ruledOut:
                Circle().strokeBorder(Theme.dotOff, lineWidth: CaseMetrics.markLine)
                Capsule().fill(Theme.dotOff)
                    .frame(width: CaseMetrics.markDot, height: CaseMetrics.markLine)
            case .attention:
                Circle().strokeBorder(Theme.attention, lineWidth: CaseMetrics.markLine)
                Circle().fill(Theme.attention)
                    .frame(width: CaseMetrics.markDot, height: CaseMetrics.markDot)
            case .off:
                Circle().strokeBorder(Theme.dotOff, style: StrokeStyle(lineWidth: CaseMetrics.markLine, dash: [2, 2]))
            }
        }
        .frame(width: CaseMetrics.mark, height: CaseMetrics.mark)
        .transition(.opacity)
        .motion(Motion.pop, value: state)
        .accessibilityHidden(true)
    }
}

// One thing the agent takes with it, such as a server: its mark, its name, its state in
// words and, at the far end, the one step that puts it right. The words carry the state,
// and take the attention colour when the row wants a look.
struct KitStatusRow<Trailing: View>: View {
    let name: String
    let word: String
    let state: CaseMark.State
    var monospaced = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Space.md) {
            CaseMark(state: state)
            Text(name)
                .font(monospaced ? Typography.data : Typography.detail)
                .foregroundStyle(state == .off ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Space.sm)
            Text(word)
                .font(Typography.caption)
                .foregroundStyle(state == .attention ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.opacity)
            trailing
        }
        .frame(minHeight: ControlHeight.sm)
        .motion(Motion.control, value: word)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(word)")
    }
}

extension KitStatusRow where Trailing == EmptyView {
    init(name: String, word: String, state: CaseMark.State, monospaced: Bool = true) {
        self.init(name: name, word: word, state: state, monospaced: monospaced) { EmptyView() }
    }
}

// One thing that could explain the problem: how it stands, what it says, and why it
// stands that way in one sentence. The picked lead wears an accent rail down its leading
// edge, and one that was ruled out folds to a single quiet line.
struct LeadCard: View {
    enum Standing: Equatable {
        case checking, supported, ruledOut
        // The place evidence waits in when the agent filed it under no lead.
        case unfiled

        var word: String {
            switch self {
            case .checking: "Checking"
            case .supported: "Supported"
            case .ruledOut: "Ruled out"
            case .unfiled: "Not filed"
            }
        }

        var mark: CaseMark.State {
            switch self {
            case .checking: .checking
            case .supported: .settled
            case .ruledOut: .ruledOut
            case .unfiled: .open
            }
        }
    }

    let title: String
    var why: String? = nil
    let standing: Standing
    // How many pieces of evidence are filed under it.
    var count = 0
    var selected = false
    // The agent is stopped, so a lead still being checked holds still.
    var held = false
    let select: () -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool

    private var quiet: Bool { standing == .ruledOut }

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: Space.md) {
                CaseMark(state: standing.mark, held: held)
                    .padding(.top, Space.xxs)
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        Text(standing.word.uppercased())
                            .capsText()
                            .foregroundStyle(standing == .supported ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                            .contentTransition(.opacity)
                        Spacer(minLength: Space.sm)
                        if count > 0 {
                            Text(counted(count, "piece"))
                                .font(Typography.caption)
                                .foregroundStyle(.tertiary)
                                .contentTransition(.numericText())
                        }
                    }
                    Text(title)
                        .font(quiet ? Typography.detail : Typography.body.weight(.semibold))
                        .foregroundStyle(quiet ? .secondary : .primary)
                        .lineLimit(quiet && !selected ? 1 : 3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let why, !quiet || selected {
                        Text(why)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card)
                .fill(selected ? Theme.card : hovering ? Theme.field : quiet ? Color.clear : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card)
                .strokeBorder(selected ? Theme.accent.opacity(0.45) : quiet ? Theme.hairline : Theme.border))
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(topLeadingRadius: Radius.card, bottomLeadingRadius: Radius.card)
                    .fill(Theme.accent)
                    .frame(width: CaseMetrics.rail)
                    .opacity(selected ? 1 : 0)
            }
            .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.card))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            .motion(Motion.hover, value: hovering)
            .motion(Motion.control, value: selected)
            .motion(Motion.control, value: standing)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onPointerHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(standing.word): \(title)")
        .accessibilityValue([why, count > 0 ? counted(count, "piece") + " of evidence" : nil]
            .compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// A piece of evidence as one line: its number on the board, what kind it is, its title,
// what it shows and a thumbnail of its readings. A grid of these is the way into the
// evidence, with the picked one drawn in full under it.
struct EvidenceStub: View {
    let number: Int
    let icon: String
    let kind: String
    let title: String
    let reading: String
    // A run of readings to sketch, when the piece has one.
    var thumbnail: [Double] = []
    var selected = false
    let select: () -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: select) {
            HStack(spacing: Space.md) {
                Text("\(number)")
                    .font(Typography.data.weight(.semibold))
                    .foregroundStyle(selected ? AnyShapeStyle(Theme.onFill) : AnyShapeStyle(.secondary))
                    .frame(width: CaseMetrics.stubNumber, height: CaseMetrics.stubNumber)
                    .background(Circle().fill(selected ? Theme.accentFill : Theme.field))
                Image(systemName: icon)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .frame(width: Typography.Size.title)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .font(Typography.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(reading)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Space.sm)
                if thumbnail.count > 1 {
                    Sparkline(values: Sparkline.thinned(thumbnail), tint: selected ? Theme.accent : Theme.dotOff)
                        .frame(width: CaseMetrics.stubThumb.width, height: CaseMetrics.stubThumb.height)
                        .accessibilityHidden(true)
                }
                Image(systemName: "chevron.down")
                    .font(Typography.micro)
                    .foregroundStyle(.tertiary)
                    .opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, Space.card)
            .frame(maxWidth: .infinity, minHeight: CaseMetrics.stubHeight, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(selected ? Theme.accent.opacity(0.07) : hovering ? Theme.field : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.control)
                .strokeBorder(selected ? Theme.accent.opacity(0.45) : Theme.border))
            .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            .motion(Motion.hover, value: hovering)
            .motion(Motion.control, value: selected)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onPointerHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Evidence \(number), \(kind): \(title)")
        .accessibilityValue(reading)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

// The place the next piece of evidence will take, while the agent is still fetching it.
// It says what is being fetched and from where, so the wait is not a blank.
struct EvidenceStubWaiting: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: Space.md) {
            LoopSpinner(size: Typography.Size.detail)
                .frame(width: CaseMetrics.stubNumber, height: CaseMetrics.stubNumber)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(Typography.label)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(detail)
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.card)
        .frame(maxWidth: .infinity, minHeight: CaseMetrics.stubHeight, alignment: .leading)
        .dashedSlot(Theme.border)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
    }
}

// What happened and when, on one line of time: the moments that have a name as flags, the
// main readings as lanes, and a numbered mark for each piece of evidence. Dragging across
// it shades a stretch and offers to ask the agent about it. Nothing here is fetched: it is
// laid out from evidence already on the board.
struct IncidentTimeline: View {
    struct Flag: Equatable, Identifiable {
        let at: Date
        let label: String
        var tone: TranscriptChartSpec.Tone? = nil
        var id: String { "\(at.timeIntervalSince1970)-\(label)" }
    }

    struct Point: Equatable {
        let at: Date
        let value: Double
    }

    struct Lane: Equatable, Identifiable {
        let label: String
        var unit: String? = nil
        let points: [Point]
        var id: String { label }
    }

    struct Mark: Equatable, Identifiable {
        let id: String
        let number: Int
        let from: Date
        let to: Date
        // Whether it belongs to the lead that is picked, which is what lights it.
        var lit = true
    }

    let range: ClosedRange<Date>
    var flags: [Flag] = []
    var lanes: [Lane] = []
    var marks: [Mark] = []
    // The mark of the evidence that is open under the board.
    var picked: String? = nil
    // How a moment is written, so the timeline agrees with the charts around it.
    let clock: (Date) -> String
    let pick: (String) -> Void
    // Asks about a stretch of time. Left nil, the timeline only reports.
    var ask: ((ClosedRange<Date>) -> Void)? = nil

    @State private var stretch: ClosedRange<CGFloat>?
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var span: TimeInterval { max(range.upperBound.timeIntervalSince(range.lowerBound), 1) }

    private var plotHeight: CGFloat {
        CGFloat(lanes.count) * CaseMetrics.timelineLane + CaseMetrics.timelineMarks
    }

    private var flagRail: CGFloat {
        flags.isEmpty ? 0 : CGFloat(min(flags.count, CaseMetrics.timelineFlagRows)) * CaseMetrics.timelineFlag
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            names
            GeometryReader { geometry in
                plot(width: geometry.size.width)
            }
            .frame(height: flagRail + plotHeight + CaseMetrics.timelineAxis)
        }
        .onAppear { drawn = true }
        .onExitCommand { stretch = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline from \(clock(range.lowerBound)) to \(clock(range.upperBound))")
    }

    // The lane names stand in a column of their own, so a long one never runs over the
    // readings it names.
    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: flagRail)
            ForEach(lanes) { lane in
                VStack(alignment: .leading, spacing: 0) {
                    Text(lane.label)
                        .font(Typography.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let reading = peak(of: lane) {
                        Text(reading)
                            .font(Typography.data)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(height: CaseMetrics.timelineLane, alignment: .leading)
            }
            Text("Evidence")
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .frame(height: CaseMetrics.timelineMarks, alignment: .leading)
        }
        .frame(width: CaseMetrics.timelineLabel, alignment: .leading)
    }

    private func plot(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Radius.inset)
                .fill(Theme.sunken)
                .frame(height: plotHeight)
                .offset(y: flagRail)

            ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                LaneLine(points: positions(of: lane, width: width))
                    .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
                    .stroke(Theme.chartSeries[index % Theme.chartSeries.count],
                            style: StrokeStyle(lineWidth: CaseMetrics.timelineLine, lineCap: .round, lineJoin: .round))
                    .frame(width: width, height: CaseMetrics.timelineLane)
                    .offset(y: flagRail + CGFloat(index) * CaseMetrics.timelineLane)
                    .motion(Motion.draw, value: drawn)
                    .accessibilityHidden(true)
            }

            ForEach(Array(flags.enumerated()), id: \.element.id) { index, flag in
                flagView(flag, row: index % CaseMetrics.timelineFlagRows, width: width)
            }

            if let stretch {
                Rectangle()
                    .fill(Theme.plan.opacity(0.14))
                    .overlay(alignment: .leading) { Rectangle().fill(Theme.plan).frame(width: 1) }
                    .overlay(alignment: .trailing) { Rectangle().fill(Theme.plan).frame(width: 1) }
                    .frame(width: max(1, stretch.upperBound - stretch.lowerBound), height: plotHeight)
                    .offset(x: stretch.lowerBound, y: flagRail)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            // Under the marks, so a press on a mark picks it and a drag anywhere else
            // shades a stretch.
            Color.clear
                .contentShape(Rectangle())
                .frame(width: width, height: plotHeight)
                .offset(y: flagRail)
                .gesture(shading(width: width), isEnabled: ask != nil)

            let places = markPlaces(width: width)
            ForEach(marks) { mark in
                markView(mark, at: places[mark.id] ?? 0)
            }

            axis(width: width)

            if let stretch, let ask {
                let asked = date(at: stretch.lowerBound, width: width)...date(at: stretch.upperBound, width: width)
                ActionButton(title: "Ask about \(clock(asked.lowerBound)) to \(clock(asked.upperBound))",
                             tone: .plan, height: ControlHeight.sm, icon: "text.bubble") {
                    ask(asked)
                    self.stretch = nil
                }
                .fixedSize()
                .alignmentGuide(.leading) { size in
                    // Centred on the stretch, and kept inside the plot at either end.
                    let middle = (stretch.lowerBound + stretch.upperBound) / 2
                    return -min(max(middle - size.width / 2, 0), max(0, width - size.width))
                }
                .offset(y: flagRail + Space.xs)
                .transition(.popover(reduceMotion: reduceMotion))
            }
        }
        .frame(width: width, alignment: .topLeading)
        .motion(Motion.reveal, value: stretch == nil)
    }

    private func flagView(_ flag: Flag, row: Int, width: CGFloat) -> some View {
        let x = position(of: flag.at, width: width)
        let ink = flag.tone?.ink ?? Color.secondary
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill((flag.tone?.mark ?? Theme.dotOff).opacity(0.7))
                .frame(width: 1, height: flagRail - CGFloat(row) * CaseMetrics.timelineFlag + plotHeight)
                .offset(x: x, y: CGFloat(row) * CaseMetrics.timelineFlag)
            Text("\(clock(flag.at)) \(flag.label)")
                .font(Typography.micro)
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.horizontal, Space.xs)
                .frame(height: CaseMetrics.timelineFlag - Space.xxs)
                .background(RoundedRectangle(cornerRadius: Radius.tag).fill(flag.tone?.wash ?? Theme.field))
                .fixedSize()
                .alignmentGuide(.leading) { size in
                    // A flag near the far end hangs to the leading side of its line.
                    -(x + size.width + Space.xs > width ? max(0, x - size.width) : x)
                }
                .offset(y: CGFloat(row) * CaseMetrics.timelineFlag)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(flag.label) at \(clock(flag.at))")
    }

    // Where each mark sits along the row. Pieces that cover the same stretch would land
    // on one spot and hide each other, so each is nudged clear of the one before it, and
    // the row is then walked back from the far end so none hangs off the plot.
    private func markPlaces(width: CGFloat) -> [Mark.ID: CGFloat] {
        let size = CaseMetrics.timelineMark
        let step = size + Space.xxs
        let last = max(0, width - size)
        var placed = marks
            .map { mark -> (id: Mark.ID, x: CGFloat) in
                let middle = (position(of: mark.from, width: width) + position(of: mark.to, width: width)) / 2
                return (mark.id, min(max(middle - size / 2, 0), last))
            }
            .sorted { $0.x < $1.x }
        for index in placed.indices.dropFirst() {
            placed[index].x = max(placed[index].x, placed[index - 1].x + step)
        }
        var limit = last
        for index in placed.indices.reversed() {
            placed[index].x = max(0, min(placed[index].x, limit))
            limit = placed[index].x - step
        }
        return Dictionary(placed.map { ($0.id, $0.x) }, uniquingKeysWith: { first, _ in first })
    }

    private func markView(_ mark: Mark, at x: CGFloat) -> some View {
        let isPicked = mark.id == picked
        return Button { pick(mark.id) } label: {
            Text("\(mark.number)")
                .font(Typography.micro)
                .foregroundStyle(isPicked ? AnyShapeStyle(Theme.onFill) : mark.lit ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                .frame(width: CaseMetrics.timelineMark, height: CaseMetrics.timelineMark)
                .background(Circle().fill(isPicked ? Theme.accentFill : Theme.card))
                .overlay(Circle().strokeBorder(isPicked ? Color.clear : mark.lit ? Theme.accent.opacity(0.6) : Theme.border))
                .contentShape(Circle())
                .motion(Motion.control, value: isPicked)
                .motion(Motion.control, value: mark.lit)
        }
        .buttonStyle(.plain)
        .offset(x: x,
                y: flagRail + CGFloat(lanes.count) * CaseMetrics.timelineLane
                    + (CaseMetrics.timelineMarks - CaseMetrics.timelineMark) / 2)
        .transition(.opacity)
        .accessibilityLabel("Evidence \(mark.number), \(clock(mark.from))")
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }

    private func axis(width: CGFloat) -> some View {
        HStack {
            Text(clock(range.lowerBound))
            Spacer(minLength: 0)
            Text(clock(range.lowerBound.addingTimeInterval(span / 2)))
            Spacer(minLength: 0)
            Text(clock(range.upperBound))
        }
        .font(Typography.data)
        .foregroundStyle(.tertiary)
        .frame(width: width, height: CaseMetrics.timelineAxis, alignment: .bottom)
        .offset(y: flagRail + plotHeight)
        .accessibilityHidden(true)
    }

    private func shading(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: CaseMetrics.timelineDrag)
            .onChanged { drag in
                let from = min(max(drag.startLocation.x, 0), width)
                let to = min(max(drag.location.x, 0), width)
                stretch = min(from, to)...max(from, to)
            }
            .onEnded { _ in
                if let stretch, stretch.upperBound - stretch.lowerBound < CaseMetrics.timelineDrag { self.stretch = nil }
            }
    }

    private func position(of date: Date, width: CGFloat) -> CGFloat {
        CGFloat(date.timeIntervalSince(range.lowerBound) / span) * width
    }

    private func date(at x: CGFloat, width: CGFloat) -> Date {
        range.lowerBound.addingTimeInterval(span * Double(x / max(width, 1)))
    }

    // Each lane is drawn to its own scale, since the lanes hold different things and only
    // share the time they ran over.
    private func positions(of lane: Lane, width: CGFloat) -> [CGPoint] {
        let values = lane.points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return [] }
        let room = CaseMetrics.timelineLane - Space.md
        return lane.points.map { point in
            let share = high > low ? (point.value - low) / (high - low) : 0.5
            return CGPoint(x: position(of: point.at, width: width),
                           y: Space.xs + room * (1 - CGFloat(share)))
        }
    }

    private func peak(of lane: Lane) -> String? {
        guard let high = lane.points.map(\.value).max() else { return nil }
        let figure = high.formatted(.number.precision(.fractionLength(0...1)))
        return "peak \(figure)" + (lane.unit.map { " \($0)" } ?? "")
    }
}

private struct LaneLine: Shape {
    let points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }
}

// MARK: - How a run ended

// Why work on a case is at rest: it has its answer, the agent wants something from the
// person, the run broke, or the person stopped it themselves, which is said quietly. The
// tone tints the ending card. Each one also has a mark and words of its own, so the
// reason never rests on colour.
enum CaseEndingTone: Equatable {
    case found, needsYou, failed, quiet

    // The rail down the card and the ring round its mark.
    var mark: Color {
        switch self {
        case .found: Theme.dotOn
        case .needsYou: Theme.attention
        case .failed: Theme.deletion
        case .quiet: Theme.dotOff
        }
    }

    // The bar beside words quoted on the card.
    var quoteRule: Color { mark.opacity(0.55) }

    var ink: Color {
        switch self {
        case .found: Theme.accent
        case .needsYou: ConcernTone.choice.ink
        case .failed: ConcernTone.failed.ink
        case .quiet: Color.secondary
        }
    }

    // Fades across the card from its leading edge.
    var wash: Color {
        switch self {
        case .found: Theme.selectionWash
        case .needsYou: ConcernTone.choice.wash
        case .failed: ConcernTone.failed.wash
        case .quiet: Color.clear
        }
    }

    var edge: Color {
        switch self {
        case .found: Theme.accent.opacity(0.3)
        case .needsYou: ConcernTone.choice.edge
        case .failed: ConcernTone.failed.edge
        case .quiet: Theme.border
        }
    }
}

// The mark on an ending card. A case with its answer wears a seal: a scalloped disc with
// a tick. Any other ending wears its symbol on a disc ringed in the tone. A new value of
// `landing` plays the mark in once: the seal's edge draws round, its fill lands inside
// and the tick is drawn last, while a disc just lands. Nil draws the mark at rest, and so
// does Reduce Motion. The mark is only shapes, so it may scale, but never from nothing.
struct CaseEndingMark: View {
    // Left nil for the seal.
    var symbol: String? = nil
    var tone: CaseEndingTone = .found
    var size: CGFloat = CaseMetrics.endingMark
    var landing: Int? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed: Bool
    @State private var rings: Int?

    init(symbol: String? = nil, tone: CaseEndingTone = .found, size: CGFloat = CaseMetrics.endingMark,
         landing: Int? = nil) {
        self.symbol = symbol
        self.tone = tone
        self.size = size
        self.landing = landing
        // A mark that arrives landing starts out unseen, so it is never drawn whole first.
        _landed = State(initialValue: landing == nil)
    }

    var body: some View {
        let shown = landed || reduceMotion
        Group {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(tone.ink)
                    .frame(width: size, height: size)
                    .background(Circle().fill(tone.mark.opacity(0.13)))
                    .overlay(Circle().strokeBorder(tone.mark.opacity(0.7), lineWidth: CaseMetrics.endingMarkLine))
                    .scaleEffect(shown ? 1 : CaseMetrics.sealLanding)
                    .opacity(shown ? 1 : 0)
                    .motion(Motion.pop, value: landed)
            } else {
                ZStack {
                    SealShape()
                        .fill(tone.mark)
                        .scaleEffect(shown ? 1 : CaseMetrics.sealLanding)
                        .opacity(shown ? 1 : 0)
                        .motion(Motion.pop.delay(Motion.drawDuration), value: landed)
                    SealShape()
                        .trim(from: 0, to: shown ? 1 : 0)
                        .stroke(tone.mark, lineWidth: CaseMetrics.sealEdge)
                        .motion(Motion.draw, value: landed)
                    SealTick()
                        .trim(from: 0, to: shown ? 1 : 0)
                        .stroke(Theme.onFill, style: StrokeStyle(lineWidth: size * CaseMetrics.sealTick,
                                                                 lineCap: .round, lineJoin: .round))
                        .motion(Motion.draw.delay(Motion.drawDuration + Motion.popDuration / 2), value: landed)
                }
                .frame(width: size, height: size)
                .landingRings(rings, colour: tone.mark, cornerRadius: size, reach: CaseMetrics.sealRing,
                              single: true)
            }
        }
        .accessibilityHidden(true)
        .task(id: landing) {
            guard landing != nil, !reduceMotion else {
                landed = true
                return
            }
            if landed {
                // The same mark landing again starts from unseen, without playing backwards.
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { landed = false }
                await Task.yield()
            }
            landed = true
            guard symbol == nil else { return }
            try? await Task.sleep(for: .seconds(Motion.drawDuration + Motion.popDuration))
            guard !Task.isCancelled else { return }
            rings = (rings ?? 0) + 1
        }
    }
}

// A disc with a scalloped edge, started at the top so its outline draws round from there.
private struct SealShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let reach = side * CaseMetrics.sealReach
        let radius = side * CaseMetrics.sealScallop
        let half = Double.pi / Double(CaseMetrics.sealScallops)
        // Each scallop is an arc through two points on the rim, bulging outward.
        let chord = reach * sin(half)
        let inset = reach * cos(half) - (max(0, radius * radius - chord * chord)).squareRoot()
        let sweep = asin(min(1, chord / radius))
        var path = Path()
        for index in 0..<CaseMetrics.sealScallops {
            let middle = (Double(index) + 0.5) * 2 * half - .pi / 2
            let centre = CGPoint(x: rect.midX + inset * cos(middle), y: rect.midY + inset * sin(middle))
            path.addArc(center: centre, radius: radius, startAngle: .radians(middle - sweep),
                        endAngle: .radians(middle + sweep), clockwise: false)
        }
        path.closeSubpath()
        return path
    }
}

private struct SealTick: Shape {
    // The tick's three corners, as shares of the seal's size.
    private static let corners = [CGPoint(x: 0.323, y: 0.516), CGPoint(x: 0.443, y: 0.636),
                                  CGPoint(x: 0.677, y: 0.37)]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let points = Self.corners.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }
}

// How a run on a case ended, at the top of its board: the mark that says why, the words,
// and the one thing to do next in a column of its own at the far end. The tone tints the
// rail, the edge and a wash that fades across the card. The mark keeps to the top, and
// the actions keep their column while the words beside them wrap.
struct CaseEndingCard<Mark: View, Content: View, Actions: View>: View {
    let tone: CaseEndingTone
    // What the region is called, which is the card's own title.
    let label: String
    @ViewBuilder var mark: Mark
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: Space.xl) {
            Color.clear.frame(width: CaseMetrics.endingMark, height: CaseMetrics.endingMark)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: Space.md) { actions }
                .frame(minWidth: CaseMetrics.endingActions)
                .fixedSize()
        }
        .overlay(alignment: .topLeading) { mark }
        .padding(.horizontal, Space.xxl)
        .padding(.vertical, Space.xl)
        .caseEndingSurface(tone)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

// The same ending once it has been dealt with, as one row that opens it again: the small
// mark, what it is, and the answer on one line. It gives the board its room back.
struct CaseEndingRow: View {
    let label: String
    let title: String
    var hint: String? = nil
    let action: () -> Void

    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                CaseEndingMark(size: CaseMetrics.endingMarkSmall)
                Text(label)
                    .font(Typography.label)
                    .foregroundStyle(CaseEndingTone.found.ink)
                    .fixedSize()
                Text(title)
                    .font(Font.serif(Typography.Size.wordmark))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(Typography.micro)
                    .foregroundStyle(hovering ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
                    .offset(x: hovering ? Space.xxs : 0)
            }
            .padding(.leading, Space.xl)
            .padding(.trailing, Space.lg)
            .frame(maxWidth: .infinity, minHeight: CaseMetrics.endingRow, alignment: .leading)
            .caseEndingSurface(.found, inset: Space.md)
            .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.card))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .hoverFill(cornerRadius: Radius.card)
        .onPointerHover { hovering = $0 }
        .appTooltip(hint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(label)
        .accessibilityHint(hint ?? "")
        .accessibilityAddTraits(.isButton)
    }
}

private extension View {
    // The card an ending stands on: the card colour, the tone's wash fading across it,
    // its edge, and a rail down the leading edge held `inset` clear of the corners.
    func caseEndingSurface(_ tone: CaseEndingTone, inset: CGFloat = Space.lg) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        return background {
            shape.fill(Theme.card)
            shape.fill(LinearGradient(stops: [.init(color: tone.wash, location: 0),
                                              .init(color: tone.wash.opacity(0), location: 0.56)],
                                      startPoint: .leading, endPoint: .trailing))
        }
        .overlay(shape.strokeBorder(Theme.border))
        .overlay(shape.strokeBorder(tone == .quiet ? Color.clear : tone.edge))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(bottomTrailingRadius: Space.xxs, topTrailingRadius: Space.xxs)
                .fill(tone.mark)
                .frame(width: CaseMetrics.rail)
                .padding(.vertical, inset)
        }
    }
}

// One fact on an ending card: a small mark or symbol and a few words, kept on one line
// so a run of them wraps between facts rather than inside one.
struct CaseEndingFact<Mark: View>: View {
    let text: Text
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: Space.sm) {
            mark
            text
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// How sure a finding is, as three small bars: one lit is low, all three is high. Always
// written beside it in words. The bars grow in from the leading edge when `landing`.
struct SureMeter: View {
    // From one to three.
    let level: Int
    var bar = CaseMetrics.sureBar
    var landing = false

    var body: some View {
        HStack(spacing: Space.xxs) {
            ForEach(1...3, id: \.self) { index in
                Capsule()
                    .fill(index <= level ? Theme.accent : Theme.field)
                    .frame(width: bar.width, height: bar.height)
                    .wipesIn(active: landing, after: Motion.stagger * Double(index))
            }
        }
        .accessibilityHidden(true)
    }
}
