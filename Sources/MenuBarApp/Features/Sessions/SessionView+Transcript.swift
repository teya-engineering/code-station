import AppKit
import SwiftUI
import StationCore

// The conversation page: the transcript, what hangs under it, and the cards that stand
// in for a sent review.
extension SessionView {
    private func revealFindMatch(in session: ChatSession, proxy: ScrollViewProxy) async {
        guard let match = transcriptFind.currentMatch else { return }
        transcriptPinnedToBottom = false
        transcriptWindow.reveal(match.messageID, in: store.messages(of: session.id))
        await Task.yield()
        guard !Task.isCancelled else { return }
        proxy.scrollTo(match.messageID, anchor: .center)

        // Folded thinking opens on a later pass, and its text only joins the find once it
        // has been drawn, so the match is looked for again until it is there.
        var attempts = 0
        while !transcriptFind.currentIsFullyDrawn, attempts < 10 {
            attempts += 1
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
        }
        // Opening folded text animates its height, so the match is still moving.
        if attempts > 0 { try? await Task.sleep(for: .milliseconds(220)) }
        guard !Task.isCancelled, let placed = transcriptFind.placeCurrent() else { return }
        placed.view.revealCentered(placed.range)
    }

    @ViewBuilder
    func conversation(session: ChatSession, project: Project) -> some View {
        if previews.isOpen, let preview = previews.selected {
            previewPage(preview, session: session)
        } else {
            conversationContent(session: session, project: project)
        }
    }

    // The chat, and over it the room of whichever swarm the rail has open. The rail sits
    // under the tabs while the session owns a swarm and has not tucked it away.
    private func conversationContent(session: ChatSession, project: Project) -> some View {
        let hosted = swarms?.hosted(by: sessionID) ?? []
        let room = swarms?.openRoom(of: sessionID)
        let showsRail = !hosted.isEmpty && swarms?.isBandTucked(sessionID) != true
        return VStack(spacing: 0) {
            if showsRail {
                swarmRail(hosted, open: room)
                    .transition(.fold)
                    .zIndex(1)
            }
            ZStack {
                // The chat keeps its place while a room is on show.
                RetainedPane(hidden: room != nil) {
                    SwarmBandHost(sessionID: sessionID, model: swarmBand, seat: swarmSeatFrame,
                                  seatSpace: SecondOpinionAskCard.space) {
                        chatColumn(session: session, project: project)
                    }
                }
                if let room {
                    // The room it replaces goes at once and only the new one moves in,
                    // from the side of the rail it was picked on.
                    SwarmRoom(swarm: room, model: roomBand, conversation: roomConversation,
                              composerFocused: $roomComposerFocused,
                              close: { openRoom(nil) }, viewInChat: { viewHandover(in: room) })
                        .id(room.id)
                        .transition(.stepPage(forward: roomForward, reduceMotion: reduceMotion))
                }
                // A dialog that started its swarm grows out into the room it opened.
                SwarmWizardGrowth(model: swarmBand)
            }
        }
        .motion(showsRail ? Motion.arrive : Motion.leave, value: showsRail)
        // The brief takes the keys while a swarm is set up, and the composer has them
        // back when the New swarm dialog closes.
        .onChange(of: swarms?.openDraft(for: sessionID) != nil || swarmBand.board != nil) { _, showing in
            composerFocused = !showing && room == nil
        }
        // The click that ended a swarm did its work in a room that is now gone.
        .onChange(of: hosted.count) { old, new in
            guard new < old else { return }
            showRailNote(new == 0 ? "Swarm ended. This session leads none now." : "Swarm ended", icon: "checkmark")
        }
    }

    private func swarmRail(_ hosted: [Swarm], open: Swarm?) -> some View {
        let blocked = swarms?.startBlocker(for: sessionID)?.message
        return SwarmRail(
            stops: hosted.map { swarm in
                SwarmStop(id: swarm.id, name: swarm.label,
                          standing: SwarmRunSummary(swarm, state: { swarms?.state(of: $0) ?? $0.state(busy: false) },
                                                    question: runner.question,
                                                    sending: swarms?.handingBack.contains(swarm.id) == true).standing())
            },
            selected: open?.id,
            addBlocked: blocked,
            select: openRoom,
            add: {
                openRoom(nil)
                secondOpinion.close()
                swarms?.openSetup(for: sessionID)
            }) { size in
                if let open {
                    SwarmCommands(swarm: open, sessionID: open.id, playback: roomBand.roomPlayback,
                                  model: roomBand, room: true, size: size) { text, icon in showRailNote(text, icon: icon) }
                }
            }
    }

