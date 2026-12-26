import AppKit
import SwiftUI
import StationCore

private let menuMinimumWidth: CGFloat = 170
// A row takes the width its own text asks for, so a subtitle carrying something long -
// a shell command, a path, a URL - would otherwise drag the whole menu across the window.
private let menuSubtitleMaximumWidth: CGFloat = 360

// The right-click menu, drawn by the app rather than by AppKit. The system menu cannot
// be styled and arrives in the system's own font and colours, so it reads as a piece of
// another program sitting on top of this one; this menu uses the same palette, type and
// rows as the rest of the window, the way the in-app dialog does.
enum MenuEntry {
    case item(MenuItem)
    case searchable(SearchableMenuItems)
    case cards([MenuCardItem])
    case icons([MenuItem])
    case separator
    case fileSubject(String)
    // A small capitals label over a run of rows, for a menu that offers more than one
    // kind of choice.
    case heading(String)
    // A quiet line of text that says what the rows around it do. It cannot be picked.
    case note(String)
    // Two choices made as a pair, each in its own column. It is the whole menu, and it
    // is read again whenever what it shows changes, since the menu stays open after a
    // pick.
    case paired(() -> PairedMenu)
    // Rows that each unfold into a few options in place. It is the whole menu.
    case unfolding(UnfoldingMenu)

    static func item(_ label: String,
                     kind: MenuItem.Kind = .plain,
                     projectTint: Theme.ProjectTint? = nil,
                     icon: String? = nil,
                     iconTint: Color? = nil,
                     meter: Int? = nil,
                     stroke: Int? = nil,
                     image: NSImage? = nil,
                     imageShape: MenuItem.ImageShape = .circle,
                     checked: Bool = false,
                     showsUpdate: Bool = false,
                     badge: String? = nil,
                     badgeTint: Color? = nil,
                     subtitle: String? = nil,
                     monospacedSubtitle: Bool = false,
                     detail: String? = nil,
                     detailColour: Color? = nil,
                     disabled: Bool = false,
                     help: String? = nil,
                     action: @escaping () -> Void) -> MenuEntry {
        .item(MenuItem(label: label, kind: kind, projectTint: projectTint,
                       icon: icon, iconTint: iconTint, meter: meter, stroke: stroke, image: image,
                       imageShape: imageShape, checked: checked,
                       showsUpdate: showsUpdate,
                       badge: badge, badgeTint: badgeTint, subtitle: subtitle,
                       monospacedSubtitle: monospacedSubtitle,
                       detail: detail, detailColour: detailColour,
                       isDisabled: disabled, help: help,
                       handler: disabled ? nil : action))
    }

    // A row that opens a second, smaller menu beside it, for a choice that belongs to the
    // row's thing but would crowd the first menu. It opens under the pointer, on a click
    // and on the right arrow key.
    static func submenu(_ label: String,
                        icon: String? = nil,
                        detail: String? = nil,
                        disabled: Bool = false,
                        help: String? = nil,
                        _ entries: [MenuEntry]) -> MenuEntry {
        .item(MenuItem(label: label, icon: icon, detail: detail,
                       isDisabled: disabled, help: help,
                       handler: disabled ? nil : {}, submenu: entries))
    }

    static func searchable(_ items: [MenuItem],
                           prompt: String,
                           noResults: String) -> MenuEntry {
        .searchable(SearchableMenuItems(groups: [MenuItemGroup(title: nil, items: items)],
                                        prompt: prompt, noResults: noResults))
    }

    static func searchable(groups: [MenuItemGroup],
                           prompt: String,
                           noResults: String) -> MenuEntry {
        .searchable(SearchableMenuItems(groups: groups, prompt: prompt,
                                        noResults: noResults))
    }
}

struct SearchableMenuItems {
    let groups: [MenuItemGroup]
    let prompt: String
    let noResults: String

    var items: [MenuItem] { groups.flatMap(\.items) }
}

// A titled run of rows that folds away under its heading, for menus that hold a long
// list of two different kinds of thing. A group with no title is shown as plain rows.
struct MenuItemGroup {
    let title: String?
    let items: [MenuItem]
    var startsExpanded = true
}

struct MenuCardItem {
    let label: String
    let icon: String
    var showsUpdate = false
    let detail: String
    var detailColour: Color?
    var handler: () -> Void = {}
}

struct MenuItem {
    enum Kind { case plain, primary, destructive }
    enum ImageShape { case circle, tile }

    let label: String
    var kind: Kind = .plain
    // The colour of the thing the row belongs to, for menus whose entries are spread
    // across several projects and where the name alone does not say which.
    var projectTint: Theme.ProjectTint?
    // An optional leading symbol for menus whose entries create different kinds of thing.
    // The host reserves the column for every row once one entry uses it.
    var icon: String?
    // The icon's own colour, for a menu whose rows are told apart by colour as much as by
    // name. Left out, the icon takes the accent like every other.
    var iconTint: Color?
    // An effort meter in place of an icon, lit up to this many of its four bars, so each
    // level in an effort menu shows the same mark as the control that opened it.
    var meter: Int?
    // An ambition stroke in place of an icon, at this level from quiet to loud, drawn in
    // the icon tint.
    var stroke: Int?
    var image: NSImage?
    var imageShape: ImageShape = .circle
    // Marks the row that is currently in force, for menus that pick one of a set.
    var checked = false
    var showsUpdate = false
    // A small type chip before the label, for menus that add one of several kinds of
    // thing and want the kind readable before the words.
    var badge: String?
    var badgeTint: Color?
    // A second line under the label saying what picking the row does, so the mechanism
    // is explained at the moment of choosing.
    var subtitle: String?
    // Set when the subtitle is something typed at a shell rather than a sentence, so it
    // is read as the literal text it has to be.
    var monospacedSubtitle = false
    // Trailing state on the row - a count, an environment, a shortcut - so a menu of
    // places can say how each one is doing without being opened.
    var detail: String?
    var detailColour: Color?
    // Kept in the menu but faded and inert, so the rows around it do not move when the
    // action has nothing to act on.
    var isDisabled = false
    var help: String?
    var handler: (() -> Void)? = nil
    // The rows of the menu this row opens beside the first. Only plain rows, notes,
    // headings and separators are drawn there.
    var submenu: [MenuEntry]? = nil

