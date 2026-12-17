import Foundation
import Observation
import StationCore

// The reviews on each session's pull request, read from GitHub. Nothing is saved: GitHub
// is the record, and the store only holds what it last said.
@MainActor
@Observable
final class PullRequestReviewStore {
    struct Loaded: Equatable {
        var pullRequest: PullRequest
        var status: PullRequestStatus
        var reviews: [PullRequestReview]

        var isOpen: Bool { status.state == .open }
    }

    private(set) var loaded: [UUID: [Loaded]] = [:]
    private(set) var errors: [UUID: String] = [:]
    private(set) var loading: Set<UUID> = []
    // The account gh is signed in as. Its replies count as answers.
    private(set) var selfLogin: String?
    // The agent's proposal per thread, keyed by the thread it answers.
    private(set) var proposals: [Int: PullRequestReviewProposal] = [:]
    private(set) var drafting: Set<Int> = []
    // Pull requests with a commit, push or reply in flight. One at a time per checkout,
    // or two approvals would race each other for git's index.
    private(set) var busy: Set<String> = []

    @ObservationIgnored private var turnWaiters: [UUID: [UUID: CheckedContinuation<Bool, Never>]] = [:]
    // Quick enough to feel live, slow enough to be nothing against GitHub's hourly allowance.
    static let pollInterval: Duration = .seconds(120)

    // Opening a session: find the pull request each checkout's branch is on, remember it
    // on the session the way `gh pr create` would have, then read every pull request the
    // session carries.
    func load(_ sessionID: UUID, store: ProjectStore) async {
        guard let session = store.session(sessionID), !loading.contains(sessionID) else { return }
        loading.insert(sessionID)
        defer { loading.remove(sessionID) }
        if selfLogin == nil { selfLogin = await GitHubPullRequests.signedInLogin() }
        for root in store.workingDirectories(for: session) {
            if let found = await GitHubPullRequests.pullRequest(forBranchAt: root) {
                store.notePullRequest(found, for: sessionID)
            }
        }
        await read(sessionID, store: store)
    }

