import SwiftUI
import StationCore

// A menu whose rows each stand for a kind of thing, where a row can unfold into the few
// ways there are to make one. It rests as plain rows. A click on a row that unfolds
// opens it in place: its name stays as a small heading and its options sit side by side
// as tiles under it. Only one row is open at a time, so opening a second closes the
// first and the menu keeps its height.
//
// A row opens on a click and never on hover, so the menu does not change shape under a
// moving pointer and an open row can be read without holding the pointer still.
struct UnfoldingMenu {
    struct Option {
        let label: String
        let icon: String
        // What picking it does, in a sentence short enough for two lines of a tile.
        let detail: String
        // The option's full name for assistive tech, when the tile's own is cut down
        // to fit beside its row's heading.
        var name: String? = nil
        var handler: () -> Void = {}
    }

    struct Row {
        let label: String
        let icon: String
        let subtitle: String
        // The tiles the row unfolds into. With none it is a plain row that runs its
        // handler.
        var options: [Option] = []
        var handler: () -> Void = {}

        var unfolds: Bool { !options.isEmpty }
    }

    var rows: [Row]

    // MARK: - Size

    func height(open: Bool) -> CGFloat {
        Space.md + CGFloat(rows.count) * UnfoldingMenuMetrics.row
            + (open ? UnfoldingMenuMetrics.openRow - UnfoldingMenuMetrics.row : 0) + Space.sm
    }

    // The room the menu takes where it is placed: its height with a row open. Keeping
    // this the same open or closed leaves the menu's place fixed, so a row grows away
    // from the control the menu hangs on and the rows nearer that control never move.
    var room: CGFloat { height(open: rows.contains(where: \.unfolds)) }

    // MARK: - Moving by keyboard

    // One place keyboard focus can rest.
    enum Stop: Hashable {
        case row(Int)
        case heading(Int)
        case option(row: Int, index: Int)
    }

    enum Step { case up, down, left, right }

    // Everything that can be seen, top to bottom. An open row gives its heading and
    // its options in place of itself.
    func stops(open: Int?) -> [Stop] {
        rows.indices.flatMap { index -> [Stop] in
            guard index == open, rows[index].unfolds else { return [.row(index)] }
            return [.heading(index)] + rows[index].options.indices.map { .option(row: index, index: $0) }
        }
    }

    // Where focus goes next. Up and down walk every stop and wrap. Left and right move
    // between an open row's options. A step with nowhere to go stays put.
    func stop(_ step: Step, from stop: Stop?, open: Int?) -> Stop? {
        let stops = stops(open: open)
        switch step {
        case .up, .down:
            guard let stop, let at = stops.firstIndex(of: stop) else {
                return step == .down ? stops.first : stops.last
            }
            return stops[(at + (step == .down ? 1 : stops.count - 1)) % stops.count]
        case .left, .right:
            guard case .option(let row, let index) = stop else { return stop }
            let next = index + (step == .right ? 1 : -1)
            return rows[row].options.indices.contains(next) ? .option(row: row, index: next) : stop
        }
    }
}

struct UnfoldingMenuView: View {
    let menu: UnfoldingMenu
    // Which row is open. It belongs to the menu and not to a row, so two rows can trade
    // height and Escape can fold the open one before it closes the menu.
    @Binding var open: Int?
    // Whether the menu hangs above its control. The rows then keep to the bottom of the
    // room and an opening row grows upward.
    var growsUp = true
    // Closes the menu and then runs what was picked.
    let run: (@escaping () -> Void) -> Void

