import SwiftUI
import StationCore

// The second step of a case: what happened on one line of time, the leads the agent is
// following, and the evidence under whichever lead is picked. Once the agent is no longer
// working, a card at the top says how the run ended. Everything on it is read off the
// transcript, so the board fills as the agent works and never says more than the
// conversation does.
struct TroubleshootBoard: View {
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let session: ChatSession
    let found: TroubleshootCase
    @Bindable var desk: TroubleshootDesk
    // How the run ended, for the card at the top. Nil while the agent works.
    var ending: TroubleshootEnding? = nil
    // The ending has only just happened, so its card lands instead of simply being there.
    var endingIsFresh = false
    // Puts words in the conversation's field: the text, and whether it goes in as a quote.
    let ask: (String, Bool) -> Void
    // Sends the agent a message straight away, with the note that says so.
    let tell: (String, String) -> Void
    var chooseEnding: (TroubleshootEndingCard.Choice) -> Void = { _ in }
    // Told whether the card is out of the reader's sight, which is when the band has to
    // offer what the card offers.
    var endingAway: (Bool) -> Void = { _ in }
    // Told when an ending arrives out of the reader's sight.
    var endingWaits: (TroubleshootEnding) -> Void = { _ in }

    // Where the card stands against the reader's place on the board.
    @State private var place = TroubleshootEndingPlace()
    @State private var endingHeight: CGFloat = 0
    @State private var scroll = Scroll()

    // How far the board is scrolled. Kept out of the view's state, so scrolling does not
    // draw the board again.
    private final class Scroll { var offset: CGFloat = 0 }

    @State private var width: CGFloat = 0
    @State private var showsWhy = false
    @State private var suggesting = false
    @State private var suggestion = ""
    @FocusState private var suggestionFocused: Bool

    private var busy: Bool { runner.state(session.id).isBusy }

    // The lead whose evidence is on show: the one picked, or the first that still stands.
    // Evidence under no lead has a place of its own, so it can be picked like a lead.
    private var pickedLead: String? {
        if let picked = desk.lead {
            if picked == TroubleshootDesk.unfiled, !found.unfiled.isEmpty { return picked }
            if found.lead(picked) != nil { return picked }
        }
        return found.standing.first?.id ?? found.ruledOut.first?.id
            ?? (found.unfiled.isEmpty ? nil : TroubleshootDesk.unfiled)
    }

    private func evidence(under lead: String) -> [TroubleshootCase.Evidence] {
        lead == TroubleshootDesk.unfiled ? found.unfiled : found.evidence(under: lead)
    }

    private func pickedEvidence(under lead: String) -> TroubleshootCase.Evidence? {
        let filed = evidence(under: lead)
        return filed.first { $0.id == desk.evidence[lead] } ?? filed.first
    }

