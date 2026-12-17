import SwiftUI
import StationCore

// One burst of confetti, thrown up from a point and falling as it fades. It plays once
// when it appears. Leave it out under Reduce Motion.
struct Confetti: View {
    let origin: CGPoint

    private struct Piece: Identifiable {
        let id: Int
        let colour: Color
        let end: CGSize
        let turn: Double
    }

    private static let colours = [Theme.agentClaudeCode, Theme.agentCodex, Theme.agentCopilot, Theme.brand,
                                  Theme.agentKiro, Theme.agentOpenCode]

    @State private var pieces: [Piece] = (0..<40).map { index in
        let angle = -Double.pi / 2 + Double.random(in: -1.25...1.25)
        let reach = Double.random(in: 90...250)
        return Piece(id: index, colour: Confetti.colours[index % Confetti.colours.count],
                     end: CGSize(width: cos(angle) * reach, height: sin(angle) * reach + 170),
                     turn: Double.random(in: -360...360))
    }
    @State private var thrown = false

    var body: some View {
        ZStack {
            ForEach(pieces) { piece in
                RoundedRectangle(cornerRadius: 1)
                    .fill(piece.colour)
                    .frame(width: Space.sm + 1, height: Space.xs)
                    .rotationEffect(.degrees(thrown ? piece.turn : 0))
                    .position(origin)
                    .offset(thrown ? piece.end : .zero)
                    .opacity(thrown ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { withAnimation(Motion.confetti) { thrown = true } }
    }
}
