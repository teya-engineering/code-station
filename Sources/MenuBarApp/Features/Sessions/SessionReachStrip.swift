import SwiftUI
import StationCore

// Says that the agent has been working in a project the session does not hold, and offers
// to bring it in. It sits above the composer because that is where the next step goes,
// and it waits for the turn to end, since a project cannot be attached while one runs.
// A repository no project holds yet is offered as a clone. One at a time: the next one
// comes up once this one is answered.
struct SessionReachStrip: View {
    let sessionID: UUID
    let busy: Bool
    let onAttach: (ProjectReach.Hit) -> Void
    let onClone: (ProjectReach.NewRepository) -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // A known project comes before a repository to clone, since attaching it is the
    // smaller step.
    private enum Suggestion {
        case project(ProjectReach.Hit, Project)
        case repository(ProjectReach.NewRepository)
    }

    private var waiting: [Suggestion] {
        guard !busy else { return [] }
        let projects = store.reachSuggestions(for: sessionID).compactMap { hit in
            store.project(hit.projectID).map { Suggestion.project(hit, $0) }
        }
        return projects + store.repositorySuggestions(for: sessionID).map(Suggestion.repository)
    }

    var body: some View {
        let waiting = waiting
        if let first = waiting.first {
            HStack(spacing: Space.md) {
                tile(first)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    HStack(spacing: 0) {
                        Text(title(first))
                        if waiting.count > 1 {
                            Text(" · \(waiting.count - 1) MORE")
                                .contentTransition(.numericText(value: Double(waiting.count)))
                        }
                    }
                    .font(Typography.caption.weight(.semibold))
                    .kerning(1.2)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    Text(account(first))
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Space.md)
                actions(first)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(Theme.field, cornerRadius: Radius.control, border: Theme.accent.opacity(0.4))
            .id(Self.key(of: first))
            .transition(.asymmetric(insertion: .fadeIn,
                                    removal: reduceMotion ? AnyTransition.opacity.animation(Motion.leave) : .fold))
        }
    }

    // Which suggestion is on show, so the strip can animate when it changes.
    static func current(in store: ProjectStore, sessionID: UUID) -> String? {
        if let hit = store.reachSuggestions(for: sessionID).first { return hit.projectID.uuidString }
        return store.repositorySuggestions(for: sessionID).first?.id
    }

    private static func key(of suggestion: Suggestion) -> String {
        switch suggestion {
        case .project(let hit, _): hit.projectID.uuidString
        case .repository(let repository): repository.id
        }
    }

    @ViewBuilder private func tile(_ suggestion: Suggestion) -> some View {
        switch suggestion {
        case .project(_, let project):
            ProjectTileView(name: project.name, tint: Theme.projectTint(for: project.name),
                            side: ControlHeight.md)
        case .repository(let repository):
            // Dashed, like any project the app does not hold yet.
            ProjectTileView(name: repository.name, tint: Theme.projectTint(for: repository.name),
                            side: ControlHeight.md, dashed: true)
        }
    }

    private func title(_ suggestion: Suggestion) -> String {
        switch suggestion {
        case .project(_, let project): "WORKED IN \(project.name.uppercased())"
        case .repository(let repository): "OPENED A PULL REQUEST IN \(repository.name.uppercased())"
        }
    }

    private func account(_ suggestion: Suggestion) -> String {
        switch suggestion {
        case .project(let hit, let project): Self.account(of: hit, in: project)
        case .repository(let repository): Self.account(of: repository)
        }
    }

    @ViewBuilder private func actions(_ suggestion: Suggestion) -> some View {
        switch suggestion {
        case .project(let hit, let project):
            InlineLink(title: "Not now", size: Typography.Size.detail) {
                dismiss { store.dismissReach(hit.projectID, in: sessionID) }
            }
            .appTooltip("Stop suggesting \(project.name) for this session")
            ActionButton(title: "Add to session", tone: .green, height: ControlHeight.sm,
                         size: Typography.Size.detail) { onAttach(hit) }
                .appTooltip("Attach \(project.name), so this session keeps track of the work there")
        case .repository(let repository):
            InlineLink(title: "Not now", size: Typography.Size.detail) {
                dismiss { store.dismissReach(repository: repository.id, in: sessionID) }
            }
            .appTooltip("Stop suggesting \(repository.name) for this session")
            ActionButton(title: "Clone and add", tone: .green, height: ControlHeight.sm,
                         size: Typography.Size.detail) { onClone(repository) }
                .appTooltip("Clone \(repository.name) as a project and attach it to this session")
        }
    }

    private func dismiss(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : Motion.leave) { change() }
    }

    static func account(of repository: ProjectReach.NewRepository) -> String {
        "The agent opened pull request #\(repository.pullRequest.number) in a repository that is not a project yet. "
            + "Clone it to keep that work with this session."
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
