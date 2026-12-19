import SwiftUI
import StationCore

// The pieces the Settings sheet is built from, where the app-wide defaults live. A
// session's own overrides are picked on its composer bar instead; its Usage pane still
// borrows ChoiceBlock for the heading.

// A titled group of settings. The rule lets the small label hold a full-width section
// without adding another large heading to an already dense pane.
struct ChoiceBlock<Content: View>: View {
    let title: String
    let note: String?
    let badge: String?
    @ViewBuilder let content: Content

    init(_ title: String, note: String? = nil, badge: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.badge = badge
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Text(title)
                    .font(Typography.caps)
                    .kerning(1.1)
                    .foregroundStyle(.secondary)
                if let badge {
                    Text(badge)
                        .font(Typography.micro)
                        .kerning(0.6)
                        .foregroundStyle(Theme.secret)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xxs)
                        .background(RoundedRectangle(cornerRadius: Radius.inset).fill(Theme.secret.opacity(0.12)))
                }
                Rectangle()
                    .fill(Theme.settingsHairline)
                    .frame(height: 1)
            }
            if let note {
                Text(note)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -2)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// A settings group owns one card. Rows inside it use SettingsRowDivider instead of
// drawing separate rounded rectangles, so the group reads as one decision area.
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.settingsBorder))
    }
}

struct SettingsRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.settingsHairline)
            .frame(height: 1)
            .padding(.horizontal, Space.lg)
    }
}

// A row that turns one thing on or off. The copy claims the whole width the card gives
// it, so the switch sits at the trailing edge whether the sentence under the title wraps
// or not, and switches line up down a card however long the copy runs.
struct SettingsToggleRow: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool
    var warns = false

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>, warns: Bool = false) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
        self.warns = warns
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .font(Typography.body.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(.appSwitch(warns: warns))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// One choice out of a list, with the sentence that says what picking it does. The whole
// row is the target: a radio button on its own is a small thing to hit.
struct OptionRow: View {
    let title: String
    let detail: String?
    let selected: Bool
    var warning = false
    let choose: () -> Void

    private var selectionColour: Color { warning ? Theme.deletion : Theme.accent }

    private var selectedBackground: Color {
        warning ? Theme.deletion.opacity(0.07) : Theme.field
    }

    @State private var hovering = false
    // A row that cannot be picked is dimmed and does not answer the pointer, the way a
    // bar pill is.
    @Environment(\.isEnabled) private var isEnabled

    private var background: Color {
        if selected { return selectedBackground }
        return hovering && isEnabled ? Theme.field.opacity(0.5) : .clear
    }

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.md) {
                // The mark is drawn rather than swapped between two symbols, so choosing
                // an option swells its dot instead of cutting one glyph for another.
                ZStack {
                    Circle()
                        .stroke(selected ? selectionColour : Color.secondary, lineWidth: 1.4)
                        .frame(width: 12.5, height: 12.5)
                    Circle()
                        .fill(selectionColour)
                        .frame(width: 6.5, height: 6.5)
                        .scaleEffect(selected ? 1 : 0.1)
                        .opacity(selected ? 1 : 0)
                }
                .frame(width: 15, height: 15)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: Space.sm) {
                        Text(title).font(Typography.body.weight(.medium))
                        if warning {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(Typography.micro)
                        }
                    }
                    .foregroundStyle(warning ? Theme.deletion : Color.primary)
                    if let detail {
                        Text(detail)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background)
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .onPointerHover { hovering = $0 }
        .motion(Motion.control, value: isEnabled)
    }
}

// A scale reads better as one strip than as a column of radio buttons, since the order is
// half of what it says.
struct ChoicePill: View {
    let title: String
    let selected: Bool
    var enabled = true
    // A choice that carries a consequence leads with a dot in the colour of that
    // consequence, so the warning is on the option itself rather than only in the
    // notice a click away.
    var dot: Color? = nil
    // Pills sharing a track pass the track's namespace, and the picked one's fill then
    // slides across to the next pick instead of fading out of one pill and into another.
    var thumb: Namespace.ID? = nil
    // A line under the title, for a choice whose name alone does not say what it does.
    var detail: String? = nil
    // Takes an equal share of the track rather than hugging its title.
    var fills = false
    var icon: String? = nil
    // How many items the choice covers, such as the rows a filter would show.
    var count: Int? = nil
    // A third line the machine made, such as the size of what the choice carries. Only
    // drawn under a detail.
    var reading: String? = nil
    // A step from `ControlHeight`, for a pill that shares a row with other controls.
    // Without one the pill is as tall as its words and padding make it.
    var height: CGFloat? = nil
    // A choice that holds something waiting for a look, such as a filter with updates
    // behind it. It wears the attention wash until it is picked.
    var attention = false
    let choose: () -> Void

    @State private var hovering = false

    private var flagged: Bool { attention && !selected }

