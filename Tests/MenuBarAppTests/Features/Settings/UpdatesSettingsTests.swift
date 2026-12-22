import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct UpdatesSettingsTests {
    @Test(arguments: [false, true])
    func settingsOpensOnUpdatesWhileANewVersionIsWaiting(reduceMotion: Bool) async throws {
        let release = AppUpdateRelease(version: "1.21.1",
                                       pageURL: URL(string: "https://example.com/release")!,
                                       downloadURL: URL(string: "https://example.com/app.dmg")!)
        let (hosting, window) = mount(release: release, reduceMotion: reduceMotion)
        defer { window.close() }

        #expect(await waitUntil {
            navigationItem("Updates", in: hosting.view).flatMap(value(of:)) == "Selected"
        })
        await waitForLayout(hosting.view)
        try snapshot(hosting.view, reduceMotion: reduceMotion)
    }

    @Test func updatesIsLeftOutOfTheListWhenNothingIsBehind() async throws {
        let (hosting, window) = mount(release: nil, reduceMotion: true)
        defer { window.close() }

        #expect(await waitUntil {
            navigationItem("General", in: hosting.view).flatMap(value(of:)) == "Selected"
        })
        #expect(navigationItem("Updates", in: hosting.view) == nil)
    }

    private func mount(release: AppUpdateRelease?,
                       reduceMotion: Bool) -> (NSHostingController<AnyView>, NSWindow) {
        _ = NSApplication.shared
        let (store, scratch) = TestStore.make()
        let preferences = scratch.preferences.store
        Preferences.setCachedAppUpdateRelease(release, in: preferences)
        let checker = AppUpdateChecker(installedVersion: "1.0.0", preferences: preferences,
                                       installTarget: { URL(fileURLWithPath: "/private/tmp/Probe.app") })
        let view = SettingsView(skills: SkillsManager(preferences: preferences), opensOnUpdates: true)
            .environment(store)
            .environment(SessionRunner(store: store, preferences: preferences,
                                       persistentAgentSessions: false, paths: [:]))
            .environment(AppSettings(agentAvatarURL: scratch.path("avatar"), preferences: preferences))
            .environment(StatsStore(fileURL: scratch.path("stats.json"),
                                    transcripts: scratch.path("transcripts")))
            .environment(LoginItem())
            .environment(checker)
            .appOverlays()
            .environment(\.accessibilityEnabled, true)
            .environment(\._accessibilityReduceMotion, reduceMotion)
        let hosting = NSHostingController(rootView: AnyView(view))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = hosting
        window.appearance = NSAppearance(named: reduceMotion ? .darkAqua : .aqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        return (hosting, window)
    }

    private func navigationItem(_ title: String, in view: NSView) -> AnyObject? {
        func search(_ element: AnyObject) -> AnyObject? {
            if element.accessibilityLabel?() == title, value(of: element) != nil { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let found = search(child as AnyObject) { return found }
            }
            return nil
        }
        return search(view)
    }

    private func value(of element: AnyObject) -> String? {
        (element as? NSObject)?.value(forKey: "accessibilityValue") as? String
    }

    private func snapshot(_ view: NSView, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["UPDATES_SETTINGS_REVIEW_DIRECTORY"] else { return }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory)
            .appendingPathComponent("updates-settings-reduce-motion-\(reduceMotion).png"))
    }
}
