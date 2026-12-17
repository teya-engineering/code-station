import SwiftUI
import StationCore

// A menu for two choices that are made as a pair, such as a model and the advisor it
// asks. Each choice has its own column of rows: a tile with the choice's mark, its name
// over a caption of a few words, and a tick at the end of the pick. The first column's
// pick is a solid fill and the second's an outline, so the two are told apart without
// colour, and a wire joins them while the pair works together. A caption is never a
// sentence: the foot under the columns says what the pair comes to, and gives way to a
// row's own sentence while that row is under the pointer or has keyboard focus.
//
// With no second column it is a plain list of the first choice at half the width, and a
// pick closes it. With both, it stays open after a pick.
struct PairedMenu {
    // One sentence of the foot. Some of its words stand out: a name, a problem, or
    // something the machine reads.
    struct Line: Equatable {
        enum Tone: Equatable { case plain, strong, warn, code }

        struct Span: Equatable {
            var text: String
            var tone: Tone = .plain

            static func plain(_ text: String) -> Span { Span(text: text) }
            static func strong(_ text: String) -> Span { Span(text: text, tone: .strong) }
            static func warn(_ text: String) -> Span { Span(text: text, tone: .warn) }
            static func code(_ text: String) -> Span { Span(text: text, tone: .code) }
        }

        var spans: [Span]

        init(_ spans: [Span]) { self.spans = spans }
        init(_ text: String) { spans = [.plain(text)] }

        var text: String { spans.map(\.text).joined() }
    }

    struct Row: Identifiable {
        let id: String
        // The mark on the row's tile.
        var icon: String
        var label: String
        // A few words under the name. One line, cut short when it runs long.
        var caption: String?
        // A word or two at the end of the row: what the choice comes to, or what is
        // wrong with it.
        var trail: String?
        // An amber dot before the trail, for a problem that is not the pick's own.
        var warns = false
        var checked = false
        // Kept in the list but not pickable, with a lock at its end. It still takes
        // focus and a click, so its reason can be read.
        var dimmed = false
        var hint: Line
        // Why a dimmed row cannot be picked, for its tooltip and for assistive tech.
        var help: String?
        var pick: () -> Void = {}
    }

    // Shown in place of a column's rows when it has none to offer.
    struct Note: Equatable {
        var title: String
        var text: String
    }

    struct Column {
        var icon: String
        var title: String
        // What this choice does, after its name in the heading.
        var role: String
        var hint: String
        // An amber word at the end of the heading, for a problem with the whole column.
        var flag: String?
        var rows: [Row] = []
        var note: Note?

        var checked: Int? { rows.firstIndex(where: \.checked) }
    }

    // How the two picks stand to each other.
    enum Tie: Equatable {
        // The second pick comes to nothing, so there is no wire.
        case none
        case live
        // The second pick is set but does not run. The wire is dotted and amber.
        case cut
    }

    var lead: Column
    var partner: Column?
    var tie: Tie = .none
    var summary: Line

    var staysOpen: Bool { partner != nil }

    // MARK: - Moving by keyboard

    enum Side: Hashable { case lead, partner }

    // One row's place: which column, and how far down it.
    struct Slot: Hashable {
        var side: Side
        var index: Int
    }

    enum Step { case up, down, left, right, swap }

    // The rows a column offers. A column that shows a note has none to move through.
    func rows(_ side: Side) -> [Row] {
        let column = side == .lead ? lead : partner
        return column?.note == nil ? column?.rows ?? [] : []
    }

    func row(at slot: Slot) -> Row? {
        let rows = rows(slot.side)
        return rows.indices.contains(slot.index) ? rows[slot.index] : nil
    }

    // Where focus goes next. Up and down stay in the column and wrap. Left and right
    // cross to the same row of the other column, or its last row when it is shorter.
    // A swap lands on the other column's pick. A step with nowhere to go stays put.
    func slot(_ step: Step, from slot: Slot) -> Slot {
        let other: Side = slot.side == .lead ? .partner : .lead
        switch step {
        case .up, .down:
            let count = rows(slot.side).count
            guard count > 0 else { return slot }
            return Slot(side: slot.side, index: (slot.index + (step == .down ? 1 : count - 1)) % count)
        case .left, .right:
            let across = rows(other).count
            guard (step == .right) == (other == .partner), across > 0 else { return slot }
            return Slot(side: other, index: min(slot.index, across - 1))
        case .swap:
            guard !rows(other).isEmpty else { return slot }
            return Slot(side: other, index: (other == .lead ? lead : partner)?.checked ?? 0)
        }
    }
}

