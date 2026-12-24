import AppKit
import SwiftUI
import StationCore

enum FloatingConversationLayout {
    static let minimizedSize = CGSize(width: 210, height: 56)
    static let minimizedMaxWidth: CGFloat = 320
    static let minimizedBottomInset: CGFloat = 12
    static let minimizedCanvasGutter = minimizedBottomInset + minimizedSize.height * 2 / 3
    // The room a list under the panel keeps at its end, so its last row scrolls clear of
    // the small tab.
    static let minimizedListGutter = minimizedBottomInset + minimizedSize.height + Space.xl
    static let cornerButtonSize = ControlHeight.md
    static let cornerButtonOutset = Space.md
    // Who is in the conversation, on the small tab, and the ring that says how it stands.
    static let tabHead: CGFloat = 30
    static let tabRing: CGFloat = 1.5
    static let tabRingGap: CGFloat = 3

    static func inset(in workspace: CGSize) -> CGFloat {
        min(workspace.width < 720 ? 12 : 22, max(0, min(workspace.width, workspace.height) / 2))
    }

    // The folded panel follows the measured heights of the transcript and the composer, so a
    // short transcript does not leave a gap above it. A long transcript stops at the folded cap.
    // The small tab hugs its line of text, between its minimum and maximum widths.
    static func size(in workspace: CGSize, expanded: Bool, minimized: Bool = false,
                     composerHeight: CGFloat = 167, transcriptHeight: CGFloat = .infinity,
                     minimizedWidth: CGFloat = 0) -> CGSize {
        let margin = inset(in: workspace) * 2
        let available = CGSize(width: max(0, workspace.width - margin),
                               height: max(0, workspace.height - margin))
        if minimized {
            let width = min(max(minimizedSize.width, minimizedWidth), minimizedMaxWidth)
            return CGSize(width: min(width, available.width),
                          height: min(minimizedSize.height, available.height))
        }
        guard expanded else {
            let height = min(326, transcriptHeight + composerHeight)
            return CGSize(width: min(880, available.width), height: min(height, available.height))
        }
        return available
    }

    // How wide the small tab wants to be: the head, its line, anything after the line,
    // and the padding around them.
    static func tabWidth(line: CGFloat, trailing: CGFloat = 0) -> CGFloat {
        Space.lg + tabHead + Space.lg + line + (trailing > 0 ? Space.lg + trailing : 0) + Space.xl
    }

    // What the small tab says while no turn runs, for a conversation with more to tell
    // than that the work is done: the words, and how loudly they are said. A quiet line
    // reads like the plain one, one that needs the person takes the attention colour, and
    // one for a run that broke takes the warning colour. The ring round the head follows.
    struct RestingLine: Equatable {
        enum Tone: Equatable { case quiet, needsYou, failed }

        let words: String
        var tone: Tone = .quiet

        var ink: Color {
            switch tone {
            case .quiet: Color.secondary
            case .needsYou: ConcernTone.choice.ink
            case .failed: ConcernTone.failed.ink
            }
        }

        var ring: Color {
            switch tone {
            case .quiet: Color.clear
            case .needsYou: Theme.attention
            case .failed: Theme.deletion
            }
        }
    }

    // A turn that is running or waiting always speaks for itself. Only a conversation at
    // rest, or one that needs the person, takes the caller's line.
    static func resting(_ line: RestingLine?, for tone: SessionTone) -> RestingLine? {
        switch tone {
        case .running, .waiting: nil
        case .needsYou, .idle: line
        }
    }

    // The one line on the small tab. It names the state in words, so the state never rests
    // on the colour of the ring alone. A running turn shows the bot's current working word.
    static func minimizedLine(_ tone: SessionTone, word: String, waited: String?,
                              resting: RestingLine? = nil) -> String {
        if let line = Self.resting(resting, for: tone) { return line.words }
        return switch tone {
        case .running: "\(word)…"
        case .waiting: waited.map { "Waiting… \($0)" } ?? "Waiting…"
        case .needsYou: "Needs you"
        case .idle: "Done. Hover to expand"
        }
    }

    // The corner button takes its own presses, so a press there must not also open the panel.
    static func isOnCornerButton(_ point: CGPoint, fromTop: CGFloat, width: CGFloat) -> Bool {
        CGRect(x: width + cornerButtonOutset - cornerButtonSize, y: -cornerButtonOutset,
               width: cornerButtonSize, height: cornerButtonSize)
            .contains(CGPoint(x: point.x, y: fromTop))
    }

    // Whether the pointer rests where the small tab will be once the panel is put away.
    // The point is in the panel's own space, from its top left corner.
    static func isOverTab(_ point: CGPoint, in panel: CGSize) -> Bool {
        abs(point.x - panel.width / 2) <= minimizedMaxWidth / 2
            && point.y >= panel.height - minimizedSize.height
    }

    static func minimizedAccessibilityValue(_ tone: SessionTone, resting: RestingLine? = nil) -> String {
        if let line = Self.resting(resting, for: tone) { return "Minimized. \(line.words)" }
        return switch tone {
        case .running: "Minimized, working"
        case .waiting: "Minimized, waiting"
        case .needsYou: "Minimized, needs you"
        case .idle: "Minimized"
        }
    }
}

