import SwiftUI
import StationCore

// What a rule does with a session once it is old. One choice stands for the two stored
// switches, auto-delete and force delete, so a rule reads as one sentence.
enum OldSessionOutcome: CaseIterable, Equatable {
    case delete
    case ask
    case askThenDelete

    init(of reason: CleanupReason?, in rule: CleanupRule) {
        self = rule.autoDeletes(reason) ? .delete : rule.forces(reason) ? .askThenDelete : .ask
    }

    // Short enough to sit beside the deadline field.
    var title: String {
        switch self {
        case .delete: "Delete it"
        case .ask: "Ask me first"
        case .askThenDelete: "Ask, then delete"
        }
    }

    var menuTitle: String { self == .askThenDelete ? "Ask, then delete anyway" : title }

    var reason: String {
        switch self {
        case .delete: "Goes after a one-hour countdown in the sidebar."
        case .ask: "Waits in the review until you decide."
        case .askThenDelete: "Waits for your OK, and is deleted if you never answer."
        }
    }

    var icon: String {
        switch self {
        case .delete: "trash"
        case .ask: "list.clipboard"
        case .askThenDelete: "hourglass"
        }
    }
}

struct OldSessionsSettings: View {
    let review: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs

    @State private var narrow = false
    @State private var note = TransientNote(duration: .seconds(4))
    @State private var saves = 0
    // Takes the last change back, from the note or from the footer.
    @State private var undo: (() -> Void)?
    @State private var invalidRows: Set<Int> = []
    @State private var invalidForceRows: Set<Int> = []
    // The lifeline shows the rule under the pointer, and falls back to the one last
    // focused or changed.
    @State private var hovered: Int?
    @State private var pinned = 0
    @FocusState private var helpFocused: Bool

    private var shown: Int { hovered ?? pinned }

