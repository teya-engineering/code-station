import AppKit
import SwiftUI
import StationCore

// The hint that appears when the pointer rests on something, drawn by the app rather
// than by AppKit. The system tooltip is a yellow slab in the system's own font that
// cannot be styled, so it reads as a piece of another program sitting on top of this
// one; this one uses the same palette, type and card as the in-app dialog and menu.
//
// It also holds more than a line of text: a sidebar row is truncated to fit a narrow
// rail, so the hint is where the whole title, the path and the numbers behind the row
// can be read without opening it.
struct Tooltip {
    struct Row: Identifiable {
        let id = UUID()
        let label: String
        let value: String
    }

    // A hint with a layout of its own, hung below, above or beside its source with a
    // caret pointing at it. It is held between the horizontal edges given, so a card
    // asked for by a chart stays over the chart rather than drifting past it. One hung
    // beside its source goes to the other side when there is no room.
    struct Hanging {
        enum Side { case below, above, beside }

        let width: CGFloat
        let edges: ClosedRange<CGFloat>
        let content: AnyView
        var side: Side = .below
        var arrival: Animation = Motion.reveal
        // Holds buttons of its own, so the pointer can move into it, a click inside it
        // does not take it down, and it is read out like any other part of the window.
        var interactive = false
    }

    // One more sentence under the rows, led by a glyph, for something about the thing's
    // state that the rows cannot say as a number.
    struct Footnote {
        let icon: String
        let text: String
        var colour: Color?
    }

    let title: String
    var subtitle: String?
    var note: String?
    var footnote: Footnote?
    // The keys that do the same thing, each drawn as a keycap beside the title.
    var keys: [String] = []
    var rows: [Row] = []
    var action: (() -> Void)?
    var persistsOnHover = false
    var hanging: Hanging?
    // The colour of the thing the hint is about, as a square dot before the title: a
    // rail shortcut's tool colour follows it into its hint.
    var tint: Color?
    // Slides from one source to the next rather than fading out and in again, for a row
    // of sources read one after another, such as the shortcuts on the header rail.
    var glides = false

    var acceptsHover: Bool { action != nil || persistsOnHover || hanging?.interactive == true }

    // A hint that is only words needs no panel around it, so it is drawn as a plain line
    // instead.
    var isPlain: Bool {
        subtitle == nil && note == nil && keys.isEmpty && rows.isEmpty && footnote == nil
            && hanging == nil
    }

    // A whole sentence on one line would run off the side of the window, so past a few
    // words it wraps inside a fixed width rather than hugging its text.
    var wraps: Bool { title.count > 44 }

    // Some hints only have something to say part of the time. Asking for an empty one
    // shows nothing rather than a blank card.
    var isEmpty: Bool {
        title.isEmpty && subtitle == nil && note == nil && rows.isEmpty && footnote == nil
            && hanging == nil
    }
}

// Holds whatever hint is up, along with the row it belongs to. It lives at the top of
// the window so a hint asked for by a sidebar row can hang beside the row rather than
// being clipped by the rail it is in.
@MainActor
@Observable
final class TooltipPresenter {
    // Long enough that passing over a source shows nothing, but short enough that
    // resting on it feels answered.
    static let hoverDelay = Duration.milliseconds(450)
    private static let interactiveDismissalDelay = Duration.milliseconds(250)

    private(set) var current: Tooltip?
    private(set) var anchor: CGRect = .zero
    // Where the hint before this one was, so a gliding hint can set off from there.
    private(set) var previousAnchor: CGRect = .zero
    // Changes on every hint so the host can drop the size it measured for the last one.
    private(set) var generation = 0

    private var owner: UUID?
    // While something is being dragged no hint comes up.
    @ObservationIgnored private var held = false
    @ObservationIgnored private var dismissal: Any?
    @ObservationIgnored private var pendingHide: Task<Void, Never>?
    // Whether the pointer is on a hint that takes clicks, so a click there is the hint's.
    @ObservationIgnored private var pointerOverHint = false
    // Counts the times a window lost focus. A source waiting out its delay notes the
    // count when the wait began and gives up if it has moved, so a hint never comes up
    // after the person has gone to another window. One watcher here does that for every
    // source, which matters in a transcript where each row carries a hint.
    @ObservationIgnored private(set) var focusLosses = 0
    @ObservationIgnored private var resignObserver: NSObjectProtocol?

