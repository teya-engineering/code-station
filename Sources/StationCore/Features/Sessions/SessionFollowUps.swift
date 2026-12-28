import Foundation

// What the runner does once a turn has ended: suggest the next prompt, recap the
// conversation and name the session.
extension SessionRunner {
    // Claude Code predicts the next prompt as part of the turn and says so on its stream,
    // which costs nothing on top. The others have to be asked, so they are asked in a run
    // of their own that never touches the session's conversation.
    package func requestPromptSuggestion(_ sessionID: UUID) {
        // One ask per turn. The record is cleared when the next turn starts, so this is
        // also what stops a recap finishing afterwards from asking all over again.
        // A swarm's turn that ends while its team works is a step, not a stop: the person
        // has nothing to answer yet, and the coordinator speaks again when a member reports.
        guard promptSuggestionsEnabled(), !isBeingRemoved(sessionID),
              !swarmTurnEndsQuietly(sessionID, failed: false),
              suggestionRequests[sessionID] == nil,
              let session = store.session(sessionID), !session.agent.predictsPrompts,
              let path = catalog.executable(for: session.agent), !state(sessionID).isBusy else { return }

        let transcript = store.transcript(of: sessionID)
        guard let reply = transcript.last(where: { $0.role == .assistant && !$0.text.isBlank }),
              let asked = transcript.last(where: { $0.role == .user && !$0.text.isBlank })
        else { return }
        guard let directory = store.workingDirectories(for: session).first else { return }

        let token = UUID()
        suggestionRequests[sessionID] = token
        let agent = session.agent
        let model = ModelChoice.valid(session.settings?.model, for: agent,
                                      discovered: catalog.discoveredModels[agent])
        let searchPath = ProcessManager.searchPath
        let prompt = PromptSuggestion.conversationTail(lastPrompt: asked.text,
                                                       lastReply: reply.text)
        SessionLog.note("asking \(agent.command) for a prompt suggestion", session: sessionID)
        Task { [weak self] in
            let suggestion = await PromptSuggestion.read(
                agent: agent, at: path, searchPath: searchPath,
                workingDirectory: directory, prompt: prompt, model: model)
            SessionLog.note(suggestion == nil ? "no prompt suggestion returned"
                            : "prompt suggestion received", session: sessionID)
            guard let self, self.suggestionRequests[sessionID] == token,
                  let suggestion, self.promptSuggestionsEnabled() else { return }
            self.acceptSuggestion(suggestion, for: sessionID)
        }
    }

    // MARK: - Recapping the conversation

    // Claude Code has a local recap command. Codex compaction is opaque and cannot be
    // shown to a person, so it receives the same focused summary request used when the
    // Claude Code command is missing or unavailable.
    package nonisolated static let recapPrompt = """
    Do not use tools or change files. Write a short, easy-to-read recap of this conversation. Use simple English and at most 35 words. Include only the main goal, the result or blocker, and the next step when one is needed. Leave out background, minor details, and commentary. Use no markdown. Return only the recap.
    """

    package func isRecapping(_ sessionID: UUID) -> Bool { hasSummary(sessionID) }

    package func canRecap(_ sessionID: UUID) -> Bool {
        guard let session = store.session(sessionID), session.hasAgentConversation,
              !state(sessionID).isBusy, !isBeingRemoved(sessionID) else { return false }
        return !isRecapping(sessionID)
    }

    @discardableResult
    package func recap(_ sessionID: UUID) -> Bool {
        guard canRecap(sessionID), let session = store.session(sessionID) else {
            return false
        }
        let restingState: SummaryRestingState = if case .failed(let message) = state(sessionID) {
            .failed(message)
        } else {
            .idle
        }
        let mode: SummaryMode = session.agent == .claudeCode ? .claudeRecap : .promptRecap
        let prompt = mode == .claudeRecap ? "/recap" : Self.recapPrompt
        enqueueSummary(QueuedPrompt(
            text: prompt,
            attachments: [],
            customInstructions: nil,
            isAppCommand: true,
            summary: SummaryAttempt(mode: mode, restingState: restingState)),
                              sessionID: sessionID)
        SessionLog.note("generating session recap", session: sessionID)
        return true
    }

    package func requestAutomaticRecap(_ sessionID: UUID, unseen: Bool) {
        guard unseen, automaticRecapsEnabled() else { return }
        _ = recap(sessionID)
    }

