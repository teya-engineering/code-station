import Foundation

// Each process owns one conversation. The lock serializes pipe reads, task refreshes,
// and user input so a late task-list reply cannot finish a newer turn.
//
// The connection owns the pipe, the lock and whether the conversation is still open.
// What is said over the pipe belongs to a driver, one for each protocol.
package final class AgentSessionConnection: @unchecked Sendable {
    private let lock = NSLock()
    package let launch: AgentServerLaunch
    private let wire: AgentWire
    private let driver: any AgentSessionDriver
    private var closed = false

    package init(launch: AgentServerLaunch, write: @escaping @Sendable (Data) -> Bool) {
        self.launch = launch
        wire = AgentWire(format: launch.agent == .copilot ? .contentLength : .jsonLines, write: write)
        driver = switch launch.agent {
        case .codex: CodexSessionDriver(launch: launch, wire: wire)
        case .kiro, .opencode: ACPSessionDriver(launch: launch, wire: wire)
        default: CopilotSessionDriver(launch: launch, wire: wire)
        }
    }

    package func start(_ prompt: String) -> Bool {
        lock.withLock {
            driver.start(prompt)
            return !wire.failed
        }
    }

    package func send(_ prompt: String) -> Bool {
        lock.withLock {
            guard !closed, driver.send(prompt) else { return false }
            return !wire.failed
        }
    }

    // Puts a prompt into the turn that is running instead of waiting for it to end. The
    // request id comes back so the reply can be matched to the prompt it carried; nil
    // means there is no live turn to steer, and the prompt should wait in the queue.
    package func steer(_ prompt: String) -> Int? {
        lock.withLock {
            guard !closed, let id = driver.steer(prompt) else { return nil }
            return wire.failed ? nil : id
        }
    }

    package var hasActiveTurn: Bool {
        lock.withLock { !closed && driver.hasActiveTurn }
    }

    package func refreshTasks(at date: Date = Date()) -> Bool {
        lock.withLock {
            guard !closed else { return true }
            guard driver.refresh(at: date) else { return false }
            return !wire.failed
        }
    }

    package func close() {
        lock.withLock { closed = true }
    }

    package func cancelTasks() -> Bool {
        lock.withLock {
            guard !closed, driver.cancel() else { return false }
            return !wire.failed
        }
    }

    package func receive(_ data: Data) -> [StreamEvent] {
        lock.withLock {
            guard !closed else { return [] }
            wire.append(data)
            var events: [StreamEvent] = []
            while let object = wire.next() {
                events += receive(AgentRPCMessage(object))
            }
            if wire.failed { events.append(.finished(isError: true, message: "Could not write to the agent session.")) }
            return events
        }
    }

    private func receive(_ message: AgentRPCMessage) -> [StreamEvent] {
        if let method = message.method {
            // Once the turn is being ended, nothing the agent says or asks counts.
            guard !driver.ending else { return [] }
            if let id = message.id {
                return driver.serverRequest(id: id, method: method, params: message.params)
            }
            return driver.notification(method, message.params)
        }
        guard let id = message.id as? Int else { return [] }
        return driver.response(id: id, message)
    }

    package func answer(_ request: PermissionRequest, with answer: PermissionAnswer) -> Bool {
        lock.withLock {
            guard !closed, driver.answer(request, with: answer) else { return false }
            return !wire.failed
        }
    }
}

// One protocol's side of a conversation. A driver is only ever called with the
// connection's lock held, so it keeps no lock of its own.
package protocol AgentSessionDriver: AnyObject {
    // Set once the turn is being ended, after which the agent is no longer listened to.
    var ending: Bool { get }
    var hasActiveTurn: Bool { get }

    func start(_ prompt: String)
    // False when there is no open session to send to.
    func send(_ prompt: String) -> Bool
    func steer(_ prompt: String) -> Int?
    // Asks for the background work an idle turn left behind. False when a request has
    // waited too long for its answer.
    func refresh(at date: Date) -> Bool
    // False when there is no open session to cancel.
    func cancel() -> Bool

    func notification(_ method: String, _ params: [String: Any]) -> [StreamEvent]
    func serverRequest(id: Any, method: String, params: [String: Any]) -> [StreamEvent]
    func response(id: Int, _ message: AgentRPCMessage) -> [StreamEvent]
    // False when the request is not one this conversation is waiting on.
    func answer(_ request: PermissionRequest, with answer: PermissionAnswer) -> Bool
}

extension AgentSessionDriver {
    package var hasActiveTurn: Bool { false }
    package func steer(_ prompt: String) -> Int? { nil }
}

// The pipe to the agent, as JSON-RPC messages. A message that cannot be written or read
// marks the wire as failed, which ends the turn.
package final class AgentWire {
    private var framer: AgentMessageFramer
    private let write: @Sendable (Data) -> Bool
    package private(set) var failed = false

    package init(format: AgentMessageFramer.Format, write: @escaping @Sendable (Data) -> Bool) {
        framer = AgentMessageFramer(format: format)
        self.write = write
    }

    package func request(_ id: Int, _ method: String, _ params: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
    }

    package func notify(_ method: String, _ params: [String: Any]) {
        send(["jsonrpc": "2.0", "method": method, "params": params])
    }

    package func reply(to id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    // The answer to a request the app has no way to serve.
    package func refuse(_ id: Any, method: String) {
        send(["jsonrpc": "2.0", "id": id,
              "error": ["code": -32601, "message": "Code Station does not handle \(method)."]])
    }

    package func append(_ data: Data) { framer.append(data) }

    package func next() -> [String: Any]? {
        do {
            guard let body = try framer.next() else { return nil }
            return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        } catch {
            failed = true
            return nil
        }
    }

    private func send(_ message: [String: Any]) {
        guard let bytes = framer.frame(message), write(bytes) else {
            failed = true
            return
        }
    }
}

extension PermissionRequest {
    // A question the agent put to the person, shown on the same card as a permission.
    package static func question(id: String, _ raw: [[String: Any]]) -> PermissionRequest {
        let questions = raw.enumerated().map { index, question in
            AgentQuestion(id: index, header: question["header"] as? String ?? "",
                          text: question["question"] as? String ?? "", multiSelect: false,
                          options: (question["options"] as? [[String: Any]] ?? []).enumerated().map {
                AgentQuestion.Option(id: $0.offset, label: $0.element["label"] as? String ?? "",
                                     description: $0.element["description"] as? String ?? "")
            })
        }
        return PermissionRequest(
            id: id, toolName: "AskUserQuestion", title: "Question", subject: "", detail: "",
            input: Data("{}".utf8), suggestions: nil, alwaysTitle: nil, questions: questions)
    }
}
