import SwiftUI
import StationCore

// Sequential tool calls share one spine. Every call keeps a one-line receipt in the
// transcript, so finishing work never takes history away or moves the prose around it.
// Detail belongs to the reader: a click opens it and another click closes it.
struct ActivitySpine: View {
    let projectPath: String
    var messageID: UUID?
    var openChange: (@MainActor (String) -> Void)? = nil
    var runInShell: (@MainActor (String) -> Void)? = nil

    @State private var expanded: Set<String> = []
    @State private var showsEarlierCalls = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.agentTranscriptFocus) private var focus

    private let calls: [ToolNode]
    private let entries: [TranscriptActivityEntry]

    init(nodes: [ToolNode], projectPath: String, messageID: UUID? = nil,
         openChange: (@MainActor (String) -> Void)? = nil,
         runInShell: (@MainActor (String) -> Void)? = nil) {
        self.entries = TranscriptActivityEntry.grouped(nodes)
        self.calls = entries.compactMap { entry in
            if case .call(let node) = entry { return node }
            return nil
        }
        self.projectPath = projectPath
        self.messageID = messageID
        self.openChange = openChange
        self.runInShell = runInShell
    }

    // A long turn shows only its latest calls until the reader asks for the rest. Every
    // receipt is drawn in full rather than in a lazy stack: SwiftUI guesses the height of
    // a lazy stack's unbuilt rows, and when the guess is corrected as the rows scroll into
    // view it moves the transcript's scroll position, throwing the reader up or down the
    // page. Folding keeps a long turn cheap without that guess.
    static let foldedCallCount = 30

    static func shownEntries(_ entries: [TranscriptActivityEntry],
                             showsEarlier: Bool) -> (shown: ArraySlice<TranscriptActivityEntry>, earlier: Int) {
        guard !showsEarlier, entries.count > foldedCallCount else { return (entries[...], 0) }
        return (entries.suffix(foldedCallCount), entries.count - foldedCallCount)
    }

    var body: some View {
        let (shown, earlier) = Self.shownEntries(entries, showsEarlier: showsEarlierCalls)
        VStack(alignment: .leading, spacing: 0) {
            if !calls.isEmpty { caption }
            if earlier > 0 {
                ActivityLink(title: "show \(counted(earlier, "earlier call"))") {
                    withAnimation(reduceMotion ? nil : Motion.reveal) { showsEarlierCalls = true }
                }
                .padding(.bottom, Space.sm)
                .transition(.fold)
            }
            ForEach(shown) { entry in row(entry) }
        }
        .padding(.leading, Space.xxl)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1)
                .fill(Theme.border)
                .frame(width: 2)
                .padding(.leading, Space.xs)
        }
        // Only a reader's click changes an opened detail. Calls arriving and finishing
        // update their permanent rows without taking ownership of this state.
        .smoothlyResizes(when: expanded)
        // A jump to delegated work in this turn must find its group on the page.
        .onChange(of: focus, initial: true) {
            if let focus, focus.messageID == messageID { showsEarlierCalls = true }
        }
    }

    @ViewBuilder private func row(_ entry: TranscriptActivityEntry) -> some View {
        switch entry {
        case .agents(let nodes):
            TranscriptAgentGroup(nodes: nodes, messageID: messageID,
                                 projectPath: projectPath, openChange: openChange,
                                 runInShell: runInShell)
                .padding(.vertical, Space.sm)
        case .call(let node):
            CallReceipt(
                node: node,
                projectPath: projectPath,
                presentation: ToolPresentationCache.presentation(
                    for: node.tool, projectPath: projectPath),
                isExpanded: expanded.contains(node.id),
                onToggle: {
                    if expanded.contains(node.id) {
                        expanded.remove(node.id)
                    } else {
                        expanded.insert(node.id)
                    }
                },
                openChange: openChange,
                runInShell: runInShell)
                .equatable()
                .transition(.fadeIn)
        }
    }

    private var caption: some View {
        HStack(spacing: Space.md) {
            Text(Self.summary(calls))
                .foregroundStyle(.tertiary)
            let failures = calls.count { $0.tool.isError }
            if failures > 0 {
                Text("· \(counted(failures, "failed").uppercased())")
                    .foregroundStyle(Theme.deletion)
            }
        }
        .scaledMono(Typography.Size.micro)
        .kerning(1)
        .lineLimit(1)
        .padding(.top, Space.xxs)
        .padding(.bottom, Space.sm)
    }

    nonisolated static func flattened(_ nodes: [ToolNode]) -> [ToolNode] {
        func walk(_ node: ToolNode) -> [ToolNode] {
            [node] + node.children.flatMap(walk)
        }
        return nodes.flatMap(walk).enumerated().sorted { left, right in
            left.element.order == right.element.order
                ? left.offset < right.offset
                : left.element.order < right.element.order
        }.map(\.element)
    }

    nonisolated static func summary(_ calls: [ToolNode]) -> String {
        var verbs: [String] = []
        for call in calls {
            let verb = (BrowserToolCall(tool: call.tool) != nil ? "Browser"
                : MessageBoardToolCall(tool: call.tool) != nil ? MessageBoardToolCall.verb
                : call.tool.name).uppercased()
            if !verbs.contains(verb) { verbs.append(verb) }
        }
        let count = "\(calls.count) \(calls.count == 1 ? "CALL" : "CALLS")"
        guard !verbs.isEmpty else { return count }
        let named = verbs.prefix(3).joined(separator: ", ") + (verbs.count > 3 ? "…" : "")
        return "\(count) · \(named)"
    }

    // What a finished row says about how its call went, when there is anything to say.
    nonisolated static func outcomeNote(node: ToolNode,
                                        presentation: ToolPresentation) -> String? {
        let tool = node.tool
        // A consultation comes first: its result is guidance, or a sentence standing in
        // for it, and neither is worth counting the lines of.
        if let outcome = tool.advisorOutcome { return outcome.note }
        if tool.isError { return tool.exitCode.map { "exit \($0)" } ?? "failed" }
        if node.callCount > 0 { return counted(node.callCount, "call") }
        if presentation.resultUnavailable { return "results unavailable" }
        if let board = MessageBoardToolCall(tool: tool) { return board.outcome(of: tool.result) }
        guard presentation.notesResultLineCount, let result = tool.result else { return nil }
        return counted(CallReceipt.lineCount(result), "line")
    }
}

