import SwiftUI
import StationCore

// The one setting about a workspace's life. Off, it reads as a quiet note that the
// workspace stays; on, it opens a sentence that says when it goes.
struct RemoveWhenEmptyBand: View {
    let title: String
    let offNote: String
    // What goes with the workspace differs: its projects stay, a folder of its own does not.
    var onNote = "On: it goes once it has had no session for a while. Its projects stay."
    @Binding var isOn: Bool
    @Binding var days: Int
    let oldSessionDays: Int

    @State private var detailHeight: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { isOn }, set: { on in
                if reduceMotion { isOn = on } else { withAnimation(Motion.reveal) { isOn = on } }
            })) {
                HStack(spacing: Space.lg) {
                    WorkspaceLifeGlyph(isOn: isOn)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(title)
                            .font(Typography.body.weight(.semibold))
                        Text(note)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
            }
            .toggleStyle(.appSwitch)
            .accessibilityLabel(title)
            .accessibilityHint(note)

            // Always laid out and measured, so the band grows by the sentence's real
            // height and the sheet's window glides with it rather than jumping.
            detail
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailHeight = $0 }
                .opacity(isOn ? 1 : 0)
                .offset(y: isOn || reduceMotion ? 0 : -3)
                .modifier(AnimatedHeight(height: isOn ? detailHeight : 0, alignment: .top))
                .clipped()
                .allowsHitTesting(isOn)
                // Hidden is not enough: its day field could still take focus as focus
                // moves through the window, and write its days back on the way out.
                .disabled(!isOn)
                .accessibilityHidden(!isOn)
        }
        .workspaceLifeBand()
    }

    private var note: String {
        isOn ? onNote : offNote
    }

    private var detail: some View {
        HStack(spacing: Space.md) {
            Text("Remove after")
            DayField(days: $days, accessibilityLabel: "Days the workspace may sit empty")
            Text("with no session in it.")
            if days == oldSessionDays {
                SameAsOldSessionsPill()
                    .transition(.fadeIn)
            }
            Spacer(minLength: 0)
        }
        .font(Typography.body)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(Theme.border, lineWidth: 1))
        .motion(Motion.control, value: days == oldSessionDays)
        .padding(.leading, WorkspaceLifeGlyph.side + Space.lg)
        .padding(.top, Space.md)
    }
}

// The same setting on the workspace's rail, where the rule is live. Quick picks sit beside
// the exact days, a timeline shows where the clock stands, and a reading says it in
// words. The final hour offers the way to keep the workspace.
struct WorkspaceLifeCard: View {
    let workspaceName: String
    let offNote: String
    let onNote: String
    let isOn: Bool
    let days: Int
    let oldSessionDays: Int
    // Nil while the rule is off.
    let line: EmptyWorkspaceSweep.LifeLine?
    // Said under the sentence when a change of days has started the warning hour.
    let caution: String?
    var switchFocus: FocusState<Bool>.Binding
    let onToggle: (Bool) -> Void
    let onDays: (Int) -> Void
    let onKeepForGood: () -> Void

