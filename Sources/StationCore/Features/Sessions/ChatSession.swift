import Foundation

// Everything the sidebar says about a session whose transcript is not in memory. It is
// derived from the conversation and written beside it in the index, which is what lets
// a session be described without being loaded.
package struct SessionSummary: Codable, Equatable, Sendable {
    package var lastMessageAt: Date?
    // The last call that finished, in the one-line form a row shows: "Bash · swift build".
    package var lastTool: String?
    package var added = 0
    package var removed = 0
    // Whether the agent answered the last thing it was asked. A message the user sent is
    // not enough: the agent can fail to start, or be stopped before it says a word.
    // Summaries saved before this was kept have no value.
    package var replied: Bool?

    package init(lastMessageAt: Date? = nil, lastTool: String? = nil, added: Int = 0, removed: Int = 0,
                 replied: Bool? = nil) {
        self.lastMessageAt = lastMessageAt
        self.lastTool = lastTool
        self.added = added
        self.removed = removed
        self.replied = replied
    }

    // An older summary only knows that someone wrote in the session, which is the best
    // guess there is until its transcript is written again.
    package var hasReply: Bool { replied ?? (lastMessageAt != nil) }

    // A whole shell command can be the label, and this one is written to the index for
    // every session. The row it ends up on is a single truncated line, so anything past
    // what could be read there is not worth keeping.
    private static let labelLimit = 120

    // Built from the whole transcript rather than kept up to date call by call: a result
    // lands long after the call that asked for it, and both numbers have to include it.
    package static func of(_ messages: [ChatMessage], projectPath: String) -> SessionSummary {
        var summary = SessionSummary(lastMessageAt: messages.last?.date)
        // Notes the app adds, such as a stop or a cleared context, say nothing about
        // whether the agent answered, so only the two sides of the conversation count.
        let lastExchange = messages.last { $0.role == .user || $0.role == .assistant }
        summary.replied = lastExchange.map { $0.role == .assistant && !$0.isEmpty } ?? false
        for tool in messages.flatMap(\.tools) {
            guard !tool.isRunning else { continue }
            let presentation = ToolPresentationCache.presentation(for: tool,
                                                                   projectPath: projectPath)
            if !tool.isError {
                summary.added += presentation.added ?? 0
                summary.removed += presentation.removed ?? 0
            }
            let label = presentation.label
            summary.lastTool = label.count > labelLimit
                ? String(label.prefix(labelLimit)) + "…"
                : label
        }
        return summary
    }
}

package enum SessionMode: String, Codable, Equatable, Sendable {
    case chat
    case design

    package var title: String {
        switch self {
        case .chat: "Chat"
        case .design: "Design"
        }
    }
}

