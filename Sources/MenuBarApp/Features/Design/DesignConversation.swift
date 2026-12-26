import AppKit
import SwiftUI
import StationCore

// A message the transcript is asked to bring into view and ring once, such as a reply a
// card quoted. `count` changes with each ask, so the same message can be asked for again.
struct TranscriptJump: Equatable {
    let messageID: UUID
    let count: Int
}

// History and the composer share one floating surface over a design or a running app.
struct DesignConversation: View {
    @Environment(AppSettings.self) private var appSettings
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(Dictation.self) private var dictation: Dictation?
    @Environment(\.textScale) private var textScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: ChatSession
    let size: CGSize
    @Binding var conversationExpanded: Bool
    @Binding var conversationMinimized: Bool
    @Binding var composerFocused: Bool
    // When a prompt last left this composer, so the bubble it becomes can lift into place.
    @Binding var promptSentAt: Date?
    let designEmpty: Bool
    let selectionEnabled: Bool
    let placeholder: String
    let showsDesignAmbition: Bool
    var openPreview: ((URL) -> Bool)? = nil
    // Nil for a design, as openPreview is: SwiftUI cannot compare closures, so it would
    // draw a design's panel again on every update.
    var openChange: (@MainActor (String) -> Void)? = nil
    var runInShell: (@MainActor (String) -> Void)? = nil
    var showInExplorer: ((URL) -> Bool)? = nil
    // What the small tab says while no turn runs, when the place the panel floats over
    // has more to tell than that the work is done. Nil keeps the plain line.
    var restingLine: FloatingConversationLayout.RestingLine? = nil
    // The words the small tab walks through while a turn runs, in place of the bot's own,
    // for a place with a trade of its own to name, such as a designer's desk.
    var workingWords: [String]? = nil
    var jump: TranscriptJump? = nil

    @State private var minimizedWidth: CGFloat = 0
    // The jump that has been made, so one is never made twice, and the message it rings.
    @State private var jumped: Int?
    @State private var ringed: TranscriptJump?
    @State private var hasOpenedConversation = false
    @State private var transcriptAtBottom = true
    @State private var transcriptPosition = ScrollPosition(edge: .bottom)
    @State private var transcriptWindow = TranscriptWindow()
    @State private var transcriptOffset: CGFloat = 0
    @State private var expandedTranscriptOffset: CGFloat?
    @State private var transcriptHeight: CGFloat = .infinity
    @State private var waitNoticeDismissed = false
    @State private var fileDragOver = false

    private var sessionID: UUID { session.id }

    var body: some View {
        floatingConversation(session, size: size)
    }

    private var latestPromptID: UUID? {
        store.messages(of: sessionID).last(where: { $0.role == .user })?.id
    }

    // MARK: - Conversation

