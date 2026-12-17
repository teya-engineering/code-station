import AppKit
import Testing
@testable import MenuBarApp
@testable import StationCore

// Moving the files an older version wrote is the one part of the storage change that can
// lose someone's work, so the rules it follows are pinned down here.
struct AppPathsTests {
    private let scratch = ScratchDirectory()
    private var root: URL { scratch.url }

    @Test func movesWhatAnOlderVersionLeftBehind() throws {
        let legacy = root.appendingPathComponent("old/projects.json")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(#"{"projects":[]}"#.utf8).write(to: legacy)

        // The destination folder does not exist yet, which is the first-launch case.
        let destination = root.appendingPathComponent("support/projects.json")
        AppPaths.move(legacy, to: destination)

        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(FileManager.default.fileExists(atPath: legacy.path) == false)
        #expect(try String(contentsOf: destination, encoding: .utf8) == #"{"projects":[]}"#)
    }

    // Whatever is already in the new place is the one being used, so an old file left
    // over from before must not overwrite it.
    @Test func neverOverwritesTheFileInUse() throws {
        let legacy = root.appendingPathComponent("stale.json")
        let destination = root.appendingPathComponent("current.json")
        try Data("stale".utf8).write(to: legacy)
        try Data("current".utf8).write(to: destination)

        AppPaths.move(legacy, to: destination)

        #expect(try String(contentsOf: destination, encoding: .utf8) == "current")
        #expect(FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func doesNothingWhenThereIsNothingToMove() throws {
        let destination = root.appendingPathComponent("projects.json")
        AppPaths.move(root.appendingPathComponent("missing.json"), to: destination)

        #expect(FileManager.default.fileExists(atPath: destination.path) == false)
    }

    @Test func savesAndClearsTheSelectedSkillsMarketplace() throws {
        let defaults = scratchDefaults()
        let marketplace = SkillMarketplaceConfiguration(
            source: "/tmp/marketplace.json",
            sourceKind: .localFile,
            marketplace: "example-engineering",
            label: "example-engineering")

        Preferences.setSkillsMarketplace(marketplace, in: defaults)
        #expect(Preferences.skillsMarketplace(in: defaults) == marketplace)

        Preferences.setSkillsMarketplace(nil, in: defaults)
        #expect(Preferences.skillsMarketplace(in: defaults) == nil)
    }

    @Test func movesTheFirstExistingCandidate() throws {
        let first = root.appendingPathComponent("missing.json")
        let second = root.appendingPathComponent("previous-name.json")
        let third = root.appendingPathComponent("older-location.json")
        let destination = root.appendingPathComponent("current-name.json")
        try Data("previous".utf8).write(to: second)
        try Data("older".utf8).write(to: third)

        AppPaths.move([first, second, third], to: destination)

        #expect(try String(contentsOf: destination, encoding: .utf8) == "previous")
        #expect(FileManager.default.fileExists(atPath: second.path) == false)
        #expect(FileManager.default.fileExists(atPath: third.path))
    }

    // The app runs from the build folder in development, where there is no bundle to ask.
    @Test func alwaysHasAnIdentifierToFileUnder() {
        #expect(AppPaths.bundleID.isEmpty == false)
        #expect(AppPaths.support.path.hasSuffix(AppPaths.bundleID))
        #expect(AppPaths.support.path.contains("Application Support"))
    }

    @Test func abbreviatesOnlyPathsInsideTheHomeDirectory() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        #expect(home.abbreviatedPath == "~")
        #expect("\(home)/project/file.swift".abbreviatedPath == "~/project/file.swift")
        #expect("\(home)-archive/file.swift".abbreviatedPath == "\(home)-archive/file.swift")
    }