    func matches(_ filter: String) -> Bool {
        let query = filter.trimmed
        guard !query.isEmpty else { return true }
        return label.localizedCaseInsensitiveContains(query)
            || subtitle?.localizedCaseInsensitiveContains(query) == true
    }
}

// Holds whatever menu is open, along with the point it was asked for. It lives at the
// top of the window so the menu can spill past the panel it was opened from.
@MainActor
@Observable
final class MenuPresenter {
    private(set) var entries: [MenuEntry] = []
    private(set) var origin: CGPoint = .zero
    // Set when the menu should take the width of the control that opened it rather
    // than the width of its own rows, so it reads as an extension of that control.
    private(set) var width: CGFloat?
    // Lets a menu wider than its control stay attached to the control's trailing edge.
    // A right-click menu has no control edge and still flips to the left of the click.
    private(set) var trailingAnchor: CGFloat?
    private(set) var verticalAttachment: MenuVerticalAttachment = .point
    // Changes on every open so the host can drop the size it measured for the last menu.
    private(set) var generation = 0
    // A refresh can replace an open menu without opening a new generation. Its own key
    // lets the host animate any size change while keeping the same anchor and focus.
    private(set) var contentRevision = 0
    private weak var previousResponder: NSResponder?
    private weak var owner: NSWindow?
    private(set) var subjectAnchor = FrameAnchor()

    var hasFileSubject: Bool { entries.contains { if case .fileSubject = $0 { true } else { false } } }

    var paired: (() -> PairedMenu)? {
        for entry in entries {
            if case .paired(let menu) = entry { return menu }
        }
        return nil
    }

    var unfolding: UnfoldingMenu? {
        for entry in entries {
            if case .unfolding(let menu) = entry { return menu }
        }
        return nil
    }

    // The row of an unfolding menu that is open. Every menu opens with its rows closed.
    var unfolded: Int?
    // The entry whose submenu is open beside the menu.
    private(set) var submenu: Int?
    // Set when the keyboard opened the submenu, so only then does focus move into it.
    private(set) var submenuTakesFocus = false

    func openSubmenu(_ index: Int?, takingFocus: Bool = false) {
        submenuTakesFocus = index != nil && takingFocus
        submenu = index
    }

    var submenuEntries: [MenuEntry]? {
        guard let submenu, entries.indices.contains(submenu),
              case .item(let item) = entries[submenu] else { return nil }
        return item.submenu
    }

    var isOpen: Bool { !entries.isEmpty }

    @discardableResult
    func show(_ entries: [MenuEntry], at point: CGPoint, width: CGFloat? = nil,
              trailingAnchor: CGFloat? = nil,
              verticalAttachment: MenuVerticalAttachment = .point) -> Int {
        previousResponder = NSApp.keyWindow?.firstResponder
        owner = NSApp.keyWindow
        subjectAnchor = FrameAnchor()
        self.entries = entries
        unfolded = nil
        submenu = nil
        origin = point
        self.width = width.map { max($0, menuMinimumWidth) }
        self.trailingAnchor = trailingAnchor
        self.verticalAttachment = verticalAttachment
        generation += 1
        contentRevision += 1
        return generation
    }

    func replaceEntries(_ entries: [MenuEntry], ifGeneration generation: Int) {
        guard isOpen, self.generation == generation else { return }
        self.entries = entries
        contentRevision += 1
    }

    func dismiss() {
        let restores = hasFileSubject
        entries = []
        submenu = nil
        if restores { restoreFocus() }
    }

    // Escape closes an open submenu or folds an open row first, and closes the menu when
    // there is neither.
    func escape() {
        if submenu != nil { submenu = nil }
        else if unfolded != nil { unfolded = nil }
        else { dismiss() }
    }

    private func restoreFocus() {
        if let previousResponder { owner?.makeFirstResponder(previousResponder) }
        previousResponder = nil
        owner = nil
    }

    // The item runs after the menu is gone, so an action that opens a dialog is not
    // left sitting behind a menu.
    func run(_ item: MenuItem) {
        guard let handler = item.handler else { return }
        let restores = hasFileSubject
        entries = []
        submenu = nil
        if restores { restoreFocus() }
        handler()
    }

    func run(_ item: MenuCardItem) {
        entries = []
        item.handler()
    }
}

extension View {
    // The entries are built when the menu opens, so they can read state that has moved
    // on since the view was laid out.
    func appContextMenu(_ entries: @escaping () -> [MenuEntry]) -> some View {
        modifier(AppContextMenu(entries: entries))
    }

    // Some controls are a menu button rather than a row with a menu behind it, so the
    // same menu opens from a plain click and hangs under the button. A button sitting
    // at the bottom of the window can anchor the menu to its top edge instead, and
    // matching the width makes the menu read as the button unfolding. A refresh keeps
    // slow external state current without delaying the menu opening.
    //
    // Each new value of `opens` opens the menu as a click would, for a key or an event
    // that should bring the same menu up without the pointer.
    //
    // A button that shows only while the pointer is over its row, such as a row's
    // overflow button, passes that hover as `revealedOnHover`. See `AppMenuButton.shown`.
    func appMenu(edge: VerticalEdge = .bottom,
                 matchWidth: Bool = false,
                 showsFocusRing: Bool = false,
                 opens: Int = 0,
                 revealedOnHover hovering: Bool? = nil,
                 refreshOnOpen: (() async -> Void)? = nil,
                 _ entries: @escaping () -> [MenuEntry]) -> some View {
        modifier(AppMenuButton(edge: edge, matchWidth: matchWidth, showsFocusRing: showsFocusRing,
                               opens: opens, hovering: hovering, refreshOnOpen: refreshOnOpen,
                               entries: entries))
    }
}

private struct AppContextMenu: ViewModifier {
    @Environment(MenuPresenter.self) private var presenter
    let entries: () -> [MenuEntry]

    func body(content: Content) -> some View {
        content.overlay(RightClickCatcher { point in
            presenter.show(entries(), at: point)
        })
    }
}