struct PairedMenuView: View {
    let menu: PairedMenu
    let maxHeight: CGFloat
    let dismiss: () -> Void

    private typealias Side = PairedMenu.Side
    private typealias Slot = PairedMenu.Slot

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Slot?
    @State private var hoveredHeading: Side?
    @State private var shakes: [Slot: Int] = [:]
    // How often each row's mark has played its part: once each time the pointer comes
    // to the row, and once when it is picked.
    @State private var acts: [Slot: Int] = [:]
    @State private var pulses = 0
    @State private var wireShown = false
    // Off once the menu has landed, so only the first wire waits for the rows.
    @State private var landing = true
    @FocusState private var focused: Slot?

    private let rowHeight = PairedMenuMetrics.row

    var body: some View {
        VStack(spacing: 0) {
            MenuContentScrollView(maxHeight: max(rowHeight, maxHeight - PairedMenuMetrics.footRoom)) {
                columns
            }
            foot
        }
        .padding(Space.sm)
        .frame(width: menu.partner == nil ? PairedMenuMetrics.width / 2 : PairedMenuMetrics.width)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .tab, .return, .space], action: key)
        .onAppear {
            focused = Slot(side: .lead, index: menu.lead.checked ?? 0)
            wireShown = true
        }
        .task {
            try? await Task.sleep(for: .seconds(Arrivals.window))
            landing = false
        }
        .onChange(of: [menu.lead.checked, menu.partner?.checked]) { _, _ in
            if menu.tie == .live { pulses += 1 }
        }
        .onChange(of: menu.summary.text) { _, sentence in
            AccessibilityNotification.Announcement(sentence).post()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel([menu.lead.title, menu.partner?.title].compactMap { $0 }.joined(separator: " and "))
        .accessibilityValue(menu.summary.text)
    }

    // MARK: - Columns

    private var columns: some View {
        HStack(alignment: .top, spacing: 0) {
            column(menu.lead, side: .lead)
            if let partner = menu.partner {
                Color.clear.frame(width: PairedMenuMetrics.wireGap, height: 0)
                column(partner, side: .partner)
            }
        }
        .overlay {
            if menu.partner != nil {
                GeometryReader { geometry in wire(width: geometry.size.width) }
            }
        }
    }

    private func column(_ column: PairedMenu.Column, side: Side) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(column, side: side)
            if let note = column.note {
                self.note(note)
            } else {
                ZStack(alignment: .top) {
                    thumb(at: column.checked, side: side)
                    VStack(spacing: 0) {
                        ForEach(Array(column.rows.enumerated()), id: \.element.id) { index, row in
                            self.row(row, slot: Slot(side: side, index: index))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.title) \(column.role)")
    }

    private func heading(_ column: PairedMenu.Column, side: Side) -> some View {
        HStack(spacing: Space.md) {
            // As wide as a row's tile, so the title lines up with the names under it.
            Image(systemName: column.icon)
                .font(Typography.label)
                .frame(width: PairedMenuMetrics.tile)
            Text(column.title)
                .font(Typography.label)
            // A flag says more than the role does, and a column has no room for both.
            if let flag = column.flag {
                Spacer(minLength: Space.xs)
                Text(flag)
                    .font(Typography.micro)
                    .foregroundStyle(Theme.attentionText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xxs)
                    .background(RoundedRectangle(cornerRadius: Radius.tag).fill(Theme.attention.opacity(0.18)))
                    .fixedSize()
                    .transition(.fadeIn)
            } else {
                Text(column.role)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .padding(.leading, -Space.xxs)
                Spacer(minLength: 0)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, Space.md)
        .frame(height: PairedMenuMetrics.heading)
        .contentShape(Rectangle())
        .onPointerHover { inside in
            if inside { hoveredHeading = side } else if hoveredHeading == side { hoveredHeading = nil }
        }
        .motion(Motion.pop, value: column.flag)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(column.hint)
    }

    private func note(_ note: PairedMenu.Note) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(note.title)
                .font(Typography.body.weight(.semibold))
            Text(note.text)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(maxWidth: .infinity, minHeight: CGFloat(menu.lead.rows.count) * rowHeight, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.sunken))
        .transition(.fadeIn)
    }

    // The fill behind the pick. One per column, so a new pick slides it to its row
    // instead of one fill going out as another comes in.
    private func thumb(at index: Int?, side: Side) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.inset)
        return shape
            .fill(side == .lead ? Theme.accentFill : partnerWash)
            .overlay(shape.strokeBorder(side == .lead ? Color.clear : partnerEdge,
                                        lineWidth: PairedMenuMetrics.edge))
            .frame(height: rowHeight)
            .offset(y: CGFloat(index ?? 0) * rowHeight)
            .opacity(index == nil ? 0 : 1)
            .motion(Motion.control, value: index)
            .motion(Motion.reveal, value: menu.tie)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var partnerWash: Color {
        switch menu.tie {
        case .live: Theme.wash(Theme.accentNSColor, light: 0.09, dark: 0.13)
        case .cut: Theme.attention.opacity(0.18)
        case .none: Theme.field
        }
    }

    private var partnerEdge: Color {
        switch menu.tie {
        case .live: Theme.accent
        case .cut: Theme.attention
        case .none: Theme.settingsBorder
        }
    }

    private func ink(checked: Bool, side: Side) -> Color {
        guard checked else { return .primary }
        if side == .lead { return Theme.onFill }
        return switch menu.tie {
        case .live: Theme.accent
        case .cut: Theme.attentionText
        case .none: .primary
        }
    }

    // The tile behind a row's mark. Plain on every row but the pick, which takes the
    // colour of its own fill.
    private func tileFill(checked: Bool, side: Side) -> Color {
        guard checked else { return Theme.field }
        return side == .lead ? Theme.onFill.opacity(PairedMenuMetrics.tileOnFill) : partnerWash
    }

    private func row(_ row: PairedMenu.Row, slot: Slot) -> some View {
        let ink = ink(checked: row.checked, side: slot.side)
        let onFill = row.checked && slot.side == .lead
        let quiet = onFill ? AnyShapeStyle(Theme.onFill.opacity(PairedMenuMetrics.quietOnFill))
                           : AnyShapeStyle(.secondary)
        // The pick's mark takes its ink. Any other wakes from grey under the pointer.
        let markInk = row.checked && (slot.side == .lead || menu.tie != .none) ? AnyShapeStyle(ink)
            : hovered == slot && !row.dimmed ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        return Button { act(slot) } label: {
            HStack(spacing: Space.md) {
                Group {
                    Image(systemName: row.icon)
                        .font(Typography.body)
                        .foregroundStyle(markInk)
                        .actOut(row.icon, trigger: acts[slot] ?? 0)
                        .frame(width: PairedMenuMetrics.tile, height: PairedMenuMetrics.tile)
                        .background(RoundedRectangle(cornerRadius: Radius.inset)
                            .fill(tileFill(checked: row.checked, side: slot.side)))
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(row.label)
                            .font(Typography.body.weight(.semibold))
                            .foregroundStyle(ink)
                            .truncationMode(.middle)
                            .keyframeAnimator(initialValue: CGFloat(0),
                                              trigger: reduceMotion ? 0 : shakes[slot] ?? 0) { name, lean in
                                name.offset(x: lean)
                            } keyframes: { _ in
                                LinearKeyframe(-Space.xs, duration: Motion.shakeDuration / 5)
                                LinearKeyframe(Space.xs, duration: Motion.shakeDuration / 5)
                                LinearKeyframe(-Space.xxs, duration: Motion.shakeDuration / 5)
                                LinearKeyframe(Space.xxs, duration: Motion.shakeDuration / 5)
                                LinearKeyframe(0, duration: Motion.shakeDuration / 5)
                            }
                        if let caption = row.caption, !caption.isEmpty {
                            Text(caption)
                                .font(Typography.detail)
                                .foregroundStyle(quiet)
                                .contentTransition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Only the mark and the words fade, so the lock at the end stays readable.
                .opacity(row.dimmed ? PairedMenuMetrics.dimmed : 1)
                if let trail = row.trail {
                    HStack(spacing: Space.xs) {
                        if row.warns {
                            Circle()
                                .fill(Theme.attention)
                                .frame(width: PairedMenuMetrics.dot, height: PairedMenuMetrics.dot)
                        }
                        Text(trail)
                            .font(Typography.caption)
                            .foregroundStyle(row.checked && slot.side == .partner ? AnyShapeStyle(ink) : quiet)
                    }
                    .fixedSize()
                    .transition(.fadeIn)
                }
                ZStack {
                    Tick()
                        .trim(from: 0, to: row.checked ? 1 : 0)
                        .stroke(ink, style: StrokeStyle(lineWidth: PairedMenuMetrics.tickLine,
                                                        lineCap: .round, lineJoin: .round))
                        .motion(row.checked ? Motion.draw : Motion.leave, value: row.checked)
                    Image(systemName: "lock")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .opacity(row.dimmed ? 1 : 0)
                }
                .frame(width: PairedMenuMetrics.tick, height: PairedMenuMetrics.tick)
            }
            .lineLimit(1)
            .padding(.horizontal, Space.md)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset, active: !row.checked && !row.dimmed)
        .onPointerHover { inside in
            if inside {
                if hovered != slot, !row.dimmed { acts[slot, default: 0] += 1 }
                hovered = slot
            } else if hovered == slot {
                hovered = nil
            }
        }
        // A plain button only takes focus while macOS keyboard navigation is on. The
        // rows are the menu's only way round by keyboard, so they take it regardless.
        .focusable()
        .focusEffectDisabled()
        .focused($focused, equals: slot)
        .overlay {
            // Drawn inside the row, since the list clips at the column's own edge.
            FocusRingStroke(focused: focused == slot, cornerRadius: Radius.tag)
                .padding(Space.xs)
        }
        .motion(Motion.hover, value: hovered == slot)
        .motion(Motion.reveal, value: row.checked)
        .motion(Motion.reveal, value: row.trail)
        .motion(Motion.reveal, value: row.caption)
        .motion(Motion.reveal, value: row.dimmed)
        .arrivesInTurn(slot.index)
        .appTooltip(row.help)
        .accessibilityLabel(row.label)
        .accessibilityValue(row.trail ?? "")
        .accessibilityHint([row.caption.map { "\($0)." }, row.help ?? row.hint.text]
            .compactMap { $0 }.joined(separator: " "))
        .accessibilityAddTraits(row.checked ? .isSelected : [])
        .accessibilityRespondsToUserInteraction(!row.dimmed)
    }

    // MARK: - Wire

    private func wire(width: CGFloat) -> some View {
        let column = (width - PairedMenuMetrics.wireGap) / 2
        let from = menu.lead.checked
        let to = menu.partner?.checked
        let tie = from == nil || to == nil ? PairedMenu.Tie.none : menu.tie
        let fromY = y(of: from ?? 0)
        let toY = y(of: to ?? 0)
        return ZStack {
            TieLine(fromY: fromY, toY: toY, fromX: column, toX: column + PairedMenuMetrics.wireGap,
                    tie: wireShown ? tie : .none,
                    delay: landing ? Motion.revealDuration : 0)
                .motion(Motion.control, value: [fromY, toY])
            WirePulse(trigger: pulses,
                      runs: [WirePulse.Run(id: 0,
                                           wire: Wire(from: CGPoint(x: column, y: fromY),
                                                      to: CGPoint(x: column + PairedMenuMetrics.wireGap, y: toY),
                                                      axis: .horizontal),
                                           colour: Theme.brand)],
                      dot: PairedMenuMetrics.comet)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func y(of index: Int) -> CGFloat {
        PairedMenuMetrics.heading + (CGFloat(index) + 0.5) * rowHeight
    }

    // MARK: - Foot

    private var hint: PairedMenu.Line? {
        if let hovered, let row = menu.row(at: hovered) { return row.hint }
        if let hoveredHeading {
            return (hoveredHeading == .lead ? menu.lead : menu.partner).map { PairedMenu.Line($0.hint) }
        }
        if KeyboardFocusVisibility.shared.isVisible, let focused, let row = menu.row(at: focused) { return row.hint }
        return nil
    }

    private var foot: some View {
        let line = hint ?? menu.summary
        // A lone column is half as wide, so the same sentence takes twice the lines.
        let lines = menu.partner == nil ? 4 : 2
        return VStack(spacing: 0) {
            Hairline()
            ZStack(alignment: .topLeading) {
                // Holds the foot at its full height whatever the sentence, so the menu
                // never changes size under the pointer.
                Text(String(repeating: "\n", count: lines - 1))
                    .font(Typography.detail)
                    .hidden()
                    .accessibilityHidden(true)
                Text(Self.attributed(line))
                    .lineLimit(lines)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(line.text)
                    .transition(.opacity)
            }
            .padding(.horizontal, Space.md)
            .padding(.top, Space.md)
            .padding(.bottom, Space.xs)
        }
        .padding(.top, Space.sm)
        .motion(Motion.hover, value: line)
        // The rows already carry their sentences as hints, and the summary is the
        // menu's own value.
        .accessibilityHidden(true)
    }

    static func attributed(_ line: PairedMenu.Line) -> AttributedString {
        var sentence = AttributedString()
        for span in line.spans {
            var part = AttributedString(span.text)
            switch span.tone {
            case .plain:
                part.font = Typography.detail
                part.foregroundColor = Theme.secondaryText
            case .strong:
                part.font = Typography.label
                part.foregroundColor = Color.primary
            case .warn:
                part.font = Typography.detail
                part.foregroundColor = Theme.attentionText
            case .code:
                part.font = Typography.data
                part.foregroundColor = Theme.secondaryText
            }
            sentence += part
        }
        return sentence
    }

    // MARK: - Picking and keys

    private func act(_ slot: Slot) {
        guard let row = menu.row(at: slot) else { return }
        focused = slot
        // A row that cannot be picked still answers: its name shakes, and its reason is
        // in the foot while the pointer or focus is on it.
        guard !row.dimmed else {
            shakes[slot, default: 0] += 1
            return
        }
        row.pick()
        acts[slot, default: 0] += 1
        if !menu.staysOpen { dismiss() }
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let slot = focused ?? Slot(side: .lead, index: menu.lead.checked ?? 0)
        switch press.key {
        case .upArrow: focused = menu.slot(.up, from: slot)
        case .downArrow: focused = menu.slot(.down, from: slot)
        case .leftArrow: focused = menu.slot(.left, from: slot)
        case .rightArrow: focused = menu.slot(.right, from: slot)
        case .tab: focused = menu.slot(.swap, from: slot)
        case .return, .space: act(slot)
        default: return .ignored
        }
        return .handled
    }
}

// The tick on a picked row, as a line, so it can draw itself.
private struct Tick: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.minY + rect.height * 0.53))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.minY + rect.height * 0.72))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.8, y: rect.minY + rect.height * 0.29))
        return path
    }
}

