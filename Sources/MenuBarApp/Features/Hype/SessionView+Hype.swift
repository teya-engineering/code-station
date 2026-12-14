import SwiftUI

// Hype mode on the conversation page: the seat that turns it on, its key, and the stage
// that stands in for the transcript while it is on.
extension SessionView {
    var hypeOn: Bool { appSettings.hypeModeEnabled && HypeMode.shared.isOn(sessionID) }

    func toggleHype() {
        let on = !hypeOn
        if on {
            // The stage has no text to search, so an open find is put away first.
            if transcriptFind.isPresented { closeFind() }
            tab = .conversation
            hypeRings = (hypeRings ?? 0) + 1
            if !reduceMotion { launchHypeFlights() }
        } else {
            hypeCoversTranscript = false
            hypeFlights = []
        }
        HypeMode.shared.set(on, for: sessionID)
    }

    // The rows in sight say where they are, and a moment later each flies to its place
    // on the stage, which is opening under them. The files wait for their marks to land.
    private func launchHypeFlights() {
        guard let session = store.session(sessionID) else { return }
        let frames = hypeFlightFrames
        frames.arm()
        hypeStage.arrivals = Motion.hoverDuration + Motion.flightDuration
        Task {
            // One pass of layout, so every armed row has reported.
            try? await Task.sleep(for: .milliseconds(Int(Motion.hoverDuration * 1_000)))
            frames.disarm()
            guard hypeOn else { return }
            let projectPath = store.workingDirectory(for: session) ?? ""
            hypeFlights = HypeFlight.flights(turn: hypeTurn(session, projectPath: projectPath),
                                             frames: frames.frames, stage: hypeStageFrame,
                                             mapFrame: hypeStage.mapFrame, requestFrame: hypeStage.requestFrame)
        }
    }