private struct AppMenuButton: ViewModifier {
    @Environment(MenuPresenter.self) private var presenter
    @Environment(DialogPresenter.self) private var dialogs: DialogPresenter?
    let edge: VerticalEdge
    let matchWidth: Bool
    let showsFocusRing: Bool
    let opens: Int
    let hovering: Bool?
    let refreshOnOpen: (() async -> Void)?
    let entries: () -> [MenuEntry]

    @State private var anchor = FrameAnchor()
    // The menu this button opened, so the button can tell its own menu from the one
    // another control has since opened.
    @State private var opened: Int?
    @FocusState private var triggerFocused: Bool
    @State private var heldAfterClose = false
    @State private var pointerWatch: Any?

    private var isOpen: Bool { presenter.isOpen && presenter.generation == opened }

    // A hover-revealed button also stays while its menu is open, and until the pointer
    // next moves once the menu has closed. An open menu covers the window, so the row
    // reads the pointer as gone and only looks again when it moves. Without the hold the
    // menu would hang from an empty spot, and the button would vanish from under a
    // pointer that never left. It also shows while it has keyboard focus.
    private var shown: Bool {
        guard let hovering else { return true }
        return hovering || isOpen || heldAfterClose || triggerFocused
    }

    func body(content: Content) -> some View {
        Button(action: open) {
            content
                .environment(\.menuIsOpen, isOpen)
                .opacity(shown ? 1 : 0)
                .motion(Motion.hover, value: shown)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(shown)
        .onKeyPress(keys: [.upArrow, .downArrow]) { _ in open(); return .handled }
        .background(FrameAnchorView(anchor: anchor))
        .anchorPreference(key: MenuControlAnchorKey.self, value: .bounds) { bounds in
            guard isOpen, let opened else { return [:] }
            return [opened: bounds]
        }
        .focused($triggerFocused)
        .focusEffectDisabled(showsFocusRing)
        .overlay {
            if showsFocusRing {
                FocusRingStroke(focused: triggerFocused)
            }
        }
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        .onChange(of: isOpen) { wasOpen, nowOpen in
            if wasOpen && !nowOpen && !presenter.isOpen && dialogs?.current == nil { triggerFocused = true }
            if wasOpen && !nowOpen && hovering != nil { holdUntilPointerMoves() }
        }
        .onDisappear(perform: releaseHold)
        .onChange(of: opens) { _, _ in
            if isOpen { presenter.dismiss() } else { open() }
        }
    }

    private func holdUntilPointerMoves() {
        releaseHold()
        heldAfterClose = true
        pointerWatch = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { event in
            // Released on the next turn, so the row has read this same move first and
            // the button does not fade out and straight back in.
            DispatchQueue.main.async { releaseHold() }
            return event
        }
    }

    private func releaseHold() {
        if let pointerWatch { NSEvent.removeMonitor(pointerWatch) }
        pointerWatch = nil
        heldAfterClose = false
    }

    // The menu hangs off the requested edge of the button. Both edges are passed on so
    // the host can use the other side when the menu does not fit.
    private func open() {
        guard let frame = anchor.frame() else { return }
        let items = entries()
        let fileMenu = items.contains { if case .fileSubject = $0 { true } else { false } }
        let generation = presenter.show(
            items,
            at: CGPoint(x: frame.minX, y: edge == .bottom ? frame.maxY + 4 : frame.minY - 4),
            width: matchWidth ? frame.width : fileMenu ? FileReferenceMetrics.menuWidth : nil,
            trailingAnchor: frame.maxX,
            verticalAttachment: .control(
                edge: edge, oppositeY: edge == .bottom ? frame.minY - 4 : frame.maxY + 4))
        opened = generation
        guard let refreshOnOpen else { return }
        Task { @MainActor in
            await refreshOnOpen()
            presenter.replaceEntries(entries(), ifGeneration: generation)
        }
    }
}

enum MenuVerticalAttachment {
    case point
    case control(edge: VerticalEdge, oppositeY: CGFloat)

    func y(originY: CGFloat, menuHeight: CGFloat, boundsHeight: CGFloat) -> CGFloat {
        let inset: CGFloat = 8
        let lowerEdge = boundsHeight - inset
        let proposed: CGFloat
        switch self {
        case .point:
            proposed = originY + menuHeight > lowerEdge ? originY - menuHeight : originY
        case .control(edge: .top, let oppositeY):
            let above = originY - menuHeight
            proposed = above >= inset ? above : oppositeY
        case .control(edge: .bottom, let oppositeY):
            proposed = originY + menuHeight <= lowerEdge ? originY : oppositeY - menuHeight
        }
        return max(inset, min(proposed, boundsHeight - menuHeight - inset))
    }
}

extension EnvironmentValues {
    // True on the label of a menu button while the menu it opened is on screen, so a
    // control can show that the open menu is its own.
    @Entry var menuIsOpen = false
    @Entry var menuChevronEdge: VerticalEdge = .bottom
}

// Point towards the menu at rest and turn back while it is open.
struct MenuChevron: View {
    var size: CGFloat = 9
    var tint: Color = .secondary

    @Environment(\.menuIsOpen) private var open
    @Environment(\.menuChevronEdge) private var edge

    var body: some View {
        Image(systemName: edge == .top ? "chevron.up" : "chevron.down")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(tint)
            .rotationEffect(.degrees(open ? 180 : 0))
            .motion(Motion.reveal, value: open)
    }
}

// MARK: - Host

// The menu card's own space. A row is measured in it and placed by the card's offset,
// since an offset never asks for the row to be measured again.
private let menuCardSpace = "menuCard"

// How long a submenu stays while the pointer crosses another row on its way in.
private let submenuGrace: Duration = .milliseconds(220)

// The second menu a row opens beside the first. It holds plain rows only, and a pick
// closes both menus.
private struct SubmenuCard: View {
    let entries: [MenuEntry]
    let row: CGRect
    let bounds: CGSize
    let takesFocus: Bool
    let keepOpen: () -> Void

    @Environment(MenuPresenter.self) private var presenter
    @State private var size: CGSize = .zero
    @FocusState private var focused: Int?

    private var items: [MenuItem] {
        entries.compactMap { if case .item(let item) = $0 { item } else { nil } }
    }