    var body: some View {
        ChoiceBlock("OLD SESSIONS") {
            HStack(alignment: .center, spacing: Space.md) {
                Text("Choose how long each kind of session is kept, and what happens then.")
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
                ForEach(Array(CleanupRule.allRules.enumerated()), id: \.element) { index, reason in
                    ruleRow(reason, index: index)
                    if index < CleanupRule.allRules.count - 1 { SettingsRowDivider() }
                }
                Rectangle().fill(Theme.settingsBorder).frame(height: 1)
                outlook(CleanupRule.allRules[shown])
            }

            let layout = narrow
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.lg))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Space.xl))
            layout {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Days count from a session's last turn. Pinned, open and running sessions are always kept.")
                    Text("When a session matches several rules, the longest wait and the most careful choice win.")
                }
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                ActionButton(title: "Review old sessions", tone: .outlined, icon: "list.clipboard", action: review)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < SettingsRuleMetrics.stackedWidth } action: {
            narrow = $0
        }
        .headerNote(note, alignment: .top, top: Space.md)
        .preference(key: SettingsSaveStatus.Key.self, value: status)
    }

    // "3 of 6 delete on their own, 2 after a wait"
    nonisolated static func count(_ rule: CleanupRule) -> String {
        let rules = CleanupRule.allRules
        return "\(rules.count(where: rule.autoDeletes)) of \(rules.count) delete on their own, "
            + "\(rules.count(where: rule.forces)) after a wait"
    }

    nonisolated static func title(_ reason: CleanupReason?) -> String {
        reason?.title ?? "All other sessions"
    }

    nonisolated static func end(of reason: CleanupReason?, in rule: CleanupRule)
        -> OldSessionLifeline.End {
        switch OldSessionOutcome(of: reason, in: rule) {
        case .delete: .countdown
        case .askThenDelete: .forced(extraDays: rule.force(for: reason).extraDays)
        case .ask: .stays
        }
    }

    // The line a change leaves behind in the note, after the rule's name.
    nonisolated static func saved(_ outcome: OldSessionOutcome, forceDay: Int) -> String {
        switch outcome {
        case .delete: "delete it"
        case .ask: "ask me first"
        case .askThenDelete: "ask, then delete on day \(forceDay)"
        }
    }

    private func ruleRow(_ reason: CleanupReason?, index: Int) -> some View {
        let title = Self.title(reason)
        let rule = settings.cleanupRule
        return OldSessionRuleRow(
            reason: reason, narrow: narrow, shown: shown == index,
            forceDay: rule.forceDay(for: reason),
            onHover: { inside in
                if inside { hovered = index } else if hovered == index { hovered = nil }
            },
            onFocus: { pinned = index },
            onValidityChange: { valid in
                if valid { invalidRows.remove(index) } else { invalidRows.insert(index) }
            },
            onForceValidityChange: { valid in
                if valid { invalidForceRows.remove(index) } else { invalidForceRows.insert(index) }
            },
            days: Binding(get: { rule.age(for: reason) }, set: { days in
                let previous = settings.cleanupRule.age(for: reason)
                guard previous != days else { return }
                setDays(days, for: reason)
                saved("\(title): kept \(counted(days, "day"))", index: index) {
                    setDays(previous, for: reason)
                }
            }),
            outcome: Binding(get: { OldSessionOutcome(of: reason, in: rule) }, set: { outcome in
                let before = settings.cleanupRule
                guard OldSessionOutcome(of: reason, in: before) != outcome else { return }
                let autoDeleted = before.autoDeletes(reason)
                let forced = before.force(for: reason).isOn
                setAutoDelete(outcome == .delete, for: reason)
                // Delete it leaves the stored deadline alone. It has no say while
                // auto-delete is on.
                if outcome != .delete { setForce(for: reason) { $0.isOn = outcome == .askThenDelete } }
                // The deadline field leaves the row with its choice, and takes any
                // unsaved entry with it.
                invalidForceRows.remove(index)
                let day = settings.cleanupRule.forceDay(for: reason)
                saved("\(title): \(Self.saved(outcome, forceDay: day))", index: index) {
                    setAutoDelete(autoDeleted, for: reason)
                    setForce(for: reason) { $0.isOn = forced }
                }
            }),
            extraDays: Binding(get: { rule.force(for: reason).extraDays }, set: { days in
                let previous = settings.cleanupRule.force(for: reason).extraDays
                guard previous != days else { return }
                setForce(for: reason) { $0.extraDays = days }
                saved("\(title): deleted on day \(settings.cleanupRule.forceDay(for: reason))",
                      index: index) {
                    setForce(for: reason) { $0.extraDays = previous }
                }
            }))
    }

    // The one lifeline, at the foot of the card: the outcome in words, then drawn.
    private func outlook(_ reason: CleanupReason?) -> some View {
        let rule = settings.cleanupRule
        let days = rule.age(for: reason)
        let end = Self.end(of: reason, in: rule)
        let words = OldSessionLifeline.outcome(days: days, end: end, plural: reason == nil)
        let risk = end == .countdown && reason?.family == .losesWork ? " " + OldSessionLifeline.riskNote : ""
        return VStack(alignment: .leading, spacing: Space.md) {
            Text("\(Text(Self.title(reason)).fontWeight(.semibold).foregroundStyle(.primary)) \(words)\(Text(risk).foregroundStyle(Theme.attentionText))")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentTransition(.opacity)
                .accessibilityLabel("\(Self.title(reason)) \(words)\(risk)")
            OldSessionLifeline(days: days, end: end)
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sunken)
        .motion(Motion.hover, value: shown)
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

    private func saved(_ message: String, index: Int, undo: @escaping () -> Void) {
        pinned = index
        saves += 1
        let takeBack = {
            undo()
            self.undo = nil
            pinned = index
            saves += 1
            note.show("Last change undone", icon: "arrow.uturn.backward")
            AccessibilityNotification.Announcement("Last change undone. \(outlookWords(index))").post()
        }
        self.undo = takeBack
        note.show(message, icon: "checkmark", action: .init(title: "Undo", handler: takeBack))
        // The sentence over the lifeline is read out with the change, the way a live
        // region would be.
        AccessibilityNotification.Announcement("\(message). \(outlookWords(index))").post()
    }

    private func outlookWords(_ index: Int) -> String {
        let reason = CleanupRule.allRules[index]
        let rule = settings.cleanupRule
        return Self.title(reason) + " " + OldSessionLifeline.outcome(
            days: rule.age(for: reason), end: Self.end(of: reason, in: rule), plural: reason == nil)
    }

    private var status: SettingsSaveStatus? {
        if !invalidRows.isEmpty || !invalidForceRows.isEmpty {
            let range = OldSessions.dayRange
            return SettingsSaveStatus(text: "Enter \(range.lowerBound) to \(range.upperBound) whole days",
                                      isProblem: true, undo: undo, revision: saves)
        }
        return saves == 0 ? nil : SettingsSaveStatus(text: "All changes saved", undo: undo, revision: saves)
    }

    private func showHelp() {
        var dialog = Dialog.notice("How old session rules work", message:
            "Each rule keeps a session for 1 to 30 days after its last turn, or after its import if it has not been used since. Then one of three things happens.\n\n"
            + "Delete it starts the one-hour countdown in the sidebar. You can keep a session during that hour.\n\n"
            + "Ask me first puts the session in the review, where it waits until you decide.\n\n"
            + "Ask, then delete anyway also waits for your OK, but only for 1 to 30 more days. A session still not reviewed by then is deleted. A deadline that is already behind a session never deletes it on the spot. It starts the usual one-hour countdown, and keeping the session in the review stops it.\n\n"
            + "When a session matches several rules, the longest period applies. It is deleted on its own only if every matching rule says Delete it, and after a wait only if every matching rule that asks has a deadline. The latest deadline counts. All other sessions applies only when no other rule matches.\n\n"
            + "Pinned, open and running sessions are excluded. Project snoozes and ask-again-later deferrals still hold off cleanup, and the wait for your OK starts again when they end.")
        dialog.width = FormMetrics.dialogWidth
        dialog.isModal = true
        dialog.onCancel = { helpFocused = true }
        dialog.actions = [.init(label: "Got it", kind: .cancel, handler: { helpFocused = true })]
        dialogs.show(dialog)
    }
}

