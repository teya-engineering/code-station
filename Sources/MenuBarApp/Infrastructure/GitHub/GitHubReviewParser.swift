import Foundation
import StationCore

// Reads the JSON that `gh api` returns for the pull request endpoints, kept apart from
// the process that fetches it. Nearly every field is optional, so a pull request GitHub
// describes only in part still shows what it can.
enum GitHubReviewParser {
    static func status(from data: Data) -> PullRequestStatus? {
        guard let pull = try? decoder.decode(PullRequest.self, from: data) else { return nil }
        return PullRequestStatus(
            state: pull.merged == true ? .merged : (pull.state == "open" ? .open : .closed),
            title: pull.title ?? "",
            headBranch: pull.head?.ref ?? "",
            headRepositoryURL: pull.head?.repo?.htmlUrl,
            baseBranch: pull.base?.ref ?? "",
            isDraft: pull.draft ?? false,
            createdAt: date(pull.createdAt))
    }

    // `/pulls/{n}/reviews` lists the submissions; `/pulls/{n}/comments` lists every line
    // comment with the review it belongs to. The two are joined here: threads under their
    // review, and a thread whose review GitHub did not list standing as a review of its own.
    static func reviews(reviews reviewsData: Data, comments commentsData: Data) -> [PullRequestReview] {
        var threadsByReview = threads(from: list(commentsData))
        var result: [PullRequestReview] = []
        for review: Review in list(reviewsData) {
            guard let id = review.id else { continue }
            let threads = threadsByReview.removeValue(forKey: id) ?? []
            // PENDING is a draft nobody has sent; DISMISSED has been withdrawn.
            guard let kind = kind(review.state), let author = reviewer(review.user) else { continue }
            result.append(PullRequestReview(
                id: id, kind: kind, author: author,
                body: (review.body ?? "").trimmed,
                submittedAt: date(review.submittedAt) ?? .distantPast,
                threads: threads.sorted { $0.id < $1.id }))
        }
        result += threadsByReview.values.flatMap { $0 }.compactMap(standalone)
        return result.filter { !$0.isEmptyComment }.sorted { $0.submittedAt < $1.submittedAt }
    }

    struct ThreadState: Equatable, Sendable {
        var nodeID: String
        var isResolved: Bool
    }

    // What GraphQL knows about each thread, keyed by the REST id of its first comment,
    // which is the one id both APIs share.
    static func threadStates(from data: Data) -> [Int: ThreadState] {
        var states: [Int: ThreadState] = [:]
        for page in pages(data) {
            for case let thread? in page.pullRequest?.reviewThreads?.nodes ?? [] {
                guard let first = thread.comments?.nodes?.first?.databaseId, let id = thread.id else { continue }
                states[first] = ThreadState(nodeID: id, isResolved: thread.isResolved ?? false)
            }
        }
        return states
    }

    // GitHub's own summary of the reviews. Nil when the repository requires no reviewers,
    // since GitHub then has nothing to sum up.
    static func reviewDecision(from data: Data) -> PullRequestStatus.ReviewDecision? {
        for page in pages(data) {
            switch page.pullRequest?.reviewDecision {
            case "APPROVED": return .approved
            case "CHANGES_REQUESTED": return .changesRequested
            case "REVIEW_REQUIRED": return .reviewRequired
            default: continue
            }
        }
        return nil
    }

    // The same summary worked out from the reviews, for when GitHub gives none. Like
    // GitHub's own, it only counts people who can write to the repository, so an
    // outsider's approval never turns a pull request green. Each of them counts by their
    // latest verdict, and a comment is not one. A dismissal takes that verdict back. Any
    // changes requested outweighs any approval.
    static func reviewDecision(reviews data: Data) -> PullRequestStatus.ReviewDecision {
        var latest: [String: (at: Date, state: String)] = [:]
        for review: Review in list(data) {
            guard let state = review.state,
                  ["APPROVED", "CHANGES_REQUESTED", "DISMISSED"].contains(state),
                  let association = review.authorAssociation,
                  ["OWNER", "MEMBER", "COLLABORATOR"].contains(association),
                  let login = review.user?.login else { continue }
            let at = date(review.submittedAt) ?? .distantPast
            if let previous = latest[login], previous.at > at { continue }
            latest[login] = (at, state)
        }
        let verdicts = latest.values.map(\.state)
        if verdicts.contains("CHANGES_REQUESTED") { return .changesRequested }
        if verdicts.contains("APPROVED") { return .approved }
        return .reviewRequired
    }

    // MARK: - Pieces

