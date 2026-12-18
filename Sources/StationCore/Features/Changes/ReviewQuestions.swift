import Foundation

// A question asked on the Changes screen. It is answered there, by a side copy of the
// session, and never reaches the main chat: only changes go to the agent, with the review.
// The question, its answer and any follow-ups are kept with the review.
package struct ReviewQuestion: Identifiable, Codable, Equatable, Sendable {
    // One question and what came back: the first one asked, or a follow-up.
    package struct Exchange: Identifiable, Codable, Equatable, Sendable {
        package var id = UUID()
        package var question: String
        package var asked = Date()
        package var answer: String?
        // A change the answer proposes, in words that can go to the agent as a comment.
        package var suggestion: String?
        package var answered: Date?
        package var failure: String?
        // Set when the person stops the answer. Kept apart from a failure, since nothing
        // went wrong and asking again is all it takes.
        package var stopped: Date?
        // The steps the side copy had reached when it was stopped, the last one cut short.
        package var stoppedSteps: [String]?
    }

    package enum Status: Equatable, Sendable {
        case answering, answered, failed, stopped
    }

    package var id = UUID()
    package var root: String
    // Empty for a question about the whole change rather than some lines of it.
    package var path: String
    package var side: ReviewSide
    package var line: Int
    package var lastLine: Int?
    package var excerpt: String
    package var excerptOffsets: [Int]?
    package var created = Date()
    package var agent: AgentKind
    package var exchanges: [Exchange]
    // The side copy's own conversation, so a follow-up goes on where the answer left off.
    package var forkID: String?
    package var resolved = false
    // The comment made from the answer's suggestion, waiting in the review or sent with it.
    package var changeID: UUID?

    package init(root: String, path: String, anchor: DiffAnchor, excerpt: String, excerptOffsets: [Int]? = nil,
         agent: AgentKind, question: String) {
        self.root = root
        self.path = path
        side = anchor.side
        line = anchor.line
        lastLine = anchor.lastLine
        self.excerpt = excerpt
        self.excerptOffsets = excerptOffsets
        self.agent = agent
        exchanges = [Exchange(question: question)]
    }

    package static func whole(root: String, agent: AgentKind, question: String) -> ReviewQuestion {
        ReviewQuestion(root: root, path: "", anchor: DiffAnchor(side: .new, line: 0), excerpt: "",
                       agent: agent, question: question)
    }

    package var isWhole: Bool { path.isEmpty }

    package var anchor: DiffAnchor { DiffAnchor(side: side, line: line, lastLine: lastLine) }

    package var text: String { exchanges.first?.question ?? "" }

    package var status: Status {
        guard let last = exchanges.last else { return .answered }
        if last.answer != nil { return .answered }
        if last.failure != nil { return .failed }
        return last.stopped != nil ? .stopped : .answering
    }

    package var failure: String? { exchanges.last?.failure }

    // The latest change any answer proposed.
    package var suggestion: String? { exchanges.last { $0.suggestion != nil }?.suggestion }

    package var linesLabel: String { isWhole ? "Whole change" : anchor.label }

    package var spokenName: String {
        let state = switch status {
        case .answering: "answering"
        case .answered: "answered"
        case .failed: "could not answer"
        case .stopped: "stopped"
        }
        return "Question on \(linesLabel.lowercased()), \(state): \(text)"
    }

    // What a change made from this question says about where it came from, when the
    // person chooses to send that along.
    package var why: String? {
        guard let answer = exchanges.first?.answer, !answer.isBlank else { return nil }
        return "I asked \"\(text.trimmed)\" and the answer was: " + answer.trimmed
    }
}

// What a side copy needs to answer a question: which agent, where it runs, and what the
// session has said so far.
package struct QuestionContext: Sendable {
    package var agent: AgentKind
    package var executable: String?
    // The folder the session runs in. Claude keeps its conversations by folder, so a
    // fork has to start in the same one.
    package var directory: String
    package var repositories: [ReviewRepository]
    // Claude's id for the session's conversation, to fork it. Nil before the first turn.
    package var conversationID: String?
    package var recentChat: String

    package init(agent: AgentKind, executable: String? = nil, directory: String, repositories: [ReviewRepository], conversationID: String? = nil, recentChat: String) {
        self.agent = agent
        self.executable = executable
        self.directory = directory
        self.repositories = repositories
        self.conversationID = conversationID
        self.recentChat = recentChat
    }
}