// One rule as one sentence: what it covers, then "After [5 days] [Ask me first]". Every
// row is one line of the same height, whatever its choice.
private struct OldSessionRuleRow: View {
    let reason: CleanupReason?
    let narrow: Bool
    let shown: Bool
    let forceDay: Int
    let onHover: (Bool) -> Void
    let onFocus: () -> Void
    let onValidityChange: (Bool) -> Void
    let onForceValidityChange: (Bool) -> Void
    @Binding var days: Int
    @Binding var outcome: OldSessionOutcome
    @Binding var extraDays: Int

    @FocusState private var focusedWithin: Bool

    private var title: String { OldSessionsSettings.title(reason) }
    // A rule that deletes work on its own says so in the attention colour.
    private var risky: Bool { reason?.family == .losesWork && outcome == .delete }

    var body: some View {
        let layout = narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.md))
            : AnyLayout(HStackLayout(spacing: Space.lg))
        layout {
            identity
            sentence
                // Stacked, the sentence starts under the name, past the badge.
                .padding(.leading, narrow ? ControlHeight.md + Space.md : 0)
        }
        .padding(Space.lg)
        .background(shown ? Theme.sunken : .clear)
        .contentShape(Rectangle())
        .onPointerHover(onHover)
        .focused($focusedWithin)
        .onChange(of: focusedWithin) { _, focused in if focused { onFocus() } }
        .motion(Motion.hover, value: shown)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var identity: some View {
        HStack(spacing: Space.md) {
            IconBadge(icon: icon, tint: .secondary, side: ControlHeight.md)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                Text(reason?.detail ?? "Used when nothing below applies.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sentence: some View {
        HStack(spacing: Space.md) {
            Text("After")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            DayField(days: $days, accessibilityLabel: "\(title): days kept", validatesEntry: true,
                     onValidityChange: onValidityChange, width: NumberFieldMetrics.twoDigitWidth,
                     revertsOnBlur: true, inlineCorrection: false)
            // The deadline takes its room from the menu button, so the pair keeps one
            // width and every row ends on the same edge.
            HStack(spacing: Space.md) {
                OldSessionOutcomePill(outcome: outcome, risky: risky)
                    .appMenu(showsFocusRing: true) { menu }
                    .accessibilityLabel("\(title): \(outcome.menuTitle)")
                    .appTooltip(risky ? "Deletes work that exists nowhere else" : outcome.reason)
                if outcome == .askThenDelete {
                    DayField(days: $extraDays, range: OldSessions.forceDayRange,
                             accessibilityLabel: "\(title): more days to wait for your OK, deleted on day \(forceDay)",
                             validatesEntry: true, onValidityChange: onForceValidityChange,
                             prefix: "+", width: NumberFieldMetrics.twoDigitWidth,
                             revertsOnBlur: true, warns: true, inlineCorrection: false)
                        .appTooltip("Deleted on day \(forceDay) if you never answer")
                        .transition(.fadeIn)
                }
            }
            .frame(width: SettingsRuleMetrics.choiceWidth)
            .motion(Motion.reveal, value: outcome)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var menu: [MenuEntry] {
        OldSessionOutcome.allCases.map { choice in
            .item(choice.menuTitle, icon: choice.icon, iconTint: OldSessionOutcomePill.tint(choice, risky: false),
                  checked: choice == outcome, subtitle: choice.reason) {
                outcome = choice
            }
        }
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
}

// The menu button of a rule: a glyph in the colour of the risk, then the choice. Kept
// apart from the row so it can read whether its own menu is open.
private struct OldSessionOutcomePill: View {
    let outcome: OldSessionOutcome
    let risky: Bool

    @Environment(\.menuIsOpen) private var open
    @State private var hovering = false

    // Colour means risk only: amber for work deleted without a look, red for a deadline.
    static func tint(_ outcome: OldSessionOutcome, risky: Bool) -> Color {
        switch outcome {
        case .delete: risky ? Theme.attention : Theme.accent
        case .ask: .secondary
        case .askThenDelete: Theme.warningText
        }
    }

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: outcome.icon)
                .foregroundStyle(Self.tint(outcome, risky: risky))
                .contentTransition(.symbolEffect(.replace))
            Text(outcome.title)
                .lineLimit(1)
                .contentTransition(.opacity)
            Spacer(minLength: 0)
            MenuChevron()
        }
        .font(Typography.label)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.lg)
        .frame(maxWidth: .infinity)
        .surface(open || hovering ? Theme.field : Theme.card, cornerRadius: Radius.card,
                 border: open ? Theme.accent.opacity(0.5) : Theme.border)
        .contentShape(Rectangle())
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.reveal, value: open)
        .motion(Motion.control, value: outcome)
        .motion(Motion.control, value: risky)
    }
}

