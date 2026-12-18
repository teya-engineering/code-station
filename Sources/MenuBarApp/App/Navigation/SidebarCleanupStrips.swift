import SwiftUI
import StationCore

// One line of a cleanup card: what is piled up, what it is, and either how long is left
// before the app acts on its own or a chevron that says the line opens a review. The
// whole line is the button, so the card reads as answers to one question.
struct CleanupLine: View {
    enum Tone {
        case plain
        // Something here waits for a person, so the words wear the amber of attention.
        case attention
        // Something here goes without a yes once its wait runs out, so the line wears
        // the red of a deletion.
        case deletion
    }

    let title: String
    let detail: String
    var tone: Tone = .plain
    var countdownAt: Date? = nil
    // The nearest force delete deadline the line stands for. It shows the time left and
    // a bar that drains as the wait runs out.
    var deadline: ForceDeadline? = nil
    let label: String
    var onHover: (Bool) -> Void = { _ in }
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(title)
                        .font(Typography.label)
                        .foregroundStyle(ink ?? Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .contentTransition(.numericText())
                    Text(detail)
                        .font(Font.mono(Typography.Size.micro))
                        .foregroundStyle(ink.map { $0.opacity(tone == .deletion ? 0.85 : 1) }
                            ?? Color.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: Space.md)
                if let countdownAt {
                    CleanupCountdownLabel(deadline: countdownAt)
                } else if let deadline {
                    CleanupDeadlineLabel(deadline: deadline.at)
                } else {
                    Image(systemName: "chevron.right")
                        .font(Typography.micro)
                        .foregroundStyle(ink ?? Color.secondary)
                        .offset(x: hovering ? Space.xxs : 0)
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone == .deletion ? Theme.deletion.opacity(hovering ? 0.14 : 0)
                        : Color.primary.opacity(hovering ? 0.05 : 0))
            .background(tone == .deletion ? Theme.warningBackground : .clear)
            .overlay(alignment: .leading) {
                if tone == .deletion {
                    Rectangle().fill(Theme.deletion).frame(width: Space.xs)
                }
            }
            .overlay(alignment: .bottom) {
                if let deadline {
                    CleanupDrainBar(deadline: deadline).padding(.leading, Space.xs)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .motion(Motion.hover, value: hovering)
        .onPointerHover {
            hovering = $0
            onHover($0)
        }
        .accessibilityLabel(label)
        .accessibilityValue(deadline.map {
            "\(title), \(detail), in \(CleanupDeadline.phrase(until: $0.at))"
        } ?? "\(title), \(detail)")
    }

    private var ink: Color? {
        switch tone {
        case .plain: nil
        case .attention: Theme.attentionText
        case .deletion: Theme.warningText
        }
    }
}

// The time left before force delete takes a waiting session. It reads in days, hours
// or minutes, so a look every half minute keeps it true. The hourglass turns once the
// deadline is under a day away.
struct CleanupDeadlineLabel: View {
    let deadline: Date
    var size: CGFloat = Typography.Size.micro

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: Space.xs) {
                TurningHourglass(size: size + 1,
                                 turning: CleanupDeadline.isUrgent(until: deadline, now: context.date))
                Text(CleanupDeadline.text(until: deadline, now: context.date))
                    .font(.mono(size, .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .foregroundStyle(Theme.deletion)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Force delete in")
            .accessibilityValue(CleanupDeadline.phrase(until: deadline, now: context.date))
        }
    }
}

// How much of a wait for a yes is left, as a thin bar that empties toward the deadline.
struct CleanupDrainBar: View {
    let deadline: ForceDeadline

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            // Never drawn from nothing: a sliver is left until the session is taken.
            let share = max(0.03, deadline.share(now: context.date))
            Rectangle()
                .fill(Theme.deletion.opacity(0.18))
                .overlay {
                    Rectangle()
                        .fill(Theme.deletion)
                        .scaleEffect(x: share, anchor: .leading)
                }
                .frame(height: Space.xxs)
                .motion(Motion.draw, value: share)
        }
        .accessibilityHidden(true)
    }
}