    private var selectable: [Int] {
        entries.indices.filter {
            if case .item(let item) = entries[$0] { return item.handler != nil }
            return false
        }
    }

    var body: some View {
        let hasChecks = items.contains(where: \.checked)
        let hasIcons = items.contains { $0.icon != nil }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                switch entry {
                case .item(let item):
                    MenuItemRow(item: item, checkColumn: hasChecks, iconColumn: hasIcons,
                                tintColumn: false, usesSharedMarkColumn: false,
                                action: item.handler == nil ? nil : { presenter.run(item) })
                        .focused($focused, equals: index)
                        .accessibilityAddTraits(item.checked ? .isSelected : [])
                case .separator:
                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.xs)
                case .heading(let title):
                    Text(title.uppercased())
                        .font(Typography.caps)
                        .kerning(Typography.capsKerning)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.lg)
                        .padding(.top, Space.sm)
                        .padding(.bottom, Space.xs)
                        .accessibilityAddTraits(.isHeader)
                case .note(let text):
                    Text(text)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: menuSubtitleMaximumWidth, alignment: .leading)
                        .padding(.horizontal, Space.lg)
                        .padding(.vertical, Space.xs)
                default:
                    EmptyView()
                }
            }
        }
        .padding(.vertical, Space.sm)
        .frame(minWidth: menuMinimumWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .floatingCard(cornerRadius: Radius.floating)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onPointerHover { if $0 { keepOpen() } }
        .offset(x: x, y: y)
        .onAppear {
            guard takesFocus else { return }
            focused = entries.indices.first {
                if case .item(let item) = entries[$0] { return item.checked && item.handler != nil }
                return false
            } ?? selectable.first
        }
        .onKeyPress(.leftArrow) {
            presenter.openSubmenu(nil)
            return .handled
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !selectable.isEmpty else { return .ignored }
            let current = selectable.firstIndex(of: focused ?? -1)
                ?? (press.key == .downArrow ? selectable.count - 1 : 0)
            let step = press.key == .downArrow ? 1 : selectable.count - 1
            focused = selectable[(current + step) % selectable.count]
            return .handled
        }
    }

    // Beside the row on the right, or on the left when the window has no room there. Its
    // first row lines up with the row it came from.
    private var x: CGFloat {
        let right = row.maxX + Space.xs
        let left = row.minX - size.width - Space.xs
        let x = right + size.width > bounds.width - Space.md ? left : right
        return max(Space.md, x)
    }

    private var y: CGFloat {
        let top = row.minY - Space.sm
        return max(Space.md, min(top, bounds.height - size.height - Space.md))
    }
}

