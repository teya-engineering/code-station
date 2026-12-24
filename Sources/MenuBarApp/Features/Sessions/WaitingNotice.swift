import SwiftUI
import StationCore

// The way out of a wait that has no end of its own. A held-open turn is correct behaviour
// and usually short, but nothing bounds it: a dev server or a watcher keeps the turn alive
// for as long as it runs, and from the outside that is indistinguishable from a hang. Past
// a few minutes the wait names itself and offers the only two answers there are.
struct WaitingNotice: View {
    @Environment(\.textScale) private var textScale

    let since: Date
    let tasks: [StationCore.BackgroundTask]
    // Set once the tasks have been silent past the runner's deadline. The session then
    // reads NEEDS YOU, so the card has to say that it is the thing asking, not go on
    // reading like calm progress.
    let quietSince: Date?
    private var isStale: Bool { quietSince != nil }
    // The work the check-in was set to watch has already reported back, so the only
    // thing the turn is waiting on is a timer the agent forgot to call off.
    let onLeftoverWakeup: Bool
    let agentTitle: String
    // Looked up rather than passed in already resolved: the answer costs a walk back
    // through the transcript, and the card is only on screen after minutes of waiting.
    let command: (StationCore.BackgroundTask) -> String?
    let onKeepWaiting: () -> Void
    let onEnd: () -> Void

    // Short waits are ordinary - a build, a test run - and a card under every one of them
    // would be noise. This is about the ones that are not going to end on their own.
    private static let showAfter: TimeInterval = 3 * 60

    var body: some View {
        // Five seconds is fine for something that appears once after minutes, and it keeps
        // the transcript from redrawing every second for a card that is not counting.
        TimelineView(.periodic(from: .now, by: 5)) { context in
            if context.date.timeIntervalSince(since) >= Self.showAfter {
                card
            }
        }
    }

    // Read while the card draws, so the stale title counts up with the five second tick.
    private var title: String {
        if let quietSince {
            let quiet = RelativeTime.duration(since: quietSince)
            return tasks.count == 1 ? "Task quiet for \(quiet)" : "\(tasks.count) tasks quiet for \(quiet)"
        }
        if onLeftoverWakeup { return "Only a leftover check-in is left" }
        return tasks.count == 1 ? "Waiting on a background task" : "Waiting on \(tasks.count) background tasks"
    }

    private var consequence: String {
        if onLeftoverWakeup { return "Ending the turn cancels the check-in." }
        return tasks.count == 1 ? "Ending the turn also stops this task." : "Ending the turn also stops these tasks."
    }

    private var explainer: String {
        if isStale {
            return tasks.count == 1
                ? "It may be stuck. Keep waiting to check again later, or end the turn to stop it."
                : "They may be stuck. Keep waiting to check again later, or end the turn to stop them."
        }
        if onLeftoverWakeup {
            return "The work it was set to check on has finished, so it has nothing left to do. End the turn to cancel it, or send a message."
        }
        return tasks.count == 1
            ? "\(agentTitle) has replied and will resume when this finishes. Ending the turn stops it. You can also send a message."
            : "\(agentTitle) has replied and will resume when these finish. Ending the turn stops them. You can also send a message."
    }

    // The icon column the task rows and the explainer line up under.
    private var indent: CGFloat { 24 * textScale }