// The mark a sidebar row wears while its session waits with a force delete deadline:
// an hourglass and the time left, in the red of a deletion.
struct CleanupDeadlineMark: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: Space.xxs) {
                TurningHourglass(colour: Theme.warningText, size: Typography.Size.micro,
                                 turning: false)
                Text(CleanupDeadline.text(until: deadline, now: context.date))
                    .font(.mono(Typography.Size.micro, .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .foregroundStyle(Theme.warningText)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, Space.xxs)
            .background(Theme.warningBackground, in: RoundedRectangle(cornerRadius: Radius.tag))
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}

// Counted down on the second, since the number is a promise about when the app will
// act on its own and a stale one would be a promise it is already breaking.
struct CleanupCountdownLabel: View {
    let deadline: Date
    var size: CGFloat = 10

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = CleanupCountdown.text(until: deadline, now: context.date)
            HStack(spacing: size * 0.4) {
                Image(systemName: "timer")
                    .font(.system(size: size - 1, weight: .semibold))
                Text(text)
                    .font(.mono(size, .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(CleanupCountdown.isUrgent(until: deadline, now: context.date)
                ? Theme.deletion : Theme.accent)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Automatic deletion countdown")
            .accessibilityValue(text)
        }
    }
}

// The card the lines sit in. Amber when everything in it waits for a person, plain
// otherwise, so the colour of the card says whether the app will act on its own.
private struct CleanupCard<Content: View>: View {
    var isUrgent = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .surface(isUrgent ? Theme.attention.opacity(0.10) : Theme.field, cornerRadius: Radius.card,
                     border: isUrgent ? Theme.attention.opacity(0.45) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card))
    }
}

// MARK: - Old sessions

// Everything cleanup has to say, in one card. The top line is the promise: what goes when
// the countdown ends. The red line under it is the warning: what goes without a yes once
// its force delete day comes. The bottom line is the standing question: what waits for a
// yes with no end. Each line opens the list that answers it. Hovering a line lights up
// the sidebar rows it is talking about, so the numbers are never abstract.
struct CleanupStrip: View {
    let status: OldSessionSweep.Status
    let onReview: (CleanupHighlight) -> Void
    // The rows a hovered line names, or nil once the pointer leaves.
    var onHighlight: (CleanupHighlight?) -> Void = { _ in }

    var body: some View {
        let deletion = status.deletion
        let forced = status.forced
        let parked = status.waiting
        if deletion == nil && forced.isEmpty && parked.isEmpty {
            if status.swept > 0 {
                Text("Nothing old is left. Sessions are checked again every hour.")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Space.xs)
                    .transition(.fadeIn)
            }
        } else {
            CleanupCard(isUrgent: deletion == nil && forced.isEmpty) {
                if let deletion {
                    CleanupLine(title: Self.deletionTitle(deletion),
                                detail: Self.deletionDetail(deletion),
                                countdownAt: deletion.at,
                                label: "Review what the sweep will delete",
                                onHover: { onHighlight($0 ? .goes : nil) },
                                action: { onReview(.goes) })
                }
                if let deadline = forced.first?.deadline {
                    CleanupLine(title: Self.forcedTitle(forced),
                                detail: Self.forcedDetail(forced),
                                tone: .deletion,
                                deadline: deadline,
                                label: "Review sessions that will be deleted without review",
                                onHover: { onHighlight($0 ? .deadline : nil) },
                                action: { onReview(.deadline) })
                        .transition(.fold)
                }
                if deletion != nil && forced.isEmpty && !parked.isEmpty {
                    Rectangle()
                        .fill(Theme.attention.opacity(0.35))
                        .frame(height: 1)
                }
                if !parked.isEmpty {
                    CleanupLine(title: Self.waitingTitle(parked),
                                detail: Self.waitingDetail(parked),
                                tone: .attention,
                                label: "Review sessions waiting for your OK",
                                onHover: { onHighlight($0 ? .waits : nil) },
                                action: { onReview(.waits) })
                        .background(deletion == nil && forced.isEmpty
                                    ? .clear : Theme.attention.opacity(0.10))
                        .transition(.fold)
                }
            }
            .transition(.fold)
        }
    }

    // "7 will be deleted"
    nonisolated static func deletionTitle(_ deletion: OldSessionSweep.Deletion) -> String {
        "\(deletion.total) will be deleted"
    }

    // "6 sessions, 1 worktree"
    nonisolated static func deletionDetail(_ deletion: OldSessionSweep.Deletion) -> String {
        var parts: [String] = []
        if deletion.sessions > 0 { parts.append(counted(deletion.sessions, "session")) }
        if deletion.worktrees > 0 { parts.append(counted(deletion.worktrees, "worktree")) }
        return parts.joined(separator: ", ")
    }

    // "2 will be deleted"
    nonisolated static func forcedTitle(_ forced: [OldSessionSweep.Parked]) -> String {
        "\(forced.count) will be deleted"
    }

    // "without review · 2 hold work"
    nonisolated static func forcedDetail(_ forced: [OldSessionSweep.Parked]) -> String {
        let work = forced.count { $0.family == .losesWork }
        var parts = ["without review"]
        if work > 0 { parts.append("\(work) \(work == 1 ? "holds" : "hold") work") }
        return parts.joined(separator: " · ")
    }

    nonisolated static func waitingTitle(_ parked: [OldSessionSweep.Parked]) -> String {
        "\(parked.count) waiting for your OK"
    }

    // "5 hold work · 2 not seen yet"
    nonisolated static func waitingDetail(_ parked: [OldSessionSweep.Parked]) -> String {
        let work = parked.count { $0.family == .losesWork }
        let review = parked.count { $0.reasons.isEmpty }
        let unseen = parked.count - work - review
        var parts: [String] = []
        if work > 0 { parts.append("\(work) \(work == 1 ? "holds" : "hold") work") }
        if unseen > 0 { parts.append("\(unseen) not seen yet") }
        if review > 0 { parts.append("\(review) for review") }
        return parts.joined(separator: " · ")
    }
}

