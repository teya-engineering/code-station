import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
@Suite(.serialized)
struct SelectionPersistenceTests {
    private let testPreferences = TestPreferences()
    @Test func restoresTheSelectedDestinationWithoutRewritingTheIndex() throws {
        let scratch = ScratchDirectory(prefix: "selection-persistence")
        let writes = FileWriteRecorder()
        let index = scratch.path("projects.json")
        let store = ProjectStore(preferences: testPreferences.store, storeURL: index, files: writes.client)
        let first = try TestStore.project(in: store, named: "api")
        let second = try TestStore.project(in: store, named: "web")
        let workspace = try #require(store.addWorkspace(
            name: "Checkout", projectIDs: [first.id, second.id], leadProjectID: first.id))
        let session = store.newSession(in: first.id)
        let indexWrites = writes.count(for: index)

        store.selectSession(session.id)
        let restoredSession = ProjectStore(preferences: testPreferences.store, storeURL: index)
        #expect(restoredSession.selection == .session(session.id))
        #expect(restoredSession.sidebarDestination == SidebarDestination(containerID: first.id,
                                                                        sessionID: session.id))
        #expect(writes.count(for: index) == indexWrites)

        store.selectWorkspace(workspace.id)
        #expect(ProjectStore(preferences: testPreferences.store, storeURL: index).selection == .workspace(workspace.id))
        #expect(writes.count(for: index) == indexWrites)

        store.selectProject(second.id)
        let restoredProject = ProjectStore(preferences: testPreferences.store, storeURL: index)
        #expect(restoredProject.selection == nil)
        #expect(restoredProject.selectedProjectID == second.id)
        #expect(writes.count(for: index) == indexWrites)

        store.selectHome()
        #expect(store.save())
        #expect(writes.count(for: index) == indexWrites)
    }

    @Test func insertingASessionSavesPendingMessagesAndWritesTheIndexOnce() throws {
        let scratch = ScratchDirectory(prefix: "session-insertion")
        let writes = FileWriteRecorder()
        let index = scratch.path("projects.json")
        let store = ProjectStore(preferences: testPreferences.store, storeURL: index, files: writes.client)
        let project = try TestStore.project(in: store)
        let current = store.newSession(in: project.id)
        store.append(ChatMessage(role: .assistant, text: "Pending reply"), to: current.id)
        let indexWrites = writes.count(for: index)

        let inserted = try store.insertSession(in: project.id).get()

        #expect(writes.count(for: index) == indexWrites + 1)
        #expect(store.selection == .session(inserted.id))
        let reopened = ProjectStore(preferences: testPreferences.store, storeURL: index)
        #expect(reopened.selection == .session(inserted.id))
        #expect(reopened.transcript(of: current.id).last?.text == "Pending reply")
    }
}

private final class FileWriteRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var writesByPath: [String: Int] = [:]

    var client: PersistentFileClient {
        PersistentFileClient(
            readIfPresent: { try PersistentFile.readIfPresent($0) },
            write: { [self] data, url in
                lock.withLock { writesByPath[url.path, default: 0] += 1 }
                try PersistentFile.write(data, to: url)
            },
            removeIfPresent: { try PersistentFile.removeIfPresent($0) })
    }

    func count(for url: URL) -> Int {
        lock.withLock { writesByPath[url.path, default: 0] }
    }
}