// Observe presses without taking them away from what lies behind the panel or from the
// composer: a press on the folded transcript opens it, and a press outside the panel
// shrinks it to a small tab.
struct FloatingConversationDismissal: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let expanded: Bool
    let minimized: Bool
    let footerHeight: CGFloat
    let enabled: Bool
    // Whether Escape also puts the folded panel away while the keys are in it.
    var escapeMinimizes = false
    let collapse: (Bool) -> Void
    let expand: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.expanded = expanded
        view.minimized = minimized
        view.footerHeight = footerHeight
        view.enabled = enabled && isEnabled
        view.escapeMinimizes = escapeMinimizes
        view.collapse = collapse
        view.expand = expand
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        var expanded = false
        var minimized = false
        var footerHeight: CGFloat = 0
        var enabled = true
        var escapeMinimizes = false
        var collapse: ((Bool) -> Void)?
        var expand: (() -> Void)?
        var pointerOverControl: () -> Bool = { PointerOverControl.shared.isActive }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return stop() }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handle(event, frontmost: NSApp.keyWindow) == nil
                }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            collapse = nil
            expand = nil
        }

        // Whether the keys are in a field of the panel, such as its composer. A view that
        // only hosts the panel is larger than it and does not count.
        private var holdsKeys: Bool {
            guard let responder = window?.firstResponder as? NSView, responder.window === window else { return false }
            return bounds.contains(convert(responder.bounds, from: responder))
        }

        func handle(_ event: NSEvent, frontmost: NSWindow?) -> NSEvent? {
            guard enabled, !minimized, !isHiddenOrHasHiddenAncestor, let window,
                  event.window === window, window.attachedSheet == nil else { return event }
            let point = convert(event.locationInWindow, from: nil)
            let fromTop = isFlipped ? point.y : bounds.maxY - point.y
            // The button overlaps the panel's edge, so its outer part is still an inside click.
            if event.type != .keyDown,
               FloatingConversationLayout.isOnCornerButton(point, fromTop: fromTop, width: bounds.width) {
                return event
            }
            guard expanded else {
                // The corner has its own expand button, a press in the composer is someone
                // about to type, and a press on a control in the transcript, such as a copy
                // button, belongs to that control. Only a press on the rest of the
                // transcript opens the panel.
                let transcript = fromTop < bounds.height - footerHeight
                if event.type == .leftMouseDown, bounds.contains(point), transcript, !pointerOverControl() {
                    expand?()
                } else if event.type != .keyDown, !bounds.contains(point) {
                    collapse?(false)
                } else if event.type == .keyDown, escapeMinimizes, event.keyCode == 53, holdsKeys,
                          WindowKeyMonitor.routes(to: window, frontmost: frontmost) {
                    collapse?(true)
                    return nil
                }
                return event
            }
            if event.type == .keyDown {
                guard event.keyCode == 53,
                      WindowKeyMonitor.routes(to: window, frontmost: frontmost)
                else { return event }
                collapse?(true)
                return nil
            }
            if !bounds.contains(point) {
                collapse?(false)
            }
            return event
        }
    }
}

// A conversation that floats at the bottom centre of what it is about, in one of three
// sizes: a small tab, a folded panel as tall as its transcript and composer, or the whole
// workspace. The caller fills the transcript, the footer under it and the line on the
// tab, and owns the size, so it can carry from one place to the next.
struct FloatingConversation<Transcript: View, Footer: View, Tab: View>: View {
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus

    // The room the panel may take, before its inset.
    let workspace: CGSize
    @Binding var expanded: Bool
    @Binding var minimized: Bool
    @Binding var composerFocused: Bool
    // How tall everything in the transcript is, which the folded panel hugs.
    var transcriptHeight: CGFloat = .infinity
    // How wide the tab's content wants to be. See `FloatingConversationLayout.tabWidth`.
    var tabWidth: CGFloat = 0
    var label = "Conversation"
    // The state of the conversation in words, read out for the small tab.
    var tabValue = ""
    // False while the panel must stay as it is: there is nothing behind it to give room
    // to, or a press or a key is headed for something else.
    var resizes = true
    var dismisses = true
    // False while a press outside is on its way to the composer, such as a pick.
    var pressOutsideMinimizes = true
    // Whether Escape in the folded panel puts it away as the tab.
    var escapeMinimizes = false
    // Called when the tab opens the panel, and told whether the pointer only rested on it.
    var opened: (_ byHover: Bool) -> Void = { _ in }
    @ViewBuilder let transcript: (_ width: CGFloat) -> Transcript
    @ViewBuilder let footer: Footer
    @ViewBuilder let tab: Tab

    @FocusState private var toggleFocused: Bool
    @FocusState private var tabFocused: Bool
    @State private var hovered = false
    @State private var cornerHovered = false
    @State private var composerHeight: CGFloat = 167
    @State private var pointer = Pointer()
    // Set when a key puts the panel away under a resting pointer. The pointer has to
    // leave the tab before hovering opens it again, or the panel would come straight back.
    @State private var hoverHeld = false

