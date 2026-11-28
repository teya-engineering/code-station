import SwiftUI

struct OldSessionsSettings: View {
    let review: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs

    @State private var narrow = false
    @State private var undo: (() -> Void)?
    @State private var note = TransientNote()
    @State private var changedRow: String?
    @State private var saves = 0
    @State private var invalidRows: Set<String> = []
    @State private var invalidForceRows: Set<String> = []
    // The rule the lifeline under the table describes: the one last under the pointer,
    // holding the keyboard, or changed.
    @State private var activeRule: CleanupReason?
    @FocusState private var helpFocused: Bool

    var body: some View {
        ChoiceBlock("OLD SESSIONS") {
            HStack(alignment: .top, spacing: Space.md) {
                Text("Choose when each kind of session is old, and what happens next.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(Self.count(settings.cleanupRule))
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .fixedSize()
                GlyphButton(icon: "questionmark", action: showHelp)
                    .appTooltip("How old session rules work")
                    .accessibilityLabel("How old session rules work")
                    .focused($helpFocused)
            }
            .motion(Motion.pop, value: Self.count(settings.cleanupRule))

            SettingsCard {
                if !narrow {
                    HStack(spacing: Space.lg) {
                        Text("Session").frame(maxWidth: .infinity, alignment: .leading)
                        Label("Old after", systemImage: "clock")
                            .frame(width: SettingsRuleMetrics.ageWidth, alignment: .leading)
                        Text("Auto-delete")
                            .frame(width: SettingsRuleMetrics.actionWidth, alignment: .leading)
                        Label("Force delete", systemImage: "hourglass")
                            .foregroundStyle(Theme.warningText)
                            .frame(width: SettingsRuleMetrics.forceWidth, alignment: .leading)
                    }
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .padding(Space.lg)
                    .background(Theme.sunken)
                    .accessibilityHidden(true)
                    SettingsRowDivider()
                }
                ForEach(CleanupRule.allRules, id: \.self) { reason in
                    ruleRow(reason)
                    SettingsRowDivider()
                }
                OldSessionLifeline(title: Self.title(activeRule),
                                   days: settings.cleanupRule.age(for: activeRule),
                                   end: Self.end(of: activeRule, in: settings.cleanupRule))
                    .padding(Space.lg)
                    .background(Theme.sunken)
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                Label("Days count from the last turn, or from the import for a session not used since. Pinned, open and running sessions are always kept.",
                      systemImage: "shield")
                Label("The longest matching period wins. If any matching rule has auto-delete off, you review first.",
                      systemImage: "square.3.layers.3d")
                Label("Force delete is the last day a session waits for your OK. It is always at least one day after the session turns old, and keeping a session in the review stops it.",
                      systemImage: "hourglass")
            }
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.md) { saveStatus; Spacer(minLength: 0); reviewButton }
                VStack(alignment: .leading, spacing: Space.md) { saveStatus; reviewButton }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < SettingsRuleMetrics.stackedWidth } action: {
            narrow = $0
        }
        .headerNote(note, top: Space.md)
    }

    // "2 of 6 on auto-delete, 2 on force delete"
    nonisolated static func count(_ rule: CleanupRule) -> String {
        let rules = CleanupRule.allRules
        return "\(rules.count(where: rule.autoDeletes)) of \(rules.count) on auto-delete, "
            + "\(rules.count(where: rule.forces)) on force delete"
    }

    nonisolated static func title(_ reason: CleanupReason?) -> String {
        reason?.title ?? "All other sessions"
    }

    nonisolated static func end(of reason: CleanupReason?, in rule: CleanupRule)
        -> OldSessionLifeline.End {
        if rule.autoDeletes(reason) { return .countdown }
        return rule.forces(reason) ? .forced(extraDays: rule.force(for: reason).extraDays) : .stays
    }

    private func rowID(_ reason: CleanupReason?) -> String { reason?.rawValue ?? "other" }

