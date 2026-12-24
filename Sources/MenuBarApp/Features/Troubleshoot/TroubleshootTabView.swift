import SwiftUI
import StationCore

// The three steps a diagnosis moves through, in the order the track draws them.
enum TroubleshootStep: Int, CaseIterable {
    case brief, investigation, diagnosis

    var title: String {
        switch self {
        case .brief: "Brief"
        case .investigation: "Investigation"
        case .diagnosis: "Diagnosis"
        }
    }
}

// How a case stands, as far as its track shows it.
enum TroubleshootTrack {
    static let investigationAhead = "Starts when you send the brief"
    static let diagnosisAhead = "Written once the agent has found the cause"
    static let diagnosisWaiting = "No diagnosis yet. The agent writes it when a lead holds up."
    static let diagnosisReady = "Ready"

    struct Standing: Equatable {
        // The brief has gone to the agent.
        var sent = false
        var busy = false
        // The agent waits on an answer from the person.
        var asking = false
        var diagnosed = false
        // The report has been opened since the diagnosis was written.
        var read = false
        var handedOff = false
        var clock: String? = nil
    }

    static func stops(_ standing: Standing) -> [StepTrack.Stop] {
        guard standing.sent else {
            return [StepTrack.Stop(title: TroubleshootStep.brief.title, state: .live,
                                   hint: "The problem, the kit and what the agent is told"),
                    StepTrack.Stop(title: TroubleshootStep.investigation.title, state: .ahead,
                                   blocked: investigationAhead),
                    StepTrack.Stop(title: TroubleshootStep.diagnosis.title, state: .ahead,
                                   blocked: diagnosisAhead)]
        }
        // An investigation that stopped with no answer waits on the person to resume it,
        // the same as one whose agent asked a question.
        let investigation: StepTrack.Stop.State = standing.busy
            ? (standing.asking ? .needsYou : .live)
            : (standing.diagnosed ? .done : .needsYou)
        return [StepTrack.Stop(title: TroubleshootStep.brief.title, state: .done,
                               hint: "What the agent started from"),
                StepTrack.Stop(title: TroubleshootStep.investigation.title, state: investigation,
                               value: standing.clock, busy: standing.busy && !standing.asking,
                               hint: "The timeline, the leads and the evidence under each"),
                // A diagnosis is done the moment it is written. Until its report has been
                // opened the stop says so, since the app never opens it for the person.
                StepTrack.Stop(title: TroubleshootStep.diagnosis.title,
                               state: standing.diagnosed ? .done : .ahead,
                               news: standing.diagnosed && !standing.read ? diagnosisReady : nil,
                               blocked: standing.diagnosed ? nil : diagnosisWaiting,
                               hint: "The cause, what it rests on and what to do next")]
    }

    // The step a case opens on when nobody has picked one: the brief until it is sent,
    // then the board, and the diagnosis once the work is over and there is one to read.
    static func opening(_ standing: Standing) -> TroubleshootStep {
        if !standing.sent { return .brief }
        return standing.diagnosed && !standing.busy ? .diagnosis : .investigation
    }

    // The step on show. A pick that cannot be opened yet falls back to the nearest step
    // that can.
    static func shown(_ picked: TroubleshootStep?, _ standing: Standing) -> TroubleshootStep {
        guard let picked else { return opening(standing) }
        if !standing.sent { return .brief }
        if picked == .diagnosis && !standing.diagnosed { return .investigation }
        return picked
    }
}

// What the person has open on one case: the step, the lead and the piece of evidence under
// each lead. It is kept while the app runs, since the pane only keeps the tab on show and a
// case left for Changes would otherwise come back on its first step.
@MainActor
@Observable
final class TroubleshootDesk {
    var step: TroubleshootStep?
    var forward = true
    // The lead whose evidence is on show. `unfiled` stands for the evidence under no lead.
    var lead: String?
    var evidence: [String: String] = [:]
    var showsRuledOut = false
    // The diagnosis whose report was last on show, by when it was written. One written
    // later has not been read yet.
    var openedDiagnosis: Date?

