import Foundation

// How a session reaches someone who is not watching it. The runner says what happened,
// and whatever hosts it decides how to tell the person, so the runner itself never
// depends on how a host shows a notice.
@MainActor
package protocol SessionNotifier: AnyObject {
    func turnEnded(sessionID: UUID, sessionTitle: String, failure: String?)
    func secondOpinionReady(sessionID: UUID, sessionTitle: String)
    func needsInput(sessionID: UUID, sessionTitle: String, request: PermissionRequest)
    func waitWentStale(sessionID: UUID, sessionTitle: String, tasks: [BackgroundTask])
    func clear(sessionID: UUID)
}

// For a runner with nobody to tell, such as one made by a test.
@MainActor
package final class SilentNotifier: SessionNotifier {
    package init() {}
    package func turnEnded(sessionID: UUID, sessionTitle: String, failure: String?) {}
    package func secondOpinionReady(sessionID: UUID, sessionTitle: String) {}
    package func needsInput(sessionID: UUID, sessionTitle: String, request: PermissionRequest) {}
    package func waitWentStale(sessionID: UUID, sessionTitle: String, tasks: [BackgroundTask]) {}
    package func clear(sessionID: UUID) {}
}