    private typealias Stop = UnfoldingMenu.Stop

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Stop?
    // How often each row has been opened, so its tiles' marks play once each time.
    @State private var lands: [Int: Int] = [:]
    @FocusState private var focused: Stop?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(menu.rows.enumerated()), id: \.offset) { index, row in
                Group {
                    if row.unfolds {
                        fold(row, at: index)
                    } else {
                        closedRow(row, at: index, shown: true)
                    }
                }
                .arrivesInTurn(index)
            }
        }
        .padding(.top, Space.md)
        .padding(.bottom, Space.sm)
        .frame(idealWidth: UnfoldingMenuMetrics.width)
        .floatingCard(cornerRadius: Radius.floating)
        .frame(height: menu.room, alignment: growsUp ? .bottom : .top)
        // Sizes move on one curve for the whole menu, so a row that closes gives its
        // height to the one that opens. Under Reduce Motion they land at once.
        .motion(open == nil ? Motion.leave : Motion.control, value: open)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .tab, .return, .space], action: key)
        .onAppear { focused = menu.stops(open: open).first }
        .onChange(of: open) { was, now in
            hovered = nil
            if let now {
                lands[now, default: 0] += 1
                focused = .option(row: now, index: 0)
            } else if let was {
                focused = .row(was)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: - Rows

    // A row that unfolds. Its three parts share one frame: the plain row at the bottom,
    // the heading at the top, and the tiles under the heading, which grow with the frame.
    private func fold(_ row: UnfoldingMenu.Row, at index: Int) -> some View {
        let isOpen = open == index
        return ZStack(alignment: .top) {
            HStack(spacing: Space.sm) {
                ForEach(Array(row.options.enumerated()), id: \.offset) { at, option in
                    tile(option, at: at, of: row.options.count, row: index, shown: isOpen)
                }
            }
            .padding(.top, UnfoldingMenuMetrics.heading)
            .padding(.bottom, Space.xxs)
            .padding(.horizontal, Space.md)

            heading(row, at: index, shown: isOpen)

            closedRow(row, at: index, shown: !isOpen)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(height: isOpen ? UnfoldingMenuMetrics.openRow : UnfoldingMenuMetrics.row)
        .clipped()
    }

    private func closedRow(_ row: UnfoldingMenu.Row, at index: Int, shown: Bool) -> some View {
        let stop = Stop.row(index)
        return part(stop, shown: shown, cornerRadius: Radius.inset) {
            HStack(spacing: Space.sm) {
                Image(systemName: row.icon)
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: UnfoldingMenuMetrics.mark, height: UnfoldingMenuMetrics.mark)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(row.label)
                        .font(Typography.body.weight(.semibold))
                    Text(row.subtitle)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if row.unfolds {
                    SplitMark()
                        .foregroundStyle(hovered == stop ? HierarchicalShapeStyle.secondary : .tertiary)
                        .motion(Motion.hover, value: hovered == stop)
                }
            }
            .padding(.horizontal, Space.md)
            .frame(height: UnfoldingMenuMetrics.row)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, Space.xs)
        // The words lift away as the row opens and settle back when it folds.
        .animation(shown ? Motion.reveal : Motion.leave) {
            $0.opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : -UnfoldingMenuMetrics.travel)
        }
        .accessibilityLabel(row.label)
        .accessibilityHint(row.subtitle)
        .accessibilityValue(row.unfolds ? "Collapsed" : "")
    }

    // The open row's name. It says what the tiles belong to, and a click folds the row.
    private func heading(_ row: UnfoldingMenu.Row, at index: Int, shown: Bool) -> some View {
        let stop = Stop.heading(index)
        let lit = hovered == stop
        return part(stop, shown: shown, cornerRadius: Radius.inset) {
            HStack(spacing: Space.sm) {
                Text(row.label)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(lit ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(Typography.micro)
                    .foregroundStyle(lit ? HierarchicalShapeStyle.secondary : .tertiary)
            }
            .lineLimit(1)
            .padding(.horizontal, Space.md)
            .frame(height: UnfoldingMenuMetrics.heading - Space.xs)
            .contentShape(Rectangle())
            .motion(Motion.hover, value: lit)
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, Space.xxs)
        .animation(shown ? Motion.reveal : Motion.leave) {
            $0.opacity(shown ? 1 : 0)
                .offset(y: shown || reduceMotion ? 0 : UnfoldingMenuMetrics.travel)
        }
        .accessibilityLabel("Fold \(row.label) back")
        .accessibilityValue("Expanded")
    }

    // One option of an open row. The tiles start touching, as the one row they came
    // from, and part, each a beat behind the one before. They are moved and faded and
    // never scaled, so anything AppKit-backed inside stays laid out.
    private func tile(_ option: UnfoldingMenu.Option, at: Int, of count: Int, row: Int, shown: Bool) -> some View {
        let stop = Stop.option(row: row, index: at)
        let hot = hovered == stop || (focused == stop && KeyboardFocusVisibility.shared.isVisible)
        let shape = RoundedRectangle(cornerRadius: Radius.card)
        let towardsMiddle: CGFloat = at == 0 ? 1 : at == count - 1 ? -1 : 0
        return part(stop, shown: shown, cornerRadius: Radius.card, fills: false) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Image(systemName: option.icon)
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(hot ? Theme.onFill : Theme.accent)
                    .actOut(option.icon, trigger: lands[row] ?? 0)
                    .frame(width: UnfoldingMenuMetrics.chip, height: UnfoldingMenuMetrics.chip)
                    .background(RoundedRectangle(cornerRadius: Radius.control)
                        .fill(hot ? Theme.accentFill : Theme.accent.opacity(UnfoldingMenuMetrics.chipWash)))
                    .padding(.bottom, Space.xs)
                Text(option.label)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                Text(option.detail)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Space.md)
            // No least height, so the tile follows the row's frame as it opens and its
            // words are uncovered instead of spilling over the row below.
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .background(shape.fill(hot ? UnfoldingMenuMetrics.hotWash : Theme.field))
            .overlay(shape.strokeBorder(hot ? Theme.accent.opacity(UnfoldingMenuMetrics.hotEdge) : Theme.hairline))
            .clipShape(shape)
            .contentShape(shape)
            .motion(Motion.hover, value: hot)
        }
        .animation(shown ? Motion.reveal.delay(Double(at) * Motion.stagger * 2) : Motion.leave) {
            $0.opacity(shown ? 1 : 0)
                .offset(x: shown || reduceMotion ? 0 : towardsMiddle * Space.sm / 2)
        }
        .accessibilityLabel(option.name ?? option.label)
        .accessibilityHint(option.detail)
    }

    // What every row, heading and tile shares: a press, the pointer, keyboard focus,
    // and standing out of the way while it is not the part on show.
    private func part<Label: View>(_ stop: Stop, shown: Bool, cornerRadius: CGFloat, fills: Bool = true,
                                   @ViewBuilder label: () -> Label) -> some View {
        Button { act(stop) } label: { label() }
            .buttonStyle(UnfoldingPressStyle(cornerRadius: cornerRadius, dips: !fills))
            .hoverFill(cornerRadius: cornerRadius, active: fills && shown)
            .onPointerHover { inside in
                if inside { hovered = stop } else if hovered == stop { hovered = nil }
            }
            // A plain button only takes focus while macOS keyboard navigation is on. The
            // parts are the menu's only way round by keyboard, so they take it regardless.
            .focusable()
            .focusEffectDisabled()
            .focused($focused, equals: stop)
            .overlay {
                // Drawn inside the part, since an open row clips at its own edge.
                FocusRingStroke(focused: focused == stop, cornerRadius: cornerRadius)
                    .padding(Space.xxs)
            }
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }

    // MARK: - Picking and keys

    private func act(_ stop: Stop) {
        switch stop {
        case .row(let index):
            let row = menu.rows[index]
            if row.unfolds { open = index } else { run(row.handler) }
        case .heading:
            open = nil
        case .option(let row, let index):
            run(menu.rows[row].options[index].handler)
        }
    }

    // Tab walks the same stops as the arrows, so focus never lands on a part that is
    // out of sight.
    private func key(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .upArrow: focused = menu.stop(.up, from: focused, open: open)
        case .downArrow: focused = menu.stop(.down, from: focused, open: open)
        case .leftArrow: focused = menu.stop(.left, from: focused, open: open)
        case .rightArrow: focused = menu.stop(.right, from: focused, open: open)
        case .tab: focused = menu.stop(press.modifiers.contains(.shift) ? .up : .down, from: focused, open: open)
        case .return, .space:
            guard let focused else { return .ignored }
            act(focused)
        default: return .ignored
        }
        return .handled
    }
}

