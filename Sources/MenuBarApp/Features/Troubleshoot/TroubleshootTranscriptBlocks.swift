import SwiftUI
import StationCore

// A lead and a diagnosis as the conversation shows them. The board is where they are
// worked with, so here each is a short card in place of the JSON that carried it.

// A lead in place of the block that carried it: its mark, its state and why, on one card.
// The mark holds still, since a reply is a record of how the lead stood when it was said.
struct TranscriptLeadBlock: View, Equatable {
    let segment: MessageSegment

    var body: some View {
        if segment.isOpen {
            EmptyView()
        } else if let lead = TroubleshootLeadSpec.parse(segment.text) {
            let mark: CaseMark.State = switch lead.state {
            case .checking: .checking
            case .supported: .settled
            case .ruledOut: .ruledOut
            }
            HStack(alignment: .top, spacing: Space.md) {
                CaseMark(state: mark, held: true)
                    .padding(.top, Space.xxs)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: Space.sm) {
                        Text("LEAD").capsText().foregroundStyle(.secondary)
                        Text(lead.state.word.uppercased())
                            .capsText()
                            .foregroundStyle(lead.state == .supported ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    }
                    Text(lead.title ?? lead.id)
                        .scaledText(Typography.Size.body, .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    if let why = lead.why {
                        Text(why)
                            .scaledText(Typography.Size.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Lead, \(lead.state.word): \(lead.title ?? lead.id)")
        } else {
            TranscriptBlockFailure(message: "This lead could not be read.")
        }
    }
}

// The diagnosis in place of the block that carried it: the cause and what it leads to. The
// whole report, with its evidence and next steps, is the Diagnosis step of the case.
struct TranscriptDiagnosisBlock: View, Equatable {
    let segment: MessageSegment

    var body: some View {
        if segment.isOpen {
            EmptyView()
        } else if let diagnosis = TroubleshootDiagnosisSpec.parse(segment.text) {
            VStack(alignment: .leading, spacing: Space.md) {
                Text("DIAGNOSIS").capsText().foregroundStyle(Theme.accent)
                Text(diagnosis.cause)
                    .scaledSerif(Typography.Size.title, .regular)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = diagnosis.detail {
                    Text(TroubleshootBriefPage.marked(detail))
                        .scaledText(Typography.Size.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                let parts = [
                    diagnosis.ruledOut.isEmpty ? nil : "\(diagnosis.ruledOut.count) ruled out",
                    diagnosis.nextSteps.isEmpty ? nil : counted(diagnosis.nextSteps.count, "next step"),
                    diagnosis.confidence.map { "how sure: \($0.word.lowercased())" },
                ].compactMap { $0 }
                if !parts.isEmpty {
                    Text(parts.joined(separator: " · "))
                        .scaledText(Typography.Size.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .accessibilityElement(children: .combine)
        } else {
            TranscriptBlockFailure(message: "This diagnosis could not be read.")
        }
    }
}