// A side copy of the session answers a question about its changes. For Claude Code it is
// a fork of the conversation in plan mode: it has read the chat, can read files and cannot
// write, and the main conversation never sees it. Any other agent runs read-only, like a
// second opinion, and is given the diff, the quoted lines and the recent chat as text.
package enum SideQuestion {
    package struct Request: Sendable {
        package var question: ReviewQuestion
        package var context: QuestionContext
        package var executable: String
        package var searchPath: String
    }

    package struct Reply: Equatable, Sendable {
        package var answer: String
        package var suggestion: String?
        package var forkID: String?

        package init(answer: String, suggestion: String? = nil, forkID: String? = nil) {
            self.answer = answer
            self.suggestion = suggestion
            self.forkID = forkID
        }
    }

    package static let chatBudget = 12_000
    package static let patchBudget = 60_000

    package static let suggestionInstructions = "If the answer shows that something in the change should be different, end with a line "
        + "that starts `Suggested change:` followed by one or two sentences I could send you as a review comment. "
        + "Otherwise leave that line out."

    // An answer about the whole change has no lines of its own, so the files it points at
    // are how the person finds the code. A fixed form lets the screen show each as a chip
    // that opens the file at those lines.
    package static let referenceInstructions = "When you point at code, name it as a Markdown link to the absolute path "
        + "with the line, like [Loader.swift:42](/path/to/project/Sources/Loader.swift:42), or a range such as :42-48."

    private static func closing(_ question: ReviewQuestion) -> String {
        "Answer in a few short paragraphs. " + (question.isWhole ? referenceInstructions + " " : "") + suggestionInstructions
    }

    // The prompt for a fork that has the conversation already: just the question and its
    // place, since everything else is in the chat it was copied from.
    package static func forkPrompt(_ question: ReviewQuestion, projectNames: [String: String] = [:]) -> String {
        guard let last = question.exchanges.last else { return "" }
        if question.exchanges.count > 1 {
            return "A follow-up on the same question: " + last.question.trimmed + "\n\n" + suggestionInstructions
        }
        var text = "I have a question about your changes, asked from the review screen. Answer it here and do not "
            + "change any files. This is a side copy of our conversation: nothing you write here reaches the main one."
        text += "\n\n" + place(question, projectNames: projectNames)
        text += "\n\nMy question: " + last.question.trimmed
        text += "\n\n" + closing(question)
        return text
    }

    // The prompt for a run that has not seen the conversation: the recent chat, the diff
    // and the thread so far are all given as text.
    package static func readOnlyPrompt(_ question: ReviewQuestion, patches: [SecondOpinion.Patch], recentChat: String,
                               repositories: [ReviewRepository] = []) -> String {
        let names = Dictionary(repositories.map { ($0.root, $0.name) }, uniquingKeysWith: { first, _ in first })
        var text = "You are answering a question about changes another coding agent made in this repository. "
            + "Do not change any files or run commands that change anything. You may read files for context."
        if !recentChat.isBlank {
            text += "\n\nThe recent conversation with that agent, most recent last:\n\n" + recentChat
        }
        if !repositories.isEmpty {
            text += "\n\nProject roots (the first is the working directory):\n"
                + repositories.map { "- \($0.name): \($0.root)" }.joined(separator: "\n")
        }
        var budget = patchBudget
        var shown: [String] = []
        for patch in patches where patch.text.utf8.count <= budget {
            budget -= patch.text.utf8.count
            shown.append("File: \(patch.label)\n" + patch.text)
        }
        if !shown.isEmpty { text += "\n\nThe changes:\n\n" + shown.joined(separator: "\n\n") }
        text += "\n\n" + place(question, projectNames: names)
        for exchange in question.exchanges.dropLast() {
            text += "\n\nI asked: " + exchange.question.trimmed
            if let answer = exchange.answer { text += "\nYou answered: " + answer.trimmed }
        }
        text += "\n\nMy question: " + (question.exchanges.last?.question.trimmed ?? "")
        text += "\n\n" + closing(question)
        return text
    }

    private static func place(_ question: ReviewQuestion, projectNames: [String: String]) -> String {
        guard !question.isWhole else { return "It is about the change as a whole." }
        var file = question.path
        if projectNames.count > 1 {
            file = (projectNames[question.root] ?? (question.root as NSString).lastPathComponent) + "/" + file
        }
        let lines = question.lastLine.map { "lines \(question.line)–\($0)" } ?? "line \(question.line)"
        var text = "It is about \(file), " + (question.side == .old ? "removed \(lines) of the previous version" : lines) + "."
        if !question.excerpt.isBlank { text += "\n```\n" + question.excerpt + "\n```" }
        return text
    }

    // The answer, with the suggested change taken off its end.
    package static func read(_ text: String) -> (answer: String, suggestion: String?) {
        var lines = text.trimmed.components(separatedBy: "\n")
        var suggestion: String?
        if let index = lines.lastIndex(where: { !$0.isBlank }),
           let match = lines[index].firstMatch(of: /^\s*(?:[-*]\s*)?\**_?Suggested change:?\**_?:?\s*(.+)$/.ignoresCase()) {
            let words = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: "\"'*_“” "))
            if !words.isEmpty { suggestion = words }
            lines.removeSubrange(index...)
        }
        return (lines.joined(separator: "\n").trimmed, suggestion)
    }

    // The last turns of the conversation as plain text, newest kept when it runs long.
    package static func recentChat(_ messages: [ChatMessage], budget: Int = chatBudget) -> String {
        var parts: [String] = []
        var used = 0
        for message in messages.reversed() where message.role == .user || message.role == .assistant {
            guard !message.text.isBlank else { continue }
            let part = (message.role == .user ? "User: " : "Agent: ") + message.text.trimmed
            guard used + part.count <= budget else {
                if parts.isEmpty { parts.append(String(part.suffix(budget))) }
                break
            }
            parts.append(part)
            used += part.count
        }
        return parts.reversed().joined(separator: "\n\n")
    }

    // Claude goes on in the fork it made for the question, or forks the session for the
    // first answer, always in plan mode with writes and the shell denied outright.
    package static func claudeArguments(prompt: String, resume: String, fork: Bool, addDirectories: [String] = []) -> [String] {
        ["-p", prompt, "--output-format", "stream-json", "--verbose",
         "--resume", resume] + (fork ? ["--fork-session"] : [])
            + ["--permission-mode", "plan",
               "--allowedTools", "Read,Grep,Glob",
               "--disallowedTools", "Edit,Write,MultiEdit,NotebookEdit,Bash",
               "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#]
            + (addDirectories.isEmpty ? [] : ["--add-dir"] + addDirectories)
    }

    package static func answer(_ request: Request, activity: @escaping @Sendable (String) -> Void) async -> Result<Reply, SecondOpinion.Failure> {
        let question = request.question
        let context = request.context
        let others = context.repositories.map(\.root).filter { $0 != context.directory }
        let resume = question.forkID ?? context.conversationID
        let output: Result<String, SecondOpinion.Failure>
        if context.agent == .claudeCode, let resume {
            activity(question.forkID == nil ? "Opening a side copy of this session" : "Going on in the side copy")
            let names = Dictionary(context.repositories.map { ($0.root, $0.name) }, uniquingKeysWith: { first, _ in first })
            output = await SecondOpinion.run(
                agent: .claudeCode, executable: request.executable, searchPath: request.searchPath,
                directory: context.directory, timeout: .seconds(180), writing: "Writing the answer",
                activity: activity) { _, _ in
                    claudeArguments(prompt: forkPrompt(question, projectNames: names), resume: resume,
                                    fork: question.forkID == nil, addDirectories: others)
                }
        } else {
            activity("Reading the diff and the chat")
            var patches = await SecondOpinion.patches(for: context.repositories.map { (root: $0.root, name: $0.name) })
            if !question.isWhole {
                patches = patches.filter { $0.root == question.root && $0.path == question.path }
            }
            let prompt = readOnlyPrompt(question, patches: patches, recentChat: context.recentChat,
                                        repositories: context.repositories)
            output = await SecondOpinion.run(
                agent: context.agent, executable: request.executable, searchPath: request.searchPath,
                directory: context.directory, timeout: .seconds(180), writing: "Writing the answer",
                activity: activity) { codexServers, copilotServers in
                    SecondOpinion.arguments(for: context.agent, prompt: prompt, addDirectories: others,
                                            codexServers: codexServers, copilotServers: copilotServers)
                }
        }
        switch output {
        case .failure(let failure):
            return .failure(failure)
        case .success(let raw):
            let read = read(SecondOpinion.answer(from: raw, agent: context.agent))
            guard !read.answer.isBlank else {
                return .failure(.init(message: "It finished without an answer."))
            }
            let forkID = context.agent == .claudeCode ? (question.forkID ?? sessionID(in: raw)) : nil
            return .success(Reply(answer: read.answer, suggestion: read.suggestion, forkID: forkID))
        }
    }

    // The id of the conversation a Claude run ended up in, which for a fork is a new one.
    package static func sessionID(in output: String) -> String? {
        for line in output.split(separator: "\n") {
            for case .initialized(let id) in StreamEvent.parse(String(line)) { return id }
        }
        return nil
    }
}
