import SwiftUI
import StationCore

// One stretch of time on an hour chart: a job that ran, one that failed, or a wait.
struct HourSpan: Identifiable {
    enum Kind { case ran, failed, waited }

    let id: String
    // What the span belongs to, shared by a wait and the run that followed it, so
    // pointing at one can light the rows that tell the same story.
    var key: UUID?
    let from: Date
    // Nil while it is still going, which draws it up to now.
    var to: Date?
    var kind: Kind = .ran
    var tint: Theme.ProjectTint = Theme.boardTint
    var tip: String = ""
}

// The stretch of time an hour chart covers, and where a moment falls along it.
struct HourWindow: Equatable {
    let now: Date

    var start: Date { now.addingTimeInterval(-BoardMetrics.window) }
    var end: Date { now.addingTimeInterval(BoardMetrics.lead) }

    func share(_ date: Date) -> CGFloat {
        let span = end.timeIntervalSince(start)
        return CGFloat(min(1, max(0, date.timeIntervalSince(start) / span)))
    }

    // Round ten-minute marks, so the axis reads as a clock rather than as offsets.
    var ticks: [Date] {
        let first = (start.timeIntervalSinceReferenceDate / BoardMetrics.tick).rounded(.up) * BoardMetrics.tick
        return stride(from: first, to: now.timeIntervalSinceReferenceDate, by: BoardMetrics.tick)
            .map(Date.init(timeIntervalSinceReferenceDate:))
    }
}

// One session's row on the hour chart.
struct HourLane: Identifiable {
    let id: UUID
    let name: String
    let spans: [HourSpan]
}

// The last hour of a queue, one lane for each session that used it: a solid bar while
// its job ran, a pale one while it waited. Pointing at a bar dims the others and hands
// its key back, so a list beside the chart can light the matching rows.
struct HourLanes<Label: View>: View {
    let lanes: [HourLane]
    let window: HourWindow
    @Binding var lit: UUID?
    let onOpen: (UUID) -> Void
    @ViewBuilder let label: (HourLane) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        VStack(spacing: BoardMetrics.laneGap) {
            ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                HStack(spacing: 0) {
                    Button { onOpen(lane.id) } label: {
                        label(lane)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverFill(cornerRadius: Radius.inset)
                    .frame(width: BoardMetrics.laneLabel, alignment: .leading)
                    .accessibilityLabel("Open \(lane.name)")
                    track(lane)
                }
                .frame(height: BoardMetrics.laneHeight)
                .arrivesInTurn(index)
            }
            axis
        }
        .background(alignment: .leading) { grid }
        .overlay(alignment: .leading) { nowLine }
        .onAppear { drawn = true }
    }

    private func track(_ lane: HourLane) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                ForEach(lane.spans) { span in
                    bar(span, width: proxy.size.width)
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
    }

    private func bar(_ span: HourSpan, width: CGFloat) -> some View {
        let from = window.share(span.from) * width
        let to = window.share(span.to ?? window.now) * width
        let dimmed = lit != nil && lit != span.key
        return RoundedRectangle(cornerRadius: Radius.tag / 2)
            .fill(fill(span))
            // The bar draws itself out from where it started, the first time it shows. Its
            // width grows rather than its scale, since the tooltip on it is drawn by AppKit.
            .frame(width: drawn || reduceMotion ? max(to - from, Space.xxs) : Space.xxs,
                   height: span.kind == .waited ? BoardMetrics.track : BoardMetrics.rib)
            .offset(x: from)
            .opacity(dimmed ? 0.3 : 1)
            .contentShape(Rectangle().inset(by: -Space.xs))
            .onPointerHover { inside in
                guard span.kind != .waited else { return }
                lit = inside ? span.key : (lit == span.key ? nil : lit)
            }
            .appTooltip(span.tip.isEmpty ? nil : span.tip)
            .accessibilityElement()
            .accessibilityLabel(span.tip)
            .motion(Motion.draw, value: drawn)
            .motion(Motion.hover, value: dimmed)
            .motion(Motion.draw, value: to)
    }

    private func fill(_ span: HourSpan) -> Color {
        switch span.kind {
        case .ran: span.tint.colour
        case .failed: Theme.deletion
        case .waited: span.tint.colour.opacity(0.3)
        }
    }

    private var grid: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - BoardMetrics.laneLabel
            ForEach(window.ticks, id: \.self) { tick in
                Rectangle()
                    .fill(Theme.chartGrid)
                    .frame(width: 1)
                    .padding(.bottom, BoardMetrics.axisHeight)
                    .offset(x: BoardMetrics.laneLabel + window.share(tick) * width)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var nowLine: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - BoardMetrics.laneLabel
            Rectangle()
                .fill(Theme.dotOn)
                .frame(width: 1)
                .padding(.bottom, BoardMetrics.axisHeight)
                .overlay(alignment: .bottom) {
                    Text("NOW")
                        .capsText()
                        .foregroundStyle(Theme.dotOnText)
                        .fixedSize()
                        .frame(height: BoardMetrics.axisHeight)
                }
                .offset(x: BoardMetrics.laneLabel + window.share(window.now) * width)
                .motion(Motion.draw, value: window.now)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var axis: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - BoardMetrics.laneLabel
            ForEach(window.ticks, id: \.self) { tick in
                // The newest mark gives way to the NOW label when the two would touch.
                if window.now.timeIntervalSince(tick) > BoardMetrics.tick / 3 {
                    Text(tick, format: .dateTime.hour().minute())
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .offset(x: BoardMetrics.laneLabel + window.share(tick) * width + Space.xs)
                }
            }
        }
        .frame(height: BoardMetrics.axisHeight)
        .accessibilityHidden(true)
    }
}

// The same hour as one thin track: every job end to end, for a place too small for
// lanes, such as the sidebar.
struct HourTrack: View {
    let spans: [HourSpan]
    let window: HourWindow

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.chartGrid)
                ForEach(spans.filter { $0.kind != .waited }) { span in
                    let from = window.share(span.from) * width
                    let to = window.share(span.to ?? window.now) * width
                    Capsule()
                        .fill(span.kind == .failed ? Theme.deletion : span.tint.colour)
                        .frame(width: max(to - from, Space.xxs))
                        .offset(x: from)
                }
                Rectangle()
                    .fill(Color.primary.opacity(0.5))
                    .frame(width: 1, height: BoardMetrics.track + Space.xs)
                    .offset(x: window.share(window.now) * width)
            }
        }
        .frame(height: BoardMetrics.track)
        .accessibilityHidden(true)
    }
}
