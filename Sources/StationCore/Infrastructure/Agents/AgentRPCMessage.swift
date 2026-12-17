import Foundation

// The envelope is stable across both servers. Agent-specific payloads stay tolerant
// of extra fields so a CLI update cannot make an unrelated event fail to decode.
package struct AgentRPCMessage {
    package struct Failure {
        package let message: String
    }

    package let id: Any?
    package let method: String?
    package let params: [String: Any]
    package let result: [String: Any]
    package let error: Failure?

    package init(_ object: [String: Any]) {
        id = object["id"]
        method = object["method"] as? String
        params = object["params"] as? [String: Any] ?? [:]
        result = object["result"] as? [String: Any] ?? [:]
        error = (object["error"] as? [String: Any]).map {
            Failure(message: $0["message"] as? String ?? "Unknown protocol error.")
        }
    }
}

package struct AgentRequestTracker<Request> {

    package init() {
    }
    private var nextID = 0
    private var pending: [Int: (request: Request, started: Date)] = [:]

    package var values: [Request] { pending.values.map(\.request) }

    package mutating func insert(_ request: Request, at date: Date) -> Int {
        nextID += 1
        pending[nextID] = (request, date)
        return nextID
    }

    package mutating func remove(_ id: Int) -> Request? {
        pending.removeValue(forKey: id)?.request
    }

    package func hasExpired(at date: Date, timeout: TimeInterval,
                    where shouldExpire: (Request) -> Bool = { _ in true }) -> Bool {
        pending.values.contains { shouldExpire($0.request) && date.timeIntervalSince($0.started) > timeout }
    }
}
