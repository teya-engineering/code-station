import SwiftUI
import StationCore

// Asks for a branch name, then moves the default branch's unpushed commits there and
// pushes them, so they can go up as a pull request instead of straight onto the branch.
struct MoveToBranchDialog: View {
    private enum Focus: Hashable { case name, cancel, move }
    let root: String
    let branch: String
    let target: String
    let commits: Int
    let moved: (_ name: String, _ checkedOut: Bool) -> Void
    @Environment(DialogPresenter.self) private var dialogs
    @State private var name = ""
    @State private var problem: String?
    @State private var failure: String?
    @State private var moving = false
    @FocusState private var focused: Focus?
    @State private var keys = WindowKeyHandler(handlesTyping: true)

    private var canMove: Bool { !moving && !name.isBlank && problem == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("\(counted(commits, "commit")) on \(branch) \(commits == 1 ? "moves" : "move") to a new branch, which is pushed to origin. \(branch) goes back to \(target).")
                .font(Typography.detail).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Branch name").font(Typography.label)
            TextField("fix-login-redirect", text: $name)
                .textFieldStyle(.plain).padding(Space.md).fieldSurface(cornerRadius: Radius.control)
                .focused($focused, equals: .name).onSubmit(move)
                .overlay(RoundedRectangle(cornerRadius: Radius.control).stroke(focused == .name ? Theme.accent : .clear))
                .disabled(moving)
                .accessibilityLabel("Branch name")
            if let error = failure ?? problem {
                Text(error).font(Typography.detail).foregroundStyle(Theme.deletion)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(error)")
                    .transition(.fadeIn)
            }
            HStack {
                Spacer()
                ActionButton(title: "Cancel", tone: .outlined, height: ControlHeight.lg, size: Typography.Size.detail) { dialogs.dismiss() }
                    .disabled(moving)
                    .focused($focused, equals: .cancel)
                    .overlay(Capsule().stroke(focused == .cancel ? Theme.accent : .clear, lineWidth: 2))
                ActionButton(title: moving ? "Pushing…" : "Move and open PR",
                             tone: .green, height: ControlHeight.lg, size: Typography.Size.detail) { move() }
                    .disabled(!canMove)
                    .focused($focused, equals: .move)
                    .overlay(Capsule().stroke(focused == .move ? Theme.accent : .clear, lineWidth: 2))
            }
        }
        .motion(Motion.reveal, value: failure ?? problem)
        .background(WindowKeyAnchor(handler: keys))
        // The check runs git, so it follows the typing rather than every keystroke.
        .task(id: name) {
            failure = nil
            guard !name.isBlank else { problem = nil; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await GitBranches.nameProblem(name, at: root)
            if !Task.isCancelled { problem = found }
        }
        .onAppear {
            focused = .name
            keys.start { event in
                if event.keyCode == 53 { dialogs.dismiss(); return true }
                if event.keyCode == 48 {
                    guard !moving else { return true }
                    let choices: [Focus] = canMove ? [.name, .cancel, .move] : [.name, .cancel]
                    let index = choices.firstIndex(of: focused ?? .name) ?? 0
                    let step = event.modifierFlags.contains(.shift) ? -1 : 1
                    focused = choices[(index + step + choices.count) % choices.count]
                    return true
                }
                if event.keyCode == 36 {
                    if focused == .cancel { dialogs.dismiss() } else { move() }
                    return true
                }
                return false
            }
        }
        .onDisappear { keys.stop() }
    }

    private func move() {
        guard canMove else { return }
        moving = true
        let name = name
        let dialogID = dialogs.current?.id
        if let dialogID { dialogs.setDismissalGuard(for: dialogID) { false } }
        Task {
            let outcome = await GitActions.moveCommits(toNewBranch: name, from: branch, backTo: target, at: root)
            moving = false
            if let dialogID { dialogs.setDismissalGuard(for: dialogID) { true } }
            switch outcome {
            case .failed(let message): failure = message; focused = .name
            case .moved(let checkedOut): dialogs.dismiss(); moved(name, checkedOut)
            }
        }
    }
}
