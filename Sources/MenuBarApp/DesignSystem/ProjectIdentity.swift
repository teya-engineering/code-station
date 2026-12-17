import AppKit
import SwiftUI
import StationCore

// MARK: - Identity

// A project wherever it is not the subject of the screen: a small square of its colour
// ahead of its name. Square rather than round, so it never reads as a state light.
struct ProjectDot: View {
    let tint: Theme.ProjectTint
    var size: CGFloat = 8

    var body: some View {
        RoundedRectangle(cornerRadius: size / 4)
            .fill(tint.colour)
            .frame(width: size, height: size)
    }
}

// The initial on its tinted tile. Everything about it scales from the side, so the same
// tile serves the 26pt sidebar row and the 36pt workspace lead. Stacked draws a second
// tile peeking out behind, which is what a workspace is: a pile of projects. A ghost back
// draws that second tile as a dashed outline, for a pile that holds nothing yet.
struct ProjectTileView: View {
    let name: String
    let tint: Theme.ProjectTint
    var side: CGFloat = 26
    var dashed = false
    var stacked = false
    var ghostBack = false
    // How far the tile behind peeks out. A tile that wears a `TileRing` pulls it in.
    var stackShift = ProjectTileBack.shift

    private var radius: CGFloat { side * 0.27 }

    var body: some View {
        face
            // The stack rides behind without taking room, so the front tile keeps the
            // place a plain project tile would have and a column of them stays aligned.
            .background(alignment: .center) {
                if stacked {
                    ProjectTileBack(tint: tint, side: side, reach: stackShift, ghost: ghostBack)
                }
            }
            .motion(Motion.control, value: stackShift)
            .motion(Motion.pop, value: ghostBack)
    }

    private var face: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(tint.fill)
            .frame(width: side, height: side)
            .overlay {
                if dashed {
                    RoundedRectangle(cornerRadius: radius)
                        .stroke(tint.colour.opacity(0.65),
                                style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                    Image(systemName: "bolt.fill")
                        .font(.system(size: side * 0.4, weight: .semibold))
                        .foregroundStyle(tint.ink)
                } else {
                    RoundedRectangle(cornerRadius: radius).stroke(tint.ring)
                    Text(String(name.prefix(1)).uppercased())
                        .font(.mono(side * 0.42, .semibold))
                        .foregroundStyle(tint.ink)
                }
            }
    }
}

// The tile underneath a stacked tile, shifted up and to the right. Put it behind any
// front tile of the same side to make a pile, such as a project tucked behind another
// before the two become a workspace. The part it would share with the front tile is cut
// away: both fills are translucent, so left whole it would darken the face instead of
// sitting behind it. A ghost is the same tile as a dashed outline with no fill: the place
// a first member will take.
struct ProjectTileBack: View {
    let tint: Theme.ProjectTint
    var side: CGFloat = 26

    // How far the back tile peeks out, as a share of the side.
    static let shift: CGFloat = 0.15
    // The shorter peek that stays inside a `TileRing`.
    static let ringedShift: CGFloat = 0.075

    var reach = ProjectTileBack.shift
    var ghost = false

    private var radius: CGFloat { side * 0.27 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius)
                .fill(tint.fill.opacity(ghost ? 0 : 1))
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(tint.ring.opacity(ghost ? 0 : 1)))
                .overlay(RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(tint.colour.opacity(ghost ? 0.7 : 0),
                                  style: StrokeStyle(lineWidth: 1.2, dash: [3, 2])))
                .offset(x: side * reach, y: -side * reach)
            RoundedRectangle(cornerRadius: radius)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
        .frame(width: side, height: side)
    }
}

// A ring round a tile that keeps time: a solid arc over a dashed ghost of the same edge.
// The arc starts at the top of the tile and runs clockwise for `share` of the way round,
// so a share that falls drains back toward the top. With no share only the ghost is
// drawn, which marks the tile as one that has a clock without one running. Put it in a
// tile's `.background`: it stands `gap` outside the tile and takes no room. It is its own
// shape, so the tile is never scaled or turned to draw it.
struct TileRing: View {
    static let gap: CGFloat = 3

    var share: Double?
    let colour: Color
    var side: CGFloat = 26
    // Off for a ring that has closed for good, which has nothing left to count.
    var ghost = true
    // Each new value sends two rings out from the edge, for the moment it closes.
    var landing: Int?

    private var edge: TileRingEdge { TileRingEdge(cornerRadius: side * 0.27 + Self.gap) }

    var body: some View {
        ZStack {
            edge.stroke(colour, style: StrokeStyle(lineWidth: 1.25, dash: [2.2, 2.6]))
                .opacity(!ghost ? 0 : share == nil ? 0.85 : 0.34)
            edge.trim(from: 0, to: share ?? 0)
                .stroke(colour, style: StrokeStyle(lineWidth: 1.75, lineCap: .butt))
                .opacity(share == nil ? 0 : 1)
        }
        .frame(width: side + Self.gap * 2, height: side + Self.gap * 2)
        .landingRings(landing, colour: colour, cornerRadius: edge.cornerRadius, reach: 1.7)
        .motion(Motion.draw, value: share)
        .motion(Motion.control, value: colour)
        .motion(Motion.control, value: ghost)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// A rounded square drawn from the middle of its top edge, clockwise, so a trim of it
// starts and ends at twelve o'clock.
private struct TileRingEdge: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        let corners = [CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)]
        for (index, corner) in corners.enumerated() {
            let next = index + 1 < corners.count ? corners[index + 1]
                                                 : CGPoint(x: rect.midX, y: rect.minY)
            path.addArc(tangent1End: corner, tangent2End: next, radius: cornerRadius)
        }
        path.closeSubpath()
        return path
    }
}

// The projects of one session or workspace as a short row of tiles, each tucked under
// the one before, lead first. It says how many there are and whose they are in the room
// of two letters. A tile that joins lands with `Motion.pop`, and `landing` sends rings
// out from the newest one. Past `limit` the rest are left to the count beside it.
struct ProjectLineup: View {
    let names: [String]
    var side: CGFloat = 14
    // The surface the row sits on, drawn round each tile so the overlap reads as a gap.
    var surface: Color = Theme.card
    var limit = 4
    var landing: Int? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = Array(names.prefix(limit))
        HStack(spacing: -side * 0.3) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, name in
                let tint = Theme.projectTint(for: name)
                ProjectTileView(name: name, tint: tint, side: side)
                    .background(RoundedRectangle(cornerRadius: side * 0.27).fill(surface))
                    .padding(1)
                    .background(RoundedRectangle(cornerRadius: side * 0.27 + 1).fill(surface))
                    .landingRings(index == shown.count - 1 ? landing : nil, colour: tint.colour,
                                  cornerRadius: side * 0.27, reach: 2)
                    .zIndex(Double(index))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .motion(Motion.pop, value: shown)
        .fixedSize()
        .accessibilityHidden(true)
    }
}
