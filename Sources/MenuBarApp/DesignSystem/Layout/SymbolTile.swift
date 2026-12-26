import SwiftUI

// A symbol on a rounded tile of one colour, for a card that stands for a setting or a
// tool rather than a project or a person.
struct SymbolTile: View {
    let glyph: String
    let tint: Theme.ProjectTint
    var side: CGFloat = ControlHeight.xl

    private var radius: CGFloat { side * 0.25 }

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(tint.fill)
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(tint.ring))
            .overlay {
                Image(systemName: glyph)
                    .font(.system(size: side * 0.5, weight: .medium))
                    .foregroundStyle(tint.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
