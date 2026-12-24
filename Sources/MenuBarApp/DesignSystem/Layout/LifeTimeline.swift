import SwiftUI
import StationCore

enum LifeTimelineMetrics {
    // The share of the track given to the time in use, which has no length of its own.
    static let inUseShare: CGFloat = 0.28
    static let track: CGFloat = 4
    static let marker: CGFloat = 9
    static let height: CGFloat = 30
}

// The life of something that removes itself once it sits empty: a solid stretch while it
// is in use, a dotted one for the empty wait, and a mark where it is removed, with NOW on
// the track. The words under the card say the same, so assistive tech skips this.
struct LifeTimeline: View {
    // How the wait reads under its stretch, such as "empty for 7 days".
    let waitLabel: String
    // How much of the wait has gone, from 0 to 1. Zero while it is still in use.
    let spent: Double
    var warns = false

    var body: some View {
        let ink = warns ? Theme.attention : Theme.workspaceTint.ink
        VStack(alignment: .leading, spacing: Space.xs) {
            GeometryReader { geometry in
                let end = geometry.size.width - LifeTimelineMetrics.marker * 2
                let start = end * LifeTimelineMetrics.inUseShare
                let now = start + (end - start) * min(1, max(0, spent))
                let midY = geometry.size.height - LifeTimelineMetrics.marker
                ZStack(alignment: .topLeading) {
                    WaitTrack(from: start, to: end, y: midY)
                        .stroke(ink.opacity(0.4),
                                style: StrokeStyle(lineWidth: LifeTimelineMetrics.track,
                                                   lineCap: .round,
                                                   dash: [LifeTimelineMetrics.track / 2,
                                                          LifeTimelineMetrics.track]))
                    Capsule()
                        .fill(ink)
                        .frame(width: max(LifeTimelineMetrics.track, now),
                               height: LifeTimelineMetrics.track)
                        .offset(y: midY - LifeTimelineMetrics.track / 2)
                    Image(systemName: "xmark.circle")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: LifeTimelineMetrics.marker * 2, height: LifeTimelineMetrics.marker * 2)
                        .offset(x: end, y: midY - LifeTimelineMetrics.marker)
                    Text("NOW")
                        .capsText()
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .frame(width: LifeTimelineMetrics.height * 2)
                        .offset(x: now - LifeTimelineMetrics.height, y: 0)
                    Circle()
                        .fill(Color.primary)
                        .frame(width: LifeTimelineMetrics.marker, height: LifeTimelineMetrics.marker)
                        .overlay(Circle().stroke(Theme.card, lineWidth: Space.xxs))
                        .offset(x: now - LifeTimelineMetrics.marker / 2,
                                y: midY - LifeTimelineMetrics.marker / 2)
                }
            }
            .frame(height: LifeTimelineMetrics.height)
            .motion(Motion.draw, value: spent)
            .motion(Motion.control, value: warns)

            HStack(spacing: Space.md) {
                Text("in use")
                Spacer(minLength: Space.md)
                Text(waitLabel)
                    .contentTransition(.numericText())
                Spacer(minLength: Space.md)
                Text("removed")
            }
            .font(Typography.data)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .accessibilityHidden(true)
    }
}

private struct WaitTrack: Shape {
    let from: CGFloat
    let to: CGFloat
    let y: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: from, y: y))
            path.addLine(to: CGPoint(x: to, y: y))
        }
    }
}
