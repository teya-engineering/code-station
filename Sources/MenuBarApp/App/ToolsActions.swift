import SwiftUI
import StationCore

// Where each tool opens, shared by the sidebar and the Tools page.
struct ToolsActions {
    let configureServers: () -> Void
    let openSkills: () -> Void
    let openDocker: () -> Void
    let openDispatch: () -> Void
    let openShortcuts: () -> Void
    let openBoards: () -> Void
    let openSettings: () -> Void
}

// The one line under each tool's name on the Tools page.
enum ToolReadings {
    @MainActor
    static func docker(_ docker: DockerService) -> (text: String, colour: Color?) {
        let containers = docker.containers
        guard containers.hasLoaded else { return ("checking…", nil) }
        guard containers.failure == nil else { return ("unavailable", Theme.deletion) }
        let running = docker.runningCount
        guard running > 0 else { return ("none running", nil) }
        return ("\(running) running", Theme.addition)
    }

    // The card speaks for the screen it opens, which is the Mac's own list. A project's
    // shortcuts report on the strip inside its sessions instead.
    @MainActor
    static func shortcuts(_ shortcuts: ShortcutStore) -> (text: String, colour: Color?) {
        let mac = shortcuts.macShortcuts
        let running = shortcuts.runningCount(of: mac)
        if running > 0 { return ("\(running) running", Theme.addition) }
        let failed = shortcuts.failureCount(of: mac)
        if failed > 0 { return ("\(failed) failed", Theme.deletion) }
        return ("\(mac.count) saved", nil)
    }

    // The messages that are up, lit, or the boards when all of them are quiet.
    @MainActor
    static func boards(_ boards: MessageBoardStore) -> (text: String, colour: Color?) {
        (MessageBoardWords.summary(of: boards.boards), boards.busyBoards.isEmpty ? nil : Theme.dotOnText)
    }
}