// What becomes of a session under one rule, drawn along its life in one bar: kept,
// then waiting for a yes, then how it ends. The segments are sized to read, not to
// scale, so a rule of one day and a rule of thirty both leave room for their words.
// The words beside it say the same, so the bar is hidden from assistive tech.
struct OldSessionLifeline: View {
    enum End: Equatable {
        // Auto-delete: no wait, straight to the warning hour.
        case countdown
        case forced(extraDays: Int)
        case stays
    }

    let days: Int
    let end: End

    var body: some View {
        HStack(spacing: Space.xxs) {
            GeometryReader { proxy in
                HStack(spacing: Space.xxs) {
                    segment(["Kept \(counted(days, "day"))"], ink: Theme.accent, fill: Theme.accent.opacity(0.15),
                            shape: UnevenRoundedRectangle(topLeadingRadius: Radius.inset,
                                                          bottomLeadingRadius: Radius.inset))
                        .frame(width: end == .countdown
                            ? proxy.size.width
                            : Self.keptShare(days: days, end: end) * proxy.size.width)
                    if end != .countdown {
                        segment(Self.waitLabels(end), ink: Theme.attentionText,
                                fill: Theme.attention.opacity(0.22), shape: Rectangle())
                            // A wait with no end fades out rather than stopping.
                            .mask(LinearGradient(
                                stops: [.init(color: .black, location: 0.45),
                                        .init(color: .black.opacity(end == .stays ? 0 : 1), location: 1)],
                                startPoint: .leading, endPoint: .trailing))
                            .transition(.fadeIn)
                    }
                }
            }
            cap
        }
        .frame(height: SettingsRuleMetrics.lifelineHeight)
        .motion(Motion.draw, value: days)
        .motion(Motion.draw, value: end)
        .accessibilityHidden(true)
    }

