import SwiftUI
import StationCore

// A swarm's tools: what it can show, what it can copy, and what it can be told to do.
// They sit at the far end of the rail for the room that is open, at the size the rail has
// room for, and in the banner of a board opened from a member's chat.
struct SwarmCommands: View {
    let swarm: Swarm
    // The session whose pane this is: the swarm's coordinator, or one of its members.
    let sessionID: UUID
    let playback: SwarmPlayback
    let model: SwarmBandModel
    // Only the coordinator's pane stops, resumes and ends the swarm.
    var commands = true
    // How many of the tools stand on their own. The rest are behind the more menu.
    var size = RailToolSize.menu
    let note: (_ text: String, _ icon: String) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(DialogPresenter.self) private var dialogs
    @State private var copied: Copy?
    @State private var copyReset: Task<Void, Never>?

    private enum Copy { case board, branch }

    // A view the swarm can open, as a seat on the rail and as a row of the more menu.
    private struct ViewTool {
        let panel: SwarmPlayback.Panel
        let icon: String
        let name: String
        let word: String
        let hint: String
    }

    private var viewTools: [ViewTool] {
        var tools = [
            ViewTool(panel: .brief, icon: "doc.text", name: "View brief", word: "Brief",
                     hint: "What this swarm was asked to do"),
            ViewTool(panel: .team, icon: "person.2", name: "Team", word: "Team",
                     hint: "Everyone in the swarm and what each one is doing"),
            ViewTool(panel: .changes, icon: "plus.forwardslash.minus", name: "File changes", word: "File changes",
                     hint: "Every file the swarm has changed"),
            ViewTool(panel: .history, icon: "text.bubble", name: "Board history", word: "Board history",
                     hint: "Every post on the board")
        ]
        if swarm.isFinished || (swarm.host != nil && swarm.canHandBack) {
            tools.append(ViewTool(panel: .result, icon: "flag", name: "View result", word: "Result",
                                  hint: "What the swarm came to"))
        }
        return tools
    }

    private var handingBack: Bool { swarms?.handingBack.contains(swarm.id) == true }
    private var branch: String? { swarms?.baseBranch(of: swarm.id) }

    var body: some View {
        let live = commands && !swarm.isFinished
        let paused = live && (swarm.mergesHeld == true || swarm.coordinator?.stoppedAt != nil)
        // A turn waiting for an answer can still be stopped.
        let running = live && swarm.live.contains { swarms?.state(of: $0) == .active }
        let options = options
        HStack(spacing: Space.sm) {
            if size != .menu {
                RailToolStrip {
                    ForEach(viewTools, id: \.panel) { tool in
                        RailToolSeat(icon: tool.icon, name: tool.name, word: tool.word, hint: tool.hint,
                                     isOpen: playback.panel == tool.panel) { playback.toggle(tool.panel) }
                            .accessibilityIdentifier("swarm-tool-\(tool.word)")
                    }
                }
                .transition(.fold)
            }
            if size == .all {
                HStack(spacing: Space.xxs) {
                    RailToolGlyph(icon: "doc.on.doc", name: "Copy the board's posts",
                                  hint: "\(counted(swarm.posts.count, "post")) as text",
                                  done: copied == .board,
                                  blocked: swarm.posts.isEmpty ? "No posts on the board yet" : nil, action: copyBoard)
                        .accessibilityIdentifier("swarm-tool-copy-board")
                    if let branch {
                        RailToolGlyph(icon: "arrow.triangle.branch", name: "Copy branch name", hint: branch,
                                      done: copied == .branch) { copyBranch(branch) }
                            .accessibilityIdentifier("swarm-tool-copy-branch")
                    }
                }
                .transition(.fold)
            }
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
            // End swarm and the more menu take turns in one place a wider gap away, so
            // Stop stays where it is whichever of them shows, and is not hit by mistake.
            ZStack {
                if size == .all {
                    if commands {
                        RailToolGlyph(icon: "trash", name: "End swarm…",
                                      hint: "Asks first, and shows what goes and what stays",
                                      tint: .deletion, marked: true,
                                      blocked: handingBack ? "Handing back…" : nil) {
                            playback.panel = nil
                            end()
                        }
                        .accessibilityIdentifier("swarm-tool-end")
                        .transition(.fadeIn)
                    }
                } else if !options.isEmpty {
                    GlyphButton(icon: "ellipsis", side: ControlHeight.md)
                        .appMenu(showsFocusRing: true) { options }
                        .appTooltip("More for \(swarm.label)")
                        .accessibilityLabel("More for \(swarm.label)")
                        .accessibilityIdentifier("swarm-more")
                        .transition(.fadeIn)
                }
            }
            .padding(.leading, Space.xs)
        }
        .clickAwayMember(playback.panelZone)
        .motion(Motion.control, value: paused)
        .motion(Motion.control, value: running)
    }

    // What is not on the rail at this size, with the glyphs it wears there.
    private var options: [MenuEntry] {
        var groups: [[MenuEntry]] = []
        if size == .menu {
            groups.append(viewTools.map { tool in
                .item(tool.name, icon: tool.icon) {
                    if tool.panel == .history { playback.showHistory() } else { playback.panel = tool.panel }
                }
            })
        }
        if size != .all {
            var copies: [MenuEntry] = [
                .item("Copy the board's posts", icon: "doc.on.doc", disabled: swarm.posts.isEmpty, action: copyBoard)
            ]
            if let branch {
                copies.append(.item("Copy branch name", icon: "arrow.triangle.branch", detail: branch) {
                    copyBranch(branch)
                })
            }
            groups.append(copies)
            if commands {
                groups.append([.item("End swarm…", icon: "trash", iconTint: Theme.deletion, disabled: handingBack, action: end)])
            }
        }
        return Array(groups.joined(separator: [.separator]))
    }

    private func copyBoard() {
        Pasteboard.copy(Swarm.transcript(of: swarm.posts))
        note("Board copied", "checkmark")
        tick(.board)
    }

    private func copyBranch(_ branch: String) {
        Pasteboard.copy(branch)
        note("Branch name copied", "checkmark")
        tick(.branch)
    }

    // The tool that copied wears a tick for a moment.
    private func tick(_ copy: Copy) {
        copied = copy
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(for: CopyButton.confirmation)
            guard !Task.isCancelled else { return }
            copied = nil
        }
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
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(nil) }, failed: { model.cancelEnding() })
    }
}