    private func ruleRow(_ reason: CleanupReason?) -> some View {
        let title = Self.title(reason)
        let id = rowID(reason)
        let rule = settings.cleanupRule
        return OldSessionRuleRow(
            reason: reason, narrow: narrow,
            onValidityChange: { valid in
                if valid { invalidRows.remove(id) } else { invalidRows.insert(id) }
            },
            onForceValidityChange: { valid in
                if valid { invalidForceRows.remove(id) } else { invalidForceRows.insert(id) }
            },
            changed: changedRow == id && note.text != nil,
            active: activeRule == reason,
            activate: { if activeRule != reason { activeRule = reason } },
            forceDay: rule.forceDay(for: reason),
            days: Binding(get: { rule.age(for: reason) }, set: { days in
                let previous = settings.cleanupRule.age(for: reason)
                guard previous != days else { return }
                setDays(days, for: reason)
                saved("\(title): old after \(counted(days, "day"))", reason: reason) {
                    setDays(previous, for: reason)
                }
            }),
            autoDelete: Binding(get: { rule.autoDeletes(reason) }, set: { enabled in
                setAutoDelete(enabled, for: reason)
                // The force delete field leaves the row with auto-delete on, and takes
                // any unsaved entry with it.
                invalidForceRows.remove(id)
                saved("\(title): \(enabled ? "auto-delete on" : "review first")", reason: reason) {
                    setAutoDelete(!enabled, for: reason)
                }
            }),
            force: Binding(get: { rule.forces(reason) }, set: { enabled in
                setForce(for: reason) { $0.isOn = enabled }
                invalidForceRows.remove(id)
                let day = settings.cleanupRule.forceDay(for: reason)
                saved("\(title): \(enabled ? "force delete on day \(day)" : "waits for you, no deadline")",
                      reason: reason) {
                    setForce(for: reason) { $0.isOn = !enabled }
                }
            }),
            extraDays: Binding(get: { rule.force(for: reason).extraDays }, set: { days in
                let previous = settings.cleanupRule.force(for: reason).extraDays
                guard previous != days else { return }
                setForce(for: reason) { $0.extraDays = days }
                saved("\(title): force delete on day \(settings.cleanupRule.forceDay(for: reason))",
                      reason: reason) {
                    setForce(for: reason) { $0.extraDays = previous }
                }
            }))
    }

    private func setDays(_ days: Int, for reason: CleanupReason?) {
        if let reason { settings.oldSessionConditionDays[reason] = days }
        else { settings.oldSessionDays = days }
    }

    private func setAutoDelete(_ enabled: Bool, for reason: CleanupReason?) {
        if let reason {
            if enabled { settings.oldSessionAskReasons.remove(reason) }
            else { settings.oldSessionAskReasons.insert(reason) }
        } else {
            settings.oldSessionsDeleteOnTheirOwn = enabled
        }
    }

    private func setForce(for reason: CleanupReason?, _ change: (inout ForceDelete) -> Void) {
        var force = settings.cleanupRule.force(for: reason)
        change(&force)
        settings.oldSessionForceDelete[reason] = force
    }

    private func saved(_ message: String, reason: CleanupReason?, undo: @escaping () -> Void) {
        self.undo = undo
        changedRow = rowID(reason)
        activeRule = reason
        saves += 1
        note.show(message, icon: "checkmark")
        AccessibilityNotification.Announcement(message + ". Changes saved.").post()
    }

    private var isValid: Bool { invalidRows.isEmpty && invalidForceRows.isEmpty }

    private var statusText: String {
        if !invalidForceRows.isEmpty { return "Force delete needs 1 to 30 more days" }
        if !invalidRows.isEmpty { return "Enter 1 to 30 whole days" }
        return saves == 0 ? "Changes saved automatically" : "All changes saved"
    }

