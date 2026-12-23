import SwiftUI
import StationCore

struct WorkspaceChangesView: View {
    let session: ChatSession
    let initialRoot: String
    let initialPath: String?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(PullRequestReviewStore.self) private var pullRequestReviews
    @Binding var selectedRoot: String
    let navigation: ChangesNavigationMemory
    // Goes back to the conversation, where a sent review is taken up.
    let reviewSent: () -> Void
    // The file someone asked to open, from outside or from another project's row. Once
    // they move to another project it is served, so coming back opens on whatever was
    // last picked there instead of on this file again.
    @State private var request: ChangesNavigatorItem?

    init(session: ChatSession, initialRoot: String, initialPath: String?,
         selectedRoot: Binding<String>, navigation: ChangesNavigationMemory,
         reviewSent: @escaping () -> Void = {}) {
        self.session = session
        self.initialRoot = initialRoot
        self.initialPath = initialPath
        _selectedRoot = selectedRoot
        self.navigation = navigation
        self.reviewSent = reviewSent
        _request = State(initialValue: ChangesNavigatorItem(root: initialRoot, path: initialPath))
    }

    private var roots: [String] {
        let directories = store.workingDirectories(for: session)
        return directories.contains(initialRoot) ? directories : [initialRoot] + directories
    }

    // One screen shows the open project and lists the others in its navigator from the
    // saved comparisons. Picking another project swaps what the screen shows rather than
    // building a new screen, so the navigator stays where it was. What a project has to
    // remember is kept in the navigation memory, so a project opens where it was left.
    var body: some View {
        ChangesView(root: selectedRoot,
                    repositories: roots.map { ChangesRepository(root: $0, name: name($0), base: base($0)) },
                    requestedPath: request?.root == selectedRoot ? request?.path : nil,
                    navigation: navigation,
                    review: review,
                    pullRequestBases: pullRequestBases) { root, path in
            request = ChangesNavigatorItem(root: root, path: path)
            selectedRoot = root
        }
        .onChange(of: ChangesNavigatorItem(root: initialRoot, path: initialPath)) { _, item in
            if item.path != nil { request = item }
        }
    }

    // The session's open pull requests, as GitHub last described them.
    private var pullRequestBases: [PullRequestBase] {
        (pullRequestReviews.loaded[session.id] ?? []).filter(\.isOpen).map { loaded in
            PullRequestBase(number: loaded.pullRequest.number, headBranch: loaded.status.headBranch,
                            baseBranch: loaded.status.baseBranch, owner: loaded.pullRequest.owner,
                            repository: loaded.pullRequest.repository, headRepositoryURL: loaded.status.headRepositoryURL)
        }
    }

    private var review: ReviewTarget {
        let sessionID = session.id
        let author = runner.author(of: session)
        return ReviewTarget(sessionID: sessionID, agent: session.agent, reviews: runner.reviews,
                            authorModel: author.model, authorEffort: author.effort,
                            executable: { [runner] in runner.catalog.executable(for: $0) },
                            isBusy: { [runner] in runner.state(sessionID).isBusy },
                            send: { [runner] in runner.send($0, sessionID: sessionID) },
                            openChat: reviewSent,
                            conversation: { [store, session, initialRoot] in
                                let current = store.session(sessionID) ?? session
                                return ReviewConversation(
                                    directory: store.workingDirectories(for: current).first ?? initialRoot,
                                    claudeSessionID: current.agentSessionID(for: .claudeCode),
                                    recentChat: SideQuestion.recentChat(store.messages(of: sessionID)))
                            })
    }

    private func base(_ root: String) -> String? {
        store.checkoutProjects(for: session).lazy.compactMap { checkout in
            self.store.project(checkout.projectID).flatMap { project in
                (checkout.worktreePath ?? project.path) == root ? project.baseBranch : nil
            }
        }.first
    }

    private func name(_ root: String) -> String {
        for checkout in store.checkoutProjects(for: session) {
            if let project = store.project(checkout.projectID), (checkout.worktreePath ?? project.path) == root {
                return project.name
            }
        }
        return (root as NSString).lastPathComponent
    }
}
