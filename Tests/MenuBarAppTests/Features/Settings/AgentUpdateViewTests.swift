import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp

@MainActor
@Suite(.serialized)
struct AgentUpdateViewTests {
    @Test(arguments: [false, true])
    func theUpdatePanelShowsAndVerifiesAnUpdate(reduceMotion: Bool) async throws {
        _ = NSApplication.shared
        let update = AgentUpdate(.codex, release: { _ in "0.177.4" }, version: { _ in "codex-cli 0.177.4" }, run: { _ in
            try await Task.sleep(for: .seconds(1))
            return .init(output: "Updated Codex successfully.", errorOutput: "", status: 0,
                         outputTruncated: false, errorOutputTruncated: false)
        }, makePlan: {
            AgentUpdatePlan.make(for: $0, path: $1, resolvedPath: $1)
        })
        await update.check(path: "/Users/test/.local/bin/codex", installedVersion: "0.153.4")
        let view = VStack(alignment: .leading, spacing: Space.xl) {
            ChoiceBlock("CODEX") {
                SettingsCard {
                    AgentUpdateView(update: update, check: {
                        Task { await update.check(path: update.path, installedVersion: update.installedVersion, force: true) }
                    }, install: {
                        Task { await update.install() }
                    })
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.xxl)
        .background(Theme.background)
        .appOverlays()
        .environment(\._accessibilityReduceMotion, reduceMotion)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Agent update review"
        window.contentViewController = host
        window.setContentSize(NSSize(width: 680, height: 440))
        window.appearance = NSAppearance(named: reduceMotion ? .darkAqua : .aqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        await settle(host.view)
        try snapshot(host.view, state: "available", reduceMotion: reduceMotion)

        try click(CGPoint(x: 100, y: 164), in: window)
        await settle(host.view)
        try snapshot(host.view, state: "details", reduceMotion: reduceMotion)
        try click(CGPoint(x: 580, y: 126), in: window)
        #expect(await waitUntil { update.phase == .updating })
        await settle(host.view)
        try snapshot(host.view, state: "updating", reduceMotion: reduceMotion)
        #expect(await waitUntil { update.phase == .updated })
        await settle(host.view)
        #expect(!update.canUpdate)
        #expect(update.installedVersion == "0.177.4")
        try snapshot(host.view, state: "updated", reduceMotion: reduceMotion)
    }

    private func click(_ point: CGPoint, in window: NSWindow) throws {
        let content = try #require(window.contentView)
        let location = content.convert(CGPoint(x: point.x,
                                              y: content.isFlipped ? point.y : content.bounds.height - point.y),
                                       to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
        }
    }

    private func settle(_ view: NSView) async {
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(20))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func snapshot(_ view: NSView, state: String, reduceMotion: Bool) throws {
        guard let directory = ProcessInfo.processInfo.environment["AGENT_UPDATE_REVIEW_DIRECTORY"] else { return }
        view.layoutSubtreeIfNeeded()
        let rendered = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        let bitmap = try #require(rendered)
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory)
            .appendingPathComponent("agent-update-\(state)-reduce-motion-\(reduceMotion).png"))
    }
}