// A conversation with a coding agent in a project's directory. The agent is chosen when
// the session is created and can be swapped between turns. Each agent keeps its own
// conversation under its own resume id, so going back to one picks up where it stopped.
//
// The conversation itself is kept in a file of its own rather than in this record, so
// the app can hold every session it has ever had while only the open one costs anything.
package struct ChatSession: Identifiable, Codable, Equatable, Sendable {
    package var id: UUID = UUID()
    package var projectID: UUID
    package var title: String = "New session"
    // Changes whenever a title is assigned, so a summary cannot replace a later rename.
    package var titleRevision: UUID?
    package var isPinned = false
    // Set by the person to come back to this session later. It is saved, unlike the mark
    // left by a turn that ended unseen, because it is a choice rather than a moment.
    package var isMarkedUnread = false
    // Set when the person answers "ask again later" to cleanup. Until then the session is
    // kept like a pinned one, so it is neither offered nor taken.
    package var cleanupDeferredUntil: Date?
    // When the session was brought in from an agent's own history. Its conversation can
    // be weeks old, so cleanup counts from here rather than from the last turn it holds.
    package var importedAt: Date?
    package var isTroubleshooting = false
    // What the diagnosis was briefed with, kept for the strip over its conversation: the
    // site name of the deployment it looks at, and the time window in the person's words.
    package var troubleshootEnvironment: String?
    package var troubleshootTimeWindow: String?
    // The brief as it was sent, so the Brief step can show what the agent started from.
    package var troubleshootBrief: TroubleshootSentBrief?
    // When the person let the agent leave read-only to draft the fix. Chat opens from
    // then on, and the diagnosis stays where it was.
    package var troubleshootHandedOffAt: Date?
    package var agent: AgentKind
    // Every time the session moved to another agent, oldest first. Empty for a session
    // that has only ever had one.
    package var agentSwitches: [AgentSwitchRecord] = []
    package var mode: SessionMode = .chat
    // Design is the origin of a session, while the phase says what the agent is doing
    // now. Keeping them separate lets implementation retain the approved canvas and its
    // revisions without continuing to apply the Design-only instructions.
    package var designPhase: DesignPhase?
    package var designRevisions: [DesignRevision] = []
    package var approvedDesignRevisionID: UUID?
    // A fresh Chat handoff owns its own checkout and immutable copy of the approved
    // materials. The source id links the two conversations when both still exist.
    package var sourceDesignSessionID: UUID?
    package var handedOffDesignRevisionID: UUID?
    // A hidden Design conversation can borrow another session's checkout without owning
    // its worktree. User-created Design sessions hold their own conversation directly.
    package var designSourceSessionID: UUID?
    // One resume id per agent. Only the current agent's id is used for the next turn;
    // the others wait for a switch back.
    package var claudeSessionID: String?
    package var codexSessionID: String?
    package var copilotSessionID: String?
    package var kiroSessionID: String?
    package var opencodeSessionID: String?
    package var importedOrigin: ImportedSessionOrigin?
    package var knownAgentSessionIDs: Set<String>? = []
    package var createdAt: Date = Date()
    // Set when the session runs in its own git worktree instead of the project
    // folder. The worktree and branch belong to this session and go with it.
    package var worktreePath: String?
    package var worktreeBranch: String?
    // Set only for a multi-project session. The checkout list starts as the workspace at
    // creation time, with the lead project first, and grows when a project is attached.
    package var workspaceID: UUID?
    package var sessionProjects: [SessionProject]?
    // Folders outside every checkout that the person opened up from a permission card.
    // The agent's own view of them lasts as long as its process, and each turn starts a
    // new one, so the grant has to be kept here and handed over again every turn.
    package var grantedDirectories: [String] = []
    // Projects the agent worked in that the person chose not to bring into the session,
    // so the suggestion to attach them does not come back every turn.
    package var dismissedReachProjectIDs: Set<UUID> = []
    // The same for repositories no project holds yet, by host, owner and name.
    package var dismissedReachRepositories: Set<String> = []
    // Optional so conversations written before the app had either still decode. Both
    // read as "nothing chosen yet" and "nothing spent yet".
    package var settings: SessionSettings?
    // The Design ambition the last Design turn ran with, kept so a change between turns
    // can be marked in the transcript and told to the agent. Nil until a Design turn runs.
    package var designAmbitionRan: String?
    package var usage: SessionUsage?
    // The bot selected for this session. Custom bot filenames stay stable across launches,
    // while the built-in Default bot has a reserved name.
    package var agentAvatarName: String?
    // Every pull request the agent opened from this session, oldest first. A session
    // that spans several checkouts opens one in each.
    package var pullRequests: [PullRequest] = []
    // What this run of a task was given for the holes in its prompt. The prompt itself is
    // in the transcript; this is kept so the run list can say what each run was about
    // without opening it.
    package var taskValues: [String: String]?
    // Whether a task's schedule started this run rather than a person, which is how the
    // run list tells the two apart.
    package var isScheduledRun = false
    // A short account generated after an unseen turn, or when the person asks for one.
    // It stays outside the transcript because the request is an app action rather than a
    // new instruction for the coding task.
    package var recap: SessionRecap?
    package var summary = SessionSummary()
    package var sidebarPlacement: SidebarPlacement?

    // When something last happened here, used for the sidebar's relative times.
    package var lastActivity: Date { summary.lastMessageAt ?? createdAt }

    // What cleanup ages a session by: the last turn, or the import when that came later.
    // A turn taken after the import moves past it on its own.
    package var cleanupActivity: Date { max(lastActivity, importedAt ?? .distantPast) }

    // What the sidebar orders by: the activity time, unless the row was dragged to a new
    // place since.
    package var sidebarDate: Date { sidebarPlacement?.sortDate(activity: lastActivity) ?? lastActivity }

    package var isDesignSession: Bool { designSourceSessionID != nil }

    package var ownsDesign: Bool { mode == .design }

    // The sidebar row the session sits under: its workspace, or its project when it has
    // none.
    package var containerID: UUID { workspaceID ?? projectID }

    package var isActivelyDesigning: Bool {
        ownsDesign && designPhase != .implementing
    }

    package var isImplementingDesign: Bool {
        designPhase == .implementing || sourceDesignSessionID != nil
    }

    // A resume id proves an older session already started even if its transcript summary
    // came from a version that did not save dates.
    package var hasStarted: Bool {
        summary.lastMessageAt != nil || claudeSessionID != nil || codexSessionID != nil
            || copilotSessionID != nil || kiroSessionID != nil || opencodeSessionID != nil
    }

    package func agentSessionID(for agent: AgentKind) -> String? {
        switch agent {
        case .claudeCode: claudeSessionID
        case .codex: codexSessionID
        case .copilot: copilotSessionID
        case .kiro: kiroSessionID
        case .opencode: opencodeSessionID
        }
    }

    // Every agent this session has run on, in the order it first came to each one.
    package var agentsUsed: [AgentKind] {
        var seen: [AgentKind] = []
        for agent in [agentSwitches.first?.from ?? agent] + agentSwitches.map(\.to)
            where !seen.contains(agent) {
            seen.append(agent)
        }
        return seen
    }

    // The model and effort an agent had when the session last moved away from it, so a
    // switch back starts where that agent left off.
    package func lastRun(of agent: AgentKind) -> AgentSwitchRecord? {
        agentSwitches.last { $0.from == agent }
    }

    // Whether any agent still holds a conversation this session could resume. An empty
    // id is the same as none: it is never handed to a CLI as something to resume.
    package var hasAgentConversation: Bool {
        AgentKind.allCases.contains { agentSessionID(for: $0)?.isEmpty == false }
    }

    // The new revision marks the title as chosen, so the first prompt and the title made
    // after the first turn both leave it alone.
    package mutating func rename(to title: String) {
        let trimmed = title.trimmed
        guard !trimmed.isEmpty else { return }
        self.title = trimmed
        titleRevision = UUID()
    }

    // The first thing the user asked makes a better title than "New session". Pasted
    // terminal output can carry long runs of spaces and tabs, which would spend the whole
    // title on blanks, so runs collapse to one space before it is cut to length.
    package mutating func retitleIfNeeded(from message: ChatMessage) {
        guard title == "New session", titleRevision == nil else { return }
        let line = message.text.trimmed.split(separator: "\n").first.map(String.init) ?? ""
        let words = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else {
            if let named = Self.attachmentTitle(message.attachments ?? []) { title = named }
            return
        }
        title = words.count > 48 ? String(words.prefix(48)) + "…" : words
    }

    // A prompt sent with files and no words at all still has something to be called. The
    // file names say it, except for a paste, which the app writes to disk under a name of
    // its own that means nothing to anyone.
    private static func attachmentTitle(_ paths: [String]) -> String? {
        guard let only = paths.first else { return nil }
        guard paths.count == 1 else { return "\(paths.count) attachments" }
        let name = (only as NSString).lastPathComponent
        if name.hasPrefix("pasted-text-") { return "Pasted text" }
        if name.hasPrefix("pasted-") || name.hasPrefix("selection-") { return "Pasted image" }
        return name
    }

    // The transcript is read and written on its own, so it is not part of what a session
    // encodes to. It is still decoded: a file written before the split holds every
    // conversation inline, and that is what the store moves out on the first launch.
    private enum CodingKeys: String, CodingKey {
        case id, projectID, title, titleRevision, isPinned, isMarkedUnread, cleanupDeferredUntil
        case importedAt
        case isTroubleshooting
        case troubleshootEnvironment, troubleshootTimeWindow
        case troubleshootBrief, troubleshootHandedOffAt
        case agent, agentSwitches, mode, designPhase
        case designRevisions, approvedDesignRevisionID, sourceDesignSessionID
        case handedOffDesignRevisionID, designSourceSessionID
        case claudeSessionID, codexSessionID, copilotSessionID, kiroSessionID, opencodeSessionID, createdAt
        case importedOrigin, knownAgentSessionIDs
        case worktreePath, worktreeBranch
        case workspaceID, sessionProjects, grantedDirectories, dismissedReachProjectIDs
        case dismissedReachRepositories
        case settings, designAmbitionRan, usage, agentAvatarName
        // `pullRequest` is only read: a file written when a session could hold one
        // pull request keeps it under that key.
        case pullRequest, pullRequests, taskValues, isScheduledRun, recap, summary
        case sidebarPlacement
    }

    package init(id: UUID = UUID(), projectID: UUID, agent: AgentKind = .claudeCode) {
        self.id = id
        self.projectID = projectID
        self.agent = agent
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        projectID = try container.decode(UUID.self, forKey: .projectID)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "New session"
        titleRevision = try container.decodeIfPresent(UUID.self, forKey: .titleRevision)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isMarkedUnread = try container.decodeIfPresent(Bool.self, forKey: .isMarkedUnread)
            ?? false
        cleanupDeferredUntil = try container.decodeIfPresent(Date.self,
                                                             forKey: .cleanupDeferredUntil)
        importedAt = try container.decodeIfPresent(Date.self, forKey: .importedAt)
        isTroubleshooting = try container.decodeIfPresent(Bool.self, forKey: .isTroubleshooting)
            ?? false
        troubleshootEnvironment = try container.decodeIfPresent(
            String.self, forKey: .troubleshootEnvironment)
        troubleshootTimeWindow = try container.decodeIfPresent(
            String.self, forKey: .troubleshootTimeWindow)
        troubleshootBrief = try container.decodeIfPresent(
            TroubleshootSentBrief.self, forKey: .troubleshootBrief)
        troubleshootHandedOffAt = try container.decodeIfPresent(
            Date.self, forKey: .troubleshootHandedOffAt)
        designSourceSessionID = try container.decodeIfPresent(
            UUID.self, forKey: .designSourceSessionID)
        mode = try container.decodeIfPresent(SessionMode.self, forKey: .mode)
            ?? (designSourceSessionID == nil ? .chat : .design)
        designPhase = try container.decodeIfPresent(DesignPhase.self, forKey: .designPhase)
            ?? (mode == .design ? .designing : nil)
        designRevisions = try container.decodeIfPresent(
            [DesignRevision].self, forKey: .designRevisions) ?? []
        approvedDesignRevisionID = try container.decodeIfPresent(
            UUID.self, forKey: .approvedDesignRevisionID)
        sourceDesignSessionID = try container.decodeIfPresent(
            UUID.self, forKey: .sourceDesignSessionID)
        handedOffDesignRevisionID = try container.decodeIfPresent(
            UUID.self, forKey: .handedOffDesignRevisionID)
        claudeSessionID = try container.decodeIfPresent(String.self, forKey: .claudeSessionID)
        codexSessionID = try container.decodeIfPresent(String.self, forKey: .codexSessionID)
        copilotSessionID = try container.decodeIfPresent(String.self, forKey: .copilotSessionID)
        kiroSessionID = try container.decodeIfPresent(String.self, forKey: .kiroSessionID)
        opencodeSessionID = try container.decodeIfPresent(String.self, forKey: .opencodeSessionID)
        importedOrigin = try container.decodeIfPresent(ImportedSessionOrigin.self, forKey: .importedOrigin)
        knownAgentSessionIDs = try container.decodeIfPresent(Set<String>.self, forKey: .knownAgentSessionIDs)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        worktreePath = try container.decodeIfPresent(String.self, forKey: .worktreePath)
        worktreeBranch = try container.decodeIfPresent(String.self, forKey: .worktreeBranch)
        workspaceID = try container.decodeIfPresent(UUID.self, forKey: .workspaceID)
        sessionProjects = try container.decodeIfPresent([SessionProject].self, forKey: .sessionProjects)
        grantedDirectories = try container.decodeIfPresent(
            [String].self, forKey: .grantedDirectories) ?? []
        dismissedReachProjectIDs = try container.decodeIfPresent(
            Set<UUID>.self, forKey: .dismissedReachProjectIDs) ?? []
        dismissedReachRepositories = try container.decodeIfPresent(
            Set<String>.self, forKey: .dismissedReachRepositories) ?? []
        settings = try container.decodeIfPresent(SessionSettings.self, forKey: .settings)
        designAmbitionRan = try container.decodeIfPresent(String.self, forKey: .designAmbitionRan)
        usage = try container.decodeIfPresent(SessionUsage.self, forKey: .usage)
        agentAvatarName = try container.decodeIfPresent(String.self, forKey: .agentAvatarName)
        pullRequests = try container.decodeIfPresent([PullRequest].self, forKey: .pullRequests)
            ?? (try container.decodeIfPresent(PullRequest.self, forKey: .pullRequest)).map { [$0] }
            ?? []
        taskValues = try container.decodeIfPresent([String: String].self, forKey: .taskValues)
        isScheduledRun = try container.decodeIfPresent(Bool.self, forKey: .isScheduledRun)
            ?? false
        recap = try container.decodeIfPresent(SessionRecap.self, forKey: .recap)
        summary = try container.decodeIfPresent(SessionSummary.self, forKey: .summary) ?? SessionSummary()
        sidebarPlacement = try container.decodeIfPresent(SidebarPlacement.self,
                                                         forKey: .sidebarPlacement)
        agentSwitches = try container.decodeIfPresent([AgentSwitchRecord].self,
                                                      forKey: .agentSwitches) ?? []
        agent = try container.decodeIfPresent(AgentKind.self, forKey: .agent)
            ?? Self.inferredAgent(claudeSessionID: claudeSessionID,
                                  codexSessionID: codexSessionID,
                                  copilotSessionID: copilotSessionID,
                                  settings: settings,
                                  usage: usage)
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(projectID, forKey: .projectID)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(titleRevision, forKey: .titleRevision)
        try container.encode(isPinned, forKey: .isPinned)
        if isMarkedUnread { try container.encode(isMarkedUnread, forKey: .isMarkedUnread) }
        try container.encodeIfPresent(cleanupDeferredUntil, forKey: .cleanupDeferredUntil)
        try container.encodeIfPresent(importedAt, forKey: .importedAt)
        try container.encode(isTroubleshooting, forKey: .isTroubleshooting)
        try container.encodeIfPresent(troubleshootEnvironment, forKey: .troubleshootEnvironment)
        try container.encodeIfPresent(troubleshootTimeWindow, forKey: .troubleshootTimeWindow)
        try container.encodeIfPresent(troubleshootBrief, forKey: .troubleshootBrief)
        try container.encodeIfPresent(troubleshootHandedOffAt, forKey: .troubleshootHandedOffAt)
        try container.encode(agent, forKey: .agent)
        if !agentSwitches.isEmpty { try container.encode(agentSwitches, forKey: .agentSwitches) }
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(designPhase, forKey: .designPhase)
        if !designRevisions.isEmpty {
            try container.encode(designRevisions, forKey: .designRevisions)
        }
        try container.encodeIfPresent(approvedDesignRevisionID,
                                      forKey: .approvedDesignRevisionID)
        try container.encodeIfPresent(sourceDesignSessionID, forKey: .sourceDesignSessionID)
        try container.encodeIfPresent(handedOffDesignRevisionID,
                                      forKey: .handedOffDesignRevisionID)
        try container.encodeIfPresent(designSourceSessionID, forKey: .designSourceSessionID)
        try container.encodeIfPresent(claudeSessionID, forKey: .claudeSessionID)
        try container.encodeIfPresent(codexSessionID, forKey: .codexSessionID)
        try container.encodeIfPresent(copilotSessionID, forKey: .copilotSessionID)
        try container.encodeIfPresent(kiroSessionID, forKey: .kiroSessionID)
        try container.encodeIfPresent(opencodeSessionID, forKey: .opencodeSessionID)
        try container.encodeIfPresent(importedOrigin, forKey: .importedOrigin)
        try container.encodeIfPresent(knownAgentSessionIDs, forKey: .knownAgentSessionIDs)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(worktreePath, forKey: .worktreePath)
        try container.encodeIfPresent(worktreeBranch, forKey: .worktreeBranch)
        try container.encodeIfPresent(workspaceID, forKey: .workspaceID)
        try container.encodeIfPresent(sessionProjects, forKey: .sessionProjects)
        if !grantedDirectories.isEmpty {
            try container.encode(grantedDirectories, forKey: .grantedDirectories)
        }
        if !dismissedReachProjectIDs.isEmpty {
            try container.encode(dismissedReachProjectIDs, forKey: .dismissedReachProjectIDs)
        }
        if !dismissedReachRepositories.isEmpty {
            try container.encode(dismissedReachRepositories, forKey: .dismissedReachRepositories)
        }
        try container.encodeIfPresent(settings, forKey: .settings)
        try container.encodeIfPresent(designAmbitionRan, forKey: .designAmbitionRan)
        try container.encodeIfPresent(usage, forKey: .usage)
        try container.encodeIfPresent(agentAvatarName, forKey: .agentAvatarName)
        if !pullRequests.isEmpty {
            try container.encode(pullRequests, forKey: .pullRequests)
        }
        try container.encodeIfPresent(taskValues, forKey: .taskValues)
        if isScheduledRun { try container.encode(isScheduledRun, forKey: .isScheduledRun) }
        try container.encodeIfPresent(recap, forKey: .recap)
        try container.encode(summary, forKey: .summary)
        try container.encodeIfPresent(sidebarPlacement, forKey: .sidebarPlacement)
    }

    // Old sessions did not save their agent. Usage is the strongest signal for mixed
    // histories, followed by a model choice and then the one resume id on the record.
    private static func inferredAgent(claudeSessionID: String?, codexSessionID: String?,
                                      copilotSessionID: String?,
                                      settings: SessionSettings?, usage: SessionUsage?) -> AgentKind {
        if let latest = usage?.latestAgent { return latest }
        if copilotSessionID != nil, claudeSessionID == nil, codexSessionID == nil { return .copilot }
        if let inferred = ModelChoice.inferredAgent(of: settings?.model) { return inferred }
        if codexSessionID != nil, claudeSessionID == nil { return .codex }
        return .claudeCode
    }
}