enum TranscriptActivityEntry: Identifiable {
    case call(ToolNode)
    case agents([ToolNode])

    var id: String {
        switch self {
        case .call(let node): "call:\(node.id)"
        case .agents(let nodes): "agents:\(nodes[0].id)"
        }
    }

    static func grouped(_ nodes: [ToolNode]) -> [Self] {
        func walk(_ node: ToolNode) -> [ToolNode] {
            node.tool.startsAgents ? [node] : [node] + node.children.flatMap(walk)
        }
        let roots = nodes.flatMap(walk).sorted { $0.order < $1.order }
        var entries: [Self] = []
        for node in roots {
            if node.tool.startsAgents {
                if case .agents(var agents)? = entries.last {
                    agents.append(node)
                    entries[entries.count - 1] = .agents(agents)
                } else {
                    entries.append(.agents([node]))
                }
            } else {
                entries.append(.call(node))
            }
        }
        return entries
    }
}

struct ToolCallExpandedDetail: View {
    let tool: ToolUse
    let projectPath: String
    let isRunning: Bool

    var body: some View {
        if isRunning {
            RunningToolIndicator(tool: tool)
        } else {
            CallDetail(
                node: ToolNode(tool: tool),
                presentation: ToolPresentationCache.presentation(
                    for: tool, projectPath: projectPath),
                openChange: nil,
                runInShell: nil)
        }
    }
}

private struct RunningToolIndicator: View {
    @Environment(\.textScale) private var textScale

    let tool: ToolUse

    var body: some View {
        HStack(spacing: Space.md) {
            PulsingDot(size: 7 * textScale)
            Text("RUNNING")
                .scaledMono(Typography.Size.micro, .bold)
                .kerning(1)
                .foregroundStyle(Theme.accent)
            Spacer(minLength: 8)
            if let startedAt = tool.startedAt {
                ElapsedTime(since: startedAt, size: 11, scaled: true)
                    .foregroundStyle(Theme.accent)
            }
        }
        .frame(height: 26 * textScale)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Running \(tool.name)")
    }
}