// The answer to a press: a row's fill deepens, and a tile dips a point as well.
private struct UnfoldingPressStyle: ButtonStyle {
    let cornerRadius: CGFloat
    let dips: Bool

    func makeBody(configuration: Configuration) -> some View {
        Pressed(label: configuration.label, pressed: configuration.isPressed,
                cornerRadius: cornerRadius, dips: dips)
    }

    private struct Pressed: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let cornerRadius: CGFloat
        let dips: Bool

        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            label
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(Color.primary.opacity(pressed ? UnfoldingMenuMetrics.pressed : 0))
                        .allowsHitTesting(false)
                }
                .offset(y: dips && pressed && !reduceMotion ? UnfoldingMenuMetrics.dip : 0)
                .animation(Motion.hover, value: pressed)
        }
    }
}

// Two small boxes side by side at the end of a row, which say the row splits in two.
private struct SplitMark: View {
    var body: some View {
        HStack(spacing: Space.xxs) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: UnfoldingMenuMetrics.boxCorner)
                    .strokeBorder(lineWidth: UnfoldingMenuMetrics.boxLine)
                    .frame(width: UnfoldingMenuMetrics.box.width, height: UnfoldingMenuMetrics.box.height)
            }
        }
        .accessibilityHidden(true)
    }
}
