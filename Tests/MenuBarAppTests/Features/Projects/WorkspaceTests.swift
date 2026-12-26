import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct WorkspaceTests {
    private let testPreferences = TestPreferences()
    private let store: ProjectStore
    private let scratch: ScratchDirectory

    init() {
        (store, scratch) = TestStore.make()
    }

    @Test func olderWorkspacesKeepTheExistingWorktreeDefault() throws {
        let first = UUID()
        let second = UUID()
        let id = UUID()
        let data = Data("""
            {
              "id": "\(id.uuidString)",
              "name": "Payments",
              "projectIDs": ["\(first.uuidString)", "\(second.uuidString)"],
              "leadProjectID": "\(first.uuidString)"
            }
            """.utf8)

        let workspace = try JSONDecoder().decode(ProjectWorkspace.self, from: data)

        #expect(workspace.worktreeProjectIDs == [first, second])
    }

    @Test func selectingAWorkspaceClosesTheOpenConversation() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))
        let session = store.newSession(in: first.id)
        store.append(ChatMessage(role: .user, text: "hello"), to: session.id)

        store.selectWorkspace(workspace.id)
        // The messages go once the write they owe lands, not inside the click.
        #expect(store.save())

        #expect(store.selection == .workspace(workspace.id))
        #expect(!store.isTranscriptLoaded(session.id))
    }

    // A workspace can hold any number of members, so losing one leaves it standing. Only
    // the sessions that worked in the removed project go with it.
    @Test func removingAProjectKeepsItsWorkspacesAndDropsOnlyTheSessionsThatUsedIt() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))
        let both = try #require(store.newSession(
            in: workspace.id,
            projects: [SessionProject(projectID: first.id),
                       SessionProject(projectID: second.id)]))

        store.removeProject(second.id)

        #expect(store.workspace(workspace.id)?.projectIDs == [first.id])
        #expect(store.workspace(workspace.id)?.leadProjectID == first.id)
        #expect(store.session(both.id) == nil)
        let alone = try #require(store.newSession(
            in: workspace.id, projects: [SessionProject(projectID: first.id)]))

        store.removeProject(first.id)

        #expect(store.workspace(workspace.id)?.projectIDs == [])
        #expect(store.workspace(workspace.id)?.leadProjectID == nil)
        #expect(store.session(alone.id) == nil)
    }

    @Test func updatesWorkspaceDefaultsAndMembership() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let third = try TestStore.project(in: store, named: "docs")
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))

        store.addProject(third.id, toWorkspace: workspace.id)
        store.setLeadProject(second.id, inWorkspace: workspace.id)
        store.setUsesWorktree(true, for: second.id, inWorkspace: workspace.id)
        store.removeProject(first.id, fromWorkspace: workspace.id)

        let updated = try #require(store.workspace(workspace.id))
        #expect(updated.projectIDs == [second.id, third.id])
        #expect(updated.leadProjectID == second.id)
        #expect(updated.worktreeProjectIDs.contains(second.id))
        #expect(!updated.worktreeProjectIDs.contains(first.id))
    }

    @Test func undoRemovalRestoresTheLeadAndKeepsOtherCheckoutEdits() throws {
        let api = try TestStore.project(in: store, named: "api")
        let web = try TestStore.project(in: store, named: "web")
        let id = try #require(store.addWorkspace(name: "Checkout", projectIDs: [api.id, web.id],
                                                 leadProjectID: api.id)).id
        store.setUsesWorktree(true, for: api.id, inWorkspace: id)
        let before = try #require(store.workspace(id))
        store.removeProject(api.id, fromWorkspace: id)
        store.setUsesWorktree(true, for: web.id, inWorkspace: id)
        store.undoRemoveProject(api, fromWorkspace: before)
        let restored = try #require(store.workspace(id))
        #expect(restored.projectIDs == before.projectIDs)
        #expect(restored.leadProjectID == api.id)
        #expect(Set(restored.worktreeProjectIDs) == [api.id, web.id])
    }

    @Test func deletingAWorkspaceDropsItsSessionsAndKeepsTheProjects() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))
        let shared = try #require(store.newSession(
            in: workspace.id,
            projects: [SessionProject(projectID: first.id, worktreePath: nil, worktreeBranch: nil),
                       SessionProject(projectID: second.id, worktreePath: nil, worktreeBranch: nil)]))
        let standalone = store.newSession(in: first.id)
        store.selectWorkspace(workspace.id)

        store.removeWorkspace(workspace.id)

        #expect(store.workspace(workspace.id) == nil)
        #expect(store.session(shared.id) == nil)
        #expect(store.session(standalone.id) != nil)
        #expect(store.projects.map(\.id) == [first.id, second.id])
        #expect(store.selection == nil)
    }

    @Test func aWorkspaceCanLoseEveryProject() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(name: "Checkout",
                                                        projectIDs: [first.id, second.id],
                                                        leadProjectID: first.id))

        store.removeProject(first.id, fromWorkspace: workspace.id)
        #expect(store.workspace(workspace.id)?.projectIDs == [second.id])
        #expect(store.workspace(workspace.id)?.leadProjectID == second.id)

        store.removeProject(second.id, fromWorkspace: workspace.id)
        #expect(store.workspace(workspace.id)?.projectIDs == [])
        #expect(store.workspace(workspace.id)?.leadProjectID == nil)
        #expect(store.projects.map(\.id) == [first.id, second.id])
    }

    @Test func aWorkspaceWithOneProjectStartsASessionInIt() throws {
        let only = try TestStore.project(in: store, named: "api")
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [only.id],
                                                        leadProjectID: nil))
        #expect(workspace.leadProjectID == only.id)

        let session = try #require(store.newSession(
            in: workspace.id, projects: [SessionProject(projectID: only.id)]))

        #expect(session.workspaceID == workspace.id)
        #expect(store.workingDirectories(for: session) == [only.path])
    }

    // With no project to work in, a session gets a folder the app makes for its
    // workspace. The folder is shared by the workspace's sessions, never listed as a
    // project, and deleted with the workspace.
    @Test func anEmptyWorkspaceWorksInAFolderOfItsOwn() throws {
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        #expect(workspace.projectIDs.isEmpty)
        #expect(workspace.leadProjectID == nil)

        let first = try #require(store.newSession(in: workspace.id, projects: []))
        let second = try #require(store.newSession(in: workspace.id, projects: []))

        let home = try #require(store.workingDirectory(for: first))
        #expect(home.pathRelative(to: store.workspaceHomesURL.path)?.isEmpty == false)
        #expect(FileManager.default.fileExists(atPath: home))
        #expect(store.workingDirectory(for: second) == home)
        #expect(store.workspace(workspace.id)?.homeProjectID == first.projectID)
        #expect(store.projects.isEmpty)
        #expect(store.project(first.projectID)?.kind == .workspaceHome)
        #expect(store.save())

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(reopened.session(first.id).flatMap(reopened.workingDirectory) == home)

        store.removeWorkspace(workspace.id)

        #expect(store.folders.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: home))
    }

    // The page can ask for the folder before any session has needed it, for a terminal or
    // Finder. It is made then, saved, and the first session works in the same one.
    @Test func theOwnFolderCanBeMadeBeforeTheFirstSession() throws {
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        #expect(workspace.homeProjectID == nil)

        let home = try #require(store.ownFolder(ofWorkspace: workspace.id))
        #expect(FileManager.default.fileExists(atPath: home.path))
        #expect(store.ownFolder(ofWorkspace: workspace.id)?.id == home.id)
        #expect(store.save())

        let session = try #require(store.newSession(in: workspace.id, projects: []))
        #expect(store.workingDirectory(for: session) == home.path)

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(reopened.workspace(workspace.id)?.homeProjectID == home.id)
    }

    // The own folder is a git repository, so scratch work can be committed and diffed.
    // A folder made before that, with no repository yet, gets one the next time it is
    // used, and a repository already there is left alone.
    @Test func theOwnFolderIsAGitRepository() throws {
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        let home = try #require(store.ownFolder(ofWorkspace: workspace.id))
        #expect(home.isGitRepository)

        let git = home.url.appendingPathComponent(".git")
        let marker = git.appendingPathComponent("kept")
        try Data().write(to: marker)
        _ = store.ownFolder(ofWorkspace: workspace.id)
        #expect(FileManager.default.fileExists(atPath: marker.path))

        try FileManager.default.removeItem(at: git)
        let session = try #require(store.newSession(in: workspace.id, projects: []))
        #expect(store.project(session.projectID)?.isGitRepository == true)
    }

    // A project attached later joins the session and leads the workspace from then on,
    // but the session that started without one keeps working where it began.
    @Test func attachingAProjectToASessionThatStartedWithNoneKeepsItsFolder() throws {
        let project = try TestStore.project(in: store, named: "api")
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        let session = try #require(store.newSession(in: workspace.id, projects: []))
        let home = try #require(store.workingDirectory(for: session))

        let attached = try store.attachProject(SessionProject(projectID: project.id),
                                               toSession: session.id,
                                               newWorkspaceRemovalDays: nil).get()

        #expect(attached.workspaceID == workspace.id)
        #expect(store.workingDirectories(for: attached) == [home, project.path])
        #expect(store.workspace(workspace.id)?.projectIDs == [project.id])
        #expect(store.workspace(workspace.id)?.leadProjectID == project.id)
        #expect(store.workspaces.count == 1)
    }

    // A workspace with no member has no lead to hold a session to, so a project attached
    // to one session alone leads that session.
    @Test func aSessionInAnEmptyWorkspaceCanBringItsOwnProject() throws {
        let project = try TestStore.project(in: store, named: "api")
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))

        let session = try #require(store.newSession(
            in: workspace.id, projects: [SessionProject(projectID: project.id)]))

        #expect(store.workingDirectories(for: session) == [project.path])
        #expect(store.workspace(workspace.id)?.projectIDs == [])
    }

    // A workspace can keep its projects for context only. No member leads, so a session
    // works in the workspace's own folder and every project it was given is attached.
    @Test func aWorkspaceWithProjectsCanWorkInItsOwnFolder() throws {
        let api = try TestStore.project(in: store, named: "api")
        let web = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Investigation", projectIDs: [api.id, web.id], leadProjectID: nil,
            worksInOwnFolder: true))
        #expect(workspace.projectIDs == [api.id, web.id])
        #expect(workspace.leadProjectID == nil)

        let session = try #require(store.newSession(
            in: workspace.id,
            projects: [SessionProject(projectID: api.id), SessionProject(projectID: web.id)]))

        let home = try #require(store.workingDirectory(for: session))
        #expect(store.project(session.projectID)?.kind == .workspaceHome)
        #expect(home.pathRelative(to: store.workspaceHomesURL.path)?.isEmpty == false)
        #expect(store.workingDirectories(for: session) == [home, api.path, web.path])
        #expect(store.save())

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(reopened.workspace(workspace.id)?.worksInOwnFolder == true)
        #expect(reopened.workspace(workspace.id)?.leadProjectID == nil)
    }

    // The choice holds as the workspace changes: a project added later is attached like
    // the rest, and only naming a lead ends it.
    @Test func aWorkspaceWithNoLeadKeepsNoneUntilOneIsNamed() throws {
        let api = try TestStore.project(in: store, named: "api")
        let web = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Investigation", projectIDs: [api.id], leadProjectID: nil,
            worksInOwnFolder: true))

        store.addProject(web.id, toWorkspace: workspace.id)

        #expect(store.workspace(workspace.id)?.projectIDs == [api.id, web.id])
        #expect(store.workspace(workspace.id)?.leadProjectID == nil)

        store.setLeadProject(web.id, inWorkspace: workspace.id)

        #expect(store.workspace(workspace.id)?.leadProjectID == web.id)
        #expect(store.workspace(workspace.id)?.worksInOwnFolder == false)
    }

    // Giving up the lead keeps every member, and taking it back hands it to the first.
    // A session that started under one rule stays where it began.
    @Test func aWorkspaceCanGiveUpItsLeadAndTakeItBack() throws {
        let api = try TestStore.project(in: store, named: "api")
        let web = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Checkout", projectIDs: [api.id, web.id], leadProjectID: api.id))
        let before = try #require(store.newSession(
            in: workspace.id,
            projects: [SessionProject(projectID: api.id), SessionProject(projectID: web.id)]))

        store.setWorksInOwnFolder(true, inWorkspace: workspace.id)

        #expect(store.workspace(workspace.id)?.projectIDs == [api.id, web.id])
        #expect(store.workspace(workspace.id)?.leadProjectID == nil)
        #expect(store.session(before.id).flatMap(store.workingDirectory) == api.path)

        store.setWorksInOwnFolder(false, inWorkspace: workspace.id)

        #expect(store.workspace(workspace.id)?.leadProjectID == api.id)
        #expect(store.workspace(workspace.id)?.worksInOwnFolder == false)
    }

    // A swarm member copies its coordinator's checkouts, so it works where the
    // coordinator works even after the workspace gave up its lead.
    @Test func aSessionCopiedFromAnotherKeepsItsLayout() throws {
        let api = try TestStore.project(in: store, named: "api")
        let web = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Checkout", projectIDs: [api.id, web.id], leadProjectID: api.id))
        store.setWorksInOwnFolder(true, inWorkspace: workspace.id)
        let checkouts = [
            SessionProject(projectID: api.id, worktreePath: "/tmp/api-wt", worktreeBranch: "member"),
            SessionProject(projectID: web.id, worktreePath: "/tmp/web-wt", worktreeBranch: "member"),
        ]

        let copied = try #require(store.newSession(in: workspace.id, projects: checkouts,
                                                   copyingLayout: true))

        #expect(copied.projectID == api.id)
        #expect(copied.worktreePath == "/tmp/api-wt")
        #expect(copied.sessionProjects == checkouts)
    }

    // The app deletes a workspace's own folder with the workspace, so it can never be
    // added as a project or a folder the person keeps.
    @Test func aWorkspacesOwnFolderCannotBeAdded() throws {
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))
        let session = try #require(store.newSession(in: workspace.id, projects: []))
        let home = try #require(store.workingDirectory(for: session))
        let inside = URL(fileURLWithPath: home).appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)

        #expect(store.addProject(at: URL(fileURLWithPath: home)) == nil)
        #expect(store.addProject(at: inside) == nil)
        #expect(store.addFolder(at: inside) == nil)
        #expect(store.projects.isEmpty)
    }

    // A session in a workspace's own folder has no project page, so no project stays
    // selected from before.
    @Test func openingASessionInAWorkspacesOwnFolderClearsTheSelectedProject() throws {
        let api = try TestStore.project(in: store, named: "api")
        store.selectedProjectID = api.id
        let workspace = try #require(store.addWorkspace(name: "Logs", projectIDs: [],
                                                        leadProjectID: nil))

        _ = try #require(store.newSession(in: workspace.id, projects: []))

        #expect(store.selectedProjectID == nil)
    }

    @Test func aPlainFolderJoinsAWorkspaceWithoutBecomingAProject() throws {
        let url = scratch.path("runbooks")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = try #require(store.addFolder(at: url))
        #expect(folder.kind == .folder)
        #expect(store.projects.isEmpty)
        #expect(store.addFolder(at: url)?.id == folder.id)

        let workspace = try #require(store.addWorkspace(name: "Runbooks",
                                                        projectIDs: [folder.id],
                                                        leadProjectID: nil))
        #expect(workspace.leadProjectID == folder.id)
        #expect(store.save())

        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: store.storeURL)
        #expect(reopened.projects.isEmpty)
        #expect(reopened.plainFolders.map(\.id) == [folder.id])
        #expect(reopened.lead(of: workspace)?.path == folder.path)

        store.removeProject(folder.id, fromWorkspace: workspace.id)

        #expect(store.plainFolders.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path))

        store.undoRemoveProject(folder, fromWorkspace: workspace)
        let restored = try #require(store.workspace(workspace.id))
        #expect(store.lead(of: restored)?.path == folder.path)
        #expect(store.projects.isEmpty)
    }

    // A plain folder opens its page from its workspace, but it has no sidebar row to
    // reveal and is never the page the window falls back to.
    @Test func aPlainFolderOpensItsPageWithoutASidebarRow() throws {
        let url = scratch.path("omnicorp")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = try #require(store.addFolder(at: url))
        _ = try #require(store.addWorkspace(name: "Omnicorp", projectIDs: [folder.id],
                                            leadProjectID: folder.id))

        store.selectProject(folder.id)

        #expect(store.selectedProject?.id == folder.id)
        #expect(store.navigation.projectToReveal == nil)
        #expect(store.navigation.sidebarHighlight == nil)

        store.selectedProjectID = folder.id
        #expect(store.selectedProjectID == nil)
    }

    @Test func aPlainFolderTakesTheEditsMadeOnItsPage() throws {
        let url = scratch.path("omnicorp")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = try #require(store.addFolder(at: url))

        store.renameProject(folder.id, to: "Omnicorp")
        store.setBaseBranch("upstream/main", forProject: folder.id)
        store.setSidebarAvatarIndex(3, forProject: folder.id)

        let edited = try #require(store.project(folder.id))
        #expect(edited.name == "Omnicorp")
        #expect(edited.baseBranch == "upstream/main")
        #expect(edited.sidebarAvatarIndex == 3)
        #expect(edited.kind == .folder)
        #expect(store.projects.isEmpty)
    }

    @Test func aFolderNothingUsesIsForgotten() throws {
        let url = scratch.path("notes")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        store.addFolder(at: url)

        store.forgetUnusedFolders()

        #expect(store.plainFolders.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    // Adding the same folder as a project keeps the id the workspace already holds it
    // under, so nothing that uses it has to be told.
    @Test func aPlainFolderBecomesAProjectUnderTheSameID() throws {
        let url = scratch.path("runbooks")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let folder = try #require(store.addFolder(at: url))
        let workspace = try #require(store.addWorkspace(name: "Runbooks",
                                                        projectIDs: [folder.id],
                                                        leadProjectID: nil))

        let project = try #require(store.addProject(at: url))

        #expect(project.id == folder.id)
        #expect(project.kind == .project)
        #expect(store.projects.map(\.id) == [folder.id])
        #expect(store.plainFolders.isEmpty)
        #expect(store.workspace(workspace.id)?.projectIDs == [folder.id])
    }

    @Test func excludesTasksFromWorkspaces() throws {
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let task = try store.addTask(
            named: "Reply as a bot",
            prompt: "Reply to the message.",
            in: scratch.path("tasks"))
            .get()

        #expect(store.regularProjects.map(\.id) == [first.id, second.id])
        let workspace = try #require(store.addWorkspace(
            name: "Checkout",
            projectIDs: [first.id, task.id, second.id],
            leadProjectID: first.id))
        #expect(workspace.projectIDs == [first.id, second.id])

        store.addProject(task.id, toWorkspace: workspace.id)

        #expect(store.workspace(workspace.id)?.projectIDs == [first.id, second.id])
    }
}