enum SpineCardState: Equatable {
    case running, done, failed, interrupted

    init(isWorking: Bool, isError: Bool) {
        self = isWorking ? .running : isError ? .failed : .done
    }

    var word: String {
        switch self {
        case .running: "RUNNING"
        case .done: "DONE"
        case .failed: "FAILED"
        case .interrupted: "INTERRUPTED"
        }
    }

    var dot: Color {
        switch self {
        case .running, .done: Theme.dotOn
        case .failed: Theme.deletion
        case .interrupted: Theme.secret
        }
    }
}

private struct CallReceipt: View, Equatable {
    @Environment(\.textScale) private var textScale
    @Environment(\.runningAgents) private var runningAgents
    @Environment(\.activeTranscriptTools) private var activeTools
    @Environment(\.transcriptTimestamps) private var stamps

    let node: ToolNode
    // Paths in a row are shown relative to this, so it is part of what the row shows.
    let projectPath: String
    let presentation: ToolPresentation
    let isExpanded: Bool
    let onToggle: () -> Void
    let openChange: (@MainActor (String) -> Void)?
    let runInShell: (@MainActor (String) -> Void)?

    // The call and whether it is open, and nothing else. What a row shows follows from
    // its call, and the callbacks are fresh closures on every redraw, so comparing those
    // would redraw every finished row of a turn each time its reply grows.
    nonisolated static func == (a: CallReceipt, b: CallReceipt) -> Bool {
        a.node == b.node && a.projectPath == b.projectPath && a.isExpanded == b.isExpanded
            && (a.openChange == nil) == (b.openChange == nil)
            && (a.runInShell == nil) == (b.runInShell == nil)
    }

    private var tool: ToolUse { node.tool }
    private var isWorking: Bool {
        activeTools.contains { $0.id == tool.id }
            || tool.backgroundAgentID.map(runningAgents.contains) == true
    }
    private var state: SpineCardState {
        tool.isRunning && !isWorking ? .interrupted
            : SpineCardState(isWorking: isWorking, isError: tool.isError)
    }
    private var canExpand: Bool {
        !isWorking && CallDetail.hasContent(node: node, presentation: presentation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if canExpand {
                Button(action: onToggle) { row }
                    .buttonStyle(.plain)
                    .hoverFill(cornerRadius: Radius.control)
            } else {
                row
            }
            if isExpanded && canExpand {
                CallDetail(
                    node: node,
                    presentation: presentation,
                    openChange: openChange,
                    runInShell: runInShell)
                    .padding(.leading, Space.xl)
                    .padding(.top, Space.xs)
                    .padding(.bottom, Space.md)
                    .transition(.fold)
            }
        }
    }

    private var row: some View {
        HStack(spacing: Space.md) {
            statusDot
            if let icon = presentation.icon {
                Image(systemName: icon)
                    .scaledText(Typography.Size.caption, .semibold)
                    .foregroundStyle(verbColour)
                    .accessibilityHidden(true)
            }
            // An MCP verb can be longer than the row, so the name gives way like the
            // subject does. Held at its natural width it would draw over the subject.
            Text(verb.uppercased())
                .kerning(Typography.capsKerning)
                .scaledMono(Typography.Size.micro, .semibold)
                .foregroundStyle(verbColour)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: ActivityMetrics.verbWidth * textScale, alignment: .leading)
                .layoutPriority(1)
            Text(subject)
                .scaledMono(Typography.Size.detail)
                .foregroundStyle(isWorking ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Space.md)
            outcome
            if canExpand {
                Image(systemName: "chevron.right")
                    .font(.system(size: Typography.Size.micro * textScale, weight: .semibold))
                    .foregroundStyle(isExpanded ? AnyShapeStyle(.secondary)
                                                 : AnyShapeStyle(.tertiary))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .motion(Motion.control, value: isExpanded)
                    .frame(width: Space.md * textScale)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: ControlHeight.md * textScale)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(canExpand ? (isExpanded ? "expanded" : "collapsed") : "")
    }

    // A receipt is transcript rather than chrome, so its light grows with the type beside
    // it. Both states are drawn to the same size, or a row would change shape as it lands.
    @ViewBuilder private var statusDot: some View {
        let size = 7 * textScale
        if state == .running {
            PulsingDot(size: size)
        } else {
            Circle()
                .fill(state.dot)
                .frame(width: size, height: size)
        }
    }

