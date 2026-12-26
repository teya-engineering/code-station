import SwiftUI

// A design laid on a desk like a sheet of paper: a dotted desk, a soft edge, crop marks
// at the corners and a name tag above the sheet.
enum ArtboardMetrics {
    // From the sheet's top edge up to the bottom of its name tag.
    static let tagGap: CGFloat = Space.md
    static let tagHeight: CGFloat = 20
    // Crop marks stand this far off the corner and run this long.
    static let cropGap: CGFloat = 6
    static let cropLength: CGFloat = 9
    static let cropLine: CGFloat = 1.5
    // How far the marks jump out before they snap back in on a fit.
    static let cropSnap: CGFloat = 5
    // The desk's dots at actual size. The step halves or doubles as the sheet zooms, so
    // the desk never turns into a grey wash or a sparse scatter.
    static let deskDotSpacing: CGFloat = 20
    static let deskDot: CGFloat = 2
    static let glyphBox: CGFloat = 14
    static let glyphLine: CGFloat = 1.5
}

// The shape of a screen as a small outline: wide for a desktop page, tall for a phone.
struct ArtboardGlyph: View {
    // Width over height. Anything that is not a real ratio draws as a desktop page.
    let aspect: CGFloat
    var size: CGFloat = ArtboardMetrics.glyphBox

    var body: some View {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 1.6
        let width = ratio >= 1 ? size : max(size * 0.45, size * ratio)
        let height = ratio >= 1 ? max(size * 0.45, size / ratio) : size
        RoundedRectangle(cornerRadius: Radius.tag / 2)
            .strokeBorder(lineWidth: ArtboardMetrics.glyphLine)
            .frame(width: width, height: height)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// Printer's marks just outside each corner of a sheet. Lay it over the sheet's frame.
// A new value of `snaps` throws the marks out a little and lets them spring back, which is
// how a fit says it has landed. Reduce Motion leaves them still.
struct CropMarks: View {
    var colour: Color = Theme.dotOff
    var snaps: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var thrown = false

    var body: some View {
        CropMarksShape(gap: ArtboardMetrics.cropGap + (thrown ? ArtboardMetrics.cropSnap : 0))
            .stroke(colour, style: StrokeStyle(lineWidth: ArtboardMetrics.cropLine, lineCap: .round))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: snaps) {
                guard !reduceMotion else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { thrown = true }
                withAnimation(Motion.pop.delay(Motion.controlDuration * 0.6)) { thrown = false }
            }
    }
}

private struct CropMarksShape: Shape {
    var gap: CGFloat

    var animatableData: CGFloat {
        get { gap }
        set { gap = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let length = ArtboardMetrics.cropLength
        for corner in [(rect.minX, rect.minY, -1.0, -1.0), (rect.maxX, rect.minY, 1.0, -1.0),
                       (rect.minX, rect.maxY, -1.0, 1.0), (rect.maxX, rect.maxY, 1.0, 1.0)] {
            let (x, y, dx, dy) = (corner.0, corner.1, CGFloat(corner.2), CGFloat(corner.3))
            // One line runs out along the top or bottom edge, one along the side.
            path.move(to: CGPoint(x: x + dx * gap, y: y))
            path.addLine(to: CGPoint(x: x + dx * (gap + length), y: y))
            path.move(to: CGPoint(x: x, y: y + dy * gap))
            path.addLine(to: CGPoint(x: x, y: y + dy * (gap + length)))
        }
        return path
    }
}

// The desk under a sheet: a grid of dots that pans and zooms with the sheet, so moving
// the canvas reads as moving the paper across the desk.
struct DeskDots: View {
    // Where the sheet's top left corner is and how far it is zoomed.
    let origin: CGPoint
    let scale: CGFloat

    var body: some View {
        Canvas { context, size in
            var step = ArtboardMetrics.deskDotSpacing * max(scale, 0.01)
            while step < ArtboardMetrics.deskDotSpacing * 0.6 { step *= 2 }
            while step > ArtboardMetrics.deskDotSpacing * 1.8 { step /= 2 }
            let dot = ArtboardMetrics.deskDot
            let startX = origin.x.truncatingRemainder(dividingBy: step) - step
            let startY = origin.y.truncatingRemainder(dividingBy: step) - step
            var dots = Path()
            var y = startY
            while y < size.height + step {
                var x = startX
                while x < size.width + step {
                    dots.addEllipse(in: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot))
                    x += step
                }
                y += step
            }
            context.fill(dots, with: .color(Theme.deskDot))
        }
        .background(Theme.sunken)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// The line above a sheet: its shape, its name and its size on the left. The name rolls
// to the next one when the screen changes.
struct ArtboardTag: View {
    let title: String
    let size: CGSize
    // A seal beside the name for a design that has been handed off and is unchanged since.
    var sealed = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Space.sm) {
            ArtboardGlyph(aspect: size.height > 0 ? size.width / size.height : 0)
                .foregroundStyle(.secondary)
            Text(title)
                .font(Typography.detail.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .motion(Motion.reveal, value: title)
            if size.width > 0, size.height > 0 {
                Text("\(Int(size.width.rounded())) × \(Int(size.height.rounded()))")
                    .font(.mono(Typography.Size.micro))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .opacity : .numericText())
                    .motion(Motion.reveal, value: size)
            }
            if sealed {
                CaseEndingMark(size: ArtboardMetrics.glyphBox, landing: 1)
                    .accessibilityLabel("Approved")
                    .transition(.fadeIn)
            }
        }
        .frame(height: ArtboardMetrics.tagHeight)
        .motion(Motion.pop, value: sealed)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
