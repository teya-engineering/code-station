import SwiftUI

// A rough page on a blank sheet: a few grey blocks where a header, a title and three
// cards would go. The blocks take the text colour faintly, so they read on a blank card
// in light and dark mode alike. They never move, so the eye stays on whatever is laid
// over them.
struct SketchBlocks: View {
    // Each block's place as a share of the sheet, and how strongly it is drawn. The
    // title block reads a shade darker than the rest.
    private static let blocks: [(place: CGRect, strength: Double)] = [
        (CGRect(x: 0.06, y: 0.06, width: 0.88, height: 0.07), 0.07),
        (CGRect(x: 0.06, y: 0.2, width: 0.4, height: 0.08), 0.16),
        (CGRect(x: 0.06, y: 0.31, width: 0.3, height: 0.03), 0.1),
        (CGRect(x: 0.06, y: 0.42, width: 0.28, height: 0.4), 0.07),
        (CGRect(x: 0.36, y: 0.42, width: 0.28, height: 0.4), 0.07),
        (CGRect(x: 0.66, y: 0.42, width: 0.28, height: 0.4), 0.07)
    ]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                ForEach(Self.blocks.indices, id: \.self) { index in
                    let block = Self.blocks[index]
                    RoundedRectangle(cornerRadius: Radius.tag)
                        .fill(Color.primary.opacity(block.strength))
                        .frame(width: block.place.width * size.width,
                               height: block.place.height * size.height)
                        .offset(x: block.place.minX * size.width, y: block.place.minY * size.height)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
