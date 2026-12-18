import AppKit
import SwiftUI
import StationCore

enum DesignConversationLayout {
    static let minimizedSize = CGSize(width: 210, height: 56)
    static let minimizedMaxWidth: CGFloat = 320
    static let minimizedBottomInset: CGFloat = 12
    static let minimizedCanvasGutter = minimizedBottomInset + minimizedSize.height * 2 / 3
    static let cornerButtonSize = ControlHeight.md
    static let cornerButtonOutset = Space.md

    static func inset(in workspace: CGSize) -> CGFloat {
        min(workspace.width < 720 ? 12 : 22, max(0, min(workspace.width, workspace.height) / 2))
    }

    // The folded panel follows the measured heights of the transcript and the composer, so a
    // short transcript does not leave a gap above it. A long transcript stops at the folded cap.
    // The small tab hugs its line of text, between its minimum and maximum widths.
    static func size(in workspace: CGSize, expanded: Bool, minimized: Bool = false,
                     composerHeight: CGFloat = 167, transcriptHeight: CGFloat = .infinity,
                     minimizedWidth: CGFloat = 0) -> CGSize {
        let margin = inset(in: workspace) * 2
        let available = CGSize(width: max(0, workspace.width - margin),
                               height: max(0, workspace.height - margin))
        if minimized {
            let width = min(max(minimizedSize.width, minimizedWidth), minimizedMaxWidth)
            return CGSize(width: min(width, available.width),
                          height: min(minimizedSize.height, available.height))
        }
        guard expanded else {
            let height = min(326, transcriptHeight + composerHeight)
            return CGSize(width: min(880, available.width), height: min(height, available.height))
        }
        return available
    }

    // The one line on the small tab. It names the state in words, so the state never rests
    // on the colour of the ring alone. A running turn shows the bot's current working word.
    static func minimizedLine(_ tone: SessionTone, word: String, waited: String?) -> String {
        switch tone {
        case .running: "\(word)…"
        case .waiting: waited.map { "Waiting… \($0)" } ?? "Waiting…"
        case .needsYou: "Needs you"
        case .idle: "Done. Hover to expand"
        }
    }

    // The corner button takes its own presses, so a press there must not also open the panel.
    static func isOnCornerButton(_ point: CGPoint, fromTop: CGFloat, width: CGFloat) -> Bool {
        CGRect(x: width + cornerButtonOutset - cornerButtonSize, y: -cornerButtonOutset,
               width: cornerButtonSize, height: cornerButtonSize)
            .contains(CGPoint(x: point.x, y: fromTop))
    }

    static func minimizedAccessibilityValue(_ tone: SessionTone) -> String {
        switch tone {
        case .running: "Minimized, working"
        case .waiting: "Minimized, waiting"
        case .needsYou: "Minimized, needs you"
        case .idle: "Minimized"
        }
    }
}

// Observe presses without taking them away from the canvas or composer: a press on the
// folded transcript opens it, and a press outside the panel shrinks it to a small tab.
struct DesignConversationDismissal: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let expanded: Bool
    let minimized: Bool
    let footerHeight: CGFloat
    let enabled: Bool
    let collapse: (Bool) -> Void
    let expand: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.expanded = expanded
        view.minimized = minimized
        view.footerHeight = footerHeight
        view.enabled = enabled && isEnabled
        view.collapse = collapse
        view.expand = expand
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        var expanded = false
        var minimized = false
        var footerHeight: CGFloat = 0
        var enabled = true
        var collapse: ((Bool) -> Void)?
        var expand: (() -> Void)?
        var pointerOverControl: () -> Bool = { PointerOverControl.shared.isActive }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return stop() }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self else { return false }
                    return self.handle(event, frontmost: NSApp.keyWindow) == nil
                }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            collapse = nil
            expand = nil
        }

        func handle(_ event: NSEvent, frontmost: NSWindow?) -> NSEvent? {
            guard enabled, !minimized, !isHiddenOrHasHiddenAncestor, let window,
                  event.window === window, window.attachedSheet == nil else { return event }
            let point = convert(event.locationInWindow, from: nil)
            let fromTop = isFlipped ? point.y : bounds.maxY - point.y
            // The button overlaps the panel's edge, so its outer part is still an inside click.
            if event.type != .keyDown,
               DesignConversationLayout.isOnCornerButton(point, fromTop: fromTop, width: bounds.width) {
                return event
            }
            guard expanded else {
                // The corner has its own expand button, a press in the composer is someone
                // about to type, and a press on a control in the transcript, such as a copy
                // button, belongs to that control. Only a press on the rest of the
                // transcript opens the panel.
                let transcript = fromTop < bounds.height - footerHeight
                if event.type == .leftMouseDown, bounds.contains(point), transcript, !pointerOverControl() {
                    expand?()
                } else if event.type != .keyDown, !bounds.contains(point) {
                    collapse?(false)
                }
                return event
            }
            if event.type == .keyDown {
                guard event.keyCode == 53,
                      WindowKeyMonitor.routes(to: window, frontmost: frontmost)
                else { return event }
                collapse?(true)
                return nil
            }
            if !bounds.contains(point) {
                collapse?(false)
            }
            return event
        }
    }
}

