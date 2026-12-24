import SwiftUI
import StationCore

// How a run ended, at the top of the board: why it is at rest, the answer or the reason in
// the agent's own words, and the one thing to do next. Once the report of a diagnosis has
// been opened it folds to one row, so the board gets its room back.
struct TroubleshootEndingCard: View {
    enum Choice { case main, quiet }

    let ending: TroubleshootEnding
    // Changes each time the card lands in front of the person, which plays it in once.
    // Nil for a card that was already there, such as on a board that was just opened.
    var landing: Int? = nil
    let choose: (Choice) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: Int?

    private var lands: Bool { landing != nil }

    var body: some View {
        if ending.kind == .found, ending.read, let diagnosis = ending.diagnosis {
            CaseEndingRow(label: "Diagnosis", title: diagnosis.cause, hint: "Read the diagnosis") {
                choose(.main)
            }
            .transition(.fadeIn)
        } else {
            CaseEndingCard(tone: ending.tone, label: ending.title) {
                CaseEndingMark(symbol: ending.symbol, tone: ending.tone, landing: landing)
            } content: {
                words
            } actions: {
                ActionButton(title: ending.action.title, tone: .green, height: ControlHeight.xl,
                             icon: ending.action.icon, fills: true) {
                    choose(.main)
                }
                .jumpRing(ring, cornerRadius: Radius.control)
                .arrivesInTurn(4, active: lands)
                if let quiet = ending.quiet {
                    InlineLink(title: quiet.title) { choose(.quiet) }
                        .arrivesInTurn(6, active: lands)
                }
            }
            .task(id: landing) {
                // Last, once the card has been read in. A stop the person just made needs
                // no pointing at.
                guard let landing, !reduceMotion, ending.kind != .stoppedByYou else { return }
                try? await Task.sleep(for: .seconds(Motion.drawDuration + Motion.popDuration + Motion.revealDuration))
                guard !Task.isCancelled else { return }
                ring = landing
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if ending.kind == .found, let diagnosis = ending.diagnosis {
                heading(ending.title, in: Typography.label, tint: ending.tone.ink)
                Text(diagnosis.cause)
                    .font(Typography.display)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: CaseMetrics.endingProse, alignment: .leading)
                    .wipesIn(active: lands, after: Motion.revealDuration)
                    .accessibilityAddTraits(.isHeader)
                foundFacts(diagnosis)
            } else {
                heading(ending.title, in: Typography.title, tint: .primary)
                if let said = ending.said {
                    quote(said)
                } else if let note = ending.note {
                    Text(note)
                        .font(Typography.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: CaseMetrics.endingProse, alignment: .leading)
                        .arrivesInTurn(2, active: lands)
                }
                if ending.kind != .question { leadFacts }
            }
        }
    }

    // The title and, beside it, how long the run took and how much it found. The second
    // drops under the first when the card is too narrow for both.
    private func heading(_ title: String, in font: Font, tint: Color) -> some View {
        let name = Text(title)
            .font(font)
            .foregroundStyle(tint)
            .lineLimit(1)
            .accessibilityAddTraits(ending.kind == .found ? [] : .isHeader)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.lg) {
                name.fixedSize()
                detail.fixedSize()
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                name
                detail
            }
        }
        .arrivesInTurn(0, active: lands)
    }

    // A question counts up how long it has waited.
    @ViewBuilder private var detail: some View {
        if ending.kind == .question, let asked = ending.asked {
            TickingReading(since: asked.at, reading: { since, now in
                ending.detail(waited: TroubleshootClock.elapsed(now.timeIntervalSince(since)))
            }) { detailText($0) }
        } else {
            detailText(ending.detail())
        }
    }

    private func detailText(_ words: String) -> some View {
        Text(words)
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
    }

    // The agent's own words, or the error as it came. A reply stops after three lines,
    // and the whole of it is one click away in the conversation.
    @ViewBuilder
    private func quote(_ said: String) -> some View {
        if ending.kind == .failed {
            Text(said)
                .font(Typography.code)
                .lineLimit(3)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .padding(.horizontal, Space.md)
                .padding(.vertical, Space.xs)
                .surface(Theme.sunken, cornerRadius: Radius.inset, border: Theme.hairline)
                .frame(maxWidth: CaseMetrics.endingProse, alignment: .leading)
                .arrivesInTurn(2, active: lands)
        } else {
            Text(TroubleshootBriefPage.marked(said))
                .font(Typography.body)
                .lineLimit(3)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Space.lg)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(ending.tone.quoteRule)
                        .frame(width: Space.xxs)
                        .padding(.vertical, Space.xxs)
                }
                .frame(maxWidth: CaseMetrics.endingProse, alignment: .leading)
                .arrivesInTurn(2, active: lands)
        }
    }

    // Under a diagnosis: how sure the agent is, what to do first and how much it ruled out.
    private func foundFacts(_ diagnosis: TroubleshootDiagnosisSpec) -> some View {
        FlowRow(spacing: Space.xl, lineSpacing: Space.sm) {
            if let confidence = diagnosis.confidence {
                CaseEndingFact(text: Text("How sure: \(confidence.word.lowercased())")) {
                    SureMeter(level: confidence.rawValue, bar: CaseMetrics.endingSureBar, landing: lands)
                }
                .arrivesInTurn(3, active: lands)
            }
            if let steps = ending.nextSteps {
                CaseEndingFact(text: Text("\(steps.count), first: ")
                               + Text(steps.first).fontWeight(.semibold).foregroundStyle(.primary)) {
                    Image(systemName: "list.bullet")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                }
                .arrivesInTurn(4, active: lands)
            }
            if ending.ruledOut > 0 {
                CaseEndingFact(text: Text("\(ending.ruledOut) ruled out")) {
                    CaseMark(state: .ruledOut)
                }
                .arrivesInTurn(5, active: lands)
            }
        }
    }

    // Under any other ending: how the leads stood when the run stopped.
    @ViewBuilder private var leadFacts: some View {
        let leads = ending.leads
        if !leads.isEmpty {
            FlowRow(spacing: Space.xl, lineSpacing: Space.sm) {
                if leads.supported > 0 {
                    CaseEndingFact(text: Text("\(counted(leads.supported, "lead")) supported")) {
                        CaseMark(state: .settled)
                    }
                    .arrivesInTurn(3, active: lands)
                }
                if leads.open > 0 {
                    CaseEndingFact(text: Text("\(leads.open) still open")) {
                        CaseMark(state: .checking, held: true)
                    }
                    .arrivesInTurn(4, active: lands)
                }
                if leads.ruledOut > 0 {
                    CaseEndingFact(text: Text("\(leads.ruledOut) ruled out")) {
                        CaseMark(state: .ruledOut)
                    }
                    .arrivesInTurn(5, active: lands)
                }
            }
        }
    }
}
