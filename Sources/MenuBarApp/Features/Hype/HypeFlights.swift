import SwiftUI

// Where the transcript's receipts and its prompt bubble are on screen, for the moment the
// stage opens and each of them flies to its place on it. Nothing is measured at rest: a
// row only reports where it is while the collector is armed, which is for one pass of
// layout after the seat is clicked.
@MainActor @Observable
final class HypeFlightFrames {
    enum Source: Hashable {
        case call(String)
        case prompt(UUID)
    }

    private(set) var isArmed = false
    @ObservationIgnored private(set) var frames: [Source: CGRect] = [:]

    func arm() {
        frames = [:]
        isArmed = true
    }

    func disarm() {
        isArmed = false
    }

    func report(_ source: Source, _ frame: CGRect) {
        frames[source] = frame
    }
}

private struct HypeFlightSource: ViewModifier {
    let source: HypeFlightFrames.Source

    @Environment(HypeFlightFrames.self) private var frames: HypeFlightFrames?

    func body(content: Content) -> some View {
        content.background {
            if let frames, frames.isArmed {
                GeometryReader { proxy in
                    Color.clear.onAppear {
                        frames.report(source, proxy.frame(in: .named(SecondOpinionAskCard.space)))
                    }
                }
            }
        }
    }
}

extension View {
    // Marks a row of the transcript as something that can fly to the stage.
    func hypeFlightSource(_ source: HypeFlightFrames.Source) -> some View {
        modifier(HypeFlightSource(source: source))
    }
}

// One mark on its way from the transcript to the stage.
struct HypeFlight: Identifiable, Equatable {
    enum Mark: Equatable {
        // A receipt, in the colour of its call, going to its file.
        case call(Theme.CallKind)
        // The prompt bubble going to the plate that keeps it.
        case prompt
    }

    let flight: Flight
    let mark: Mark
    var id: UUID { flight.id }

    // So many marks at once would be a swarm, not a move. The newest calls are the ones
    // in sight at the foot of the transcript.
    static let limit = 12

    // Every flight for the stage opening over `stage`: one for each receipt in sight whose
    // call touched a file on the map, and one for the prompt if its plate is shown.
    // Frames are in the space the stage's own frame is in.
    static func flights(turn: HypeTurn, frames: [HypeFlightFrames.Source: CGRect], stage: CGRect) -> [HypeFlight] {
        guard stage.width > 0, stage.height > 0 else { return [] }
        let showsPlan = stage.width >= StageMetrics.planMinWidth
        let geometry = HypeStage<EmptyView>.geometry(in: stage.size, showsPlan: showsPlan, drawer: false)
        let layout = HypeMapLayout(files: turn.snapshot().files.map(\.path))
        func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -stage.minX, dy: -stage.minY) }
        let inSight = CGRect(origin: .zero, size: stage.size)

        var flights: [HypeFlight] = []
        for event in turn.events.reversed() where event.isCall {
            guard flights.count < limit,
                  let frame = frames[.call(event.id)].map(local), inSight.intersects(frame),
                  let node = (event.file ?? event.touches.first?.path).flatMap({ layout.nodes[$0] }) else { continue }
            let side = Space.lg
            let from = CGRect(x: frame.minX, y: frame.minY + Space.xs, width: side, height: side)
            let at = geometry.point(node)
            let landed = StageMetrics.node * 2
            let to = CGRect(x: at.x - landed / 2, y: at.y - landed / 2, width: landed, height: landed)
            flights.append(HypeFlight(flight: Flight(from: from, to: to), mark: .call(event.kind)))
        }
        if showsPlan, let id = turn.promptID, let frame = frames[.prompt(id)].map(local), inSight.intersects(frame) {
            // The bubble keeps its shape on the way and lands at the plate's width.
            let height = frame.height * StageMetrics.leftColumn / max(frame.width, 1)
            let to = CGRect(x: Space.xxl, y: Space.xxl, width: StageMetrics.leftColumn, height: height)
            flights.append(HypeFlight(flight: Flight(from: frame, to: to, duration: Motion.stageShiftDuration),
                                      mark: .prompt))
        }
        return flights
    }
}

// Draws the flights over the stage as it opens.
struct HypeFlightLayer: View {
    let flights: [HypeFlight]
    let onLanded: (HypeFlight) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(flights) { flight in
                FlightView(flight: flight.flight, onLanded: { onLanded(flight) }) {
                    switch flight.mark {
                    case .call(let kind):
                        Circle().fill(kind.colour)
                    case .prompt:
                        RoundedRectangle(cornerRadius: Radius.floating)
                            .fill(Theme.Stage.asked)
                            .overlay { RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.Stage.rule) }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