    private func floatingConversation(_ session: ChatSession, size: CGSize) -> some View {
        let needsYou = runner.question(sessionID) != nil || runner.waitIsStale(sessionID)
            || hasTurnEndAction(runner.state(sessionID))
        let tone = conversationTone(needsYou: needsYou)
        return FloatingConversation(workspace: size,
                                    expanded: $conversationExpanded,
                                    minimized: $conversationMinimized,
                                    composerFocused: $composerFocused,
                                    transcriptHeight: transcriptHeight,
                                    tabWidth: minimizedWidth,
                                    tabValue: FloatingConversationLayout.minimizedAccessibilityValue(
                                        tone, resting: restingLine),
                                    resizes: !designEmpty,
                                    dismisses: dictation?.isListening(sessionID) != true,
                                    // While picking elements, a press on the canvas is a pick
                                    // headed for the composer, so the panel stays open.
                                    pressOutsideMinimizes: !selectionEnabled) { width in
            transcript(session, width: width)
        } footer: {
            VStack(spacing: 0) {
                turnNotices(session)
                designComposer(session)
                SessionRunSettingsControls(sessionID: sessionID, wraps: true,
                                           showsDesignAmbition: showsDesignAmbition)
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, Space.lg)
            }
        } tab: {
            minimizedConversation(session, tone: tone)
        }
        // Off while the panel is put away, so a file dropped on the canvas behind it is not
        // taken by a chat that is not on screen.
        .fileDrop(enabled: !conversationMinimized && !composerBlocked(session),
                  isTargeted: $fileDragOver) { dropped in
            runner.composer.attach(dropped, to: sessionID)
            composerFocused = true
        }
        // The minimized tab hugs its working word, which changes on its own every few
        // seconds, so its width follows the word without any motion.
    }

    private func conversationTone(needsYou: Bool) -> SessionTone {
        needsYou ? .needsYou
            : runner.waitingSince(sessionID) != nil ? .waiting
            : runner.state(sessionID).isBusy ? .running : .idle
    }

    // The tab shows the session's bot, so it is clear who is in the conversation. While
    // the session is alive the bot is ringed in the state colour, and it breathes while a
    // turn is being worked on, the way its avatar does in the sidebar.
    private func minimizedConversation(_ session: ChatSession, tone: SessionTone) -> some View {
        let bot = AgentAvatarSelection.avatar(named: session.agentAvatarName, from: appSettings.agentAvatars)
        let resting = FloatingConversationLayout.resting(restingLine, for: tone)
        return HStack(spacing: Space.lg) {
            Breathing(active: tone == .running) {
                AgentAvatarView(image: bot.displayImage(for: sessionID), size: FloatingConversationLayout.tabHead)
            }
            .overlay(Circle().stroke(resting?.ring ?? (tone == .idle ? Color.clear : tone.colour),
                                     lineWidth: FloatingConversationLayout.tabRing)
                .padding(-FloatingConversationLayout.tabRingGap))
            .accessibilityHidden(true)
            MinimizedConversationLine(tone: tone, resting: resting, personality: bot.personality,
                                      spinnerVerbs: runner.spinnerVerbs(sessionID),
                                      workingWords: workingWords,
                                      waitingSince: runner.waitingSince(sessionID)) { lineWidth in
                minimizedWidth = FloatingConversationLayout.tabWidth(line: lineWidth)
            }
        }
    }

    private func transcript(_ session: ChatSession, width: CGFloat) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let bubble = appSettings.userMessageStyle(for: session, in: store)
        let messages = transcriptWindow.visibleMessages(in: store.messages(of: session.id))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if messages.isEmpty, showsDesignAmbition {
                        TypingSketch(characters: runner.composer.draft(sessionID).text.count)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, Space.md)
                        VStack(alignment: .leading, spacing: Space.sm) {
                            Text("What would you like to design?")
                                .font(Typography.body.weight(.medium))
                            Text("Describe a screen, or drag a reference into the prompt to get started.")
                                .font(Typography.detail)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if messages.startIndex > 0 {
                        LoadEarlierMessages {
                            transcriptAtBottom = false
                            transcriptWindow.loadEarlier(in: store.messages(of: session.id))
                            guard let earliestID = transcriptWindow
                                .visibleMessages(in: store.messages(of: session.id)).first?.id else { return }
                            Task {
                                await Task.yield()
                                proxy.scrollTo(earliestID, anchor: .top)
                            }
                        }
                    }
                    ForEach(messages) { message in
                        MessageView(message: message,
                                    projectPath: projectPath,
                                    textScale: textScale,
                                    openChange: openChange ?? { _ in },
                                    runInShell: runInShell ?? { _ in },
                                    showInExplorer: showInExplorer ?? { _ in false },
                                    openPreview: openPreview ?? { _ in false },
                                    availableWidth: width - 28,
                                    arriving: message.isArriving(sentAt: promptSentAt),
                                    bubble: bubble,
                                    timestamps: appSettings.transcriptTimestamps,
                                    showsFileReferences: !(runner.state(sessionID).isBusy && message.id == messages.last?.id))
                            .equatable()
                            .environment(\.runningAgents, runner.runningAgents(sessionID))
                            .environment(\.previewsLocalServers, openPreview != nil)
                            .environment(\.activeTranscriptTools, runner.runningTools(sessionID))
                            .jumpRing(ringed?.messageID == message.id ? ringed?.count : nil,
                                      cornerRadius: Radius.control)
                    }

                    if !runner.state(sessionID).isBusy,
                       let ending = runner.lastTurnEnding(sessionID),
                       let receipt = TurnReceipt(lastTurnIn: store.messages(of: session.id),
                                                 projectPath: projectPath) {
                        TurnSeal(ending: ending, receipt: receipt, arriving: ending.isFresh())
                            .id(ending.ended)
                            .transition(.fadeIn)
                    }

                    if runner.state(sessionID).isBusy, runner.question(sessionID) == nil {
                        designStatus(session)
                    }

                    Color.clear.frame(height: 1).id("design-transcript-bottom")
                }
                .padding(Space.lg)
                .background {
                    TranscriptScrollObserver(pinnedToBottom: transcriptAtBottom) { isAtBottom in
                        transcriptAtBottom = isAtBottom
                    }
                }
                .modifier(SentPromptCommands(agent: session.agent,
                                             workingDirectories: store.workingDirectories(for: session),
                                             latestPromptID: latestPromptID))
            }
            .defaultScrollAnchor(.bottom)
            .scrollPosition($transcriptPosition)
            // The panel can appear before the conversation has been read from disk.
            .onChange(of: messages.isEmpty ? nil : session.id, initial: true) {
                transcriptWindow.reset()
                transcriptWindow.settle(in: store.messages(of: session.id))
            }
            .onChange(of: conversationExpanded) { _, expanded in
                if expanded {
                    if !hasOpenedConversation {
                        proxy.scrollTo("design-transcript-bottom", anchor: .bottom)
                    }
                    hasOpenedConversation = true
                } else {
                    expandedTranscriptOffset = transcriptOffset
                }
            }
            .task(id: conversationExpanded) {
                guard conversationExpanded, let offset = expandedTranscriptOffset else { return }
                // Restore after the width transition has finished reflowing message text.
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(280)) }
                guard !Task.isCancelled else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { transcriptPosition.scrollTo(y: offset) }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                transcriptOffset = offset
            }
            // Only a person scrolling unpins the transcript. Growth alone also leaves the
            // end out of view for a moment, and reading that as "scrolled up" stopped the
            // transcript following the reply to a prompt just sent.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, height in
                transcriptHeight = height
                if transcriptAtBottom {
                    Task { proxy.scrollTo("design-transcript-bottom", anchor: .bottom) }
                }
            }
            // The panel grows with its content and the composer shrinks once a prompt is
            // sent, so the viewport changes height under a transcript that keeps its offset.
            .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, _ in
                if transcriptAtBottom {
                    Task { proxy.scrollTo("design-transcript-bottom", anchor: .bottom) }
                }
            }
            .onChange(of: transcriptShape(session)) {
                if transcriptAtBottom {
                    Task { proxy.scrollTo("design-transcript-bottom", anchor: .bottom) }
                }
            }
            // Waits for the panel to open, so the scroll lands on text that has been laid
            // out at the panel's width.
            .task(id: jump) {
                guard let jump, jump.count != jumped else { return }
                jumped = jump.count
                transcriptAtBottom = false
                if !reduceMotion { try? await Task.sleep(for: .seconds(Motion.controlDuration)) }
                guard !Task.isCancelled else { return }
                proxy.scrollTo(jump.messageID, anchor: .top)
                ringed = jump
                try? await Task.sleep(for: .seconds(Motion.jumpHold + Motion.washDuration + Motion.revealDuration))
                guard !Task.isCancelled else { return }
                ringed = nil
            }
            // A new prompt always goes to the end, even when the user had scrolled back
            // or the composer growing while they typed pushed the end out of view. The
            // scroll waits a turn so the new message is laid out before it runs.
            .onChange(of: latestPromptID) {
                transcriptAtBottom = true
                Task { proxy.scrollTo("design-transcript-bottom", anchor: .bottom) }
            }
        }
    }

    // The same row the chat shows while a turn runs, so the bot speaks here with its own
    // working words. A held-open turn names the task keeping it open instead.
    private func designStatus(_ session: ChatSession) -> some View {
        WorkingRow(since: runner.lastActivity(sessionID) ?? Date(),
                   sessionID: sessionID,
                   avatarName: session.agentAvatarName,
                   agentTitle: session.agent.title,
                   spinnerVerbs: runner.spinnerVerbs(sessionID),
                   completionActivity: runner.completionActivity(sessionID),
                   tasks: runner.backgroundTasks(sessionID),
                   waitingSince: runner.waitingSince(sessionID))
            .transition(.fadeIn)
    }

    private struct TranscriptShape: Equatable {
        var messages: Int
        var characters: Int
        var tools: Int
        var question: String?
        var state: SessionState
    }

    private func transcriptShape(_ session: ChatSession) -> TranscriptShape {
        TranscriptShape(messages: store.messages(of: session.id).count,
                        characters: store.messages(of: session.id).last?.text.count ?? 0,
                        tools: store.messages(of: session.id).last?.tools.count ?? 0,
                        question: runner.question(sessionID)?.id,
                        state: runner.state(sessionID))
    }

    // MARK: - Composer

    private func composerBlocked(_ session: ChatSession) -> Bool {
        !FileManager.default.fileExists(atPath: store.workingDirectory(for: session) ?? "")
            || !runner.catalog.isAvailable(session.agent)
    }

    private func designComposer(_ session: ChatSession) -> some View {
        let blocked = composerBlocked(session)
        return Composer(sessionID: sessionID,
                        agent: session.agent,
                        blocked: blocked,
                        isFocused: $composerFocused,
                        placeholder: placeholder,
                        inset: 14,
                        minimumLines: 3,
                        buttonAlignment: .center,
                        onOversizedPaste: attachPastedText,
                        onRecallUp: { runner.recallEarlier(sessionID) },
                        onRecallDown: { runner.recallLater(sessionID) },
                        onSend: { promptSentAt = .now },
                        dictates: !conversationMinimized,
                        fileDragOver: fileDragOver,
                        above: {
                            // The panel shares its height with the transcript, so about
                            // three rows show and the rest scroll.
                            SessionQueueStrip(sessionID: sessionID, busy: runner.state(sessionID).isBusy,
                                              blocked: blocked, maxListHeight: 162) { composerFocused = true }
                        },
                        accessory: {
                            SessionBotPicker(avatars: appSettings.agentAvatars,
                                             selectedName: botSelection,
                                             sessionID: sessionID,
                                             size: 22)
                        })
                        .motion(Motion.reveal, value: runner.queued(sessionID).isEmpty)
    }

    private var botSelection: Binding<String> {
        Binding(
            get: {
                AgentAvatarSelection.resolvedName(
                    store.session(sessionID)?.agentAvatarName,
                    availableNames: appSettings.agentAvatars.map { $0.url.lastPathComponent })
            },
            set: { store.setAgentAvatarName($0, for: sessionID) })
    }

    private func attachPastedText(_ text: String) {
        guard let attachment = Attachments.fromPastedText(text) else { return }
        runner.composer.attach([attachment], to: sessionID)
        composerFocused = true
    }

    // Questions from the agent, a held-open turn and a failed one all sit right above
    // the composer, where the answer gets typed.
    @ViewBuilder
    private func turnNotices(_ session: ChatSession) -> some View {
        let state = runner.state(sessionID)
        let projectPath = store.workingDirectory(for: session) ?? ""
        let question = runner.question(sessionID)
        // A dismissed notice comes back if the wait runs past its next deadline, since the
        // row is asking for someone again and this card holds the only answers.
        let waiting = state == .waiting && (!waitNoticeDismissed || runner.waitIsStale(sessionID))
            ? runner.waitingSince(sessionID) : nil
        VStack(alignment: .leading, spacing: Space.md) {
            if let request = question {
                PermissionCard(request: request,
                               workingDirectories: store.workingDirectories(for: session),
                               projectPath: projectPath) { answer in
                    runner.answer(request, with: answer,
                                  sessionID: sessionID)
                }
                .id(request.id)
            }

            if let waitingSince = waiting {
                WaitingNotice(since: waitingSince,
                              tasks: runner.backgroundTasks(sessionID),
                              quietSince: runner.waitQuietSince(sessionID),
                              onLeftoverWakeup: runner.waitIsOnLeftoverWakeup(sessionID),
                              agentTitle: session.agent.title,
                              command: { store.messages(of: session.id).shellCommand(for: $0) },
                              onKeepWaiting: {
                                  waitNoticeDismissed = true
                                  runner.keepWaiting(sessionID)
                              },
                              onEnd: { runner.endWait(sessionID) })
            }

            TurnEndActions(sessionID: sessionID, agent: session.agent, state: state)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, question != nil || waiting != nil || hasTurnEndAction(state) ? 10 : 0)
        // A dismissed notice is dismissed for that wait only: the next one is a new turn
        // parked on new tasks, and it has its own case to make.
        .onChange(of: state) { _, state in
            if state != .waiting { waitNoticeDismissed = false }
        }
    }

    private func hasTurnEndAction(_ state: SessionState) -> Bool {
        if case .failed = state { return true }
        return runner.canContinueAfterStop(sessionID)
    }
}

