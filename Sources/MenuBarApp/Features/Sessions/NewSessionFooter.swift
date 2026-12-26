import SwiftUI
import StationCore

// Shared readiness and actions for single-project and workspace sessions.
struct NewSessionFooter: View {
    let sessionID: UUID
    // What creating will do. Shown once nothing is running.
    let note: String
    // The fetch pass is still running. Creating waits for it, so a session cannot start
    // from an answer that was about to change, and so the warning a fetch turns up is
    // seen before the choice is made rather than after.
    let fetching: Bool
    // The projects the user asked to fetch again, by name. Creating waits for these too,
    // and with no time limit of its own: the user asked for a fresh answer, and can stop
    // the fetch from its card.
    var retrying: String? = nil
    // What a requested pull is moving while it runs: a branch name, or "checkouts".
    var updating: String? = nil
    // The sheet's own condition on top of the shared ones, such as having enough
    // projects.
    var ready = true
    // A check that failed, said once more as the last thing read before creating, with
    // the way to its project. It does not hold the button.
    var warning: String? = nil
    var showWarning: (() -> Void)? = nil
    // Which message boards the session will know about. Nil leaves the line out.
    var boardsLine: String? = nil
    // Leaving the agent unset is deliberate: the app-wide choice remains the default
    // until this one launch says otherwise, so cancelling the sheet cannot change it.
    @Binding var selectedAgent: AgentKind?
    @Binding var selectedAvatarName: String
    let create: () -> Void
    let dismiss: () -> Void

    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Only the fetch itself is bounded, and every git command in the app shares one
    // queue, so the first pass can take longer than the sheet should ever hold the
    // button for. Past this the footer gives up waiting on it rather than becoming a
    // dead end; a report that lands afterwards is still shown.
    private static let longestWait: Duration = .seconds(12)
    @State private var gaveUpWaiting = false

    var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.hairline)
            VStack(alignment: .leading, spacing: Space.lg) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let warning {
                        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .accessibilityHidden(true)
                            Text(warning)
                                .fixedSize(horizontal: false, vertical: true)
                            if let showWarning {
                                InlineLink(title: "Show", tint: Theme.warningText, action: showWarning)
                                    .accessibilityLabel("Show the project that could not reach origin")
                            }
                        }
                        .font(Typography.detail)
                        .foregroundStyle(Theme.warningText)
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .fadeIn, removal: .fold))
                    }
                    HStack(spacing: Space.md) {
                        if waitingOn != nil { LoopSpinner(size: 14) }
                        Text(waitingOn ?? (chosenAgent == nil ? "No coding agent found on PATH." : note))
                            .font(Typography.detail)
                            .foregroundStyle(chosenAgent == nil ? Theme.deletion : Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let boardsLine {
                        HStack(spacing: Space.md) {
                            Image(systemName: BoardMetrics.glyph)
                                .accessibilityHidden(true)
                            Text(boardsLine)
                                .contentTransition(.opacity)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(Typography.detail)
                        .foregroundStyle(Theme.accent)
                        .motion(Motion.control, value: boardsLine)
                    }
                }
                .smoothlyResizes(when: warning)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: Space.lg) {
                        selectors
                        Spacer(minLength: 12)
                        actions
                    }
                    VStack(alignment: .leading, spacing: Space.lg) {
                        selectors
                        HStack { Spacer(); actions }
                    }
                }
            }
            .padding(.horizontal, Space.xxl)
            .padding(.vertical, Space.md)
            .background(Theme.card)
        }
        .task {
            try? await Task.sleep(for: Self.longestWait)
            gaveUpWaiting = true
        }
    }

    private var selectors: some View {
        AgentAndBotPicker(avatars: appSettings.agentAvatars,
                          selectedAvatarName: $selectedAvatarName, sessionID: sessionID,
                          agent: chosenAgent,
                          agentEnabled: !runner.catalog.availableAgents.isEmpty,
                          agentMenu: agentMenu)
    }

    private var actions: some View {
        HStack(spacing: Space.md) {
            ActionButton(title: "Cancel", tone: .outlined, height: ControlHeight.xl, size: Typography.Size.body,
                         keyboardShortcut: .cancelAction, action: dismiss)
            ActionButton(title: "Create session", tone: .green, height: ControlHeight.xl, size: Typography.Size.body,
                         keyboardShortcut: .defaultAction, action: create)
                .disabled(!canCreate)
        }
    }

    // What git still has in hand. A pull outranks a fetch, since it is moving the very
    // checkout the fetch was reading.
    private var waitingOn: String? {
        if let updating { return "Updating \(updating) from origin…" }
        if let retrying { return "Fetching \(retrying) again…" }
        if fetching && !gaveUpWaiting { return "Fetching branch information…" }
        return nil
    }

    private var chosenAgent: AgentKind? {
        runner.catalog.agentForNewSession(selected: selectedAgent)
    }

    private var canCreate: Bool {
        ready && waitingOn == nil && chosenAgent != nil
    }

    private var agentMenu: [MenuEntry] {
        runner.catalog.availableAgents.map { agent in
            .item(agent.title,
                  checked: chosenAgent == agent,
                  subtitle: agent.blurb) {
                selectedAgent = agent
            }
        }
    }
}

extension Dialog {
    // The pull a new-session sheet ran for the user has failed, so no session was
    // created: the user asked to start from the latest commits, and quietly starting
    // from stale ones instead would betray that. A worktree does not need the checkout
    // moved, since it can fork from the remote tip instead, so that is offered whenever
    // the sheet knows the ref.
    static func updateFailure(_ error: String, project: String, report: GitFreshness.Report,
                              forWorktree: Bool,
                              startFromRemote: @escaping () -> Void) -> Dialog {
        var actions: [Action] = []
        if forWorktree, let remote = report.remoteRef {
            actions.append(Action(label: "Start from \(remote)", kind: .primary,
                                  handler: startFromRemote))
        }
        actions.append(Action(label: actions.isEmpty ? "OK" : "Cancel", kind: .cancel))
        return Dialog(title: report.defaultBranchHasDiverged
                          ? "Could not rebase \(report.defaultBranch ?? "the checkout")"
                          : "Could not update \(project)",
                      message: error,
                      actions: actions)
    }
}

extension Dialog {
    // Moving the default branch was a side errand: the worktree forks from the remote
    // tip either way, so the session can still start. It waits for a click, since the
    // folder was not left the way the user asked for.
    static func fastForwardFailure(_ error: String, branch: String,
                                   startAnyway: @escaping () -> Void) -> Dialog {
        Dialog(title: "Could not update \(branch)",
               message: error,
               actions: [Action(label: "Start without updating", kind: .primary,
                                handler: startAnyway),
                         Action(label: "Cancel", kind: .cancel)])
    }
}
