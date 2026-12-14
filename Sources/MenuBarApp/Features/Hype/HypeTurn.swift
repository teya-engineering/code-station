import Foundation

// One turn of a session, read the way Hype mode draws it: everything that happened as one
// list in the order it happened, with a time on each entry. It is worked out from the
// same messages and calls the transcript shows, so the two can never disagree, and it
// keeps nothing of its own.
struct HypeTurn: Equatable {
    enum Phase: Equatable {
        // Nothing has been asked in this session yet.
        case empty
        case running
        // Stopped on a question only the person can answer.
        case asking
        case done
        // The person called the turn off.
        case stopped
        case failed

        var hasEnded: Bool { self == .done || self == .stopped || self == .failed }
    }

    // What one call did to one file.
    struct Touch: Equatable {
        var path: String
        var changes = false
        var added = 0
        var removed = 0
    }

    struct Event: Identifiable, Equatable {
        enum Status: Equatable { case running, done, failed, interrupted }

        let id: String
        var kind: Theme.CallKind
        var verb = ""
        // The one thing the call is about, as its row in the transcript names it.
        var subject = ""
        // The file the call names, inside the project. Nil for a command or a search,
        // which have the whole repository in hand rather than one file.
        var file: String?
        var touches: [Touch] = []
        // Files a search turned up.
        var found: [String] = []
        var note: String?
        var added: Int?
        var removed: Int?
        // Everything the call changed, with what ran inside an agent it started counted
        // in. A row shows the call's own figures and the turn's totals use these.
        var linesAdded = 0
        var linesRemoved = 0
        // Files the call is known to have changed without saying which, as a command
        // does when its change is too large to keep.
        var unlistedFiles = 0
        var status = Status.done
        // Seconds from the start of the turn.
        var start: TimeInterval = 0
        var end: TimeInterval?
        // The step of the plan that was in hand when this happened.
        var step: Int?
        // What the agent said or thought, for an entry that is words rather than a call.
        var say: String?
        // The last line a command printed.
        var tail: String?

        var isCall: Bool { kind != .thinking && kind != .waiting }

        // The same words the transcript's receipt ends on.
        var outcome: String {
            switch status {
            case .running: return kind == .waiting ? "waiting" : "running"
            case .interrupted: return "interrupted"
            case .done, .failed:
                if status == .done, let added, let removed { return "+\(added) −\(removed)" }
                return note ?? (status == .failed ? "failed" : "")
            }
        }

