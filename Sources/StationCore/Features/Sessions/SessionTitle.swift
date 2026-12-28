import Foundation

package struct SessionTitleRequest: Equatable, Sendable {
    package let sessionID: UUID
    package let originalTitle: String
    package let revision: UUID?

    package init(_ session: ChatSession) {
        sessionID = session.id
        originalTitle = session.title
        revision = session.titleRevision
    }
}

// A session's title is written in a run of its own, so asking for one never adds to the
// conversation it names and can happen while a turn is running. Claude Code reads a copy
// of the conversation that is never saved, so it knows everything said so far. The other
// agents cannot copy a conversation without writing to it, so they are handed the chat
// as text instead.
//
// It runs on the agent's quick model where it has one. The prompt cache belongs to one
// model, so the run reads the conversation at full price either way, and a full read on
// the quick model costs about what a cached read costs on the session's own model.
package enum SessionTitle {
    package static let prompt = """
    Do not use tools or change files. Summarise the main goal of this conversation as a short session title in one sentence, using at most 8 words and 60 characters. Use simple language and sentence case. Do not answer the task or mention that you are generating a title. Use no markdown, quotes, prefixes, or em dashes. Return only the title.
    """

    package static let maximumLength = 60

    package struct Request: Sendable {
        package var agent: AgentKind
        package var executable: String
        package var searchPath: String
        package var directories: [String]
        // Claude Code's conversation to copy. Nil for the agents that read the chat as text.
        package var conversationID: String?
        package var chat: String
        package var model: String?
    }

    package static func prompt(for request: Request) -> String {
        guard request.conversationID == nil else { return prompt }
        return prompt + "\n\nThe conversation between a person and a coding agent:\n\n" + request.chat
    }

    // The first request says what the session is for, and the end says where it went, so
    // both are kept when the chat is too long to send whole.
    package static func chat(_ messages: [ChatMessage], budget: Int = 8_000) -> String {
        let recent = SideQuestion.recentChat(messages, budget: budget)
        guard let first = messages.first(where: { $0.role == .user && !$0.text.isBlank }) else {
            return recent
        }
        let opening = "User: " + first.text.trimmed
        if recent.hasPrefix(opening) { return recent }
        return String(opening.prefix(2_000)) + "\n\n…\n\n" + recent
    }

    package static func claudeArguments(prompt: String, resume: String, model: String?) -> [String] {
        ["-p", prompt, "--output-format", "json",
         "--resume", resume, "--fork-session", "--no-session-persistence",
         "--tools", "",
         "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#]
            + (model.map { ["--model", $0] } ?? [])
    }

    // The raw answer, before it is cleaned, so the caller can say why one was not usable.
    package static func generate(_ request: Request) async -> Result<String, SecondOpinion.Failure> {
        guard let directory = request.directories.first else {
            return .failure(.init(message: "There is no project folder to run in."))
        }
        let prompt = prompt(for: request)
        let output = await SecondOpinion.run(
            agent: request.agent, executable: request.executable, searchPath: request.searchPath,
            directory: directory, timeout: .seconds(120), writing: "Writing the title",
            activity: { _ in }) { codexServers, copilotServers in
                if request.agent == .claudeCode, let resume = request.conversationID {
                    return claudeArguments(prompt: prompt, resume: resume, model: request.model)
                }
                return SecondOpinion.arguments(
                    for: SecondOpinion.Reviewer(agent: request.agent, model: request.model), prompt: prompt,
                    codexServers: codexServers, copilotServers: copilotServers)
            }
        return output.map { SecondOpinion.answer(from: $0, agent: request.agent).trimmed }
    }

    package static func cleaned(_ text: String?) -> String? {
        guard var title = text?.trimmed, !title.isEmpty else { return nil }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "#*`\"“”"))
            .trimmed
        if title.lowercased().hasPrefix("title:") {
            title = String(title.dropFirst("title:".count)).trimmed
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "*`\"“”"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "\u{2014}", with: "-")
        // The prompt asks for 8 words, but models often go one over. Only the length is
        // enforced, since that is what the sidebar and header have room for.
        guard !title.isEmpty, title.count <= maximumLength else { return nil }
        return title
    }
}
