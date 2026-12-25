import SwiftUI
import StationCore

// A whole number typed or stepped, held to a range, with its unit beside it. Anything the
// person sets as a count, such as days or lines, uses this one field.
struct NumberField: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    // The unit after the number, singular then plural.
    let unit: (one: String, many: String)
    // Wide enough for the longest number the range allows.
    var width: CGFloat = NumberFieldMetrics.compactWidth
    let accessibilityLabel: String
    var validatesEntry = false
    var onValidityChange: (Bool) -> Void = { _ in }
    // A mark before the number, such as "+" for a count added to another one.
    var prefix: String? = nil
    // Leaving the field with text that cannot be saved puts the saved number back,
    // instead of keeping the text and its correction on screen.
    var revertsOnBlur = false
    // A count that ends in a deletion: the field sits on the warning wash, with its
    // mark and unit in the warning colour.
    var warns = false
    // Off where the row must keep its height and the screen says the correction
    // somewhere else, such as a footer.
    var inlineCorrection = true

    @State private var draft: String?
    @FocusState private var focused: Bool

    static func validNumber(_ text: String, in range: ClosedRange<Int>) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(text), range.contains(value) else { return nil }
        return value
    }

    private var displayedValue: Int? {
        guard validatesEntry, let draft else { return value }
        return Self.validNumber(draft, in: range)
    }

    private var invalid: Bool { displayedValue == nil }

    private var correction: String {
        "Use \(range.lowerBound.formatted()) to \(range.upperBound.formatted()) whole \(unit.many)."
    }

    private func stepLabel(_ direction: String) -> String {
        "\(accessibilityLabel): \(step == 1 ? "one" : step.formatted()) \(direction) \(step == 1 ? unit.one : unit.many)"
    }

    private func commit() {
        guard draft != nil, let typed = displayedValue else { return }
        value = typed
        draft = nil
    }

    private func leave() {
        commit()
        if revertsOnBlur { draft = nil }
    }

    private func stepBy(_ steps: Int) {
        guard let current = displayedValue else { return }
        let next = resolved(current + steps * step)
        guard next != current else { return }
        draft = nil
        value = next
    }

    private var entry: some View {
        typedEntry.onKeyPress(keys: [.upArrow, .downArrow]) { press in
            stepBy(press.key == .upArrow ? 1 : -1)
            return .handled
        }
    }

    @ViewBuilder private var typedEntry: some View {
        if validatesEntry {
            TextField(unit.many.capitalized,
                      text: Binding(get: { draft ?? String(value) }, set: { draft = $0 }))
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, active in if !active { leave() } }
                .onKeyPress(.escape) {
                    draft = nil
                    focused = false
                    return .handled
                }
                .onChange(of: value) { _, _ in draft = nil }
                .accessibilityHint(invalid ? correction : "Enter a whole number from \(range.lowerBound) to \(range.upperBound).")
        } else {
            TextField(unit.many.capitalized, value: clamped, format: .number)
        }
    }

    private func resolved(_ candidate: Int) -> Int {
        min(max(candidate, range.lowerBound), range.upperBound)
    }

    private var wash: Color {
        invalid || warns ? Theme.warningBackground : .clear
    }

    private var clamped: Binding<Int> {
        Binding(
            get: { value },
            // The text field also commits when it loses focus, with nothing typed.
            set: { candidate in
                let next = resolved(candidate)
                if next != value { value = next }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                if let prefix {
                    Text(prefix)
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(warns ? Theme.warningText : .secondary)
                        .accessibilityHidden(true)
                }
                entry
                    .textFieldStyle(.plain)
                    .font(Typography.body.weight(.semibold))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: width)
                    .accessibilityLabel(accessibilityLabel)
                // The longer unit holds the room, so the field keeps its width when the
                // count passes one.
                Text(unit.many)
                    .hidden()
                    .overlay(alignment: .leading) {
                        Text(value == 1 ? unit.one : unit.many)
                            .foregroundStyle(warns ? Theme.warningText : .secondary)
                            .fixedSize()
                    }
                    .font(Typography.body.weight(.medium))
                    .fixedSize()
                VStack(spacing: 0) {
                    NumberStepButton(icon: "chevron.up", label: stepLabel("more"),
                                     enabled: displayedValue.map { $0 < range.upperBound } ?? false) { stepBy(1) }
                    NumberStepButton(icon: "chevron.down", label: stepLabel(step == 1 ? "less" : "fewer"),
                                     enabled: displayedValue.map { $0 > range.lowerBound } ?? false) { stepBy(-1) }
                }
            }
            .padding(.leading, Space.md)
            .padding(.trailing, Space.xs)
            .frame(height: ControlHeight.lg)
            .fieldSurface(cornerRadius: Radius.card)
            .background(wash, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay {
                if invalid {
                    RoundedRectangle(cornerRadius: Radius.card).stroke(Theme.deletion)
                } else {
                    if warns {
                        RoundedRectangle(cornerRadius: Radius.card).stroke(Theme.warningText.opacity(0.35))
                    }
                    FocusRingStroke(focused: focused, cornerRadius: Radius.card)
                }
            }
            if invalid && inlineCorrection {
                Text(correction)
                    .font(Typography.micro)
                    .foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .motion(Motion.control, value: invalid)
        .onChange(of: invalid) { _, invalid in
            onValidityChange(!invalid)
            if invalid { AccessibilityNotification.Announcement("\(accessibilityLabel). \(correction)").post() }
        }
    }
}

// A count of days, held to a range. Old session cleanup, the new workspace sheet and
// Stats all ask in days, so they share one field.
struct DayField: View {
    @Binding var days: Int
    var range = OldSessions.dayRange
    var accessibilityLabel = "Old session age in days"
    var validatesEntry = false
    var onValidityChange: (Bool) -> Void = { _ in }
    var prefix: String? = nil
    var width: CGFloat = NumberFieldMetrics.compactWidth
    var revertsOnBlur = false
    var warns = false
    var inlineCorrection = true

    static func validDays(_ text: String, in range: ClosedRange<Int>) -> Int? {
        NumberField.validNumber(text, in: range)
    }

    var body: some View {
        NumberField(value: $days, range: range, unit: (one: "day", many: "days"),
                    width: width, accessibilityLabel: accessibilityLabel, validatesEntry: validatesEntry,
                    onValidityChange: onValidityChange, prefix: prefix,
                    revertsOnBlur: revertsOnBlur, warns: warns, inlineCorrection: inlineCorrection)
    }
}

private struct NumberStepButton: View {
    let icon: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false
    @State private var clicks = 0
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            clicks += 1
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(hovering && enabled ? Theme.accent : .secondary)
                .actOut(icon, trigger: clicks)
                .frame(width: 20, height: 13)
                .background(hovering && enabled ? Theme.accent.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: Radius.tag))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .onPointerHover { hovering = $0 }
        .hoverLift(hovering, amount: Motion.smallLift)
        .motion(Motion.hover, value: hovering)
        .motion(Motion.control, value: enabled)
        .accessibilityLabel(label)
        .focused($focused)
        .overlay { FocusRingStroke(focused: focused, cornerRadius: Radius.tag) }
    }
}