        var spoken: String {
            [verb.lowercased(), subject, outcome].filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    struct Step: Equatable {
        enum State: Equatable { case pending, current, done }
        var title: String
        var state: State
    }

    // The agent's todo list as one call left it. `at` is the event that wrote it.
    struct Plan: Equatable {
        var at: Int
        var steps: [Step]

        var current: Int? { steps.firstIndex { $0.state == .current } }
        var doneCount: Int { steps.count { $0.state == .done } }
    }

    // What is known about the turn from outside its messages.
    struct Live {
        var busy = false
        var failed = false
        var activeTools: Set<String> = []
        var runningAgents: Set<String> = []
        var question: PermissionRequest?
        var ending: TurnEnding?
        var now = Date()
    }

    struct Message: Identifiable, Equatable {
        let id: String
        let role: MessageRole
        let text: String
        let date: Date
        var attachments: [String] = []
        // The map stops here when these words are replayed. The request precedes all
        // events, and the final answer follows the last event.
        let eventIndex: Int
        var isAnswer = false
    }

    var phase = Phase.empty
    var prompt = ""
    var promptID: UUID?
    var started = Date.distantPast
    var ended: Date?
    var events: [Event] = []
    var plans: [Plan] = []
    // The reply the turn ended on.
    var answer = ""
    var messages: [Message] = []

    var updates: [Message] { Array(messages.dropFirst()) }

    init() {}

    init(messages: [ChatMessage], projectPath: String, live: Live,
         hits: (ToolUse) -> [String] = { _ in [] }) {
        // A prompt sent into a running turn does not start a new one.
        guard let promptIndex = messages.lastIndex(where: { $0.role == .user && $0.steered != true })
            ?? messages.lastIndex(where: { $0.role == .user }) else { return }
        let asked = messages[promptIndex]
        prompt = asked.text
        promptID = asked.id
        started = asked.date
        self.messages = [Message(id: asked.id.uuidString, role: .user, text: asked.text,
                                 date: asked.date, attachments: asked.attachments ?? [], eventIndex: -1)]

        // Events are listed in the order they began, so a start never falls before the
        // one ahead of it. A finish is kept as recorded: calls run side by side, and one
        // that ends late must not push back the calls that began while it ran.
        var cursor: TimeInterval = 0
        var latest: TimeInterval = 0
        func moment(_ date: Date?) -> TimeInterval {
            cursor = max(cursor, date.map { $0.timeIntervalSince(started) } ?? cursor)
            latest = max(latest, cursor)
            return cursor
        }

        var todos: [Int: [Step]] = [:]
        var lastProse: (event: Int, message: Int, text: String)?
        for message in messages[(promptIndex + 1)...] {
            guard message.role == .assistant else {
                if !message.text.isBlank || !(message.attachments ?? []).isEmpty {
                    self.messages.append(Message(id: message.id.uuidString, role: message.role,
                                                 text: message.text, date: message.date,
                                                 attachments: message.attachments ?? [], eventIndex: events.count - 1))
                }
                continue
            }
            for block in message.blocks {
                switch block {
                case .prose(let id, let text, let date), .thinking(let id, let text, let date):
                    guard !text.isBlank else { continue }
                    events.append(Event(id: "\(message.id)-\(id)", kind: .thinking, verb: "THINK",
                                        start: moment(date), say: Self.sentence(text)))
                    if case .prose = block {
                        self.messages.append(Message(id: "\(message.id)-\(id)", role: .assistant, text: text,
                                                     date: date ?? message.date, eventIndex: events.count - 1))
                        lastProse = (events.count - 1, self.messages.count - 1, text)
                    }
                case .tools(_, let nodes):
                    for node in nodes {
                        var event = Self.event(for: node, projectPath: projectPath, live: live, hits: hits)
                        event.start = moment(node.tool.startedAt)
                        event.end = node.tool.finishedAt.map { max(event.start, $0.timeIntervalSince(started)) }
                        latest = max(latest, event.end ?? event.start)
                        if node.tool.name == "TodoWrite", let steps = Self.steps(in: node.tool) {
                            todos[events.count] = steps
                        }
                        events.append(event)
                    }
                }
            }
        }

        if live.busy {
            phase = live.question == nil ? .running : .asking
        } else if live.failed || live.ending?.outcome == .failed {
            phase = .failed
        } else {
            phase = live.ending?.outcome == .stopped ? .stopped : .done
        }

        // Once the turn is over its last words are the answer, not one more thought.
        if phase.hasEnded, let lastProse, lastProse.event == events.count - 1 {
            answer = lastProse.text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.messages[lastProse.message].isAnswer = true
            events.removeLast()
        }

        if phase == .asking, let question = live.question {
            let line = question.subject.split(separator: "\n").first.map(String.init) ?? question.title
            events.append(Event(id: "ask-\(question.id)", kind: .waiting, verb: "ASK",
                                subject: question.isQuestion ? question.title : line,
                                status: .running, start: moment(question.askedAt)))
        }

        if phase.hasEnded {
            // An ending kept from an earlier turn says nothing about this one.
            let own = live.ending.flatMap { $0.ended >= started ? $0.ended : nil }
            let last = messages[(promptIndex + 1)...].last?.date
            ended = own ?? max(started.addingTimeInterval(latest), last ?? started)
        }
        let close = ended.map { max(latest, $0.timeIntervalSince(started)) }

        // Words have no end of their own: a thought lasts until the next thing happens.
        for index in events.indices where events[index].kind == .thinking {
            if index + 1 < events.count {
                events[index].end = events[index + 1].start
            } else {
                events[index].end = close
                if close == nil { events[index].status = .running }
            }
        }

        var current: Int?
        for index in events.indices {
            if let steps = todos[index] {
                let plan = Plan(at: index, steps: steps)
                plans.append(plan)
                current = plan.current
            }
            events[index].step = current
        }
    }

    // MARK: - One call

    static func kind(of tool: ToolUse) -> Theme.CallKind {
        switch tool.name {
        case "Read", "WebFetch", "NotebookRead": .read
        case "Grep", "Glob", "WebSearch": .search
        case "Edit", "Write", "Delete", "MultiEdit", "NotebookEdit": .change
        case "Bash": .command
        default: .other
        }
    }

    private static func event(for node: ToolNode, projectPath: String, live: Live,
                              hits: (ToolUse) -> [String]) -> Event {
        let tool = node.tool
        let presentation = ToolPresentationCache.presentation(for: tool, projectPath: projectPath)
        var event = Event(id: tool.id, kind: kind(of: tool))
        event.verb = (presentation.icon == nil ? tool.name : presentation.verb).uppercased()
        event.subject = presentation.argument.isEmpty ? tool.status ?? "" : presentation.argument

        let working = live.activeTools.contains(tool.id)
            || tool.backgroundAgentID.map(live.runningAgents.contains) == true
        event.status = working ? .running
            : tool.isRunning ? .interrupted
            : tool.isError ? .failed : .done

        event.note = ActivitySpine.outcomeNote(node: node, presentation: presentation)
        if !tool.isError, let added = presentation.added, let removed = presentation.removed {
            event.added = added
            event.removed = removed
        }
        if tool.name == "Bash" {
            event.tail = (tool.result ?? tool.status)?
                .split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) }
                .map { String($0.prefix(200)) }
        }