extension [ChatMessage] {
    // The shell command behind a running task. A task is reported by its description,
    // which says what the call was for rather than what it runs, so a wait that can never
    // end reads exactly like a wait on a build until the command itself is on screen.
    // The id is the sure way back to the call, but it only arrives when the CLI sends one
    // with the task. The description is the fallback: a task is named after the very line
    // the call was given, so the newest shell call carrying that line is the one meant.
    package func shellCommand(for task: BackgroundTask) -> String? {
        if let command = task.command, !command.isBlank { return command }
        if let toolUseID = task.toolUseID,
           let command = shellCommand(matching: { $0.id == toolUseID }) {
            return command
        }
        guard let description = task.description?.trimmed, !description.isEmpty else { return nil }
        return shellCommand(matching: {
            ToolPresentation.shellDescription(in: $0.input)?.trimmed == description
        })
    }

    // The file a background task's output goes to. Claude Code names it in its answer to
    // the call that started the task, and names the file after the task. The other CLIs
    // do not write one.
    package func outputFile(for task: BackgroundTask) -> URL? {
        let name = "/tasks/\(task.id).output"
        for message in reversed() {
            for tool in message.tools.reversed() {
                guard let result = tool.result, let end = result.range(of: name) else { continue }
                let token = result[..<end.upperBound].split(whereSeparator: \.isWhitespace).last ?? ""
                guard let root = token.firstIndex(of: "/") else { continue }
                return URL(fileURLWithPath: String(token[root...]))
            }
        }
        return nil
    }

    private func shellCommand(matching isWanted: (ToolUse) -> Bool) -> String? {
        for message in reversed() {
            guard let tool = message.tools.last(where: isWanted),
                  let command = ToolPresentation.shellCommand(in: tool.input),
                  !command.isBlank else { continue }
            // A command written over several lines would push the buttons off the card.
            return command.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        return nil
    }
}
