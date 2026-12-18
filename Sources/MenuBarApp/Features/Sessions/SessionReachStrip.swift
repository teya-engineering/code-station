import SwiftUI
import StationCore

// Says that the agent has been working in a project the session does not hold, and offers
// to bring it in. It sits above the composer because that is where the next step goes,
// and it waits for the turn to end, since a project cannot be attached while one runs.
// One project at a time: the next one comes up once this one is answered.
struct SessionReachStrip: View {
    let sessionID: UUID
    let busy: Bool
    let onAttach: (ProjectReach.Hit) -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let waiting = busy ? [] : store.reachSuggestions(for: sessionID)
        if let hit = waiting.first, let project = store.project(hit.projectID) {
            HStack(spacing: Space.md) {
                ProjectTileView(name: project.name, tint: Theme.projectTint(for: project.name),
                                side: ControlHeight.md)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: 0) {
                        Text("WORKED IN \(project.name.uppercased())")
                        if waiting.count > 1 {
                            Text(" · \(waiting.count - 1) MORE")
                                .contentTransition(.numericText(value: Double(waiting.count)))
                        }
                    }
                    .font(Typography.caption.weight(.semibold))
                    .kerning(1.2)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    Text(Self.account(of: hit, in: project))
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Space.md)
                InlineLink(title: "Not now", size: Typography.Size.detail) { dismiss(hit) }
                    .appTooltip("Stop suggesting \(project.name) for this session")
                ActionButton(title: "Add to session", tone: .green, height: ControlHeight.sm,
                             size: Typography.Size.detail) { onAttach(hit) }
                    .appTooltip("Attach \(project.name), so this session keeps track of the work there")
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(Theme.field, cornerRadius: Radius.control, border: Theme.accent.opacity(0.4))
            .id(hit.projectID)
            .transition(.asymmetric(insertion: .fadeIn,
                                    removal: reduceMotion ? AnyTransition.opacity.animation(Motion.leave) : .fold))
        }
    }

    private func dismiss(_ hit: ProjectReach.Hit) {
        withAnimation(reduceMotion ? nil : Motion.leave) {
            store.dismissReach(hit.projectID, in: sessionID)
        }
    }

    // What the agent did there, in one line: the strongest thing first, then where.
    static func account(of hit: ProjectReach.Hit, in project: Project) -> String {
        let what: String
        switch hit.strongest {
        case .pullRequest:
            let number = hit.pullRequest.map { " #\($0.number)" } ?? ""
            what = "The agent opened pull request\(number) there"
        case .change:
            what = "The agent made \(counted(hit.changes, "change")) there"
        case .read:
            what = "The agent read \(counted(hit.readPaths.count, "file")) there over \(counted(hit.readTurns.count, "turn"))"
        }
        let standardized = URL(fileURLWithPath: project.path).resolvingSymlinksInPath().path
        let place = hit.checkout == standardized || hit.checkout == project.path
            ? "" : ", in the worktree at \(hit.checkout.abbreviatedPath)"
        return what + place + ". Attach it to keep that work with this session."
    }
}