        if event.kind == .read || event.kind == .change, let path = presentation.filePath {
            event.file = relative(path, to: projectPath)
        }
        // What ran inside an agent is not drawn on its own, but the files it touched are
        // still part of what the turn did, so they count under the call that started it.
        func gather(_ node: ToolNode) {
            let tool = node.tool
            let presentation = ToolPresentationCache.presentation(for: tool, projectPath: projectPath)
            let kind = kind(of: tool)
            if !tool.isError {
                event.linesAdded += presentation.added ?? 0
                event.linesRemoved += presentation.removed ?? 0
                event.unlistedFiles += max(0, presentation.changedFiles - max(presentation.changes.count,
                                                                             kind == .change ? 1 : 0))
                if kind == .read, let path = presentation.filePath, tool.name == "Read" {
                    event.touches.append(Touch(path: relative(path, to: projectPath)))
                } else if kind == .change, let path = presentation.filePath {
                    event.touches.append(Touch(path: relative(path, to: projectPath), changes: true,
                                               added: presentation.added ?? 0,
                                               removed: presentation.removed ?? 0))
                } else if !presentation.changes.isEmpty {
                    event.touches += presentation.changes.map {
                        Touch(path: $0.name, changes: true, added: $0.added, removed: $0.removed)
                    }
                }
                if kind == .search, !tool.isRunning { event.found += hits(tool) }
            } else if let path = presentation.filePath, kind == .read || kind == .change {
                // A call that failed still pointed at its file.
                event.found.append(relative(path, to: projectPath))
            }
            node.children.forEach(gather)
        }
        gather(node)
        return event
    }

