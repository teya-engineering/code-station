import SwiftUI

// Where something stands in a short run of stops, such as a dialog that asks for one
// thing at a time, or a piece of work that moves from a brief to a handover. Each stop is
// a dot and its name, joined to the next by a rule. A stop that is done wears a tick, the
// one at work is filled, one that waits on the person wears the attention colour, and the
// ones ahead stay quiet. The rule to a stop draws itself across when the stop is reached.
struct StepTrack: View {
    struct Stop: Equatable {
        enum State: Equatable { case ahead, live, needsYou, done }

        var title: String
        var state: State
        // A reading that rides behind the name, such as a clock.
        var value: String? = nil
        // A word of news that rides behind the name until it has been seen, such as
        // "Ready". It slides in when it is first said.
        var news: String? = nil
        // The stop is at work, so its dot wears a ring that breathes.
        var busy = false
        // Why the stop cannot be opened yet. It dims the stop and becomes its hint.
        var blocked: String? = nil
        // What opening the stop shows, as its hint.
        var hint: String? = nil

        var word: String {
            switch state {
            case .ahead: "not reached"
            case .live: busy ? "working" : "current"
            case .needsYou: "needs you"
            case .done: "done"
            }
        }
    }

    // The id a stop wears, so a track too long for its place can sit in a scroll view
    // that is scrolled to one of its stops. A bare number would also match the rule
    // drawn before that stop.
    struct Place: Hashable {
        let index: Int
    }

    let stops: [Stop]
    // The stop whose page is on show. It stands on a plate that slides to the next pick.
    var selected: Int? = nil
    // Left nil, the track only reports. Otherwise every stop that is not blocked is a
    // button that asks for its page.
    var select: ((Int) -> Void)? = nil

    @Namespace private var plate

    init(stops: [Stop], selected: Int? = nil, select: ((Int) -> Void)? = nil) {
        self.stops = stops
        self.selected = selected
        self.select = select
    }

    // A plain run of steps: the ones behind the current step are done, and the rest wait.
    init(steps: [String], current: Int) {
        stops = steps.enumerated().map { index, title in
            Stop(title: title, state: index < current ? .done : index == current ? .live : .ahead)
        }
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                if index > 0 {
                    Capsule()
                        .fill(Theme.border)
                        .frame(width: Space.xxl, height: Space.xxs)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(Theme.accent)
                                .frame(width: stop.state == .ahead ? 0 : Space.xxl)
                        }
                        .motion(Motion.draw, value: stop.state == .ahead)
                        .accessibilityHidden(true)
                }
                StepTrackStop(stop: stop, number: index + 1, selected: selected == index, plate: plate,
                              action: select.map { pick in { pick(index) } })
                    .id(Place(index: index))
            }
        }
        .accessibilityElement(children: select == nil ? .ignore : .contain)
        .accessibilityLabel(summary)
    }

    private var summary: String {
        let current = selected ?? stops.firstIndex { $0.state == .live || $0.state == .needsYou }
        guard let current, stops.indices.contains(current) else { return "Steps" }
        return "Step \(current + 1) of \(stops.count), \(stops[current].title)"
    }
}

private struct StepTrackStop: View {
    let stop: StepTrack.Stop
    let number: Int
    let selected: Bool
    let plate: Namespace.ID
    let action: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var completions: Int?
    @FocusState private var focused: Bool

    private var opens: Bool { action != nil && stop.blocked == nil }

    var body: some View {
        Group {
            if let action, stop.blocked == nil {
                Button(action: action) { label }
                    .buttonStyle(.plain)
                    .focused($focused)
                    .overlay(FocusRingStroke(focused: focused))
                    .onPointerHover { hovering = $0 }
                    .accessibilityAddTraits(selected ? .isSelected : [])
            } else {
                label
            }
        }
        .appTooltip(stop.blocked ?? stop.hint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stop.title)
        .accessibilityValue([stop.word, stop.news, stop.value].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(stop.blocked ?? stop.hint ?? "")
        .accessibilityAddTraits(opens ? .isButton : [])
        .accessibilityIdentifier("step-\(stop.title)")
        .onChange(of: stop.state) { old, new in
            if new == .done, old != .done { completions = (completions ?? 0) + 1 }
        }
    }

    // The motion sits inside the button's label, since a change a click makes is not
    // animated from outside it.
    private var label: some View {
        HStack(spacing: Space.md) {
            dot
            Text(stop.title)
                .font(Typography.label)
                .foregroundStyle(stop.state == .ahead ? Color.secondary : Color.primary)
                .lineLimit(1)
                .fixedSize()
            if let value = stop.value {
                Text(value)
                    .font(Typography.data)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
                    .transition(.fadeIn)
            }
            if let news = stop.news {
                Text(news)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .fixedSize()
                    // After the rule to the stop has drawn, so the track reads in order.
                    .transition(.asymmetric(
                        insertion: (reduceMotion ? AnyTransition.opacity
                                    : .opacity.combined(with: .offset(x: -Space.sm)))
                            .animation(Motion.reveal.delay(Motion.drawDuration)),
                        removal: .identity))
            }
        }
        .padding(.leading, Space.sm)
        .padding(.trailing, Space.lg)
        .frame(height: ControlHeight.lg)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(Theme.field)
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Theme.border))
                    .matchedGeometryEffect(id: "plate", in: plate)
            } else if hovering && opens {
                RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .opacity(stop.blocked == nil ? 1 : StepTrackMetrics.blocked)
        .motion(Motion.control, value: selected)
        .motion(Motion.control, value: stop.state)
        .motion(Motion.reveal, value: stop.value == nil)
        .motion(Motion.reveal, value: stop.news == nil)
        .motion(Motion.hover, value: hovering)
    }

    private var dot: some View {
        let fill: Color = switch stop.state {
        case .ahead: Theme.field
        case .live, .done: Theme.accentFill
        case .needsYou: Theme.attention
        }
        return ZStack {
            Circle().fill(fill)
            Circle().strokeBorder(stop.state == .ahead ? Theme.border : Color.clear)
            Image(systemName: "checkmark")
                .font(Typography.micro)
                .foregroundStyle(Theme.onFill)
                .opacity(stop.state == .done ? 1 : 0)
            Text("\(number)")
                .font(Typography.micro)
                .foregroundStyle(stop.state == .ahead ? Color.secondary : Theme.onFill)
                .opacity(stop.state == .done ? 0 : 1)
        }
        .frame(width: ControlHeight.xs, height: ControlHeight.xs)
        .background {
            // The ring is always there and only breathes while the stop works, so the
            // dot does not jump when work starts or stops.
            Breathing(active: stop.busy) {
                Circle().stroke(fill, lineWidth: Space.xxs)
            }
            .padding(-Space.xxs)
            .opacity(stop.busy ? 1 : 0)
        }
        .landingRings(completions, colour: Theme.accent, cornerRadius: ControlHeight.xs,
                      reach: StepTrackMetrics.ring, single: true)
    }
}

// One step's page giving way to the next. The old page goes at once and the new one fades
// in from the side it is moving toward, so going back reads as going back. Under Reduce
// Motion it only fades.
extension AnyTransition {
    @MainActor
    static func stepPage(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        let insertion: AnyTransition = reduceMotion
            ? .opacity.animation(Motion.reveal)
            : .opacity.combined(with: .offset(x: forward ? Space.xxxl : -Space.xxxl)).animation(Motion.reveal)
        return .asymmetric(insertion: insertion, removal: .identity)
    }
}
