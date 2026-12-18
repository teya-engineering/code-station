import AppKit
import SwiftUI
import StationCore

// MARK: - Hover

// Every button, dropdown and pill answers the pointer the same way: it swells a hair on
// the shared hover curve, alongside whatever its fill already does. One gesture across
// the whole app means a control is recognised as clickable by how it moves, before its
// colour is read.
//
// A row inside a list or a menu is left out. A row that grows pushes against the rows
// above and below it, and the fill it already takes is the established way a list says
// which line the pointer is on.
extension View {
    // Takes the hover flag the control already keeps for its fill, so the colour and the
    // lift arrive together rather than on two clocks.
    func hoverLift(_ hovering: Bool, amount: CGFloat = Motion.lift) -> some View {
        modifier(HoverLift(hovering: hovering, amount: amount))
    }

    // The same lift for a control with no hover state of its own to spend.
    func hoverLift(amount: CGFloat = Motion.lift) -> some View {
        modifier(SelfTrackedHoverLift(amount: amount))
    }
}

private struct HoverLift: ViewModifier {
    let hovering: Bool
    let amount: CGFloat

    // Set by `.disabled(...)` further out, so a control that cannot be pressed stays
    // still under the pointer instead of inviting a click it will not take.
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var lifted: Bool { hovering && isEnabled && !reduceMotion }

    func body(content: Content) -> some View {
        content
            .scaleEffect(lifted ? amount : 1)
            .motion(Motion.hover, value: lifted)
            .reportsPointerOverControl(hovering && isEnabled)
    }
}

// The row's answer to the pointer, for a line in a list or a stack of choices: the
// surface warms rather than the line growing, so the rows either side of it stay put.
// A wash over the top rather than a fill behind, since most rows already draw a
// background of their own that a fill would end up hidden under. Pass `active: false`
// for a row that stays in the list but has nothing to offer the pointer, such as the
// one already picked.
extension View {
    func hoverFill(cornerRadius: CGFloat = Radius.control, active: Bool = true) -> some View {
        modifier(HoverFill(cornerRadius: cornerRadius, active: active))
    }
}

private struct HoverFill: ViewModifier {
    let cornerRadius: CGFloat
    let active: Bool

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private var lit: Bool { hovering && isEnabled && active }

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    // Primary rather than a fixed colour, so the wash darkens a light
                    // theme and lightens a dark one.
                    .fill(Color.primary.opacity(lit ? 0.05 : 0))
                    .allowsHitTesting(false)
            }
            .onPointerHover { hovering = $0 }
            .motion(Motion.hover, value: lit)
            .reportsPointerOverControl(lit)
    }
}

private struct SelfTrackedHoverLift: ViewModifier {
    let amount: CGFloat

    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .hoverLift(hovering, amount: amount)
            .onPointerHover { hovering = $0 }
    }
}

// Whether the pointer is over a control right now. A surface that answers a press
// anywhere on itself, such as the folded design panel opening, reads this so a press
// meant for a button inside it is left to that button. Every button, pill and row
// already answers hover through `hoverLift` or `hoverFill`, so they report here for free.
@MainActor
final class PointerOverControl {
    static let shared = PointerOverControl()

    private var hovered: Set<UUID> = []

    var isActive: Bool { !hovered.isEmpty }

    func update(_ id: UUID, hovering: Bool) {
        if hovering {
            hovered.insert(id)
        } else {
            hovered.remove(id)
        }
    }
}

private struct PointerOverControlReport: ViewModifier {
    let hovering: Bool

    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: hovering, initial: true) { _, now in
                PointerOverControl.shared.update(id, hovering: now)
            }
            // A control can go while the pointer is still on it, such as a copy pill
            // that hides once the message is no longer hovered.
            .onDisappear { PointerOverControl.shared.update(id, hovering: false) }
    }
}

extension View {
    // For a control that draws its own answer to the pointer instead of taking
    // `.hoverLift` or `.hoverFill`.
    func reportsPointerOverControl(_ hovering: Bool) -> some View {
        modifier(PointerOverControlReport(hovering: hovering))
    }
}

// Inserted content fades into its final place. Removed content leaves immediately, so it
// cannot linger over the view that replaces it while the surrounding layout changes.
extension AnyTransition {
    static var fadeIn: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .identity)
    }

    // For content that closes onto nothing rather than onto the view that replaces it: it
    // fades as the frame around it shrinks, so the close is seen out instead of cut.
    static var fold: AnyTransition { .opacity }

    // Controls that come up while the pointer is over their owner, such as the actions on
    // a message. They fade in and fade out again, so passing the pointer across a list
    // reads as the actions waking up rather than flickering. A fade is already the
    // Reduce Motion fallback, so it plays either way.
    static var hoverReveal: AnyTransition {
        .asymmetric(insertion: .opacity.animation(Motion.reveal),
                    removal: .opacity.animation(Motion.leave))
    }
}

extension View {
    // An action that keeps its place in a row but shows only while the pointer is over
    // the row, such as a row's overflow button. It also stays while the menu it opened is
    // on screen: an open menu covers the window, so the row reads as left and the menu
    // would hang from nothing. Put it before `.appMenu`, where the open state is known.
    func revealedOnHover(_ hovering: Bool) -> some View {
        modifier(HoverRevealed(hovering: hovering))
    }
}

private struct HoverRevealed: ViewModifier {
    let hovering: Bool

    @Environment(\.menuIsOpen) private var menuIsOpen

    private var shown: Bool { hovering || menuIsOpen }

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .motion(Motion.hover, value: shown)
    }
}

extension View {
    // Supplies the animation transaction that lets conditional content change the layout
    // around it. Keeping this shared makes cards, dialogs and menus resize at one pace.
    func smoothlyResizes<Value: Equatable>(when value: Value) -> some View {
        modifier(SmoothResizeModifier(value: value))
    }
}

private struct SmoothResizeModifier<Value: Equatable>: ViewModifier {
    let value: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : Motion.reveal, value: value)
    }
}