    static func relative(_ path: String, to projectPath: String) -> String {
        guard !projectPath.isEmpty else { return path }
        let root = projectPath.hasSuffix("/") ? projectPath : projectPath + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    // The files a search names in what it printed. A search answers with a path on each
    // line, alone or ahead of the line it matched, so anything that does not look like a
    // path to a file is left out.
    static func hits(in tool: ToolUse, projectPath: String, limit: Int = 12) -> [String] {
        guard tool.name == "Grep" || tool.name == "Glob", !tool.isError,
              let result = tool.result else { return [] }
        var seen: Set<String> = []
        var found: [String] = []
        for line in result.split(separator: "\n").prefix(400) {
            var candidate = line.trimmingCharacters(in: .whitespaces)
            if let colon = candidate.firstIndex(of: ":") { candidate = String(candidate[..<colon]) }
            guard !candidate.isEmpty, !candidate.contains(" ") || candidate.hasPrefix("/"),
                  let dot = candidate.lastIndex(of: "."),
                  !candidate[dot...].contains("/"),
                  (2...9).contains(candidate[dot...].count) else { continue }
            let path = relative(candidate, to: projectPath)
            guard seen.insert(path).inserted else { continue }
            found.append(path)
            if found.count == limit { break }
        }
        return found
    }

    private static func steps(in tool: ToolUse) -> [Step]? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(tool.input.utf8)) as? [String: Any],
              let todos = object["todos"] as? [[String: Any]], !todos.isEmpty else { return nil }
        return todos.map { todo in
            let state: Step.State = switch todo["status"] as? String {
            case "completed": .done
            case "in_progress": .current
            default: .pending
            }
            return Step(title: todo["content"] as? String ?? "", state: state)
        }
    }

    // The last sentence of a stretch of words, on one line: what there is room to show
    // of what the agent is saying right now.
    static func sentence(_ text: String) -> String {
        let line = text.split(separator: "\n").last { !$0.allSatisfy(\.isWhitespace) }.map(String.init) ?? ""
        let plain = line.trimmingCharacters(in: CharacterSet(charactersIn: " #*-`>\t"))
        return String(plain.prefix(240))
    }

    // MARK: - The turn at one moment

    struct FileState: Identifiable, Equatable {
        var path: String
        var reads = 0
        var edits = 0
        var added = 0
        var removed = 0
        // The events that touched it, in order.
        var events: [Int] = []

        var id: String { path }
        var isTouched: Bool { reads + edits > 0 }
        var name: String { (path as NSString).lastPathComponent }

        var facts: String {
            var parts: [String] = []
            if reads > 0 { parts.append(reads == 1 ? "Read once" : "Read \(reads) times") }
            if edits > 0 {
                parts.append("\(edits == 1 ? "Changed once" : "Changed \(edits) times"), +\(added) −\(removed)")
            }
            return parts.isEmpty ? "Found, not opened" : parts.joined(separator: ". ")
        }
    }

    // Everything the stage shows, worked out from the events up to one of them. The live
    // view asks for the last event and a replay for an earlier one, so going back in time
    // is the same sum stopped sooner.
    struct Snapshot: Equatable {
        var index = -1
        var active: Event?
        var files: [FileState] = []
        var calls = 0
        var fails = 0
        var added = 0
        var removed = 0
        var plan: Plan?
        var stepCalls: [Int: Int] = [:]
        // What the agent last said, while it is still recent enough to be about this.
        var say = ""

        // Files changed by calls that did not say which.
        var unlistedFiles = 0

        var changedFiles: Int { files.count { $0.edits > 0 } + unlistedFiles }
        func file(_ path: String) -> FileState? { files.first { $0.path == path } }
    }

    var lastIndex: Int { events.count - 1 }

    func snapshot(upTo index: Int? = nil) -> Snapshot {
        let last = min(index ?? lastIndex, lastIndex)
        var snapshot = Snapshot(index: last)
        guard last >= 0 else { return snapshot }
        var order: [String: Int] = [:]
        func file(_ path: String, _ change: (inout FileState) -> Void) {
            if let place = order[path] {
                change(&snapshot.files[place])
            } else {
                order[path] = snapshot.files.count
                var state = FileState(path: path)
                change(&state)
                snapshot.files.append(state)
            }
        }
        var saidAt = -4
        for (place, event) in events[...last].enumerated() {
            if let say = event.say {
                snapshot.say = say
                saidAt = place
            }
            guard event.isCall else { continue }
            snapshot.calls += 1
            if event.status == .failed { snapshot.fails += 1 }
            if let step = event.step { snapshot.stepCalls[step, default: 0] += 1 }
            snapshot.added += event.linesAdded
            snapshot.removed += event.linesRemoved
            snapshot.unlistedFiles += event.unlistedFiles
            for path in event.found { file(path) { _ in } }
            for touch in event.touches {
                file(touch.path) { state in
                    state.events.append(place)
                    if touch.changes {
                        state.edits += 1
                        state.added += touch.added
                        state.removed += touch.removed
                    } else {
                        state.reads += 1
                    }
                }
            }
        }
        if last - saidAt > 3 { snapshot.say = "" }
        snapshot.active = events[last]
        // Calls run side by side. While one is still at work it is what the agent is
        // doing, even when a quicker call that began after it has already finished.
        if index == nil, events[last].kind != .waiting, !(events[last].isCall && events[last].status == .running),
           let running = events.last(where: { $0.isCall && $0.status == .running }) {
            snapshot.active = running
        }
        snapshot.plan = plans.last { $0.at <= last }
        return snapshot
    }

    // Where on the tape each step of the plan began: the first call made while it was
    // the one in hand.
    var stepStarts: [(step: Int, event: Int)] {
        var seen: Set<Int> = []
        var starts: [(Int, Int)] = []
        for (index, event) in events.enumerated() where event.isCall {
            guard let step = event.step, seen.insert(step).inserted else { continue }
            starts.append((step, index))
        }
        return starts.map { (step: $0.0, event: $0.1) }
    }

    // How long the turn has run, to the moment given while it is still going.
    func elapsed(at now: Date) -> TimeInterval {
        guard phase != .empty else { return 0 }
        return max(0, (ended ?? now).timeIntervalSince(started))
    }

    // A minute and seconds, the way the stage writes every time on it.
    static func clock(_ seconds: TimeInterval) -> String { TurnReceipt.clock(max(0, seconds)) }
}

