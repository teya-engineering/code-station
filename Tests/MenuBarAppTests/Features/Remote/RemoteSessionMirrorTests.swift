import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

struct RemoteSessionMirrorTests {
    private let header = RemoteHeader(title: "Fix the build", project: "app", agent: "Claude Code",
                                      branch: nil, state: "RUNNING", since: Date(timeIntervalSince1970: 0),
                                      failure: nil, isBusy: true, added: 0, removed: 0, context: nil,
                                      queuedPrompts: 0, hasEarlierMessages: false)

    private func tool(_ id: String, running: Bool) -> RemoteTool {
        RemoteTool(ToolUse(id: id, name: "Bash", input: #"{"command":"swift build"}"#,
                           result: running ? nil : "ok"))
    }

    private func answer(_ id: String, text: String, tools: [RemoteTool] = []) -> RemoteMessage {
        var blocks = [RemoteBlock(kind: "prose", text: text, tools: nil)]
        if !tools.isEmpty { blocks.insert(RemoteBlock(kind: "tools", text: nil, tools: tools), at: 0) }
        return RemoteMessage(id: id, role: "assistant", text: text, date: Date(timeIntervalSince1970: 1),
                             attachments: [], blocks: blocks)
    }

    private func mirror(_ messages: [RemoteMessage]) -> RemoteSessionMirror {
        RemoteSessionMirror(RemoteSnapshot(sessionID: "s", header: header, messages: messages,
                                           queued: [], permission: nil))
    }

    @Test func aGrowingAnswerAddsToItsLastProse() {
        var mirror = mirror([answer("a", text: "Hel")])

        let applied = mirror.apply(RemoteUpdate(changed: [.patch(id: "a", textAppend: "lo", tools: nil)]))
        #expect(applied)

        #expect(mirror.message("a")?.text == "Hello")
        #expect(mirror.message("a")?.blocks.last?.text == "Hello")
    }

    @Test func aToolThatFinishedReplacesTheRunningOne() {
        var mirror = mirror([answer("a", text: "", tools: [tool("t1", running: true)])])

        let applied = mirror.apply(RemoteUpdate(changed: [.patch(id: "a", textAppend: nil,
                                                           tools: [tool("t1", running: false)])]))
        #expect(applied)

        #expect(mirror.message("a")?.blocks.first?.tools?.first?.isRunning == false)
    }

    @Test func aPatchThatDoesNotFitChangesNothing() {
        var mirror = mirror([answer("a", text: "Hel")])
        let unknown = RemoteUpdate(header: header, changed: [.patch(id: "missing", textAppend: "x", tools: nil)])
        let wrongTool = RemoteUpdate(changed: [.patch(id: "a", textAppend: nil, tools: [tool("t9", running: false)])])

        let unknownFits = mirror.apply(unknown)
        #expect(!unknownFits)
        let wrongToolFits = mirror.apply(wrongTool)
        #expect(!wrongToolFits)

        #expect(mirror.message("a")?.text == "Hel")
    }

    @Test func aNewMessageArrivesInOrderAndAnOldOneFallsAway() {
        var mirror = mirror([answer("a", text: "First"), answer("b", text: "Second")])

        let applied = mirror.apply(RemoteUpdate(order: ["b", "c"],
                                          changed: [.full(answer("c", text: "Third"))]))
        #expect(applied)

        #expect(mirror.messages.map(\.id) == ["b", "c"])
        #expect(mirror.message("a") == nil)
    }

    @Test func aQuestionComesAndGoes() {
        var mirror = mirror([])
        let request = PermissionRequest(id: "q", toolName: "Bash", title: "Run checks",
                                        subject: "swift test", detail: "", input: Data(),
                                        suggestions: nil, alwaysTitle: nil, questions: [])

        let asked = mirror.apply(RemoteUpdate(permission: RemotePermission(request, runsIn: "main")))
        #expect(asked)
        #expect(mirror.permission?.id == "q")

        let cleared = mirror.apply(RemoteUpdate(permissionCleared: true))
        #expect(cleared)
        #expect(mirror.permission == nil)
    }
}