// History and the composer share one floating surface over a design or a running app.
struct DesignConversation: View {
    @Environment(AppSettings.self) private var appSettings
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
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

    @FocusState private var conversationToggleFocused: Bool
    @State private var conversationHovered = false
    @State private var cornerHovered = false
    @State private var minimizedWidth: CGFloat = 0
    @State private var hasOpenedConversation = false
    @State private var transcriptAtBottom = true
    @State private var transcriptPosition = ScrollPosition(edge: .bottom)
    @State private var transcriptWindow = TranscriptWindow()
    @State private var transcriptOffset: CGFloat = 0
    @State private var expandedTranscriptOffset: CGFloat?
    @State private var composerHeight: CGFloat = 167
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
        let panelSize = DesignConversationLayout.size(in: size, expanded: conversationExpanded,
                                                      minimized: conversationMinimized, composerHeight: composerHeight,
                                                      transcriptHeight: transcriptHeight,
                                                      minimizedWidth: minimizedWidth)
        let footerHeight = min(composerHeight, panelSize.height)
        let needsYou = runner.question(sessionID) != nil || runner.waitIsStale(sessionID)
            || hasTurnEndAction(runner.state(sessionID))
        return VStack(spacing: 0) {
            transcript(session, width: panelSize.width)
                .frame(width: panelSize.width, height: max(0, panelSize.height - footerHeight))
                .clipped()
                // Drawn over the transcript rather than stacked, so the composer gets all of
                // its measured height. One point short and it scrolls: a Mac without a trackpad
                // shows a scroll bar beside it, and a resize can leave it part way scrolled.
                .overlay(alignment: .bottom) {
                    Divider().overlay(Theme.hairline)
                }
            ScrollView {
                VStack(spacing: 0) {
                    turnNotices(session)
                    designComposer(session)
                    SessionRunSettingsControls(sessionID: sessionID, wraps: true,
                                               showsDesignAmbition: showsDesignAmbition)
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, Space.lg)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
        }
        .onPointerHover { conversationHovered = $0 }
        // Off while the panel is put away, so a file dropped on the canvas behind it is not
        // taken by a chat that is not on screen.
        .fileDrop(enabled: !conversationMinimized && !composerBlocked(session),
                  isTargeted: $fileDragOver) { dropped in
            runner.composer.attach(dropped, to: sessionID)
            composerFocused = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversation")
        // The panel stays built while it is small, so the transcript keeps its scroll
        // position and the composer keeps its text.
        .opacity(conversationMinimized ? 0 : 1)
        .allowsHitTesting(!conversationMinimized)
        .accessibilityHidden(conversationMinimized)
        // The tab is laid over the framed panel, not the hidden panel inside it. The hidden
        // composer can be wider than the tab, and an overlay on it would be centred on that
        // wider box, pushing the bot past the tab's leading edge.
        .frame(width: panelSize.width, height: panelSize.height)
        .overlay {
            if conversationMinimized {
                minimizedConversation(session, needsYou: needsYou)
            }
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.floating).strokeBorder(Theme.border)
                .allowsHitTesting(false)
        }
        .elevation(.floating)
        .overlay(alignment: .topTrailing) {
            if !designEmpty && !conversationMinimized {
                conversationToggle
                    .offset(x: DesignConversationLayout.cornerButtonOutset,
                            y: -DesignConversationLayout.cornerButtonOutset)
            }
        }
        .background(DesignConversationDismissal(
            expanded: conversationExpanded,
            minimized: conversationMinimized,
            footerHeight: footerHeight,
            enabled: dialogs.current == nil && !menus.isOpen && !designEmpty
                && dictation?.isListening(sessionID) != true,
            collapse: { keyboard in
                conversationExpanded = false
                // A press outside shrinks the panel to a small tab, so the canvas gets back
                // as much room as it can. Escape only steps back one level. While picking
                // elements, a press on the canvas is a pick headed for the composer, so the
                // panel stays open.
                if keyboard {
                    composerFocused = false
                    conversationToggleFocused = true
                } else if !selectionEnabled {
                    composerFocused = false
                    conversationMinimized = true
                }
            },
            expand: {
                conversationExpanded = true
            }))
        .motion(Motion.reveal, value: conversationExpanded)
        .motion(Motion.reveal, value: conversationMinimized)
        // The minimized tab hugs its working word, which changes on its own every few
        // seconds, so its width follows the word without any motion.
    }

