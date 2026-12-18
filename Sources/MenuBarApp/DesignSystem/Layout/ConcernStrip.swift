import SwiftUI
import StationCore

// MARK: - Concerns

// How much a concern asks of the person. Something that went wrong reads as a warning.
// Something that only waits for a look or a choice reads as attention. The two never
// share a colour, so a failure is not lost among things that are merely undecided.
enum ConcernTone: Equatable {
    case failed
    case choice

    // Words and marks, on the wash or on a plain card.
    var ink: Color {
        switch self {
        case .failed: Theme.warningText
        case .choice: Theme.attentionText
        }
    }

    var wash: Color {
        switch self {
        case .failed: Theme.warningBackground
        case .choice: Theme.attentionWash
        }
    }

    var edge: Color {
        switch self {
        case .failed: Theme.warningEdge
        case .choice: Theme.attentionEdge
        }
    }
}

// The reason a thing needs a look, as a few words beside its name. The words carry the
// meaning, so the tone is never the only signal.
struct ReasonBadge: View {
    let text: String
    let tone: ConcernTone

    var body: some View {
        Text(text)
            .font(Typography.micro)
            .foregroundStyle(tone.ink)
            .lineLimit(1)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xxs)
            .background(tone.wash, in: RoundedRectangle(cornerRadius: Radius.tag))
            .fixedSize()
            .contentTransition(.opacity)
            .accessibilityLabel(text)
    }
}

// A strip pinned over a long list, saying how many of its items need a look and naming
// each one with its reason. A chip takes the person to its item. The strip stays put
// while the list scrolls, so trouble far down the list is seen without scrolling.
struct ConcernStrip: View {
    enum Status: Equatable {
        // Still finding out. The words say how far along it is.
        case working(String)
        // Nothing needs a look.
        case clear(String)
        case flagged(count: Int, of: Int)
    }

    struct Chip: Identifiable, Equatable {
        let id: UUID
        let name: String
        let reason: String
        let tone: ConcernTone
    }

    let status: Status
    var chips: [Chip] = []
    let show: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A failure outranks a choice, so one failed item turns the whole count red.
    private var tone: ConcernTone {
        chips.contains { $0.tone == .failed } ? .failed : .choice
    }

    // The status as one sentence, for assistive tech.
    private var summary: String {
        switch status {
        case .working(let text), .clear(let text): text
        case .flagged(let count, let total):
            total == 1 ? "Needs a look" : "\(count) of \(total) \(count == 1 ? "needs" : "need") a look"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            reading
                .frame(minHeight: ControlHeight.sm)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
            if !chips.isEmpty {
                FlowRow(spacing: Space.sm) {
                    ForEach(chips) { chip in
                        ConcernChip(chip: chip) { show(chip.id) }
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Space.pane)
        .padding(.vertical, Space.lg)
        .frame(maxWidth: .infinity, minHeight: Theme.subHeaderHeight, alignment: .leading)
        .background(Theme.card)
        .overlay(alignment: .bottom) { Hairline() }
        .motion(Motion.reveal, value: chips)
        .motion(Motion.reveal, value: status)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project checks")
        // A count that changes is said aloud. Progress is left out, since it ticks.
        .onChange(of: summary) {
            if case .working = status { return }
            AccessibilityNotification.Announcement(summary).post()
        }
    }

    @ViewBuilder private var reading: some View {
        switch status {
        case .working(let text):
            HStack(spacing: Space.md) {
                LoopSpinner(size: Typography.Size.detail)
                Text(text)
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .fixedSize()
        case .clear(let text):
            HStack(spacing: Space.md) {
                Image(systemName: "checkmark.circle.fill")
                Text(text)
            }
            .font(Typography.body)
            .foregroundStyle(Theme.addition)
            .fixedSize()
        case .flagged(let count, let total):
            HStack(spacing: Space.md) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(Typography.body)
                    .foregroundStyle(tone.ink)
                if total == 1 {
                    Text("Needs a look").font(Typography.body.weight(.semibold))
                } else {
                    HStack(spacing: Space.xs) {
                        Text("\(count) of \(total)")
                            .font(Typography.body.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(count == 1 ? "needs a look" : "need a look")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .fixedSize()
        }
    }
}

private struct ConcernChip: View {
    let chip: ConcernStrip.Chip
    let show: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        Button(action: show) {
            HStack(spacing: Space.sm) {
                ProjectDot(tint: Theme.projectTint(for: chip.name))
                Text(chip.name)
                    .font(Typography.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(chip.reason)
                    .font(Typography.caption)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
            .foregroundStyle(chip.tone.ink)
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.sm)
            .background(chip.tone.wash, in: Capsule())
            .overlay(Capsule().stroke(chip.tone.edge))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(FocusRingStroke(focused: focused, cornerRadius: ControlHeight.sm / 2))
        .hoverLift()
        .accessibilityLabel("Show \(chip.name): \(chip.reason)")
    }
}
