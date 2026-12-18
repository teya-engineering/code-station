import SwiftUI

// The one thing in a run that waits on the person, said across the full width of the
// pane: who is asking, what for, and the buttons that answer it. It wears the attention
// amber, which nothing else in a run does. The command and the note give way first when
// the pane is narrow, and the question loses its end before a button is pushed off.
struct DecisionStrip<Lead: View, Actions: View>: View {
    let title: String
    let detail: String
    // The command or path the answer is about, in the terminal's own type.
    var code: String? = nil
    // What the answer changes beyond the thing asked.
    var note: String? = nil
    @ViewBuilder let lead: Lead
    @ViewBuilder let actions: Actions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(code: true, note: true)
            row(code: true, note: false)
            row(code: false, note: false)
        }
        .padding(.horizontal, Space.pane)
        .frame(height: DecisionStripMetrics.height)
        .frame(maxWidth: .infinity)
        .background(Theme.attentionWash)
        .background(Theme.card)
        .overlay(alignment: .top) { Hairline(Theme.attentionEdge) }
        .overlay(alignment: .bottom) { Hairline(Theme.attentionEdge) }
        .overlay(alignment: .topLeading) {
            Theme.attention
                .frame(width: DecisionStripMetrics.rail,
                       height: drawn || reduceMotion ? DecisionStripMetrics.height : 0)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .onAppear {
            guard !drawn else { return }
            withAnimation(reduceMotion ? nil : Motion.draw.delay(Motion.leaveDuration)) { drawn = true }
        }
    }

    private func row(code showsCode: Bool, note showsNote: Bool) -> some View {
        HStack(spacing: Space.lg) {
            Image(systemName: "exclamationmark.shield")
                .font(Typography.body)
                .foregroundStyle(Theme.attentionText)
                .frame(width: DecisionStripMetrics.mark, height: DecisionStripMetrics.mark)
                .background(Theme.attentionWash, in: Circle())
                .background {
                    BreathingCircle(colour: Theme.attention, restingScale: 0.6, fullScale: 1,
                                    restingOpacity: 0.5, fullOpacity: 0)
                        .frame(width: DecisionStripMetrics.mark * 1.7, height: DecisionStripMetrics.mark * 1.7)
                }
                .accessibilityHidden(true)
            lead
            Text(title)
                .font(Typography.body.weight(.semibold))
                .foregroundStyle(Theme.attentionText)
                .lineLimit(1)
                .layoutPriority(2)
            Text(detail)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if showsCode, let code {
                Text(code)
                    .font(Typography.data)
                    .foregroundStyle(Theme.terminalText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.xs)
                    .background(Theme.terminal, in: RoundedRectangle(cornerRadius: Radius.inset))
                    .frame(maxWidth: DecisionStripMetrics.code, alignment: .leading)
            }
            Spacer(minLength: 0)
            if showsNote, let note {
                Text(note).font(Typography.detail).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            actions.layoutPriority(3)
        }
    }
}