// Resolving the button's bounds in the host keeps an open menu attached when a dialog
// or sheet resizes, without reopening the menu or resetting its focus.
struct MenuControlAnchorKey: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]

    static func reduce(value: inout [Int: Anchor<CGRect>],
                       nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

struct ContextMenuHost: View {
    var controlAnchor: Anchor<CGRect>? = nil

    @Environment(MenuPresenter.self) private var presenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var measurement = OverlayMeasurement()
    @FocusState private var focusedItem: Int?
    @State private var submenuClose: Task<Void, Never>?
    // Where each row that opens a submenu sits in its card, so the submenu can hang
    // beside it.
    @State private var submenuRows: [Int: CGRect] = [:]

    private var size: CGSize { measurement.size }

    var body: some View {
        ZStack {
            if presenter.isOpen {
                content
            }
        }
        .motion(Motion.reveal, value: presenter.isOpen)
        // A menu on its way out stays in the view tree until its fade has finished, and
        // while it is there it still takes the click that lands on it without acting on
        // it. That swallows the next click on the control the menu came from, so a closed
        // menu is made to take no clicks at all rather than relying on it being gone.
        .allowsHitTesting(presenter.isOpen)
    }

    private var content: some View {
        GeometryReader { geometry in
            let controlFrame = controlAnchor.map { geometry[$0] }
            let width = presenter.width.map { max(menuMinimumWidth, presenter.hasFileSubject ? $0 : controlFrame?.width ?? $0) }
            ZStack(alignment: .topLeading) {
                // Swallows the click that dismisses the menu so it does not also
                // land on whatever is underneath.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { presenter.dismiss() }

                card(maxHeight: max(0, geometry.size.height - 16),
                     opensUpward: opensUpward(in: geometry.size, controlFrame: controlFrame))
                    .coordinateSpace(.named(menuCardSpace))
                    // A menu that matches its control follows its width; anything
                    // else takes the width its own rows ask for.
                    .fixedSize(horizontal: width == nil, vertical: false)
                    .frame(width: width)
                    .id(presenter.generation)
                    .smoothlyResizes(when: presenter.contentRevision)
                    .measuredOverlay(generation: presenter.generation, into: $measurement)
                    .offset(x: x(in: geometry.size, controlFrame: controlFrame),
                            y: y(in: geometry.size, controlFrame: controlFrame))
                    .transition(opening)

                // Escape closes the menu, the way a menu is expected to behave when
                // the mouse is not involved.
                Button("", action: presenter.escape)
                    .buttonStyle(.plain)
                    .opacity(0)
                    .keyboardShortcut(.escape, modifiers: [])
            }
            // The submenu hangs beside the row it belongs to, wherever the menu
            // itself ended up.
            ZStack(alignment: .topLeading) {
                if let index = presenter.submenu, let row = submenuRows[index],
                   let entries = presenter.submenuEntries {
                    SubmenuCard(entries: entries,
                                row: row.offsetBy(dx: x(in: geometry.size, controlFrame: controlFrame),
                                                  dy: y(in: geometry.size, controlFrame: controlFrame)),
                                bounds: geometry.size,
                                takesFocus: presenter.submenuTakesFocus,
                                keepOpen: { submenuClose?.cancel() })
                        .id(index)
                        .transition(submenuOpening)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(presenter.submenu != nil)
        }
        .ignoresSafeArea()
    }

    // A submenu slides a few points out of the menu it came from and leaves faster.
    private var submenuOpening: AnyTransition {
        guard !reduceMotion else { return .opacity.animation(Motion.reveal) }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: -6)).animation(Motion.reveal),
                           removal: .opacity.animation(Motion.leave))
    }

    // Pointing at a row with a submenu opens it at once. Pointing at another row closes
    // it only after a short grace, so a pointer crossing a row on its way into the
    // submenu does not shut it.
    private func pointed(at index: Int, item: MenuItem, inside: Bool) {
        guard inside else { return }
        submenuClose?.cancel()
        if item.submenu != nil, item.handler != nil {
            presenter.openSubmenu(index)
            return
        }
        guard presenter.submenu != nil else { return }
        submenuClose = Task { @MainActor in
            try? await Task.sleep(for: submenuGrace)
            if !Task.isCancelled { presenter.openSubmenu(nil) }
        }
    }

    // The menu slides a few points out of the edge it is attached to, so it unfolds from
    // its control rather than landing on top of the window. It is never scaled: the card
    // holds a text field, a scroll view and buttons with tooltips, and AppKit cannot lay
    // those out under a scale. It leaves with a plain fade, since a menu on its way out is
    // already behind whatever the click started.
    private var opening: AnyTransition {
        guard !reduceMotion else { return .opacity.animation(Motion.reveal) }
        let travel: CGFloat = switch presenter.verticalAttachment {
        case .control(edge: .top, oppositeY: _): 6
        default: -6
        }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: travel)).animation(Motion.reveal),
                           removal: .opacity.animation(Motion.leave))
    }

    @ViewBuilder private func card(maxHeight: CGFloat, opensUpward: Bool) -> some View {
        if let paired = presenter.paired {
            PairedMenuView(menu: paired(), maxHeight: maxHeight, dismiss: presenter.dismiss)
                .floatingCard(cornerRadius: Radius.floating)
        } else if let unfolding = presenter.unfolding {
            UnfoldingMenuView(menu: unfolding,
                              open: Binding(get: { presenter.unfolded }, set: { presenter.unfolded = $0 }),
                              growsUp: opensUpward) { handler in
                presenter.dismiss()
                handler()
            }
        } else {
            list(maxHeight: maxHeight)
        }
    }

    private func list(maxHeight: CGFloat) -> some View {
        // Rows only make room for a checkmark when the menu has one, so a plain menu is
        // not indented for a mark that never appears.
        let items = presenter.entries.flatMap { entry -> [MenuItem] in
            switch entry {
            case .item(let item): [item]
            case .searchable(let searchable): searchable.items
            case .icons(let icons): icons
            case .cards, .separator, .fileSubject, .heading, .note, .paired, .unfolding: []
            }
        }
        let hasChecks = items.contains(where: \.checked)
        let hasTints = items.contains { $0.projectTint != nil }
        let hasIcons = items.contains { $0.icon != nil || $0.image != nil || $0.meter != nil || $0.stroke != nil }
        let hasCheckedIcons = items.contains {
            $0.checked && ($0.icon != nil || $0.image != nil || $0.meter != nil || $0.stroke != nil)
        }
        // A check and an icon share one slot unless a row needs to show both.
        let usesSharedMarkColumn = hasChecks && hasIcons && !hasCheckedIcons

        return MenuContentScrollView(maxHeight: maxHeight) {
            menuContent(hasChecks: hasChecks,
                        hasIcons: hasIcons,
                        hasTints: hasTints,
                        usesSharedMarkColumn: usesSharedMarkColumn)
        }
        .frame(minWidth: menuMinimumWidth, alignment: .leading)
        .floatingCard(cornerRadius: Radius.floating)
    }

    private func menuContent(hasChecks: Bool,
                             hasIcons: Bool,
                             hasTints: Bool,
                             usesSharedMarkColumn: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(presenter.entries.enumerated()), id: \.offset) { index, entry in
                switch entry {
                case .item(let item):
                    MenuItemRow(item: item,
                                checkColumn: hasChecks,
                                iconColumn: hasIcons,
                                tintColumn: hasTints,
                                usesSharedMarkColumn: usesSharedMarkColumn,
                                action: item.handler == nil ? nil
                                    : item.submenu == nil ? { presenter.run(item) }
                                    : { presenter.openSubmenu(presenter.submenu == index ? nil : index) },
                                compact: presenter.hasFileSubject,
                                open: presenter.submenu == index,
                                onHover: { pointed(at: index, item: item, inside: $0) })
                        .focused($focusedItem, equals: index)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(menuCardSpace)) } action: { frame in
                            if item.submenu != nil { submenuRows[index] = frame }
                        }
                        .overlay {
                            if presenter.hasFileSubject {
                                FocusRingStroke(focused: focusedItem == index)
                                    .padding(.horizontal, Space.xs)
                            }
                        }
                        .accessibilityAddTraits(item.checked ? .isSelected : [])
                        .transition(.fadeIn)
                case .searchable(let searchable):
                    SearchableMenuItemsView(searchable: searchable,
                                            checkColumn: hasChecks,
                                            iconColumn: hasIcons,
                                            tintColumn: hasTints,
                                            usesSharedMarkColumn: usesSharedMarkColumn)
                        .transition(.fadeIn)
                case .cards(let items):
                    MenuCardGrid(items: items) { presenter.run($0) }
                        .transition(.fadeIn)
                case .icons(let items):
                    MenuIconGrid(items: items) { presenter.run($0) }
                case .fileSubject(let path):
                    HStack(spacing: Space.md) {
                        FileReferenceMark()
                            .background(FrameAnchorView(anchor: presenter.subjectAnchor))
                        FileReferenceSubject(path: path)
                    }
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                    Divider().overlay(Theme.hairline).padding(.horizontal, Space.md)
                        .padding(.bottom, Space.xs)
                case .separator:
                    Divider()
                        .overlay(Theme.hairline)
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.xs)
                        .transition(.fadeIn)
                case .heading(let title):
                    Text(title.uppercased())
                        .font(Typography.caps)
                        .kerning(Typography.capsKerning)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.lg)
                        .padding(.top, Space.sm)
                        .padding(.bottom, Space.xs)
                        .accessibilityAddTraits(.isHeader)
                        .transition(.fadeIn)
                case .note(let text):
                    Text(text)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: menuSubtitleMaximumWidth, alignment: .leading)
                        .padding(.horizontal, Space.lg)
                        .padding(.vertical, Space.xs)
                        .transition(.fadeIn)
                case .paired, .unfolding:
                    // Drawn as the whole card, never as one row of a list.
                    EmptyView()
                }
            }
        }
        .padding(.vertical, Space.sm)
        .onAppear {
            guard presenter.entries.allSatisfy({
                switch $0 {
                case .item, .separator, .fileSubject, .heading, .note: true
                default: false
                }
            }) else { return }
            focusedItem = presenter.entries.firstIndex {
                if case .item(let item) = $0 { return item.checked && item.handler != nil }
                return false
            } ?? presenter.entries.firstIndex {
                if case .item(let item) = $0 { return item.handler != nil }
                return false
            }
        }
        .onKeyPress(.tab) {
            guard presenter.hasFileSubject else { return .ignored }
            presenter.dismiss()
            return .ignored
        }
        .onKeyPress(.return) {
            guard presenter.hasFileSubject, let index = focusedItem,
                  case .item(let item) = presenter.entries[index] else { return .ignored }
            presenter.run(item)
            return .handled
        }
        .onKeyPress(characters: .alphanumerics) { press in
            guard presenter.entries.allSatisfy({
                if case .searchable = $0 { return false }
                return true
            }) else { return .ignored }
            let indices = presenter.entries.indices.filter {
                if case .item(let item) = presenter.entries[$0] {
                    return item.handler != nil && item.label.localizedLowercase.hasPrefix(press.characters.localizedLowercase)
                }
                return false
            }
            guard !indices.isEmpty else { return .ignored }
            focusedItem = indices.first { $0 > (focusedItem ?? -1) } ?? indices.first
            return .handled
        }
        .onKeyPress(.rightArrow) {
            guard let index = focusedItem, presenter.entries.indices.contains(index),
                  case .item(let item) = presenter.entries[index],
                  item.submenu != nil, item.handler != nil else { return .ignored }
            presenter.openSubmenu(index, takingFocus: true)
            return .handled
        }
        .onChange(of: presenter.submenu) { old, new in
            // Leaving a submenu by the keyboard hands focus back to the row it hung from.
            if new == nil, let old, presenter.isOpen { focusedItem = old }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
            let indices = presenter.entries.indices.filter {
                if case .item(let item) = presenter.entries[$0] { return item.handler != nil }
                return false
            }
            guard !indices.isEmpty else { return .ignored }
            let current = indices.firstIndex(of: focusedItem ?? -1) ?? 0
            if press.key == .home { focusedItem = indices.first }
            else if press.key == .end { focusedItem = indices.last }
            else { focusedItem = indices[(current + (press.key == .downArrow ? 1 : indices.count - 1)) % indices.count] }
            return .handled
        }
    }

    // A menu near an edge stays attached to its control when it has one. A right-click
    // menu instead flips over the click, which is what the system menu does too.
    private func x(in bounds: CGSize, controlFrame: CGRect?) -> CGFloat {
        let leading = controlFrame?.minX ?? presenter.origin.x
        let trailing = controlFrame?.maxX ?? presenter.trailingAnchor ?? presenter.origin.x
        let flipped = leading + size.width > bounds.width - 8
            ? trailing - size.width : leading
        return max(8, min(flipped, bounds.width - size.width - 8))
    }

    // Whether the menu ended up above the control it hangs on, and not on the other side
    // for want of room.
    private func opensUpward(in bounds: CGSize, controlFrame: CGRect?) -> Bool {
        guard case .control(edge: .top, oppositeY: _) = presenter.verticalAttachment else { return false }
        return y(in: bounds, controlFrame: controlFrame) < (controlFrame?.minY ?? presenter.origin.y)
    }

    private func y(in bounds: CGSize, controlFrame: CGRect?) -> CGFloat {
        if let controlFrame, case .control(let edge, _) = presenter.verticalAttachment {
            let above = controlFrame.minY - 4
            let below = controlFrame.maxY + 4
            return MenuVerticalAttachment.control(edge: edge, oppositeY: edge == .top ? below : above)
                .y(originY: edge == .top ? above : below,
                   menuHeight: size.height, boundsHeight: bounds.height)
        }
        return presenter.verticalAttachment.y(originY: presenter.origin.y,
                                              menuHeight: size.height,
                                              boundsHeight: bounds.height)
    }
}

