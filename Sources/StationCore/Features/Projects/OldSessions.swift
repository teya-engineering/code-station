import Foundation

// Sessions pile up: every question asked in passing leaves one behind, and the ones that
// ran in a worktree leave a checkout on disk as well. Nothing here ever deletes on its
// own - it only works out what has gone quiet, so the app can offer to clear it.
package enum OldSessions {
    package static let dayRange = 1...30
    package static let defaultDays = 3

    package static func resolvedDays(_ days: Int) -> Int {
        min(max(days, dayRange.lowerBound), dayRange.upperBound)
    }

    // How many more days a session waits for a yes before force delete takes it. Never
    // under one, so the wait is always shown before it ends.
    package static let forceDayRange = 1...30
    package static let defaultForceDays = 2

    package static func resolvedForceDays(_ days: Int) -> Int {
        min(max(days, forceDayRange.lowerBound), forceDayRange.upperBound)
    }

    // A session whose project is snoozed is not old, whatever its last turn says. The
    // deadline is asked for per session rather than read from a project here, so the
    // sheet can leave it out and keep showing what a snooze has taken from the count.
    package typealias SnoozeDeadline = (ChatSession) -> Date?

    // A pinned session is never old: pinning is how a session is kept for good. One the
    // person asked to hear about later is kept until that date. Unread and snoozed
    // sessions do go old: they are not deleted on their own, but they are shown, so
    // nothing sits out of sight forever.
    package static func olderThan(_ days: Int, in sessions: [ChatSession], now: Date = Date(),
                          snoozedUntil: SnoozeDeadline = { _ in nil }) -> [ChatSession] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return sessions
            .filter {
                !isKept($0, now: now) && $0.cleanupActivity < cutoff
                    && !ProjectSnooze.isActive(snoozedUntil($0), now: now)
            }
            .sorted { $0.cleanupActivity < $1.cleanupActivity }
    }

    package static func isKept(_ session: ChatSession, now: Date = Date()) -> Bool {
        session.isPinned || isDeferred(session, now: now)
    }

    package static func isDeferred(_ session: ChatSession, now: Date = Date()) -> Bool {
        guard let until = session.cleanupDeferredUntil else { return false }
        return until > now
    }

    // How long "ask again later" keeps a session or a worktree out of cleanup.
    package static let deferral: TimeInterval = 7 * 86_400

    // Candidates for the review sheet. The sheet checks worktrees before applying each
    // session's full age rule. A snoozed project stays in so its snooze can be taken back.
    @MainActor
    package static func reviewable(rule: CleanupRule, store: ProjectStore, runner: SessionRunner)
        -> [ChatSession] {
        olderThan(rule.minimumDays, in: store.userSessions)
            .filter { !runner.state($0.id).isBusy && store.selection != .session($0.id) }
    }

    // When the list changes next: either a session goes quiet for long enough, or a
    // project snooze or an "ask again later" runs out and hands its sessions back.
    package static func nextOldAt(_ days: Int, in sessions: [ChatSession], now: Date = Date(),
                          snoozedUntil: SnoozeDeadline = { _ in nil }) -> Date? {
        let age = Double(days) * 86_400
        let turningOld = sessions.filter { !isKept($0, now: now) }
            .map { $0.cleanupActivity.addingTimeInterval(age) }
        let waking = sessions.compactMap(snoozedUntil)
            + sessions.filter { !$0.isPinned }.compactMap(\.cleanupDeferredUntil)
        return (turningOld + waking)
            .filter { $0 > now }
            .min()
    }
}

// What can hold an old session back for a yes. Each one is either work that deleting
// would throw away, or something the person has not looked at yet. The family decides
// where a session is grouped and what colour its chips are.
package enum CleanupReason: String, CaseIterable, Codable, Sendable, Identifiable {
    case uncommittedChanges
    case unpushedCommits
    case unbuiltDesign
    case unread
    case snoozed

    package enum Family: Equatable {
        case losesWork
        case notLookedAt
    }

    package var id: Self { self }

    package var family: Family {
        switch self {
        case .uncommittedChanges, .unpushedCommits, .unbuiltDesign: .losesWork
        case .unread, .snoozed: .notLookedAt
        }
    }

    package var title: String {
        switch self {
        case .uncommittedChanges: "Uncommitted changes"
        case .unpushedCommits: "Commits not pushed"
        case .unbuiltDesign: "Design never built"
        case .unread: "Reply not read"
        case .snoozed: "Snoozed"
        }
    }

    package var detail: String {
        switch self {
        case .uncommittedChanges: "Deleting would throw the changes away."
        case .unpushedCommits: "Its commits exist nowhere else."
        case .unbuiltDesign: "Its design files are the only copy."
        case .unread: "A reply is waiting for you to look at it."
        case .snoozed: "Sessions you put aside for later."
        }
    }

    // The reasons a session has that need no git to know.
    package static func attention(isUnread: Bool, isSnoozed: Bool) -> [CleanupReason] {
        (isUnread ? [.unread] : []) + (isSnoozed ? [.snoozed] : [])
    }
}

