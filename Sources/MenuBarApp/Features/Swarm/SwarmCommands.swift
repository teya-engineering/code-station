import SwiftUI
import StationCore

// What a swarm can be told to do: stop every turn, carry on, and the rest behind a menu.
// It sits at the far end of the rail for the room that is open, and in the banner of a
// board opened from a member's chat.
struct SwarmCommands: View {
    let swarm: Swarm
    // The session whose pane this is: the swarm's coordinator, or one of its members.
    let sessionID: UUID
    let playback: SwarmPlayback
    let model: SwarmBandModel
    // Only the coordinator's pane stops, resumes and ends the swarm.
    var commands = true
    let note: (_ text: String, _ icon: String) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs

    var body: some View {
        let live = commands && !swarm.isFinished
        let paused = live && (swarm.mergesHeld == true || swarm.coordinator?.stoppedAt != nil)
        // A turn waiting for an answer can still be stopped.
        let running = live && swarm.live.contains { swarms?.state(of: $0) == .active }
        HStack(spacing: Space.sm) {
            if paused {
                ActionButton(title: "Resume", tone: .green, height: ControlHeight.md, icon: "play.fill", action: resume)
                    .appTooltip("Ask the coordinator to continue. This grants no permissions.")
                    .accessibilityIdentifier("swarm-resume")
                    .transition(.opacity)
            }
            if running {
                ActionButton(title: "Stop", tone: .outlined, height: ControlHeight.md, icon: "stop.fill", action: stop)
                    .appTooltip("Stop every turn in \(swarm.label). The board and what was merged stay.")
                    .accessibilityLabel("Stop all turns")
                    .accessibilityIdentifier("swarm-stop")
                    .transition(.opacity)
            }
            GlyphButton(icon: "ellipsis", side: ControlHeight.md)
                .appMenu(showsFocusRing: true) { options }
                .appTooltip("More for \(swarm.label)")
                .accessibilityLabel("More for \(swarm.label)")
                .accessibilityIdentifier("swarm-more")
        }
        .motion(Motion.control, value: paused)
        .motion(Motion.control, value: running)
    }

    private var options: [MenuEntry] {
        let branch = swarms?.baseBranch(of: swarm.id)
        var entries: [MenuEntry] = [
            .item("View brief", icon: "doc.text") { playback.panel = .brief },
            .item("Team", icon: "person.2") { playback.panel = .team },
            .item("File changes", icon: "plus.forwardslash.minus") { playback.panel = .changes },
            .item("Board history", icon: "text.bubble") { playback.showHistory() },
            .item("Replay from start", icon: "backward.end") { playback.replay() }
        ]
        if swarm.isFinished {
            entries.append(.item("View result", icon: "flag") { playback.panel = .result })
        }
        entries += [.separator, .item("Copy the board's posts", icon: "doc.on.doc", disabled: swarm.posts.isEmpty) {
            Pasteboard.copy(Swarm.transcript(of: swarm.posts))
            note("Board copied", "checkmark")
        }]
        if let branch {
            entries.append(.item("Copy branch name", icon: "arrow.triangle.branch", detail: branch) {
                Pasteboard.copy(branch)
                note("Branch name copied", "checkmark")
            })
        }
        if commands {
            entries += [.separator, .item("End swarm…", icon: "trash", iconTint: Theme.deletion, action: end)]
        }
        return entries
    }

    private func resume() {
        if swarms?.resume(swarm.id) == true {
            note("Asked the coordinator to resume", "play.fill")
        } else {
            dialogs.show(.notice("Could not resume", message: "Check the coordinator's session."))
        }
    }

    private func stop() {
        dialogs.show(.confirm("Stop all turns?",
                              message: "The board, worktrees and merged changes stay here. "
                                + "Resume asks the coordinator to pick up where the team stopped.",
                              action: "Stop turns", kind: .primary) {
            let stopped = swarms?.stopAll(swarm.id) ?? 0
            note("Stopped \(counted(stopped, "turn"))", "stop.fill")
        })
    }

    private func end() {
        guard let swarms else { return }
        playback.playing = false
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(nil) }, failed: { model.cancelEnding() })
    }
}