    private func viewHandover(in room: Swarm) {
        Task {
            await store.transcriptReady(sessionID)
            guard swarms?.openRoom(of: sessionID)?.id == room.id else { return }
            let messages = store.messages(of: sessionID)
            guard let receipt = messages.last(where: {
                $0.swarmLine?.swarm == room.id && $0.swarmLine?.kind == .handedBack
            }) else {
                dialogs.show(.notice("Handover in chat", message: room.handBackNote
                    ?? "The handover line is no longer in this conversation."))
                return
            }
            transcriptPinnedToBottom = false
            transcriptWindow.reveal(receipt.id, in: messages)
            handBackTarget = receipt.id
            openRoom(nil)
        }
    }

    // Opens a swarm's room, or the chat for nil, and notes which way along the rail it lies.
    func openRoom(_ swarmID: UUID?) {
        guard let swarms else { return }
        let order: [UUID?] = [nil] + swarms.hosted(by: sessionID).map { Optional($0.id) }
        let from = order.firstIndex(of: swarms.openRoom(of: sessionID)?.id) ?? 0
        let to = order.firstIndex(of: swarmID) ?? 0
        guard from != to else { return }
        roomForward = to > from
        swarms.setOpenRoom(swarmID, for: sessionID)
        if let swarmID, let swarm = swarms.swarm(swarmID) {
            AccessibilityNotification.Announcement("Swarm \(swarm.label)").post()
        } else {
            AccessibilityNotification.Announcement("Chat").post()
        }
    }

    func stepRoom(_ by: Int) {
        guard let swarms else { return }
        let order: [UUID?] = [nil] + swarms.hosted(by: sessionID).map { Optional($0.id) }
        guard order.count > 1 else { return }
        let from = order.firstIndex(of: swarms.openRoom(of: sessionID)?.id) ?? 0
        openRoom(order[((from + by) % order.count + order.count) % order.count])
    }

    // The one line a swarm leaves in this chat: where it was started, read as it stands now.
    @ViewBuilder private func swarmMarker(_ line: SwarmLine, at date: Date) -> some View {
        let swarm = swarms?.swarm(line.swarm).flatMap { $0.host == sessionID ? $0 : nil }
        SwarmMarker(name: swarm?.label ?? line.name, started: date,
                    standing: swarm.map {
                        SwarmRunSummary($0, state: { swarms?.state(of: $0) ?? $0.state(busy: false) },
                                        question: runner.question,
                                        sending: swarms?.handingBack.contains($0.id) == true).standing(long: true)
                    },
                    open: { openRoom(line.swarm) })
    }

    // The agent's turn writing a swarm brief, folded into one line that opens on the brief.
    private func briefLine(_ request: ChatMessage, reply: String?, drafting: Bool) -> some View {
        let title = drafting ? "Drafting a brief for a swarm"
            : reply == nil ? "Asked for a swarm brief" : "Drafted a brief for a swarm"
        return SwarmHandoffLine(title: title, date: request.date, text: reply, working: drafting,
                                textScale: appSettings.textSize.scale) { EmptyView() }
    }

