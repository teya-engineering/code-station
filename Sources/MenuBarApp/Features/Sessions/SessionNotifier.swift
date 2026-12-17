import Foundation

// How a session reaches someone who is not watching it. The runner says what happened,
// and whatever hosts it decides how to tell the person, so the runner itself never
// depends on how a host shows a notice.
@MainActor
protocol SessionNotifier: AnyObject {
    func turnEnded(sessionID: UUID, sessionTitle: String, failure: String?)
    func secondOpinionReady(sessionID: UUID, sessionTitle: String)
    func needsInput(sessionID: UUID, sessionTitle: String, request: PermissionRequest)
    func waitWentStale(sessionID: UUID, sessionTitle: String, tasks: [BackgroundTask])
    func clear(sessionID: UUID)
}

// For a runner with nobody to tell, such as one made by a test.
@MainActor
final class SilentNotifier: SessionNotifier {
    func turnEnded(sessionID: UUID, sessionTitle: String, failure: String?) {}
    func secondOpinionReady(sessionID: UUID, sessionTitle: String) {}
    func needsInput(sessionID: UUID, sessionTitle: String, request: PermissionRequest) {}
    func waitWentStale(sessionID: UUID, sessionTitle: String, tasks: [BackgroundTask]) {}
    func clear(sessionID: UUID) {}
}
