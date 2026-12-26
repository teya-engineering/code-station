import SwiftUI
import StationCore

// The sizes a message board is drawn with, wherever it shows up.
enum BoardMetrics {
    static let glyph = "list.clipboard"

    static let tile: CGFloat = 24
    static let headerTile: CGFloat = 26
    static let emptyTile: CGFloat = 52
    static let rowTile: CGFloat = 20

    static let mark: CGFloat = 20
    static let markStroke: CGFloat = 1.4

    static let peekWidth: CGFloat = 340
    static let plateHeight: CGFloat = 156
    static let figure: CGFloat = Typography.Size.figure
    static let meterWidth: CGFloat = 132
    // Where the usual time sits along the meter, so a job that runs over still has room
    // to show by how much.
    static let usualShare = 0.8

    static let laneLabel: CGFloat = 188
    static let laneHeight: CGFloat = 22
    static let laneGap: CGFloat = Space.xs
    static let rib: CGFloat = 12
    static let axisHeight: CGFloat = 20
    static let track: CGFloat = 4
    static let window: TimeInterval = 3_600
    // Room after "now", so the newest end of the chart is not pressed against the edge.
    static let lead: TimeInterval = 120
    static let tick: TimeInterval = 600

    static let promptHeight: CGFloat = 120
    static let stepperUnit: CGFloat = 28
}

// A message board wherever it is named: its glyph on a tile of the board's own colour.
// A board that belongs to one project wears that project's colour instead, so it reads as
// part of the project.
struct BoardTile: View {
    var side: CGFloat = BoardMetrics.tile
    var tint: Theme.ProjectTint = Theme.boardTint

    private var radius: CGFloat { side * 0.25 }

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(tint.fill)
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(tint.ring))
            .overlay {
                Image(systemName: BoardMetrics.glyph)
                    .font(.system(size: side * 0.5, weight: .medium))
                    .foregroundStyle(tint.ink)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

// A place in a queue: the number in a ring. The first place is filled, because it is the
// one that goes next. Waiting is plain grey on purpose: it is not something wrong.
struct QueueMark: View {
    let place: Int

    private var first: Bool { place == 1 }

    var body: some View {
        Text(verbatim: "\(place)")
            .font(Typography.micro)
            .monospacedDigit()
            .foregroundStyle(first ? AnyShapeStyle(Theme.card) : AnyShapeStyle(.secondary))
            .contentTransition(.numericText(countsDown: true))
            .frame(width: BoardMetrics.mark, height: BoardMetrics.mark)
            .background(Circle().fill(first ? Color.primary : .clear))
            .overlay(Circle().strokeBorder(Color.primary.opacity(first ? 0 : 0.22),
                                           lineWidth: BoardMetrics.markStroke))
            .motion(Motion.control, value: place)
            .accessibilityLabel("\(MessageBoardWords.ordinal(place)) in queue")
    }
}

// A board's state as one small chip: free, paused, in use or stuck, with the time a job
// has been running. Amber is kept for stuck, the one state that wants a look.
struct BoardStateChip: View {
    let standing: MessageBoard.Standing
    // When the job that has run longest started.
    var since: Date?

    private var word: String {
        switch standing {
        case .free: "FREE"
        case .paused: "PAUSED"
        case .inUse: "IN USE"
        case .stuck: "STUCK"
        }
    }

    private var tone: Color {
        switch standing {
        case .free, .paused: Theme.secondaryText
        case .inUse: Theme.dotOnText
        case .stuck: Theme.attentionText
        }
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(word)
            if let since, standing == .inUse || standing == .stuck {
                TickingReading(since: since, reading: { MessageBoardWords.span($1.timeIntervalSince($0)) }) {
                    Text($0).monospacedDigit()
                }
            }
        }
        .font(Typography.caps)
        .kerning(Typography.capsKerning / 2)
        .foregroundStyle(tone)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, Space.sm)
        .frame(height: ControlHeight.xs)
        .background(RoundedRectangle(cornerRadius: Radius.tag).fill(tone.opacity(0.12)))
        .motion(Motion.control, value: standing)
        .accessibilityElement(children: .combine)
    }
}
