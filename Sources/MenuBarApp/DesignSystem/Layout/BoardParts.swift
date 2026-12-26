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
    // The thin bar along the bottom of a message plate, and how close to its end a
    // message is when the bar turns amber.
    static let expiryBar: CGFloat = 2
    static let lastStretch: TimeInterval = 60

    // A board's row on the Message boards page: the tile, the column that names the
    // board, the column that draws its last hour, and the seal of a quiet board.
    static let listTile: CGFloat = 30
    static let listName: CGFloat = 228
    static let listDay: CGFloat = 216
    // As wide as the switch, the menu and the chevron, so the columns of every row line up.
    static let listEnd: CGFloat = 100
    static let listSeal: CGFloat = ControlHeight.md
    // Under these widths the row drops its last hour, and then sets the message under
    // the name.
    static let listDropsDay: CGFloat = 860
    static let listStacks: CGFloat = 620
    static let stepMark: CGFloat = 26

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
    // Set in the message's last minute, which turns the clock amber.
    var warns = false

    var body: some View {
        if let expiresAt = message.expiresAt {
            HStack(spacing: Space.xs) {
                Text("expires in")
                TickingReading(since: expiresAt, reading: { MessageBoardWords.span($0.timeIntervalSince($1)) }) {
                    Text($0).font(font).monospacedDigit()
                        .foregroundStyle(warns ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.primary))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MessageBoardWords.expiry(of: message, now: .now))
        } else {
            Text("no expiry")
        }
    }
}

// How much of a message's time is left, as a thin bar along the bottom of its plate. It
// draws up to what is left when it first shows, moves each time `now` is read again, and
// turns amber in the last minute. A message with no expiry draws nothing.
struct ExpiryBar: View {
    let message: MessageBoard.Message
    let now: Date
    var tint: Theme.ProjectTint = Theme.boardTint

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        if let share = message.shareLeft(now: now) {
            let low = (message.timeLeft(now: now) ?? 0) < BoardMetrics.lastStretch
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(tint.colour.opacity(0.12))
                    Rectangle()
                        .fill(low ? Theme.attention : tint.colour.opacity(0.62))
                        .frame(width: drawn || reduceMotion ? proxy.size.width * share : 0)
                }
            }
            .frame(height: BoardMetrics.expiryBar)
            .motion(Motion.draw, value: drawn)
            .motion(Motion.draw, value: now)
            .motion(Motion.control, value: low)
            .onAppear { drawn = true }
            .accessibilityHidden(true)
        }
    }
}