// Which line of the strip is meant: the rows it lights up under the pointer, and the list
// it opens on a click.
enum CleanupHighlight: Equatable {
    case goes
    // Waiting with a force delete deadline.
    case deadline
    case waits
}

// With automatic cleanup off the app never deletes on its own, so the strip is only an
// offer to review what has gone quiet.
struct OldSessionsOfferStrip: View {
    let summary: OldSessionsWatch.Summary
    let onReview: () -> Void

    var body: some View {
        CleanupCard {
            CleanupLine(title: Self.title(summary),
                        detail: Self.detail(summary),
                        label: "Review old sessions",
                        action: onReview)
        }
    }

    nonisolated static func title(_ summary: OldSessionsWatch.Summary) -> String {
        "\(counted(summary.sessions, "old session"))"
    }

    // "Automatic cleanup is off · 1 would lose work", so a quiet strip is never a mystery.
    nonisolated static func detail(_ summary: OldSessionsWatch.Summary) -> String {
        var parts = ["Automatic cleanup is off"]
        if summary.losesWork > 0 { parts.append("\(summary.losesWork) would lose work") }
        if summary.snoozedProjects > 0 {
            parts.append("\(counted(summary.snoozedProjects, "project")) snoozed")
        }
        return parts.joined(separator: " · ")
    }
}

// What the old sessions strip knows, kept apart from the sidebar that shows it because
// measuring it reads every session's worktrees off disk. That is far too slow to do while
// the sidebar draws, so it runs on its own clock and the strip reads whatever the last
// pass settled on.
@MainActor
@Observable
final class OldSessionsWatch {
    struct Summary: Equatable {
        var sessions = 0
        var losesWork = 0
        // Projects whose snooze is holding old sessions back. A snooze over a project
        // with nothing old to hide is not worth a line in the strip.
        var snoozedProjects = 0
    }

    // What the strip is standing on. A pass is worth running again only when one of these
    // has moved, which is what keeps the disk reads off every redraw.
    struct RefreshRule: Equatable {
        struct Session: Equatable {
            let id: UUID
            let isBusy: Bool
            let isOpen: Bool
            let cleanupActivity: Date
            let reasons: [CleanupReason]
        }

        let cleanupRule: CleanupRule
        let oldSessions: [Session]
        let nextOldAt: Date?
    }

    private static let refreshInterval: TimeInterval = 3_600

    private(set) var summary = Summary()

    func rule(store: ProjectStore, runner: SessionRunner, cleanupRule: CleanupRule) -> RefreshRule {
        let sessions = store.sidebarSessions
        return RefreshRule(
            cleanupRule: cleanupRule,
            oldSessions: OldSessions.olderThan(cleanupRule.minimumDays, in: sessions,
                                               snoozedUntil: { store.snoozeDeadline(for: $0) })
                .map {
                    RefreshRule.Session(id: $0.id,
                                        isBusy: runner.isBusy($0.id),
                                        isOpen: store.selection == .session($0.id),
                                        cleanupActivity: $0.cleanupActivity,
                                        reasons: OldSessionSweep.reasons(of: $0, cost: nil, store: store, now: Date()))
                },
            nextOldAt: OldSessions.nextOldAt(cleanupRule.minimumDays, in: sessions,
                                             snoozedUntil: { store.snoozeDeadline(for: $0) }))
    }