    // Like Find, the seat has nothing to show while a Design or a running app is on screen.
    func hypeSeat(_ session: ChatSession, showsWord: Bool) -> some View {
        HeaderDockSeat(icon: RailTool.hype.symbol ?? "",
                       word: "Hype",
                       isOpen: hypeOn,
                       showsWord: showsWord,
                       keys: keyBindings.keys(for: .hype)?.parts ?? [],
                       detail: hypeOn ? "The same turn, as text" : "Watch the turn as a live map of the work",
                       hint: "Hype mode",
                       openHint: "Back to the transcript",
                       tool: .hype,
                       action: toggleHype)
            .landingRings(hypeRings, colour: Theme.brand, cornerRadius: Radius.control)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(SecondOpinionAskCard.space))
            } action: { hypeSeatFrame = $0 }
            .disabled(session.isActivelyDesigning || previews.isOpen)
            .accessibilityIdentifier("hype-seat")
    }

    @ViewBuilder var hypeShortcut: some View {
        if appSettings.hypeModeEnabled, tab == .conversation, let session = store.session(sessionID),
           !session.isActivelyDesigning, !previews.isOpen {
            Button("") { toggleHype() }
                .appShortcut(.hype)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    // The transcript stays where it is under the stage, so turning the mode off finds it
    // at its end with nothing to rebuild. It is only hidden once the stage covers it.
    func hypeLayer<Transcript: View>(session: ChatSession, @ViewBuilder transcript: () -> Transcript) -> some View {
        let on = hypeOn
        let seat = CGPoint(x: hypeSeatFrame.midX - hypeStageFrame.minX,
                           y: hypeSeatFrame.midY - hypeStageFrame.minY)
        return ZStack {
            transcript()
                .opacity(on && hypeCoversTranscript ? 0 : 1)
                .allowsHitTesting(!on)
                .accessibilityHidden(on)
            if on {
                hypeStage(session)
                    .transition(.iris(from: seat, reduceMotion: reduceMotion))
            }
            if !hypeFlights.isEmpty {
                HypeFlightLayer(flights: hypeFlights) { landed in
                    if landed.mark == .prompt { hypeStage.plateLandings += 1 }
                    hypeFlights.removeAll { $0.id == landed.id }
                }
            }
        }
        .environment(hypeFlightFrames)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(SecondOpinionAskCard.space))
        } action: { hypeStageFrame = $0 }
        .motion(Motion.stageOpen, value: on)
        .task(id: on) {
            guard on else { return }
            try? await Task.sleep(for: .seconds(Motion.stageOpenDuration))
            if !Task.isCancelled { hypeCoversTranscript = true }
        }
        .onChange(of: transcriptFind.isPresented) { _, presented in
            if presented && hypeOn { toggleHype() }
        }
    }

    private func hypeTurn(_ session: ChatSession, projectPath: String) -> HypeTurn {
        let state = runner.state(sessionID)
        let failed = if case .failed = state { true } else { false }
        let live = HypeTurn.Live(busy: state.isBusy,
                                 failed: failed,
                                 activeTools: Set(runner.runningTools(sessionID).map(\.id)),
                                 runningAgents: runner.runningAgents(sessionID),
                                 question: runner.question(sessionID),
                                 ending: runner.lastTurnEnding(sessionID))
        let stage = hypeStage
        return HypeTurn(messages: store.messages(of: session.id), projectPath: projectPath, live: live) {
            stage.hits(of: $0, projectPath: projectPath)
        }
    }

    private func hypeStage(_ session: ChatSession) -> some View {
        let projectPath = store.workingDirectory(for: session) ?? ""
        let turn = hypeTurn(session, projectPath: projectPath)
        let request = runner.question(sessionID)
        let state = runner.state(sessionID)
        return HypeStage(turn: turn,
                         state: hypeStage,
                         agent: session.agent.title,
                         contextFraction: session.usage?.contextFraction(for: session.agent),
                         projectPath: projectPath,
                         textScale: appSettings.textSize.scale,
                         diff: { hypeDiff(of: $0, in: $1, projectPath: projectPath) },
                         reviewChanges: openChanges,
                         openChange: { openChange($0, root: projectPath) },
                         showInExplorer: { path in
                             let full = path.hasPrefix("/") ? path : (projectPath as NSString).appendingPathComponent(path)
                             if !showInExplorer(URL(fileURLWithPath: full)) {
                                 showRailNote("That file is outside this session's folders")
                             }
                         },
                         allowsReturn: !composerFocused,
                         allow: request.flatMap { request in
                             request.isQuestion ? nil : { runner.answer(request, with: .allowOnce, sessionID: sessionID) }
                         }) {
            if let request {
                PermissionCard(request: request,
                               workingDirectories: store.workingDirectories(for: session),
                               projectPath: projectPath, wrapsActions: true) { answer in
                    runner.answer(request, with: answer, sessionID: sessionID)
                }
                .id(request.id)
            }
        }
        .with(trouble: HypeTrouble(state), canReview: hypeCanReview(session, turn: turn),
              notices: AnyView(VStack(alignment: .leading, spacing: Space.md) {
                  turnNotices(session: session, state: state)
              }))
    }

    // Review is offered when the turn is known to have changed files, or when the working
    // folders hold changes the calls did not report one by one.
    private func hypeCanReview(_ session: ChatSession, turn: HypeTurn) -> Bool {
        turn.snapshot().changedFiles > 0 || store.workingDirectories(for: session)
            .compactMap { gitStats.snapshot(at: $0) }
            .contains { !$0.files.isEmpty }
    }

    // The first lines of what one call changed in one file.
    private func hypeDiff(of eventID: String, in path: String, projectPath: String) -> [ToolPresentation.Line] {
        for message in store.messages(of: sessionID).reversed() {
            guard let node = message.toolTree.first(where: { $0.tool.id == eventID }) else { continue }
            let changes = ToolPresentationCache.presentation(for: node.tool, projectPath: projectPath).changes
            let change = changes.first { path.hasSuffix($0.name) } ?? changes.first
            return Array((change?.lines ?? []).filter { $0.kind != .gap }.prefix(8))
        }
        return []
    }
}