    // A swarm's result handed back: one line with what came back, opening on the words
    // the session's agent was given.
    private func handBackLine(_ line: SwarmLine, message: ChatMessage) -> some View {
        let parts = message.text.split(separator: ":", maxSplits: 1).map { String($0).trimmed }
        return SwarmHandoffLine(title: parts.first ?? "Handed back \(line.name)", date: message.date,
                                text: line.report, working: false, textScale: appSettings.textSize.scale,
                                reveal: handBackTarget == message.id) {
            if parts.count > 1 {
                Text(parts[1]).font(Typography.detail).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityIdentifier("swarm-hand-back-\(line.name)")
    }

    private func chatColumn(session: ChatSession, project: Project) -> some View {
        let blocked = !missingDirectories.isEmpty || !runner.catalog.isAvailable(session.agent)
        return VStack(spacing: 0) {
            if transcriptFind.isPresented {
                FindBar(placeholder: "Find in chat",
                        query: Binding(get: { transcriptFind.query },
                                       set: { transcriptFind.search($0, in: store.messages(of: session.id)) }),
                        summary: transcriptFind.summary,
                        hasMatches: !transcriptFind.result.matches.isEmpty,
                        focused: $findFocused,
                        move: { transcriptFind.move(by: $0) },
                        close: closeFind)
                    // The field must be fully visible as soon as it takes focus.
                    .transition(.identity)
            }
            transcript(session, replies: !blocked)
            Divider().overlay(Theme.hairline)
            composer(session: session, project: project, blocked: blocked)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileDrop(enabled: !blocked, isTargeted: $fileDragOver) { dropped in
            runner.composer.attach(dropped, to: sessionID)
            composerFocused = true
        }
    }

    // Reply is offered only while the composer can take the quote and send it.
    private func transcript(_ session: ChatSession, replies: Bool) -> some View {
        let state = runner.state(sessionID)
        let projectPath = store.workingDirectory(for: session) ?? ""
        let replyAction = replies ? TranscriptReply(sessionID: sessionID) { reply($0) } : nil

        // Everything that reads the messages is built inside the reader, which is what
        // keeps the rest of the pane still while a reply streams.
        return ScrollViewReader { proxy in
            let shape = transcriptShape(session, state: state)
            ScrollView {
                let visibleMessages = transcriptWindow.visibleMessages(in: store.messages(of: session.id))
                transcriptContent(session, messages: visibleMessages, state: state,
                                  projectPath: projectPath) {
                    transcriptWindow.loadEarlier(in: store.messages(of: session.id))
                    // Land on the oldest message the page just added, so the reader
                    // starts at the beginning of what they asked for and reads forward
                    // into what they had already.
                    guard let earliestID = transcriptWindow
                        .visibleMessages(in: store.messages(of: session.id)).first?.id else { return }
                    Task {
                        await Task.yield()
                        proxy.scrollTo(earliestID, anchor: .top)
                    }
                }
                    .environment(\.transcriptSelection, transcriptSelection)
                    .environment(\.transcriptFind, transcriptFind)
                    .environment(\.transcriptReply, replyAction)
                    .environment(\.explorerRoots, explorerRoots(for: session))
                    .environment(\.switchAgentBack, switchAgentBack)
                    // Before the padding, so the line stands in the page's margin.
                    .subjectReachRail(paused: secondOpinion.ask != nil)
                    .padding(.horizontal, Space.xxxl)
                    .padding(.vertical, Space.xxl)
                    // Capped so prose keeps a readable line length, and centered so a
                    // wide window pads both sides instead of piling space on the right.
                    // Wider than a chat app's usual measure: diffs and tool output make
                    // better use of the room than paragraphs do.
                    .frame(maxWidth: 960, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    // Include the padding so the scroll target is the actual bottom.
                    .id(bottomAnchor)
                    .background {
                        TranscriptScrollObserver(pinnedToBottom: transcriptPinnedToBottom) { isAtBottom in
                            transcriptPinnedToBottom = isAtBottom
                        }
                    }
                    // Sits outside the padding so the margins count as page too: a press
                    // beside a paragraph puts the selection away just as one below it does.
                    .background(TranscriptSelectionClearing(selection: transcriptSelection))
                    // Message rows can settle after the first scroll when text wraps or
                    // an attachment gets its final size. Keep an opening transcript at
                    // its real end, then respect manual scrolling once it is visible.
                    .background(GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) {
                            guard (!opened && agentFocus == nil) || transcriptPinnedToBottom else { return }
                            Task { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
                        }
                    })
                    // The soft landing for anything new: a fresh row fades in and the
                    // rows above it glide up rather than jumping. Keyed on the shape of
                    // the transcript, not its text, so it plays once per whole arrival
                    // and never while a line is still being typed into.
                    .motion(Motion.reveal, value: shape.settled)
            }
            // Opening a transcript starts at the end, where the conversation is.
            .defaultScrollAnchor(.bottom)
            // The pane changes height under a transcript that is already there: the
            // composer grows a line, the terminal drawer opens, the window is resized.
            // The end of the content moves with it while the scroll view keeps its offset,
            // so a pinned transcript must be sent to the bottom again.
            .background(GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.height, initial: true) {
                    guard transcriptPinnedToBottom else { return }
                    Task { proxy.scrollTo(bottomAnchor, anchor: .bottom) }
                }
            })
            // Held back until the scroll has landed, so the conversation arrives already
            // at its end instead of appearing and then jumping there.
            .opacity(opened ? 1 : 0)
            .accessibilityHidden(!opened)
            .onAppear {
                _ = handoffArrival.observe(runner.lastTurnEnding(sessionID), visible: false)
            }
            .onDisappear { arrivingEnding = nil }
            .onChange(of: runner.lastTurnEnding(sessionID)) { _, ending in
                guard handoffArrival.observe(ending, visible: opened && transcriptPinnedToBottom),
                      let ending, !runner.state(sessionID).isBusy,
                      let receipt = TurnReceipt(lastTurnIn: store.messages(of: session.id), projectPath: projectPath)
                else { return }
                arrivingEnding = ending.ended
                VoiceOver.announce(receipt.spokenSummary(ending))
            }
            .task(id: sessionID) {
                if agentFocus == nil {
                    transcriptWindow.reset()
                    transcriptPinnedToBottom = true
                }
                // The conversation is read off the main actor, so the pane is on screen
                // before the messages are. Waiting here is what keeps that off screen:
                // it fades in once, already full and already at its end, rather than
                // arriving empty and filling in.
                await store.transcriptReady(sessionID)
                transcriptWindow.settle(in: store.messages(of: session.id))
                await Task.yield()
                if let agentFocus {
                    transcriptWindow.reveal(agentFocus.messageID, in: store.messages(of: session.id))
                    await Task.yield()
                    proxy.scrollTo(agentFocus.anchor, anchor: .top)
                } else {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
                withAnimation(reduceMotion ? nil : Motion.reveal) { opened = true }
            }
            .task(id: handBackTarget) {
                guard let handBackTarget else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(handBackTarget, anchor: .top)
            }
            .task(id: transcriptFind.jumpRequest) {
                await revealFindMatch(in: session, proxy: proxy)
            }
            .task(id: agentFocus?.requestID) {
                guard opened, let agentFocus else { return }
                // A tool anchor does not exist until its lazy message row is on screen.
                proxy.scrollTo(agentFocus.messageID, anchor: .top)
                await Task.yield()
                guard !Task.isCancelled else { return }
                if !TranscriptScrollTargetView.reveal(agentFocus.anchor) {
                    proxy.scrollTo(agentFocus.anchor, anchor: .top)
                }
            }
            // Anything new sends a pinned transcript to its end. A whole arrival - a row,
            // a finished line, a change of state - is worth a glide. A long line still
            // being typed into is followed in coarse chunks, each without one, so streaming
            // tokens do not each perform another scroll operation.
            .onChange(of: shape) { old, new in
                if new.state != old.state, new.state != .waiting { waitNoticeDismissed = false }
                scrollToBottom(proxy, animated: old.settled != new.settled)
            }
            .task(id: transcriptScrollRequest) {
                guard transcriptScrollRequest > 0 else { return }
                // The prompt and composer must finish updating before the scroll lands.
                await Task.yield()
                guard !Task.isCancelled else { return }
                scrollToBottom(proxy, animated: true)
            }
        }
    }

    // In a workspace's own folder with nothing attached: just the person and the agent.
    private func worksWithNoProject(_ session: ChatSession) -> Bool {
        store.project(session.projectID)?.kind == .workspaceHome
            && (session.sessionProjects?.count ?? 0) <= 1
    }

    private func emptyTranscriptHint(for session: ChatSession) -> String {
        guard store.project(session.projectID)?.kind == .workspaceHome else {
            return "Ask for a change. \(session.agent.title) runs in the project folder, so what it edits is your working tree."
        }
        let opening = "Ask anything. \(session.agent.title) works in a folder of this workspace's own, with your MCP servers and skills."
        return (session.sessionProjects?.count ?? 0) > 1
            ? opening + " Its projects are attached to read, and it changes one only when you ask."
            : opening + " Attach a project when it needs code to read."
    }

    // Not lazy, deliberately. A lazy stack decides what to build from where the scroll
    // view is looking, and when that offset stops being a valid one - the pane resizing
    // under a transcript sitting at the bottom, a message landing as the bottom anchor
    // is re-applied - it builds nothing at all and the transcript goes blank until it
    // is scrolled by hand. A turn is a handful of rows, and the tool rows inside one
    // are built eagerly anyway. Bounding the eager stack keeps large transcripts cheap
    // without bringing back the blank-pane bug, and keeps an opened tool card alive while
    // it remains in the loaded window.
    private func transcriptContent(_ session: ChatSession,
                                   messages: ArraySlice<ChatMessage>,
                                   state: SessionState, projectPath: String,
                                   loadEarlier: @escaping () -> Void) -> some View {
        let bubble = appSettings.userMessageStyle(for: session, in: store)
        let reviewRounds = runner.reviews.sentReviews(in: store.messages(of: session.id), sessionID: sessionID)
        let lineup = SecondOpinionLineup.reviewers(installed: runner.catalog.availableAgents,
                                                   author: session.agent)
        let briefFolds = SwarmStore.briefFolds(in: messages)
        let lastBriefRequest = messages.last { $0.swarmBrief == true }?.id
        return VStack(alignment: .leading, spacing: Space.xl) {
            if messages.startIndex == 0 {
                BoardKnowsPill(sessionID: sessionID)
            }

            // Only for a session that has nothing to say yet, never for one whose
            // conversation is still being read in.
            if store.messages(of: session.id).isEmpty, !store.isTranscriptLoading(sessionID) {
                if worksWithNoProject(session) {
                    ScratchGreeting(agent: session.agent) { starter in
                        runner.composer.insert(Shortcut(name: "Starter prompt", text: starter,
                                                        kind: .prompt),
                                               in: sessionID, washes: true)
                    }
                } else {
                    // A session in the workspace's own folder has no working tree to warn about.
                    Text(emptyTranscriptHint(for: session))
                        .font(Typography.body)
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.md)
                }
            }

            if messages.startIndex > 0 {
                LoadEarlierMessages(action: loadEarlier)
            }

            ForEach(messages) { message in
                if let line = message.swarmLine, line.kind == .started {
                    swarmMarker(line, at: message.date)
                        .transition(.fadeIn)
                } else if let line = message.swarmLine, line.kind == .handedBack {
                    handBackLine(line, message: message)
                        .transition(.fadeIn)
                } else if let reply = briefFolds.lines[message.id] {
                    briefLine(message, reply: reply,
                              drafting: reply == nil && state.isBusy && message.id == lastBriefRequest)
                        .transition(.fadeIn)
                } else if let round = reviewRounds.cards[message.id] {
                    reviewCard(round, session: session, working: state.isBusy, projectPath: projectPath)
                        .transition(.fadeIn)
                } else if !reviewRounds.hidden.contains(message.id), !briefFolds.hidden.contains(message.id) {
                MessageView(message: reviewRounds.cuts[message.id].map { message.cut(at: $0) } ?? message,
                            projectPath: projectPath,
                            textScale: appSettings.textSize.scale,
                            openChange: { path in
                                openChange(path, root: projectPath)
                            },
                            runInShell: { command in
                                runInShell(command, directory: projectPath)
                            },
                            showInExplorer: showInExplorer,
                            openPreview: openPreview,
                            promptMenu: promptMenu(for: message),
                            arriving: message.isArriving(sentAt: promptSentAt),
                            bubble: bubble,
                            timestamps: appSettings.transcriptTimestamps,
                            secondOpinion: appSettings.secondOpinionPlacement.showsInMessages
                                && SessionSecondOpinion.canJudge(message, in: store.messages(of: session.id), state: state) ? { @MainActor in
                                askForSecondOpinion(session,
                                                    on: SessionSecondOpinion.answerSubject(message, in: store.messages(of: session.id)),
                                                    anchor: message.id)
                            } : nil,
                            showsFileReferences: !(state.isBusy && message.id == messages.last?.id))
                    // Every message is on screen now, and a streaming turn rewrites
                    // the last one many times a second. Without this, each of those
                    // redraws every message in the transcript, parsing its markdown
                    // again on the way.
                    .equatable()
                    .subjectRail(secondOpinion.railShows(message))
                    .environment(\.runningAgents, runner.runningAgents(sessionID))
                    .environment(\.previewsLocalServers, true)
                    .environment(\.activeTranscriptTools, runner.runningTools(sessionID))
                    .environment(\.agentTranscriptFocus, agentFocus)
                    .environment(\.askAgent, askAgent)
                    .environment(\.openDiagnosis, openDiagnosis)
                    .transition(.fadeIn)
                }
                ForEach(opinions(after: message.id)) { opinion in
                    opinionCard(opinion, session: session)
                        .transition(.fadeIn)
                }
            }

            if !state.isBusy, let ending = runner.lastTurnEnding(sessionID),
               let receipt = TurnReceipt(lastTurnIn: store.messages(of: session.id), projectPath: projectPath) {
                TurnSeal(ending: ending, receipt: receipt,
                         reviewed: reviewedEnding == ending.ended,
                         arriving: arrivingEnding == ending.ended,
                         focusReview: focusHandoffReview,
                         review: runner.question(sessionID) == nil ? {
                             reviewingEnding = ending.ended
                             focusHandoffReview = false
                             Task { await openTurnChanges(ending, in: session) }
                         } : nil)
                    .id(ending.ended)
                    .transition(.identity)
            } else if runner.lastTurnEnding(sessionID) == nil {
                handoff(state: state)
            }

            pendingQuestion(projectPath: projectPath)
                .transition(.fadeIn)

            if showsThinking(state: state) {
                WorkingRow(since: runner.lastActivity(sessionID) ?? Date(),
                           sessionID: sessionID,
                           avatarName: session.agentAvatarName,
                           agentTitle: session.agent.title,
                           spinnerVerbs: runner.spinnerVerbs(sessionID),
                           completionActivity: runner.completionActivity(sessionID),
                           tasks: runner.backgroundTasks(sessionID),
                           waitingSince: runner.waitingSince(sessionID),
                           swarmFace: swarms?.membership(of: sessionID).map {
                               SwarmFace($0.member, session: session, avatars: appSettings.agentAvatars)
                           })
                    .transition(.fadeIn)
            }

            turnNotices(session: session, state: state)
        }
        .environment(\.secondOpinionLineup, lineup)
        .modifier(SentPromptCommands(agent: session.agent,
                                     workingDirectories: store.workingDirectories(for: session),
                                     latestPromptID: store.messages(of: session.id).last(where: { $0.role == .user })?.id))
    }

    // What the runner has to say about a turn that is not simply running or done: a wait
    // on a background task, a lost connection, an agent gone quiet, a failure and the way
    // out of it.
    @ViewBuilder func turnNotices(session: ChatSession, state: SessionState) -> some View {
        // A dismissed notice comes back if the wait runs past its next deadline, since
        // the row is asking for someone again and this card holds the only answers.
        if state == .waiting, !waitNoticeDismissed || runner.waitIsStale(sessionID),
           let waitingSince = runner.waitingSince(sessionID) {
            WaitingNotice(since: waitingSince,
                          tasks: runner.backgroundTasks(sessionID),
                          quietSince: runner.waitQuietSince(sessionID),
                          onLeftoverWakeup: runner.waitIsOnLeftoverWakeup(sessionID),
                          agentTitle: session.agent.title,
                          command: { store.messages(of: session.id).shellCommand(for: $0) },
                          onKeepWaiting: {
                              withAnimation(reduceMotion ? nil : Motion.leave) {
                                  waitNoticeDismissed = true
                              }
                              runner.keepWaiting(sessionID)
                          },
                          onEnd: { runner.endWait(sessionID) })
                .transition(dismissal)
        }

        if case .reconnecting(let message) = state {
            HStack(alignment: .top, spacing: Space.md) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("Codex is reconnecting")
                        .fontWeight(.semibold)
                    Text(message)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .warningCard()
        }

        if state == .stalled {
            VStack(alignment: .leading, spacing: Space.md) {
                HStack(alignment: .top, spacing: Space.md) {
                    Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Codex has stopped responding")
                            .fontWeight(.semibold)
                        Text("There has been no output for five minutes, with no command, question, or background task in progress. "
                            + "You can keep waiting, stop the turn, or retry it safely.")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: Space.md) {
                    Spacer(minLength: 0)
                    ActionButton(title: "Stop", tone: .outlined,
                                 height: ControlHeight.md, size: Typography.Size.detail) {
                        stop(sessionID)
                    }
                    if runner.canRetryStalled(sessionID) {
                        ActionButton(title: "Retry turn", height: ControlHeight.md, size: Typography.Size.detail) {
                            runner.retryStalled(sessionID)
                        }
                    }
                }
            }
            .warningCard()
        }

        TurnEndActions(sessionID: sessionID, agent: session.agent, state: state)
    }

    // What to do with what the turn left behind. It sits at the end of the conversation
    // because that is where the decision is made, and only once the agent has stopped:
    // reviewing a tree that is still being written to is not a review.
    @ViewBuilder private func handoff(state: SessionState) -> some View {
        let hasChanges = store.session(sessionID).map { session in
            store.workingDirectories(for: session)
                .compactMap { gitStats.snapshot(at: $0) }
                .contains { !$0.files.isEmpty }
        } ?? false
        if hasChanges, !state.isBusy, runner.question(sessionID) == nil {
            HStack(spacing: Space.md) {
                ActionButton(title: "Review changes") {
                    openChanges()
                }
                Spacer(minLength: 0)
            }
            .transition(.fadeIn)
        }
    }

    private func reviewCard(_ round: ReviewRound, session: ChatSession, working: Bool,
                            projectPath: String) -> some View {
        let installed = runner.catalog.availableAgents
        let checker = installed.first { $0 != session.agent } ?? installed.first
        let reviews = runner.reviews
        let directories = store.workingDirectories(for: session)
        let names = Dictionary(directories.map { ($0, ($0 as NSString).lastPathComponent) },
                               uniquingKeysWith: { first, _ in first })
        return ReviewCard(
            round: round, agent: session.agent, working: working, checker: checker,
            projectPath: projectPath, textScale: appSettings.textSize.scale,
            fileName: { ($0.path as NSString).lastPathComponent },
            openInChanges: {
                changesNavigation.showingHistory = false
                openChanges()
            },
            reply: { comment, text in
                Task {
                    guard let prompt = await reviews.reply(text, to: comment.id, round: round.id, in: sessionID,
                                                           projectNames: names) else { return }
                    runner.send(prompt, sessionID: sessionID)
                }
            },
            resolve: { reviews.resolve($0.id, round: round.id, in: sessionID) },
            reopen: { reviews.reopen($0.id, round: round.id, in: sessionID) },
            showInDiff: { comment in
                reviews.markRead(comment.id, in: sessionID)
                changesNavigation.showingHistory = false
                changesNavigation.focusedComment = comment.id
                openChange(comment.path, root: comment.root)
            },
            reviewWhatChanged: openChanges,
            checkFixes: {
                guard SessionSecondOpinion.checkFixes(round, checker: checker, session: session,
                                                      runner: runner) else { return }
                changesNavigation.showingHistory = false
                openChanges()
            })
            // Answers read here are read: the thread is open in front of the person.
            .onChange(of: round.unread, initial: true) { _, unread in
                for id in unread { reviews.markRead(id, in: sessionID) }
            }
            // A round whose turn ended while nothing was watching, or before the app was
            // last quit, is settled as soon as it is seen.
            .task(id: "\(round.id)-\(working)") {
                guard !working, !round.isSettled else { return }
                let reply = store.session(sessionID).flatMap { _ in ReviewAnswers.reply(to: round.prompt, in: store.messages(of: sessionID)) }
                await reviews.turnEnded(sessionID, prompt: round.prompt, reply: reply)
            }
    }

    // A turn that committed its work leaves nothing in the working tree, so its review is
    // the range of commits it made instead. Uncommitted work anywhere keeps the review on
    // the working tree, where it can be commented on and committed.
    private func openTurnChanges(_ ending: TurnEnding, in session: ChatSession) async {
        let committed = await GitInspector.turnCommits(roots: store.workingDirectories(for: session),
                                                       startHeads: ending.startHeads)
        guard reviewingEnding == ending.ended else { return }
        guard let committed else {
            changesNavigation.showingHistory = false
            openChanges()
            return
        }
        let history = changesNavigation.history(for: committed.root)
        history.select(committed.head)
        history.parent = committed.start
        changesNavigation.showingHistory = true
        selectWorkspaceRoot(committed.root, in: session)
        openChanges()
    }

    // The picked-out text goes into the draft as a quote and the caret waits below it,
    // so the answer to it is the next thing typed.
    private func reply(_ text: String) {
        runner.composer.editDraft(sessionID) { $0.text = ReplyQuote.appending(text, to: $0.text) }
        transcriptSelection.clear()
        composerFocused = true
    }

    private func previewPage(_ preview: LocalServerPreview, session: ChatSession) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        return LocalServerPreviewPage(previews: previews, preview: preview, session: session,
                                      placeholder: placeholder(state: runner.state(sessionID), agent: session.agent),
                                      openPreview: openPreview,
                                      openChange: { path in
                                          openChange(path, root: projectPath)
                                      },
                                      runInShell: { command in
                                          runInShell(command, directory: projectPath)
                                      },
                                      showInExplorer: showInExplorer,
                                      pageFocused: $previewFocused,
                                      addressFocused: $previewAddressFocused,
                                      onClose: closePreview)
            .environment(\.explorerRoots, explorerRoots(for: session))
    }