    @Test func findsPathsRelativeToADirectoryAtComponentBoundaries() {
        #expect("/work/project".pathRelative(to: "/work/project") == "")
        #expect("/work/project/Sources/App.swift".pathRelative(to: "/work/project")
                == "Sources/App.swift")
        #expect("/work/project-copy/App.swift".pathRelative(to: "/work/project") == nil)
        #expect("/work/project/App.swift".pathRelative(to: "/") == "work/project/App.swift")
    }

    @Test func restoresEachSidebarItemExpansionState() throws {
        let defaults = scratchDefaults()
        let collapsedProject = UUID()
        let expandedWorkspace = UUID()

        Preferences.setSidebarExpansion([
            collapsedProject: false,
            expandedWorkspace: true
        ], in: defaults)

        #expect(Preferences.sidebarExpansion(in: defaults) == [
            collapsedProject: false,
            expandedWorkspace: true
        ])
    }

    @Test func remembersWhichSidebarSectionsAreFoldedAway() throws {
        let defaults = scratchDefaults()

        #expect(Preferences.collapsedSidebarGroups(in: defaults).isEmpty)

        Preferences.setCollapsedSidebarGroups([.tasks, .workspaces], in: defaults)
        #expect(Preferences.collapsedSidebarGroups(in: defaults) == [.tasks, .workspaces])

        Preferences.setCollapsedSidebarGroups([], in: defaults)
        #expect(defaults.object(forKey: "collapsedSidebarGroups") == nil)
    }

    @Test func defaultsAndClampsOldSessionDays() throws {
        let defaults = scratchDefaults()

        #expect(Preferences.oldSessionDays.read(in: defaults) == 3)

        for days in [1, 2, 15, 30] {
            defaults.set(days, forKey: "oldSessionDays")
            #expect(Preferences.oldSessionDays.read(in: defaults) == days)
        }

        defaults.set(0, forKey: "oldSessionDays")
        #expect(Preferences.oldSessionDays.read(in: defaults) == 1)

        defaults.set(31, forKey: "oldSessionDays")
        #expect(Preferences.oldSessionDays.read(in: defaults) == 30)
    }

    // Only "review" used to mean no, so every other old answer carries over as yes.
    @Test func defaultsAndMigratesTheOldSessionSwitch() throws {
        let defaults = scratchDefaults()

        #expect(Preferences.oldSessionsDeleteOnTheirOwn(in: defaults))

        defaults.set(false, forKey: "autoDeleteOldSessions")
        #expect(!Preferences.oldSessionsDeleteOnTheirOwn(in: defaults))

        defaults.set("review", forKey: "oldSessionCleanupPolicy")
        #expect(!Preferences.oldSessionsDeleteOnTheirOwn(in: defaults))
        for policy in ["deleteSafe", "deleteSafeAskRest", "deleteAll"] {
            defaults.set(policy, forKey: "oldSessionCleanupPolicy")
            #expect(Preferences.oldSessionsDeleteOnTheirOwn(in: defaults))
        }

        Preferences.setOldSessionsDeleteOnTheirOwn(false, in: defaults)
        #expect(!Preferences.oldSessionsDeleteOnTheirOwn(in: defaults))
        #expect(defaults.object(forKey: "oldSessionCleanupPolicy") == nil)
        #expect(defaults.object(forKey: "autoDeleteOldSessions") == nil)
    }

    @Test @MainActor func appSettingsPersistsTheCleanupRule() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)

        #expect(settings.cleanupRule == CleanupRule(deletesOnItsOwn: true,
                                                    asked: CleanupRule.askedByDefault,
                                                    includesOrphans: false,
                                                    conditionDays: settings.oldSessionConditionDays,
                                                    force: settings.oldSessionForceDelete))

        settings.oldSessionsDeleteOnTheirOwn = false
        settings.oldSessionAskReasons = [.snoozed]
        settings.sweepsOrphanedWorktrees = true

        let reloaded = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(reloaded.cleanupRule == CleanupRule(deletesOnItsOwn: false, asked: [.snoozed],
                                                    includesOrphans: true,
                                                    conditionDays: settings.oldSessionConditionDays,
                                                    force: settings.oldSessionForceDelete))
        #expect(!reloaded.cleanupRule.asks(.uncommittedChanges))
        #expect(!reloaded.cleanupRule.asks(.unread))
    }

    // An older install never stored the two reasons it always asked about, so they come
    // back ticked rather than letting that work go on its own.
    @Test func keepsAskingAboutLostWorkForAnOlderInstall() throws {
        let defaults = scratchDefaults()
        defaults.set(["snoozed"], forKey: "oldSessionAskReasons")

        #expect(Preferences.oldSessionAskReasons(in: defaults)
                    == [.snoozed, .uncommittedChanges, .unbuiltDesign])

        Preferences.setOldSessionAskReasons([], in: defaults)
        #expect(Preferences.oldSessionAskReasons(in: defaults).isEmpty)
    }

    @Test func defaultsAndClampsTheSidebarSessionLimit() throws {
        let defaults = scratchDefaults()

        #expect(Preferences.sidebarSessionLimit.read(in: defaults) == 4)

        for limit in SidebarSessionVisibility.limitRange {
            Preferences.sidebarSessionLimit.write(limit, in: defaults)
            #expect(Preferences.sidebarSessionLimit.read(in: defaults) == limit)
        }

        Preferences.sidebarSessionLimit.write(1, in: defaults)
        #expect(Preferences.sidebarSessionLimit.read(in: defaults) == 2)

        Preferences.sidebarSessionLimit.write(11, in: defaults)
        #expect(Preferences.sidebarSessionLimit.read(in: defaults) == 10)
    }

    @Test @MainActor func sessionRecapsDefaultOnAndPersist() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)

        #expect(Preferences.sessionRecapsEnabled(in: defaults))
        #expect(settings.sessionRecapsEnabled)

        settings.sessionRecapsEnabled = false

        #expect(!Preferences.sessionRecapsEnabled(in: defaults))
        #expect(!AppSettings(agentAvatarURL: avatar, preferences: defaults)
            .sessionRecapsEnabled)
    }

    @Test @MainActor func sessionTitlesDefaultOffAndPersist() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)

        #expect(!Preferences.sessionTitlesEnabled.read(in: defaults))
        #expect(!settings.sessionTitlesEnabled)

        settings.sessionTitlesEnabled = true

        #expect(Preferences.sessionTitlesEnabled.read(in: defaults))
        #expect(AppSettings(agentAvatarURL: avatar, preferences: defaults)
            .sessionTitlesEnabled)
    }

    @Test func sessionRecapsRespectTheOldCatchUpOptOut() throws {
        let defaults = scratchDefaults()
        defaults.set(false, forKey: "sessionResumeBriefsEnabled")

        #expect(!Preferences.sessionRecapsEnabled(in: defaults))
    }

    @Test @MainActor func appSettingsPersistsTheSidebarSessionLimit() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)

        #expect(settings.sidebarSessionLimit == 4)

        settings.sidebarSessionLimit = 8
        #expect(Preferences.sidebarSessionLimit.read(in: defaults) == 8)

        settings.sidebarSessionLimit = 20
        #expect(settings.sidebarSessionLimit == 10)

        let restored = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(restored.sidebarSessionLimit == 10)
    }

    @Test @MainActor func appSettingsKeepsInjectedPreferenceStoresIsolated() throws {
        _ = NSApplication.shared
        let firstSuite = "code-station-app-settings-first-\(UUID().uuidString)"
        let secondSuite = "code-station-app-settings-second-\(UUID().uuidString)"
        let firstDefaults = try #require(UserDefaults(suiteName: firstSuite))
        let secondDefaults = try #require(UserDefaults(suiteName: secondSuite))
        defer {
            firstDefaults.removePersistentDomain(forName: firstSuite)
            secondDefaults.removePersistentDomain(forName: secondSuite)
            Appearance.system.apply()
        }
        let avatar = root.appendingPathComponent("avatar.png")

        Preferences.oldSessionDays.write(21, in: firstDefaults)
        Preferences.skillsRefreshInterval.write(.oneDay, in: firstDefaults)
        Preferences.projectSort.write(.lastUsed, in: firstDefaults)
        Preferences.projectGrouping.write(.kind, in: firstDefaults)
        Preferences.setTerminalBundleID("com.example.FirstTerminal", in: firstDefaults)
        Preferences.appearance.write(.dark, in: firstDefaults)
        Preferences.textSize.write(.larger, in: firstDefaults)
        Preferences.mobileAccessEnabled.write(true, in: firstDefaults)
        Preferences.setShowCost(false, for: .codex, in: firstDefaults)
        Preferences.setCheckUpdates(false, for: .copilot, in: firstDefaults)

        let first = AppSettings(agentAvatarURL: avatar, preferences: firstDefaults)
        let second = AppSettings(agentAvatarURL: avatar, preferences: secondDefaults)

        #expect(first.oldSessionDays == 21)
        #expect(first.skillsRefreshInterval == .oneDay)
        #expect(first.projectSort == .lastUsed)
        #expect(first.projectGrouping == .kind)
        #expect(first.terminalBundleID == "com.example.FirstTerminal")
        #expect(first.appearance == .dark)
        #expect(first.textSize == .larger)
        #expect(first.mobileAccessEnabled)
        #expect(!first.showsCost(for: .codex))
        #expect(!first.checksForUpdates(for: .copilot))
        #expect(first.checksForUpdates(for: .codex))

        #expect(second.oldSessionDays == OldSessions.defaultDays)
        #expect(second.skillsRefreshInterval == .fiveDays)
        #expect(second.projectSort == .name)
        #expect(second.projectGrouping == .flat)
        #expect(second.terminalBundleID == nil)
        #expect(second.appearance == .system)
        #expect(second.textSize == .standard)
        #expect(!second.mobileAccessEnabled)
        #expect(second.showsCost(for: .codex))
        #expect(second.checksForUpdates(for: .copilot))

        first.oldSessionDays = 21
        first.skillsRefreshInterval = .thirtyDays
        first.projectSort = .name
        first.projectGrouping = .flat
        first.terminalBundleID = "com.example.UpdatedTerminal"
        first.appearance = .light
        first.textSize = .small
        first.mobileAccessEnabled = false
        first.setShowsCost(true, for: .codex)
        first.setChecksForUpdates(true, for: .copilot)
        second.setChecksForUpdates(false, for: .opencode)

        #expect(Preferences.oldSessionDays.read(in: firstDefaults) == 21)
        #expect(Preferences.skillsRefreshInterval.read(in: firstDefaults) == .thirtyDays)
        #expect(Preferences.projectSort.read(in: firstDefaults) == .name)
        #expect(Preferences.projectGrouping.read(in: firstDefaults) == .flat)
        #expect(Preferences.terminalBundleID(in: firstDefaults)
                == "com.example.UpdatedTerminal")
        #expect(Preferences.appearance.read(in: firstDefaults) == .light)
        #expect(Preferences.textSize.read(in: firstDefaults) == .small)
        #expect(!Preferences.mobileAccessEnabled.read(in: firstDefaults))
        #expect(Preferences.showCost(for: .codex, in: firstDefaults))
        #expect(Preferences.checkUpdates(for: .copilot, in: firstDefaults))

        let restoredSecond = AppSettings(agentAvatarURL: avatar, preferences: secondDefaults)
        #expect(restoredSecond.oldSessionDays == OldSessions.defaultDays)
        #expect(restoredSecond.skillsRefreshInterval == .fiveDays)
        #expect(restoredSecond.projectSort == .name)
        #expect(restoredSecond.projectGrouping == .flat)
        #expect(restoredSecond.terminalBundleID == nil)
        #expect(restoredSecond.appearance == .system)
        #expect(restoredSecond.textSize == .standard)
        #expect(!restoredSecond.mobileAccessEnabled)
        #expect(restoredSecond.showsCost(for: .codex))
        #expect(!restoredSecond.checksForUpdates(for: .opencode))
    }

    @Test @MainActor func appSettingsPersistsSidebarAvatarChoices() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")

        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(settings.sidebarIconSet == .diceBear)
        #expect(settings.diceBearAvatarStyle == .waves)

        settings.sidebarIconSet = .diceBear
        settings.diceBearAvatarStyle = .landscape

        let restored = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(restored.sidebarIconSet == .diceBear)
        #expect(restored.diceBearAvatarStyle == .landscape)
    }

    @Test @MainActor func headerButtonsShowUntilHiddenAndTheChoicePersists() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)

        #expect(settings.shows(.preview))

        settings.setShows(false, .preview)

        #expect(Preferences.hiddenHeaderButtons(in: defaults) == [.preview])
        #expect(!AppSettings(agentAvatarURL: avatar, preferences: defaults).shows(.preview))

        settings.setShows(true, .preview)

        #expect(AppSettings(agentAvatarURL: avatar, preferences: defaults).shows(.preview))
    }

    @Test @MainActor func theSwarmButtonCanBeHidden() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(settings.shows(.swarm))

        settings.setShows(false, .swarm)

        #expect(!AppSettings(agentAvatarURL: avatar, preferences: defaults).shows(.swarm))
        #expect(AppSettings(agentAvatarURL: avatar, preferences: defaults).shows(.preview))
    }

    @Test @MainActor func whereTheSecondOpinionShowsIsKept() throws {
        let defaults = scratchDefaults()
        let avatar = root.appendingPathComponent("avatar.png")
        let settings = AppSettings(agentAvatarURL: avatar, preferences: defaults)
        #expect(settings.secondOpinionPlacement == .everywhere)

        settings.secondOpinionPlacement = .messages

        #expect(AppSettings(agentAvatarURL: avatar, preferences: defaults).secondOpinionPlacement == .messages)
        // A value the app no longer knows falls back to showing it.
        defaults.set("retired", forKey: "secondOpinionPlacement")
        #expect(AppSettings(agentAvatarURL: avatar, preferences: defaults).secondOpinionPlacement == .everywhere)
    }

    @Test func eachPlacementSaysWhereTheSecondOpinionShows() {
        #expect(SecondOpinionPlacement.allCases.map(\.showsInTopBar) == [true, true, false, false])
        #expect(SecondOpinionPlacement.allCases.map(\.showsInMessages) == [true, false, true, false])
    }

    @Test func unknownHiddenHeaderButtonsAreIgnored() throws {
        let defaults = scratchDefaults()
        defaults.set(["preview", "retired"], forKey: "hiddenHeaderButtons")

        #expect(Preferences.hiddenHeaderButtons(in: defaults) == [.preview])
    }

    @Test func storesAndResetsAnExternalSiteConfigurationPath() throws {
        let defaults = scratchDefaults()
        let selected = URL(fileURLWithPath: "/tmp/../tmp/team-defaults.json")

        Preferences.setSiteDefaultsURL(selected, in: defaults)

        #expect(Preferences.siteDefaultsURL(in: defaults)?.path == "/tmp/team-defaults.json")

        Preferences.setSiteDefaultsURL(nil, in: defaults)
        #expect(Preferences.siteDefaultsURL(in: defaults) == nil)
        #expect(defaults.object(forKey: "siteDefaultsPath") == nil)
    }

    @Test @MainActor func onboardingIsOnlyCompletedAfterTheWizardFinishes() throws {
        let defaults = scratchDefaults()
        let settings = AppSettings(agentAvatarURL: root.appendingPathComponent("avatar.png"),
                                   preferences: defaults)

        #expect(!settings.hasCompletedOnboarding)
        #expect(!Preferences.hasCompletedOnboarding.read(in: defaults))
        #expect(settings.shouldShowOnboarding(hasExistingWork: false))

        settings.completeOnboarding()

        #expect(settings.hasCompletedOnboarding)
        #expect(Preferences.hasCompletedOnboarding.read(in: defaults))

        let restored = AppSettings(agentAvatarURL: root.appendingPathComponent("avatar.png"),
                                   preferences: defaults)
        #expect(restored.hasCompletedOnboarding)
        #expect(!restored.shouldShowOnboarding(hasExistingWork: false))
    }

    @Test @MainActor func existingWorkDoesNotTriggerFirstRunOnboarding() throws {
        let defaults = scratchDefaults()
        let settings = AppSettings(agentAvatarURL: root.appendingPathComponent("avatar.png"),
                                   preferences: defaults)

        #expect(!settings.shouldShowOnboarding(hasExistingWork: true))
        #expect(settings.hasCompletedOnboarding)
        #expect(Preferences.hasCompletedOnboarding.read(in: defaults))
    }

    @Test func takesOverThePreferencesTheOldBundleIdentifierOwned() throws {
        let previous = "code-station-previous-bundle-\(UUID().uuidString)"
        let suite = "code-station-adopt-tests-\(UUID().uuidString)"
        let old = try #require(UserDefaults(suiteName: previous))
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            old.removePersistentDomain(forName: previous)
            defaults.removePersistentDomain(forName: suite)
        }

        old.set("opus", forKey: "claudeDefaultModel")
        old.set(true, forKey: "hasCompletedOnboarding")
        defaults.set("sonnet", forKey: "claudeDefaultModel")

        AppPaths.adoptDefaults(of: previous, into: defaults)

        // An answer already given under the new name is the newer of the two.
        #expect(defaults.string(forKey: "claudeDefaultModel") == "sonnet")
        #expect(defaults.bool(forKey: "hasCompletedOnboarding"))
    }

    @Test func doesNotBringBackAPreferenceClearedAfterTheRename() throws {
        let previous = "code-station-previous-bundle-\(UUID().uuidString)"
        let suite = "code-station-adopt-once-tests-\(UUID().uuidString)"
        let old = try #require(UserDefaults(suiteName: previous))
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            old.removePersistentDomain(forName: previous)
            defaults.removePersistentDomain(forName: suite)
        }

        old.set(true, forKey: "mobileAccessEnabled")

        AppPaths.adoptDefaults(of: previous, into: defaults)
        #expect(defaults.bool(forKey: "mobileAccessEnabled"))

        defaults.removeObject(forKey: "mobileAccessEnabled")
        AppPaths.adoptDefaults(of: previous, into: defaults)

        #expect(defaults.object(forKey: "mobileAccessEnabled") == nil)
    }

    @Test func carriesTheWholeDataFolderOverToTheNewName() throws {
        let old = root.appendingPathComponent("com.teya.conductor")
        let new = root.appendingPathComponent("com.teya.code-station")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: old.appendingPathComponent("projects.json"))

        AppPaths.move(old, to: new)

        #expect(FileManager.default.fileExists(atPath: new.appendingPathComponent("projects.json").path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }

}