// The one line on the minimized tab. A running turn walks the bot's working words, the way
// the row in the transcript does, and a wait counts itself up, so the tab keeps moving
// while nothing arrives to redraw it.
private struct MinimizedConversationLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let tone: SessionTone
    // The caller's line for a conversation at rest, already checked against the tone.
    let resting: FloatingConversationLayout.RestingLine?
    let personality: AgentPersonality
    let spinnerVerbs: ClaudeSpinnerVerbs?
    var workingWords: [String]? = nil
    let waitingSince: Date?
    let measured: (CGFloat) -> Void

    @State private var words = WorkingWords()
    @State private var started = Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let word = words.word(after: context.date.timeIntervalSince(started))
            let line = FloatingConversationLayout.minimizedLine(
                tone, word: word, waited: waitingSince.map { RelativeTime.duration(since: $0) },
                resting: resting)
            let loud = resting.map { $0.tone != .quiet } ?? (tone == .needsYou)
            let font: Font = tone == .running || tone == .waiting ? Typography.code.weight(.medium)
                : Typography.detail.weight(loud ? .semibold : .regular)
            Text(line)
                .font(font)
                .foregroundStyle(resting?.ink ?? (tone == .needsYou ? Theme.attentionText
                                                  : tone == .idle ? Color.secondary : Color.primary))
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
                // One resting line rolls into the next, and the first one lands in the
                // place of the last working word.
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .id(tone == .running ? word : "")
                .transition(resting == nil ? .fadeIn : .land(reduceMotion: reduceMotion))
                .motion(Motion.reveal, value: word)
                .motion(Motion.reveal, value: resting)
                .background {
                    Text(line).font(font).monospacedDigit().fixedSize().hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured($0) }
                }
        }
        .onAppear { words = makeWords() }
        .onChange(of: personality) {
            words = makeWords()
            started = .now
        }
        .onChange(of: spinnerVerbs) { words = makeWords() }
        .onChange(of: workingWords) { words = makeWords() }
    }

    private func makeWords() -> WorkingWords {
        if let workingWords { return WorkingWords(order: workingWords.shuffled()) }
        return WorkingWords(personality: personality, spinnerVerbs: spinnerVerbs)
    }
}