    init() {
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.focusLosses += 1
                self.hideAll()
            }
        }
    }

    isolated deinit {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
    }

    func show(_ tooltip: Tooltip, from rect: CGRect, owner: UUID) {
        guard !held else { return }
        pendingHide?.cancel()
        self.owner = owner
        current = tooltip
        previousAnchor = anchor
        anchor = rect
        generation += 1
        watchForDismissal()
    }

    // Only the row that put a hint up can take it down. Moving the pointer from one row
    // to the next ends the old row's hover after the new one has begun, so a hide that
    // did not check would clear the hint that has just arrived.
    func hide(owner: UUID, immediately: Bool = false) {
        guard self.owner == owner else { return }
        // A gliding hint waits a moment for the pointer to land on the next source, so
        // it can slide there instead of going out and coming back.
        if !immediately, current?.glides == true {
            pendingHide?.cancel()
            pendingHide = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Motion.railHandoff))
                guard !Task.isCancelled else { return }
                self?.hideAll()
            }
            return
        }
        guard !immediately, current?.acceptsHover == true else {
            hideAll()
            return
        }
        pendingHide?.cancel()
        pendingHide = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: Self.interactiveDismissalDelay)
            guard !Task.isCancelled else { return }
            hideAll()
        }
    }

    func hold(_ held: Bool) {
        self.held = held
        if held { hideAll() }
    }

    func isShowing(owner: UUID) -> Bool {
        self.owner == owner && current != nil
    }

    func sourceEntered(owner: UUID) -> Bool {
        guard self.owner == owner, current != nil else { return false }
        pendingHide?.cancel()
        pendingHide = nil
        return true
    }

    func keepInteractiveTooltipVisible() {
        guard current?.acceptsHover == true else { return }
        pointerOverHint = true
        pendingHide?.cancel()
        pendingHide = nil
    }

    func hideInteractiveTooltip() {
        pointerOverHint = false
        guard current?.acceptsHover == true else { return }
        // A card with buttons waits a moment, so the pointer can go back to its source.
        guard current?.hanging?.interactive == true else {
            hideAll()
            return
        }
        pendingHide?.cancel()
        pendingHide = Task { [weak self] in
            try? await Task.sleep(for: Self.interactiveDismissalDelay)
            guard !Task.isCancelled else { return }
            self?.hideAll()
        }
    }

    func hideAll() {
        pendingHide?.cancel()
        pendingHide = nil
        pointerOverHint = false
        owner = nil
        current = nil
        if let dismissal {
            NSEvent.removeMonitor(dismissal)
            self.dismissal = nil
        }
    }

    // A hint is placed where its row was when the pointer stopped. A click or a scroll
    // moves that row out from under it, so both take the hint away. An interactive hint
    // remains through mouse-down because its button performs the action on mouse-up.
    private func watchForDismissal() {
        guard dismissal == nil else { return }
        dismissal = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]
        ) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                if event.type == .keyDown {
                    if event.keyCode == 53, self?.current != nil {
                        self?.hideAll()
                        return true
                    }
                    return false
                }
                // Removing an interactive hint on mouse-down also removes its button
                // before mouse-up can perform the action.
                let ownClick = event.type == .leftMouseDown
                    && (self?.current?.action != nil || self?.pointerOverHint == true)
                if !ownClick { self?.hideAll() }
                return false
            }
            return consumed ? nil : event
        }
    }
}

extension View {
    // The hint is built when it is about to be shown, so it can read state that has
    // moved on since the view was laid out.
    func appTooltip(delay: Duration = TooltipPresenter.hoverDelay,
                    isFocused: Bool = false,
                    _ tooltip: @escaping () -> Tooltip) -> some View {
        modifier(AppTooltip(delay: delay, isFocused: isFocused, tooltip: tooltip))
    }

