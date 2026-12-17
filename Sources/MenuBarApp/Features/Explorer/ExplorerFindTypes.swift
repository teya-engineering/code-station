import SwiftUI
import StationCore

// Where the More chip sits in the Find dialog, so the panel it opens can hang under it.
struct ExplorerFindTypeAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

// The file types a content search can be narrowed to. A file is searched when it has any
// ticked type, and every file is searched while none is ticked.
//
// The chips carry no match counts. The search comes in pages, so a count for each type
// would mean reading every file to its end.
struct ExplorerFindTypeRow: View {
    let kinds: [FileKindCount]
    @Binding var types: FileTypeFilter
    let isOpen: Bool
    let toggleMore: () -> Void

    // The types that get a chip of their own, so the usual ones are one click away.
    private static let commonCount = 4

    @State private var chipsWidth: CGFloat = 0
    // Whether chips are scrolled out of sight at each end.
    @State private var hidden = HiddenEnds()
    @State private var moreHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The common types keep their places whatever is ticked, so a chip is always where it
    // was last time. A type ticked in the panel comes after them, and goes again once it
    // is turned off.
    private var shownKinds: [String] {
        let common = kinds.prefix(Self.commonCount).map(\.kind)
        return common + types.kinds.filter { !common.contains($0) }
    }

    private struct HiddenEnds: Equatable {
        var leading = false
        var trailing = false
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: Space.sm) {
                        ToggleChip("All files", isOn: allFiles)
                        ForEach(shownKinds, id: \.self) { kind in
                            ToggleChip("." + kind, isOn: ticked(kind), monospaced: true)
                                .id(kind)
                                .transition(arrival)
                        }
                        ForEach(types.names, id: \.self) { name in
                            ToggleChip(name, isOn: named(name), monospaced: true)
                                .id("named " + name)
                                .accessibilityLabel("Files named \(name)")
                                .transition(arrival)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipsWidth = $0 }
                    .motion(Motion.control, value: types)
                    .motion(Motion.control, value: kinds)
                }
                // Never, rather than hidden: with scroll bars set to always show, a hidden
                // one still keeps its room, and the chips would sit above the More chip.
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: HiddenEnds.self) { geometry in
                    let past = geometry.contentSize.width - geometry.contentOffset.x - geometry.containerSize.width
                    return HiddenEnds(leading: geometry.contentOffset.x > 1, trailing: past > 1)
                } action: { _, ends in
                    hidden = ends
                }
                .onChange(of: types) { old, new in
                    let added = new.names.last { !old.names.contains($0) }.map { "named " + $0 }
                        ?? new.kinds.last { !old.kinds.contains($0) }
                    guard let added else { return }
                    withAnimation(reduceMotion ? nil : Motion.control) { proxy.scrollTo(added, anchor: .trailing) }
                }
            }
            .frame(maxWidth: chipsWidth)
            // An end fades while there are chips to scroll to past it.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(hidden.leading ? 0 : 1), .black],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: Space.lg)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(hidden.trailing ? 0 : 1)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: Space.lg)
                }
            }
            .motion(Motion.hover, value: hidden)
            .layoutPriority(1)

            moreChip
            Spacer(minLength: 0)
        }
        .frame(height: ControlHeight.sm)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File types to search")
    }

    // Stays at the end of the row however far the chips scroll.
    private var moreChip: some View {
        Button(action: toggleMore) {
            HStack(spacing: Space.xs) {
                Text("More").font(Typography.caption.weight(.medium))
                MenuChevron()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.sm)
            .background(Capsule().fill(isOpen || moreHovering ? Theme.field : Theme.card))
            .overlay(Capsule().strokeBorder(Theme.border))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .environment(\.menuIsOpen, isOpen)
        .hoverLift(moreHovering)
        .onPointerHover { moreHovering = $0 }
        .motion(Motion.hover, value: moreHovering)
        .anchorPreference(key: ExplorerFindTypeAnchor.self, value: .bounds) { $0 }
        .accessibilityLabel("More file types")
        .accessibilityValue(isOpen ? "Shown" : "Hidden")
    }

    private var arrival: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .offset(x: -Space.sm)), removal: .opacity)
    }

    private var allFiles: Binding<Bool> {
        Binding { !types.isOn } set: { _ in types = FileTypeFilter() }
    }

    private func ticked(_ kind: String) -> Binding<Bool> {
        Binding { types.kinds.contains(kind) } set: { _ in types.toggle(kind: kind) }
    }

    // A name has no off state to rest in: turning its chip off takes the name away.
    private func named(_ name: String) -> Binding<Bool> {
        Binding { true } set: { _ in types.remove(name: name) }
    }
}

// Every type in the folder with how many files have it, and a field to narrow the list or
// to name files by hand, such as `*Test.java`.
struct ExplorerFindTypePanel: View {
    let kinds: [FileKindCount]
    @Binding var types: FileTypeFilter
    var focused: FocusState<Bool>.Binding
    let close: () -> Void

