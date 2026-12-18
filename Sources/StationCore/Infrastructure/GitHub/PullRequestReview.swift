import Foundation

// What reviewers did to a pull request, as GitHub reports it. A review is one
// submission: a verdict, an optional summary, and the threads it left on lines of the
// diff. Threads can also arrive on their own, as single comments outside a review.
package struct PullRequestReview: Equatable, Sendable, Identifiable {
    package enum Kind: Sendable { case approved, changesRequested, commented }

    package var id: Int
    package var kind: Kind
    package var author: Reviewer
    package var body: String
    package var submittedAt: Date
    package var threads: [PullRequestReviewThread] = []

    package init(id: Int, kind: Kind, author: Reviewer, body: String, submittedAt: Date, threads: [PullRequestReviewThread] = []) {
        self.id = id
        self.kind = kind
        self.author = author
        self.body = body
        self.submittedAt = submittedAt
        self.threads = threads
    }

    // A review with no words and no threads is GitHub recording that someone pressed a
    // button, which is only worth showing when the button was a verdict.
    package var isEmptyComment: Bool { kind == .commented && body.isEmpty && threads.isEmpty }
}

package struct Reviewer: Equatable, Sendable {
    package var login: String
    package var avatarURL: String?
    // A GitHub App rather than a person, by GitHub's own account type: Copilot's
    // reviewer, an organisation's bot. Read in a different mood from a colleague's words.
    package var isAutomated = false

    package init(login: String, avatarURL: String? = nil, isAutomated: Bool = false) {
        self.login = login
        self.avatarURL = avatarURL
        self.isAutomated = isAutomated
    }
}

// One conversation hanging off a line of the diff. The first comment carries the code it
// is attached to; the rest are the replies, in order.
package struct PullRequestReviewThread: Equatable, Sendable, Identifiable {
    package var id: Int
    package var path: String
    package var line: Int?
    package var diffHunk: String
    package var comments: [PullRequestReviewComment]
    package var isResolved = false

    package init(id: Int, path: String, line: Int? = nil, diffHunk: String, comments: [PullRequestReviewComment], isResolved: Bool = false) {
        self.id = id
        self.path = path
        self.line = line
        self.diffHunk = diffHunk
        self.comments = comments
        self.isResolved = isResolved
    }

    package var first: PullRequestReviewComment? { comments.first }
    package var body: String { first?.body ?? "" }
    package var place: String { "\(path)\(line.map { ":\($0)" } ?? "")" }

    // Done when resolved on GitHub, or when the last word is the person's own.
    package func isAnswered(by selfLogin: String?) -> Bool {
        isResolved || (selfLogin != nil && comments.last?.author.login == selfLogin)
    }
}

package struct PullRequestReviewComment: Equatable, Sendable, Identifiable {
    package var id: Int
    package var author: Reviewer
    package var body: String
    package var createdAt: Date
    package var url: String

    package init(id: Int, author: Reviewer, body: String, createdAt: Date, url: String) {
        self.id = id
        self.author = author
        self.body = body
        self.createdAt = createdAt
        self.url = url
    }
}

package struct PullRequestStatus: Equatable, Sendable {
    package enum State: Sendable { case open, merged, closed }
    // What the reviewers have settled on, in GitHub's own three words.
    package enum ReviewDecision: Sendable { case approved, changesRequested, reviewRequired }
    // Where the pull request stands, as its badge says it. Merged and closed say it all; a
    // draft is not up for review yet, whatever anyone said; an open one is wherever its
    // reviewers left it.
    package enum Readiness: Sendable, CaseIterable {
        case draft, inReview, approved, changesRequested, merged, closed

        package var label: String {
            switch self {
            case .draft: "Draft"
            case .inReview: "In review"
            case .approved: "Approved"
            case .changesRequested: "Changes requested"
            case .merged: "Merged"
            case .closed: "Closed"
            }
        }
    }

    package var state: State
    package var title: String
    package var headBranch: String
    package var headRepositoryURL: String? = nil
    // The branch the pull request merges into, which Changes compares the files with.
    package var baseBranch = ""
    package var isDraft = false
    package var createdAt: Date? = nil
    package var reviewDecision: ReviewDecision? = nil

    package init(state: State, title: String, headBranch: String, headRepositoryURL: String? = nil, baseBranch: String = "", isDraft: Bool = false, createdAt: Date? = nil, reviewDecision: ReviewDecision? = nil) {
        self.state = state
        self.title = title
        self.headBranch = headBranch
        self.headRepositoryURL = headRepositoryURL
        self.baseBranch = baseBranch
        self.isDraft = isDraft
        self.createdAt = createdAt
        self.reviewDecision = reviewDecision
    }

    package var readiness: Readiness {
        switch state {
        case .merged: return .merged
        case .closed: return .closed
        case .open:
            if isDraft { return .draft }
            switch reviewDecision {
            case .approved?: return .approved
            case .changesRequested?: return .changesRequested
            case .reviewRequired?, nil: return .inReview
            }
        }
    }
}