    // Where the pointer is over the panel. Kept out of the view's state, so a moving
    // pointer does not draw the panel again.
    private final class Pointer { var point: CGPoint? }

    var body: some View {
        let panelSize = FloatingConversationLayout.size(in: workspace, expanded: expanded, minimized: minimized,
                                                        composerHeight: composerHeight,
                                                        transcriptHeight: transcriptHeight,
                                                        minimizedWidth: tabWidth)
        let footerHeight = min(composerHeight, panelSize.height)
        VStack(spacing: 0) {
            transcript(panelSize.width)
                .frame(width: panelSize.width, height: max(0, panelSize.height - footerHeight))
                .clipped()
                // Drawn over the transcript rather than stacked, so the composer gets all of
                // its measured height. One point short and it scrolls: a Mac without a trackpad
                // shows a scroll bar beside it, and a resize can leave it part way scrolled.
                .overlay(alignment: .bottom) {
                    Divider().overlay(Theme.hairline)
                }
            ScrollView {
                footer
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
        }
        .onPointerHover { hovered = $0 }
        .onPointerMove { pointer.point = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        // The panel stays built while it is small, so the transcript keeps its scroll
        // position and the composer keeps its text.
        .opacity(minimized ? 0 : 1)
        .allowsHitTesting(!minimized)
        .accessibilityHidden(minimized)
        // The tab is laid over the framed panel, not the hidden panel inside it. The hidden
        // composer can be wider than the tab, and an overlay on it would be centred on that
        // wider box, pushing the head past the tab's leading edge.
        .frame(width: panelSize.width, height: panelSize.height)
        .overlay {
            if minimized { tabButton }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.floating).strokeBorder(Theme.border)
                .allowsHitTesting(false)
        }
        .elevation(.floating)
        .overlay(alignment: .topTrailing) {
            if resizes && !minimized {
                toggle
                    .offset(x: FloatingConversationLayout.cornerButtonOutset,
                            y: -FloatingConversationLayout.cornerButtonOutset)
            }
        }
        .background(FloatingConversationDismissal(
            expanded: expanded,
            minimized: minimized,
            footerHeight: footerHeight,
            enabled: dialogs.current == nil && !menus.isOpen && resizes && dismisses,
            escapeMinimizes: escapeMinimizes,
            collapse: { keyboard in
                // A press outside shrinks the panel to a small tab, so what lies behind gets
                // back as much room as it can. Escape only steps back one size.
                if keyboard {
                    composerFocused = false
                    if expanded {
                        expanded = false
                        toggleFocused = true
                    } else {
                        hoverHeld = pointer.point.map {
                            FloatingConversationLayout.isOverTab($0, in: panelSize)
                        } ?? false
                        minimized = true
                        tabFocused = true
                    }
                } else {
                    expanded = false
                    if pressOutsideMinimizes {
                        composerFocused = false
                        minimized = true
                    }
                }
            },
            expand: {
                expanded = true
            }))
        .motion(Motion.reveal, value: expanded)
        .motion(Motion.reveal, value: minimized)
    }

    // Expand and collapse live in the corner, out of the transcript's way. The button only
    // shows while the pointer is over the panel, but it stays up while it has focus or the
    // panel is expanded, since that is when it is the way back.
    private var toggle: some View {
        let visible = hovered || cornerHovered || expanded || toggleFocused
        return GlyphButton(icon: expanded ? "chevron.down" : "arrow.up.left.and.arrow.down.right",
                           side: FloatingConversationLayout.cornerButtonSize, circular: true) {
            expanded.toggle()
        }
        .overlay {
            FocusRingStroke(focused: toggleFocused,
                            cornerRadius: FloatingConversationLayout.cornerButtonSize / 2)
        }
        .focusable()
        .focused($toggleFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            expanded.toggle()
            return .handled
        }
        .onPointerHover { cornerHovered = $0 }
        .appTooltip(expanded ? "Collapse" : "Expand")
        .opacity(visible ? 1 : 0)
        .motion(Motion.reveal, value: visible)
        .accessibilityLabel(expanded ? "Collapse the conversation" : "Expand the conversation")
    }

    // A button as well as a hover target, so the panel can be brought back by keyboard
    // and by assistive tools too.
    private var tabButton: some View {
        Button { open(byHover: false) } label: {
            tab
                .padding(.leading, Space.lg)
                .padding(.trailing, Space.xl)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay {
            FocusRingStroke(focused: tabFocused, cornerRadius: Radius.floating).padding(Space.xs)
        }
        .focusable()
        .focused($tabFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            open(byHover: false)
            return .handled
        }
        .onPointerHover { inside in
            if !inside { hoverHeld = false } else if !hoverHeld { open(byHover: true) }
        }
        .accessibilityLabel(label)
        .accessibilityValue(tabValue)
        .accessibilityHint("Show the conversation")
    }

    private func open(byHover: Bool) {
        hoverHeld = false
        minimized = false
        opened(byHover)
    }
}