private struct MenuIconGrid: View {
    let items: [MenuItem]
    let action: (MenuItem) -> Void
    @FocusState private var focused: Int?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: Space.xs), count: 6), spacing: Space.xs) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Button { action(item) } label: {
                    Image(systemName: item.icon ?? "slash.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(item.checked ? .white : Theme.accent)
                        .frame(width: 36, height: 36)
                        .surface(item.checked ? Theme.accentFill : Theme.field, cornerRadius: Radius.control,
                                 border: focused == index ? Theme.accent : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: index)
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(item.checked ? .isSelected : [])
                .appTooltip(item.label)
            }
        }
        .padding(Space.md)
        .onAppear { focused = items.firstIndex(where: \.checked) ?? 0 }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard !items.isEmpty else { return .ignored }
            let step = press.key == .upArrow ? -6 : press.key == .downArrow ? 6
                : press.key == .leftArrow ? -1 : 1
            focused = ((focused ?? 0) + step + items.count) % items.count
            return .handled
        }
    }
}

// A single content tree keeps the search field and its rows alive while the filter
// changes. Measuring the document rather than fixing the scroll view at its ideal size
// lets a short menu hug its rows while a long one stays clipped inside its viewport.
struct MenuContentScrollView<Content: View>: View {
    let maxHeight: CGFloat
    // The surface behind the list. Given, the bottom edge fades into it while more of the
    // list sits below, so a cut-off row reads as more to scroll rather than the end.
    let fade: Color?
    let content: Content

    @State private var contentHeight: CGFloat?
    @State private var moreBelow = false

    init(maxHeight: CGFloat, fade: Color? = nil, @ViewBuilder content: () -> Content) {
        self.maxHeight = maxHeight
        self.fade = fade
        self.content = content()
    }