    // The right-click menu on one of the user's own prompts. Only prompts that recorded
    // a checkpoint have one - they are the points the conversation can go back to. The
    // entries are built when the menu opens, so a turn starting or ending in the
    // meantime is reflected.
    private func promptMenu(for message: ChatMessage) -> (() -> [MenuEntry])? {
        guard message.role == .user, message.checkpoint != nil else { return nil }
        let store = store
        let runner = runner
        let sessionID = sessionID
        return {
            var actions: [MenuEntry] = []
            if runner.canRewind(to: message.id, sessionID: sessionID) {
                actions.append(.item(
                    "Rewind to here",
                    icon: "arrow.uturn.backward",
                    subtitle: "Discards this prompt and everything after it. The prompt returns to the composer.") {
                    runner.rewind(to: message.id, sessionID: sessionID)
                })
            }
            if store.canForkSession(sessionID, before: message.id) {
                actions.append(.item(
                    "Fork from here",
                    icon: "arrow.triangle.branch",
                    subtitle: "Starts a new session that carries the conversation up to this point.") {
                    guard let fork = store.forkSession(sessionID, before: message.id) else { return }
                    runner.composer.editDraft(fork.id) { draft in
                        draft.text = message.text
                        draft.attachments = (message.attachments ?? []).map {
                            Attachment(url: URL(fileURLWithPath: $0))
                        }
                    }
                })
            }
            let copy = MenuEntry.item("Copy prompt", icon: "doc.on.doc") {
                Pasteboard.copy(message.text)
            }
            guard !actions.isEmpty else { return [copy] }
            return actions + [.separator, copy]
        }
    }