    // The sessions on the rail that carry a pull request, on a slow beat, so a comment on
    // any of them shows on its card without the session being opened.
    func keepReading(store: ProjectStore) async {
        while !Task.isCancelled {
            for session in store.sidebarSessions where !session.pullRequests.isEmpty {
                await read(session.id, store: store)
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
    }

    // One reading that fails keeps the last good one, so a hiccup in gh does not empty the
    // tab and zero the count until the next beat.
    private func read(_ sessionID: UUID, store: ProjectStore) async {
        var result: [Loaded] = []
        for pullRequest in store.session(sessionID)?.pullRequests ?? [] {
            do {
                let fetched = try await GitHubPullRequests.fetch(pullRequest)
                result.append(Loaded(pullRequest: pullRequest, status: fetched.status, reviews: fetched.reviews))
                setError(nil, for: sessionID)
            } catch {
                setError((error as? GitHubPullRequests.Failure)?.message ?? error.localizedDescription, for: sessionID)
                if let previous = loaded[sessionID]?.first(where: { $0.pullRequest.url == pullRequest.url }) {
                    result.append(previous)
                }
            }
        }
        // The cards on the rail read these, so a reading that says the same thing again
        // must not redraw them.
        if loaded[sessionID] != result { loaded[sessionID] = result }
    }

    private func setError(_ message: String?, for sessionID: UUID) {
        if errors[sessionID] != message { errors[sessionID] = message }
    }

    // Threads on open pull requests still waiting for the person's answer.
    func waitingCount(_ sessionID: UUID) -> Int {
        Self.waiting(in: loaded[sessionID] ?? [], selfLogin: selfLogin).count
    }

    nonisolated static func waiting(in loaded: [Loaded], selfLogin: String?) -> [PullRequestReviewThread] {
        loaded.filter(\.isOpen).flatMap { $0.reviews.flatMap(\.threads) }.filter { !$0.isAnswered(by: selfLogin) }
    }

    // MARK: - What the person just did

    // GitHub has been told; the next read will say the same, so the screen says it now.
    func setResolved(_ resolved: Bool, threadID: Int, in sessionID: UUID) {
        update(threadID, in: sessionID) { $0.isResolved = resolved }
    }

    func noteReply(_ body: String, threadID: Int, in sessionID: UUID) {
        let author = Reviewer(login: selfLogin ?? "", avatarURL: nil)
        update(threadID, in: sessionID) {
            $0.comments.append(PullRequestReviewComment(id: -$0.comments.count, author: author, body: body,
                                                        createdAt: Date(), url: ""))
        }
    }

    private func update(_ threadID: Int, in sessionID: UUID, _ change: (inout PullRequestReviewThread) -> Void) {
        guard var entries = loaded[sessionID] else { return }
        for e in entries.indices {
            for r in entries[e].reviews.indices {
                for t in entries[e].reviews[r].threads.indices where entries[e].reviews[r].threads[t].id == threadID {
                    change(&entries[e].reviews[r].threads[t])
                }
            }
        }
        loaded[sessionID] = entries
    }

    // MARK: - The agent

    func setProposal(_ proposal: PullRequestReviewProposal) { proposals[proposal.threadID] = proposal }
    func dropProposal(_ threadID: Int) { proposals[threadID] = nil }
    func beganDrafting(_ threadID: Int) { drafting.insert(threadID) }
    func endedDrafting(_ threadID: Int) { drafting.remove(threadID) }
    func beginWork(on url: String) -> Bool { busy.insert(url).inserted }
    func endWork(on url: String) { busy.remove(url) }

    // Wired to the runner's turn-ended hook, so a draft waits on the turn rather than
    // polling for it.
    func turnEnded(_ sessionID: UUID) {
        let waiters = turnWaiters.removeValue(forKey: sessionID) ?? [:]
        for waiter in waiters.values { waiter.resume(returning: true) }
    }

    func waitForTurnEnd(_ sessionID: UUID, start: () -> Bool) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: false) }
                turnWaiters[sessionID, default: [:]][id] = continuation
                if !start() { cancelWaiter(id, in: sessionID) }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(id, in: sessionID) }
        }
    }

    private func cancelWaiter(_ id: UUID, in sessionID: UUID) {
        turnWaiters[sessionID]?.removeValue(forKey: id)?.resume(returning: false)
        if turnWaiters[sessionID]?.isEmpty == true { turnWaiters[sessionID] = nil }
    }
}

// Whose reviews are on screen. Automation and people are read in different moods, so
// each can be looked at on its own.
enum PullRequestReviewerFilter: CaseIterable {
    case everyone, people, automation

    var title: String {
        switch self {
        case .everyone: "All"
        case .people: "People"
        case .automation: "AI"
        }
    }

    func includes(_ review: PullRequestReview) -> Bool {
        switch self {
        case .everyone: true
        case .people: !review.author.isAutomated
        case .automation: review.author.isAutomated
        }
    }
}

// Everything one reviewer has said on a pull request, newest first.
struct PullRequestReviewerGroup: Equatable, Identifiable {
    let author: Reviewer
    let reviews: [PullRequestReview]

    var id: String { author.login }
    var latest: PullRequestReview { reviews[0] }
    var threads: [PullRequestReviewThread] { reviews.flatMap(\.threads) }

    // One group per reviewer, the most recently active first.
    static func grouping(_ reviews: [PullRequestReview],
                         showing filter: PullRequestReviewerFilter) -> [PullRequestReviewerGroup] {
        var byLogin: [String: [PullRequestReview]] = [:]
        for review in reviews where filter.includes(review) {
            byLogin[review.author.login, default: []].append(review)
        }
        return byLogin.values
            .map { PullRequestReviewerGroup(author: $0[0].author, reviews: $0.sorted { $0.submittedAt > $1.submittedAt }) }
            .sorted { $0.latest.submittedAt > $1.latest.submittedAt }
    }
}