    // Sized like a tool-call group rather than a dialog: the card sits in the transcript
    // for as long as the wait lasts, and anything louder pulls the eye off the reply above.
    private var card: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.md) {
                    heading
                    if !isStale { elapsed.fixedSize() }
                    Spacer(minLength: Space.lg)
                    actions
                }
                VStack(alignment: .leading, spacing: Space.md) {
                    HStack(spacing: Space.md) {
                        heading
                        if !isStale { elapsed.fixedSize() }
                    }
                    actions.padding(.leading, indent)
                }
                VStack(alignment: .leading, spacing: Space.md) {
                    heading
                    if !isStale { elapsed.padding(.leading, indent) }
                    actions.padding(.leading, indent)
                }
            }
            .frame(minHeight: 28 * textScale)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    WaitingTaskRow(task: task, command: command(task),
                                   notNeeded: onLeftoverWakeup && !isStale)
                }
            }
            .padding(.leading, indent)
            Text(explainer)
                .font(.system(size: Typography.Size.detail * textScale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, indent)
                .contentTransition(.opacity)
        }
        .padding(.vertical, Space.md)
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .motion(Motion.reveal, value: isStale)
        .motion(Motion.reveal, value: onLeftoverWakeup)
        .onAppear { AccessibilityNotification.Announcement(title).post() }
        .onChange(of: isStale) { _, stale in
            if stale { AccessibilityNotification.Announcement(title).post() }
        }
    }

    private var heading: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "clock")
                .font(.system(size: Typography.Size.body * textScale, weight: .medium))
                .foregroundStyle(Theme.attentionText)
                .frame(width: 14 * textScale)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: Typography.Size.body * textScale, weight: .semibold))
                .contentTransition(.opacity)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var elapsed: some View {
        Text("Last reply \(RelativeTime.duration(since: since)) ago")
            .font(.system(size: Typography.Size.detail * textScale))
            .foregroundStyle(.secondary)
    }

    private var actions: some View {
        HStack(spacing: Space.md) {
            ActionButton(title: "End turn", tone: .outlined,
                         height: 26 * textScale, size: 12 * textScale, action: onEnd)
                .help(consequence)
                .accessibilityHint(consequence)
            ActionButton(title: "Keep waiting", tone: .dark,
                         height: 26 * textScale, size: 12 * textScale, action: onKeepWaiting)
                .accessibilityHint("Dismiss this notice for the current wait.")
        }
        .fixedSize()
    }
}

private struct WaitingTaskRow: View {
    @Environment(\.textScale) private var textScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var hovering = false
    @FocusState private var focused: Bool
    let task: StationCore.BackgroundTask
    let command: String?
    let notNeeded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            if command != nil {
                Button { expanded.toggle() } label: { row }
                    .buttonStyle(.plain)
                    .focused($focused)
                    .onPointerHover { hovering = $0 }
                    .overlay(RoundedRectangle(cornerRadius: Radius.inset)
                        .stroke(focused ? Theme.accent : .clear, lineWidth: 2))
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                    .accessibilityHint("Shows the command for \(task.label)")
            } else {
                row.accessibilityElement(children: .combine)
            }
            if expanded, let command {
                (Text("$ ").foregroundStyle(Theme.terminalDim)
                    + Text(command).foregroundStyle(Theme.terminalText))
                    .font(.mono(11.5 * textScale))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.md)
                    .background(Theme.terminal, in: RoundedRectangle(cornerRadius: Radius.inset))
                    .padding(.leading, 14 * textScale)
                    .padding(.bottom, Space.xs)
                    .transition(reduceMotion ? AnyTransition.opacity.animation(Motion.reveal) : .fold)
            }
        }
        .smoothlyResizes(when: expanded)
    }

    private var row: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "chevron.right")
                .font(.system(size: Typography.Size.micro * textScale, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .motion(Motion.control, value: expanded)
                .frame(width: 8 * textScale)
                .opacity(command == nil ? 0 : 1)
                .accessibilityHidden(true)
            Text(task.label)
                .font(.mono(12.5 * textScale))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: Space.xs) {
                Circle().fill(notNeeded ? Theme.border : Theme.attention).frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(notNeeded ? "Not needed" : "Pending")
                    .contentTransition(.opacity)
            }
            .font(.system(size: Typography.Size.caption * textScale))
            .foregroundStyle(notNeeded ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.attentionText))
            .motion(Motion.control, value: notNeeded)
            .fixedSize()
        }
        .padding(.horizontal, Space.sm)
        .frame(minHeight: 26 * textScale)
        .background(hovering ? Theme.sunken : .clear, in: RoundedRectangle(cornerRadius: Radius.inset))
        .motion(Motion.hover, value: hovering)
        .contentShape(Rectangle())
        .padding(.leading, -6)
    }
}