    var body: some View {
        ScrollView {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: MenuContentHeightKey.self,
                                           value: geometry.size.height)
                })
        }
        .scrollIndicators(.visible)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.height - geometry.contentOffset.y - geometry.containerSize.height > Space.xs
        } action: { _, more in
            moreBelow = more
        }
        .frame(height: min(contentHeight ?? maxHeight, maxHeight))
        .overlay(alignment: .bottom) {
            if let fade {
                LinearGradient(colors: [fade.opacity(0), fade], startPoint: .top, endPoint: .bottom)
                    .frame(height: ControlHeight.md)
                    .opacity(moreBelow ? 1 : 0)
                    .motion(Motion.reveal, value: moreBelow)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipped()
        .onPreferenceChange(MenuContentHeightKey.self) { contentHeight = $0 }
        // One of these can sit inside another, such as a list that scrolls on its own
        // inside a card. Its document is not the outer one's, so it stops here.
        .transformPreference(MenuContentHeightKey.self) { $0 = MenuContentHeightKey.defaultValue }
    }
}

private struct MenuContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct SearchableMenuItemsView: View {
    private struct VisibleGroup {
        let index: Int
        let group: MenuItemGroup
        let items: [IndexedItem]
        let open: Bool
    }

    private struct IndexedItem {
        let id: String
        let item: MenuItem
    }

    let searchable: SearchableMenuItems
    let checkColumn: Bool
    let iconColumn: Bool
    let tintColumn: Bool
    let usesSharedMarkColumn: Bool

    @Environment(MenuPresenter.self) private var presenter
    @State private var filter = ""
    @State private var expanded: Set<Int>
    // The groups the reader had open before typing, put back when the filter is cleared.
    @State private var expandedBeforeFilter: Set<Int>?
    @FocusState private var filterFocused: Bool

    init(searchable: SearchableMenuItems, checkColumn: Bool, iconColumn: Bool,
         tintColumn: Bool, usesSharedMarkColumn: Bool) {
        self.searchable = searchable
        self.checkColumn = checkColumn
        self.iconColumn = iconColumn
        self.tintColumn = tintColumn
        self.usesSharedMarkColumn = usesSharedMarkColumn
        _expanded = State(initialValue: Set(searchable.groups.indices.filter {
            searchable.groups[$0].startsExpanded
        }))
    }

    // While filtering, a group with no match is hidden so the heading does not promise
    // rows that are not there.
    private var groups: [VisibleGroup] {
        searchable.groups.enumerated().compactMap { groupIndex, group in
            let items = group.items.enumerated().compactMap { index, item in
                item.matches(filter) ? IndexedItem(id: "\(groupIndex)-\(index)", item: item) : nil
            }
            if items.isEmpty && !filter.trimmed.isEmpty { return nil }
            return VisibleGroup(index: groupIndex, group: group, items: items,
                                open: group.title == nil || expanded.contains(groupIndex))
        }
    }

    var body: some View {
        let groups = groups
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.sm) {
                Image(systemName: "magnifyingglass")
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                TextField(searchable.prompt, text: $filter)
                    .textFieldStyle(.plain)
                    .font(Typography.body)
                    .focused($filterFocused)
                if !filter.isEmpty {
                    Button { filter = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(Typography.caption)
                            .foregroundStyle(.tertiary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverLift(amount: Motion.smallLift)
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .fieldSurface()
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.xs)

            if groups.allSatisfy({ $0.items.isEmpty }) {
                Text(searchable.noResults)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
                    .transition(.fadeIn)
            } else {
                ForEach(groups, id: \.index) { visible in
                    if let title = visible.group.title {
                        groupHeading(title, count: visible.items.count,
                                     index: visible.index, open: visible.open)
                    }
                    if visible.open {
                        ForEach(visible.items, id: \.id) { indexed in
                            MenuItemRow(item: indexed.item,
                                        checkColumn: checkColumn,
                                        iconColumn: iconColumn,
                                        tintColumn: tintColumn,
                                        usesSharedMarkColumn: usesSharedMarkColumn,
                                        action: indexed.item.handler == nil
                                            ? nil : { presenter.run(indexed.item) })
                                .padding(.leading, visible.group.title == nil ? 0 : 14)
                                .transition(.fadeIn)
                        }
                    }
                }
            }
        }
        .smoothlyResizes(when: groups.flatMap { $0.open ? $0.items.map(\.id) : ["\($0.index)"] })
        // Typing opens every group so a match is never hidden inside a folded one.
        .onChange(of: filter.trimmed.isEmpty) { _, cleared in
            if cleared {
                expanded = expandedBeforeFilter ?? expanded
                expandedBeforeFilter = nil
            } else {
                expandedBeforeFilter = expanded
                expanded = Set(searchable.groups.indices)
            }
        }
        .task {
            await Task.yield()
            filterFocused = true
        }
    }

    private func groupHeading(_ title: String, count: Int, index: Int, open: Bool) -> some View {
        Button {
            if open { expanded.remove(index) } else { expanded.insert(index) }
        } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 10)
                Text(title)
                    .font(Typography.body.weight(.semibold))
                Text("\(count)")
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.sm)
            .contentShape(Rectangle())
            .motion(Motion.control, value: open)
        }
        .buttonStyle(.plain)
    }
}

private struct MenuCardGrid: View {
    let items: [MenuCardItem]
    let action: (MenuCardItem) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: Space.md),
        GridItem(.flexible(), spacing: Space.md)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: Space.md) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                MenuCardItemView(item: item) { action(item) }
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xxs)
        // The flexible columns need the same room as the two tiles in Add, even
        // when there is no update row to give the menu its width.
        .frame(minWidth: UnfoldingMenuMetrics.width)
    }
}

private struct MenuCardItemView: View {
    let item: MenuCardItem
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: item.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 26, height: 26)
                        .background(RoundedRectangle(cornerRadius: Radius.control)
                            .fill(Theme.accent.opacity(0.10)))
                    Spacer(minLength: 4)
                    if item.showsUpdate {
                        UpdateIndicator()
                            .padding(.top, Space.xxs)
                    }
                }

                Spacer(minLength: 8)

                Text(item.label)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)

                Text(item.detail)
                    .font(Font.mono(Typography.Size.micro))
                    .foregroundStyle(item.detailColour.map(AnyShapeStyle.init)
                                     ?? AnyShapeStyle(.tertiary))
                    .lineLimit(1)
                    .padding(.top, Space.xxs)
            }
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
            .padding(Space.md)
            .surface(hovering ? Color.primary.opacity(0.055) : Theme.field, cornerRadius: Radius.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
    }
}

