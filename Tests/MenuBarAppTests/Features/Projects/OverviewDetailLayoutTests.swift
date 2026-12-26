import AppKit
import SwiftUI
import Testing
@testable import MenuBarApp
@testable import StationCore

// Each overview sits next to the sidebar in a window the user can make narrow. If
// any part of it refuses to shrink, SwiftUI widens the whole window content past the
// window, and both the sidebar and the page get cut off at the edges.
@MainActor
@Suite(.serialized)
struct OverviewDetailLayoutTests {
    enum Page: CaseIterable { case workspace, project }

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
            let frame = try #require(overviewControl(label, in: hosting.view)?.accessibilityFrame?(), "Missing \(label)")
            let local = window.convertFromScreen(frame)
            #expect(local.minX >= 0 && local.maxX <= 600 + pixel)
        }
    }

    @Test func plainFolderKeepsItsMembershipWhenPromotedAndMissingFoldersBlockNewSessions() async throws {
        let (store, scratch) = TestStore.make()
        let url = scratch.path("notes")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = try #require(store.addFolder(at: url))
        let workspace = try #require(store.addWorkspace(name: "Research", projectIDs: [folder.id],
                                                        leadProjectID: folder.id))
        store.selectProject(folder.id)
        let view = ProjectDetailView(projectID: folder.id)
            .environment(store)
            .environment(ShortcutStore(storageURL: scratch.path("shortcuts.json")))
            .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
            .environment(TerminalStore())
            .environment(WorkingTreeWatch(inspect: { _ in 0 }))
            .environment(OrphanedWorktreeMonitor())
            .environment(GitStatsCache())
            .environment(AppSettings(agentAvatarURL: scratch.path("avatar.png"), preferences: scratchDefaults()))
            .environment(\.accessibilityEnabled, true)
            .environment(\._accessibilityReduceMotion, true)
            .appOverlays()
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        let size = CGSize(width: 735, height: 800)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = host
        window.setContentSize(size)
        window.center()
        window.makeKeyAndOrderFront(nil)
        func button(_ label: String) -> AnyObject? { overviewControl(label, in: host.view) }

        await waitForLayout(host.view)
        #expect(button("New session") == nil)
        #expect(button("Snooze cleanup 1 day") == nil)
        try #require(button("Add notes to projects")?.accessibilityPerformPress?() == true)
        try #require(await layoutSettles(host.view) { button("New session")?.isAccessibilityEnabled?() == true })
        #expect(store.project(folder.id)?.kind == .project)
        #expect(store.workspace(workspace.id)?.leadProjectID == folder.id)
        #expect(button("Open Research, where notes leads") != nil)

        try FileManager.default.moveItem(at: url, to: scratch.path("moved"))
        store.renameProject(folder.id, to: "Notes")
        try #require(await layoutSettles(host.view) { button("New session")?.isAccessibilityEnabled?() == false })
        #expect(button("Terminal")?.isAccessibilityEnabled?() == false)
        #expect(button("New shortcut")?.isAccessibilityEnabled?() == false)
    }

    @Test(arguments: Page.allCases, [false, true])
    func pagingPreservesLayoutAndSearchReachesOtherPages(page: Page, reduced: Bool) async throws {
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
        let project = projects[0]
        let standalone = page == .project
        let placeID = standalone ? project.id : workspace.id
        let name = standalone ? project.name : workspace.name
        let relatedAction = standalone ? "Add to a workspace" : "Add project or folder"
        let menu = standalone ? "Project actions" : "Workspace actions"
        if standalone {
            try GitRepo.run(["update-ref", "refs/remotes/origin/main", "HEAD"], in: project.url)
            try GitRepo.run(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main"], in: project.url)
        }
        for index in 1...6 {
            let session: ChatSession
            if standalone {
                session = store.newSession(in: project.id,
                                           worktreePath: index == 1 ? project.path + "-copy" : nil,
                                           worktreeBranch: index == 1 ? "fix/checkout" : nil)
            } else {
                session = try #require(store.newSession(in: workspace.id, projects: [
                    SessionProject(projectID: project.id, worktreePath: project.path + "-copy"),
                    SessionProject(projectID: projects[1].id)
                ]))
            }
            boards.sessionCreated(session.id, knowing: [], skipping: [])
            let command = index == 1 ? "git fetch" : "git log --oneline --max-count=10 origin/main"
            let tool = ToolUse(id: "tool", name: "Bash", input: command, result: "done")
            let edit = ToolUse(id: "edit", name: "Edit", input: #"{"file_path":"a","old_string":"a","new_string":"b\nc"}"#, result: "done")
            store.append(ChatMessage(role: .assistant, tools: index.isMultiple(of: 2) ? [edit, tool] : [tool]), to: session.id)
            store.renameSession(session.id, to: "Review Android and iOS apps for bugs in build \(index)")
        }
        if standalone {
            let other = try #require(store.newSession(in: workspace.id, projects: [SessionProject(projectID: project.id)]))
            store.renameSession(other.id, to: "Only in workspace")
            store.selectProject(project.id)
        } else {
            store.selectWorkspace(workspace.id)
            store.setUsesWorktree(false, for: project.id, inWorkspace: workspace.id)
        }
        let shortcuts = ShortcutStore(storageURL: fixture.scratch.path("shortcuts.json"))
        for name in ["Build", "Tests", "Check"] {
            shortcuts.add(name: name, text: "./gradlew \(name.lowercased())", availableInAllProjects: true)
        }
        shortcuts.add(name: "Review PR", text: "Review this change", kind: .prompt, availableInAllProjects: true)

        let view = Group {
            if standalone {
                ProjectDetailView(projectID: project.id)
                    .environment(OrphanedWorktreeMonitor())
                    .environment(GitStatsCache())
                    .environment(ExplorerMemory())
            } else {
                WorkspaceDetailView(workspaceID: workspace.id)
            }
        }
        .environment(store)
        .environment(shortcuts)
        .environment(boards)
        .environment(SessionRunner(store: store, preferences: testPreferences.store, paths: [:]))
        .environment(TerminalStore())
        .environment(WorkingTreeWatch(inspect: { $0.hasSuffix("-copy") ? 2 : 0 }))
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

        func button(_ label: String) -> AnyObject? { overviewControl(label, in: host.view) }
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
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(page)-\(name)-\(reduced).png"))
        }

        if standalone {
            try #require(await layoutSettles(host.view) { button("Open Changes") != nil })
            #expect(button("Open Only in workspace") == nil)
            #expect(button("Snooze cleanup 1 day") != nil)
            #expect(button("Convert to workspace") != nil)
            #expect(button("Open Mobile, where mobile leads") != nil)
        }
        try await settle("first")
        let projectsY = try frame(relatedAction).midY
        let shortcutsY = try frame("New shortcut").midY
        #expect(try frame("Snooze cleanup 1 day").minY >= 0)
        #expect(button("Previous page")?.isAccessibilityEnabled?() == false)
        try click("Next page")
        try #require(await layoutSettles(host.view) { button("Next page")?.isAccessibilityEnabled?() == false })
        try await settle("last")
        #expect(try frame(relatedAction).midY == projectsY)
        #expect(try frame("New shortcut").midY == shortcutsY)
        let last = "Open Review Android and iOS apps for bugs in build 1"
        let row = try #require(button(last))
        let value = (row as? NSObject)?.value(forKey: "accessibilityValue") as? String
        if standalone {
            #expect(value?.contains("Worktree, fix/checkout") == true)
            #expect(value?.contains("2 uncommitted files") == true)
            #expect(value?.contains("-copy") == true)
        } else {
            #expect(value?.contains("mobile (worktree)") == true)
            #expect(value?.contains("mobile-ios (project folder)") == true)
        }
        try click("Previous page")
        try #require(await layoutSettles(host.view) { button("Previous page")?.isAccessibilityEnabled?() == false })

        try click("Next page")
        try #require(await waitUntil { button("Next page")?.isAccessibilityEnabled?() == false })
        let search = try #require(button("Search sessions") as? NSTextFieldCell)
        window.makeFirstResponder(search.controlView)
        let editor = try #require(window.firstResponder as? NSTextView)
        for term in ["git", "no match", standalone ? "fix/checkout" : "fetch"] {
            editor.selectAll(nil)
            editor.insertText(term, replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(await waitUntil { button(last) != nil && button("Next page") == nil })
        #expect(window.firstResponder === editor)
        try await settle("filtered")
        #expect(try frame(relatedAction).midY > projectsY)
        #expect(try frame("New shortcut").midY > shortcutsY)
        editor.selectAll(nil)
        editor.insertText("no match", replacementRange: editor.selectedRange())
        try #require(await waitUntil { button("Clear filters") != nil })
        try await settle("empty")
        try click("Clear filters")
        try #require(await waitUntil { button("Previous page")?.isAccessibilityEnabled?() == false })
        try await settle()
        if standalone {
            try click("Open Changes")
            try #require(await layoutSettles(host.view) { button("Next page") == nil })
            try click("Explorer")
            try await settle()
            try click("Sessions")
            try #require(await layoutSettles(host.view) { button("Next page") != nil })
            try await settle()
        } else {
            try click("Workspace lifetime")
            try await settle("lifetime")
            try click("Remove Mobile when it sits empty")
            try #require(await waitUntil { store.workspace(workspace.id)?.removeWhenEmptyAfterDays != nil })
            try await settle("temporary")
            try click("Close lifetime settings")
            try await settle()
        }
        try click("Set up boards")
        try await settle("boards")
        try click("Tell new sessions about \(name)")
        try #require(await waitUntil { boards.board(of: placeID)?.owner == placeID })
        let boardName = MessageBoardStore.firstBoardName
        try click("Tell new sessions about \(boardName)")
        try await settle("telling")
        #expect(boards.boardsTold(in: placeID).map(\.name) == [boardName])
        #expect(boards.untold(in: placeID).count == 6)
        try click("Tell existing sessions")
        try #require(await waitUntil { boards.untold(in: placeID).isEmpty })
        try click("Close message board settings")
        try #require(await waitUntil { button("Manage boards") != nil })
        if !standalone {
            store.removeProject(projects[2].id, fromWorkspace: workspace.id)
            shortcuts.add(name: "Lint", text: "./gradlew lint", availableInAllProjects: true)
        }
        for width in [1395, 735, 540] {
            window.setContentSize(CGSize(width: width, height: 1004))
            window.center()
            try await settle("width-\(width)")
            if width == 1395 { #expect(try frame("Snooze cleanup 1 day").minY >= 0) }
            #expect(try frame(menu).maxX <= CGFloat(width))
            if standalone {
                #expect(try frame("Project commands").maxX <= CGFloat(width))
                #expect(try frame("Base branch, origin/main").maxX <= CGFloat(width))
                #expect(try frame("Open Mobile, where mobile leads").height == 52)
            } else {
                let spacing = try frame("Checkout for mobile").midY - frame("Checkout for mobile-ios").midY
                #expect(spacing == 52)
            }
            let shortcutSpacing = try frame("Build").midY - frame("Tests").midY
            #expect(shortcutSpacing == 44)
            let stacked = try frame("New shortcut").midY < frame(relatedAction).midY
            #expect(stacked == (width <= 720))
        }
    }
}

@MainActor
func overviewControl(_ label: String, in view: NSView) -> AnyObject? {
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