    // The one-line form, for a control whose icon does not say what it does.
    func appTooltip(_ text: String,
                    isFocused: Bool = false,
                    delay: Duration = TooltipPresenter.hoverDelay,
                    persistsOnHover: Bool = false,
                    activation: Int = 0) -> some View {
        modifier(AppTooltip(delay: delay, isFocused: isFocused, text: text,
                            activation: activation,
                            tooltip: { Tooltip(title: text, persistsOnHover: persistsOnHover) }))
    }

    // For a control that only needs a hint in some states, such as one that is locked.
    // The control is the same view with or without its hint, so it keeps its hover and
    // any motion under way when the hint comes or goes. An empty hint shows nothing.
    func appTooltip(_ text: String?) -> some View {
        appTooltip(text ?? "")
    }
}

private struct AppTooltip: ViewModifier {
    @Environment(TooltipPresenter.self) private var presenter
    let delay: Duration
    var isFocused = false
    var text: String?
    var activation = 0
    let tooltip: () -> Tooltip

    @State private var id = UUID()
    @State private var anchor = FrameAnchor()
    @State private var pending: Task<Void, Never>?
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            // UI tests use this name to find the control after the layout changes.
            .background(FrameAnchorView(anchor: anchor, identifier: text))
            .onChange(of: activation) { _, _ in showTooltip() }
            // A hint belongs to the pointer resting on something. Rows sliding past
            // under a scroll are not that, and a hint is taken down by a scroll anyway.
            .onPointerHover { inside in
                hovering = inside
                pending?.cancel()
                guard inside else {
                    if isFocused { return }
                    presenter.hide(owner: id)
                    return
                }
                guard !presenter.sourceEntered(owner: id) else { return }
                if delay == .zero {
                    showTooltip()
                    return
                }
                let focusLosses = presenter.focusLosses
                pending = Task {
                    try? await Task.sleep(for: delay)
                    guard !Task.isCancelled, presenter.focusLosses == focusLosses else { return }
                    showTooltip()
                }
            }
            .onChange(of: isFocused) { _, focused in
                pending?.cancel()
                if focused {
                    showTooltip()
                } else if !hovering {
                    presenter.hide(owner: id, immediately: true)
                }
            }
            .onChange(of: text) { _, _ in
                if isFocused || hovering { showTooltip() }
            }
            .onDisappear {
                pending?.cancel()
                presenter.hide(owner: id, immediately: true)
            }
    }

    private func showTooltip() {
        guard let frame = anchor.frame() else { return }
        let tooltip = tooltip()
        guard !tooltip.isEmpty else { return }
        presenter.show(tooltip, from: frame, owner: id)
    }
}

// MARK: - Host

struct TooltipHost: View {
    @Environment(TooltipPresenter.self) private var presenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Wide enough for a path or a full session title on two lines, narrow enough that
    // it still reads as a hint rather than a panel.
    private static let width: CGFloat = 260
    private static let gap: CGFloat = 10
    private static let margin: CGFloat = 8

    @State private var measurement = OverlayMeasurement()
    // The hint that has been placed and faded in. It fades only once it has been
    // measured and moved to its spot, so it never slides there from a corner.
    @State private var revealed = -1
    // The card that was last revealed: whether it glides, and its size. A gliding card
    // that replaces it is held where it was until it has been measured.
    @State private var shownGlides = false
    @State private var shownSize: CGSize = .zero

    private var size: CGSize { measurement.size }

    // The hint on screen glides and so does the one replacing it, so the card stays up
    // and slides to the new source instead of fading out and in. Until the new card has
    // been measured it waits where the last one was; revealing it moves it.
    private var glidingIn: Bool {
        !reduceMotion && shownGlides && presenter.current?.glides == true
            && revealed == presenter.generation - 1
    }