// A small blank sheet over the first prompt that draws one more block for every few
// characters typed, with the brush at the newest block. It shows the words turning into
// a page before anything is sent. Under Reduce Motion the blocks just appear.
private struct TypingSketch: View {
    let characters: Int

    static let width: CGFloat = 176
    static let charactersPerBlock = 12
    // Each block as shares of the sheet, in the order a page is roughed out.
    private static let blocks: [CGRect] = [
        CGRect(x: 0.07, y: 0.08, width: 0.86, height: 0.09), CGRect(x: 0.07, y: 0.25, width: 0.45, height: 0.1),
        CGRect(x: 0.07, y: 0.4, width: 0.3, height: 0.05), CGRect(x: 0.07, y: 0.53, width: 0.27, height: 0.38),
        CGRect(x: 0.365, y: 0.53, width: 0.27, height: 0.38), CGRect(x: 0.66, y: 0.53, width: 0.27, height: 0.38),
        CGRect(x: 0.66, y: 0.25, width: 0.27, height: 0.1)
    ]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = min(Self.blocks.count, characters / Self.charactersPerBlock)
        let height = Self.width / 1.6
        let size = CGSize(width: Self.width, height: height)
        ZStack(alignment: .topLeading) {
            ForEach(0..<shown, id: \.self) { index in
                let frame = place(Self.blocks[index], in: size)
                RoundedRectangle(cornerRadius: Radius.tag / 2)
                    .fill(Color.primary.opacity(index == 1 ? 0.16 : 0.08))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .transition(reduceMotion ? .opacity
                                : .opacity.combined(with: .scale(scale: 0.4, anchor: .leading)).animation(Motion.draw))
            }
            let tip = shown > 0 ? place(Self.blocks[shown - 1], in: size) : CGRect(x: size.width * 0.07, y: size.height * 0.08, width: 0, height: 0)
            Image(systemName: "paintbrush.pointed.fill")
                .font(Typography.detail)
                .foregroundStyle(Theme.accent)
                .offset(x: tip.maxX - Space.xs, y: tip.minY - Space.md)
                .motion(Motion.control, value: shown)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .dashedSlot(Theme.dotOff, cornerRadius: Radius.tag)
        .accessibilityHidden(true)
    }

    private func place(_ share: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: share.minX * size.width, y: share.minY * size.height,
               width: share.width * size.width, height: share.height * size.height)
    }
}
