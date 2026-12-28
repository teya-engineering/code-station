import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct OldSessionRulesTests {
    @Test func everyCombinationUsesTheLongestMatchingAgeAndRequiresEverySwitch() {
        let reasons = CleanupReason.allCases
        let ages = Dictionary(uniqueKeysWithValues: zip(reasons, [5, 9, 12, 2, 7]))
        let rule = CleanupRule(deletesOnItsOwn: false, asked: [.unread, .unbuiltDesign],
                               includesOrphans: false, days: 30, conditionDays: ages)
        for mask in 1..<(1 << reasons.count) {
            let matching = reasons.enumerated().compactMap { index, reason in
                mask & (1 << index) == 0 ? nil : reason
            }
            #expect(rule.age(matching: matching) == matching.compactMap { ages[$0] }.max())
            #expect(rule.automaticallyDeletes(matching)
                    == !matching.contains { $0 == .unread || $0 == .unbuiltDesign })
        }
        #expect(rule.age(matching: []) == 30)
        #expect(!rule.automaticallyDeletes([]))
        #expect(rule.minimumDays == 2)
    }

    @Test func agesCountFromTheLastTurn() {
        let now = Date()
        var session = ChatSession(projectID: UUID())
        session.createdAt = now.addingTimeInterval(-20 * 86_400)
        let rule = CleanupRule(deletesOnItsOwn: true, asked: [.unread], includesOrphans: false,
                               days: 3, conditionDays: [.unread: 10])
        #expect(rule.isOld(session, reasons: [.unread], now: now))
        session.summary.lastMessageAt = now.addingTimeInterval(-5 * 86_400)
        #expect(!rule.isOld(session, reasons: [.unread], now: now))
        #expect(rule.isOld(session, reasons: [], now: now))
    }

    @Test @MainActor func freshSettingsUseThreeDaysAndProtectEveryCondition() {
        let settings = AppSettings(preferences: scratchDefaults())
        #expect(settings.cleanupRule.age(for: nil) == 3)
        #expect(settings.cleanupRule.automaticallyDeletes([]))
        for reason in CleanupReason.allCases {
            #expect(settings.cleanupRule.age(for: reason) == 3)
            #expect(!settings.cleanupRule.automaticallyDeletes([reason]))
        }
    }

    @Test @MainActor func migrationPreservesTheSharedAgeAndEffectiveDeletionChoices() {
        for enabled in [false, true] {
            let preferences = scratchDefaults()
            Preferences.oldSessionDays.write(17, in: preferences)
            Preferences.setOldSessionsDeleteOnTheirOwn(enabled, in: preferences)
            Preferences.setOldSessionAskReasons([.unread, .unbuiltDesign], in: preferences)
            let settings = AppSettings(preferences: preferences)
            #expect(settings.cleanupRule.age(for: nil) == 17)
            #expect(settings.cleanupRule.automaticallyDeletes([]) == enabled)
            for reason in CleanupReason.allCases {
                #expect(settings.cleanupRule.age(for: reason) == 17)
                #expect(settings.cleanupRule.automaticallyDeletes([reason])
                        == (enabled && reason != .unread && reason != .unbuiltDesign))
            }
        }
    }

    @Test @MainActor func independentEditsPersistAndMigrationDoesNotRunAgain() {
        let preferences = scratchDefaults()
        Preferences.setOldSessionsDeleteOnTheirOwn(false, in: preferences)
        let settings = AppSettings(preferences: preferences)
        settings.oldSessionConditionDays[.unread] = 11
        settings.oldSessionAskReasons.remove(.unread)
        settings.oldSessionDays = 6
        let restored = AppSettings(preferences: preferences)
        #expect(!restored.cleanupRule.automaticallyDeletes([]))
        #expect(restored.cleanupRule.automaticallyDeletes([.unread]))
        #expect(restored.cleanupRule.age(for: .unread) == 11)
        #expect(restored.cleanupRule.age(for: nil) == 6)
        for reason in CleanupReason.allCases where reason != .unread {
            #expect(restored.cleanupRule.age(for: reason) == 3)
            #expect(!restored.cleanupRule.automaticallyDeletes([reason]))
        }
    }

    @Test @MainActor func migrationKeepsTheProtectionsOfOlderPreferences() {
        let preferences = scratchDefaults()
        preferences.set("review", forKey: "oldSessionCleanupPolicy")
        preferences.set(["unread"], forKey: "oldSessionAskReasons")
        let settings = AppSettings(preferences: preferences)
        #expect(!settings.cleanupRule.hasAutomaticDeletion)
    }

    // MARK: - Force delete

    private func session(quietFor days: Double, now: Date) -> ChatSession {
        var session = ChatSession(projectID: UUID())
        session.createdAt = now.addingTimeInterval(-days * 86_400)
        return session
    }

    @Test func forceDeleteOnlyCountsWhileAutoDeleteIsOff() {
        var rule = CleanupRule(deletesOnItsOwn: true, asked: [.unread], includesOrphans: false,
                               days: 3, conditionDays: [.unread: 5])
        rule.force[nil] = ForceDelete(isOn: true, extraDays: 4)
        rule.force[.unread] = ForceDelete(isOn: true, extraDays: 2)

        #expect(!rule.forces(nil))
        #expect(rule.forces(.unread))
        #expect(rule.forceDay(for: .unread) == 7)
        // Turning auto-delete off brings the stored days back.
        rule.deletesOnItsOwn = false
        #expect(rule.forces(nil))
        #expect(rule.forceDay(for: nil) == 7)
    }

    @Test func forceDeleteAloneKeepsTheSweepRunning() {
        var rule = CleanupRule(deletesOnItsOwn: false, asked: CleanupRule.askedByDefault,
                               includesOrphans: false)
        #expect(!rule.hasAutomaticDeletion)
        rule.force[.unread] = ForceDelete(isOn: true)
        #expect(rule.hasAutomaticDeletion)
    }

    @Test func theExtraDaysNeverGoUnderOne() {
        var rule = CleanupRule(deletesOnItsOwn: false, asked: [], includesOrphans: false, days: 4)
        rule.force[nil] = ForceDelete(isOn: true, extraDays: 0)
        #expect(rule.force(for: nil).extraDays == 1)
        #expect(rule.forceDay(for: nil) == 5)
        rule.force[nil] = ForceDelete(isOn: true, extraDays: 99)
        #expect(rule.force(for: nil).extraDays == 30)
        // Moving "old after" moves the deadline with it.
        rule.days = 10
        #expect(rule.forceDay(for: nil) == 40)
    }

    @Test func everyHoldingRuleNeedsADeadlineAndTheLatestWins() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let quiet = session(quietFor: 20, now: now)
        let lastTurn = quiet.cleanupActivity
        var rule = CleanupRule(deletesOnItsOwn: false, asked: [.unread, .unpushedCommits],
                               includesOrphans: false, days: 3,
                               conditionDays: [.unread: 5, .unpushedCommits: 2, .unbuiltDesign: 30])
        rule.force[.unread] = ForceDelete(isOn: true, extraDays: 3)

        #expect(rule.forceDeadline(for: quiet, reasons: [.unread])?.at
                == lastTurn.addingTimeInterval(8 * 86_400))
        #expect(rule.forceDeadline(for: quiet, reasons: [.unread, .unpushedCommits]) == nil)
        // A matching rule with auto-delete on holds nothing, so it needs no deadline.
        #expect(rule.forceDeadline(for: quiet, reasons: [.unread, .unbuiltDesign])?.at
                == lastTurn.addingTimeInterval(8 * 86_400))
        #expect(rule.forceDeadline(for: quiet, reasons: []) == nil)
        #expect(rule.forceDeadline(for: quiet, reasons: [.unbuiltDesign]) == nil)

        rule.force[.unpushedCommits] = ForceDelete(isOn: true, extraDays: 10)
        #expect(rule.forceDeadline(for: quiet, reasons: [.unread, .unpushedCommits])?.at
                == lastTurn.addingTimeInterval(12 * 86_400))
        #expect(rule.deletes(quiet, reasons: [.unread, .unpushedCommits], now: now))
        #expect(!rule.deletes(session(quietFor: 11, now: now), reasons: [.unread, .unpushedCommits],
                              now: now))
    }

    @Test func theTimeLeftReadsInDaysThenHoursThenMinutes() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func text(_ seconds: TimeInterval) -> String {
            CleanupDeadline.text(until: now.addingTimeInterval(seconds), now: now)
        }
        #expect(text(3 * 86_400 + 5) == "3d")
        #expect(text(2 * 86_400) == "2d")
        #expect(text(2 * 86_400 - 1) == "47h")
        #expect(text(21 * 3_600 + 59 * 60) == "21h")
        #expect(text(3_600) == "1h")
        #expect(text(3_599) == "59m")
        #expect(text(20) == "1m")
        #expect(text(-5) == "1m")
        #expect(CleanupDeadline.phrase(until: now.addingTimeInterval(3_700), now: now) == "1 hour")
        #expect(CleanupDeadline.isUrgent(until: now.addingTimeInterval(86_399), now: now))
        #expect(!CleanupDeadline.isUrgent(until: now.addingTimeInterval(86_400), now: now))

        let deadline = ForceDeadline(from: now, at: now.addingTimeInterval(100))
        #expect(deadline.share(now: now.addingTimeInterval(25)) == 0.75)
        #expect(deadline.share(now: now.addingTimeInterval(500)) == 0)
        #expect(deadline.share(now: now.addingTimeInterval(-500)) == 1)
    }

    @Test @MainActor func forceDeleteStartsOffAndPersistsPerRule() {
        let preferences = scratchDefaults()
        let settings = AppSettings(preferences: preferences)
        for reason in CleanupRule.allRules {
            #expect(!settings.cleanupRule.forces(reason))
            #expect(settings.cleanupRule.force(for: reason).extraDays == 2)
        }

        settings.oldSessionsDeleteOnTheirOwn = false
        settings.oldSessionForceDelete[nil] = ForceDelete(isOn: true, extraDays: 6)
        settings.oldSessionForceDelete[.unread] = ForceDelete(isOn: false, extraDays: 9)
        let restored = AppSettings(preferences: preferences).cleanupRule
        #expect(restored.forces(nil))
        #expect(restored.force(for: nil).extraDays == 6)
        #expect(!restored.forces(.unread))
        #expect(restored.force(for: .unread).extraDays == 9)
        #expect(!restored.forces(.unbuiltDesign))
    }

    @Test func theSettingsHeaderCountsBothKindsOfDeletion() {
        var rule = CleanupRule(deletesOnItsOwn: true, asked: [.unread, .unbuiltDesign],
                               includesOrphans: false)
        rule.force[.unread] = ForceDelete(isOn: true)
        rule.force[.uncommittedChanges] = ForceDelete(isOn: true)
        #expect(OldSessionsSettings.count(rule) == "3 of 5 delete on their own, 1 after a wait")
    }

    @Test func oneChoiceStandsForBothStoredSwitches() {
        var rule = CleanupRule(deletesOnItsOwn: true, asked: [.unread, .unbuiltDesign],
                               includesOrphans: false)
        rule.force[.unread] = ForceDelete(isOn: true)
        // A deadline kept from before has no say while the rule deletes on its own.
        rule.force[.uncommittedChanges] = ForceDelete(isOn: true)

        #expect(OldSessionOutcome(of: nil, in: rule) == .delete)
        #expect(OldSessionOutcome(of: .uncommittedChanges, in: rule) == .delete)
        #expect(OldSessionOutcome(of: .unread, in: rule) == .askThenDelete)
        #expect(OldSessionOutcome(of: .unbuiltDesign, in: rule) == .ask)
        #expect(OldSessionsSettings.saved(.askThenDelete, forceDay: 7) == "ask, then delete on day 7")
    }

    @Test func theLifelineSaysHowEachRuleEnds() {
        var rule = CleanupRule(deletesOnItsOwn: true, asked: [.unread, .unbuiltDesign],
                               includesOrphans: false, days: 2, conditionDays: [.unread: 5])
        rule.force[.unread] = ForceDelete(isOn: true, extraDays: 3)

        #expect(OldSessionsSettings.end(of: nil, in: rule) == .countdown)
        #expect(OldSessionsSettings.end(of: .unread, in: rule) == .forced(extraDays: 3))
        #expect(OldSessionsSettings.end(of: .unbuiltDesign, in: rule) == .stays)
        #expect(OldSessionLifeline.outcome(days: 5, end: .countdown)
                == "is deleted after 5 days, with a one-hour warning.")
        #expect(OldSessionLifeline.outcome(days: 5, end: .stays)
                == "waits for your OK after 5 days. Nothing is deleted until you decide.")
        #expect(OldSessionLifeline.outcome(days: 5, end: .forced(extraDays: 3))
                == "waits for your OK after 5 days, and is deleted on day 8 if you never answer.")
        #expect(OldSessionLifeline.outcome(days: 1, end: .forced(extraDays: 1), plural: true)
                == "wait for your OK after 1 day, and are deleted on day 2 if you never answer.")
        #expect(OldSessionLifeline.waitLabels(.forced(extraDays: 18))
                == ["Waits for your OK, 18 days", "Waits 18 days", "+18 days"])
        #expect(OldSessionLifeline.capLabel(days: 5, end: .forced(extraDays: 3)) == "Deleted on day 8")
        for days in [1, 30] {
            for end in [OldSessionLifeline.End.forced(extraDays: 1), .forced(extraDays: 30), .stays] {
                let share = OldSessionLifeline.keptShare(days: days, end: end)
                #expect(share >= 0.3 && share <= 0.62)
            }
        }
    }

    @Test @MainActor func dayEntryRejectsInvalidValuesWithoutClamping() {
        for text in ["", " ", "0", "31", "-1", "1.5", "3.0", "abc", "1e1", "9999999999999999999999"] {
            #expect(DayField.validDays(text, in: 1...30) == nil)
        }
        for value in 1...30 {
            #expect(DayField.validDays(String(value), in: 1...30) == value)
        }
        #expect(DayField.validDays(" 12 ", in: 1...30) == 12)
    }
}