    var body: some View {
        ZStack {
            if let tooltip = presenter.current, let hanging = tooltip.hanging {
                GeometryReader { geometry in
                    HangingCard(hanging: hanging, anchor: presenter.anchor, bounds: geometry.size)
                        .onHover { inside in
                            guard hanging.interactive else { return }
                            if inside {
                                presenter.keepInteractiveTooltipVisible()
                            } else {
                                presenter.hideInteractiveTooltip()
                            }
                        }
                }
                .allowsHitTesting(hanging.interactive)
                .ignoresSafeArea()
            } else if let tooltip = presenter.current {
                GeometryReader { geometry in
                    card(tooltip)
                        .measuredOverlay(generation: presenter.generation, into: $measurement,
                                         hidesUntilMeasured: !glidingIn)
                        .opacity(revealed == presenter.generation || glidingIn ? 1 : 0)
                        .offset(x: glidingIn
                                    ? x(in: geometry.size, size: shownSize, anchor: presenter.previousAnchor)
                                    : x(in: geometry.size, size: size, anchor: presenter.anchor),
                                y: glidingIn
                                    ? y(in: geometry.size, size: shownSize, anchor: presenter.previousAnchor)
                                    : y(in: geometry.size, size: size, anchor: presenter.anchor))
                        .onHover { inside in
                            if inside {
                                presenter.keepInteractiveTooltipVisible()
                            } else {
                                presenter.hideInteractiveTooltip()
                            }
                        }
                        .allowsHitTesting(tooltip.acceptsHover)
                }
                .ignoresSafeArea()
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(Motion.leave)))
            }
        }
        .onChange(of: presenter.current == nil) { _, gone in
            if gone { shownGlides = false }
        }
        .onChange(of: measurement.generation) { _, measured in
            guard measured == presenter.generation else { return }
            // Sliding from the last source to this one, as the rail's wash does under it.
            // Otherwise a plain fade, which is what Reduce Motion falls back to anyway.
            withAnimation(glidingIn ? Motion.control : Motion.reveal) {
                revealed = measured
                shownSize = measurement.size
                shownGlides = presenter.current?.glides == true
            }
        }
        // A hint on its way out takes no clicks, so an interactive one cannot act twice.
        .allowsHitTesting(presenter.current != nil)
    }

    @ViewBuilder private func card(_ tooltip: Tooltip) -> some View {
        if let action = tooltip.action {
            Button {
                action()
                presenter.hideAll()
            } label: {
                plainCard(tooltip)
                    .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            }
            .buttonStyle(.plain)
        } else if tooltip.isPlain {
            plainCard(tooltip)
        } else {
            detailedCard(tooltip)
        }
    }

    @ViewBuilder private func tintDot(_ tooltip: Tooltip) -> some View {
        if let tint = tooltip.tint {
            ProjectDot(tint: Theme.ProjectTint(colour: tint, ink: tint), size: 7)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 0.5 }
                .accessibilityHidden(true)
        }
    }

    private func plainCard(_ tooltip: Tooltip) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            tintDot(tooltip)
            Text(tooltip.title)
                .font(Typography.detail)
                .fixedSize(horizontal: !tooltip.wraps, vertical: true)
        }
        .frame(maxWidth: tooltip.wraps ? Self.width : nil, alignment: .leading)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .floatingCard(cornerRadius: Radius.control)
    }

    private func detailedCard(_ tooltip: Tooltip) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                    tintDot(tooltip)
                    Text(tooltip.title)
                        .font(.serif(14, .semibold))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if !tooltip.keys.isEmpty {
                        Spacer(minLength: 6)
                        ForEach(Array(tooltip.keys.enumerated()), id: \.offset) { _, key in
                            Keycap(key)
                        }
                    }
                }
                if let subtitle = tooltip.subtitle {
                    Text(subtitle)
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = tooltip.note {
                    Text(note)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.attention)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)

            if !tooltip.rows.isEmpty {
                Divider().overlay(Theme.hairline)
                VStack(spacing: Space.xs) {
                    ForEach(tooltip.rows) { row in
                        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                            Text(row.label.uppercased())
                                .font(Typography.caps)
                                .kerning(0.5)
                                .foregroundStyle(.tertiary)
                                // A label too long for the row wraps rather than losing
                                // the words that tell it apart from the next one.
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            Text(row.value)
                                .font(Typography.data)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .layoutPriority(1)
                        }
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
            }

            if let footnote = tooltip.footnote {
                Divider().overlay(Theme.hairline)
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Image(systemName: footnote.icon)
                        .font(Typography.micro)
                        .accessibilityHidden(true)
                    Text(footnote.text)
                        .font(Typography.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(footnote.colour ?? Color.secondary)
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
            }
        }
        .frame(width: Self.width, alignment: .leading)
        .floatingCard(cornerRadius: Radius.floating)
    }

    // Beside the row rather than under it: the sidebar is a column of rows, and a hint
    // that hangs below covers the next one along. It only falls back to the left when
    // there is no room on the right.
    private func x(in bounds: CGSize, size: CGSize, anchor: CGRect) -> CGFloat {
        let right = anchor.maxX + Self.gap
        let placed = right + size.width > bounds.width - Self.margin
            ? anchor.minX - Self.gap - size.width
            : right
        return max(Self.margin, min(placed, bounds.width - size.width - Self.margin))
    }

    private func y(in bounds: CGSize, size: CGSize, anchor: CGRect) -> CGFloat {
        max(Self.margin, min(anchor.minY, bounds.height - size.height - Self.margin))
    }
}

