import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// The workspace page sits next to the sidebar in a window the user can make narrow. If
// any part of it refuses to shrink, SwiftUI widens the whole window content past the
// window, and both the sidebar and the page get cut off at the edges.
@MainActor
@Suite(.serialized)
struct WorkspaceDetailLayoutTests {
    private let testPreferences = TestPreferences()

    @Test func aBusyWorkspaceStillFitsTheNarrowestWindow() async throws {
        let (store, scratch) = TestStore.make()
        let settings = AppSettings(
            agentAvatarURL: scratch.path("avatar.png"),
            preferences: scratchDefaults())
        var projects: [Project] = []
        for name in ["teya-developer-portal", "infra-metadata-api",
                     "infra-cicd-tektonkustomize", "cicd-guardrail-review"] {
            let project = try TestStore.project(in: store, named: name)
            try GitRepo.run(["init", "-q", "-b", "main"], in: project.url)
            try GitRepo.run(["config", "user.email", "test@example.com"], in: project.url)
            try GitRepo.run(["config", "user.name", "Test"], in: project.url)
            try GitRepo.run(["config", "commit.gpgsign", "false"], in: project.url)
            try GitRepo.run(["commit", "-q", "--allow-empty", "-m", "start"], in: project.url)
            projects.append(project)
        }
        // Keep the header busy with a long branch and uncommitted work.
        try GitRepo.run(["switch", "-q", "-c", "update-secrets-for-the-deploy-pipeline"],
                        in: projects[0].url)
        let workspace = try #require(store.addWorkspace(name: "Developer Portal",
                                                        projectIDs: projects.map(\.id),
                                                        leadProjectID: projects[0].id,
                                                        removeWhenEmptyAfterDays: 3))

        // Long shortcut names and commands, with a prompt, fill the Shortcuts card.
        let shortcuts = ShortcutStore(storageURL: scratch.path("shortcuts.json"))
        shortcuts.add(name: "Run the whole integration suite against staging",
                      text: "./gradlew integrationTest --tests '*Portal*' -Penvironment=staging",
                      projectID: projects[1].id)
        shortcuts.add(name: "Summarise the open pull requests for the deploy pipeline",
                      text: "Summarise every open pull request.", kind: .prompt,
                      availableInAllProjects: true)

        let view = WorkspaceDetailView(workspaceID: workspace.id)
            .environment(store)
            .environment(shortcuts)
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(\.accessibilityEnabled, true)
            .environment(TerminalStore())
            .environment(WorkingTreeWatch(inspect: { _ in 1 }))
            .environment(settings)
            .transaction { $0.disablesAnimations = true }
            .appOverlays()
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = hosting
        window.setContentSize(CGSize(width: 600, height: 900))
        window.center()
        window.makeKeyAndOrderFront(nil)
        await waitForLayout(hosting.view)
        let pixel = 1 / window.backingScaleFactor
        #expect(hosting.sizeThatFits(in: hosting.view.bounds.size).width <= 600 + pixel)
        for label in ["Workspace actions", "Add project or folder", "New shortcut", "New session"] {
            let frame = try #require(control(label, in: hosting.view)?.accessibilityFrame?(), "Missing \(label)")
            let local = window.convertFromScreen(frame)
            #expect(local.minX >= 0 && local.maxX <= 600 + pixel)
        }
    }

    @Test(arguments: [false, true])
    func pagingPreservesLayoutAndSearchReachesOtherPages(reduced: Bool) async throws {
        let fixture = BoardFixture()
        defer { withExtendedLifetime(fixture) {} }
        let store = fixture.store
        let boards = try #require(fixture.boards)
        let projects = try ["mobile", "mobile-ios", "services"].map { try fixture.project($0) }
        for project in projects {
            try GitRepo.run(["init", "-q", "-b", "main"], in: project.url)
            try GitRepo.run(["-c", "user.email=test@example.com", "-c", "user.name=Test",
                             "-c", "commit.gpgsign=false", "commit", "-q", "--allow-empty", "-m", "start"],
                            in: project.url)
        }
        let workspace = try #require(store.addWorkspace(name: "Mobile", projectIDs: projects.map(\.id),
                                                        leadProjectID: projects[0].id))
        for index in 1...6 {
            let session = try #require(store.newSession(in: workspace.id, projects: [
                SessionProject(projectID: projects[0].id, worktreePath: projects[0].path + "-copy"),
                SessionProject(projectID: projects[1].id)
            ]))
            boards.sessionCreated(session.id, knowing: [], skipping: [])
            let command = index == 1 ? "git fetch" : "git log --oneline --max-count=10 origin/main"
            let tool = ToolUse(id: "tool", name: "Bash", input: command, result: "done")
            let edit = ToolUse(id: "edit", name: "Edit", input: #"{"file_path":"a","old_string":"a","new_string":"b\nc"}"#, result: "done")
            store.append(ChatMessage(role: .assistant, tools: index.isMultiple(of: 2) ? [edit, tool] : [tool]), to: session.id)
            store.renameSession(session.id, to: "Review Android and iOS apps for bugs in build \(index)")
        }
        store.selectWorkspace(workspace.id)
        store.setUsesWorktree(false, for: projects[0].id, inWorkspace: workspace.id)
        let shortcuts = ShortcutStore(storageURL: fixture.scratch.path("shortcuts.json"))
        for name in ["Build", "Tests", "Check"] {
            shortcuts.add(name: name, text: "./gradlew \(name.lowercased())", availableInAllProjects: true)
        }
        shortcuts.add(name: "Review PR", text: "Review this change", kind: .prompt, availableInAllProjects: true)

        let view = WorkspaceDetailView(workspaceID: workspace.id)
            .environment(store)
            .environment(shortcuts)
            .environment(boards)
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(TerminalStore())
            .environment(WorkingTreeWatch(inspect: { _ in 0 }))
            .environment(AppSettings(agentAvatarURL: fixture.scratch.path("avatar.png"), preferences: scratchDefaults()))
            .overlay { DialogHost() }
            .environment(DialogPresenter())
            .environment(MenuPresenter())
            .environment(TooltipPresenter())
            .environment(CarryPresenter())
            .environment(\.accessibilityEnabled, true)
            .environment(\._accessibilityReduceMotion, reduced)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let size = CGSize(width: 961, height: 800)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        window.appearance = NSAppearance(named: reduced ? .darkAqua : .aqua)
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        await waitForLayout(host.view)

        func button(_ label: String) -> AnyObject? { control(label, in: host.view) }
        func frame(_ label: String) throws -> CGRect {
            window.convertFromScreen(try #require(button(label)?.accessibilityFrame?(), "Missing \(label)"))
        }
        func click(_ label: String) throws {
            let item = try #require(button(label), "Missing \(label)")
            try #require(item.accessibilityPerformPress?() == true, "Could not press \(label)")
        }
        func settle(_ name: String? = nil) async throws {
            if !reduced { try await Task.sleep(for: .seconds(Motion.flightDuration + Motion.hoverDuration)) }
            await waitForLayout(host.view)
            guard let name else { return }
            guard let folder = ProcessInfo.processInfo.environment["WORKSPACE_PREVIEWS"] else { return }
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let view = host.view
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(reduced).png"))
        }

        try await settle("first")
        let projectsY = try frame("Add project or folder").midY
        let shortcutsY = try frame("New shortcut").midY
        #expect(try frame("Set up boards").minY >= 0)
        #expect(button("Previous page")?.isAccessibilityEnabled?() == false)
        try click("Next page")
        try #require(await layoutSettles(host.view) { button("Next page")?.isAccessibilityEnabled?() == false })
        try await settle("last")
        #expect(try frame("Add project or folder").midY == projectsY)
        #expect(try frame("New shortcut").midY == shortcutsY)
        let last = "Open Review Android and iOS apps for bugs in build 1"
        let row = try #require(button(last))
        let value = (row as? NSObject)?.value(forKey: "accessibilityValue") as? String
        #expect(value?.contains("mobile (worktree)") == true)
        #expect(value?.contains("mobile-ios (project folder)") == true)
        try click("Previous page")
        try #require(await layoutSettles(host.view) { button("Previous page")?.isAccessibilityEnabled?() == false })

        try click("Next page")
        try #require(await waitUntil { button("Next page")?.isAccessibilityEnabled?() == false })
        let search = try #require(button("Search sessions") as? NSTextFieldCell)
        window.makeFirstResponder(search.controlView)
        let editor = try #require(window.firstResponder as? NSTextView)
        for term in ["git", "no match", "fetch"] {
            editor.selectAll(nil)
            editor.insertText(term, replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(await waitUntil { button(last) != nil && button("Next page") == nil })
        #expect(window.firstResponder === editor)
        try await settle("filtered")
        #expect(try frame("Add project or folder").midY > projectsY)
        #expect(try frame("New shortcut").midY > shortcutsY)
        editor.selectAll(nil)
        editor.insertText("no match", replacementRange: editor.selectedRange())
        try #require(await waitUntil { button("Clear filters") != nil })
        try await settle("empty")
        try click("Clear filters")
        try #require(await waitUntil { button("Previous page")?.isAccessibilityEnabled?() == false })
        try await settle()
        try click("Workspace lifetime")
        try await settle("lifetime")
        try click("Remove Mobile when it sits empty")
        try #require(await waitUntil { store.workspace(workspace.id)?.removeWhenEmptyAfterDays != nil })
        try await settle("temporary")
        try click("Close lifetime settings")
        try await settle()
        try click("Set up boards")
        try await settle("boards")
        try click("Tell new sessions about Mobile")
        try #require(await waitUntil { boards.board(of: workspace.id)?.owner == workspace.id })
        try click("Tell new sessions about Main Board")
        try await settle("telling")
        #expect(boards.boardsTold(in: workspace.id).map(\.name) == ["Main Board"])
        #expect(boards.untold(in: workspace.id).count == 6)
        try click("Tell existing sessions")
        try #require(await waitUntil { boards.untold(in: workspace.id).isEmpty })
        try click("Close message board settings")
        try #require(await waitUntil { button("Manage boards") != nil })
        for width in [1395, 735, 540] {
            window.setContentSize(CGSize(width: width, height: 1004))
            window.center()
            try await settle("width-\(width)")
            if width == 1395 { #expect(try frame("Manage boards").minY >= 0) }
            #expect(try frame("Workspace actions").maxX <= CGFloat(width))
            let stacked = try frame("New shortcut").midY < frame("Add project or folder").midY
            #expect(stacked == (width <= 720))
        }
    }

    private func control(_ label: String, in view: NSView) -> AnyObject? {
        func find(_ element: AnyObject) -> AnyObject? {
            if element.accessibilityLabel?() == label { return element }
            if element.accessibilityRole?() == .textField, label == "Search sessions" { return element }
            if let scroll = element as? NSScrollView {
                // AppKit returns only native children for a SwiftUI scroll view. Hit the
                // content group to get the SwiftUI controls, including offscreen rows.
                let frame = scroll.accessibilityFrame()
                let point = CGPoint(x: frame.minX + 48, y: frame.maxY - 32)
                var hit = view.accessibilityHitTest(point) as AnyObject?
                while let node = hit, node !== scroll, node !== view {
                    let parent = node.accessibilityParent?() as AnyObject?
                    if parent === scroll, node.accessibilityRole?() == .group { return find(node) }
                    hit = parent
                }
            }
            for child in element.accessibilityChildren?() ?? [] {
                if let found = find(child as AnyObject) { return found }
            }
            return nil
        }
        return find(view)
    }
}