    // MARK: - Session titles

    package func titleConversationID(_ sessionID: UUID) -> UUID {
        guard store.session(sessionID)?.isImplementingDesign != true else { return sessionID }
        return store.designConversation(for: sessionID)?.id ?? sessionID
    }

    package func isGeneratingTitle(_ sessionID: UUID) -> Bool {
        titleRuns[titleConversationID(sessionID)] != nil
    }

    package func canRegenerateTitle(_ sessionID: UUID) -> Bool {
        let conversationID = titleConversationID(sessionID)
        guard let session = store.session(conversationID),
              session.agentSessionID(for: session.agent)?.isEmpty == false,
              !isBeingRemoved(sessionID), !isBeingRemoved(conversationID) else { return false }
        return !isGeneratingTitle(sessionID)
    }

    @discardableResult
    package func regenerateTitle(_ sessionID: UUID) -> Bool {
        guard canRegenerateTitle(sessionID) else { return false }
        return startTitle(conversationID: titleConversationID(sessionID), askedFor: true)
    }

    package func requestAutomaticTitle(isFirstTurn: Bool, sessionID: UUID) {
        guard isFirstTurn, automaticTitlesEnabled(),
              let session = store.session(store.userFacingSessionID(for: sessionID)),
              session.titleRevision == nil,
              let conversation = store.session(sessionID),
              conversation.agentSessionID(for: conversation.agent)?.isEmpty == false,
              !isBeingRemoved(session.id), !isBeingRemoved(sessionID),
              titleRuns[sessionID] == nil else { return }
        startTitle(conversationID: sessionID, askedFor: false)
    }

    @discardableResult
    private func startTitle(conversationID: UUID, askedFor: Bool) -> Bool {
        guard let conversation = store.session(conversationID),
              let session = store.session(store.userFacingSessionID(for: conversationID)) else {
            return false
        }
        let agent = conversation.agent
        guard let executable = catalog.executable(for: agent) else {
            if askedFor {
                titleFailure = TitleFailure(sessionTitle: session.title,
                                            reason: "\(agent.title) is not installed.")
            }
            return false
        }
        let named = SessionTitleRequest(session)
        let request = SessionTitle.Request(
            agent: agent, executable: executable, searchPath: ProcessManager.searchPath,
            directories: store.workingDirectories(for: conversation),
            conversationID: agent == .claudeCode ? conversation.agentSessionID(for: agent) : nil,
            chat: SessionTitle.chat(store.transcript(of: conversationID)),
            model: PromptSuggestion.quickModel(for: agent)
                ?? ModelChoice.valid(conversation.settings?.model, for: agent,
                                     discovered: catalog.discoveredModels[agent]))
        let token = UUID()
        titleRuns[conversationID] = token
        SessionLog.note("generating session title", session: conversationID)
        let generate = generateTitle
        Task { [weak self] in
            let outcome = await generate(request)
            guard let self, self.titleRuns[conversationID] == token else { return }
            self.titleRuns[conversationID] = nil
            self.finishTitle(outcome, request: named, agent: agent, askedFor: askedFor,
                             conversationID: conversationID)
        }
        return true
    }

    private func finishTitle(_ outcome: Result<String, SecondOpinion.Failure>,
                             request: SessionTitleRequest, agent: AgentKind, askedFor: Bool,
                             conversationID: UUID) {
        switch outcome {
        case .success(let raw):
            if let title = SessionTitle.cleaned(raw) {
                store.setGeneratedTitle(title, for: request)
                SessionLog.note("session title finished", session: conversationID)
                return
            }
            SessionLog.note("session title rejected words=\(raw.split(whereSeparator: \.isWhitespace).count) chars=\(raw.count)",
                            session: conversationID)
            guard askedFor else { return }
            let reason = if raw.isBlank {
                "\(agent.title) did not send a title back."
            } else if raw.count > SessionTitle.maximumLength {
                "\(agent.title)'s answer was too long to use as a title."
            } else {
                "\(agent.title) did not send back a usable title."
            }
            titleFailure = TitleFailure(sessionTitle: request.originalTitle, reason: reason)
        case .failure(let failure):
            SessionLog.note("session title failed", session: conversationID)
            guard askedFor else { return }
            titleFailure = TitleFailure(sessionTitle: request.originalTitle,
                                        reason: Self.dialogExcerpt(failure.message))
        }
    }
}