    @State private var detailHeight: CGFloat = 0
    @Namespace private var picks
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var finalHour: Bool { line?.isFinalHour == true }
    private var note: String { isOn ? onNote : offNote }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { isOn }, set: { onToggle($0) })) {
                HStack(spacing: Space.lg) {
                    WorkspaceLifeGlyph(isOn: isOn, warns: finalHour)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Remove it when it sits empty")
                            .font(Typography.body.weight(.semibold))
                        Text(note)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 0)
                }
            }
            .toggleStyle(.appSwitch)
            .focused(switchFocus)
            .accessibilityLabel("Remove \(workspaceName) when it sits empty")
            .accessibilityHint(note)

            // Always laid out and measured, so the card grows by the real height of what
            // it opens, whichever of its two layouts the width allows.
            detail
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { detailHeight = $0 }
                .opacity(isOn ? 1 : 0)
                .offset(y: isOn || reduceMotion ? 0 : -3)
                .modifier(AnimatedHeight(height: isOn ? detailHeight : 0, alignment: .top))
                .clipped()
                .allowsHitTesting(isOn)
                // Hidden is not enough: its day field could still take focus as focus
                // moves through the window, and write its days back on the way out.
                .disabled(!isOn)
                .accessibilityHidden(!isOn)
        }
        .motion(Motion.control, value: finalHour)
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            quickPicks
            sentence
            LifeTimeline(waitLabel: "empty for \(counted(days, "day"))",
                         spent: WorkspaceLifetime.timelinePosition(line: line),
                         warns: finalHour)
            reading
            if let caution {
                Text(caution)
                    .font(Typography.detail)
                    .foregroundStyle(Theme.warningText)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.lg)
    }

    private var quickPicks: some View {
        HStack(spacing: Space.xs) {
            Text("After")
                .font(Typography.body)
                .foregroundStyle(.secondary)
                .padding(.trailing, Space.xs)
            ForEach(WorkspaceLifetime.quickDays, id: \.self) { pick in
                ChoicePill(title: counted(pick, "day"), selected: days == pick, thumb: picks,
                           height: ControlHeight.sm) {
                    if days != pick { onDays(pick) }
                }
                .accessibilityLabel("Remove after \(counted(pick, "day")) empty")
            }
        }
        .motion(Motion.control, value: days)
    }

    private var sentence: some View {
        ViewThatFits(in: .horizontal) {
            exactly(withPill: true)
            exactly(withPill: false)
        }
        .font(Typography.body)
        .foregroundStyle(.secondary)
        .motion(Motion.control, value: days == oldSessionDays)
    }

    private func exactly(withPill: Bool) -> some View {
        HStack(spacing: Space.md) {
            Text("Or exactly")
            DayField(days: Binding(get: { days }, set: { onDays($0) }),
                     accessibilityLabel: "Days the workspace may sit empty",
                     warns: finalHour)
            Text("with no session in it")
            if withPill, days == oldSessionDays {
                SameAsOldSessionsPill()
                    .transition(.fadeIn)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var reading: some View {
        if let line {
            let ink = finalHour ? Theme.attentionText : Theme.workspaceTint.ink
            HStack(spacing: Space.md) {
                HStack(spacing: Space.md) {
                    TurningHourglass(colour: ink, size: Typography.Size.body, turning: finalHour)
                    Text("\(Text(line.when).font(Typography.body.weight(.semibold)).foregroundStyle(ink))\(line.why.map { ". \($0)" } ?? "")")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.numericText())
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([line.when, line.why].compactMap { $0 }.joined(separator: ". "))
                if finalHour {
                    ActionButton(title: "Keep for good", tone: .green, height: ControlHeight.sm,
                                 action: onKeepForGood)
                        .fixedSize()
                        .accessibilityLabel("Keep \(workspaceName) for good")
                        .transition(.fadeIn)
                }
            }
            .padding(.leading, Space.lg)
            .padding(.trailing, finalHour ? Space.xs : Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, minHeight: ControlHeight.lg, alignment: .leading)
            .background {
                // The wash is laid over the quiet fill, so the reading keeps one shape
                // while its colour changes.
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(Theme.sunken)
                    .opacity(finalHour ? 0 : 1)
                Color.clear
                    .washSurface(tint: Theme.attention)
                    .opacity(finalHour ? 1 : 0)
            }
            .motion(Motion.control, value: line.when)
            .motion(Motion.control, value: line.why)
        }
    }
}

// Shown beside the days when they match the age at which old sessions are cleaned up.
private struct SameAsOldSessionsPill: View {
    var body: some View {
        Text("Same as old sessions")
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(Theme.workspaceTint.ink)
            .lineLimit(1)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xxs)
            .background(Theme.workspaceTint.fill, in: Capsule())
    }
}

// A workspace's own removal rule, reported where it cannot be edited. The one thing to
// do from here is keep the workspace for good, which ends the rule.
struct WorkspaceRemovalNotice: View {
    let name: String
    let days: Int
    let onKeepForGood: () -> Void

    var body: some View {
        HStack(spacing: Space.lg) {
            WorkspaceLifeGlyph(isOn: true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("\(name) removes itself when it sits empty")
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(2)
                Text("After \(counted(days, "day")) with no session. Kept while it has sessions. Its projects stay.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.md)
            InlineLink(title: "Keep for good", action: onKeepForGood)
                .fixedSize()
                .accessibilityLabel("Keep \(name) for good")
        }
        .workspaceLifeBand()
    }
}

// The glyph that heads each band, filled with the workspace colour while its setting is on,
// and with the attention colour while the workspace is in its final hour.
private struct WorkspaceLifeGlyph: View {
    let isOn: Bool
    var warns = false

    static let side = ControlHeight.md

    var body: some View {
        Image(systemName: "hourglass")
            .font(Typography.body.weight(.semibold))
            .foregroundStyle(!isOn ? Color.secondary
                             : warns ? Theme.attentionText : Theme.workspaceTint.ink)
            .frame(width: Self.side, height: Self.side)
            .background(!isOn ? Theme.field
                        : warns ? Theme.attention.opacity(0.16) : Theme.workspaceTint.fill,
                        in: RoundedRectangle(cornerRadius: Radius.control))
            .motion(Motion.control, value: isOn)
            .accessibilityHidden(true)
    }
}

private extension View {
    // A band that sits on the footer of a sheet, set off from the body by a hairline.
    func workspaceLifeBand() -> some View {
        padding(.horizontal, Space.pane)
            .padding(.vertical, Space.lg)
            .background(Theme.statusBand)
            .overlay(alignment: .top) { Hairline() }
    }
}

// The sheet's window takes the size of its content but jumps straight to a new size, even
// inside an animation. Being animatable makes SwiftUI lay the content out again at every
// step of the curve, so the window is handed each height in turn and glides to the new one.
nonisolated struct AnimatedHeight: ViewModifier, Animatable {
    var height: CGFloat
    var alignment: Alignment = .center

    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        content.frame(height: height, alignment: alignment)
    }
}