// MARK: - Hanging card

// Its width is fixed by the source, so it can be placed without waiting to be measured.
// That is what lets it slide from one source to the next without blinking out for a
// frame while the new content is laid out.
private struct HangingCard: View {
    let hanging: Tooltip.Hanging
    let anchor: CGRect
    var bounds: CGSize = .zero

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false
    // Only a card hung beside its source needs its height, to stay inside the window.
    @State private var height: CGFloat = 0

    private static let gap: CGFloat = 10
    private static let caretWidth: CGFloat = 14
    private static let caretHeight: CGFloat = 7
    private static let margin: CGFloat = 8
    // How far above the middle of its source a card hung beside it starts, so its first
    // line sits level with the source.
    private static let rise: CGFloat = 26
    private static let lift: CGFloat = 4

    // A card beside its source hangs off the trailing edge, and off the leading one
    // when the window ends first.
    private var flipped: Bool {
        anchor.maxX + Self.gap + hanging.width > min(bounds.width - Self.margin, hanging.edges.upperBound)
    }

    private var besideX: CGFloat {
        flipped ? max(Self.margin, anchor.minX - Self.gap - hanging.width) : anchor.maxX + Self.gap
    }

    private var besideY: CGFloat {
        max(Self.margin, min(anchor.midY - Self.rise, bounds.height - height - Self.margin))
    }