    private var saveStatus: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: isValid ? "checkmark.circle" : "exclamationmark.circle")
                .foregroundStyle(isValid ? Theme.accent : Theme.warningText)
                .contentTransition(.symbolEffect(.replace))
                .actOut("checkmark", trigger: saves)
            Text(statusText)
                .foregroundStyle(isValid ? .secondary : Theme.warningText)
                .contentTransition(.opacity)
            if let undo {
                InlineLink(title: "Undo") {
                    undo()
                    self.undo = nil
                    saves += 1
                    note.show("Last change undone", icon: "arrow.uturn.backward")
                    AccessibilityNotification.Announcement("Last change undone. Changes saved.").post()
                }
                .transition(.fadeIn)
            }
        }
        .font(Typography.caption)
        .motion(Motion.pop, value: saves)
        .motion(Motion.control, value: statusText)
    }

    private var reviewButton: some View {
        ActionButton(title: "Review old sessions", tone: .outlined, icon: "list.clipboard", action: review)
    }

    private func showHelp() {
        var dialog = Dialog.notice("How old session rules work", message:
            "Set 1 to 30 days from a session's last turn, or from when it was imported if it has not been used since. With auto-delete off, that is when it appears for review.\n\n"
            + "Auto-delete on starts the existing one-hour sidebar countdown. You can keep a session during that hour.\n\n"
            + "Force delete puts an end to the wait. Add 1 to 30 more days, and a session that is still not reviewed by then is deleted. It is always at least one day after the session turns old, so you get the warning first.\n\n"
            + "A force delete day that is already behind a session never deletes it on the spot. It starts the usual one-hour countdown.\n\n"
            + "When conditions overlap, the longest period applies and every matching switch must be on for auto-delete. A session is only force deleted when every matching rule that asks for review has a deadline. The latest one counts. All other sessions applies only when no conditions match.\n\n"
            + "Pinned, open and running sessions are excluded. Project snoozes and ask-again-later deferrals still hold off cleanup, and the wait for your OK starts again when they end.")
        dialog.width = FormMetrics.dialogWidth
        dialog.isModal = true
        dialog.onCancel = { helpFocused = true }
        dialog.actions = [.init(label: "Got it", kind: .cancel, handler: { helpFocused = true })]
        dialogs.show(dialog)
    }
}

private struct OldSessionRuleRow: View {
    let reason: CleanupReason?
    let narrow: Bool
    let onValidityChange: (Bool) -> Void
    let onForceValidityChange: (Bool) -> Void
    let changed: Bool
    let active: Bool
    let activate: () -> Void
    let forceDay: Int
    @Binding var days: Int
    @Binding var autoDelete: Bool
    @Binding var force: Bool
    @Binding var extraDays: Int

    @FocusState private var focused: Bool

    private var title: String { OldSessionsSettings.title(reason) }
    private var warns: Bool { reason?.family == .losesWork }
    // A rule that can delete work on its own says so in the attention colour.
    private var risky: Bool { warns && (autoDelete || force) }