// The end a rule can put to the wait for a yes. The days are kept while the switch is
// off, so turning it back on brings the same deadline back.
package struct ForceDelete: Equatable, Sendable {
    package var isOn = false
    // Counted from the day the session turns old, not from its last turn, so moving
    // "old after" moves the deadline with it.
    package var extraDays = OldSessions.defaultForceDays
}

// When a waiting session stops waiting: the wait began at `from` and ends at `at`.
package struct ForceDeadline: Equatable, Sendable {
    package let from: Date
    package let at: Date

    package init(from: Date, at: Date) {
        self.from = from
        self.at = at
    }

    package func isDue(now: Date = Date()) -> Bool { now >= at }

    // How much of the wait is left, from one down to nothing.
    package func share(now: Date = Date()) -> Double {
        let whole = at.timeIntervalSince(from)
        guard whole > 0 else { return 0 }
        return min(1, max(0, at.timeIntervalSince(now) / whole))
    }
}

// The default applies only when no conditions match. Matching conditions keep the
// longest age and each must allow deletion before a countdown can start. A rule that
// asks for review can still end the wait with a force delete day.
package struct CleanupRule: Equatable, Sendable {
    // Applies only to sessions without conditions and to opted-in clean orphans.
    package var deletesOnItsOwn: Bool
    package var asked: Set<CleanupReason>
    package var includesOrphans: Bool
    package var days: Int = OldSessions.defaultDays
    package var conditionDays: [CleanupReason: Int] = [:]
    // Keyed by condition, with nil for the default rule.
    package var force: [CleanupReason?: ForceDelete] = [:]

    package init(deletesOnItsOwn: Bool, asked: Set<CleanupReason>, includesOrphans: Bool, days: Int = OldSessions.defaultDays, conditionDays: [CleanupReason: Int] = [:], force: [CleanupReason?: ForceDelete] = [:]) {
        self.deletesOnItsOwn = deletesOnItsOwn
        self.asked = asked
        self.includesOrphans = includesOrphans
        self.days = days
        self.conditionDays = conditionDays
        self.force = force
    }

    package static let askedByDefault = Set(CleanupReason.allCases)
    // Every rule in the order the settings list them: the default, then each condition.
    package static let allRules: [CleanupReason?] = [nil] + CleanupReason.allCases

    package var minimumDays: Int {
        ([age(for: nil)] + CleanupReason.allCases.map { age(for: $0) }).min() ?? days
    }

    package var hasAutomaticDeletion: Bool {
        Self.allRules.contains { autoDeletes($0) || forces($0) }
    }

    package func autoDeletes(_ reason: CleanupReason?) -> Bool {
        reason.map { !asks($0) } ?? deletesOnItsOwn
    }

    package func force(for reason: CleanupReason?) -> ForceDelete {
        var force = self.force[reason] ?? ForceDelete()
        force.extraDays = OldSessions.resolvedForceDays(force.extraDays)
        return force
    }

    // Auto-delete already takes the session after its countdown, so a rule with it on
    // has no wait for force delete to end.
    package func forces(_ reason: CleanupReason?) -> Bool {
        !autoDeletes(reason) && force(for: reason).isOn
    }

    // The day, counted from the last turn, on which the rule stops waiting.
    package func forceDay(for reason: CleanupReason?) -> Int {
        age(for: reason) + force(for: reason).extraDays
    }

    package func age(for reason: CleanupReason?) -> Int {
        OldSessions.resolvedDays(reason.flatMap { conditionDays[$0] } ?? days)
    }

    package func age(matching reasons: [CleanupReason]) -> Int {
        reasons.map { age(for: $0) }.max() ?? age(for: nil)
    }

    package func isOld(_ session: ChatSession, reasons: [CleanupReason], now: Date = Date()) -> Bool {
        session.cleanupActivity < now.addingTimeInterval(-Double(age(matching: reasons)) * 86_400)
    }

    package func asks(_ reason: CleanupReason) -> Bool {
        asked.contains(reason)
    }

    package func held(_ reasons: [CleanupReason]) -> [CleanupReason] {
        reasons.filter(asks)
    }

    package func automaticallyDeletes(_ reasons: [CleanupReason]) -> Bool {
        reasons.isEmpty ? deletesOnItsOwn : held(reasons).isEmpty
    }

    // The rules that make a session with these reasons wait for a yes.
    package func holding(_ reasons: [CleanupReason]) -> [CleanupReason?] {
        if reasons.isEmpty { return deletesOnItsOwn ? [] : [nil] }
        return held(reasons)
    }

    // When the wait for a yes ends, or nil when it never does. One rule without a
    // deadline is enough to keep the session, and of several deadlines the latest
    // counts. A session kept until a date starts its wait over from that date, so
    // keeping one never hands it straight to the next sweep.
    package func forceDeadline(for session: ChatSession, reasons: [CleanupReason],
                       keptUntil: Date? = nil) -> ForceDeadline? {
        let holding = holding(reasons)
        guard !holding.isEmpty, holding.allSatisfy(forces) else { return nil }
        return holding.map { reason in
            let turnsOld = session.cleanupActivity
                .addingTimeInterval(Double(age(for: reason)) * 86_400)
            let from = max(turnsOld, keptUntil ?? .distantPast)
            return ForceDeadline(
                from: from,
                at: from.addingTimeInterval(Double(force(for: reason).extraDays) * 86_400))
        }.max { $0.at < $1.at }
    }

    // Whether the sweep may take the session: every matching rule allows it, or the
    // wait for a yes has run out.
    package func deletes(_ session: ChatSession, reasons: [CleanupReason], keptUntil: Date? = nil,
                 now: Date = Date()) -> Bool {
        automaticallyDeletes(reasons)
            || forceDeadline(for: session, reasons: reasons, keptUntil: keptUntil)?
                .isDue(now: now) == true
    }
}

