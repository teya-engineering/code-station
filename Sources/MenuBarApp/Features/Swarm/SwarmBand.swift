import SwiftUI
import StationCore

// The session handles Escape here before it reaches a running turn.
@MainActor
@Observable
final class SwarmBandModel {
    // What the board was opened on. Each opening has its own serial, so asking for the
    // same post twice brings it into view twice.
    struct Board: Equatable {
        // The id of the line on the board to bring into view.
        var row: String?
        // A member whose rows stay lit while the rest dim.
        var member: String?
        var serial = 0
    }

    // How far the band has got in going up in smoke, once the person has ended the swarm.
    enum Ending: Equatable {
        // The band is hidden and the front is burning across its picture.
        case burning
        // The band is empty and has given its room back to the chat.
        case folded
    }

    // What the smoke is drawn from: a picture of the band, how tall it stood, and where
    // each head was.
    struct Smoke {
        var picture: CGImage
        var height: CGFloat
        var bursts: [SmokeAway.Burst]
    }

    // A brief on its way between the band it was written in and the Swarm seat that keeps
    // it, as a diamond. Both points are in the space the session's header and pages share.
    struct BriefFlight: Equatable {
        let id = UUID()
        var from: CGPoint
        var to: CGPoint
        var duration: TimeInterval
        var delay: TimeInterval = 0
    }

    private(set) var teamOpen = false
    private(set) var picked: String?
    private(set) var board: Board?
    private(set) var ending: Ending?
    private(set) var smoke: Smoke?
    // The person ended the swarm from this band, so the band says so once it is gone.
    private(set) var owesEndNote = false
    private(set) var briefFlight: BriefFlight?
    // The brief is in the air, so neither the seat nor the band's field shows it yet.
    private(set) var briefAloft = false
    // Counts each time something comes back to the Swarm seat, so its glyph can answer.
    private(set) var seatHops = 0
    private var serial = 0
    private var burning: Task<Void, Never>?
    private var carrying: Task<Void, Never>?

    var hasSurface: Bool { teamOpen || picked != nil || board != nil }

    // The swarm is being ended. With a picture of the band to burn, the band goes up in
    // smoke while the members are removed, so the effect never holds the work up.
    func beginEnding(_ smoke: Smoke?) {
        closeAll()
        owesEndNote = true
        guard let smoke else { return }
        self.smoke = smoke
        ending = .burning
        burning?.cancel()
        burning = Task {
            try? await Task.sleep(for: .seconds(Motion.smokeSweepDuration))
            guard !Task.isCancelled else { return }
            ending = .folded
            try? await Task.sleep(for: .seconds(Motion.smokeLife * 2))
            guard !Task.isCancelled else { return }
            self.smoke = nil
        }
    }

    // The swarm could not be ended after all, so the band comes back.
    func cancelEnding() {
        burning?.cancel()
        ending = nil
        smoke = nil
        owesEndNote = false
    }

    // The swarm is gone. Smoke still in the air is left to clear.
    func ended() {
        closeAll()
        ending = nil
    }

    func endNoteShown() { owesEndNote = false }

    // Carries the brief up to the seat when its band is put away, or back down from it.
    // The landing is timed here and not by the drawing, so the seat gets its mark even
    // when nothing is on screen to draw the flight. A brief already in the air is dropped
    // where it was going, so a second click starts from a settled band.
    func carryBrief(from: CGPoint, to: CGPoint, toSeat: Bool, delay: TimeInterval = 0) {
        carrying?.cancel()
        let flight = BriefFlight(from: from, to: to,
                                 duration: toSeat ? Motion.flightHomeDuration : Motion.flightDuration,
                                 delay: delay)
        briefFlight = flight
        briefAloft = true
        carrying = Task {
            try? await Task.sleep(for: .seconds(flight.delay + flight.duration))
            guard !Task.isCancelled else { return }
            briefAloft = false
            if toSeat { seatHops += 1 }
            // The rings where it landed are left to spread.
            try? await Task.sleep(for: .seconds(Motion.ringDuration + Motion.ringGap))
            guard !Task.isCancelled else { return }
            briefFlight = nil
        }
    }

    func dropBrief() {
        carrying?.cancel()
        briefFlight = nil
        briefAloft = false
    }

    func hopSeat() { seatHops += 1 }

    func toggleTeam() {
        picked = nil
        board = nil
        teamOpen.toggle()
    }

    func toggleMember(_ name: String) {
        teamOpen = false
        picked = picked == name ? nil : name
    }

    func closeMember() { picked = nil }

    func openBoard(row: String? = nil, member: String? = nil) {
        teamOpen = false
        serial += 1
        picked = nil
        board = Board(row: row, member: member, serial: serial)
    }

    func toggleBoard() {
        if board == nil { openBoard() } else { board = nil }
    }

    // The top floating surface goes first, then the board.
    func closeTop() {
        if picked != nil { picked = nil } else { closeAll() }
    }

    func closeAll() {
        teamOpen = false
        picked = nil
        board = nil
    }
}