    var body: some View {
        Button(action: choose) {
            label
                .motion(Motion.control, value: flagged)
                .motion(Motion.control, value: selected)
                .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .hoverLift(hovering && enabled)
        .onPointerHover { hovering = $0 }
    }

    @ViewBuilder private var label: some View {
        if let thumb {
            content
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: Radius.control)
                            .fill(Theme.accentFill)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    } else if hovering && enabled {
                        RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field)
                    }
                }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.45)
        } else {
            content
                .surface(fill, cornerRadius: Radius.control,
                         border: selected ? .clear : flagged ? Theme.attentionEdge : Theme.border)
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.45)
        }
    }

    private var content: some View {
        HStack(spacing: Space.sm) {
            if let dot {
                // The accent fill swallows an amber dot, so a picked pill carries the
                // brand mark instead and the warning stays visible on it.
                Circle()
                    .fill(selected ? Theme.brand : dot)
                    .frame(width: 6, height: 6)
            }
            if let detail {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: Space.sm) {
                        if let icon {
                            Image(systemName: icon).font(Typography.label)
                        }
                        Text(title)
                            .font(Typography.body.weight(.semibold))
                            .lineLimit(1)
                    }
                    Text(detail)
                        .font(Typography.caption)
                        .lineLimit(1)
                        .opacity(0.8)
                    if let reading {
                        Text(reading)
                            .font(Typography.data)
                            .lineLimit(1)
                            .opacity(0.6)
                            .contentTransition(.numericText())
                            .padding(.top, Space.xs)
                    }
                }
                .foregroundStyle(selected ? Color.white : Color.primary)
            } else {
                if let icon {
                    Image(systemName: icon).font(Typography.label)
                }
                Text(title)
                    .font(Typography.label)
                    // A squeezed pill must never fold its title onto two lines.
                    .lineLimit(1)
                    .fixedSize()
                if let count {
                    Text("\(count)")
                        .font(Typography.detail.weight(.medium).monospacedDigit())
                        .opacity(0.7)
                        .fixedSize()
                        .contentTransition(.numericText())
                        .motion(Motion.pop, value: count)
                }
            }
        }
        .foregroundStyle(selected ? Color.white : flagged ? Theme.attentionText : Color.secondary)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, height == nil ? (detail == nil ? 6 : 7) : 0)
        .frame(height: height)
        // A counted filter shares its track evenly, so its words sit in the middle.
        .frame(maxWidth: fills ? .infinity : nil, alignment: count == nil ? .leading : .center)
    }

    private var fill: Color {
        if selected { return Theme.accentFill }
        if flagged { return Theme.attentionWash }
        return hovering && enabled ? Theme.field : Theme.card
    }
}

// One of several that can be on together, such as what a reviewer looks for. A tick and
// a tint say it is on, so the state never rests on colour alone. A fixed one is always on
// and shows a lock instead, for what is part of the thing whatever is picked. A choice
// with a cost shows it in amber once it is on.
struct ToggleChip: View {
    let title: String
    @Binding var isOn: Bool
    var fixed = false
    var warns = false
    // For a title the machine made, such as a file type.
    var monospaced = false

    @State private var hovering = false
    @FocusState private var focused: Bool

    init(_ title: String, isOn: Binding<Bool>, warns: Bool = false, monospaced: Bool = false) {
        self.title = title
        self._isOn = isOn
        self.warns = warns
        self.monospaced = monospaced
    }

    // Always on, and not a control at all.
    init(fixed title: String) {
        self.title = title
        self._isOn = .constant(true)
        self.fixed = true
    }

    private var tint: Color { warns ? Theme.attention : Theme.accent }

    var body: some View {
        if fixed {
            chip
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title + ", always read")
        } else {
            Button { isOn.toggle() } label: {
                chip
                    .motion(Motion.control, value: isOn)
                    .motion(Motion.hover, value: hovering)
            }
            .buttonStyle(.plain)
            .hoverLift(hovering)
            .onPointerHover { hovering = $0 }
            .focused($focused)
            .overlay { FocusRingStroke(focused: focused, cornerRadius: ControlHeight.sm / 2) }
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? "On" : "Off")
            .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : [.isToggle])
        }
    }

    private var chip: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: fixed ? "lock.fill" : isOn ? "checkmark" : "plus")
                .font(Typography.micro)
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(monospaced ? Typography.data : Typography.caption.weight(.medium))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(fixed ? Color.secondary : isOn ? (warns ? Theme.attentionText : Theme.accent) : Color.secondary)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.sm)
        .background(Capsule().fill(fixed ? Theme.sunken : isOn ? tint.opacity(0.12) : hovering ? Theme.field : .clear))
        .overlay(Capsule().strokeBorder(fixed ? .clear : isOn ? tint.opacity(0.45) : Theme.border))
        .contentShape(Capsule())
    }
}

// A small whole number picked a step at a time: minus, the number and plus in one
// card-and-border pill. The number rolls to its new value. The caller is told which way a
// click steps and decides what that does, so a stepper can also take a choice back from
// something that was picking the number for the person.
struct CountStepper: View {
    let value: Int
    let range: ClosedRange<Int>
    // What the number counts, for a screen reader.
    let label: String
    // Drawn faint while something else decides the number, such as an Auto choice beside it.
    var quiet = false
    let step: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            StepButton(icon: "minus", label: "One fewer") { step(-1) }
                .disabled(value <= range.lowerBound)
            Text(verbatim: "\(value)")
                .font(Typography.label)
                .monospacedDigit()
                .foregroundStyle(quiet ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .contentTransition(.numericText(value: Double(value)))
                .frame(minWidth: ControlHeight.xs)
            StepButton(icon: "plus", label: "One more") { step(1) }
                .disabled(value >= range.upperBound)
        }
        .frame(height: ControlHeight.md)
        .surface(Theme.card, cornerRadius: Radius.control)
        .motion(Motion.control, value: value)
        .motion(Motion.control, value: quiet)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
    }

    private struct StepButton: View {
        let icon: String
        let label: String
        let action: () -> Void

        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Image(systemName: icon)
                    .font(Typography.micro)
                    .foregroundStyle(hovering && isEnabled ? Color.primary : Color.secondary)
                    .frame(width: ControlHeight.sm + Space.xxs, height: ControlHeight.md)
                    .background(RoundedRectangle(cornerRadius: Radius.control)
                        .fill(hovering && isEnabled ? Theme.field : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.3)
            .onPointerHover { hovering = $0 }
            .motion(Motion.hover, value: hovering)
            .accessibilityLabel(label)
        }
    }
}
