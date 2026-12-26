import SwiftUI
import StationCore

// The sizes a message board is drawn with, wherever it shows up.
enum BoardMetrics {
    static let glyph = "list.clipboard"

    static let tile: CGFloat = 24
    static let headerTile: CGFloat = 26
    static let emptyTile: CGFloat = 52
    static let rowTile: CGFloat = 20

    static let markStroke: CGFloat = 1.4

    static let peekWidth: CGFloat = 340
    static let expiryMeter: CGFloat = 132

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

// How much is on a board, as one small chip. A board with messages up is lit, and a
// quiet one is plain grey.
struct BoardCountChip: View {
    let count: Int

    private var tone: Color { count == 0 ? Theme.secondaryText : Theme.dotOnText }

    var body: some View {
        Text(MessageBoardWords.messages(count).uppercased())
            .font(Typography.caps)
            .kerning(Typography.capsKerning / 2)
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(tone)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Space.sm)
            .frame(height: ControlHeight.xs)
            .background(RoundedRectangle(cornerRadius: Radius.tag).fill(tone.opacity(0.12)))
            .motion(Motion.control, value: count)
    }
}

// How long a message has left before it comes down by itself, counting down. A message
// with no time set says so instead.
struct ExpiryReading: View {
    let message: MessageBoard.Message
    var font: Font = Typography.data

    var body: some View {
        if let expiresAt = message.expiresAt {
            HStack(spacing: Space.xs) {
                Text("expires in")
                TickingReading(since: expiresAt, reading: { MessageBoardWords.span($0.timeIntervalSince($1)) }) {
                    Text($0).font(font).monospacedDigit()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MessageBoardWords.expiry(of: message, now: .now))
        } else {
            Text("no expiry")
        }
    }
}