    private var verbColour: AnyShapeStyle {
        switch state {
        case .running: AnyShapeStyle(Theme.accent)
        case .failed: AnyShapeStyle(Theme.deletion)
        case .interrupted: AnyShapeStyle(Theme.secret)
        case .done: isBoardCall ? AnyShapeStyle(Theme.boardInk) : AnyShapeStyle(.primary)
        }
    }

    // A call to a message board, which the row names by what it is rather than by the
    // long name its tool goes by.
    private var isBoardCall: Bool {
        presentation.verb == MessageBoardToolCall.verb && tool.name != MessageBoardToolCall.verb
    }

    private var verb: String {
        presentation.icon != nil || isBoardCall ? presentation.verb : tool.name
    }

    private var subject: String {
        if !presentation.argument.isEmpty { return presentation.argument }
        return tool.status ?? ""
    }

    @ViewBuilder private var outcome: some View {
        if state == .interrupted {
            HStack(spacing: Space.xs) {
                Text("interrupted").scaledMono(Typography.Size.caption).foregroundStyle(Theme.secret)
                startStamp(after: true)
            }
            .fixedSize()
        } else if isWorking {
            HStack(spacing: Space.xs) {
                Text("running")
                if let startedAt = tool.startedAt {
                    Text("·")
                    ElapsedTime(since: startedAt, size: 11, scaled: true)
                        .foregroundStyle(Theme.accent)
                }
            }
            .scaledMono(Typography.Size.caption)
            .foregroundStyle(Theme.accent)
            .fixedSize()
        } else if let added = presentation.added, let removed = presentation.removed,
                  !tool.isError {
            HStack(spacing: Space.sm) {
                if presentation.changedFiles > 1 {
                    Text(counted(presentation.changedFiles, "file"))
                        .scaledMono(Typography.Size.caption)
                        .foregroundStyle(.tertiary)
                }
                DiffPair(added: added, removed: removed, size: 11 * textScale,
                         weight: .regular)
                duration
                startStamp(after: true)
            }
            .fixedSize()
        } else {
            HStack(spacing: Space.xs) {
                if let note = outcomeNote {
                    Text(note)
                        .scaledMono(Typography.Size.caption)
                        .foregroundStyle(tool.isError
                                         ? AnyShapeStyle(Theme.deletion)
                                         : AnyShapeStyle(.tertiary))
                }
                duration
                startStamp(after: outcomeNote != nil || tool.duration != nil)
            }
            .fixedSize()
        }
    }

    // When the call started, as the last fact on its row. A running call shows its
    // elapsed time in that place instead, which says more while it is still going.
    @ViewBuilder private func startStamp(after earlier: Bool) -> some View {
        if stamps.shows(tool.startedAt, step: true) {
            if earlier {
                Text("·")
                    .scaledMono(Typography.Size.caption)
                    .foregroundStyle(.tertiary)
                    .transition(.fold)
            }
            TimeStamp(date: tool.startedAt, step: true)
        }
    }

    @ViewBuilder private var duration: some View {
        if let value = tool.duration {
            if outcomeNote != nil || presentation.added != nil {
                Text("·")
                    .scaledMono(Typography.Size.caption)
                    .foregroundStyle(.tertiary)
            }
            Text(ElapsedTime.duration(value))
                .scaledMono(Typography.Size.caption)
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }

    private var outcomeNote: String? {
        ActivitySpine.outcomeNote(node: node, presentation: presentation)
    }

    private var accessibilityLabel: String {
        var parts = [state.word.lowercased(), verb]
        if !subject.isEmpty { parts.append(subject) }
        if let outcomeNote { parts.append(outcomeNote) }
        if let duration = tool.duration { parts.append(ElapsedTime.duration(duration)) }
        if let startedAt = tool.startedAt, stamps.shows(startedAt, step: true) {
            parts.append("started \(stamps.tooltip(for: startedAt))")
        }
        return parts.joined(separator: ", ")
    }

    nonisolated static func lineCount(_ text: String) -> Int {
        text.isEmpty ? 0 : 1 + text.utf8.count { $0 == UInt8(ascii: "\n") }
    }
}

extension ToolUse.AdvisorOutcome {
    // The word a consultation's row ends on. An advisor that could not be reached is not
    // a call that failed: the turn went on without it, so the row keeps its plain look.
    var note: String {
        switch self {
        case .reviewed: "reviewed"
        case .declined: "declined"
        case .unavailable: "unavailable"
        case .unread: "answer not read"
        }
    }
}

struct CallDetail: View {
    let node: ToolNode
    let presentation: ToolPresentation
    let openChange: (@MainActor (String) -> Void)?
    let runInShell: (@MainActor (String) -> Void)?

