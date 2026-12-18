import SwiftUI

// A row in a log that opens in place: one line that is a button, and under it the whole
// of what the line stands for. An open row stands on a card, so it reads as lifted out
// of the list around it. A row that carries weight, such as a post among actions, takes
// a faint wash and a rail in its owner's colour. A plain row fills under the pointer.
//
// A row that has just happened lands once: it settles down into place and its rail
// draws from the top. Under Reduce Motion it is simply there.
struct OpeningRow<Label: View, Detail: View>: View {
    let open: Bool
    // The wash and rail of a row that carries weight. Nil for a plain line.
    var wash: Color? = nil
    var rail: Color? = nil
    // Faded while something else is picked.
    var dimmed = false
    var height: CGFloat = ControlHeight.lg
    let toggle: () -> Void
    @ViewBuilder let label: Label
    @ViewBuilder let detail: Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var landed: Bool

    init(open: Bool, wash: Color? = nil, rail: Color? = nil, dimmed: Bool = false, fresh: Bool = false,
         height: CGFloat = ControlHeight.lg, toggle: @escaping () -> Void,
         @ViewBuilder label: () -> Label, @ViewBuilder detail: () -> Detail) {
        self.open = open
        self.wash = wash
        self.rail = rail
        self.dimmed = dimmed
        self.height = height
        self.toggle = toggle
        self.label = label()
        self.detail = detail()
        _landed = State(initialValue: !fresh)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                label
                    .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focused)
            .accessibilityValue(open ? "Open" : "Closed")
            .accessibilityAddTraits(open ? .isSelected : [])
            if open {
                detail
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.fold)
            }
        }
        .background {
            if open {
                shape.fill(Theme.card).elevation(.raised)
            } else if let wash {
                shape.fill(wash)
            } else if hovering {
                shape.fill(Theme.field)
            }
        }
        .overlay(alignment: .topLeading) {
            if let rail {
                OpeningRowRail(drawn: landed ? 1 : 0)
                    .fill(rail)
                    .frame(width: OpeningRowMetrics.rail)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .overlay {
            if open { shape.strokeBorder(Theme.border).allowsHitTesting(false) }
        }
        .overlay(FocusRingStroke(focused: focused, cornerRadius: Radius.control))
        .opacity(dimmed ? OpeningRowMetrics.dimmed : 1)
        .offset(y: landed ? 0 : -Space.md)
        .opacity(landed ? 1 : 0)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.control, value: dimmed)
        .motion(open ? Motion.reveal : Motion.leave, value: open)
        .onAppear {
            guard !landed else { return }
            guard !reduceMotion else { return landed = true }
            withAnimation(Motion.arrive) { landed = true }
        }
    }
}

// The rail down a row's leading edge, as far as it has drawn from the top.
private struct OpeningRowRail: Shape {
    var drawn: CGFloat

    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * drawn))
    }
}