    func watch(store: ProjectStore, runner: SessionRunner, cleanupRule: CleanupRule) async {
        while !Task.isCancelled {
            await refresh(store: store, runner: runner, cleanupRule: cleanupRule)
            let now = Date()
            let hourly = now.addingTimeInterval(Self.refreshInterval)
            // The earliest snooze deadline counts as well, so the strip wakes up on the
            // minute a project comes back rather than at the next hourly pass.
            let nextOld = OldSessions.nextOldAt(
                cleanupRule.minimumDays, in: store.sidebarSessions, now: now,
                snoozedUntil: { store.snoozeDeadline(for: $0) })
            let next = min(hourly, nextOld ?? .distantFuture)
            do {
                try await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
            } catch {
                return
            }
        }
    }

    private func refresh(store: ProjectStore, runner: SessionRunner, cleanupRule: CleanupRule) async {
        let old = OldSessions.olderThan(cleanupRule.minimumDays, in: store.sidebarSessions)
            .filter { !runner.isBusy($0.id) && store.selection != .session($0.id) }
        var snoozedProjects: Set<UUID> = []
        var losesWork = 0
        var count = 0
        for session in old {
            guard !Task.isCancelled else { return }
            let cost = await SessionCost.settledCost(
                worktrees: store.checkoutProjects(for: session).compactMap(\.ownedWorktreePath),
                design: store.designCost(for: session))
            let reasons = OldSessionSweep.reasons(of: session, cost: cost, store: store, now: Date())
            guard cleanupRule.isOld(session, reasons: reasons) else { continue }
            if ProjectSnooze.isActive(store.snoozeDeadline(for: session)) {
                snoozedProjects.insert(session.projectID)
                continue
            }
            count += 1
            if cost.losesWork { losesWork += 1 }
        }
        guard !Task.isCancelled else { return }
        summary = Summary(sessions: count,
                          losesWork: losesWork,
                          snoozedProjects: snoozedProjects.count)
    }
}

// MARK: - Orphaned worktrees

// A worktree whose session is gone keeps its whole checkout on disk, and nothing else in
// the app mentions it. When cleanup does not look after orphans, this is the only place
// one is ever named, and pruning is always a click and a yes.
struct OrphanedWorktreesStrip: View {
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(OrphanedWorktreeMonitor.self) private var monitor

    var body: some View {
        let worktrees = monitor.worktrees
        let bytes = worktrees.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let size = bytes > 0 ? bytes.formatted(.byteCount(style: .file)) : "No disk usage"

        return CleanupCard(isUrgent: true) {
            CleanupLine(title: counted(worktrees.count, "orphaned worktree"),
                        detail: "No session · \(size)",
                        tone: .attention,
                        label: "Prune orphaned worktrees",
                        action: { confirmPrune(worktrees) })
                .disabled(monitor.isPruning)
                .opacity(monitor.isPruning ? 0.55 : 1)
        }
    }

    private func confirmPrune(_ worktrees: [OrphanedWorktree]) {
        guard !worktrees.isEmpty else { return }
        dialogs.show(OrphanedWorktreePruning.confirmation(for: worktrees) {
            Task { await prune(worktrees) }
        })
    }

    private func prune(_ worktrees: [OrphanedWorktree]) async {
        let result = await monitor.prune(worktrees, in: store)
        guard !result.failures.isEmpty else { return }
        dialogs.show(.notice("Could not prune some worktrees",
                             message: result.failures.map(\.message).joined(separator: "\n")))
    }
}

// MARK: - Empty workspaces

// The warning hour for workspaces that remove themselves once they sit empty. Nothing in
// them is lost, but the countdown is still shown, so a workspace never vanishes unseen.
// The line opens the workspace, where "Keep for good" stops it.
struct EmptyWorkspacesStrip: View {
    let removal: EmptyWorkspaceSweep.Removal
    let onOpen: (UUID) -> Void

    @Environment(ProjectStore.self) private var store

    var body: some View {
        let names = removal.workspaces.compactMap { store.workspace($0)?.name }
        CleanupCard(isUrgent: true) {
            CleanupLine(title: Self.title(count: removal.workspaces.count),
                        detail: Self.detail(names: names),
                        tone: .attention,
                        countdownAt: removal.at,
                        label: "Show the empty workspace that will be removed",
                        action: { if let first = removal.workspaces.first { onOpen(first) } })
        }
    }

    // "1 empty workspace will be removed"
    nonisolated static func title(count: Int) -> String {
        "\(counted(count, "empty workspace")) will be removed"
    }

    // "Fix flaky login tests · projects stay"
    nonisolated static func detail(names: [String]) -> String {
        names.count == 1 ? "\(names[0]) · projects stay" : "Their projects stay"
    }
}