    var body: some View {
        let lead = pickedLead
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                endingSlot
                VStack(alignment: .leading, spacing: Space.xl) {
                    timelineCard(lead)
                    if width >= CaseMetrics.columns {
                        HStack(alignment: .top, spacing: Space.xl) {
                            leadsColumn(lead).frame(width: CaseMetrics.leadsWidth)
                            evidenceColumn(lead)
                        }
                    } else {
                        leadsColumn(lead)
                        evidenceColumn(lead)
                    }
                }
            }
            .frame(maxWidth: CaseMetrics.reportWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Space.xxxl)
            .padding(.bottom, FloatingConversationLayout.minimizedListGutter)
            .smoothlyResizes(when: EndingRoom(arrival: ending?.arrival, landing: place.landing,
                                              held: place.held, pinned: place.pinned != nil))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            scroll.offset = offset
            followReader()
        }
        .onChange(of: endingHeight) { followReader() }
        .onChange(of: ending?.arrival) { old, new in
            let unseen = place.arrived(new, replacing: old, fresh: endingIsFresh)
            if unseen, let ending { endingWaits(ending) }
        }
        .onChange(of: place.away, initial: true) { _, away in endingAway(away) }
        // A drawing's own "ask" button sends at once, and the answer lands in the
        // conversation, which may be put away. The note is the trace the click leaves.
        .environment(\.askAgent, AgentAsk(sessionID: session.id) { text in
            tell(text, "Asked the agent. The answer will show up in the conversation.")
        })
    }

    // MARK: - How the run ended

    // What the room the card takes depends on, so the board opens and closes that room
    // in one movement.
    private struct EndingRoom: Equatable {
        let arrival: TroubleshootEnding.Arrival?
        let landing: Int?
        let held: Bool
        let pinned: Bool
    }

    // The card and the gap under it, as one part, so the rest of the board does not move
    // when there is no card.
    private var endingSlot: some View {
        VStack(spacing: 0) {
            if let ending, !place.held {
                TroubleshootEndingCard(ending: ending, landing: place.landing, choose: chooseEnding)
                    .padding(.bottom, Space.xl)
                    .id(place.landing)
                    .transition(.unfold(reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: place.pinned, alignment: .top)
        // A card that outgrows the room held for it is cut there. Left alone otherwise,
        // so a card settling into place is not cut at its own edge.
        .clipShape(Rectangle().inset(by: place.pinned == nil ? -Space.xxxl : 0))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { endingHeight = $0 }
    }

    // Scrolling reports far more often than the card's standing changes, so the board is
    // only drawn again when it does.
    private func followReader() {
        var next = place
        next.follow(offset: scroll.offset, height: endingHeight)
        if next != place { place = next }
    }

    // MARK: - Timeline

    private func timelineCard(_ lead: String?) -> some View {
        let timeline = TroubleshootTimeline(found.evidence)
        let picked = lead.flatMap { pickedEvidence(under: $0) }
        return VStack(alignment: .leading, spacing: Space.lg) {
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                Text("What happened").font(Typography.title)
                Spacer(minLength: Space.sm)
                if timeline.range != nil {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "arrow.left.and.right")
                        Text("Drag to ask about a stretch")
                    }
                    .font(Typography.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                }
            }
            if let range = timeline.range {
                IncidentTimeline(
                    range: range, flags: timeline.flags, lanes: timeline.lanes,
                    marks: timeline.marks.map { mark in
                        .init(id: mark.id, number: mark.number, from: mark.from, to: mark.to,
                              lit: lead == nil || (mark.leadID ?? TroubleshootDesk.unfiled) == lead)
                    },
                    picked: picked?.id,
                    clock: { TroubleshootClock.time($0) },
                    pick: { id in pick(evidence: id) },
                    ask: { stretch in
                        ask("What happened between \(TroubleshootClock.time(stretch.lowerBound)) and \(TroubleshootClock.time(stretch.upperBound))?", false)
                    })
                    .transition(.fadeIn)
            } else {
                HStack(spacing: Space.md) {
                    if busy { LoopSpinner(size: Typography.Size.detail) }
                    Text(busy ? "The timeline appears once the agent pulls its first chart, trace or logs."
                              : "Nothing with a time on it yet. A chart, a trace or log lines put the first mark here.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: CaseMetrics.timelineLane, alignment: .leading)
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .motion(Motion.reveal, value: timeline.range == nil)
    }

    private func pick(evidence id: String) {
        guard let piece = found.evidence.first(where: { $0.id == id }) else { return }
        let lead = piece.leadID ?? TroubleshootDesk.unfiled
        desk.lead = lead
        desk.evidence[lead] = id
        if found.lead(piece.leadID)?.state == .ruledOut { desk.showsRuledOut = true }
    }

    // MARK: - Leads

    private func leadsColumn(_ picked: String?) -> some View {
        let standing = found.standing
        let ruledOut = found.ruledOut
        let supported = standing.filter { $0.state == .supported }.count
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Text("Leads").font(Typography.title)
                WhyButton(label: "What is a lead?", isOpen: $showsWhy) { leadExplainer }
                Spacer(minLength: Space.sm)
                if !found.leads.isEmpty {
                    Text("\(supported) supported, \(standing.count - supported) open")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .motion(Motion.pop, value: supported)
                }
            }
            .frame(minHeight: ControlHeight.md)
            // The explainer hangs over the cards under it.
            .zIndex(1)

            if found.leads.isEmpty {
                emptyNote(icon: "lightbulb", title: "No leads yet",
                          detail: "The agent writes one down as soon as it has a suspicion. You can suggest one too.")
            }
            ForEach(standing) { lead in
                leadCard(lead, picked: picked)
                    .transition(.fadeIn)
            }
            if !found.unfiled.isEmpty {
                LeadCard(title: "Other findings",
                         why: found.leads.isEmpty ? "The agent filed these under no lead."
                                                  : "Evidence the agent filed under no lead.",
                         standing: .unfiled, count: found.unfiled.count,
                         selected: picked == TroubleshootDesk.unfiled) {
                    desk.lead = TroubleshootDesk.unfiled
                }
                .transition(.fadeIn)
            }
            suggestSlot
            if !ruledOut.isEmpty {
                DisclosureHeader(isExpanded: $desk.showsRuledOut,
                                 show: "Show the leads that were ruled out",
                                 hide: "Hide the leads that were ruled out") {
                    HStack(spacing: Space.sm) {
                        Text("Ruled out").font(Typography.label)
                        Text("\(ruledOut.count)")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }
                .padding(.top, Space.sm)
                .accessibilityLabel("Ruled out, \(ruledOut.count)")
                if desk.showsRuledOut {
                    ForEach(ruledOut) { lead in
                        leadCard(lead, picked: picked)
                            .transition(.fold)
                    }
                }
            }
        }
        .motion(Motion.control, value: found.leads)
        .motion(Motion.control, value: desk.showsRuledOut)
        .motion(Motion.reveal, value: suggesting)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Leads")
    }

    private func leadCard(_ lead: TroubleshootCase.Lead, picked: String?) -> some View {
        let standing: LeadCard.Standing = switch lead.state {
        case .checking: .checking
        case .supported: .supported
        case .ruledOut: .ruledOut
        }
        return LeadCard(title: lead.title, why: lead.why, standing: standing,
                        count: found.evidence(under: lead.id).count,
                        selected: picked == lead.id, held: !busy) {
            desk.lead = lead.id
        }
    }

    private var leadExplainer: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("A lead is one thing that could explain the problem. The agent writes each one down, files the evidence it finds under it, and marks it supported or ruled out. Suggest your own and it is checked the same way.")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            legend(.checking, "Checking: the agent is still looking")
            legend(.settled, "Supported: the evidence agrees with it")
            legend(.ruledOut, "Ruled out: the evidence speaks against it")
        }
    }

    private func legend(_ mark: CaseMark.State, _ words: String) -> some View {
        HStack(spacing: Space.md) {
            CaseMark(state: mark, held: true)
            Text(words).font(Typography.caption)
        }
        .accessibilityElement(children: .combine)
    }

    // The person's own lead goes to the agent as a request, and comes back as a lead like
    // any other once the agent writes it down. The transcript stays the only record.
    @ViewBuilder private var suggestSlot: some View {
        if suggesting {
            HStack(spacing: Space.sm) {
                TextField("What should the agent check?", text: $suggestion)
                    .textFieldStyle(.plain)
                    .font(Typography.detail)
                    .focused($suggestionFocused)
                    .onSubmit(suggest)
                    .onExitCommand { suggesting = false }
                    .accessibilityLabel("Suggest a lead")
                ActionButton(title: "Add lead", tone: .green, height: ControlHeight.sm, action: suggest)
                    .disabled(suggestion.isBlank)
            }
            .padding(.horizontal, Space.md)
            .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
            .surface(Theme.field, cornerRadius: Radius.control, border: Theme.accent)
            .transition(.fadeIn)
            .onAppear { suggestionFocused = true }
        } else {
            Button {
                suggesting = true
            } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "plus")
                    Text("Suggest a lead")
                }
                .font(Typography.label)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: ControlHeight.xl)
                .dashedSlot(Theme.border)
                .contentShape(RoundedRectangle(cornerRadius: Radius.control))
                .hoverLift()
            }
            .buttonStyle(.plain)
            .appTooltip("Name something the agent should check. It is added as a lead once the agent takes it up.")
            .transition(.fadeIn)
        }
    }

    private func suggest() {
        let words = suggestion.trimmed
        guard !words.isEmpty else { return }
        tell("Check this lead as well, and write it down as a lead block: \(words)",
             "Asked the agent to check it. It joins the leads once the agent takes it up.")
        suggestion = ""
        suggesting = false
    }

    // MARK: - Evidence

    private func evidenceColumn(_ lead: String?) -> some View {
        // The heading shares the leads heading's height, so the first card on each side
        // starts on the same line.
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Text("Evidence").font(Typography.title)
                Spacer(minLength: Space.sm)
                if let lead, !evidence(under: lead).isEmpty {
                    let count = evidence(under: lead).count
                    Text(lead == TroubleshootDesk.unfiled ? "\(count) under no lead" : "\(count) under this lead")
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .motion(Motion.pop, value: count)
                }
            }
            .frame(minHeight: ControlHeight.md)
            evidenceBody(lead)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Evidence")
    }

    @ViewBuilder
    private func evidenceBody(_ lead: String?) -> some View {
        if let lead {
            let filed = evidence(under: lead)
            let picked = pickedEvidence(under: lead)
            let fetching = busy && (lead == TroubleshootDesk.unfiled || found.lead(lead)?.state == .checking)
                ? TroubleshootCase.fetching(in: store.messages(of: session.id)) : nil
            VStack(alignment: .leading, spacing: Space.lg) {
                leadHeading(lead)
                if !filed.isEmpty || fetching != nil {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: CaseMetrics.stubColumn), spacing: Space.md)],
                              alignment: .leading, spacing: Space.md) {
                        ForEach(filed) { piece in
                            EvidenceStub(number: piece.number, icon: piece.icon, kind: piece.kindWord,
                                         title: piece.title, reading: piece.reading,
                                         thumbnail: piece.sparkline, selected: piece.id == picked?.id) {
                                desk.evidence[lead] = piece.id
                            }
                            .transition(.fadeIn)
                        }
                        if let fetching {
                            EvidenceStubWaiting(title: fetching.title,
                                                detail: "The agent is fetching it from \(fetching.server)")
                                .transition(.fadeIn)
                        }
                    }
                    .motion(Motion.reveal, value: filed.map(\.id))
                    .motion(Motion.reveal, value: fetching)
                }
                if let picked {
                    evidenceCard(picked)
                        .id(picked.id)
                        .transition(.fadeIn)
                } else if fetching == nil {
                    emptyNote(icon: "magnifyingglass", title: "Nothing filed under this lead yet",
                              detail: busy ? "The agent is looking. Anything it finds for or against this lead shows up here."
                                           : "The agent is stopped. Resume it to keep looking for evidence on this lead.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // One lead's evidence gives way to the next at once, and the new one fades in.
            .id(lead)
            .transition(.fadeIn)
            .motion(Motion.reveal, value: picked?.id)
        } else {
            emptyNote(icon: "tray", title: "No evidence yet",
                      detail: "Each trace, log search and chart the agent pulls shows up here, grouped under the lead it belongs to.")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func leadHeading(_ id: String) -> some View {
        if let lead = found.lead(id) {
            let standing: CaseMark.State = switch lead.state {
            case .checking: .checking
            case .supported: .settled
            case .ruledOut: .ruledOut
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    CaseMark(state: standing, held: !busy)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - Space.xxs }
                    Text(lead.title)
                        .font(Typography.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lead.state.word)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                    Spacer(minLength: Space.sm)
                    InlineAskButton(title: "Ask about this lead") {
                        ask("Lead: \(lead.title)", true)
                    }
                    .fixedSize()
                }
                if let why = lead.why {
                    Text(why)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .motion(Motion.control, value: lead.state)
        } else {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Other findings").font(Typography.body.weight(.semibold))
                Text("Evidence the agent filed under no lead.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func evidenceCard(_ piece: TroubleshootCase.Evidence) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                Text("\(piece.number)")
                    .font(Typography.data.weight(.semibold))
                    .foregroundStyle(Theme.onFill)
                    .frame(width: CaseMetrics.stubNumber, height: CaseMetrics.stubNumber)
                    .background(Circle().fill(Theme.accentFill))
                    .accessibilityHidden(true)
                Text(piece.kindWord.uppercased())
                    .capsText()
                    .foregroundStyle(.secondary)
                if let server = piece.server {
                    Text(server)
                        .font(Typography.data)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text("Found \(TroubleshootClock.time(piece.item.date))")
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: Space.sm)
                InlineAskButton(title: "Ask about this") {
                    ask("Evidence \(piece.number), \(piece.kindWord.lowercased()): \(piece.title)", true)
                }
                .fixedSize()
            }
            if let reading = piece.item.tag.reading {
                Text(reading)
                    .font(Typography.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            drawing(piece.item.kind)
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: Radius.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Evidence \(piece.number), \(piece.kindWord): \(piece.title)")
    }

    // Each kind is drawn by the view the transcript already draws it with.
    @ViewBuilder
    private func drawing(_ kind: TroubleshootEvidence.Kind) -> some View {
        switch kind {
        case .trace(let spec):
            TranscriptTraceCard(spec: spec, maxHeight: ScrollCap.tall)
        case .fetchedTrace(let call, let trace):
            TranscriptTraceCard(spec: TranscriptTraceSpec(title: nil, server: call.server,
                                                          omittedSpans: 0, trace: trace),
                                maxHeight: ScrollCap.tall)
        case .logs(let spec):
            GrafanaResultView(source: .init(logs: spec), result: spec.result)
        case .query(let rendering):
            GrafanaResultView(source: .init(call: rendering.call), result: rendering.result)
        case .chart(let spec):
            TranscriptChartView(spec: spec)
        }
    }

    private func emptyNote(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                Image(systemName: icon)
                    .font(Typography.label)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(title).font(Typography.body.weight(.semibold))
            }
            Text(detail)
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashedSlot(Theme.border, cornerRadius: Radius.card)
        .accessibilityElement(children: .combine)
    }
}
