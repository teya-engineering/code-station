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

// Opens the report a diagnosis in the conversation points to. Set where a case's
// conversation is drawn. Compared by session, so handing a new one down on every redraw
// does not redraw its readers.
struct DiagnosisOpen: Equatable {
    let sessionID: UUID
    let open: () -> Void

    func callAsFunction() { open() }

    static func == (lhs: DiagnosisOpen, rhs: DiagnosisOpen) -> Bool { lhs.sessionID == rhs.sessionID }
}

extension EnvironmentValues {
    @Entry var openDiagnosis: DiagnosisOpen? = nil
}

// The diagnosis in place of the block that carried it: the cause, what the report holds
// and the way to it. It is a pointer and not a second copy, since the whole report, with
// its evidence and next steps, is the Diagnosis step of the case.
struct TranscriptDiagnosisBlock: View, Equatable {
    let segment: MessageSegment

    @Environment(\.openDiagnosis) private var openDiagnosis

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.segment == rhs.segment }

    var body: some View {
        if segment.isOpen {
            EmptyView()
        } else if let diagnosis = TroubleshootDiagnosisSpec.parse(segment.text) {
            let holds = Self.holds(diagnosis)
            VStack(alignment: .leading, spacing: Space.md) {
                Text("DIAGNOSIS").capsText().foregroundStyle(Theme.accent)
                Text(diagnosis.cause)
                    .scaledSerif(Typography.Size.title, .regular)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.lg) {
                        if let holds { parts(holds).fixedSize() }
                        Spacer(minLength: 0)
                        readButton
                    }
                    VStack(alignment: .leading, spacing: Space.md) {
                        if let holds { parts(holds) }
                        readButton
                    }
                }
            }
            .padding(Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Diagnosis")
        } else {
            TranscriptBlockFailure(message: "This diagnosis could not be read.")
        }
    }

    // What the report holds beyond the cause, in one line.
    static func holds(_ diagnosis: TroubleshootDiagnosisSpec) -> String? {
        [
            diagnosis.nextSteps.isEmpty ? nil : counted(diagnosis.nextSteps.count, "next step"),
            diagnosis.ruledOut.isEmpty ? nil : "\(diagnosis.ruledOut.count) ruled out",
            diagnosis.confidence.map { "how sure: \($0.word.lowercased())" },
        ].compactMap { $0 }.joined(separator: ", ").nilIfBlank
    }

    private func parts(_ holds: String) -> some View {
        Text(holds)
            .scaledText(Typography.Size.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    // Left out where there is no report to open, such as a transcript read on its own.
    @ViewBuilder private var readButton: some View {
        if let openDiagnosis {
            ActionButton(title: "Read the diagnosis", tone: .green, height: ControlHeight.sm) {
                openDiagnosis()
            }
        }
    }
}