// An extra day before one project's old sessions are offered for deletion or taken by
// the unattended sweep. Snooze is the third answer the review sheet can give - "not this
// project, not yet" - without moving the global threshold or pinning sessions one by one.
package enum ProjectSnooze {
    package static let step: TimeInterval = 86_400

    package static func isActive(_ deadline: Date?, now: Date = Date()) -> Bool {
        guard let deadline else { return false }
        return deadline > now
    }

    // Each press adds a day to the deadline the project already has, so a second press
    // extends the snooze instead of restarting it from today.
    package static func extended(_ deadline: Date?, now: Date = Date()) -> Date {
        max(now, deadline ?? now).addingTimeInterval(step)
    }

    // Days still to run, rounded up: the sidebar badge shows "1d" through the final day
    // rather than dropping to nothing while the sessions are still held back.
    package static func remainingDays(until deadline: Date, now: Date = Date()) -> Int {
        max(1, Int(ceil(deadline.timeIntervalSince(now) / step)))
    }

    package static func badge(until deadline: Date, now: Date = Date()) -> String {
        "\(remainingDays(until: deadline, now: now))d"
    }

    // "15 Sep", the day the sessions come back.
    package static func wakeDay(_ deadline: Date) -> String {
        deadline.formatted(.dateTime.day().month(.abbreviated))
    }

    // "code-station snoozed until tomorrow", or "snoozed for 2 days" once pressed twice.
    package static func title(_ projectName: String, until deadline: Date, now: Date = Date()) -> String {
        let days = remainingDays(until: deadline, now: now)
        let when = days == 1 ? "until tomorrow" : "for \(counted(days, "day"))"
        return "\(projectName) snoozed \(when)"
    }

    // "2 sessions · back on 15 Sep"
    package static func detail(sessions: Int, until deadline: Date) -> String {
        "\(counted(sessions, "session")) · back on \(wakeDay(deadline))"
    }
}