    private var beside: some View {
        let settled = arrived || reduceMotion
        let caret = max(Self.caretWidth, min(max(Self.caretWidth, height - Self.caretWidth), anchor.midY - besideY))
        return hanging.content
            .frame(width: hanging.width, alignment: .leading)
            .floatingCard(cornerRadius: Radius.floating)
            .overlay(alignment: flipped ? .topTrailing : .topLeading) {
                ZStack {
                    SideCaretShape(closed: true, pointsLeft: !flipped)
                        .fill(Theme.card)
                        .frame(width: Self.caretHeight + 1, height: Self.caretWidth)
                        .offset(x: flipped ? -0.5 : 0.5)
                    SideCaretShape(closed: false, pointsLeft: !flipped)
                        .stroke(Theme.border)
                        .frame(width: Self.caretHeight, height: Self.caretWidth)
                }
                .frame(width: Self.caretHeight + 1, height: Self.caretWidth,
                       alignment: flipped ? .leading : .trailing)
                .offset(x: flipped ? Self.caretHeight : -Self.caretHeight,
                        y: caret - Self.caretWidth / 2)
                .accessibilityHidden(true)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            // Moved and faded, never scaled: the card holds buttons.
            .offset(x: besideX, y: besideY + (settled ? 0 : Self.lift))
            .opacity(arrived ? 1 : 0)
            .motion(Motion.control, value: anchor)
            .accessibilityHidden(!hanging.interactive)
            .onAppear {
                withAnimation(reduceMotion ? Motion.reveal : hanging.arrival) {
                    arrived = true
                }
            }
    }

    private var x: CGFloat {
        let centred = anchor.midX - hanging.width / 2
        return max(hanging.edges.lowerBound,
                   min(centred, hanging.edges.upperBound - hanging.width))
    }

    // The caret keeps pointing at the source while the card is held against an edge,
    // but never slides into the rounded corner.
    private var caret: CGFloat {
        max(16, min(hanging.width - 16, anchor.midX - x))
    }

    var body: some View {
        if hanging.side == .beside {
            beside
        } else {
            stacked
        }
    }

    private var stacked: some View {
        let above = hanging.side == .above
        let settled = arrived || reduceMotion
        // A card above is pinned by its bottom edge, so it needs no measuring first.
        let y = above ? anchor.minY - Self.gap + (settled ? 0 : 6)
                      : anchor.maxY + Self.gap - (settled ? 0 : 6)
        return hanging.content
            .frame(width: hanging.width, alignment: .leading)
            .floatingCard(cornerRadius: Radius.floating)
            .overlay(alignment: above ? .bottomLeading : .topLeading) {
                ZStack {
                    // Reaches one point into the card to cover its border under the caret.
                    CaretShape(closed: true, pointsDown: above)
                        .fill(Theme.card)
                        .frame(width: Self.caretWidth, height: Self.caretHeight + 1)
                        .offset(y: above ? -0.5 : 0.5)
                    CaretShape(closed: false, pointsDown: above)
                        .stroke(Theme.border)
                        .frame(width: Self.caretWidth, height: Self.caretHeight)
                }
                .frame(width: Self.caretWidth, height: Self.caretHeight + 1,
                       alignment: above ? .bottom : .top)
                .offset(x: caret - Self.caretWidth / 2,
                        y: above ? Self.caretHeight : -Self.caretHeight)
            }
            .scaleEffect(settled ? 1 : 0.97, anchor: above ? .bottom : .top)
            .alignmentGuide(.top) { above ? $0[.bottom] : $0[.top] }
            .offset(x: x, y: y)
            .opacity(arrived ? 1 : 0)
            .motion(Motion.control, value: anchor)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduceMotion ? Motion.reveal : hanging.arrival) {
                    arrived = true
                }
            }
    }
}

// The point of a hanging card. Open, it is only the two sides that meet the card's
// border; closed, it is the whole triangle to fill.
private struct CaretShape: Shape {
    let closed: Bool
    var pointsDown = false

    func path(in rect: CGRect) -> Path {
        let base = pointsDown ? rect.minY : rect.maxY
        let tip = pointsDown ? rect.maxY : rect.minY
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: base))
        path.addLine(to: CGPoint(x: rect.midX, y: tip))
        path.addLine(to: CGPoint(x: rect.maxX, y: base))
        if closed { path.closeSubpath() }
        return path
    }
}

// The same point for a card hung beside its source.
private struct SideCaretShape: Shape {
    let closed: Bool
    var pointsLeft = true

    func path(in rect: CGRect) -> Path {
        let base = pointsLeft ? rect.maxX : rect.minX
        let tip = pointsLeft ? rect.minX : rect.maxX
        var path = Path()
        path.move(to: CGPoint(x: base, y: rect.minY))
        path.addLine(to: CGPoint(x: tip, y: rect.midY))
        path.addLine(to: CGPoint(x: base, y: rect.maxY))
        if closed { path.closeSubpath() }
        return path
    }
}

// One key of a shortcut, drawn as a small raised cap so it reads as a key to press rather
// than as part of the sentence beside it.
struct Keycap: View {
    let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        Text(key)
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(minWidth: 18)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, Space.xxs)
            .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.field))
            .overlay(RoundedRectangle(cornerRadius: Radius.inset).strokeBorder(Theme.border))
            .accessibilityHidden(true)
    }
}