    var body: some View {
        let layout = narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.lg))
            : AnyLayout(HStackLayout(spacing: Space.lg))
        layout {
            identity
            if narrow {
                VStack(alignment: .leading, spacing: Space.lg) {
                    HStack(alignment: .top, spacing: Space.lg) {
                        labelled("Old after") { age }
                        Spacer(minLength: 0)
                        labelled("Auto-delete") { choice }
                    }
                    labelled("Force delete") { forceChoice }
                }
            } else {
                HStack(alignment: .top, spacing: Space.lg) {
                    age
                    choice
                    forceChoice
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(Space.lg)
        .background(changed ? Theme.accent.opacity(0.12) : reason == nil ? Theme.accent.opacity(0.05) : .clear)
        .hoverFill(cornerRadius: Radius.inset)
        .overlay(alignment: .leading) {
            // Marks the rule the lifeline under the table is describing.
            Capsule()
                .fill(Theme.accent)
                .frame(width: Space.xxs)
                .padding(.vertical, Space.lg)
                .opacity(active ? 1 : 0)
        }
        .focused($focused)
        .onPointerHover { if $0 { activate() } }
        .onChange(of: focused) { _, focused in if focused { activate() } }
        .motion(Motion.control, value: changed)
        .motion(Motion.control, value: autoDelete)
        .motion(Motion.control, value: force)
        .motion(Motion.draw, value: active)
        .accessibilityElement(children: .contain)
    }

    private func labelled(_ label: String, @ViewBuilder _ control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(label).font(Typography.caption).foregroundStyle(.secondary)
            control()
        }
    }

    private var identity: some View {
        HStack(spacing: Space.lg) {
            IconBadge(icon: icon, tint: tint, side: ControlHeight.lg)
            VStack(alignment: .leading, spacing: Space.xxs) {
                if reason == nil {
                    // The chip drops under the name when the column is too tight for both.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.md) { name; MonoChip(text: "Default") }
                        VStack(alignment: .leading, spacing: Space.xxs) { name; MonoChip(text: "Default") }
                    }
                } else {
                    name
                }
                Text(reason?.detail ?? "No conditions below apply.")
                    .font(Typography.detail)
                    .foregroundStyle(risky ? Theme.attentionText : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var name: some View {
        Text(title)
            .font(Typography.body.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var age: some View {
        DayField(days: $days, accessibilityLabel: "\(title): old after, in days", validatesEntry: true,
                 onValidityChange: onValidityChange, width: NumberFieldMetrics.twoDigitWidth,
                 revertsOnBlur: true)
            .frame(width: SettingsRuleMetrics.ageWidth, alignment: .leading)
    }

    private var choice: some View {
        Toggle(isOn: $autoDelete) {
            Text(autoDelete ? "On" : "Off, review first")
                .font(Typography.detail)
                .foregroundStyle(autoDelete ? (warns ? Theme.attentionText : Theme.accent) : .secondary)
                .contentTransition(.opacity)
        }
        .toggleStyle(.appSwitch(warns: warns, leading: true))
        .accessibilityLabel("Auto-delete \(title.lowercased())")
        .accessibilityValue(autoDelete ? "On" : "Off, review first")
        .accessibilityHint(reason?.detail ?? "Applies when no other condition matches.")
        .frame(width: SettingsRuleMetrics.actionWidth, height: ControlHeight.lg, alignment: .leading)
    }

    // Three states: not needed while auto-delete is on, off, or on with the extra days
    // and the day they land on.
    private var forceChoice: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Toggle(isOn: $force) { EmptyView() }
                .toggleStyle(.appSwitch(warns: warns, leading: true))
                .disabled(autoDelete)
                .opacity(autoDelete ? 0.4 : 1)
                .frame(height: ControlHeight.lg)
                .accessibilityLabel("Force delete \(title.lowercased())")
                .accessibilityValue(autoDelete ? "Not needed" : force ? "On, on day \(forceDay)" : "Off, waits for you")
                .accessibilityHint(autoDelete
                    ? "Auto-delete already deletes these after the one-hour countdown."
                    : "Deletes a session that is still not reviewed by the deadline.")
            if force {
                HStack(alignment: .top, spacing: Space.md) {
                    DayField(days: $extraDays, range: OldSessions.forceDayRange,
                             accessibilityLabel: "\(title): force delete this many days after it turns old",
                             validatesEntry: true, onValidityChange: onForceValidityChange,
                             prefix: "+", width: NumberFieldMetrics.twoDigitWidth,
                             revertsOnBlur: true)
                    (Text("on day ") + Text(verbatim: "\(forceDay)").fontWeight(.semibold))
                        .font(Typography.detail)
                        .monospacedDigit()
                        .foregroundStyle(warns ? Theme.warningText : .secondary)
                        .contentTransition(.numericText(value: Double(forceDay)))
                        .fixedSize()
                        .frame(height: ControlHeight.lg)
                        .accessibilityHidden(true)
                }
                .transition(.fadeIn)
            } else {
                Text(autoDelete ? "Not needed" : "Off, waits for you")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .fixedSize()
                    .frame(height: ControlHeight.lg)
                    .accessibilityHidden(true)
                    .transition(.fadeIn)
            }
        }
        .frame(width: SettingsRuleMetrics.forceWidth, alignment: .leading)
        .motion(Motion.pop, value: forceDay)
    }

    private var icon: String {
        switch reason {
        case .uncommittedChanges: "point.3.connected.trianglepath.dotted"
        case .unpushedCommits: "square.and.arrow.up"
        case .unbuiltDesign: "rectangle.split.2x2"
        case .unread: "text.bubble"
        case .snoozed: "moon"
        case nil: "checkmark.circle"
        }
    }

    private var tint: Color {
        switch reason {
        case .unbuiltDesign, .snoozed: Theme.snoozeText
        case nil: Theme.accent
        default: .secondary
        }
    }
}

// What becomes of a session under one rule, drawn along its life: kept, then waiting
// for a yes, then how it ends. The segments are sized to read, not to scale, so a rule
// of one day and a rule of thirty both leave room for their words.
struct OldSessionLifeline: View {
    enum End: Equatable {
        // Auto-delete: no wait, straight to the warning hour.
        case countdown
        case forced(extraDays: Int)
        case stays
    }

    let title: String
    let days: Int
    let end: End

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            (Text(title).fontWeight(.semibold).foregroundStyle(Color.primary)
                + Text("  ") + Text(Self.sentence(days: days, end: end)))
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .contentTransition(.opacity)
            HStack(alignment: .top, spacing: Space.xxs) {
                GeometryReader { proxy in
                    let kept = Self.keptShare(days: days, end: end) * proxy.size.width
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: Space.xxs) {
                            segment("Kept", ink: Theme.accent, fill: Theme.accent.opacity(0.15),
                                    shape: UnevenRoundedRectangle(topLeadingRadius: Radius.inset,
                                                                  bottomLeadingRadius: Radius.inset))
                                .frame(width: end == .countdown ? proxy.size.width : kept)
                            if end != .countdown {
                                segment(Self.waitLabel(end), ink: Theme.attentionText,
                                        fill: Theme.attention.opacity(0.22), shape: Rectangle())
                                    // A wait with no end fades out rather than stopping.
                                    .mask(LinearGradient(
                                        stops: [.init(color: .black, location: 0.45),
                                                .init(color: .black.opacity(end == .stays ? 0 : 1),
                                                      location: 1)],
                                        startPoint: .leading, endPoint: .trailing))
                                    .transition(.fadeIn)
                            }
                        }
                        .frame(height: SettingsRuleMetrics.lifelineHeight)
                        ZStack(alignment: .topLeading) {
                            Text("last turn").padding(.top, Space.sm)
                            tick("day \(days)", ink: .secondary)
                                .offset(x: end == .countdown ? proxy.size.width : kept)
                            if case .forced(let extra) = end {
                                tick("day \(days + extra)", ink: Theme.warningText)
                                    .offset(x: proxy.size.width)
                                    .transition(.fadeIn)
                            }
                        }
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(.secondary)
                    }
                }
                .frame(height: SettingsRuleMetrics.lifelineHeight + SettingsRuleMetrics.lifelineAxisHeight)
                cap
            }
        }
        .motion(Motion.draw, value: days)
        .motion(Motion.draw, value: end)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(Self.sentence(days: days, end: end))")
    }

    private func segment(_ text: String, ink: Color, fill: Color, shape: some Shape) -> some View {
        Text(text)
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .contentTransition(.opacity)
            .padding(.horizontal, Space.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(fill, in: shape)
    }

    // A mark on the axis with its day under it, centred on the point it names.
    private func tick(_ text: String, ink: Color) -> some View {
        VStack(spacing: Space.xxs) {
            Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1, height: Space.xs)
            Text(text).foregroundStyle(ink).contentTransition(.numericText()).fixedSize()
        }
        // No width of its own, so the offset places its middle rather than its edge.
        .frame(width: 0)
    }

    private var cap: some View {
        let stays = end == .stays
        let shape = UnevenRoundedRectangle(bottomTrailingRadius: Radius.inset,
                                           topTrailingRadius: Radius.inset)
        return Label(Self.capLabel(end), systemImage: Self.capIcon(end))
            .font(Typography.caption.weight(.semibold))
            .foregroundStyle(stays ? Theme.attentionText : Theme.onFill)
            .contentTransition(.opacity)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Space.md)
            .frame(height: SettingsRuleMetrics.lifelineHeight)
            .background(stays ? Theme.attention.opacity(0.12) : Theme.deletion, in: shape)
            .overlay(shape.strokeBorder(Theme.attention.opacity(stays ? 0.45 : 0)))
    }

    // The share of the track the kept days take. Held between two ends so neither
    // segment gets too short for its label.
    nonisolated static func keptShare(days: Int, end: End) -> Double {
        let wait: Double = switch end {
        case .countdown: 0
        case .forced(let extraDays): Double(extraDays)
        case .stays: Double(days) * 0.7
        }
        return min(0.62, max(0.3, Double(days) / (Double(days) + wait)))
    }

    nonisolated static func sentence(days: Int, end: End) -> String {
        let kept = "Kept for \(counted(days, "day"))."
        switch end {
        case .countdown:
            return "\(kept) Then a one-hour countdown starts in the sidebar and it is deleted."
        case .forced(let extraDays):
            return "\(kept) Then it waits for your OK for \(extraDays) more, and on day \(days + extraDays) it is deleted whether you looked or not."
        case .stays:
            return "\(kept) Then it waits in the sidebar until you review it. Nothing is deleted without you."
        }
    }

    nonisolated static func waitLabel(_ end: End) -> String {
        if case .forced(let extraDays) = end {
            return "Waits for your OK, \(counted(extraDays, "day"))"
        }
        return "Waits for your OK"
    }

    nonisolated static func capLabel(_ end: End) -> String {
        switch end {
        case .countdown: "Deleted after a one-hour countdown"
        case .forced: "Deleted, reviewed or not"
        case .stays: "Stays until you decide"
        }
    }

    nonisolated static func capIcon(_ end: End) -> String {
        switch end {
        case .countdown: "timer"
        case .forced: "hourglass"
        case .stays: "infinity"
        }
    }
}

// A reason, in the colour of its family: red for work that would be lost, amber for
// something not looked at yet, the snooze lilac for something put aside. Uncommitted
// changes show the diff itself once it is known, since the lines are the cost.
struct CleanupReasonChip: View {
    let text: String
    let reason: CleanupReason
    var diff: (added: Int, removed: Int)? = nil

    var body: some View {
        Group {
            if reason == .uncommittedChanges, let diff {
                DiffPair(added: diff.added, removed: diff.removed)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xxs)
                    .background(Theme.field, in: RoundedRectangle(cornerRadius: Radius.tag))
                    .appTooltip("Not committed")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(counted(diff.added, "line")) added, \(diff.removed) removed, not committed")
            } else {
                Text(text)
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xxs)
                    .background(background, in: RoundedRectangle(cornerRadius: Radius.tag))
            }
        }
        .fixedSize()
    }

    private var foreground: Color {
        switch reason {
        case .snoozed: Theme.snoozeText
        case .unread: Theme.attentionText
        default: Theme.warningText
        }
    }

    private var background: Color {
        switch reason {
        case .snoozed: Theme.snoozeSurface
        case .unread: Theme.attention.opacity(0.14)
        default: Theme.warningBackground
        }
    }
}