    private var tool: ToolUse { node.tool }
    private var isCommand: Bool { tool.name == "Bash" }
    private var hasDiff: Bool {
        !presentation.changes.isEmpty && !tool.isError
    }
    private var rendering: ToolRenderingCache.Rendering { ToolRenderingCache.rendering(of: tool) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            if case .reviewed(nil) = tool.advisorOutcome {
                ToolOutputCard(label: Self.resultLabel(for: tool),
                               text: Self.privateGuidanceNote(advisor: presentation.argument),
                               isFailure: false,
                               runInShell: nil)
            } else if isCommand {
                ToolOutputCard(label: "OUTPUT",
                               text: tool.result ?? "",
                               isFailure: tool.isError,
                               runInShell: rerun)
            }
            if case .grafana(let grafana) = rendering {
                GrafanaResultView(source: .init(call: grafana.call), result: grafana.result)
            } else if case .trace(let trace) = rendering {
                TraceCallView(rendering: trace, output: tool.result ?? "")
            } else if hasDiff {
                ForEach(presentation.changes) { change in
                    EditDiffCard(
                        change: change,
                        targetPath: presentation.diffIsTheInput
                            ? presentation.filePath ?? presentation.argument
                            : change.name,
                        openChange: openChange)
                }
            } else if presentation.resultUnavailable {
                ToolOutputCard(
                    label: "RESULTS",
                    text: "Codex completed the search, but its command stream does not include the results.",
                    isFailure: false,
                    runInShell: nil)
            } else if !isCommand, let result = tool.result {
                ToolOutputCard(label: Self.resultLabel(for: tool),
                               text: result,
                               isFailure: tool.isError,
                               runInShell: nil)
            } else if !isCommand, let status = tool.status, !status.isEmpty {
                ToolOutputCard(label: "STATUS",
                               text: status,
                               isFailure: tool.isError,
                               runInShell: nil)
            }
        }
    }

    private var rerun: (() -> Void)? {
        guard let runInShell, let command = presentation.command else { return nil }
        return { runInShell(command) }
    }

    // What the card holding a call's result is headed. An agent and an advisor answer in
    // prose of their own, which is not the output of anything that ran here.
    nonisolated static func resultLabel(for tool: ToolUse) -> String {
        if tool.isAdvisor { return "GUIDANCE" }
        return tool.startsAgents ? "AGENT REPORT" : "OUTPUT"
    }

    // What an advisor's row opens to when its guidance came back encrypted, which is how
    // most advisors answer. Without it the row reads "reviewed" over nothing, which looks
    // like advice the app lost.
    nonisolated static func privateGuidanceNote(advisor: String) -> String {
        let who = advisor.isBlank ? "The advisor" : advisor
        return "\(who) reviewed the work and answered the session's model directly. The answer arrives encrypted, readable only by that model, so it cannot be shown here. Its effect shows in what the model does next."
    }

    nonisolated static func hasContent(node: ToolNode,
                                        presentation: ToolPresentation) -> Bool {
        // A consultation that answered always opens: to its guidance when that came back
        // readable, or to a note saying why it cannot be shown. The sentence that stands
        // for a refusal or an outage is already the whole of what the row says.
        if node.tool.isAdvisor {
            if case .reviewed = node.tool.advisorOutcome { return true }
            return false
        }
        if !presentation.changes.isEmpty && !node.tool.isError { return true }
        if presentation.resultUnavailable { return true }
        if node.tool.name == "Bash" { return node.tool.result != nil }
        if node.tool.result != nil { return true }
        return node.tool.status?.isEmpty == false
    }
}

struct ToolOutputCard: View {
    @Environment(\.textScale) private var textScale

