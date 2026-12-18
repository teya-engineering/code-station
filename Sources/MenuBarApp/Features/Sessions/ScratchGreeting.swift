import SwiftUI
import StationCore

// What a session with no project shows before its first message: the person and the
// agent, what the session can do, and a few prompts to start from. Picking one puts it in
// the message box and sends nothing.
struct ScratchGreeting: View {
    let agent: AgentKind
    let pick: (String) -> Void

    static let starters = [
        "Why did checkout latency jump at 14:00 yesterday? Check the dashboards.",
        "Turn my notes from the incident review into a short ADR draft.",
        "Write a throwaway script that replays 500 webhook payloads against localhost."
    ]

    var body: some View {
        VStack(spacing: Space.lg) {
            AgentPair(agentName: agent.title, agentColour: agent.tint, framed: false)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: ScratchMetrics.pairWidth)

            Text("Just you and the agent")
                .font(Typography.display)
            Text("No project here. This session works in a folder of its own, with your MCP servers and skills. Ask a question, try something out, or throw it all away after.")
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: Space.sm) {
                ForEach(Array(Self.starters.enumerated()), id: \.offset) { index, starter in
                    StarterRow(text: starter) { pick(starter) }
                        .arrivesInTurn(index)
                }
            }
            .padding(.top, Space.md)
        }
        .frame(maxWidth: ScratchMetrics.greetingWidth)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xxxl)
    }
}

private struct StarterRow: View {
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.lg) {
                Text(text)
                    .font(Typography.body)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .font(Typography.label)
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .cardSurface(cornerRadius: Radius.control)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(.plain)
        .hoverLift(amount: Motion.smallLift)
        .accessibilityHint("Puts this in the message box. Nothing is sent.")
    }
}