// The wire between the two picks, with a mark at each end. Its ends are animatable, so
// when a pick moves the wire follows it instead of jumping to the new row.
nonisolated private struct TieLine: View, Animatable {
    var fromY: CGFloat
    var toY: CGFloat
    let fromX: CGFloat
    let toX: CGFloat
    let tie: PairedMenu.Tie
    let delay: TimeInterval

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(fromY, toY) }
        set {
            fromY = newValue.first
            toY = newValue.second
        }
    }

    var body: some View {
        let wire = Wire(from: CGPoint(x: fromX, y: fromY), to: CGPoint(x: toX, y: toY), axis: .horizontal)
        ZStack {
            WireLine(wire: wire, look: tie == .live ? .solid : tie == .cut ? .dotted : .hidden,
                     delay: delay, colour: tie == .cut ? Theme.attention : Theme.accent)
            TieEnds(from: wire.from, to: wire.to, tie: tie, delay: delay)
        }
    }
}

// The marks at the two ends of the wire: a nub where it leaves the first pick and a
// port where it meets the second.
private struct TieEnds: View {
    let from: CGPoint
    let to: CGPoint
    let tie: PairedMenu.Tie
    let delay: TimeInterval

    var body: some View {
        let colour = tie == .cut ? Theme.attention : Theme.accent
        Group {
            Circle()
                .fill(tie == .cut ? Theme.attention : Theme.accentFill)
                .frame(width: PairedMenuMetrics.nub, height: PairedMenuMetrics.nub)
                .position(from)
            // Filled while the pair works together, and an empty ring while it does not.
            Circle()
                .fill(tie == .live ? colour : Theme.card)
                .overlay(Circle().strokeBorder(colour, lineWidth: PairedMenuMetrics.edge))
                .frame(width: PairedMenuMetrics.port, height: PairedMenuMetrics.port)
                .position(to)
        }
        .opacity(tie == .none ? 0 : 1)
        .motion(tie == .none ? Motion.leave : Motion.reveal.delay(delay), value: tie)
    }
}