    static let unfiled = "troubleshoot.unfiled"

    @ObservationIgnored private static var desks: [UUID: TroubleshootDesk] = [:]

    static func of(_ sessionID: UUID) -> TroubleshootDesk {
        if let desk = desks[sessionID] { return desk }
        let desk = TroubleshootDesk()
        desks[sessionID] = desk
        return desk
    }

    func open(_ target: TroubleshootStep, from current: TroubleshootStep) {
        forward = target.rawValue >= current.rawValue
        step = target
    }
}

// Troubleshoot as the place a whole case is run: the brief, the investigation board and
// the diagnosis, one step at a time under a track that says where the case stands. The
// conversation with the agent floats over all three once the brief is sent, so a question
// is one click away without leaving the board.
struct TroubleshootTabView: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sessionID: UUID
    // Opens the Chat tab, which a diagnosis only has after the hand-off.
    let openChat: () -> Void

    @State private var note = TransientNote()
    @State private var conversationExpanded = false
    @State private var conversationMinimized = true
    @State private var composerFocused = false
    @State private var promptSentAt: Date?
    @State private var diagnosisRing: Int?
    @State private var rings = 0
    // The ending card is out of the reader's sight, so the band offers what it offers.
    @State private var endingAway = false
    @State private var replyJump: TranscriptJump?

    private var desk: TroubleshootDesk { .of(sessionID) }

    var body: some View {
        if let session = store.session(sessionID) {
            let messages = store.messages(of: sessionID)
            let found = TroubleshootCase.read(messages)
            let standing = standing(session, found)
            let step = TroubleshootTrack.shown(desk.step, standing)
            let run = run(session)
            let ending = TroubleshootEnding.read(run, found: found, messages: messages,
                                                 took: TroubleshootReport.took(session, found, messages: messages),
                                                 read: standing.read)
            VStack(spacing: 0) {
                TroubleshootTrackBand(session: session, found: found, standing: standing, step: step,
                                      actions: TroubleshootTrackBand.actions(standing, step: step, ending: ending,
                                                                             cardInView: !endingAway),
                                      ring: diagnosisRing,
                                      open: { desk.open($0, from: step) },
                                      act: { act($0, session: session, found: found, step: step) })
                    // The kit hangs from the band over the page under it.
                    .zIndex(1)
                GeometryReader { geometry in
                    // A sibling rather than an overlay, so the composer keeps its focus
                    // and the transcript its place while the page under it changes.
                    ZStack(alignment: .bottom) {
                        ZStack {
                            page(step, session: session, found: found, ending: ending)
                                .id(step)
                                .transition(.stepPage(forward: desk.forward, reduceMotion: reduceMotion))
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        if session.isTroubleshooting {
                            DesignConversation(session: session, size: geometry.size,
                                               conversationExpanded: $conversationExpanded,
                                               conversationMinimized: $conversationMinimized,
                                               composerFocused: $composerFocused,
                                               promptSentAt: $promptSentAt,
                                               designEmpty: false, selectionEnabled: false,
                                               placeholder: found.diagnosis != nil ? "Ask a follow-up…"
                                                   : "Ask about the investigation…",
                                               showsDesignAmbition: false,
                                               restingLine: TroubleshootEnding.tabLine(ending, failed: run.failure != nil),
                                               jump: replyJump)
                                .environment(\.openDiagnosis, openDiagnosis)
                                .padding(FloatingConversationLayout.inset(in: geometry.size))
                                .transition(.fadeIn)
                        }
                    }
                }
            }
            .background(Theme.background)
            .headerNote(note, alignment: .top, top: Theme.subHeaderHeight + Space.lg)
            .onAppear {
                // From here the step only changes when the person picks one.
                if desk.step == nil { desk.step = step }
            }
            .onChange(of: step) { endingAway = false }
            // Having the report on show is what reads it. The app never opens it itself.
            .onChange(of: step == .diagnosis ? found.diagnosedAt : nil, initial: true) { _, shown in
                if let shown { desk.openedDiagnosis = shown }
            }
            .onChange(of: found.diagnosedAt) { _, written in
                guard written != nil, step != .diagnosis else { return }
                VoiceOver.announce("The diagnosis is ready")
                // On the board the card says it, or the board says the card is waiting.
                if step != .investigation { pointAtDiagnosis() }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Troubleshoot")
        }
    }

    // What the runner knows about the run, for the ending. Only the last turn's outcome is
    // kept, and only while the app runs.
    private func run(_ session: ChatSession) -> TroubleshootEnding.Run {
        let state = runner.state(sessionID)
        var failure: String?
        if case .failed(let message) = state { failure = message }
        let last = runner.lastTurnEnding(sessionID)
        let asked = runner.question(sessionID).map { request in
            // A call the agent asks leave to make has no question of its own, so the
            // card names the call and what it would do.
            let call = request.subject.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmed.nilIfBlank
            return TroubleshootEnding.Asked(
                words: request.questions.first?.text ?? call.map { "\(request.title): \($0)" } ?? request.title,
                isQuestion: request.isQuestion, at: request.askedAt)
        }
        return .init(sent: session.isTroubleshooting, busy: state.isBusy, asked: asked, failure: failure,
                     stoppedByPerson: last?.outcome == .stopped || runner.canContinueAfterStop(sessionID),
                     lasted: last?.duration)
    }

    // An ending that happened this moment, as opposed to one read back from a transcript
    // that has only now been loaded.
    private func endingIsFresh(_ ending: TroubleshootEnding?) -> Bool {
        if let asked = ending?.asked { return TurnEnding.isFresh(asked.at) }
        return runner.lastTurnEnding(sessionID)?.isFresh() ?? false
    }

    private func standing(_ session: ChatSession, _ found: TroubleshootCase) -> TroubleshootTrack.Standing {
        let busy = runner.state(sessionID).isBusy
        var clock: String?
        if busy, let started = runner.turnStarted(sessionID) {
            clock = TroubleshootClock.elapsed(Date.now.timeIntervalSince(started))
        } else if let took = TroubleshootReport.took(session, found, messages: store.messages(of: sessionID)) {
            clock = TroubleshootClock.elapsed(took)
        }
        return .init(sent: session.isTroubleshooting, busy: busy,
                     asking: runner.question(sessionID) != nil,
                     diagnosed: found.diagnosis != nil,
                     read: TroubleshootEnding.isRead(diagnosedAt: found.diagnosedAt, opened: desk.openedDiagnosis,
                                                     handedOffAt: session.troubleshootHandedOffAt),
                     handedOff: session.troubleshootHandedOffAt != nil,
                     clock: clock)
    }

    @ViewBuilder
    private func page(_ step: TroubleshootStep, session: ChatSession, found: TroubleshootCase,
                      ending: TroubleshootEnding?) -> some View {
        switch step {
        case .brief:
            if session.isTroubleshooting {
                TroubleshootSentBriefPage(session: session, diagnosed: found.diagnosis != nil) {
                    desk.open(found.diagnosis != nil ? .diagnosis : .investigation, from: .brief)
                }
            } else {
                TroubleshootBriefPage(session: session) {
                    desk.open(.investigation, from: .brief)
                }
            }
        case .investigation:
            TroubleshootBoard(session: session, found: found, desk: desk,
                              ending: ending, endingIsFresh: endingIsFresh(ending),
                              ask: { ask($0, quoted: $1) },
                              tell: { tell($0, note: $1) },
                              chooseEnding: { choice in
                                  if let ending { choose(choice, on: ending, session: session, found: found) }
                              },
                              endingAway: { endingAway = $0 },
                              endingWaits: { noteWaiting($0) })
        case .diagnosis:
            if let diagnosis = found.diagnosis {
                TroubleshootDiagnosisPage(session: session, found: found, diagnosis: diagnosis,
                                          note: note,
                                          openEvidence: { open($0, in: found) },
                                          ask: { ask($0, quoted: false) },
                                          fix: { act(.fix, session: session, found: found, step: step) })
            }
        }
    }

    // Opens the board on one piece of evidence, under the lead it is filed with.
    private func open(_ evidence: TroubleshootCase.Evidence, in found: TroubleshootCase) {
        let lead = evidence.leadID ?? TroubleshootDesk.unfiled
        desk.lead = lead
        desk.evidence[lead] = evidence.id
        if found.lead(evidence.leadID)?.state == .ruledOut { desk.showsRuledOut = true }
        desk.open(.investigation, from: .diagnosis)
    }

    // Puts a question in the conversation's field and opens it, so the person finishes
    // the thought and sends it themselves.
    private func ask(_ text: String, quoted: Bool) {
        runner.composer.editDraft(sessionID) { draft in
            if quoted {
                draft.text = ReplyQuote.appending(text, to: draft.text)
            } else {
                draft.text = draft.text.isBlank ? text : draft.text.trimmed + "\n\n" + text
            }
        }
        conversationMinimized = false
        composerFocused = true
    }

    // Opens the conversation at its folded size with the field ready, which is where an
    // answer or a follow-up is typed.
    private func openConversation() {
        conversationExpanded = false
        conversationMinimized = false
        composerFocused = true
    }

    // The report, from the pointer a diagnosis leaves in the conversation. The panel is
    // put away so the report under it can be read.
    private var openDiagnosis: DiagnosisOpen {
        DiagnosisOpen(sessionID: sessionID) {
            let desk = TroubleshootDesk.of(sessionID)
            desk.open(.diagnosis, from: desk.step ?? .investigation)
            conversationExpanded = false
            conversationMinimized = true
            composerFocused = false
        }
    }

    // What the ending card asks for. Its quiet action always leads to the conversation.
    private func choose(_ choice: TroubleshootEndingCard.Choice, on ending: TroubleshootEnding,
                        session: ChatSession, found: TroubleshootCase) {
        switch choice {
        case .main:
            switch ending.action {
            case .readDiagnosis: act(.readDiagnosis, session: session, found: found, step: .investigation)
            case .resume: act(.resume, session: session, found: found, step: .investigation)
            case .retry: act(.retry, session: session, found: found, step: .investigation)
            case .answer: openConversation()
            }
        case .quiet:
            openConversation()
            if ending.quiet == .wholeReply, let reply = ending.replyID {
                replyJump = TranscriptJump(messageID: reply, count: (replyJump?.count ?? 0) + 1)
            }
        }
    }

    // A diagnosis that landed where its card is not: the note says it, and the button
    // the band now holds is ringed once.
    private func pointAtDiagnosis() {
        note.show("The diagnosis is ready", icon: "checkmark.seal")
        guard !reduceMotion else { return }
        rings += 1
        let ring = rings
        diagnosisRing = ring
        // Cleared once it has played, or the button would ring again each time the band
        // takes it back.
        Task {
            try? await Task.sleep(for: .seconds(Motion.jumpHold + Motion.washDuration + Motion.revealDuration))
            if diagnosisRing == ring { diagnosisRing = nil }
        }
    }

    // An ending arrived above a reader who is further down the board. Their own stop
    // has already been answered with a note.
    private func noteWaiting(_ ending: TroubleshootEnding) {
        switch ending.kind {
        case .found: if !ending.read { pointAtDiagnosis() }
        case .stoppedByYou: break
        case .reply, .question, .failed:
            note.show(ending.title, icon: ending.symbol ?? "arrow.up")
            VoiceOver.announce(ending.title)
        }
    }

    // Sends the agent something the board itself said, such as a lead to check as well.
    private func tell(_ text: String, note words: String) {
        runner.send(text, sessionID: sessionID)
        note.show(words, icon: "arrow.up.message")
        VoiceOver.announce(words)
    }

    private func act(_ action: TroubleshootTrackBand.Action, session: ChatSession,
                     found: TroubleshootCase, step: TroubleshootStep) {
        switch action {
        case .stop:
            runner.stop(sessionID)
            note.show("Stopped. Ask something, or resume, to carry on.", icon: "stop.fill")
            VoiceOver.announce("Stopped")
        case .resume, .retry:
            if !runner.continueAfterStop(sessionID), !runner.continueAfterFailure(sessionID) {
                runner.send("Carry on with the diagnosis from where you stopped.", sessionID: sessionID)
            }
            if action == .retry {
                note.show("Trying again", icon: "arrow.clockwise")
                VoiceOver.announce("Trying again")
            } else {
                note.show("Carrying on from where it stopped", icon: "play.fill")
                VoiceOver.announce("Carrying on")
            }
        case .answer:
            openConversation()
        case .readDiagnosis:
            desk.open(.diagnosis, from: step)
        case .openChat:
            openChat()
        case .fix:
            if session.troubleshootHandedOffAt != nil { openChat() } else { confirmHandOff(session, found) }
        }
    }

    // MARK: - Hand-off

    // A diagnosis only reads. Drafting the fix is where that ends, so it is asked for by
    // name, with what changes and what stays said one row each.
    private func confirmHandOff(_ session: ChatSession, _ found: TroubleshootCase) {
        let project = store.project(session.projectID)?.name
        let place = session.troubleshootEnvironment.map { name in
            TroubleshootEnvironment.all.first { $0.name == name }?.title ?? name
        }
        dialogs.show(.impact(
            "Let the agent edit files and draft the fix?",
            message: "So far the agent was told to only read. To draft the fix it needs to edit files in this project.",
            subject: project.map { Dialog.Impact.Subject(name: $0) },
            rows: [
                .init(title: "The agent may edit files in \(project ?? "this project")",
                      detail: "How much it asks first is set by the shield in Chat.", icon: "plusminus"),
                .init(title: "The session gets a Chat tab, with the fix request ready to send",
                      detail: "Nothing is sent until you press send.", icon: "bubble.left.and.bubble.right"),
                .init(title: "The diagnosis and its \(counted(found.evidence.count, "piece")) of evidence",
                      detail: "They stay on this tab.", kept: true),
                .init(title: "\(place ?? "Every environment") untouched",
                      detail: "Drafting the fix deploys nothing and rolls nothing back.", kept: true),
            ],
            action: "Draft the fix", kind: .primary) {
                handOff(found)
            })
    }

    private func handOff(_ found: TroubleshootCase) {
        guard let diagnosis = found.diagnosis else { return }
        store.handOffTroubleshooting(sessionID)
        store.append(ChatMessage(role: .system,
                                 text: "The agent may now edit files in this project."),
                     to: sessionID)
        // A request already being written is the person's own, and stays.
        runner.composer.editDraft(sessionID) { draft in
            if draft.text.isBlank { draft.text = TroubleshootReport.fixRequest(diagnosis) }
        }
        conversationMinimized = true
        openChat()
    }
}

// The band under the tabs. Its track is the way between the three steps. Beside it the
// case is read in one line: where, that the agent only reads, since when, how much was
// found and the kit it went with. Its far end holds the one thing to do next, unless the
// ending card on the board is in view and already holds it.
struct TroubleshootTrackBand: View {
    enum Action: Equatable { case stop, resume, retry, answer, readDiagnosis, fix, openChat }

    // What the band offers. A turn that runs can be stopped. Past that there is one main
    // action on screen at a time: the ending card's while the card is in view, and the
    // band's once the card is scrolled away, folded to its row or on another step. On the
    // report itself the next thing is the fix.
    static func actions(_ standing: TroubleshootTrack.Standing, step: TroubleshootStep,
                        ending: TroubleshootEnding?, cardInView: Bool) -> [Action] {
        var actions: [Action] = standing.busy ? [.stop] : []
        let carded = step == .investigation && cardInView
            && ending.map { !($0.kind == .found && $0.read) } == true
        if standing.diagnosed && step == .diagnosis {
            actions.append(standing.handedOff ? .openChat : .fix)
        } else if let ending, ending.action != .readDiagnosis {
            if !carded { actions.append(TroubleshootTrackBand.action(for: ending.action)) }
        } else if standing.diagnosed {
            if !carded { actions.append(.readDiagnosis) }
        }
        return actions
    }

    private static func action(for main: TroubleshootEnding.Action) -> Action {
        switch main {
        case .readDiagnosis: .readDiagnosis
        case .resume: .resume
        case .retry: .retry
        case .answer: .answer
        }
    }

    @Environment(ConfigStore.self) private var configs
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: ChatSession
    let found: TroubleshootCase
    let standing: TroubleshootTrack.Standing
    let step: TroubleshootStep
    let actions: [Action]
    let ring: Int?
    let open: (TroubleshootStep) -> Void
    let act: (Action) -> Void

    @State private var showsKit = false
    @State private var kitZone = ClickAwayZone()

    private var sources: [TroubleshootSource] {
        TroubleshootSource.all(for: session.agent, servers: configs.servers,
                               claude: claude, codex: codex, copilot: copilot)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(reading(place: true, window: true))
            row(reading(place: true, window: false))
            row(reading(place: false, window: false))
            // A band too narrow for the whole track scrolls it, and keeps the stop of the
            // open step in view.
            HStack(spacing: Space.md) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { track }
                        .onChange(of: step, initial: true) { _, step in
                            proxy.scrollTo(StepTrack.Place(index: step.rawValue), anchor: .center)
                        }
                }
                actionButtons
            }
        }
        .padding(.horizontal, Space.xl)
        .headerBand(height: Theme.subHeaderHeight)
        .overlay(alignment: .bottomTrailing) { kitPanel }
        .motion(Motion.control, value: standing)
        .motion(Motion.control, value: step)
        .motion(Motion.reveal, value: actions)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diagnosis, \(TroubleshootTrack.stops(standing)[step.rawValue].word)")
    }

    private func row(_ reading: some View) -> some View {
        HStack(spacing: Space.lg) {
            track
            Spacer(minLength: Space.md)
            reading
            actionButtons
        }
    }

    // The clock only moves while the agent works, so the band is only redrawn each second
    // for as long as that.
    @ViewBuilder private var track: some View {
        if standing.busy {
            TimelineView(.periodic(from: .now, by: 1)) { _ in stepTrack }
        } else {
            stepTrack
        }
    }

    private var stepTrack: some View {
        StepTrack(stops: TroubleshootTrack.stops(standing), selected: step.rawValue) { index in
            guard let target = TroubleshootStep(rawValue: index) else { return }
            open(target)
            AccessibilityNotification.Announcement(target.title).post()
        }
    }

    // MARK: The case in one line

    @ViewBuilder
    private func reading(place: Bool, window: Bool) -> some View {
        if !standing.sent {
            HStack(spacing: Space.sm) {
                Image(systemName: "lock")
                Text("Nothing is sent until you start")
            }
            .font(Typography.detail)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: Space.md) {
                if place {
                    Text(placeTitle)
                        .font(Typography.label)
                        .lineLimit(1)
                        .fixedSize()
                }
                if !standing.handedOff {
                    ShieldPill(tone: .plans, title: "Told to only read", standing: true)
                        .appTooltip("The agent is told to only read. The app does not block it, so keep an eye on what it runs. Draft the fix in Chat to end that.")
                        .accessibilityLabel("Told to only read")
                }
                if window, let asked = session.troubleshootTimeWindow {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "clock")
                        Text(asked).lineLimit(1)
                    }
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
                Text("\(found.evidence.count) found")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .motion(Motion.pop, value: found.evidence.count)
                    .fixedSize()
                    .accessibilityLabel("\(counted(found.evidence.count, "piece")) of evidence found")
                kitButton
            }
        }
    }

    private var placeTitle: String {
        guard let name = session.troubleshootEnvironment else { return "Any environment" }
        return TroubleshootEnvironment.all.first { $0.name == name }?.title ?? name
    }

    // MARK: The kit

    private var kitWord: String {
        guard let sent = session.troubleshootBrief else { return "Kit" }
        let servers = sent.mcpServersEnabled
            ? (sent.sources.isEmpty && sent.sourcesLeftBehind.isEmpty
               ? "\(session.agent.title)’s servers"
               : "\(sent.sources.count) of \(sent.sources.count + sent.sourcesLeftBehind.count) sources")
            : "no servers"
        return "\(counted(sent.skills.count, "skill")), \(servers)"
    }

    private var kitNeedsLook: Bool {
        guard let sent = session.troubleshootBrief, sent.mcpServersEnabled else { return false }
        let now = sources
        return sent.sources.contains { name in now.first { $0.name == name }?.goes == false }
    }

    private var kitButton: some View {
        Button { showsKit.toggle() } label: {
            HStack(spacing: Space.sm) {
                if kitNeedsLook {
                    CaseMark(state: .attention)
                } else {
                    Image(systemName: "shippingbox")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                }
                Text(kitWord)
                    .font(Typography.detail)
                    .lineLimit(1)
                MenuChevron(size: Typography.Size.micro)
            }
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.md)
            .surface(showsKit ? Theme.field : Theme.card, cornerRadius: Radius.control)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            .hoverLift()
            .motion(Motion.control, value: showsKit)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .clickAwayMember(kitZone)
        .accessibilityLabel("Kit: \(kitWord)")
        .accessibilityValue(showsKit ? "Shown" : "Hidden")
    }

    @ViewBuilder private var kitPanel: some View {
        ZStack {
            if showsKit {
                VStack(alignment: .leading, spacing: Space.lg) {
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("Kit").font(Typography.title)
                        Text("What the agent has with it. It was set when the brief was sent.")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    TroubleshootSentKit(session: session, sent: session.troubleshootBrief, sources: sources)
                }
                .padding(Space.lg)
                .frame(width: CaseMetrics.popover, alignment: .leading)
                .floatingCard(cornerRadius: Radius.floating)
                .clickAway(kitZone) { showsKit = false }
                .onExitCommand { showsKit = false }
                .transition(.popover(reduceMotion: reduceMotion))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Kit")
            }
        }
        .fixedSize()
        .padding(.trailing, Space.xl)
        // Hangs under the band without taking room in it.
        .alignmentGuide(.bottom) { $0[.top] - Space.sm }
        .motion(Motion.reveal, value: showsKit)
    }

    // MARK: What to do next

    private var actionButtons: some View {
        HStack(spacing: Space.md) {
            ForEach(actions, id: \.self) { action in
                button(action).transition(arrival)
            }
        }
        .fixedSize()
    }

    // An action the band takes on fades in from the far end. One it gives up goes at
    // once, since by then something else on screen holds it.
    private var arrival: AnyTransition {
        .asymmetric(insertion: (reduceMotion ? AnyTransition.opacity
                                : .opacity.combined(with: .offset(x: Space.md))).animation(Motion.reveal),
                    removal: .identity)
    }

    @ViewBuilder
    private func button(_ action: Action) -> some View {
        switch action {
        case .stop:
            ActionButton(title: "Stop", tone: .outlined, icon: "stop.fill") { act(.stop) }
                .appTooltip("Stop the turn. What was found so far stays on the board.")
        case .resume:
            ActionButton(title: "Resume", tone: .green, icon: "play.fill") { act(.resume) }
                .appTooltip("Ask the agent to carry on. It is still told to only read.")
        case .retry:
            ActionButton(title: "Try again", tone: .green, icon: "arrow.clockwise") { act(.retry) }
                .appTooltip("Send the agent back in. It is still told to only read.")
        case .answer:
            ActionButton(title: "Answer", tone: .green) { act(.answer) }
                .appTooltip("Open the conversation, where the agent is waiting on you.")
        case .readDiagnosis:
            ActionButton(title: "Read the diagnosis", tone: .green) { act(.readDiagnosis) }
                .jumpRing(ring, cornerRadius: Radius.control)
        case .openChat:
            ActionButton(title: "Open Chat", tone: .outlined, icon: "bubble.left.and.bubble.right") {
                act(.openChat)
            }
        case .fix:
            ActionButton(title: "Draft the fix in Chat", tone: .green) { act(.fix) }
                .appTooltip("Lets the agent edit files, after a confirm. Nothing is sent until you press send.")
        }
    }
}
