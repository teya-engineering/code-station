import SwiftUI

// A stretch of work on a time axis. Short intervals keep their colour even when
// there is no room for the symbol. The full title stays available to VoiceOver.
// Work that failed closes on a red edge, so its end reads apart from one that passed.
struct WorkRibbon: View {
    let title: String
    let icon: String
    let tint: Theme.RailTint
    var selected = false
    var running = false
    var failed = false

    var body: some View {
        let colour = tint.colour ?? tint.ink
        let shape = RoundedRectangle(cornerRadius: Radius.inset)
        ViewThatFits(in: .horizontal) {
            Label(title, systemImage: icon).fixedSize().padding(.horizontal, Space.md)
            Text(title).fixedSize().padding(.horizontal, Space.xs)
            Image(systemName: icon).fixedSize()
            Color.clear
        }
        .font(Typography.label)
        .foregroundStyle(tint.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [tint.ribbonWash, tint.wash],
                           startPoint: .leading, endPoint: .trailing)
                .background(Theme.background)
        }
        .overlay(alignment: .leading) { colour.frame(width: SwarmMetrics.postRail) }
        .overlay(alignment: .trailing) {
            if failed {
                Theme.deletion.frame(width: SwarmMetrics.postRail)
            } else if running {
                Canvas { context, size in
                    let step = Space.sm
                    for y in stride(from: -step, through: size.height, by: step) {
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: y + step))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(path, with: .color(colour), lineWidth: SwarmMetrics.tieLine)
                    }
                }
                .frame(width: Space.md)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(selected ? tint.ink : colour.opacity(0.68),
                                    lineWidth: selected ? Space.xxs : SwarmMetrics.tieLine))
        .motion(Motion.control, value: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(failed ? "\(title), failed" : title)
    }
}
