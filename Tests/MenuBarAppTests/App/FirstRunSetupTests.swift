import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct FirstRunSetupTests {
    private let testPreferences = TestPreferences()
    @Test func keepsTheExistingAgentChoiceAndStartsWithConnection() {
        let setup = FirstRunSetup(initialAgent: .copilot)
        #expect(setup.selectedAgent == .copilot)
        #expect(setup.step == .agent)
    }

    @Test(arguments: [AgentReadiness.notInstalled, .checking, .signInNeeded, .failed])
    func anUnreadyAgentCanOnlyAdvanceByDeferring(_ readiness: AgentReadiness) {
        let setup = FirstRunSetup(initialAgent: .codex)
        setup.continueFromAgent(readiness: readiness)
        #expect(setup.step == .agent)
        setup.continueFromAgent(readiness: readiness, deferSetup: true)
        #expect(setup.step == .project)
        #expect(setup.agentWasDeferred)
        setup.step = .agent
        setup.continueFromAgent(readiness: .connected)
        #expect(setup.step == .project)
        #expect(!setup.agentWasDeferred)
    }

    @Test func finishingOpensTheProjectWithoutStartingWork() throws {
        try withStore { store, scratch in
            let repository = try GitRepo()
            let setup = FirstRunSetup(initialAgent: .codex)
            setup.projectURL = repository.url
            let originalHead = try repository.git("rev-parse", "HEAD")
            let originalWorktrees = try repository.git("worktree", "list", "--porcelain")
            #expect(store.projects.isEmpty)
            #expect(setup.finish(in: store, openProject: true))
            let project = try #require(store.projects.first)
            #expect(store.selectedProjectID == project.id)
            #expect(store.selection == nil)
            #expect(store.navigation.projectToReveal == project.id)
            #expect(store.sessions.isEmpty)
            #expect(try repository.git("rev-parse", "HEAD") == originalHead)
            #expect(try repository.git("worktree", "list", "--porcelain") == originalWorktrees)
            #expect(try repository.git("status", "--porcelain").isEmpty)
            #expect(ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json")).projects.count == 1)
        }
    }

    @Test func anExistingFolderSelectsItsProjectWithoutOpeningASession() throws {
        try withStore { store, scratch in
            let project = try #require(store.addProject(at: scratch.url))
            let session = store.newSession(in: project.id)
            store.selectSession(session.id)
            let setup = FirstRunSetup(initialAgent: .codex)
            setup.projectURL = scratch.url
            #expect(setup.finish(in: store, openProject: true))
            #expect(store.projects.count == 1)
            #expect(store.sessions.count == 1)
            #expect(store.selectedProjectID == project.id)
            #expect(store.selection == nil)
        }
    }

    @Test func skippingASelectedFolderFinishesOnHomeWithoutAddingIt() throws {
        try withStore { store, scratch in
            let setup = FirstRunSetup(initialAgent: .codex)
            setup.projectURL = scratch.url
            #expect(setup.finish(in: store, openProject: false))
            #expect(store.projects.isEmpty)
            #expect(store.selection == .home)
        }
    }

    @Test func aMissingFolderKeepsTheWizardOpen() throws {
        try withStore { store, scratch in
            let setup = FirstRunSetup(initialAgent: .codex)
            setup.projectURL = scratch.path("missing")
            #expect(!setup.finish(in: store, openProject: true))
            #expect(setup.projectFailure != nil)
            #expect(store.projects.isEmpty)
        }
    }

    @Test func aFailedProjectSaveCanBeRetriedWithoutDuplicatingTheProject() throws {
        try withStore { _, scratch in
            let blocked = scratch.path("blocked")
            let store = ProjectStore(preferences: testPreferences.store, storeURL: blocked.appendingPathComponent("projects.json"))
            try Data("not a folder".utf8).write(to: blocked)
            let setup = FirstRunSetup(initialAgent: .codex)
            setup.projectURL = scratch.url
            #expect(!setup.finish(in: store, openProject: true))
            #expect(setup.projectFailure != nil)
            try FileManager.default.removeItem(at: blocked)
            #expect(setup.finish(in: store, openProject: true))
            #expect(setup.projectFailure == nil)
            #expect(store.projects.count == 1)
        }
    }

    private func withStore(_ body: (ProjectStore, ScratchDirectory) throws -> Void) throws {
        let scratch = ScratchDirectory(prefix: "first-run")
        let store = ProjectStore(preferences: testPreferences.store, storeURL: scratch.path("projects.json"))
        try body(store, scratch)
    }
}
