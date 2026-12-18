import SwiftUI
import StationCore

// A small switch that sits inside a text field and changes how its text is read, such as
// Match case at the end of a search field. It lives with the text because it is about the
// text. A tint and an edge say it is on, in the colours a `ToggleChip` wears. The glyph
// is only a drawing, so the name is what is spoken and what the hint shows.
struct FieldToggle: View {
    let glyph: String
    // Draws a cup under the glyph, the mark for a whole word.
    var cupped = false
    let name: String
    // What the hint says, for a name that should carry its key. The name alone otherwise.
    var hint: String? = nil
    @Binding var isOn: Bool

    static let width: CGFloat = 26
    private static let hop: CGFloat = 3
    private static let cupHeight: CGFloat = 3
    private static let cupLine: CGFloat = 1.2

    @State private var hovering = false
    @State private var lifted = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(glyph)
                .font(Font.mono(Typography.Size.caption, .semibold))
                .overlay(alignment: .bottom) {
                    if cupped {
                        WordCup()
                            .stroke(lineWidth: Self.cupLine)
                            .frame(height: Self.cupHeight)
                            .padding(.horizontal, -1)
                            .offset(y: Space.xxs)
                    }
                }
                // Only the glyph moves. The button holds a tooltip, which AppKit cannot
                // lay out under a scale.
                .offset(y: lifted ? -Self.hop : 0)
                .foregroundStyle(isOn ? Theme.accent : hovering ? Color.primary : Color.secondary)
                .frame(width: Self.width, height: ControlHeight.sm)
                .background(RoundedRectangle(cornerRadius: Radius.inset)
                    .fill(isOn ? Theme.accent.opacity(0.12) : hovering ? Theme.field : .clear))
                .overlay(RoundedRectangle(cornerRadius: Radius.inset)
                    .strokeBorder(isOn ? Theme.accent.opacity(0.45) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: Radius.inset))
                .motion(Motion.control, value: isOn)
                .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .onPointerHover { hovering = $0 }
        .reportsPointerOverControl(hovering)
        .onChange(of: isOn) { _, on in
            guard on, !reduceMotion else { return }
            withAnimation(Motion.hover) {
                lifted = true
            } completion: {
                withAnimation(Motion.pop) { lifted = false }
            }
        }
        .focused($focused)
        .overlay { FocusRingStroke(focused: focused) }
        .appTooltip(hint ?? name)
        .accessibilityLabel(name)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : [.isToggle])
    }
}

// The sides and floor of a box with no lid, drawn under a word to say "this whole word".
private struct WordCup: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