    // Whatever the agent is waiting on sits under the transcript, where the next thing to
    // happen belongs. The turn is parked until it is answered.
    @ViewBuilder private func pendingQuestion(projectPath: String) -> some View {
        if let request = runner.question(sessionID) {
            let session = store.session(sessionID)
            let planID = SessionSecondOpinion.planID(request)
            PermissionCard(request: request,
                           workingDirectories: session.map(store.workingDirectories(for:)) ?? [],
                           projectPath: projectPath,
                           secondOpinion: appSettings.secondOpinionPlacement.showsInMessages
                               ? session.map { session in
                                   {
                                       let messages = store.messages(of: session.id)
                                       guard let plan = SessionSecondOpinion.planSubject(request, in: messages) else { return }
                                       askForSecondOpinion(session, on: plan, anchor: messages.last(where: { !$0.isEmpty })?.id)
                                   }
                               } : nil) { answer in
                engine.answer(request.id, with: answer, in: sessionID)
            }
            .subjectRail(planID != nil && secondOpinion.ask?.stop == .answer
                         && secondOpinion.ask?.chatSubject?.id == planID)
            .id(request.id)
            if let session, let planID, let opinion = runner.opinions.opinion(on: planID, in: sessionID) {
                opinionCard(opinion, session: session)
                    .transition(.fadeIn)
            }
        }
    }

