import SwiftUI
import StationCore

// A menu for one choice that needs a few words to pick well, such as a model. Each row
// is a tile with the choice's mark, its name over a caption of a few words, and a tick
// at the end of the pick, which sits on a solid fill. A row's longer sentence is read
// out as its hint. A pick closes it.
struct TileMenu {
    struct Row: Identifiable {
        let id: String
        // The mark on the row's tile.
        var icon: String
        var label: String
        // A few words under the name. One line, cut short when it runs long.
        var caption: String?
        var checked = false
        var hint: String
        var pick: () -> Void = {}
    }

    var icon: String
    var title: String
    // What this choice does, after its name in the heading.
    var role: String
    var hint: String
    var rows: [Row] = []

    var checked: Int? { rows.firstIndex(where: \.checked) }

    // Where focus goes on a step up or down. It wraps at both ends.
    func index(after index: Int, down: Bool) -> Int {
        guard !rows.isEmpty else { return index }
        return (index + (down ? 1 : rows.count - 1)) % rows.count
    }
}

struct TileMenuView: View {
    let menu: TileMenu
    let maxHeight: CGFloat
    let dismiss: () -> Void

    @State private var hovered: Int?
    // How often each row's mark has played its part: once each time the pointer comes
    // to the row, and once when it is picked.
    @State private var acts: [Int: Int] = [:]
    @FocusState private var focused: Int?

    private let rowHeight = TileMenuMetrics.row

    var body: some View {
        MenuContentScrollView(maxHeight: max(rowHeight, maxHeight)) {
            list
        }
        .padding(Space.sm)
        .frame(width: TileMenuMetrics.width)
        .onKeyPress(keys: [.upArrow, .downArrow, .return, .space], action: key)
        .onAppear { focused = menu.checked ?? 0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(menu.title)
        .accessibilityValue(menu.checked.map { menu.rows[$0].label } ?? "")
    }

    // MARK: - Rows

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            ZStack(alignment: .top) {
                thumb
                VStack(spacing: 0) {
                    ForEach(Array(menu.rows.enumerated()), id: \.element.id) { index, row in
                        self.row(row, index: index)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(menu.title) \(menu.role)")
    }

    private var heading: some View {
        HStack(spacing: Space.md) {
            // As wide as a row's tile, so the title lines up with the names under it.
            Image(systemName: menu.icon)
                .font(Typography.label)
                .frame(width: TileMenuMetrics.tile)
            Text(menu.title)
                .font(Typography.label)
            Text(menu.role)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .padding(.leading, -Space.xxs)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, Space.md)
        .frame(height: TileMenuMetrics.heading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint(menu.hint)
    }

    // The fill behind the pick. There is one, so a new pick slides it to its row
    // instead of one fill going out as another comes in.
    private var thumb: some View {
        RoundedRectangle(cornerRadius: Radius.inset)
            .fill(Theme.accentFill)
            .frame(height: rowHeight)
            .offset(y: CGFloat(menu.checked ?? 0) * rowHeight)
            .opacity(menu.checked == nil ? 0 : 1)
            .motion(Motion.control, value: menu.checked)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func row(_ row: TileMenu.Row, index: Int) -> some View {
        let ink = row.checked ? Theme.onFill : Color.primary
        let quiet = row.checked ? AnyShapeStyle(Theme.onFill.opacity(TileMenuMetrics.quietOnFill))
                                : AnyShapeStyle(.secondary)
        // The pick's mark takes its ink. Any other wakes from grey under the pointer.
        let markInk = row.checked ? AnyShapeStyle(ink)
            : hovered == index ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        return Button { act(index) } label: {
            HStack(spacing: Space.md) {
                Image(systemName: row.icon)
                    .font(Typography.body)
                    .foregroundStyle(markInk)
                    .actOut(row.icon, trigger: acts[index] ?? 0)
                    .frame(width: TileMenuMetrics.tile, height: TileMenuMetrics.tile)
                    .background(RoundedRectangle(cornerRadius: Radius.inset)
                        .fill(row.checked ? Theme.onFill.opacity(TileMenuMetrics.tileOnFill) : Theme.field))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(row.label)
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(ink)
                        .truncationMode(.middle)
                    if let caption = row.caption, !caption.isEmpty {
                        Text(caption)
                            .font(Typography.detail)
                            .foregroundStyle(quiet)
                            .contentTransition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Tick()
                    .trim(from: 0, to: row.checked ? 1 : 0)
                    .stroke(ink, style: StrokeStyle(lineWidth: TileMenuMetrics.tickLine,
                                                    lineCap: .round, lineJoin: .round))
                    .motion(row.checked ? Motion.draw : Motion.leave, value: row.checked)
                    .frame(width: TileMenuMetrics.tick, height: TileMenuMetrics.tick)
            }
            .lineLimit(1)
            .padding(.horizontal, Space.md)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset, active: !row.checked)
        .onPointerHover { inside in
            if inside {
                if hovered != index { acts[index, default: 0] += 1 }
                hovered = index
            } else if hovered == index {
                hovered = nil
            }
        }
        // A plain button only takes focus while macOS keyboard navigation is on. The
        // rows are the menu's only way round by keyboard, so they take it regardless.
        .focusable()
        .focusEffectDisabled()
        .focused($focused, equals: index)
        .overlay {
            // Drawn inside the row, since the list clips at its own edge.
            FocusRingStroke(focused: focused == index, cornerRadius: Radius.tag)
                .padding(Space.xs)
        }
        .motion(Motion.hover, value: hovered == index)
        .motion(Motion.reveal, value: row.checked)
        .motion(Motion.reveal, value: row.caption)
        .arrivesInTurn(index)
        .accessibilityLabel(row.label)
        .accessibilityHint([row.caption.map { "\($0)." }, row.hint]
            .compactMap { $0 }.joined(separator: " "))
        .accessibilityAddTraits(row.checked ? .isSelected : [])
    }

    // MARK: - Picking and keys

    private func act(_ index: Int) {
        guard menu.rows.indices.contains(index) else { return }
        focused = index
        dismiss()
        menu.rows[index].pick()
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let index = focused ?? menu.checked ?? 0
        switch press.key {
        case .upArrow: focused = menu.index(after: index, down: false)
        case .downArrow: focused = menu.index(after: index, down: true)
        case .return, .space: act(index)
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
