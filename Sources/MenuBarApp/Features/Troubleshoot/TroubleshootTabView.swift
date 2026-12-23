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

    struct Standing: Equatable {
        // The brief has gone to the agent.
        var sent = false
        var busy = false
        // The agent waits on an answer from the person.
        var asking = false
        var diagnosed = false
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
                StepTrack.Stop(title: TroubleshootStep.diagnosis.title,
                               state: !standing.diagnosed ? .ahead : standing.handedOff ? .done : .live,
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

    private var desk: TroubleshootDesk { .of(sessionID) }

    var body: some View {
        if let session = store.session(sessionID) {
            let found = TroubleshootCase.read(store.messages(of: sessionID))
            let standing = standing(session, found)
            let step = TroubleshootTrack.shown(desk.step, standing)
            VStack(spacing: 0) {
                TroubleshootTrackBand(session: session, found: found, standing: standing, step: step,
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
                            page(step, session: session, found: found)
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
                                               placeholder: "Ask about the investigation…",
                                               showsDesignAmbition: false)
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
            .onChange(of: found.diagnosis != nil) { _, diagnosed in
                guard diagnosed, step != .diagnosis else { return }
                diagnosisRing = (diagnosisRing ?? 0) + 1
                note.show("The diagnosis is ready", icon: "checkmark.seal")
                VoiceOver.announce("The diagnosis is ready")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Troubleshoot")
        }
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
                     handedOff: session.troubleshootHandedOffAt != nil,
                     clock: clock)
    }

    @ViewBuilder
    private func page(_ step: TroubleshootStep, session: ChatSession, found: TroubleshootCase) -> some View {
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
                              ask: { ask($0, quoted: $1) },
                              tell: { tell($0, note: $1) })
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
        case .resume:
            if !runner.continueAfterStop(sessionID) {
                runner.send("Carry on with the diagnosis from where you stopped.", sessionID: sessionID)
            }
            note.show("Carrying on from where it stopped", icon: "play.fill")
            VoiceOver.announce("Carrying on")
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
// found and the kit it went with. Its far end holds the one thing to do next.
struct TroubleshootTrackBand: View {
    enum Action { case stop, resume, readDiagnosis, fix, openChat }

    @Environment(ConfigStore.self) private var configs
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: ChatSession
    let found: TroubleshootCase
    let standing: TroubleshootTrack.Standing
    let step: TroubleshootStep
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
                actions
            }
        }
        .padding(.horizontal, Space.xl)
        .headerBand(height: Theme.subHeaderHeight)
        .overlay(alignment: .bottomTrailing) { kitPanel }
        .motion(Motion.control, value: standing)
        .motion(Motion.control, value: step)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diagnosis, \(TroubleshootTrack.stops(standing)[step.rawValue].word)")
    }

    private func row(_ reading: some View) -> some View {
        HStack(spacing: Space.lg) {
            track
            Spacer(minLength: Space.md)
            reading
            actions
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

    @ViewBuilder private var actions: some View {
        HStack(spacing: Space.md) {
            if standing.busy {
                ActionButton(title: "Stop", tone: .outlined, icon: "stop.fill") { act(.stop) }
                    .appTooltip("Stop the turn. What was found so far stays on the board.")
                    .transition(.opacity)
            } else if standing.sent && !standing.diagnosed {
                ActionButton(title: "Resume", tone: .green, icon: "play.fill") { act(.resume) }
                    .appTooltip("Ask the agent to carry on. It is still told to only read.")
                    .transition(.opacity)
            }
            if standing.diagnosed {
                if step != .diagnosis {
                    ActionButton(title: "Read the diagnosis", tone: .green) { act(.readDiagnosis) }
                        .jumpRing(ring, cornerRadius: Radius.control)
                        .transition(.opacity)
                } else if standing.handedOff {
                    ActionButton(title: "Open Chat", tone: .outlined, icon: "bubble.left.and.bubble.right") {
                        act(.openChat)
                    }
                    .transition(.opacity)
                } else {
                    ActionButton(title: "Draft the fix in Chat", tone: .green) { act(.fix) }
                        .appTooltip("Lets the agent edit files, after a confirm. Nothing is sent until you press send.")
                        .transition(.opacity)
                }
            }
        }
        .fixedSize()
    }
}
