import SwiftUI
import StationCore

// A line in the chat that stands for a swarm's handoff and opens in place to show the
// words behind it: the brief the agent drafted, or the report a swarm handed back. The
// person reads the same words the agent was given or wrote.
struct SwarmHandoffLine<Summary: View>: View {
    let title: String
    let date: Date
    // Nil while there is nothing to show yet, such as a brief still being written.
    let text: String?
    let working: Bool
    var textScale: CGFloat = 1
    var reveal = false
    @ViewBuilder let summary: Summary

    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var time: String { date.formatted(date: .omitted, time: .shortened) }

    var body: some View {
        OpeningRow(open: open && text != nil, height: ControlHeight.xl, toggle: toggle) {
            HStack(spacing: Space.md) {
                SwarmMark(colour: RailTool.swarm.mark, side: SwarmMetrics.crewMark)
                Text(title).font(Typography.label).lineLimit(1)
                summary
                Spacer(minLength: Space.sm)
                if working {
                    LoopSpinner(size: Typography.Size.detail)
                        .transition(.fadeIn)
                }
                Text(time).font(Typography.caption).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                if text != nil {
                    DisclosureChevron(expanded: open)
                        .transition(.fadeIn)
                }
            }
            .padding(.horizontal, Space.md)
            .motion(Motion.reveal, value: working)
            .motion(Motion.reveal, value: text != nil)
        } detail: {
            if let text {
                Text(text)
                    .font(.system(size: Typography.Size.body * textScale))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, Space.lg)
            }
        }
        .onChange(of: reveal, initial: true) { _, reveal in
            if reveal, text != nil { open = true }
        }
        .motion(open ? Motion.reveal : Motion.leave, value: open)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func toggle() {
        guard text != nil else { return }
        open.toggle()
    }
}