// A session's chat under its swarm band. With no swarm the band is where one is set up.
// In a swarm it shows the team. The band takes a strip across the top and never a column,
// so a swarm does not narrow the chat. Everything the band opens floats over the chat
// from it.
struct SwarmBandHost<Content: View>: View {
    let sessionID: UUID
    let model: SwarmBandModel
    // Where the Swarm seat stands, in the space this view is told of, so the band's floor
    // can flood out from under it.
    let seat: CGRect
    let seatSpace: String
    @ViewBuilder let content: Content

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.showExternalNote) private var showExternalNote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var room = CGSize.zero
    // Where this view starts, in the space the seat is told in.
    @State private var origin = CGPoint.zero
    // The setup band has been closed and is still on its way out.
    @State private var puttingAway = false
    @State private var leaving: Task<Void, Never>?
    // How tall the band stood while the swarm was set up, which the running band opens from.
    @State private var setupHeight: CGFloat?
    @State private var compactSetup = false

    // Room over the band for the smoke to rise into when a swarm is ended.
    private static var smokeRise: CGFloat { SwarmMetrics.band }

    var body: some View {
        let membership = swarms?.membership(of: sessionID)
        let open = swarms?.openDraft(for: sessionID)
        // A band that is being put away keeps its draft on show until it has gone.
        let draft = open ?? (puttingAway && membership == nil ? swarms?.keptDraft(for: sessionID) : nil)
        // A draft that has started keeps the band for a moment to say the team is being
        // briefed, then gives way to the running band.
        let settingUp = draft.map { membership == nil || $0.isBriefing() } ?? false
        let expanded = (open != nil && !compactSetup) || (membership != nil && model.board != nil)
        let seatX = seat.isEmpty ? nil : seat.midX - origin.x
        VStack(spacing: 0) {
            if settingUp, compactSetup, let draft {
                SwarmSetupBand(sessionID: sessionID, draft: draft, room: room, seatX: seatX,
                               leaving: open == nil, holdsBrief: model.briefAloft, expand: { compactSetup = false })
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { setupHeight = $0 }
                    // What hangs from the band is drawn over the chat under it.
                    .zIndex(1)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            } else if let (swarm, member) = membership {
                let folded = model.ending == .folded
                SwarmBand(swarm: swarm, viewer: member, sessionID: sessionID, model: model, room: room,
                          opensFrom: setupHeight, seatX: seatX)
                    // A band going up in smoke is hidden at once and only its picture
                    // burns. It keeps its room until the picture is gone.
                    .opacity(model.ending == nil ? 1 : 0)
                    .allowsHitTesting(model.ending == nil)
                    .frame(height: model.ending == nil ? nil : folded ? 0 : model.smoke?.height, alignment: .top)
                    .accessibilityHidden(model.ending != nil)
                    .zIndex(1)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            content
        }
        .disabled(expanded)
        .accessibilityHidden(expanded)
        .overlay {
            if expanded, let swarms, let session = swarms.store.session(sessionID) {
                SwarmCanvas(session: session, swarms: swarms, model: model, compact: { compactSetup = true })
                    .transition(.popover(reduceMotion: reduceMotion))
            }
        }
        .motion(expanded ? Motion.reveal : Motion.leave, value: expanded)
        .onChange(of: swarms?.pendingBoard, initial: true) { _, target in
            guard target == sessionID, membership != nil else { return }
            swarms?.pendingBoard = nil
            model.openBoard()
        }
        .onChange(of: open?.briefedAt) { _, began in
            if began != nil && !compactSetup {
                model.openBoard()
                swarms?.finishSetup(for: sessionID)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onGeometryChange(for: CGPoint.self) { [seatSpace] in $0.frame(in: .named(seatSpace)).origin } action: { origin = $0 }
        .motion(Motion.leave, value: membership != nil)
        .motion(Motion.leave, value: settingUp)
        .motion(Motion.arrive, value: model.ending)
        .overlay(alignment: .topLeading) {
            if let smoke = model.smoke {
                SmokeAway(picture: smoke.picture,
                          surface: CGRect(x: 0, y: Self.smokeRise, width: room.width, height: smoke.height),
                          bursts: smoke.bursts)
                    .frame(width: room.width, height: Self.smokeRise + smoke.height)
                    .offset(y: -Self.smokeRise)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity.animation(Motion.reveal))
            }
        }
        // A draft left behind by a start nobody watched has done its work.
        .onChange(of: open?.briefedAt != nil && !settingUp, initial: true) { _, stale in
            if stale { swarms?.finishSetup(for: sessionID) }
        }
        .onChange(of: open != nil) { _, isOpen in
            guard membership == nil else { return }
            if isOpen {
                compactSetup = false
                bringBack(open)
            } else { putAway() }
        }
        .onChange(of: draft == nil) { _, closed in
            if closed, membership == nil { setupHeight = nil }
        }
        // The click that ended the swarm did its work outside the band, which is gone,
        // so a note says it once the smoke has cleared.
        .onChange(of: model.owesEndNote && membership == nil && model.smoke == nil, initial: true) { _, due in
            guard due else { return }
            model.endNoteShown()
            showExternalNote("Swarm ended", "checkmark")
        }
        .background {
            // Escape closes what the band has open before it reaches the running turn.
            if model.hasSurface, !expanded, dialogs.current == nil, !menus.isOpen {
                Button("") { model.closeTop() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: membership == nil) { _, ended in
            if ended { model.ended() }
        }
    }
}

extension SwarmBandHost {
    // The glyph of the closed Swarm seat, which is where a kept brief waits.
    private var seatPoint: CGPoint? {
        seat.isEmpty ? nil : CGPoint(x: seat.maxX - HeaderDockSeat.closedWidth / 2, y: seat.midY)
    }

    private var briefPoint: CGPoint {
        CGPoint(x: origin.x + SwarmSetupBand.briefStart.x, y: origin.y + SwarmSetupBand.briefStart.y)
    }

    // The setup was closed with the brief kept. The band stays long enough to be seen
    // going back into the seat it came from, and a brief flies up to it as a diamond.
    private func putAway() {
        leaving?.cancel()
        // A draft that started a swarm is not put away: the running band takes over.
        guard let swarms, swarms.keptDraft(for: sessionID) != nil else { return }
        let keeps = swarms.keepsBrief(for: sessionID)
        AccessibilityNotification.Announcement(keeps ? "Swarm put away. The brief is kept." : "Swarm put away.")
            .post()
        guard !reduceMotion else { return model.dropBrief() }
        puttingAway = true
        if keeps, let seatPoint {
            model.carryBrief(from: briefPoint, to: seatPoint, toSeat: true)
        } else {
            model.dropBrief()
        }
        leaving = Task {
            try? await Task.sleep(for: .seconds(Motion.popDuration))
            guard !Task.isCancelled else { return }
            puttingAway = false
        }
    }

    // The setup was opened again. A brief that was kept comes back down from the seat.
    private func bringBack(_ draft: SwarmDraft?) {
        leaving?.cancel()
        puttingAway = false
        guard let draft, !draft.task.isBlank, draft.briefedAt == nil else { return model.dropBrief() }
        AccessibilityNotification.Announcement("Your brief is back.").post()
        guard !reduceMotion, let seatPoint else { return model.dropBrief() }
        // The diamond sets off once the band has begun to unfold under it.
        model.carryBrief(from: seatPoint, to: briefPoint, toSeat: false, delay: Motion.hoverDuration)
    }
}

// Read each turn once so the totals, roster and actions agree when a question arrives.
struct SwarmBandMembers {
    private(set) var heads: [String: SwarmHeads.Head] = [:]
    private(set) var groups: [SwarmSeatState: [SwarmHeads.Head]] = [:]
    typealias Question = (head: SwarmHeads.Head, request: PermissionRequest)
    private(set) var questions: [Question] = []

    func question(for name: String?) -> Question? {
        if let name, let selected = questions.first(where: { $0.head.member.name == name }) { return selected }
        return questions.first
    }

    let picked: SwarmHeads.Head?
    let working: Int
    let standingBy: Int
    let showsCommands: Bool
    private(set) var canStop = false

    let finished: Bool
    let mergedTotal: Swarm.Merge?
    private(set) var merged: [String] = []
    // A member who has left still belongs in Team and on the board.
    let seats: [Swarm.Seat]

    init(_ swarm: Swarm, viewer: Swarm.Member, picked: String?,
         state: (Swarm.Member) -> Swarm.MemberState, question: (UUID) -> PermissionRequest?,
         face: (Swarm.Member) -> SwarmFace) {
        showsCommands = viewer.role == .coordinator
        finished = swarm.isFinished
        mergedTotal = swarm.mergedTotal
        for member in swarm.members {
            let state = state(member)
            let request = member.removed ? nil : question(member.sessionID)
            let standing = Swarm.Standing(state: state, asking: request != nil)
            let head = SwarmHeads.Head(member: member, face: face(member), standing: standing,
                                       lane: 0, isViewer: member.sessionID == viewer.sessionID)
            if heads[member.name] == nil { heads[member.name] = head }
            groups[SwarmSeatState(head, finished: finished), default: []].append(head)
            if let request { questions.append((head, request)) }
            // A turn waiting for an answer can still be stopped.
            if showsCommands, !finished, state == .active { canStop = true }

            guard member.role != .coordinator else { continue }
            if member.merged != nil { merged.append(member.name) }
        }
        working = groups[.working]?.count ?? 0
        standingBy = groups[.standingBy]?.count ?? 0
        self.picked = if let picked { heads[picked] } else { nil }
        // Keep a large team compact as workers stand down, even just before the last one leaves.
        seats = heads.count > SwarmMetrics.seatLimit ? [] : swarm.seats.filter { [heads] seat in
            guard let name = seat.member else { return true }
            return heads[name]?.standing != .stoodDown
        }
    }
}

struct SwarmBand: View {
    let swarm: Swarm
    let viewer: Swarm.Member
    let sessionID: UUID
    let model: SwarmBandModel
    // The room the band and what hangs from it may take: the whole conversation page.
    let room: CGSize
    // How tall the band stood while this swarm was set up in it. A band that has just
    // started opens from there, so the chat barely moves.
    let opensFrom: CGFloat?
    // The middle of the Swarm seat over the band, which the floor floods out from.
    let seatX: CGFloat?

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plays: [String: HeadPlays] = [:]
    @State private var beads: [Bead] = []
    @State private var leadFlight: Flight?
    @State private var bursts = 0
    @State private var teamX: CGFloat = 0
    @State private var questionX: CGFloat = 0
    @State private var hidesQuestion = false
    @State private var reviewing: String?
    @State private var note = TransientNote()
    // False only for a band that has just been started, until it has opened.
    @State private var arrived: Bool
    // False only for a band that opens on its own, until its floor has flooded out and
    // its rail has drawn. One that opens from setup takes over a floor that is there.
    @State private var surfaced: Bool
    @State private var picture = SurfacePicture()
    @FocusState private var focusedSeat: String?
    @FocusState private var cardFocused: Bool

    nonisolated private static let space = "swarm-band"

    // A post or a merge on its way between two members.
    private struct Bead: Identifiable {
        let id = UUID()
        var arc: PostArc
        var colour: Color
        var diamond = false
        var ring: Color?
        var delay: TimeInterval = 0
    }

    init(swarm: Swarm, viewer: Swarm.Member, sessionID: UUID, model: SwarmBandModel, room: CGSize,
         opensFrom: CGFloat? = nil, seatX: CGFloat? = nil) {
        self.swarm = swarm
        self.viewer = viewer
        self.sessionID = sessionID
        self.model = model
        self.room = room
        self.seatX = seatX
        let fresh = Date().timeIntervalSince(swarm.createdAt) < SwarmBoard.fresh
        self.opensFrom = fresh ? opensFrom : nil
        _arrived = State(initialValue: !fresh)
        _surfaced = State(initialValue: !(fresh && opensFrom == nil))
    }

    private var tucked: Bool { swarms?.isBandTucked(sessionID) == true }

    var body: some View {
        let members = SwarmBandMembers(swarm, viewer: viewer, picked: model.picked,
                                       state: { swarms?.state(of: $0) ?? $0.state(busy: false) },
                                       question: runner.question) { member in
            SwarmFace(member, session: store.session(member.sessionID), avatars: appSettings.agentAvatars)
        }
        let seats = members.seats
        let layout = SwarmBandLayout(width: room.width, seats: seats.count, finished: members.finished, tucked: tucked)
        let question = members.question(for: reviewing)
        let asking = question != nil && !tucked && !hidesQuestion && !model.hasSurface
        VStack(spacing: 0) {
            header(members, layout: layout, question: question, asking: asking)
                .frame(height: layout.showsSeats ? SwarmMetrics.bandSummary : layout.height)
            if layout.showsSeats {
                teamRow(members, layout: layout)
                    .overlay(alignment: .top) { Hairline(Theme.swarmEdge).padding(.horizontal, Space.lg) }
                    .transition(.fold)
            }
        }
        // The last measured seat widths must never set a minimum for the next resize.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: arrived ? layout.height : opensFrom ?? 0, alignment: .top)
        .background(SwarmBandFloor(seatX: seatX, flooded: surfaced))
        .background(SurfacePictureProbe(source: picture))
        .overlay { SwarmBandEdges(drawn: surfaced) }
        .overlay(alignment: .bottom) { Hairline(Theme.swarmEdge) }
        .clipped()
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topLeading) {
            floats(members: members, layout: layout, question: asking ? question : nil)
        }
        .headerNote(note, top: layout.height + Space.sm, trailing: Space.md)
        .motion(tucked ? Motion.leave : Motion.reveal, value: layout.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarm")
        .accessibilityIdentifier("swarm-band")
        .onAppear {
            surfaced = true
            guard !arrived else { return }
            withAnimation(reduceMotion ? nil : Motion.arrive) { arrived = true }
            if opensFrom != nil, !reduceMotion, layout.showsSeats {
                leadFlight = Flight(from: SwarmSetupBand.leadHead, to: layout.headFrame(0))
            }
        }
        .onChange(of: swarm.posts.count) { old, new in
            guard new > old, let post = swarm.posts.last else { return }
            land(post, seats: seats, layout: layout)
        }
        .onChange(of: members.merged) { old, new in
            for name in new where !old.contains(name) { merge(name, seats: seats, layout: layout) }
        }
        .onChange(of: members.finished) { _, finished in
            if finished { bursts += 1 }
        }
        .onChange(of: layout.showsSeats) { _, visible in
            if !visible {
                leadFlight = nil
                beads.removeAll()
            }
        }
        .onChange(of: tucked) { _, tucked in
            model.closeMember()
            hidesQuestion = false
            AccessibilityNotification.Announcement(tucked ? "The band is tucked away" : "The whole band is showing")
                .post()
            if !tucked, !reduceMotion { model.hopSeat() }
        }
        .onChange(of: question?.request.id) { hidesQuestion = false }
        .onChange(of: question?.head.member.name) { _, name in
            if reviewing != name { reviewing = nil }
            hidesQuestion = false
        }
        .onChange(of: model.picked) { old, new in
            if new == nil, let old, !model.hasSurface {
                focusedSeat = layout.showsSeats && seats.contains { $0.member == old } ? old : nil
            }
        }
    }

    private func header(_ members: SwarmBandMembers, layout: SwarmBandLayout,
                        question: SwarmBandMembers.Question?, asking: Bool) -> some View {
        let side = tucked ? ControlHeight.sm : ControlHeight.md
        return HStack(spacing: Space.sm) {
            if members.finished, let total = members.mergedTotal {
                result(members.merged.count, total: total)
                    .transition(.fadeIn)
            } else {
                summary(members)
                    .transition(.fadeIn)
            }
            Spacer(minLength: 0)
            if let first = question {
                let count = members.questions.count
                ActionButton(title: count == 1 ? "1 needs you" : "\(count) need you",
                             tone: .attentionOutlined, height: side, icon: "exclamationmark.circle") {
                    model.closeAll()
                    hidesQuestion = asking
                    if tucked { swarms?.setBandTucked(false, for: sessionID) }
                }
                .appTooltip("@\(first.head.member.name) is waiting for you")
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).midX } action: { questionX = $0 }
                .accessibilityValue(asking ? "Open" : "Closed")
                .accessibilityIdentifier("swarm-questions")
                .transition(.fadeIn)
            }
            ActionButton(title: "Team \(members.heads.count)", tone: model.teamOpen ? .green : .outlined,
                         height: side, icon: "person.2", action: model.toggleTeam)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).midX } action: { teamX = $0 }
                .accessibilityValue(model.teamOpen ? "Open" : "Closed")
                .accessibilityIdentifier("swarm-team-toggle")
            Group {
                if layout.compactControls {
                    GlyphButton(icon: "text.bubble", side: side, active: model.board != nil, raised: true,
                                action: model.toggleBoard)
                } else {
                    ActionButton(title: "Board", tone: model.board == nil ? .outlined : .green,
                                 height: side, icon: "text.bubble", action: model.toggleBoard)
                }
            }
            .appTooltip("Board · \(counted(swarm.posts.count, "post"))")
            .accessibilityLabel("Board")
            .accessibilityValue(model.board == nil ? "Closed" : "Open")
            .accessibilityIdentifier("swarm-board-toggle")
            if members.showsCommands && !tucked {
                commands(members, layout: layout, side: side)
            }
        }
        .padding(.leading, Space.pane)
        .padding(.trailing, Space.lg)
        .motion(Motion.control, value: model.teamOpen)
        .motion(Motion.control, value: model.board != nil)
        .motion(Motion.pop, value: members.questions.count)
        .motion(Motion.reveal, value: members.finished)
    }

    private func summary(_ members: SwarmBandMembers) -> some View {
        let side = tucked ? ControlHeight.sm : ControlHeight.lg
        return HStack(spacing: Space.md) {
            RailGlyph(tool: .swarm, colour: RailTool.swarm.mark, working: members.working > 0)
                .frame(width: side, height: side)
                .surface(Theme.card, cornerRadius: Radius.control, border: Theme.swarmEdge)
            VStack(alignment: .leading, spacing: Space.xxs) {
                if !tucked {
                    Text(swarm.title)
                        .font(Typography.title)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .appTooltip(swarm.title)
                        .transition(.fadeIn)
                }
                ViewThatFits(in: .horizontal) {
                    readings(members, standby: !tucked, merged: !tucked)
                    readings(members, standby: false, merged: !tucked)
                    readings(members, standby: false, merged: false)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func readings(_ members: SwarmBandMembers, standby: Bool, merged: Bool) -> some View {
        HStack(spacing: Space.md) {
            if members.working > 0 {
                PulsingDot()
            }
            Text("\(members.working) working")
                .contentTransition(.numericText(value: Double(members.working)))
            if standby, members.standingBy > 0 {
                StatusDot()
                Text("\(members.standingBy) standing by")
                    .contentTransition(.numericText(value: Double(members.standingBy)))
            }
            if merged, !members.merged.isEmpty {
                StatusDot()
                Text("\(members.merged.count) merged")
                    .contentTransition(.numericText(value: Double(members.merged.count)))
            }
        }
        .font(Typography.caption)
        .monospacedDigit()
        .foregroundStyle(Theme.secondaryTextOnWash)
        .lineLimit(1)
        .fixedSize()
    }

    private func result(_ merged: Int, total: Swarm.Merge) -> some View {
        Button { model.openBoard(row: Loom.receiptID) } label: {
            HStack(spacing: Space.md) {
                Image(systemName: "checkmark")
                    .font(Typography.label)
                    .foregroundStyle(Theme.onFill)
                    .frame(width: ControlHeight.md, height: ControlHeight.md)
                    .background(Theme.accentFill, in: Circle())
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text("\(counted(merged, "branch", plural: "branches")) merged")
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                    if !tucked {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: Space.md) {
                                Text(counted(total.commits, "commit")).font(Typography.data)
                                    .foregroundStyle(Theme.secondaryTextOnWash)
                                DiffPair(added: total.added, removed: total.removed, onWash: true)
                            }
                            Text(counted(total.commits, "commit")).font(Typography.data)
                        }
                        .lineLimit(1)
                        .transition(.fadeIn)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
        .appTooltip("Show the merge on the board")
        .accessibilityIdentifier("swarm-result")
    }

    @ViewBuilder
    private func commands(_ members: SwarmBandMembers, layout: SwarmBandLayout, side: CGFloat) -> some View {
        if members.finished {
            Group {
                if layout.compactControls {
                    GlyphButton(icon: "xmark", side: side, tint: Theme.warningText, raised: true) {
                        confirmEnd(members, layout: layout)
                    }
                    .appTooltip("End swarm…")
                } else {
                    ActionButton(title: "End swarm…", tone: .caution(marked: true), height: side) {
                        confirmEnd(members, layout: layout)
                    }
                }
            }
            .accessibilityLabel("End swarm")
            .accessibilityIdentifier("swarm-end")
        } else {
            GlyphButton(icon: "ellipsis", side: side, raised: true)
                .appMenu(showsFocusRing: true) {
                    [.item("Stop turns", icon: "stop.fill", iconTint: Theme.deletion, disabled: !members.canStop,
                           help: members.canStop ? "Stop every turn. The swarm stays." : "No turn is running",
                           action: stopTurns),
                     .separator,
                     .item("End swarm…", kind: .destructive, icon: "xmark") {
                         confirmEnd(members, layout: layout)
                     }]
                }
                .appTooltip("Swarm actions")
                .accessibilityLabel("Swarm actions")
                .accessibilityIdentifier("swarm-actions")
        }
    }

    private func teamRow(_ members: SwarmBandMembers, layout: SwarmBandLayout) -> some View {
        HStack(spacing: 0) {
            ForEach(members.seats) { seat in
                Group {
                    if let name = seat.member, let head = members.heads[name] {
                        SwarmBandSeat(head: head, isPicked: model.picked == name, plays: plays[name] ?? HeadPlays(),
                                      drops: Date().timeIntervalSince(head.member.joinedAt) < SwarmBoard.fresh,
                                      hidesHead: leadFlight != nil && head.member.role == .coordinator) {
                            model.toggleMember(name)
                        }
                        .focused($focusedSeat, equals: name)
                    } else {
                        HStack(spacing: Space.md) {
                            GhostHead(colour: Theme.dotOff, role: seat.role.tile, width: SwarmMetrics.seatHead)
                            Text("Awaiting \(seat.role.rawValue)").font(Typography.caption)
                                .foregroundStyle(Theme.secondaryTextOnWash)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, Space.md)
                    }
                }
                .frame(width: layout.seatWidth, alignment: .leading)
                .transition(.fadeIn)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .frame(height: SwarmMetrics.bandTeam)
        .overlay(alignment: .topLeading) {
            sky(seats: members.seats, layout: layout, picked: members.picked)
        }
    }

    private func headFrame(_ name: String, seats: [Swarm.Seat], layout: SwarmBandLayout) -> CGRect? {
        guard layout.showsSeats else { return nil }
        return seats.firstIndex { $0.member == name }.map(layout.headFrame)
    }

    // Use the row's own coordinates so the arcs never cross the header controls.
    private func anchor(_ name: String, seats: [Swarm.Seat], layout: SwarmBandLayout) -> CGPoint? {
        guard let frame = headFrame(name, seats: seats, layout: layout) else { return nil }
        return CGPoint(x: frame.midX, y: frame.minY - SwarmMetrics.bandSummary + Space.xs)
    }

    // MARK: - What a post sets off

    // A post that lands while the band is watched: its author's head hops as a bead is
    // thrown over the heads to everyone it reached, one a step after another, and each
    // of them hops as it lands, or shakes for a problem. A brief's bead is a diamond.
    // The board is a log, so the post is read out too.
    private func land(_ post: Swarm.Post, seats: [Swarm.Seat], layout: SwarmBandLayout) {
        let line = post.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let kind = post.kind.map { $0.title + ". " } ?? ""
        AccessibilityNotification.Announcement(
            "\(kind)@\(post.from) to \(post.to.map { "@" + $0 }.joined(separator: ", ")): \(line)").post()
        guard layout.showsSeats, !reduceMotion else { return }
        plays[post.from, default: HeadPlays()].hops += 1
        let colour = swarm.member(named: post.from)?.agent.tint ?? Theme.dotOff
        let from = anchor(post.from, seats: seats, layout: layout)
        for (order, name) in post.to.enumerated() {
            let delay = Motion.wireStep * Double(order)
            var flight: TimeInterval = 0
            if let from, let to = anchor(name, seats: seats, layout: layout) {
                let arc = PostArc(from: from, to: to)
                flight = Motion.postFlightDuration(over: arc.distance)
                beads.append(Bead(arc: arc, colour: colour, diamond: post.kind == .brief,
                                  ring: post.kind == .problem ? Theme.deletion : nil, delay: delay))
            }
            play(after: delay + flight) {
                if post.kind == .problem {
                    plays[name, default: HeadPlays()].shakes += 1
                } else {
                    plays[name, default: HeadPlays()].hops += 1
                }
            }
        }
    }

    private func merge(_ name: String, seats: [Swarm.Seat], layout: SwarmBandLayout) {
        guard layout.showsSeats, !reduceMotion, let lead = swarm.coordinator,
              let from = headFrame(name, seats: seats, layout: layout),
              let to = headFrame(lead.name, seats: seats, layout: layout) else { return }
        let y = SwarmMetrics.bandTeam - Space.sm
        let arc = PostArc(from: CGPoint(x: from.midX, y: y), to: CGPoint(x: to.midX, y: y), flat: true)
        beads.append(Bead(arc: arc, colour: swarm.member(named: name)?.agent.tint ?? Theme.dotOn, ring: Theme.dotOn))
        play(after: Motion.postFlightDuration(over: arc.distance)) { plays[lead.name, default: HeadPlays()].hops += 1 }
    }

    private func play(after delay: TimeInterval, _ act: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            act()
        }
    }

    private func stopTurns() {
        guard let swarms else { return }
        let stopped = swarms.stopAll(swarm.id)
        guard stopped > 0 else { return }
        model.closeAll()
        let message = "Stopped \(counted(stopped, "turn"))"
        note.show(message, icon: "stop.fill")
        AccessibilityNotification.Announcement(message).post()
    }

    private func confirmEnd(_ members: SwarmBandMembers, layout: SwarmBandLayout) {
        guard let swarms else { return }
        let smoke: SwarmBandModel.Smoke? = reduceMotion ? nil : picture.take().map { picture in
            let bursts = members.seats.compactMap { seat -> SmokeAway.Burst? in
                guard let name = seat.member, let head = members.heads[name],
                      let frame = headFrame(name, seats: members.seats, layout: layout) else { return nil }
                return SmokeAway.Burst(point: CGPoint(x: frame.midX, y: frame.midY), colour: head.face.colour)
            }
            return SwarmBandModel.Smoke(picture: picture, height: layout.height, bursts: bursts)
        }
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(smoke) }, failed: { model.cancelEnding() })
    }

    private func sky(seats: [Swarm.Seat], layout: SwarmBandLayout, picked: SwarmHeads.Head?) -> some View {
        ZStack(alignment: .topLeading) {
            if let picked, !tucked, let from = anchor(picked.member.name, seats: seats, layout: layout) {
                let traded = traded(with: picked.member.name)
                ForEach(Array(traded.keys.sorted().enumerated()), id: \.element) { order, other in
                    if let to = anchor(other, seats: seats, layout: layout) {
                        SwarmTie(arc: PostArc(from: from, to: to), colour: picked.face.colour,
                                 posts: traded[other] ?? 1, order: order)
                    }
                }
                .id(picked.member.name)
                .transition(.opacity.animation(Motion.leave))
            }
            ForEach(beads) { bead in
                PostFlight(arc: bead.arc, colour: bead.colour, diamond: bead.diamond, ring: bead.ring,
                           delay: bead.delay) {
                    beads.removeAll { $0.id == bead.id }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // How many posts a member has traded with each of the others.
    private func traded(with name: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for post in swarm.posts {
            if post.from == name {
                for other in post.to { counts[other, default: 0] += 1 }
            } else if post.to.contains(name) {
                counts[post.from, default: 0] += 1
            }
        }
        return counts
    }

    // MARK: - What hangs from the band

    private func floats(members: SwarmBandMembers, layout: SwarmBandLayout,
                        question: SwarmBandMembers.Question?) -> some View {
        let band = layout.height
        let below = max(room.height - band, 0)
        let available = max(below - Space.xxl, 0)
        return ZStack(alignment: .topLeading) {
            if model.teamOpen || members.picked != nil {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: room.width, height: below)
                    .offset(y: band)
                    .onTapGesture(perform: model.closeTop)
                    .accessibilityHidden(true)
            }
            if model.teamOpen {
                hung(width: SwarmMetrics.teamWidth, under: teamX, edge: Theme.border, band: band) { width in
                    SwarmTeam(members: members, maxHeight: available, pick: model.toggleMember, close: model.closeAll)
                        .frame(width: width)
                        .focusBoundary(active: dialogs.current == nil && !menus.isOpen)
                }
                .transition(.popover(reduceMotion: reduceMotion))
            }
            if let first = question {
                let head = headFrame(first.head.member.name, seats: members.seats, layout: layout)
                hung(width: SwarmMetrics.askCard, under: head?.midX ?? questionX, edge: Theme.attention, band: band) { width in
                    ask(first.request, from: first.head, others: members.questions.count - 1, width: width)
                }
                .id(first.head.member.name)
                .transition(.popover(reduceMotion: reduceMotion))
            }
            if let head = members.picked {
                let frame = headFrame(head.member.name, seats: members.seats, layout: layout)
                hung(width: SwarmMetrics.memberCard, under: frame?.midX ?? teamX, edge: Theme.border, band: band) { width in
                    card(head, width: width)
                }
                .id(head.member.name)
                .transition(.popover(reduceMotion: reduceMotion))
            }
            if let flight = leadFlight, let lead = swarm.coordinator, let head = members.heads[lead.name] {
                HeadFlight(flight: flight, streak: head.face.colour) {
                    leadFlight = nil
                    plays[lead.name, default: HeadPlays()].bobbles += 1
                } content: {
                    BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                               standing: head.tileStanding, width: flight.from.width)
                }
            }
            if bursts > 0, !reduceMotion {
                Confetti(origin: CGPoint(x: Space.pane + ControlHeight.md / 2, y: band / 2))
                    .id(bursts)
            }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .motion(Motion.reveal, value: members.picked?.member.name)
        .motion(Motion.reveal, value: model.teamOpen)
        .motion(Motion.reveal, value: model.board != nil)
        .motion(Motion.arrive, value: question != nil)
    }

    // A card hung under a head, with a notch that points back at it. In a narrow pane it
    // gives up width before it leaves the pane.
    private func hung<Card: View>(width wanted: CGFloat, under centre: CGFloat, edge: Color, band: CGFloat,
                                  @ViewBuilder card: (CGFloat) -> Card) -> some View {
        let width = min(wanted, max(room.width - Space.md * 2, 0))
        let leading = max(Space.md, min(centre - width / 2, room.width - width - Space.md))
        let notch = min(max(centre - leading, Space.xl), max(width - Space.xl, Space.xl))
        return card(width)
            .overlay(alignment: .topLeading) {
                SwarmCardNotch()
                    .fill(Theme.card)
                    .overlay(SwarmCardNotch().stroke(edge))
                    .frame(width: SwarmMetrics.cardNotch.width, height: SwarmMetrics.cardNotch.height)
                    .offset(x: notch - SwarmMetrics.cardNotch.width / 2, y: SwarmMetrics.tieLine - SwarmMetrics.cardNotch.height)
                    .accessibilityHidden(true)
            }
            .offset(x: leading, y: band + Space.sm)
    }

    private func card(_ head: SwarmHeads.Head, width: CGFloat) -> some View {
        let member = head.member
        return SwarmMemberCard(
            head: head,
            state: SwarmSeatState(head, finished: swarm.isFinished),
            // The line changes when a post lands, not on a clock.
            turn: swarm.posts.count,
            branch: member.role == .coordinator ? swarms?.baseBranch(of: swarm.id) : swarms?.branch(of: member),
            width: width,
            open: head.standing == .stoodDown || head.isViewer ? nil : { store.selectSession(member.sessionID) },
            posts: { model.openBoard(member: member.name) },
            back: model.toggleTeam,
            review: {
                reviewing = member.name
                hidesQuestion = false
                model.closeAll()
                if tucked { swarms?.setBandTucked(false, for: sessionID) }
            },
            close: model.closeMember)
            .focusable()
            .focusEffectDisabled()
            .focused($cardFocused)
            // The card takes the keys while it is open, so Escape puts it away.
            .onAppear { cardFocused = true }
            .onExitCommand(perform: model.closeMember)
    }

    // A waiting member's question, answered where the team is read, so the person does
    // not have to open the member's session to let it go on. It is the one thing that
    // opens over the chat on its own.
    private func ask(_ request: PermissionRequest, from head: SwarmHeads.Head, others: Int, width: CGFloat) -> some View {
        let member = head.member
        let face = head.face
        let session = store.session(member.sessionID)
        let shape = RoundedRectangle(cornerRadius: Radius.floating)
        return VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.md) {
                BobbleHead(image: face.image, colour: face.colour, role: face.role, standing: .needsYou)
                (Text("@\(member.name)").fontWeight(.semibold) + Text(" is waiting for you before it goes on."))
                    .font(Typography.detail)
                    .foregroundStyle(Theme.attentionText)
                    .lineLimit(2)
                Spacer(minLength: Space.sm)
                if others > 0 {
                    MonoChip(text: "+\(others) MORE", tint: Theme.attentionText)
                        .fixedSize()
                        .accessibilityLabel("\(counted(others, "more member")) waiting")
                }
                GlyphButton(icon: "xmark", side: ControlHeight.sm) { hidesQuestion = true }
                    .appTooltip("Hide this question")
                    .accessibilityLabel("Hide this question")
            }
            ScrollView {
                PermissionCard(request: request,
                               workingDirectories: session.map(store.workingDirectories(for:)) ?? [],
                               projectPath: session.flatMap { store.workingDirectory(for: $0) } ?? "") { answer in
                    runner.answer(request, with: answer, sessionID: member.sessionID)
                }
                .id(request.id)
            }
            .scrollCap(ScrollCap.short)
            InlineLink(title: "Open its session", icon: "arrow.right") {
                store.selectSession(member.sessionID)
            }
        }
        .padding(Space.card)
        .frame(width: width)
        .background(shape.fill(Theme.card))
        .overlay(shape.strokeBorder(Theme.attention))
        .elevation(.floating)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("@\(member.name) is waiting for you")
        .accessibilityIdentifier("swarm-ask-\(member.name)")
    }
}

// An arc from a picked head to a member it has traded posts with. More posts make a
// thicker line. It draws itself, one a step after another.
private struct SwarmTie: View {
    let arc: PostArc
    let colour: Color
    let posts: Int
    let order: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        arc.trim(from: 0, to: drawn ? 1 : 0)
            .stroke(colour, style: StrokeStyle(
                lineWidth: SwarmMetrics.tieLine + CGFloat(min(posts, SwarmMetrics.tieLimit)) * SwarmMetrics.tieStep,
                lineCap: .round))
            .opacity(LoomInk.bend)
            .onAppear {
                guard !reduceMotion else { return drawn = true }
                withAnimation(Motion.draw.delay(Motion.wireStep * Double(order))) { drawn = true }
            }
    }
}