    // Takes the longest wording that fits, so a tight segment drops words before it
    // drops the day count.
    private func segment(_ wordings: [String], ink: Color, fill: Color, shape: some Shape) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(wordings, id: \.self) { wording in
                Text(wording)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(ink)
        .padding(.horizontal, Space.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(fill, in: shape)
    }

    // Red when the session is deleted. A session that stays is no risk, so its end is
    // only an outline.
    private var cap: some View {
        let stays = end == .stays
        let shape = UnevenRoundedRectangle(bottomTrailingRadius: Radius.inset,
                                           topTrailingRadius: Radius.inset)
        return HStack(spacing: Space.sm) {
            if let icon = Self.capIcon(end) { Image(systemName: icon) }
            Text(Self.capLabel(days: days, end: end))
                .contentTransition(.numericText())
        }
        .font(Typography.caption.weight(.semibold))
        .foregroundStyle(stays ? Color.secondary : Theme.onFill)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, Space.md)
        .frame(maxHeight: .infinity)
        .background(stays ? Color.clear : Theme.deletion, in: shape)
        .overlay(shape.strokeBorder(stays ? Theme.border : .clear))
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

    // What happens to a session under the rule, to follow the rule's name. Short enough
    // to stay on one line. The rule for all other sessions reads as a plural.
    nonisolated static func outcome(days: Int, end: End, plural: Bool = false) -> String {
        let kept = counted(days, "day")
        let (isDeleted, waits) = plural ? ("are deleted", "wait") : ("is deleted", "waits")
        switch end {
        case .countdown:
            return "\(isDeleted) after \(kept), with a one-hour warning."
        case .forced(let extraDays):
            return "\(waits) for your OK after \(kept), and \(isDeleted) on day \(days + extraDays) if you never answer."
        case .stays:
            return "\(waits) for your OK after \(kept). Nothing is deleted until you decide."
        }
    }

    // Added to the outcome of a rule that deletes work without asking.
    nonisolated static let riskNote = "That work exists nowhere else."

    // Longest first. The last one is allowed to truncate.
    nonisolated static func waitLabels(_ end: End) -> [String] {
        if case .forced(let extraDays) = end {
            let wait = counted(extraDays, "day")
            return ["Waits for your OK, \(wait)", "Waits \(wait)", "+\(wait)"]
        }
        return ["Waits for your OK", "Waits"]
    }

    nonisolated static func capLabel(days: Int, end: End) -> String {
        switch end {
        case .countdown: "Deleted after a one-hour countdown"
        case .forced(let extraDays): "Deleted on day \(days + extraDays)"
        case .stays: "Stays until you decide"
        }
    }

    nonisolated static func capIcon(_ end: End) -> String? {
        switch end {
        case .countdown: "trash"
        case .forced: "hourglass"
        case .stays: nil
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