// Where each file sits on the disc. Folders are sectors: the files of one folder stand
// together, and a folder with more files gets a wider slice. Angles are in degrees, from
// the right, going round the way a clock does.
struct HypeMapLayout: Equatable {
    struct Node: Equatable {
        // Which of `StageMetrics.rings` the file stands on.
        var ring: Int
        var angle: Double
        // A file on the far half of the disc has its name above it, clear of the disc.
        var labelAbove: Bool
        var sector: Int
    }

    struct Sector: Equatable {
        var name: String
        var start: Double
        var end: Double
    }

    static let maxSectors = 7
    static let gap = 10.0
    static let firstAngle = 190.0

    var nodes: [String: Node] = [:]
    var sectors: [Sector] = []

    init(files: [String] = []) {
        guard !files.isEmpty else { return }
        let inside = files.filter { !$0.hasPrefix("/") && !$0.hasPrefix("~") }
        let folders = inside.map { Array($0.split(separator: "/").dropLast()) }
        // A repository whose work all sits under one folder would be a single sector, so
        // the folders every file shares are dropped and the next level down is drawn.
        var shared = folders.first ?? []
        for folder in folders.dropFirst() {
            shared = Array(zip(shared, folder).prefix { $0 == $1 }.map(\.0))
        }
        let here = shared.last.map(String.init) ?? "root"

        var groups: [(name: String, files: [String])] = []
        func add(_ file: String, to name: String) {
            if let place = groups.firstIndex(where: { $0.name == name }) {
                groups[place].files.append(file)
            } else {
                groups.append((name, [file]))
            }
        }
        for file in files {
            if file.hasPrefix("/") || file.hasPrefix("~") {
                add(file, to: "outside")
            } else {
                let rest = file.split(separator: "/").dropLast().dropFirst(shared.count)
                add(file, to: rest.first.map(String.init) ?? here)
            }
        }
        if groups.count > Self.maxSectors {
            let rest = groups[(Self.maxSectors - 1)...].flatMap(\.files)
            groups = Array(groups[..<(Self.maxSectors - 1)]) + [("other", rest)]
        }

        let room = 360 - Self.gap * Double(groups.count)
        let weight = groups.reduce(0.0) { $0 + Double($1.files.count + 1) }
        var angle = Self.firstAngle
        for (index, group) in groups.enumerated() {
            let span = room * Double(group.files.count + 1) / weight
            sectors.append(Sector(name: group.name.uppercased(), start: angle, end: angle + span))
            let count = group.files.count
            let rings = count > 8 ? [2, 1, 0] : count > 2 ? [2, 1] : [2]
            for (place, file) in group.files.enumerated() {
                let at = angle + span * (Double(place) + 0.5) / Double(count)
                nodes[file] = Node(ring: rings[place % rings.count],
                                   angle: at.truncatingRemainder(dividingBy: 360),
                                   labelAbove: sin(at * .pi / 180) < -0.2,
                                   sector: index)
            }
            angle += span + Self.gap
        }
    }
}
