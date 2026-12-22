import Foundation

// A pull request a session opened. Nothing in the stream announces one: the agent opens
// it by running `gh pr create`, which prints the URL of what it made, so that line is the
// only place this can come from.
package struct PullRequest: Codable, Equatable, Sendable {
    package var number: Int
    package var url: String

    package init(number: Int, url: String) {
        self.number = number
        self.url = url
    }

    // The repository the pull request is in, which is what tells two of them apart when a
    // session works across checkouts and both land on the same number. It is the path
    // segment before `/pull/<number>`, read from the end so a host with a prefix in front
    // of the owner still gives the same answer.
    package var repository: String? {
        let parts = url.split(separator: "/")
        guard parts.count >= 3 else { return nil }
        return String(parts[parts.count - 3])
    }

    // The pieces `gh api` wants: the host it is on and the account before the repository.
    package var host: String? { URL(string: url)?.host }

    package var owner: String? {
        let parts = url.split(separator: "/")
        guard parts.count >= 4 else { return nil }
        return String(parts[parts.count - 4])
    }
}

package enum PullRequestScanner {
    // Anything ending in /pull/<number>, so a GitHub Enterprise host works the same as
    // github.com. The number is the last thing matched, which keeps trailing punctuation
    // out of the link.
    private static var link: Regex<(Substring, Substring)> { #/https?://[^\s"'<>)\]]+/pull/(\d+)/# }

    // Only the command that opens one counts. A link in a commit message, or a `gh pr
    // view` of somebody else's work, would name a pull request this session did not make.
    private static let opening = "pr create"

    // A command that failed because the pull request already exists still prints its URL,
    // which is the same answer to the same question, so errors are read too. One call can
    // open several, one per checkout chained with `&&`, so every link counts.
    static func opened(command: String, output: String) -> [PullRequest] {
        guard command.contains(opening) else { return [] }
        return links(in: output).deduplicatedByURL()
    }

    static func scan(_ text: String) -> PullRequest? {
        links(in: text).last
    }

    private static func links(in text: String) -> [PullRequest] {
        text.matches(of: link).compactMap { match in
            Int(match.1).map { PullRequest(number: $0, url: String(match.0)) }
        }
    }

    // A session that opened pull requests before the app watched for them still has the
    // lines that say so in its transcript. One session can open several - one per
    // checkout of a workspace, or one per round of work - and they are all its work, so
    // they are all kept, in the order they were opened. A pull request the person
    // pointed the session at by its link is the session's work too: that is what they
    // sat down to deal with.
    static func find(in messages: [ChatMessage]) -> [PullRequest] {
        var found: [PullRequest] = []
        for message in messages {
            if message.role == .user, let pointed = scan(message.text) {
                found.append(pointed)
            }
            for tool in message.tools {
                guard let result = tool.result else { continue }
                found.append(contentsOf: opened(command: tool.input, output: result))
            }
        }
        return found.deduplicatedByURL()
    }
}

extension [PullRequest] {
    // The same pull request announces itself again every time the agent retries the
    // command that opened it, or runs it once more for a branch that already has one.
    package func deduplicatedByURL() -> [PullRequest] {
        uniqued(on: \.url)
    }
}
