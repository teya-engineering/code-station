import SwiftUI
import StationCore

// The four stops of a swarm's life: its brief, its team, its run and its handover. The
// New swarm dialog and the swarm's room draw the same four, so a swarm reads as one
// thing from the first word of its brief to the result in the chat.
enum SwarmTrack {
    static let runAhead = "Opens when you start the swarm"
    static let handoverAhead = "Opens when the team is done"

    // The dialog fills in the first two stops. The other two lie ahead until it starts
    // the swarm, and the run is at work while the worktree is prepared.
    static func wizard(step: SwarmWizardStep, creating: Bool) -> [StepTrack.Stop] {
        var stops = SwarmWizardStep.allCases.map { item in
            StepTrack.Stop(title: item.title,
                           state: creating || item.rawValue < step.rawValue ? .done : item == step ? .live : .ahead)
        }
        stops.append(StepTrack.Stop(title: "Run", state: creating ? .live : .ahead, busy: creating,
                                    blocked: creating ? nil : runAhead))
        stops.append(StepTrack.Stop(title: "Handover", state: .ahead, blocked: handoverAhead))
        return stops
    }

    // How a started swarm stands, as far as its track shows it.
    struct Room: Equatable {
        // A member waits on the person, or merges are held until they resume.
        var asking = false
        var working = false
        // The team is done and the result can be handed back.
        var ready = false
        var sending = false
        var delivered = false
        var clock = ""
    }

    // The room: the brief and the team are settled and open as pages, the run carries
    // the clock, and the handover opens once the team is done.
    static func room(_ room: Room) -> [StepTrack.Stop] {
        [StepTrack.Stop(title: "Brief", state: .done, hint: "What the team was asked to do"),
         StepTrack.Stop(title: "Team", state: .done, hint: "Everyone in the swarm and what each one is doing"),
         StepTrack.Stop(title: "Run", state: room.ready ? .done : room.asking ? .needsYou : .live,
                        value: room.clock, busy: !room.ready && room.working,
                        hint: "Activity and the talk with the coordinator"),
         StepTrack.Stop(title: "Handover", state: !room.ready ? .ahead : room.delivered ? .done : .live,
                        busy: room.sending, blocked: room.ready ? nil : handoverAhead,
                        hint: "The report and what changed")]
    }
}

// The band under a room's rail. Its track is the way between the room's pages, and its
// far end holds the one thing to do next whatever the swarm's state: stop it, resume it,
// hand its result back or find that result in the chat, with a sentence beside it.
struct SwarmTrackBand: View {
    let data: SwarmRunData
    let swarms: SwarmStore
    let viewInChat: (() -> Void)?

    @Environment(DialogPresenter.self) private var dialogs
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(\.showExternalNote) private var note
    @FocusState private var actionFocused: Bool
    @State private var submitting = false

    private var swarm: Swarm { data.swarm }
    private var playback: SwarmPlayback { data.playback }
    private var review: SwarmReview { playback.review }
    private var delivered: Bool { swarm.handedBackAt != nil }
    private var sending: Bool { submitting || swarms.handingBack.contains(swarm.id) }
    private var paused: Bool {
        !swarm.isFinished && (swarm.mergesHeld == true || swarm.coordinator?.stoppedAt != nil)
    }
    // A turn waiting for an answer can still be stopped.
    private var running: Bool {
        !swarm.isFinished && swarm.live.contains { swarms.state(of: $0) == .active }
    }

    private var summary: SwarmRunSummary {
        SwarmRunSummary(swarm, state: swarms.state, question: runner.question, sending: sending)
    }

    private var stops: [StepTrack.Stop] {
        SwarmTrack.room(.init(asking: !swarm.canHandBack && summary.standing().tone == .needsYou,
                              working: data.members.working > 0,
                              ready: swarm.canHandBack, sending: sending, delivered: delivered,
                              clock: data.log.elapsed(data.log.record.end)))
    }