    // Expand and collapse live in the corner, out of the transcript's way. The button only
    // shows while the pointer is over the panel, but it stays up while it has focus or the
    // panel is expanded, since that is when it is the way back.
    private var conversationToggle: some View {
        let visible = conversationHovered || cornerHovered || conversationExpanded || conversationToggleFocused
        return GlyphButton(icon: conversationExpanded ? "chevron.down" : "arrow.up.left.and.arrow.down.right",
                           side: DesignConversationLayout.cornerButtonSize, circular: true) {
            conversationExpanded.toggle()
        }
        .overlay {
            FocusRingStroke(focused: conversationToggleFocused,
                            cornerRadius: DesignConversationLayout.cornerButtonSize / 2)
        }
        .focusable()
        .focused($conversationToggleFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            conversationExpanded.toggle()
            return .handled
        }
        .onPointerHover { cornerHovered = $0 }
        .appTooltip(conversationExpanded ? "Collapse" : "Expand")
        .opacity(visible ? 1 : 0)
        .motion(Motion.reveal, value: visible)
        .accessibilityLabel(conversationExpanded ? "Collapse the conversation" : "Expand the conversation")
    }

    private func conversationTone(needsYou: Bool) -> SessionTone {
        needsYou ? .needsYou
            : runner.waitingSince(sessionID) != nil ? .waiting
            : runner.state(sessionID).isBusy ? .running : .idle
    }

    // The panel always shows the session's bot, open or minimized, so it is clear who is
    // in the conversation. While the session is alive the bot is ringed in the state
    // colour, and it breathes while a turn is being worked on, the way its avatar does in
    // the sidebar.
    private func conversationBot(_ session: ChatSession, needsYou: Bool, size: CGFloat) -> some View {
        let tone = conversationTone(needsYou: needsYou)
        let bot = AgentAvatarSelection.avatar(named: session.agentAvatarName, from: appSettings.agentAvatars)
        return Breathing(active: tone == .running) {
            AgentAvatarView(image: bot.displayImage(for: sessionID), size: size)
        }
        .overlay(Circle().stroke(tone == .idle ? Color.clear : tone.colour, lineWidth: 1.5)
            .padding(-3))
        .accessibilityHidden(true)
    }

    // A button as well as a hover target, so the panel can be brought back by keyboard
    // and by assistive tools too.
    private func minimizedConversation(_ session: ChatSession, needsYou: Bool) -> some View {
        let tone = conversationTone(needsYou: needsYou)
        let personality = AgentAvatarSelection.avatar(named: session.agentAvatarName,
                                                      from: appSettings.agentAvatars).personality
        let botSize: CGFloat = 30
        return Button {
            conversationMinimized = false
        } label: {
            HStack(spacing: Space.lg) {
                conversationBot(session, needsYou: needsYou, size: botSize)
                MinimizedConversationLine(tone: tone, personality: personality,
                                          spinnerVerbs: runner.spinnerVerbs(sessionID),
                                          waitingSince: runner.waitingSince(sessionID)) { lineWidth in
                    // The tab hugs its line: the bot, the gap and the padding around them.
                    minimizedWidth = Space.lg + botSize + Space.lg + lineWidth + Space.xl
                }
            }
            .padding(.leading, Space.lg)
            .padding(.trailing, Space.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onPointerHover { inside in
            if inside { conversationMinimized = false }
        }
        .accessibilityLabel("Conversation")
        .accessibilityValue(DesignConversationLayout.minimizedAccessibilityValue(tone))
        .accessibilityHint("Show the conversation")
    }

    private func transcript(_ session: ChatSession, width: CGFloat) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let bubble = appSettings.userMessageStyle(for: session, in: store)
        let messages = transcriptWindow.visibleMessages(in: store.messages(of: session.id))
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    if messages.isEmpty, showsDesignAmbition {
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
                              isStale: runner.waitIsStale(sessionID),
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
    let personality: AgentPersonality
    let spinnerVerbs: ClaudeSpinnerVerbs?
    let waitingSince: Date?
    let measured: (CGFloat) -> Void

    @State private var words = WorkingWords()
    @State private var started = Date()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let word = words.word(after: context.date.timeIntervalSince(started))
            let line = DesignConversationLayout.minimizedLine(
                tone, word: word, waited: waitingSince.map { RelativeTime.duration(since: $0) })
            let font: Font = tone == .running || tone == .waiting ? Typography.code.weight(.medium)
                : Typography.detail.weight(tone == .needsYou ? .semibold : .regular)
            Text(line)
                .font(font)
                .foregroundStyle(tone == .needsYou ? Theme.attentionText
                                 : tone == .idle ? Color.secondary : Color.primary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)
                .id(tone == .running ? word : "")
                .transition(.fadeIn)
                .motion(Motion.reveal, value: word)
                .background {
                    Text(line).font(font).monospacedDigit().fixedSize().hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured($0) }
                }
        }
        .onAppear { words = WorkingWords(personality: personality, spinnerVerbs: spinnerVerbs) }
        .onChange(of: personality) { _, personality in
            words = WorkingWords(personality: personality, spinnerVerbs: spinnerVerbs)
            started = .now
        }
        .onChange(of: spinnerVerbs) { _, spinnerVerbs in
            words = WorkingWords(personality: personality, spinnerVerbs: spinnerVerbs)
        }
    }
}