    let label: String
    let text: String
    let isFailure: Bool
    let runInShell: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                Text(label)
                    .scaledMono(Typography.Size.caption, .bold)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if let runInShell {
                    ActivityLink(title: "run it yourself →", action: runInShell)
                }
            }
            .padding(.horizontal, Space.lg)
            .frame(height: 30 * textScale)
            Hairline()
            ScrollView {
                Text(text.isEmpty ? "No output" : text)
                    .scaledMono(Typography.Size.detail)
                    .foregroundStyle(isFailure
                                     ? AnyShapeStyle(Theme.deletion)
                                     : AnyShapeStyle(.secondary))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.md)
            }
            .scrollCap(ScrollCap.short)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(Theme.sunken, cornerRadius: Radius.control, border: Theme.border)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
    }
}

private struct ActivityLink: View {
    let title: String
    var size: CGFloat = 10.5
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .scaledMono(size, .medium)
                .foregroundStyle(Theme.accent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverLift()
    }
}

// One file's worth of what a call changed, shown as a small inline preview. The full
// working tree diff stays in Changes and the link opens it on this file.
private struct EditDiffCard: View {
    @Environment(\.textScale) private var textScale

    let change: ToolPresentation.FileChange
    let targetPath: String
    let openChange: (@MainActor (String) -> Void)?

    private static let visibleLines = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Hairline()
            lines
        }
        .surface(Theme.sunken, cornerRadius: Radius.control, border: Theme.border)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
    }

    private var header: some View {
        HStack(spacing: Space.md) {
            Text(change.name)
                .scaledMono(Typography.Size.caption, .bold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if let openChange {
                ActivityLink(title: "open in Changes →") {
                    openChange(targetPath)
                }
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(height: 30 * textScale)
    }

    private var gutterWidth: CGFloat {
        let highest = change.lines.compactMap(\.number).max() ?? 0
        guard highest > 0 else { return 0 }
        return CGFloat(max(2, String(highest).count)) * 7 * textScale
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(change.lines.prefix(Self.visibleLines)) { line in
                row(line)
            }
            if change.lines.count > Self.visibleLines {
                Text("… \(change.lines.count - Self.visibleLines) more lines")
                    .scaledMono(Typography.Size.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.xs)
            }
        }
        .padding(.vertical, Space.sm)
    }

    @ViewBuilder private func row(_ line: ToolPresentation.Line) -> some View {
        if line.kind == .gap {
            Text("⋯")
                .scaledMono(Typography.Size.detail)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.xxs)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: Space.md) {
                if gutterWidth > 0 {
                    Text(line.number.map(String.init) ?? "")
                        .scaledMono(Typography.Size.detail)
                        .foregroundStyle(.tertiary)
                        .frame(width: gutterWidth, alignment: .trailing)
                }
                Text(line.marker)
                    .scaledMono(Typography.Size.detail, .semibold)
                    .foregroundStyle(markerColor(line.kind))
                Text(line.text)
                    .scaledMono(Typography.Size.detail)
                    .foregroundStyle(lineColor(line.kind))
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background(line.kind))
        }
    }

    private func markerColor(_ kind: ToolPresentation.Line.Kind) -> Color {
        switch kind {
        case .addition: Theme.addition
        case .deletion: Theme.deletion
        case .context, .gap: Color.secondary
        }
    }

    private func lineColor(_ kind: ToolPresentation.Line.Kind) -> Color {
        switch kind {
        case .addition: Theme.addition
        case .deletion: Theme.deletion
        case .context, .gap: Color.secondary
        }
    }

    private func background(_ kind: ToolPresentation.Line.Kind) -> Color {
        switch kind {
        case .addition: Theme.addition.opacity(0.09)
        case .deletion: Theme.deletion.opacity(0.08)
        case .context, .gap: Color.clear
        }
    }
}

// The agents the running turn still has out, by the id the CLI gave them. It travels in
// the environment because a message does not otherwise redraw when agents come and go.
private struct RunningAgentsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

extension EnvironmentValues {
    @Entry var activeTranscriptTools: [ToolUse] = []
    @Entry var agentTranscriptFocus: AgentTranscriptFocus? = nil
    var runningAgents: Set<String> {
        get { self[RunningAgentsKey.self] }
        set { self[RunningAgentsKey.self] = newValue }
    }
}
