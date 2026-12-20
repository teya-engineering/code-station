import SwiftUI
import StationCore

// Board entries keep their original ids so a link from a member card still selects
// the same post when a transcript arrives. Calls only live in their own transcripts.
struct SwarmActivity {
    enum Filter: String, CaseIterable { case all = "All", messages = "Posts", actions = "Actions" }

    struct Event: Identifiable {
        enum Content {
            case start
            case message(Swarm.Post)
            case change(Swarm.Event)
            case tool(ToolUse, path: String)
            case request(PermissionRequest)
            case decision(Swarm.Decision)
        }

        let id: String
        let date: Date
        let from: String
        var to: [String] = []
        let content: Content
        let label: String
        let icon: String

        var post: Swarm.Post? {
            if case .message(let post) = content { return post }
            return nil
        }

        var request: PermissionRequest? {
            if case .request(let request) = content { return request }
            return nil
        }

        var decision: Swarm.Decision? {
            if case .decision(let decision) = content { return decision }
            return nil
        }

        var merge: Swarm.Merge? {
            if case .change(let event) = content, event.kind == .merged { return event.merge ?? Swarm.Merge(date: date) }
            return nil
        }

        // A commit is a moment on a lane, not a stretch of work.
        var isCommit: Bool {
            guard case .tool(let call, _) = content, call.name == "Bash" else { return false }
            return ToolPresentation.shellCommand(in: call.input)?.contains("git commit") == true
        }

        var failed: Bool {
            if case .tool(let call, _) = content { return call.isError && !call.isRunning }
            return false
        }

        // A merge and the report are the moments the timeline marks, as well as posts.
        var isRoute: Bool {
            if case .change(let event) = content { return event.kind == .merged || event.kind == .reported }
            return post != nil
        }

        var counts: (added: Int, removed: Int)? {
            switch content {
            case .change(let event):
                if let merge = event.merge { return (merge.added, merge.removed) }
            case .tool(let call, let path) where !call.isError && !call.isRunning:
                let item = ToolPresentationCache.presentation(for: call, projectPath: path)
                if let added = item.added, let removed = item.removed { return (added, removed) }
            default: break
            }
            return nil
        }

        func involves(_ member: String) -> Bool { member == from || to.contains(member) }

        func matches(_ query: String) -> Bool {
            guard !query.isEmpty else { return true }
            if label.localizedCaseInsensitiveContains(query) || ("@" + from).localizedCaseInsensitiveContains(query)
                || to.contains(where: { ("@" + $0).localizedCaseInsensitiveContains(query) }) { return true }
            if let post {
                return "#\(post.number)".contains(query) || post.kind?.title.localizedCaseInsensitiveContains(query) == true
            }
            if case .tool(let tool, let path) = content {
                return ToolPresentationCache.presentation(for: tool, projectPath: path).changes.contains {
                    $0.name.localizedCaseInsensitiveContains(query)
                }
            }
            return request?.subject.localizedCaseInsensitiveContains(query) == true
        }

        var description: String {
            let recipients = to.isEmpty ? "" : " to " + to.joined(separator: ", ")
            let number = post.map { "Post #\($0.number), " } ?? ""
            return "\(number)\(from)\(recipients), \(label)"
        }
    }

    static let startID = "start"

    let record: SwarmRecord
    let events: [Event]
    let positions: [String: Int]
    let work: [Event]
    let routes: [Event]
    // Answered requests, which keep a mark on the lane of the member that asked.
    let answers: [Event]
    // Who a worker reports to before its branch is merged.
    let checkers: Set<String>

    // How far a worker's branch has got. The number is how many steps are behind it.
    enum Stage: Int, CaseIterable {
        case notJoined, briefed, working, inCheck, merged

        var title: String {
            switch self {
            case .notJoined: "Not joined"
            case .briefed: "Briefed"
            case .working: "Working"
            case .inCheck: "In check"
            case .merged: "Merged"
            }
        }
    }

