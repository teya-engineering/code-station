import SwiftUI
import StationCore

// What is open on a session's swarm band: the member whose card hangs under its head,
// and the board. The session view holds it, so Escape can put these away before it is
// taken for anything else.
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

    var hasSurface: Bool { picked != nil || board != nil }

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

    func toggleMember(_ name: String) {
        picked = picked == name ? nil : name
    }

    func closeMember() { picked = nil }

    func openBoard(row: String? = nil, member: String? = nil) {
        serial += 1
        picked = nil
        board = Board(row: row, member: member, serial: serial)
    }

    func toggleBoard() {
        if board == nil { openBoard() } else { board = nil }
    }

    func closeBoard() { board = nil }

    // The top floating surface goes first, then the board.
    func closeTop() {
        if picked != nil { picked = nil } else { board = nil }
    }

    func closeAll() {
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
        let seatX = seat.isEmpty ? nil : seat.midX - origin.x
        VStack(spacing: 0) {
            if settingUp, let draft {
                SwarmSetupBand(sessionID: sessionID, draft: draft, room: room, seatX: seatX,
                               leaving: open == nil, holdsBrief: model.briefAloft)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { setupHeight = $0 }
                    // What hangs from the band is drawn over the chat under it.
                    .zIndex(1)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            } else if let (swarm, member) = membership {
                let folded = model.ending == .folded
                let height = swarms?.isBandTucked(sessionID) == true ? SwarmMetrics.bandTucked : SwarmMetrics.band
                SwarmBand(swarm: swarm, viewer: member, sessionID: sessionID, model: model, room: room,
                          opensFrom: setupHeight, seatX: seatX)
                    // A band going up in smoke is hidden at once and only its picture
                    // burns. It keeps its room until the picture is gone.
                    .opacity(model.ending == nil ? 1 : 0)
                    .allowsHitTesting(model.ending == nil)
                    .frame(height: model.ending == nil ? nil : folded ? 0 : height, alignment: .top)
                    .accessibilityHidden(model.ending != nil)
                    .zIndex(1)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            content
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
            if isOpen { bringBack(open) } else { putAway() }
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
            if model.hasSurface, dialogs.current == nil, !menus.isOpen {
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

// Both sizes of the band stay on screen together during a tuck. They share one reading
// of each turn so the heads, counts and actions agree as a question arrives or leaves.
struct SwarmBandMembers {
    private(set) var heads: [String: SwarmHeads.Head] = [:]
    private(set) var standings: [Swarm.Standing] = []
    private(set) var questions: [(head: SwarmHeads.Head, request: PermissionRequest)] = []
    let picked: SwarmHeads.Head?
    let working: Int
    let standingBy: Int
    let showsCommands: Bool
    private(set) var canStop = false

    let finished: Bool
    let mergedTotal: Swarm.Merge?
    private(set) var merged: [String] = []
    private(set) var progressKey: [String] = []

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
            standings.append(standing)
            if let request { questions.append((head, request)) }
            // A turn waiting for an answer can still be stopped.
            if showsCommands, !finished, state == .active { canStop = true }

            guard member.role != .coordinator else { continue }
            if member.merged != nil { merged.append(member.name) }
            // Git is asked again when a turn starts, stops or has its work merged.
            progressKey.append("\(member.name):\(state.rawValue):\(member.merged?.commits ?? 0)")
        }
        working = standings.count { $0 == .working }
        standingBy = standings.count { $0 == .standingBy }
        self.picked = if let picked { heads[picked] } else { nil }
    }
}

// The swarm a session belongs to, as a band under the tab deck: who is on the team, what
// each one is doing, and every post as it happens. Talk goes over the heads and work
// goes along the shelf. The board, a member's card and a waiting member's question open
// from it only when asked for, except the question, which opens on its own.
//
// It has two sizes. Whole, it is the lead block, one seat for each member and the latest
// post. Tucked, it is one slim line. The record closes it at either size.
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
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plays: [String: HeadPlays] = [:]
    @State private var beads: [Bead] = []
    @State private var headFlights: [FlownHead] = []
    // Where each part of the two sizes stands, so a part can hand over to its twin.
    @State private var stage = HandOverStage(space: SwarmBand.space)
    // How wide the plate under the task is on the slim line.
    @State private var slimPlate: CGFloat = 0
    @State private var bursts = 0
    @State private var progress: [String: SwarmGit.Progress] = [:]
    // The member whose seat is under the pointer, whose ticks stay lit on the record.
    @State private var hovered: String?
    @State private var peek: Peek?
    @State private var miniFrames: [String: CGRect] = [:]
    @State private var note = TransientNote()
    // False only for a band that has just been started, until it has opened.
    @State private var arrived: Bool
    @State private var playsArrival: Bool
    // False only for a band that opens on its own, until its floor has flooded out and
    // its rail has drawn. One that opens from setup takes over a floor that is there.
    @State private var surfaced: Bool
    // How many turns the Stop command has just called off, while its button says so.
    @State private var told: Int?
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

    // A head on its way between its seat and the tucked line, or carried to its seat from
    // where it stood during setup.
    private struct FlownHead: Identifiable {
        var id: UUID { flight.id }
        var name: String
        var head: SwarmHeads.Head
        var flight: Flight
        // True for a head lifted off its seat, false for one set back down on it, and nil
        // for one that is only carried.
        var lifts: Bool?
    }

    private struct Peek: Equatable {
        var tick: SwarmRecord.Tick
        var x: CGFloat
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
        _playsArrival = State(initialValue: fresh)
        _surfaced = State(initialValue: !(fresh && opensFrom == nil))
    }

    private var tucked: Bool { swarms?.isBandTucked(sessionID) == true }

    var body: some View {
        let tucked = tucked
        let seats = swarm.seats
        let members = SwarmBandMembers(swarm, viewer: viewer, picked: model.picked,
                                       state: { swarms?.state(of: $0) ?? $0.state(busy: false) },
                                       question: runner.question) { member in
            SwarmFace(member, session: store.session(member.sessionID), avatars: appSettings.agentAvatars)
        }
        let layout = SwarmBandLayout(width: room.width, seats: seats.count, commands: members.showsCommands)
        let height = tucked ? SwarmMetrics.bandTucked : SwarmMetrics.band
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                // One plate under the task at both sizes, so it changes size in one piece.
                plate
                    .frame(width: tucked ? slimPlate : layout.lead,
                           height: tucked ? SwarmBandLayout.tuckedBody : SwarmBandLayout.body)
                    .motion(Motion.draw, value: tucked)
                // Both sizes are always laid out, so each part knows where its twin
                // stands and can travel there. The one not showing is see-through.
                whole(seats: seats, members: members, layout: layout)
                    .disabled(tucked)
                    .allowsHitTesting(!tucked)
                    .accessibilityHidden(tucked)
                slim(seats: seats, members: members, layout: layout)
                    .disabled(!tucked)
                    .allowsHitTesting(tucked)
                    .accessibilityHidden(!tucked)
                sky(seats: seats, layout: layout, picked: members.picked)
            }
            // The parts are placed by the room they were last told of. The band must not
            // ask for that width back, or a pane that narrows could never tell it so.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            .frame(height: tucked ? SwarmBandLayout.tuckedBody : SwarmBandLayout.body, alignment: .top)
            TimelineView(.everyMinute) { context in
                SwarmRecordStrip(record: SwarmRecord(swarm, now: context.date),
                                 tints: members.heads.mapValues(\.face.colour), tucked: tucked,
                                 finished: members.finished, lit: members.picked?.member.name ?? hovered,
                                 draws: playsArrival) { tick, x in
                    peek = tick.map { Peek(tick: $0, x: x) }
                } open: { tick in
                    peek = nil
                    model.openBoard(row: tick.id)
                }
            }
        }
        .frame(height: arrived ? height : opensFrom ?? 0, alignment: .top)
        .frame(maxWidth: .infinity)
        .background(SwarmBandFloor(seatX: seatX, flooded: surfaced))
        .background(SurfacePictureProbe(source: picture))
        .overlay { SwarmBandEdges(drawn: surfaced) }
        .clipped()
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topLeading) {
            floats(seats: seats, members: members, layout: layout, under: height)
        }
        .headerNote(note, top: height + Space.sm, trailing: Space.md)
        // Tucking closes the band quicker than showing it opens it.
        .motion(tucked ? Motion.control : Motion.arrive, value: tucked)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarm")
        .accessibilityIdentifier("swarm-band")
        .onAppear {
            surfaced = true
            guard !arrived else { return }
            withAnimation(reduceMotion ? nil : Motion.arrive) { arrived = true }
            // The coordinator's head is carried from where it stood during setup.
            guard opensFrom != nil, !reduceMotion, let lead = swarm.coordinator, let head = members.heads[lead.name],
                  let index = seats.firstIndex(where: { $0.member == lead.name }) else { return }
            headFlights = [FlownHead(name: lead.name, head: head,
                                     flight: Flight(from: SwarmSetupBand.leadHead, to: layout.headFrame(index)))]
        }
        .onChange(of: swarm.posts.count) { old, new in
            guard new > old, let post = swarm.posts.last else { return }
            land(post, seats: seats, layout: layout)
        }
        // Merged work runs along the shelf into the coordinator, which answers it.
        .onChange(of: members.merged) { old, new in
            for name in new where !old.contains(name) { merge(name, seats: seats, layout: layout) }
        }
        .onChange(of: members.finished) { _, finished in
            if finished { bursts += 1 }
        }
        .onChange(of: tucked) { _, tucked in
            model.closeMember()
            peek = nil
            AccessibilityNotification.Announcement(tucked ? "The band is tucked away" : "The whole band is showing")
                .post()
            fly(seats: seats, heads: members.heads, layout: layout, tucking: tucked)
            if !tucked, !reduceMotion { model.hopSeat() }
        }
        // Focus goes back to the head a card was opened from.
        .onChange(of: model.picked) { old, new in
            if new == nil, let old { focusedSeat = old }
        }
        .task(id: members.progressKey) {
            guard let swarms else { return }
            progress = await swarms.progress(in: swarm.id)
        }
    }

    private func isFresh(_ member: Swarm.Member) -> Bool {
        Date().timeIntervalSince(member.joinedAt) < SwarmBoard.fresh
    }

    private func setTucked(_ tucked: Bool) {
        swarms?.setBandTucked(tucked, for: sessionID)
    }

    // MARK: - Where the heads are

    // A member's head, in the band's own space, at the size the band is now.
    private func headFrame(_ name: String, seats: [Swarm.Seat], layout: SwarmBandLayout) -> CGRect? {
        if tucked { return miniFrames[name] }
        return seats.firstIndex { $0.member == name }.map(layout.headFrame)
    }

    private func anchor(_ name: String, seats: [Swarm.Seat], layout: SwarmBandLayout) -> CGPoint? {
        headFrame(name, seats: seats, layout: layout).map(SwarmBandLayout.anchor(of:))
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
        guard !reduceMotion else { return }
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
        guard !reduceMotion, let lead = swarm.coordinator else { return }
        var flight: TimeInterval = 0
        if !tucked, let from = seats.firstIndex(where: { $0.member == name }),
           let to = seats.firstIndex(where: { $0.member == lead.name }) {
            let arc = PostArc(from: layout.shelfPoint(from), to: layout.shelfPoint(to), flat: true)
            flight = Motion.postFlightDuration(over: arc.distance)
            beads.append(Bead(arc: arc, colour: swarm.member(named: name)?.agent.tint ?? Theme.dotOn,
                              ring: Theme.dotOn))
        }
        play(after: flight) { plays[lead.name, default: HeadPlays()].hops += 1 }
    }

    private func play(after delay: TimeInterval, _ act: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            act()
        }
    }

    // Each head flies between its seat and the slim line as the band changes size, the
    // coordinator first. Leaving is quicker than coming back. Heads still in the air from
    // the last change are dropped, so a second click starts from a settled band.
    private func fly(seats: [Swarm.Seat], heads: [String: SwarmHeads.Head], layout: SwarmBandLayout,
                     tucking: Bool) {
        guard !reduceMotion, arrived else { return headFlights = [] }
        var order = 0
        headFlights = seats.enumerated().compactMap { index, seat in
            guard let name = seat.member, let head = heads[name], let mini = miniFrames[name] else { return nil }
            let seatFrame = layout.headFrame(index)
            defer { order += 1 }
            return FlownHead(name: name, head: head,
                             flight: Flight(from: tucking ? seatFrame : mini, to: tucking ? mini : seatFrame,
                                            duration: tucking ? Motion.flightHomeDuration : Motion.flightDuration,
                                            delay: Self.flightStep(tucking: tucking) * Double(order)),
                             lifts: tucking)
        }
    }

    private static func flightStep(tucking: Bool) -> TimeInterval {
        tucking ? Motion.stagger : Motion.wireStep
    }

    // A head that was flown between the two sizes bobbles once where it is set down.
    private func landed(_ item: FlownHead) {
        guard headFlights.contains(where: { $0.id == item.id }) else { return }
        headFlights.removeAll { $0.id == item.id }
        guard item.lifts != nil else { return }
        var play = plays[item.name, default: HeadPlays()]
        play.bobbles += 1
        play.leans = HeadCourse(from: item.flight.from, to: item.flight.to).heading
        plays[item.name] = play
    }

    // One of a pair of parts that stand on both sizes. `whole` says which size this one
    // is drawn on. Coming back to the whole band trails the heads by a step.
    private func twin<Part: View>(_ part: Part, _ name: String, whole: Bool, leading: Bool = false,
                                  scales: Bool = false) -> some View {
        part.handsOver((whole ? "whole." : "slim.") + name, to: (whole ? "slim." : "whole.") + name,
                       shown: whole != tucked, on: stage, leading: leading, scales: scales,
                       delay: whole ? Motion.wireStep : 0)
    }

    // A part that stands on one size only. It comes in after what was there has left,
    // each a step after the one before.
    private func lone<Part: View>(_ part: Part, whole: Bool, turn: Int = 0) -> some View {
        part.stepsIn(whole != tucked, after: Motion.leaveDuration + Motion.wireStep * Double(turn))
    }

    // MARK: - Whole

    private func whole(seats: [Swarm.Seat], members: SwarmBandMembers, layout: SwarmBandLayout) -> some View {
        let picked = members.picked?.member.name
        return HStack(spacing: 0) {
            lead(seats: seats, members: members, layout: layout)
                .frame(width: layout.lead, alignment: .leading)
                .arrivesInTurn(0, active: playsArrival)
            ZStack(alignment: .topLeading) {
                ForEach(Array(seats.enumerated()), id: \.element.id) { index, seat in
                    Group {
                        if let name = seat.member, let head = members.heads[name] {
                            let flight = headFlights.first { $0.name == name }?.flight
                            SwarmBandSeat(head: head, layout: layout, isPicked: picked == name,
                                          dimmed: picked != nil && picked != name,
                                          finished: members.finished,
                                          plays: plays[name] ?? HeadPlays(),
                                          drops: isFresh(head.member) && !(opensFrom != nil && head.isViewer),
                                          hidesHead: flight != nil, stowed: tucked,
                                          landsAfter: flight.map { $0.delay + $0.duration } ?? 0,
                                          // The far end is put away first.
                                          leavesAfter: Motion.stagger * Double(seats.count - 1 - index)) {
                                model.toggleMember(name)
                            } hover: { inside in
                                if inside {
                                    hovered = name
                                } else if hovered == name {
                                    hovered = nil
                                }
                            }
                            .focused($focusedSeat, equals: name)
                        } else {
                            lone(SwarmBandGhostSeat(role: seat.role, layout: layout)
                                .opacity(picked == nil ? 1 : LoomInk.gone), whole: true)
                        }
                    }
                    .arrivesInTurn(index + 1, active: playsArrival)
                    .offset(x: layout.seatX(index) - layout.lead, y: layout.seatTop)
                }
            }
            .frame(width: layout.stage, height: SwarmBandLayout.body, alignment: .topLeading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Team")
            HStack(spacing: Space.sm) {
                if layout.showsLatest {
                    // The latest post rolls up into the one line it has on the slim band.
                    latest(members)
                        .rollsUp(tucked, to: ControlHeight.sm, lift: -Space.xl, unrollsAfter: Motion.leaveDuration)
                        .frame(width: SwarmMetrics.bandLatest)
                        .padding(.trailing, Space.xxs)
                }
                if layout.commands {
                    commands(compact: layout.isNarrow, canStop: members.canStop) {
                        confirmEnd(seats: seats, heads: members.heads, layout: layout)
                    }
                }
                actions
            }
            .padding(.horizontal, Space.xs)
            .frame(width: layout.trailing, alignment: .trailing)
            // A short rule parts the team from what it last said.
            .overlay(alignment: .leading) {
                if layout.showsLatest {
                    lone(Hairline(Theme.swarmEdge, axis: .vertical)
                        .padding(.vertical, Space.xl)
                        .accessibilityHidden(true), whole: true)
                }
            }
            .arrivesInTurn(seats.count + 1, active: playsArrival)
        }
        .frame(height: SwarmBandLayout.body)
        .motion(Motion.hover, value: picked)
    }

    // MARK: - Lead block

    private func lead(seats: [Swarm.Seat], members: SwarmBandMembers, layout: SwarmBandLayout) -> some View {
        let workers = seats.filter { $0.role == .worker }.map { seat in
            (id: seat.id, merged: seat.member.flatMap { members.heads[$0] }?.member.merged != nil)
        }
        let merged = workers.count { $0.merged }
        return VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                twin(glyph(side: SwarmMetrics.bandGlyph, members: members, still: tucked), "glyph", whole: true)
                twin(Text(swarm.title)
                    .font(Typography.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader), "title", whole: true, leading: true, scales: true)
            }
            readings(members, compact: layout.isNarrow, whole: true)
            HStack(spacing: Space.md) {
                if !layout.isNarrow, !workers.isEmpty {
                    lone(HStack(spacing: Space.xxs) {
                        ForEach(workers, id: \.id) { worker in
                            Capsule()
                                .fill(Theme.field)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(Theme.dotOn)
                                        .frame(width: worker.merged ? SwarmMetrics.meterSegment.width : 0)
                                }
                                .clipShape(Capsule())
                                .overlay(Capsule().strokeBorder(Theme.border))
                                .frame(minWidth: SwarmMetrics.meterSegmentMin,
                                       maxWidth: SwarmMetrics.meterSegment.width)
                                .frame(height: SwarmMetrics.meterSegment.height)
                        }
                    }
                    .motion(Motion.draw, value: merged)
                    .accessibilityHidden(true), whole: true)
                }
                lone(Group {
                    if let finished = swarm.finishedAt {
                        Text("Finished in " + ElapsedTime.reading(finished.timeIntervalSince(swarm.createdAt)))
                    } else if workers.isEmpty {
                        Text("Forming the team")
                    } else {
                        Text("\(merged) of \(workers.count) merged")
                            .contentTransition(.numericText(value: Double(merged)))
                    }
                }
                .font(Typography.caption)
                .foregroundStyle(Theme.secondaryTextOnWash)
                .fixedSize(), whole: true, turn: 1)
                if !layout.isNarrow, let total = members.mergedTotal, total.added + total.removed > 0 {
                    lone(DiffPair(added: total.added, removed: total.removed, onWash: true).fixedSize(),
                         whole: true, turn: 2)
                }
                Spacer(minLength: 0)
                if swarm.finishedAt == nil {
                    twin(ElapsedTime(since: swarm.createdAt, size: Typography.Size.caption)
                        .accessibilityLabel("Time since the swarm started"), "clock", whole: true, leading: true)
                }
            }
            .lineLimit(1)
        }
        .padding(.leading, layout.isNarrow ? Space.lg : Space.pane)
        .padding(.trailing, Space.lg)
        .frame(height: SwarmBandLayout.body)
    }

    // The deeper surface the task sits on, closed by an edge on its trailing side, so
    // the band's leading end reads as the swarm's own and not as a third header row.
    private var plate: some View {
        Theme.swarmPlate
            .overlay(alignment: .trailing) { Hairline(Theme.swarmEdge, axis: .vertical) }
            .accessibilityHidden(true)
    }

    // The swarm's glyph on a tile of paper with the swarm's edge, so it lifts off the
    // plate. It beats while anyone works, unless it is the one not on show.
    private func glyph(side: CGFloat, members: SwarmBandMembers, still: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: side > ControlHeight.sm ? Radius.control : Radius.inset)
        return RailGlyph(tool: .swarm, colour: RailTool.swarm.mark,
                         working: !still && !members.finished && members.working > 0)
            .frame(width: side, height: side)
            .background(shape.fill(Theme.card))
            .overlay(shape.strokeBorder(Theme.swarmEdge))
    }

    // `whole` says which size these readings are drawn on. The ones on both sizes hand
    // over to their twins, and "needs you" hands over to the amber pill.
    private func readings(_ members: SwarmBandMembers, compact: Bool, whole: Bool) -> some View {
        let asking = members.questions.count
        let working = members.working
        return HStack(spacing: Space.lg) {
            if asking > 0 {
                twin(reading(asking, asking == 1 ? "needs you" : "need you", dot: Theme.attention,
                             ink: Theme.attentionText), "ask", whole: whole, leading: true)
                    .transition(.fadeIn)
            }
            if members.finished {
                twin(reading(members.merged.count, "merged", dot: Theme.dotOn), "merged",
                     whole: whole, leading: true)
            } else {
                twin(HStack(spacing: Space.xs) {
                    // The dot beats only on the size that is on show.
                    if working > 0, whole != tucked {
                        PulsingDot()
                    } else {
                        Circle().fill(working > 0 ? Theme.dotOn : Theme.dotOff)
                            .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                    }
                    reading(working, "working")
                }, "working", whole: whole, leading: true)
                if !compact { lone(reading(members.standingBy, "standing by"), whole: whole) }
            }
            if !compact, asking == 0 {
                lone(reading(swarm.posts.count, swarm.posts.count == 1 ? "post" : "posts"), whole: whole, turn: 1)
            }
        }
        .lineLimit(1)
        .frame(height: Space.xl)
        .motion(Motion.control, value: members.standings)
        .motion(Motion.reveal, value: asking)
    }

    private func reading(_ count: Int, _ word: String, dot: Color? = nil, ink: Color? = nil) -> some View {
        HStack(spacing: Space.xs) {
            if let dot {
                Circle().fill(dot).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
            }
            Text(verbatim: "\(count)")
                .font(Typography.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(ink ?? Color.primary)
                .contentTransition(.numericText(value: Double(count)))
            Text(word)
                .font(Typography.caption)
                .foregroundStyle(ink ?? Theme.secondaryTextOnWash)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    // MARK: - Latest post and actions

    // The newest post, which takes the person to its line on the board. A finished
    // swarm shows what its work came to instead.
    @ViewBuilder
    private func latest(_ members: SwarmBandMembers) -> some View {
        ZStack {
            if members.finished, let total = members.mergedTotal {
                SwarmReceipt(merged: members.merged.count, total: total,
                             base: swarms?.baseBranch(of: swarm.id))
                    .transition(.fadeIn)
            } else if let post = swarm.posts.last {
                SwarmPostRow(post: post, viewer: viewer.name, isUnfolded: .constant(false),
                             face: members.heads[post.from]?.face,
                             fresh: Date().timeIntervalSince(post.date) < SwarmBoard.fresh,
                             open: { model.openBoard(row: Swarm.FeedItem.postID(post.number)) }, rolls: true,
                             paper: true)
                    .id(post.number)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(Motion.leave)))
            } else {
                HStack(spacing: Space.md) {
                    Image(systemName: "text.bubble")
                        .font(Typography.title)
                        .foregroundStyle(.tertiary)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("No posts yet").font(Typography.label)
                        Text("The coordinator is reading the code to split the task.")
                            .font(Typography.caption)
                            .foregroundStyle(Theme.secondaryTextOnWash)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.lg)
                .frame(height: ControlHeight.xl * 2)
                .dashedSlot(Theme.border)
                .accessibilityElement(children: .combine)
            }
        }
        .motion(Motion.reveal, value: swarm.posts.last?.number)
    }

    // The board and tuck buttons stand in a column beside the two commands, so each row
    // of the pair lines up.
    private var actions: some View {
        VStack(spacing: Space.sm) {
            twin(boardButton(side: ControlHeight.md), "board", whole: true)
            twin(GlyphButton(icon: "chevron.up", raised: true) { setTucked(true) }
                .appTooltip("Tuck the band away")
                .accessibilityLabel("Tuck the band away")
                .accessibilityIdentifier("swarm-tuck"), "chevron", whole: true)
        }
    }

    // The button holds the swarm's wash while the board is open.
    private func boardButton(side: CGFloat) -> some View {
        let open = model.board != nil
        let label = open ? "Close the board" : "Open the board"
        return GlyphButton(icon: "text.bubble", side: side, active: open, raised: true,
                           wash: RailTool.swarm.tint, action: model.toggleBoard)
            .appTooltip(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier("swarm-board-toggle")
    }

    // MARK: - Commands

    // The two commands only the coordinator has, said in words so neither hides in a
    // menu. In a narrow pane they keep their glyphs and give the room to the team.
    @ViewBuilder
    private func commands(compact: Bool, canStop: Bool, confirmEnd: @escaping () -> Void) -> some View {
        VStack(spacing: Space.sm) {
            if compact {
                twin(stopGlyph(side: ControlHeight.md, enabled: canStop), "stop", whole: true)
                lone(GlyphButton(icon: "xmark", tint: Theme.warningText, raised: true, action: confirmEnd)
                    .appTooltip("End swarm…")
                    .accessibilityLabel("End swarm")
                    .accessibilityIdentifier("swarm-end"), whole: true)
            } else {
                twin(Group {
                    if let told {
                        ActionButton(title: "Stopped \(told)", tone: .sunken, height: ControlHeight.md,
                                     icon: "checkmark", fills: true)
                            .accessibilityLabel("Stopped \(counted(told, "turn"))")
                            .transition(.fadeIn)
                    } else {
                        ActionButton(title: "Stop turns", tone: .caution(), height: ControlHeight.md,
                                     icon: "stop.fill", iconTint: Theme.deletion, fills: true, action: stopTurns)
                            .disabled(!canStop)
                            .appTooltip(canStop ? "Stop every turn that is running or waiting on you. The swarm stays."
                                        : "No turn is running")
                            .accessibilityLabel("Stop every member's turn")
                            .accessibilityIdentifier("swarm-stop")
                    }
                }, "stop", whole: true)
                lone(ActionButton(title: "End swarm…", tone: .caution(marked: true), height: ControlHeight.md,
                                  fills: true, action: confirmEnd)
                    .accessibilityIdentifier("swarm-end"), whole: true)
            }
        }
        .frame(width: compact ? ControlHeight.md : SwarmMetrics.bandCommands)
        .motion(Motion.reveal, value: told)
    }

    private func stopGlyph(side: CGFloat, enabled: Bool) -> some View {
        GlyphButton(icon: told == nil ? "stop.fill" : "checkmark", side: side,
                    tint: told == nil ? Theme.deletion : nil, raised: true, action: stopTurns)
            .disabled(!enabled)
            .opacity(enabled || told != nil ? 1 : 0.38)
            .appTooltip(enabled ? "Stop every turn that is running or waiting on you" : "No turn is running")
            .accessibilityLabel("Stop every member's turn")
            .accessibilityValue(told.map { "Stopped \(counted($0, "turn"))" } ?? "")
            .accessibilityIdentifier("swarm-stop")
    }

    // Calls off every turn that is running or waiting on the person. The swarm, its board
    // and what was merged stay. Each stopped head shakes, one a step after another, and
    // the button says how many it stopped before it goes quiet.
    private func stopTurns() {
        guard let swarms, told == nil else { return }
        let stopped = swarms.stopAll(swarm.id)
        guard stopped > 0 else { return }
        model.closeMember()
        told = stopped
        AccessibilityNotification.Announcement("Stopped \(counted(stopped, "turn"))").post()
        if !reduceMotion, let stop = swarms.swarm(swarm.id)?.stops?.last {
            for (order, name) in stop.members.enumerated() {
                play(after: Motion.wireStep * Double(order)) { plays[name, default: HeadPlays()].shakes += 1 }
            }
        }
        play(after: Motion.doneHold) { told = nil }
    }

    // The picture of the band is taken before the dialog covers it. Once the person
    // confirms, the band burns from that picture while the members are removed.
    private func confirmEnd(seats: [Swarm.Seat], heads: [String: SwarmHeads.Head], layout: SwarmBandLayout) {
        guard let swarms else { return }
        let height = tucked ? SwarmMetrics.bandTucked : SwarmMetrics.band
        let smoke: SwarmBandModel.Smoke? = reduceMotion ? nil : picture.take().map { picture in
            SwarmBandModel.Smoke(picture: picture, height: height, bursts: seats.compactMap { seat in
                guard let name = seat.member, let head = heads[name],
                      let frame = headFrame(name, seats: seats, layout: layout) else { return nil }
                return SmokeAway.Burst(point: CGPoint(x: frame.midX, y: frame.midY), colour: head.face.colour)
            })
        }
        SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs,
                                began: { model.beginEnding(smoke) }, failed: { model.cancelEnding() })
    }

    // MARK: - Tucked

    // The band as one slim line: the task, the team as small heads, the readings, and
    // the latest post in one line. A member that waits for the person is named in an
    // amber pill that brings the band back with its question open.
    private func slim(seats: [Swarm.Seat], members: SwarmBandMembers, layout: SwarmBandLayout) -> some View {
        let asking = members.questions.first?.head.member
        return HStack(spacing: Space.lg) {
            HStack(spacing: Space.lg) {
                twin(glyph(side: SwarmMetrics.bandGlyphTucked, members: members, still: !tucked), "glyph", whole: false)
                twin(Text(swarm.title)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: SwarmMetrics.bandLeadNarrow, alignment: .leading)
                    .fixedSize(horizontal: !layout.isNarrow, vertical: false),
                     "title", whole: false, leading: true, scales: true)
            }
            .padding(.leading, Space.pane)
            .padding(.trailing, Space.lg)
            .frame(height: SwarmBandLayout.tuckedBody)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { slimPlate = $0 }
            .layoutPriority(layout.isNarrow ? 0 : 1)
            HStack(spacing: Space.xxs / 2) {
                ForEach(seats) { seat in
                    if let name = seat.member, let head = members.heads[name] {
                        SwarmBandMini(head: head, isPicked: members.picked?.member.name == name,
                                      finished: members.finished, plays: plays[name] ?? HeadPlays(),
                                      hidesHead: headFlights.contains { $0.name == name },
                                      stowed: !tucked) { model.toggleMember(name) }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
                                miniFrames[name] = $0
                            }
                    } else {
                        lone(SwarmBandGhostMini(role: seat.role), whole: false)
                    }
                }
            }
            .layoutPriority(2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Team")
            if let asking {
                twin(Button { setTucked(false) } label: {
                    HStack(spacing: Space.sm) {
                        Circle().fill(Theme.attention)
                            .frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
                        Text("@\(asking.name) needs you")
                            .font(Typography.caption.weight(.semibold))
                            .foregroundStyle(Theme.attentionText)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, Space.md)
                    .frame(height: SwarmMetrics.bandGlyphTucked)
                    .background(Theme.wash(NSColor(Theme.attention), light: SwarmMetrics.askWash.light, dark: SwarmMetrics.askWash.dark), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .hoverLift()
                .fixedSize()
                .accessibilityHint("Shows the whole band with its question open")
                .accessibilityIdentifier("swarm-tucked-ask"), "ask", whole: false, leading: true)
                .layoutPriority(2)
                .transition(.opacity)
            } else {
                readings(members, compact: true, whole: false)
                    .layoutPriority(1)
            }
            // The one line of the latest post is written out as its card rolls up.
            slimLatest(members)
                .writesOut(tucked, after: Motion.leaveDuration)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(layout.isNarrow ? 0 : 1)
            if swarm.finishedAt == nil {
                twin(ElapsedTime(since: swarm.createdAt, size: Typography.Size.caption)
                    .accessibilityLabel("Time since the swarm started"), "clock", whole: false, leading: true)
                    .layoutPriority(1)
            }
            HStack(spacing: Space.xs) {
                if layout.commands {
                    twin(stopGlyph(side: ControlHeight.sm, enabled: members.canStop), "stop", whole: false)
                }
                twin(boardButton(side: ControlHeight.sm), "board", whole: false)
                twin(GlyphButton(icon: "chevron.down", side: ControlHeight.sm, raised: true) { setTucked(false) }
                    .appTooltip("Show the whole band")
                    .accessibilityLabel("Show the whole band")
                    .accessibilityIdentifier("swarm-untuck"), "chevron", whole: false)
            }
            .layoutPriority(2)
        }
        .padding(.trailing, Space.md)
        .frame(height: SwarmBandLayout.tuckedBody)
        .motion(Motion.pop, value: asking?.name)
    }

    private func slimLatest(_ members: SwarmBandMembers) -> some View {
        HStack(spacing: Space.sm) {
            if members.finished, let total = members.mergedTotal {
                Text("\(counted(members.merged.count, "branch", plural: "branches")) merged")
                    .font(Typography.detail.weight(.semibold))
                DiffPair(added: total.added, removed: total.removed, onWash: true).fixedSize()
            } else if let post = swarm.posts.last {
                Text(verbatim: "@\(post.from)").font(Typography.detail.weight(.semibold)).fixedSize()
                Image(systemName: "arrow.right").font(Typography.caption).foregroundStyle(.tertiary)
                Text(verbatim: post.to.map { "@" + $0 }.joined(separator: ", "))
                    .font(Typography.detail)
                    .foregroundStyle(Theme.secondaryTextOnWash)
                    .layoutPriority(1)
                Text(verbatim: post.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                    .font(Typography.detail)
                    .foregroundStyle(post.kind == .problem ? AnyShapeStyle(Theme.warningText)
                        : AnyShapeStyle(Theme.secondaryTextOnWash))
                    .truncationMode(.tail)
            } else {
                Text("No posts yet").font(Typography.detail).foregroundStyle(Theme.secondaryTextOnWash)
            }
        }
        .lineLimit(1)
        .contentTransition(.opacity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Over the heads

    // What is drawn over the band itself: the beads in flight, and the arcs from a
    // picked head to every member it has traded posts with.
    @ViewBuilder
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

    @ViewBuilder
    private func floats(seats: [Swarm.Seat], members: SwarmBandMembers, layout: SwarmBandLayout,
                        under band: CGFloat) -> some View {
        let below = max(room.height - band, 0)
        let first = members.questions.first
        ZStack(alignment: .topLeading) {
            if let request = model.board {
                let width = min(SwarmMetrics.boardWidth, max(room.width - Space.lg * 2, 0))
                SwarmBoard(sessionID: sessionID, request: request, maxHeight: max(below - Space.xxl, 0),
                           showAll: { model.openBoard() }, close: { model.closeBoard() })
                    .frame(width: width)
                    .offset(x: room.width - width - Space.lg, y: band + Space.md)
                    .transition(.popover(reduceMotion: reduceMotion))
            }
            if let first, !tucked, members.picked == nil,
               let frame = headFrame(first.head.member.name, seats: seats, layout: layout) {
                hung(width: SwarmMetrics.askCard, under: frame.midX, edge: Theme.attention, band: band) { width in
                    ask(first.request, from: first.head, others: members.questions.count - 1, width: width)
                }
                .id(first.head.member.name)
                .transition(.popover(reduceMotion: reduceMotion))
            }
            if let head = members.picked, let frame = headFrame(head.member.name, seats: seats, layout: layout) {
                // A click anywhere under the band puts the card away.
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: room.width, height: below)
                    .offset(y: band)
                    .onTapGesture(perform: model.closeMember)
                    .accessibilityHidden(true)
                hung(width: SwarmMetrics.memberCard, under: frame.midX, edge: Theme.border, band: band) { width in
                    card(head, width: width)
                }
                .id(head.member.name)
                .transition(.popover(reduceMotion: reduceMotion))
            }
            if let peek {
                let width = min(SwarmMetrics.recordPeek, max(room.width - Space.md * 2, 0))
                self.peek(peek.tick, heads: members.heads)
                    .frame(width: width)
                    .offset(x: min(max(peek.x - width / 2, Space.md), max(room.width - width - Space.md, Space.md)),
                            y: band + Space.sm)
                    .allowsHitTesting(false)
                    .transition(.opacity.animation(Motion.leave))
                    .id(peek.tick.id)
            }
            // Heads are flown here, over the band, so its clip never cuts them.
            ForEach(headFlights) { item in
                let face = item.head.face
                let standing = SwarmSeatState(item.head, finished: members.finished).tile
                if let lifts = item.lifts {
                    HeadFlight(flight: item.flight, lifts: lifts, streak: face.colour) {
                        landed(item)
                    } content: {
                        BobbleHead(image: face.image, colour: face.colour, role: face.role, standing: standing,
                                   width: max(item.flight.from.width, item.flight.to.width))
                    }
                } else {
                    FlightView(flight: item.flight) {
                        landed(item)
                    } content: {
                        BobbleHead(image: face.image, colour: face.colour, role: face.role, standing: standing,
                                   width: item.flight.from.width)
                    }
                }
            }
            if bursts > 0, !reduceMotion,
               let frame = headFrame(swarm.coordinator?.name ?? "", seats: seats, layout: layout) {
                Confetti(origin: CGPoint(x: frame.midX, y: frame.midY))
                    .id(bursts)
            }
        }
        .frame(width: room.width, height: room.height, alignment: .topLeading)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .motion(Motion.reveal, value: members.picked?.member.name)
        .motion(Motion.reveal, value: model.board != nil)
        .motion(Motion.arrive, value: first?.head.member.name)
        .motion(Motion.hover, value: peek?.tick.id)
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
            // The line changes when a post lands, not on a clock.
            turn: swarm.posts.count,
            branch: member.role == .coordinator ? swarms?.baseBranch(of: swarm.id) : swarms?.branch(of: member),
            progress: member.merged.map {
                SwarmGit.Progress(commits: $0.commits, added: $0.added, removed: $0.removed)
            } ?? progress[member.name],
            width: width,
            open: head.standing == .stoodDown || head.isViewer ? nil : { store.selectSession(member.sessionID) },
            posts: { model.openBoard(member: member.name) },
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

    // What a tick on the record stands for, shown while it is pointed at.
    @ViewBuilder
    private func peek(_ tick: SwarmRecord.Tick, heads: [String: SwarmHeads.Head]) -> some View {
        let item = swarm.feed.first { $0.id == tick.id }
        Group {
            switch item {
            case .post(let post):
                SwarmPostRow(post: post, viewer: viewer.name, isUnfolded: .constant(false),
                             face: heads[post.from]?.face)
                    .padding(.horizontal, Space.sm)
            case .event(let event):
                SwarmEventRow(event: event, base: swarms?.baseBranch(of: swarm.id), face: heads[event.member]?.face)
                    .padding(.vertical, Space.xs)
            case nil:
                EmptyView()
            }
        }
        .floatingCard(cornerRadius: Radius.floating)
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