    // A running turn shows the row for as long as it runs, whatever the transcript looks
    // like. A message holds what the model said and the calls it then made, so anything
    // keyed off its text goes dark the moment the model speaks and stays dark for the rest
    // of the turn - which is also when the silence counter is worth the most.
    private func showsThinking(state: SessionState) -> Bool {
        // A parked turn is waiting on the person, not working.
        return switch state {
        case .reconnecting, .stalled:
            false
        default:
            state.isBusy && runner.question(sessionID) == nil
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard transcriptPinnedToBottom else { return }
        // Animating every streamed token makes the transcript jitter, so only whole
        // arrivals - a message, a tool row, a finished line - are worth animating.
        if animated, !reduceMotion {
            withAnimation(Motion.reveal, completionCriteria: .removed) {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            } completion: {
                // The composer and rows can change size while the scroll is moving.
                guard transcriptPinnedToBottom else { return }
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchor, anchor: .bottom)
        }
    }

    // What the transcript is made of, coarsely: how many rows there are, how many lines
    // the streaming message has settled, and the state around them. Tokens landing inside
    // a line change the text but not this, which is what keeps the animation to one beat
    // per addition. The chunk count is the one part that moves with the text, in coarse
    // steps, so a long line can be followed without every token asking for a scroll.
    private struct TranscriptShape: Equatable {
        var messages: Int
        var tools: Int
        var thoughts: Int
        var lines: Int
        var state: SessionState
        var question: String?
        var chunks: Int

        // The shape with the chunk count set aside: what has changed when something whole
        // arrives, and what the transcript's animation is keyed on.
        var settled: TranscriptShape {
            var shape = self
            shape.chunks = 0
            return shape
        }
    }

    private func transcriptShape(_ session: ChatSession, state: SessionState) -> TranscriptShape {
        let text = store.messages(of: session.id).last?.text ?? ""
        return TranscriptShape(messages: store.messages(of: session.id).count,
                               tools: store.messages(of: session.id).last?.tools.count ?? 0,
                               thoughts: store.messages(of: session.id).last?.thinking?.count ?? 0,
                               lines: newlineCount(text),
                               state: state,
                               question: runner.question(sessionID)?.id,
                               chunks: text.utf8.count / 120)
    }

    private func newlineCount(_ text: String) -> Int {
        var count = 0
        for byte in text.utf8 where byte == UInt8(ascii: "\n") { count += 1 }
        return count
    }
}

extension SessionView {
    // The way back from an agent switch marker. It reviews the switch like any other, and
    // is held while a turn runs for the same reason the agent chip is.
    var switchAgentBack: SwitchAgentBack {
        SwitchAgentBack(available: !runner.state(sessionID).isBusy) { [store, runner, dialogs, sessionID] agent in
            AgentSwitchDialog.open(agent, in: sessionID, store: store, runner: runner, dialogs: dialogs)
        }
    }
}

struct SwitchAgentBack {
    let available: Bool
    let action: @MainActor (AgentKind) -> Void
}

extension EnvironmentValues {
    @Entry var switchAgentBack: SwitchAgentBack? = nil
}