    // Threads grouped by the review they belong to; nil for a comment made outside one.
    // Each line comment names the comment it replies to: the first in a chain is the
    // thread, and its replies are folded in under it, in the order they were written.
    private static func threads(from comments: [LineComment]) -> [Int?: [PullRequestReviewThread]] {
        var roots: [Int: (reviewID: Int?, thread: PullRequestReviewThread)] = [:]
        var replies: [(parent: Int, comment: PullRequestReviewComment)] = []
        for line in comments {
            guard let author = reviewer(line.user) else { continue }
            let comment = PullRequestReviewComment(
                id: line.id, author: author,
                body: (line.body ?? "").trimmed,
                createdAt: date(line.createdAt) ?? .distantPast,
                url: line.htmlUrl ?? "")
            if let parent = line.inReplyToId {
                replies.append((parent, comment))
            } else {
                roots[line.id] = (line.pullRequestReviewId, PullRequestReviewThread(
                    id: line.id,
                    path: line.path ?? "",
                    line: line.line ?? line.originalLine,
                    diffHunk: line.diffHunk ?? "",
                    comments: [comment]))
            }
        }
        for reply in replies.sorted(by: { $0.comment.createdAt < $1.comment.createdAt }) {
            roots[reply.parent]?.thread.comments.append(reply.comment)
        }
        var grouped: [Int?: [PullRequestReviewThread]] = [:]
        for root in roots.values.sorted(by: { $0.thread.id < $1.thread.id }) {
            grouped[root.reviewID, default: []].append(root.thread)
        }
        return grouped
    }

    private static func standalone(_ thread: PullRequestReviewThread) -> PullRequestReview? {
        guard let first = thread.first else { return nil }
        return PullRequestReview(id: thread.id, kind: .commented, author: first.author, body: "",
                                 submittedAt: first.createdAt, threads: [thread])
    }

    private static func kind(_ state: String?) -> PullRequestReview.Kind? {
        switch state {
        case "APPROVED": .approved
        case "CHANGES_REQUESTED": .changesRequested
        case "COMMENTED": .commented
        default: nil
        }
    }

    private static func reviewer(_ user: User?) -> Reviewer? {
        guard let user, let login = user.login else { return nil }
        return Reviewer(login: login, avatarURL: user.avatarUrl,
                        isAutomated: user.type == "Bot" || login.hasSuffix("[bot]"))
    }

    private static func date(_ text: String?) -> Date? {
        text.flatMap { try? Date($0, strategy: .iso8601) }
    }

    // MARK: - Decoding

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    // A list with the items that could not be read left out, so one odd entry does not
    // cost the rest.
    private static func list<Item: Decodable>(_ data: Data) -> [Item] {
        (try? decoder.decode([Lenient<Item>].self, from: data))?.compactMap(\.value) ?? []
    }

    // `gh api --paginate --slurp` hands back a list of pages; a single call hands back one.
    private static func pages(_ data: Data) -> [GraphPage] {
        let many: [GraphPage] = list(data)
        if !many.isEmpty { return many }
        return (try? decoder.decode(GraphPage.self, from: data)).map { [$0] } ?? []
    }

    private struct Lenient<Value: Decodable>: Decodable {
        var value: Value?

        init(from decoder: Decoder) {
            value = try? Value(from: decoder)
        }
    }

    private struct PullRequest: Decodable {
        struct Branch: Decodable {
            struct Repository: Decodable {
                var htmlUrl: String?
            }

            var ref: String?
            // Null once the fork a pull request came from has been deleted.
            var repo: Repository?
        }

        var state: String
        var merged: Bool?
        var title: String?
        var head: Branch?
        var base: Branch?
        var draft: Bool?
        var createdAt: String?
    }

    private struct User: Decodable {
        var login: String?
        var avatarUrl: String?
        var type: String?
    }

    private struct Review: Decodable {
        var id: Int?
        var state: String?
        var user: User?
        var body: String?
        var submittedAt: String?
        var authorAssociation: String?
    }

    private struct LineComment: Decodable {
        var id: Int
        var user: User?
        var body: String?
        var createdAt: String?
        var htmlUrl: String?
        var path: String?
        var line: Int?
        var originalLine: Int?
        var diffHunk: String?
        var inReplyToId: Int?
        var pullRequestReviewId: Int?
    }

    private struct GraphPage: Decodable {
        struct Root: Decodable {
            var repository: Repository?
        }

        struct Repository: Decodable {
            var pullRequest: PullRequest?
        }

        struct PullRequest: Decodable {
            var reviewDecision: String?
            var reviewThreads: Threads?
        }

        struct Threads: Decodable {
            var nodes: [Thread?]?
        }

        struct Thread: Decodable {
            struct Comments: Decodable {
                struct Comment: Decodable {
                    var databaseId: Int?
                }

                var nodes: [Comment]?
            }

            var id: String?
            var isResolved: Bool?
            var comments: Comments?
        }

        var data: Root?

        var pullRequest: PullRequest? { data?.repository?.pullRequest }
    }
}