private struct MenuItemRow: View {
    let item: MenuItem
    let checkColumn: Bool
    let iconColumn: Bool
    let tintColumn: Bool
    let usesSharedMarkColumn: Bool
    let action: (() -> Void)?
    var compact = false
    // Set while the submenu this row opens is on screen, so the row stays lit beside it.
    var open = false
    var onHover: ((Bool) -> Void)? = nil

    @State private var hovering = false

    var body: some View {
        Group {
            if let action {
                Button(action: action) { row }
                    .buttonStyle(.plain)
            } else if item.isDisabled {
                Button(action: {}) { row }
                    .buttonStyle(.plain)
                    .disabled(true)
            } else {
                row
            }
        }
        .onPointerHover {
            hovering = $0
            onHover?($0)
        }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.hover, value: open)
        .appTooltip(item.help)
        .accessibilityHint(item.help ?? "")
        .accessibilityValue(item.submenu == nil ? "" : open ? "Expanded" : "Collapsed")
        .accessibilityRespondsToUserInteraction(!item.isDisabled)
    }

    private var row: some View {
        HStack(spacing: Space.sm) {
            // The column is kept for every row once one entry uses it, so a row with
            // nothing to say about where it belongs still lines up with the ones that do.
            if tintColumn {
                ProjectDot(tint: item.projectTint ?? .blank, size: 6)
            }
            if checkColumn && !usesSharedMarkColumn {
                Image(systemName: "checkmark")
                    .font(Typography.micro)
                    .frame(width: 12)
                    .opacity(item.checked ? 1 : 0)
            }
            if iconColumn {
                if usesSharedMarkColumn && item.checked {
                    Image(systemName: "checkmark")
                        .font(Typography.micro)
                        .frame(width: 22, height: 22)
                } else if let image = item.image {
                    menuImage(image)
                } else if let meter = item.meter {
                    EffortMeter(lit: meter, height: 12)
                        .frame(width: 22, height: 22)
                } else if let stroke = item.stroke {
                    AmbitionStroke(level: stroke)
                        .foregroundStyle(item.iconTint ?? Theme.accent)
                        .frame(width: 22, height: 22)
                } else {
                    Image(systemName: item.icon ?? "square")
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(item.iconTint ?? Theme.accent)
                        .frame(width: 22, height: 22)
                        .opacity(item.icon == nil ? 0 : 1)
                }
            }
            if let badge = item.badge {
                let tint = item.badgeTint ?? Color.secondary
                Text(badge)
                    .font(Typography.caps)
                    .kerning(0.5)
                    .foregroundStyle(tint)
                    .padding(.vertical, Space.xxs)
                    // One width for every chip, so the labels line up in a column.
                    .frame(width: 48)
                    .background(RoundedRectangle(cornerRadius: Radius.inset).fill(tint.opacity(0.12)))
                    .padding(.trailing, Space.xxs)
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    Text(item.label)
                        .font(Typography.body.weight(item.subtitle == nil ? .regular : .semibold))
                    if item.showsUpdate {
                        UpdateIndicator()
                    }
                }
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(item.monospacedSubtitle ? Typography.data : Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: menuSubtitleMaximumWidth, alignment: .leading)
                }
            }
            if let detail = item.detail {
                Spacer(minLength: 24)
                Text(detail)
                    .font(Typography.data)
                    .foregroundStyle(item.detailColour.map(AnyShapeStyle.init)
                                     ?? AnyShapeStyle(.tertiary))
            }
            if item.submenu != nil {
                if item.detail == nil { Spacer(minLength: Space.xxl) }
                Image(systemName: "chevron.right")
                    .font(Typography.micro)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(item.kind == .destructive ? Theme.deletion : item.kind == .primary ? Theme.accent : Color.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, compact ? 0 : item.subtitle == nil ? Space.sm : Space.md)
        .frame(minHeight: compact ? ControlHeight.lg : nil)
        .background(RoundedRectangle(cornerRadius: Radius.inset)
            .fill(action != nil && (hovering || open) ? (compact ? Theme.field : Color.primary.opacity(0.05))
                  : item.kind == .primary ? Theme.wash(Theme.accentNSColor, light: 0.10, dark: 0.16) : .clear)
            .padding(.horizontal, Space.xs))
        .opacity(item.isDisabled ? 0.38 : 1)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func menuImage(_ image: NSImage) -> some View {
        let content = Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: 22, height: 22)

        switch item.imageShape {
        case .circle:
            content.clipShape(Circle())
        case .tile:
            content.clipShape(RoundedRectangle(cornerRadius: Radius.inset))
        }
    }
}

// MARK: - Catching the click

// SwiftUI has no right-click gesture, so an invisible AppKit view sits over the row and
// reports where the click landed.
private struct RightClickCatcher: NSViewRepresentable {
    let onClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onClick = onClick
    }
}

private final class CatcherView: NSView {
    var onClick: ((CGPoint) -> Void)?

    // Only the right button belongs to this view. Everything else has to fall straight
    // through to the row underneath, which still owns selection, hover and dragging.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, isMenuClick(event) else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) { report(event) }

    override func mouseDown(with event: NSEvent) {
        guard isMenuClick(event) else { return super.mouseDown(with: event) }
        report(event)
    }

    // AppKit asks for a menu on right-click and would put up its own if given one.
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    private func isMenuClick(_ event: NSEvent) -> Bool {
        switch event.type {
        case .rightMouseDown, .rightMouseUp: true
        case .leftMouseDown, .leftMouseUp: event.modifierFlags.contains(.control)
        default: false
        }
    }

    private func report(_ event: NSEvent) {
        guard let content = window?.contentView else { return }
        let point = content.convert(event.locationInWindow, from: nil)
        onClick?(FrameAnchor.fromTop(point, in: content))
    }
}