    var body: some View {
        let page = playback.page(for: swarm)
        let track = StepTrack(stops: stops, selected: page.rawValue) { index in
            guard let target = SwarmPlayback.Page(rawValue: index) else { return }
            playback.open(target, in: swarm)
            AccessibilityNotification.Announcement(target.title).post()
        }
        ViewThatFits(in: .horizontal) {
            // The sentence asks for a column's width and takes what the band has left,
            // so a long one is cut short before it is dropped.
            HStack(spacing: Space.lg) {
                track
                sentence
                    .frame(minWidth: 0, idealWidth: SwarmCanvasMetrics.column, maxWidth: .infinity, alignment: .trailing)
                actions
            }
            HStack(spacing: Space.lg) {
                track
                Spacer(minLength: Space.lg)
                actions
            }
            // A band too narrow for the whole track scrolls it, and keeps the stop of
            // the open page in view as the page or the band's width changes.
            HStack(spacing: Space.md) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { track }
                        .onChange(of: page, initial: true) { _, page in
                            proxy.scrollTo(StepTrack.Place(index: page.rawValue), anchor: .center)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                            proxy.scrollTo(StepTrack.Place(index: page.rawValue), anchor: .center)
                        }
                }
                actions
            }
        }
        .padding(.horizontal, Space.xl)
        .headerBand(height: Theme.subHeaderHeight)
        .motion(Motion.control, value: paused)
        .motion(Motion.control, value: running)
        .motion(Motion.control, value: sending)
        .motion(Motion.control, value: swarm.canHandBack)
        .onChange(of: delivered) { _, done in if done { actionFocused = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(swarm.label), \(summary.standing().words)")
        .accessibilityIdentifier("swarm-track")
    }

    // What the action beside it will do, or how the swarm stands when there is nothing
    // to do.
    @ViewBuilder private var sentence: some View {
        let said = said
        HStack(spacing: Space.sm) {
            if sending && !delivered { LoopSpinner(size: Typography.Size.detail) }
            Text(said.words)
                .font(Typography.detail)
                .foregroundStyle(said.colour)
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .motion(Motion.reveal, value: said.words)
        .accessibilityIdentifier("swarm-track-note")
    }

    private var said: (words: String, colour: Color) {
        if delivered { return (review.impact(of: swarm), Theme.addition) }
        if sending { return ("Handing back…", Theme.secondaryText) }
        if swarm.canHandBack {
            if !review.loading, review.readFailure == nil, !review.projects.isEmpty || swarm.report != nil,
               let reason = review.blocker(for: swarm, in: swarms) {
                return (reason, Theme.attentionText)
            }
            return (review.impact(of: swarm), Theme.secondaryText)
        }
        // A member that waits is named, since the answer is the thing to do next.
        if case .asking = summary.status { return (summary.line, Theme.attentionText) }
        if swarm.mergesHeld == true { return ("Merges are on hold until you resume.", Theme.attentionText) }
        if swarm.coordinator?.stoppedAt != nil {
            return ("Stopped. Nothing is lost, and every member keeps its worktree.", Theme.secondaryText)
        }
        return (summary.standing().words, Theme.secondaryText)
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: Space.md) {
            if swarm.canHandBack {
                if running { stopButton }
                handover
            } else if paused {
                if running { stopButton }
                ActionButton(title: "Resume", tone: .green, icon: "play.fill") {
                    SwarmActions.resume(swarm, swarms: swarms, dialogs: dialogs) { text, icon in note(text, icon) }
                }
                .appTooltip("Ask the coordinator to continue. This grants no permissions.")
                .accessibilityIdentifier("swarm-resume")
                .transition(.opacity)
            } else if running {
                stopButton
            }
        }
    }

    private var stopButton: some View {
        ActionButton(title: "Stop", tone: .outlined, icon: "stop.fill") {
            SwarmActions.confirmStop(swarm, swarms: swarms, dialogs: dialogs) { text, icon in note(text, icon) }
        }
        .appTooltip("Stop every turn in \(swarm.label). The board and what was merged stay.")
        .accessibilityLabel("Stop all turns")
        .accessibilityIdentifier("swarm-stop")
        .transition(.opacity)
    }

    private var handover: some View {
        let blocker = review.blocker(for: swarm, in: swarms)
        let title = delivered ? "View in chat" : sending ? "Handing back…" :
            review.deliveryFailure == nil ? "Hand back to chat" : "Retry handover"
        return ActionButton(title: title, tone: delivered ? .outlined : .green,
                            icon: delivered ? "bubble.left.and.bubble.right" : "arrow.turn.up.left") {
            if delivered { chat() } else { handBack() }
        }
        .focused($actionFocused)
        .overlay(FocusRingStroke(focused: actionFocused))
        .disabled(!delivered && (sending || blocker != nil))
        .appTooltip(delivered ? "Show the handover in chat" : review.impact(of: swarm))
        .accessibilityHint(delivered ? "Reveals the handover in this session" : blocker ?? review.impact(of: swarm))
        .accessibilityIdentifier(delivered ? "swarm-view-in-chat" : "swarm-hand-back")
    }

    private func chat() {
        if let viewInChat { viewInChat() } else { SwarmEvidence.chat.show(data, in: dialogs, settings: settings) }
    }

    private func handBack() {
        guard !sending, review.blocker(for: swarm, in: swarms) == nil else { return }
        let ranges = review.projects.map(\.range)
        submitting = true
        review.deliveryFailure = nil
        Task {
            defer { submitting = false }
            switch await swarms.handBack(swarm.id, reviewed: ranges) {
            case .success:
                note("Handed back to the chat", "checkmark")
                VoiceOver.announce("Handed back to the chat")
            case .failure(let failure):
                review.deliveryFailure = failure.message
                review.refresh += 1
                VoiceOver.announce(failure.message)
            }
        }
    }
}
