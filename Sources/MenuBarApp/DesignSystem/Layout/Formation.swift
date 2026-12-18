import SwiftUI
import StationCore

// MARK: - The swarm mark

// The swarm's glyph as a still drawing: one core dot and three around it, each tied to
// the core by a faint spoke. `RailGlyph` draws the same mark as layers where it has to
// move; this one is plain SwiftUI, so it can sit on a tile that is scaled or flown.
struct SwarmMark: View {
    var colour: Color = Theme.onFill
    var side: CGFloat = RailGlyph.side

    var body: some View {
        ZStack {
            Spokes().stroke(colour.opacity(0.5), style: StrokeStyle(lineWidth: side / 15, lineCap: .round))
            Dots().fill(colour)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private struct Spokes: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / SwarmMarkGrid.side
            var path = Path()
            for place in SwarmMarkGrid.places {
                path.move(to: CGPoint(x: SwarmMarkGrid.centre.x * scale, y: SwarmMarkGrid.centre.y * scale))
                path.addLine(to: CGPoint(x: place.x * scale, y: place.y * scale))
            }
            return path
        }
    }

    private struct Dots: Shape {
        func path(in rect: CGRect) -> Path {
            let scale = rect.width / SwarmMarkGrid.side
            var path = Path()
            func dot(_ point: CGPoint, _ radius: CGFloat) {
                path.addEllipse(in: CGRect(x: (point.x - radius) * scale, y: (point.y - radius) * scale,
                                           width: radius * 2 * scale, height: radius * 2 * scale))
            }
            dot(SwarmMarkGrid.centre, 2.9)
            SwarmMarkGrid.places.forEach { dot($0, 2.05) }
            return path
        }
    }
}

// Laid out on the 20 point grid the rail glyphs are drawn on.
private enum SwarmMarkGrid {
    static let side: CGFloat = 20
    static let centre = CGPoint(x: 10, y: 10)
    static let places = [CGPoint(x: 10, y: 3.4), CGPoint(x: 15.7, y: 13.3), CGPoint(x: 4.3, y: 13.3)]
}

// MARK: - A member's tile

// One member of a team of agents as a plain tile, for a team that is still being picked:
// a tile in its agent's colour, with the member's letters on it and a dot on the corner
// for what it is doing. A team at work is drawn with `Bobblehead`, which takes its role
// and standing from here. The shape carries the role,
// so it never rests on colour: the lead is the large tile with the swarm mark, a worker
// is a square with its letters, and the one that checks the others is round with a tick.
struct MemberTile: View {
    enum Role: Equatable {
        case lead, worker, checker
    }

    enum Standing: Equatable {
        case waiting, working, needsYou, merged
        // Taken off the team. `merged` keeps its tick, since its work stayed.
        case gone(merged: Bool)

        var word: String {
            switch self {
            case .waiting: "Waiting"
            case .working: "Working"
            case .needsYou: "Needs you"
            case .merged, .gone(merged: true): "Merged"
            case .gone(merged: false): "Removed"
            }
        }

        var isGone: Bool {
            if case .gone = self { return true }
            return false
        }
    }

    let colour: Color
    let role: Role
    // The member's name, which the tile shortens to two letters.
    var name = ""
    // Drawn in place of the letters, for a worker that has no name yet.
    var mark: String? = nil
    // Nil draws the tile alone, for a preview of a member that does not exist yet.
    var standing: Standing? = nil
    var side: CGFloat? = nil
    // What the tile sits on, which the dot's ring is cut from.
    var surface: Color = Theme.card
    // How far behind the shared beat a working tile breathes, so a row of them breathes
    // in a wave.
    var breathDelay: TimeInterval = 0

    private var edge: CGFloat { side ?? (role == .lead ? SwarmMetrics.leadTile : SwarmMetrics.tile) }
    private var gone: Bool { standing?.isGone == true }
    // A tile smaller than a member's own takes the size of a session's light for its dot.
    private var dotSize: CGFloat { edge < SwarmMetrics.tile ? SwarmMetrics.stateDot : SwarmMetrics.tileDot }

    static func monogram(of name: String) -> String {
        String(name.filter(\.isLetter).prefix(2)).uppercased()
    }

    // A tile inside another surface takes a smaller corner than the one around it.
    static func shape(for role: Role, side: CGFloat) -> AnyShape {
        switch role {
        case .checker: AnyShape(Circle())
        case .lead where side > SwarmMetrics.tile: AnyShape(RoundedRectangle(cornerRadius: Radius.card))
        case .lead, .worker:
            AnyShape(RoundedRectangle(cornerRadius: side >= SwarmMetrics.tile ? Radius.control : Radius.inset))
        }
    }

    // A working tile breathes, so the team can be read at a glance from any page. The
    // dot sits outside the breath and stays solid, so the state never fades out of sight.
    var body: some View {
        Breathing(active: standing == .working, delay: breathDelay) {
            Self.shape(for: role, side: edge)
                .fill(colour)
                .frame(width: edge, height: edge)
                .overlay { face }
        }
        .saturation(gone ? 0.25 : 1)
        .opacity(gone ? 0.5 : 1)
        .overlay(alignment: .bottomTrailing) { dot }
        .motion(Motion.reveal, value: standing)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        switch role {
        case .lead:
            SwarmMark(side: edge * 0.5)
        case .checker:
            Image(systemName: "checkmark")
                .font(.system(size: edge * 0.4, weight: .bold))
                .foregroundStyle(Theme.onFill)
        case .worker:
            Text(mark ?? Self.monogram(of: name))
                .font(.mono(edge * 0.36, .semibold))
                .foregroundStyle(Theme.onFill)
        }
    }

    @ViewBuilder private var dot: some View {
        if let standing {
            let offset = Space.xs - 1
            switch standing {
            case .merged, .gone(merged: true):
                Circle()
                    .fill(Theme.accentFill)
                    .frame(width: SwarmMetrics.tileTick, height: SwarmMetrics.tileTick)
                    .overlay {
                        Image(systemName: "checkmark")
                            .font(.system(size: SwarmMetrics.tileTick * 0.5, weight: .heavy))
                            .foregroundStyle(Theme.onFill)
                    }
                    .background(Circle().fill(surface).padding(-Space.xxs))
                    .offset(x: offset + 2, y: offset + 2)
                    .transition(.opacity)
            case .gone(merged: false):
                EmptyView()
            case .waiting, .working, .needsYou:
                let size = dotSize + (standing == .needsYou ? Space.xxs : 0)
                Circle()
                    .fill(standing == .working ? Theme.dotOn : standing == .needsYou ? Theme.attention : Theme.dotOff)
                    .frame(width: size, height: size)
                    .background(Circle().fill(surface).padding(-Space.xxs))
                    .background {
                        if standing == .working {
                            PulsingDot(size: dotSize)
                        }
                    }
                    .offset(x: offset, y: offset)
            }
        }
    }
}

// The ring round a tile that is picked or open, in the accent, a gap away from the tile.
// Lay it over the tile.
struct MemberPick: View {
    let role: MemberTile.Role
    let side: CGFloat

    var body: some View {
        MemberTile.shape(for: role, side: side + Space.sm)
            .stroke(Theme.accent, lineWidth: 2)
            .padding(-Space.xs + 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// A post on its way from one member to others, for a strip of tiles to show along its
// wire.
struct FormationPulse: Equatable {
    let id: Int
    let from: String
    let to: [String]
}