// What deleting one session would actually do. The worktree side of it can only be
// answered by git, so it starts as "not looked at yet" and is filled in once the review
// sheet has asked.
package enum SessionOutcome: Equatable {
    // No worktree, or one that is no longer on disk: only the conversation goes.
    case historyOnly
    case checking
    case checkFailed
    case worktreeRemoved
    // Uncommitted work in the worktree, which deleting would take with it.
    case wouldLoseWork(added: Int, removed: Int)

    package var label: String {
        switch self {
        case .historyOnly: "history only"
        case .checking: "checking…"
        case .checkFailed: "check failed"
        case .worktreeRemoved: "will remove worktree"
        case .wouldLoseWork: "would lose work"
        }
    }

    // Costs nothing but the conversation. Only these arrive ticked, and only these are
    // ever cleared without being asked about. A worktree counts as one of them once git
    // has said it is clean, never while the answer is still coming.
    package var losesNothing: Bool {
        self == .historyOnly || self == .worktreeRemoved
    }

    package var canSelect: Bool {
        self != .checking && self != .checkFailed
    }

    package var losesWork: Bool {
        if case .wouldLoseWork = self { return true }
        return false
    }
}

// What the generated Design files of a session are worth. They sit outside git, so what
// happens to them is decided here rather than by what git says about the worktree.
package enum DesignCost: Equatable {
    case absent
    // The design was handed over and turned into code, so the files are a record of
    // something the worktree already holds.
    case implemented
    // Never built, which makes these files the only copy of that work.
    case unimplemented
}

// The whole cost of removing a session: what git can answer about the worktree, and what
// the design behind the session is worth.
package struct SessionRemovalCost: Equatable {
    package let worktree: SessionOutcome
    package let design: DesignCost
    // Commits in the worktrees that no remote has. The branch is usually kept when the
    // worktree goes, but it is still the only copy, so it is a reason to ask.
    package var unpushedCommits = 0

    package init(worktree: SessionOutcome, design: DesignCost, unpushedCommits: Int = 0) {
        self.worktree = worktree
        self.design = design
        self.unpushedCommits = unpushedCommits
    }

    // Before anything has been looked at. Nothing can be ticked from here, and the row
    // says so, which is what a session shows while its cost is still being worked out.
    package static let unchecked = SessionRemovalCost(worktree: .checking, design: .absent)

    package var label: String {
        guard worktree.canSelect else { return worktree.label }
        return switch design {
        case .absent: worktree.label
        case .implemented: worktree.losesWork ? worktree.label : "will remove design files"
        case .unimplemented: worktree.losesWork
            ? "would delete unbuilt design and changes" : "would delete unbuilt design"
        }
    }

    package var losesNothing: Bool {
        worktree.losesNothing && design != .unimplemented
    }

    // Something on disk goes with the session, but nothing that cannot be got back: a
    // clean worktree, or the files of a design that has already become code.
    package var removesFiles: Bool {
        worktree == .worktreeRemoved || design == .implemented
    }

    package var canSelect: Bool {
        worktree.canSelect
    }

    package var losesWork: Bool {
        worktree.losesWork || design == .unimplemented
    }

    package var reasons: [CleanupReason] {
        var reasons: [CleanupReason] = []
        if worktree.losesWork { reasons.append(.uncommittedChanges) }
        if unpushedCommits > 0 { reasons.append(.unpushedCommits) }
        if design == .unimplemented { reasons.append(.unbuiltDesign) }
        return reasons
    }
}