    @State private var typed = ""
    @State private var cursor = 0
    @State private var drawn = false

    private enum Row: Identifiable {
        case name(String)
        case kind(FileKindCount)

        var id: String {
            switch self {
            case .name(let name): "named " + name
            case .kind(let kind): kind.kind
            }
        }
    }

    // Text that is no known type is offered as a name to filter by. Anything else only
    // narrows the list.
    private var rows: [Row] {
        guard let entry = FileTypeEntry(typed: typed) else { return kinds.map(Row.kind) }
        let known = kinds.contains { $0.kind == entry.kind }
        let offer: [Row] = known || types.names.contains(entry.name) ? [] : [.name(entry.name)]
        return offer + kinds.filter { $0.kind.contains(entry.kind) }.map(Row.kind)
    }

    var body: some View {
        let rows = rows
        let most = Double(kinds.first?.files ?? 1)
        return VStack(alignment: .leading, spacing: Space.sm) {
            TextField("Extension or name, such as *Test.java", text: $typed)
                .textFieldStyle(.plain)
                .font(Typography.detail)
                .focused(focused)
                .onSubmit { if rows.indices.contains(cursor) { pick(rows[cursor]) } }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    guard !rows.isEmpty else { return .handled }
                    cursor = (cursor + (press.key == .upArrow ? -1 : 1) + rows.count) % rows.count
                    return .handled
                }
                .onExitCommand(perform: close)
                .accessibilityLabel("Extension or name")
                .padding(.horizontal, Space.md)
                .frame(height: ControlHeight.md)
                .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.field))
                .overlay(RoundedRectangle(cornerRadius: Radius.inset)
                    .stroke(focused.wrappedValue ? Theme.accent : Theme.border))

            if !rows.isEmpty {
                ScrollViewReader { proxy in
                    MenuContentScrollView(maxHeight: FindMetrics.typeList) {
                        VStack(spacing: Space.xxs) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                rowView(row, index: index, most: most).id(row.id)
                            }
                        }
                    }
                    .onChange(of: cursor) {
                        if rows.indices.contains(cursor) { proxy.scrollTo(rows[cursor].id) }
                    }
                }
            }

            Text(rows.isEmpty ? "Nothing to add. That name is already a filter."
                              : "Ticked types are searched together.")
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Space.md)
                .padding(.bottom, Space.xs)
        }
        .padding(Space.sm)
        .frame(width: FindMetrics.typePanelWidth)
        .floatingCard(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("More file types")
        .onChange(of: typed) { cursor = 0 }
        .onAppear {
            focused.request()
            drawn = true
        }
    }

    @ViewBuilder private func rowView(_ row: Row, index: Int, most: Double) -> some View {
        Button { pick(row) } label: {
            HStack(spacing: Space.md) {
                switch row {
                case .name(let name):
                    Image(systemName: "plus")
                        .font(Typography.micro)
                        .frame(width: Space.xl)
                    Text("Only files named \(name)")
                        .font(Typography.detail.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                case .kind(let kind):
                    let ticked = types.kinds.contains(kind.kind)
                    CheckboxMark(isOn: ticked)
                    Text("." + kind.kind)
                        .font(Typography.data)
                        .lineLimit(1)
                        .frame(width: FindMetrics.typeName, alignment: .leading)
                    // How much of the folder the type makes up, beside the most common one.
                    Meter(fraction: drawn ? Double(kind.files) / most : 0,
                          colour: ticked ? Theme.accent : Theme.dotOff, height: FindMetrics.typeBar)
                        .motion(Motion.draw, value: drawn)
                    Text(counted(kind.files, "file"))
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: FindMetrics.typeCount, alignment: .trailing)
                }
            }
            .foregroundStyle(isName(row) ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
            .padding(.horizontal, Space.md)
            .frame(height: FindMetrics.lineRow)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(cursor == index ? Theme.field : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The pointer and the arrow keys move one mark, so two rows are never lit at once.
        .onPointerHover { if $0 { cursor = index } }
        .motion(Motion.hover, value: cursor)
        .motion(Motion.control, value: types)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(for: row))
        .accessibilityValue(value(for: row))
        .accessibilityAddTraits(isName(row) ? [] : .isToggle)
    }

    private func isName(_ row: Row) -> Bool {
        if case .name = row { true } else { false }
    }

    private func label(for row: Row) -> String {
        switch row {
        case .name(let name): "Only files named \(name)"
        case .kind(let kind): ".\(kind.kind), \(counted(kind.files, "file"))"
        }
    }

    private func value(for row: Row) -> String {
        switch row {
        case .name: ""
        case .kind(let kind): types.kinds.contains(kind.kind) ? "On" : "Off"
        }
    }

    private func pick(_ row: Row) {
        switch row {
        case .name(let name):
            types.add(name: name)
            typed = ""
        case .kind(let kind):
            types.toggle(kind: kind.kind)
        }
    }
}