    init(_ swarm: Swarm, messages: (UUID) -> [ChatMessage] = { _ in [] },
         path: (UUID) -> String = { _ in "" }, question: (UUID) -> PermissionRequest? = { _ in nil },
         now: Date = Date()) {
        let lead = Swarm.coordinatorName
        var recordedThrough = swarm.createdAt
        var rows = [Event(id: Self.startID, date: swarm.createdAt, from: lead, content: .start,
                          label: "Started the swarm", icon: "point.3.connected.trianglepath.dotted")]
        for item in swarm.feed {
            switch item {
            case .post(let post):
                let icon = switch post.kind {
                case .brief: "arrow.triangle.branch"
                case .problem: "exclamationmark.triangle"
                case .signOff: "checkmark"
                case nil: "envelope"
                }
                rows.append(Event(id: item.id, date: item.date, from: post.from, to: post.to,
                                  content: .message(post), label: post.text, icon: icon))
            case .event(let event):
                let label: String
                let icon: String
                var to: [String] = []
                switch event.kind {
                case .joined:
                    label = "Joined on \(event.agent.title)"
                    icon = "person.badge.plus"
                case .removed:
                    label = "Stood down"
                    icon = "person.badge.minus"
                case .merged:
                    label = "Merged \(counted(event.merge?.commits ?? 0, "commit"))"
                    icon = "arrow.triangle.merge"
                    to = [lead]
                case .stopped:
                    label = "Stopped turns for " + event.stopped.map { "@\($0)" }.joined(separator: ", ")
                    icon = "pause.fill"
                    to = event.stopped
                case .reported:
                    label = "Wrote the report"
                    icon = "doc.text"
                }
                rows.append(Event(id: item.id, date: item.date, from: event.member, to: to,
                                  content: .change(event), label: label, icon: icon))
            }
        }
        for decision in swarm.decisions ?? [] {
            rows.append(Event(id: decision.id.uuidString, date: decision.date, from: decision.member,
                              content: .decision(decision), label: decision.allowed ? "Access allowed" : "Access denied",
                              icon: decision.allowed ? "checkmark.shield" : "xmark.shield"))
        }
        for member in swarm.members where !member.removed {
            let root = path(member.sessionID)
            for message in messages(member.sessionID) where message.role == .assistant && message.date >= swarm.createdAt {
                for (index, call) in message.tools.enumerated() {
                    guard SwarmToolCall(tool: call) == nil,
                          call.name == "Bash" || call.name == "Read" || ToolUse.editTools.contains(call.name)
                            || call.written != nil else { continue }
                    let presentation = ToolPresentationCache.presentation(for: call, projectPath: root)
                    let icon = call.name == "Bash" ? "terminal" : call.name == "Read" ? "eye" : "pencil"
                    let date = call.startedAt ?? message.date
                    guard date >= swarm.createdAt else { continue }
                    recordedThrough = max(recordedThrough, call.finishedAt ?? date)
                    rows.append(Event(id: "\(member.name)-\(message.id)-\(index)-\(call.id)",
                                      date: date, from: member.name, content: .tool(call, path: root),
                                      label: presentation.label, icon: icon))
                }
            }
            if let request = question(member.sessionID), swarm.decisions?.contains(where: { $0.id == request.instanceID }) != true {
                rows.append(Event(id: request.instanceID.uuidString, date: request.askedAt, from: member.name,
                                  content: .request(request), label: request.questions.first?.text ??
                                    (request.detail.isBlank ? request.title : request.detail),
                                  icon: request.isQuestion ? "questionmark.bubble" : "exclamationmark.shield"))
            }
        }
        rows.sort { $0.date < $1.date }
        events = rows
        positions = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.id, $0) })
        work = rows.filter { if case .tool = $0.content { return true }; return false }
        routes = rows.filter { $0.isRoute || $0.request != nil }
        answers = rows.filter { $0.decision != nil }
        let verifiers = swarm.members.filter { $0.role == .verifier }.map(\.name)
        checkers = Set(verifiers.isEmpty ? [lead] : verifiers)
        recordedThrough = max(recordedThrough, rows.last?.date ?? swarm.createdAt)
        record = SwarmRecord(swarm, now: swarm.coordinator?.stoppedAt == nil ? max(recordedThrough, now) : recordedThrough)
    }

    // A branch is in check once its worker has reported to whoever checks it. A problem
    // sent the other way does not move it back, since the branch is still being checked.
    func stage(of member: Swarm.Member, through index: Int) -> Stage {
        let live = index >= events.count - 1
        let date = events[min(max(0, index), events.count - 1)].date
        if !live && member.joinedAt > date { return .notJoined }
        if let merge = member.merged, live || merge.date <= date { return .merged }
        let seen = events.prefix(index + 1).filter { $0.from == member.name }
        if seen.contains(where: { $0.post != nil && !checkers.isDisjoint(with: $0.to) }) { return .inCheck }
        if seen.contains(where: { if case .tool = $0.content { true } else { false } }) { return .working }
        return .briefed
    }

    // What a member is doing, in a few words, for the line under its name. A worker's
    // line is the step its branch has reached. A verifier names the branch it is
    // checking, and the coordinator says what it waits for.
    func doing(of member: Swarm.Member, through index: Int, finished: Bool) -> String {
        let live = index >= events.count - 1
        let date = events[min(max(0, index), events.count - 1)].date
        switch member.role {
        case .worker:
            return stage(of: member, through: index).title
        case .verifier:
            if !live && member.joinedAt > date { return Stage.notJoined.title }
            guard let branch = checking(by: member.name, through: index) else { return "Waiting for a report" }
            return "Checking \(branch)"
        case .coordinator:
            if finished && live { return "Reported to you" }
            let branches = events.prefix(index + 1).reduce(into: (briefed: Set<String>(), merged: Set<String>())) { sets, event in
                if event.post?.kind == .brief { sets.briefed.formUnion(event.to.filter { !checkers.contains($0) }) }
                if event.merge != nil { sets.merged.insert(event.from) }
            }
            if branches.briefed.isEmpty { return "Splitting the task" }
            return branches.briefed.isSubset(of: branches.merged) ? "All merged" : "Waiting for reports"
        }
    }

    // The branch a verifier has been asked to check and has not answered yet, oldest
    // first. A report puts a branch in line. A problem sends it back to its worker, and a
    // sign-off or its merge takes it out. A sign-off names no branch of its own, so it
    // clears the one its words name, or the oldest in line.
    private func checking(by verifier: String, through index: Int) -> String? {
        var line: [String] = []
        for event in events.prefix(index + 1) {
            if event.merge != nil {
                line.removeAll { $0 == event.from }
            } else if let post = event.post {
                if post.to.contains(verifier), post.from != verifier, post.from != Swarm.coordinatorName {
                    if !line.contains(post.from) { line.append(post.from) }
                } else if post.from == verifier, post.kind == .problem {
                    line.removeAll(where: post.to.contains)
                } else if post.from == verifier, post.kind == .signOff, !line.isEmpty {
                    line.remove(at: line.firstIndex { post.text.contains($0) } ?? 0)
                }
            }
        }
        return line.first
    }

    func index(of id: String?) -> Int { id.flatMap { positions[$0] } ?? (events.count - 1) }

    func nearest(to fraction: CGFloat) -> Int {
        if fraction <= 0 { return 0 }
        if fraction >= 1 { return events.count - 1 }
        let target = record.start.addingTimeInterval(record.span * fraction)
        var low = 0, high = events.count
        while low < high {
            let mid = (low + high) / 2
            if events[mid].date <= target { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return 0 }
        if low == events.count { return low - 1 }
        return target.timeIntervalSince(events[low - 1].date) < events[low].date.timeIntervalSince(target) ? low - 1 : low
    }

    func elapsed(_ date: Date) -> String { Self.elapsed(date, since: record.start) }

    // A moment on the run's clock: how long after the start it came.
    static func elapsed(_ date: Date, since start: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    // How long something took, as short as it can be said.
    static func span(_ seconds: TimeInterval) -> String {
        if seconds < 10 { return String(format: "%.1fs", seconds) }
        let whole = Int(seconds.rounded())
        return whole < 60 ? "\(whole)s" : String(format: "%dm %02ds", whole / 60, whole % 60)
    }

    // Each merge already includes that member's earlier edits. Count only work
    // since that merge, even after the member's conversation is gone.
    func totals(through index: Int) -> (added: Int, removed: Int)? {
        var merged: Set<String> = []
        var added = 0, removed = 0
        var any = false
        for event in events.prefix(index + 1).reversed() where !merged.contains(event.from) {
            guard let counts = event.counts else { continue }
            if case .change = event.content { merged.insert(event.from) }
            added += counts.added
            removed += counts.removed
            any = true
        }
        return any ? (added, removed) : nil
    }

    func visible(through index: Int, member: String?, filter: Filter, query: String) -> [Event] {
        let search = query.trimmed
        return events.prefix(index + 1).reversed().filter { event in
            if let member, !event.involves(member) { return false }
            if filter != .all && (filter == .messages) != (event.post != nil) { return false }
            return event.matches(search)
        }
    }

    // Posts have no thread ids. The next post back is a useful link even if it
    // turns out to be about something else.
    func following(_ post: Swarm.Post, through index: Int) -> (message: Event?, action: Event?) {
        let later = events.prefix(index + 1).dropFirst(self.index(of: Swarm.FeedItem.postID(post.number)) + 1)
        let reply = later.first { $0.post != nil && post.to.contains($0.from) && $0.to.contains(post.from) }
        let action = later.first { event in
            guard post.to.contains(event.from) else { return false }
            switch event.content {
            case .tool, .request: return true
            case .change(let change): return change.kind == .merged
            default: return false
            }
        }
        return (reply, action)
    }
}

@MainActor
@Observable
final class SwarmPlayback {
    enum Panel: Hashable { case inspect, history, result, changes, brief, team }
    // The present moment the scale runs to. A clock moves it while the run is open,
    // so the track and the elapsed time keep going between events.
    var now = Date()
    // The pages of a swarm's room, one for each stop of its track.
    enum Page: Int, CaseIterable {
        case brief, team, run, handover

        var title: String {
            switch self {
            case .brief: "Brief"
            case .team: "Team"
            case .run: "Run"
            case .handover: "Handover"
            }
        }
    }

    var panel: Panel?
    // The page the person asked for. Nil follows the swarm: the run while the team
    // works, and the handover once there is a result to hand back.
    var picked: Page?
    // Which way along the track the last change of page went.
    private(set) var pageForward = true
    let review = SwarmReview()
    // The views in the order their tools stand on the rail, and which way the last swap
    // between two of them went, so the new one comes in from the side of travel.
    static let views: [Panel] = [.brief, .team, .changes, .history, .result]
    private(set) var panelForward = true
    // The open panel and the tools it hangs from, so a press on neither puts it away.
    @ObservationIgnored let panelZone = ClickAwayZone()
    // What Board history was opened on.
    var history = SwarmBandModel.Board()
    var member: String?
    var selection: String?
    var cursor: String?
    var filter = SwarmActivity.Filter.all
    var query = ""
    var searching = false
    var flight: UUID?
    // The event under the pointer, whose routes light on the timeline.
    var hovered: String?
    var noticesOpen = true
    var dragPosition: CGFloat?
    var dragging: Bool { dragPosition != nil }

    var live: Bool { cursor == nil }

    // The page on show. The handover has nothing to show until the team is done.
    func page(for swarm: Swarm) -> Page {
        let ready = swarm.canHandBack
        guard let picked, picked != .handover || ready else { return ready ? .handover : .run }
        return picked
    }

    func open(_ page: Page, in swarm: Swarm) {
        let from = self.page(for: swarm)
        guard page != from else { return }
        pageForward = page.rawValue > from.rawValue
        picked = page
    }

    // Turns to the run, for something that points at a row of Activity or at a member.
    func showRun() {
        if picked != .run { pageForward = (picked ?? .handover).rawValue < Page.run.rawValue }
        picked = .run
    }

    // Lets the page follow the swarm again.
    func followSwarm() {
        if picked != nil { pageForward = true }
        picked = nil
    }

    func chosen(in log: SwarmActivity) -> SwarmActivity.Event? {
        if let selection, let index = log.positions[selection], index <= log.index(of: cursor) { return log.events[index] }
        if member != nil { return nil }
        if filter != .all || !query.isBlank {
            return log.visible(through: log.index(of: cursor), member: member, filter: filter, query: query).first
        }
        if live, let pending = log.events.first(where: { $0.request != nil }) { return pending }
        return log.events[log.index(of: cursor)]
    }

    // The row the person opened, which stands open in the log and is ringed on the
    // weave. Nothing is open until they pick something.
    func opened(in log: SwarmActivity) -> SwarmActivity.Event? {
        guard let selection, let index = log.positions[selection], index <= log.index(of: cursor) else { return nil }
        return log.events[index]
    }

    // Opens a row, or closes it when it is the one already open.
    func toggle(_ event: SwarmActivity.Event, in log: SwarmActivity) {
        if selection == event.id {
            selection = nil
            flight = nil
        } else {
            inspect(event, in: log)
        }
    }

    func clear() {
        flight = nil
        member = nil
        selection = nil
        query = ""
        searching = false
        filter = .all
    }

    func pick(_ name: String) {
        let next = name == member ? nil : name
        clear()
        member = next
    }

    func inspect(_ event: SwarmActivity.Event, in log: SwarmActivity) {
        if event.request != nil {
            cursor = nil
        } else if log.index(of: event.id) > log.index(of: cursor) {
            cursor = event.id
        }
        if let member, !event.involves(member) { self.member = nil }
        if filter != .all && (filter == .messages) != (event.post != nil) { filter = .all }
        if !event.matches(query.trimmed) { query = "" }
        selection = event.id
        flight = event.post == nil ? nil : UUID()
    }

    func showHistory() {
        history = .init(row: selection, member: member)
        panel = .history
    }

    // Opens one of the rail's views, or closes it when it is the one already open.
    func toggle(_ view: Panel) {
        guard panel != view else {
            panel = nil
            return
        }
        if let from = panel.flatMap(Self.views.firstIndex), let to = Self.views.firstIndex(of: view) {
            panelForward = to > from
        }
        if view == .history { showHistory() } else { panel = view }
    }

    func seek(_ index: Int, in log: SwarmActivity) {
        clear()
        let last = log.events.count - 1
        let event = log.events[min(max(0, index), last)]
        cursor = index >= last ? nil : event.id
        if !dragging && event.post != nil { flight = UUID() }
    }
}