// What deleting a session would cost, as git answers it. The review sheet and the
// unattended sweep both ask this, so a box that arrives ticked and a session that goes on
// its own are decided by one rule rather than by two that could drift apart.
package enum SessionCost {
    package static let inspectionCommandTimeout: TimeInterval = 10

    package typealias Inspect = @Sendable (String) async -> GitSnapshot

    package static let live: Inspect = { path in
        var snapshot = await GitInspector.snapshot(at: path,
                                                   commandTimeout: inspectionCommandTimeout)
        guard snapshot.state == .ready else { return snapshot }
        guard let unpushed = await GitInspector.unpushedCommitCount(
            at: path, commandTimeout: inspectionCommandTimeout) else {
            snapshot.state = .failed("Could not count the commits that are not pushed.")
            return snapshot
        }
        snapshot.unpushedCommits = unpushed
        return snapshot
    }

    // Worktrees that are still on disk are the only ones worth asking git about. Without
    // one there is nothing to lose but the conversation.
    package static func startingOutcome(worktrees: [String]) -> SessionOutcome {
        worktrees.contains { FileManager.default.fileExists(atPath: $0) }
            ? .checking : .historyOnly
    }

    package static func startingCost(worktrees: [String], design: DesignCost)
        -> SessionRemovalCost {
        SessionRemovalCost(worktree: startingOutcome(worktrees: worktrees), design: design)
    }

    // One worktree git could not read is enough to stop here. Silence from git is not the
    // same as an empty worktree, and only one of the two is safe to act on.
    package static func settledOutcome(worktrees: [String],
                               inspect: Inspect = live) async -> SessionOutcome {
        await settledCost(worktrees: worktrees, design: .absent, inspect: inspect).worktree
    }

    package static func settledCost(worktrees: [String], design: DesignCost,
                            inspect: Inspect = live) async -> SessionRemovalCost {
        let existingWorktrees = worktrees.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existingWorktrees.isEmpty else {
            return SessionRemovalCost(worktree: .historyOnly, design: design)
        }

        var added = 0
        var removed = 0
        var unpushed = 0
        var hasChanges = false
        for path in existingWorktrees {
            let snapshot = await inspect(path)
            guard snapshot.state == .ready else {
                return SessionRemovalCost(worktree: .checkFailed, design: design)
            }
            hasChanges = hasChanges || !snapshot.files.isEmpty
            added += snapshot.totalAdded
            removed += snapshot.totalRemoved
            unpushed += snapshot.unpushedCommits
        }
        return SessionRemovalCost(
            worktree: hasChanges ? .wouldLoseWork(added: added, removed: removed) : .worktreeRemoved,
            design: design,
            unpushedCommits: unpushed)
    }
}

// "12 days ago", counted from the last turn. Days are the only unit this deals in: the
// threshold is in days, so an answer in hours would not line up with the question.
package enum SessionAge {
    package static func phrase(since date: Date, now: Date = Date()) -> String {
        let days = Int(max(0, now.timeIntervalSince(date)) / 86_400)
        switch days {
        case 0: return "today"
        case 1: return "yesterday"
        default: return "\(days) days ago"
        }
    }

    // "last turn 9 days ago", or "imported today" while an import has not been used yet,
    // so the age shown is the one cleanup is counting from.
    package static func cleanupPhrase(of session: ChatSession, now: Date = Date()) -> String {
        let since = session.cleanupActivity
        let event = since > session.lastActivity ? "imported" : "last turn"
        return "\(event) \(phrase(since: since, now: now))"
    }
}

// How long a waiting session has before force delete takes it: days, then hours under
// two days, then minutes in the last hour. Rounded down, with the last minute held at
// one, so it never promises more time than there is and never reads zero early.
package enum CleanupDeadline {
    private static let urgentThreshold: TimeInterval = 86_400

    package static func isUrgent(until deadline: Date, now: Date = Date()) -> Bool {
        deadline.timeIntervalSince(now) < urgentThreshold
    }

    // "3d", "21h", "12m"
    package static func text(until deadline: Date, now: Date = Date()) -> String {
        let (count, unit) = reading(until: deadline, now: now)
        return "\(count)\(unit.prefix(1))"
    }

    // "3 days", "21 hours", "1 minute"
    package static func phrase(until deadline: Date, now: Date = Date()) -> String {
        let (count, unit) = reading(until: deadline, now: now)
        return counted(count, unit)
    }

    private static func reading(until deadline: Date, now: Date) -> (Int, String) {
        let seconds = max(0, deadline.timeIntervalSince(now))
        if seconds >= 2 * 86_400 { return (Int(seconds / 86_400), "day") }
        if seconds >= 3_600 { return (Int(seconds / 3_600), "hour") }
        return (max(1, Int(seconds / 60)), "minute")
    }
}

// A clock face stays compact in the sidebar and makes the warning hour's remaining time
// precise. Its final five minutes are urgent. Rounding up keeps it from showing zero
// before the sweep is actually due.
package enum CleanupCountdown {
    private static let urgentThreshold: TimeInterval = 5 * 60

    package static func isUrgent(until deadline: Date, now: Date = Date()) -> Bool {
        deadline.timeIntervalSince(now) <= urgentThreshold
    }

    package static func text(until deadline: Date, now: Date = Date()) -> String {
        let totalSeconds = max(0, Int(ceil(deadline.timeIntervalSince(now))))
        let hours = totalSeconds / 3_600
        let minutes = totalSeconds % 3_600 / 60
        let seconds = totalSeconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}
