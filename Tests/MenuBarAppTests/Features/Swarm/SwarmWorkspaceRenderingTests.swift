import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

@MainActor
@Suite(.serialized)
struct SwarmWorkspaceRenderingTests {
    @Test(arguments: [false, true])
    func expandedWorkspaceKeepsTheTeamVisibleWhenResized(reduceMotion: Bool) async throws {
        let fixture = SwarmFixture()
        defer { fixture.tearDown() }
        let (_, coordinator) = try fixture.coordinator(agent: .codex)
        let api = try await fixture.add("api-contract", agent: .codex, to: coordinator.id)
        _ = try await fixture.add("storage", to: coordinator.id)
        let tests = try await fixture.add("test-suite", agent: .kiro, to: coordinator.id)
        _ = try await fixture.add("verifier", role: .verifier, to: coordinator.id)
        let pair = try #require(fixture.swarms.pairs(worker: api, coordinator: coordinator).first)
        try "let retryLimit = 3\n".write(to: URL(fileURLWithPath: pair.worktree).appendingPathComponent("RetryPolicy.swift"),
                                       atomically: true, encoding: .utf8)
        fixture.busy = [coordinator.id, api.id, tests.id]
        _ = try fixture.swarms.post(from: "api-contract", in: coordinator.id,
            text: "Retry policy is in place. Covering the edge cases next.", to: ["coordinator"]).get()
        let settings = AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"),
                                   preferences: fixture.scratch.preferences.store)
        let keys = WindowKeyHandler()
        let host = NSHostingController(rootView: SwarmWorkspace(sessionID: coordinator.id, collapse: {}, keyHandler: keys)
            .environment(fixture.store).environment(fixture.runner).environment(fixture.swarms)
            .environment(settings)
            .appOverlays()
            .environment(\._accessibilityReduceMotion, reduceMotion))
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 900),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Swarm design verification"
        window.contentViewController = host
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        defer { window.close() }

        for (name, width, appearance) in [("desktop-dark", 1200.0, NSAppearance.Name.darkAqua),
                                           ("desktop-light", 1200.0, .aqua), ("narrow", 620.0, .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(CGSize(width: width, height: 900))
            for _ in 0..<25 {
                try await Task.sleep(for: .milliseconds(20))
                host.view.layoutSubtreeIfNeeded()
            }
            let core = try #require(descendant(SwarmCoreLayerView.self, in: host.view))
            #expect(core.bounds.width > 0 && core.bounds.height > 0)
            #expect(reduceMotion ? core.animationCount == 0 : core.animationCount > 0)
            #expect(abs(host.view.bounds.width - width) < 1)
            try capture(host.view, name: name, reduceMotion: reduceMotion)
        }
        window.setContentSize(CGSize(width: 1200, height: 900))
        await settle(host.view)
        let routes = try #require(descendant(SwarmRouteLayerView.self, in: host.view))
        let layout = SwarmMapLayout(width: routes.bounds.width, count: 4)
        let point = routes.convert(layout.member(0), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(click)
        }
        await settle(host.view)
        try capture(host.view, name: "selected-agent", reduceMotion: reduceMotion)
        try key("2", code: 19, in: window, handler: keys)
        await settle(host.view)
        #expect(descendant(SwarmCoreLayerView.self, in: host.view) == nil)
        try capture(host.view, name: "board", reduceMotion: reduceMotion)
        try key("3", code: 20, in: window, handler: keys)
        await settle(host.view)
        #expect(descendant(SwarmCoreLayerView.self, in: host.view) == nil)
        try capture(host.view, name: "changes", reduceMotion: reduceMotion)
        try key("1", code: 18, in: window, handler: keys)
        await settle(host.view)
        #expect(descendant(SwarmCoreLayerView.self, in: host.view) != nil)
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func key(_ characters: String, code: UInt16, in window: NSWindow, handler: WindowKeyHandler) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        #expect(handler.take(event, from: window, frontmost: window))
    }

    private func capture(_ view: NSView, name: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["SWARM_REVIEW_DIRECTORY"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name)-reduce-\(reduceMotion).png"))
    }

    private func descendant<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { descendant(type, in: $0) }.first
    }
}
