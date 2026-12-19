import AppKit
import SwiftUI

// MARK: - Rail tools

// How much of a rail's tools stand on the rail itself. The rest goes behind a more menu.
// The tools give way before the stops beside them do.
enum RailToolSize: Int, CaseIterable {
    // Every tool is on the rail and there is no more menu.
    case all
    // The views stay. The copies and the command that ends the thing go behind the menu.
    case views
    // Only the one command that matters while work runs, and the menu.
    case menu
}

enum RailToolMetrics {
    // A seat in the strip stands one step under the strip, so the strip itself lines up
    // with the worded buttons beside it.
    static let seat = ControlHeight.sm
    static let strip = seat + Space.xxs * 2
    static let glyph = ControlHeight.md
    static let dimmed: CGFloat = 0.36
}

// The track the view toggles share. One tinted strip says these open something, apart
// from the bare glyphs beside them, which act at once.
struct RailToolStrip<Content: View>: View {
    var tint: Theme.RailTint = .swarm
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.xxs) { content }
            .padding(Space.xxs)
            .frame(height: RailToolMetrics.strip)
            .background(tint.wash, in: RoundedRectangle(cornerRadius: Radius.control))
    }
}

// A view toggle in the strip. Open, it rises to a card, shows its word and wears the
// accent, so shape and word carry the state for anyone who cannot tell the colours apart.
struct RailToolSeat: View {
    let icon: String
    // What a screen reader and the hint call it.
    let name: String
    // The word the seat grows to while its view is open.
    let word: String
    var hint: String? = nil
    let isOpen: Bool
    var tint: Theme.RailTint = .swarm
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(RailWash.self) private var wash: RailWash?
    @State private var hovering = false
    @State private var acts = 0
    @FocusState private var focused: Bool

    // Pointed at, or reached with the keyboard. Focus shows the colour but plays no act.
    private var pointed: Bool { hovering || focused }

    private var ink: Color {
        if isOpen { return Theme.accent }
        return pointed ? tint.ink : Theme.secondaryTextOnWash
    }

    var body: some View {
        Button {
            // The glyph plays its part on the way in, not on the way out.
            if !isOpen { acts += 1 }
            action()
        } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: icon)
                    .font(Typography.label)
                    .actOut(icon, trigger: acts)
                if isOpen {
                    Text(word)
                        .font(Typography.label)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: -Space.xs)))
                }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, isOpen ? Space.md : Space.sm)
            .frame(minWidth: RailToolMetrics.seat, minHeight: RailToolMetrics.seat)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.inset)
                if isOpen {
                    shape.fill(Theme.card)
                        .overlay(shape.strokeBorder(Theme.border))
                        .elevation(.raised)
                        .transition(.opacity)
                } else if hovering && wash == nil {
                    shape.fill(Theme.field)
                }
            }
            .contentShape(Rectangle())
            .hoverLift(hovering && !isOpen, amount: Motion.smallLift)
            .motion(Motion.control, value: isOpen)
            .motion(Motion.hover, value: pointed)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .railSeat("tool.\(name)", tint: tint, radius: Radius.inset, active: pointed && !isOpen)
        .overlay { FocusRingStroke(focused: focused) }
        .onPointerHover { inside in
            hovering = inside
            if inside && !isOpen { acts += 1 }
        }
        .appTooltip(delay: .zero, isFocused: focused) {
            Tooltip(title: isOpen ? "Close \(word.lowercased())" : name, subtitle: hint,
                    tint: tint.colour, glides: true)
        }
        .accessibilityLabel(name)
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityAddTraits(isOpen ? [.isSelected] : [])
    }
}

// A bare glyph on a rail for a tool that acts at once, such as a copy. It takes its
// tint only while pointed at, unless it is `marked`, which keeps the colour at rest for
// a command that deletes.
struct RailToolGlyph: View {
    let icon: String
    let name: String
    var hint: String? = nil
    var tint: Theme.RailTint = .swarm
    var marked = false
    // The work is done: a tick stands in for the glyph until this goes off again.
    var done = false
    // Why the tool has nothing to act on. It dims, ignores a click and says so in its hint.
    var blocked: String? = nil
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(RailWash.self) private var wash: RailWash?
    @State private var hovering = false
    @State private var acts = 0
    @FocusState private var focused: Bool

    private var live: Bool { blocked == nil }
    private var pointed: Bool { (hovering || focused) && live }

    private var ink: Color {
        if done { return Theme.addition }
        return marked || pointed ? tint.ink : Theme.secondaryTextOnWash
    }

    var body: some View {
        Button {
            acts += 1
            action()
        } label: {
            Image(systemName: done ? "checkmark" : icon)
                .font(Typography.label)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .actOut(icon, trigger: acts)
                .foregroundStyle(ink)
                .frame(width: RailToolMetrics.glyph, height: RailToolMetrics.glyph)
                .background {
                    if hovering && live && wash == nil {
                        RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field)
                    }
                }
                .contentShape(Rectangle())
                .hoverLift(hovering && live, amount: Motion.smallLift)
                .motion(Motion.hover, value: pointed)
                .motion(Motion.pop, value: done)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .disabled(!live)
        .opacity(live ? 1 : RailToolMetrics.dimmed)
        .railSeat("tool.\(name)", tint: tint, active: pointed)
        .overlay { FocusRingStroke(focused: focused, cornerRadius: Radius.control) }
        .onPointerHover { inside in
            hovering = inside
            if inside && live { acts += 1 }
        }
        .appTooltip(delay: .zero, isFocused: focused) {
            Tooltip(title: name, subtitle: blocked ?? hint, tint: tint.colour, glides: true)
        }
        .accessibilityLabel(name)
        .accessibilityHint(blocked ?? "")
        .motion(Motion.control, value: live)
    }
}

// MARK: - Click away

// The parts of the window that belong to one floating panel: the panel itself and the
// control it hangs from. A press anywhere else puts the panel away, and still lands on
// whatever was under it, since nothing is laid over the window to catch it.
@MainActor
final class ClickAwayZone {
    fileprivate var members: [() -> NSView?] = []

    func holds(_ event: NSEvent) -> Bool {
        members.contains { member in
            guard let view = member(), view.window === event.window else { return false }
            return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }
}

extension View {
    // Counts this view as part of the zone, so a press on it never puts the panel away.
    func clickAwayMember(_ zone: ClickAwayZone) -> some View {
        background(ClickAwayProbe(zone: zone, dismiss: nil))
    }

    // Calls `dismiss` for a press outside every member of the zone. Put it on the panel,
    // which counts as a member too.
    func clickAway(_ zone: ClickAwayZone, dismiss: @escaping () -> Void) -> some View {
        background(ClickAwayProbe(zone: zone, dismiss: dismiss))
    }
}

private struct ClickAwayProbe: NSViewRepresentable {
    let zone: ClickAwayZone
    let dismiss: (() -> Void)?

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        zone.members.append { [weak view] in view }
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.zone = zone
        view.dismiss = dismiss
        view.watch()
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
        view.stop()
        view.zone?.members.removeAll { $0() == nil || $0() === view }
    }

    final class ProbeView: NSView {
        var zone: ClickAwayZone?
        var dismiss: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func watch() {
            guard dismiss != nil, monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
                [weak self] event in
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        }

        private func pressed(_ event: NSEvent) {
            guard event.window === window, let zone, !zone.holds(event) else { return }
            dismiss?()
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
