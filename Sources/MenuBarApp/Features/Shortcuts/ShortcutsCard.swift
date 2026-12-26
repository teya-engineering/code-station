import SwiftUI
import StationCore

// The shortcuts a project, workspace or task offers, as a card on its page. Commands run
// from here, in the folder the page is about. Prompts are listed too, so the page shows
// everything the sessions here will offer, but they stay greyed out: a prompt is text put
// into a session's message box, and a page with no session open has no box to put it in.
//
// Dragging a row sorts the shortcuts for this page's project, workspace or task, and every
// session there follows that order until it is sorted on its own.
struct ShortcutsCard: View {
    struct Entry: Identifiable {
        let shortcut: Shortcut
        let run: ShortcutRun
        // Set in a workspace, where each project's own shortcuts run in that project.
        var tint: Theme.ProjectTint? = nil
        var place: String? = nil

        var id: Shortcut.ID { shortcut.id }
    }

    let entries: [Entry]
    let scope: ShortcutScope
    // The project, workspace or task the page is about, as the order note names it.
    let ownerName: String
    var overview: WorkspaceMetrics?
    let onNew: () -> Void
    let onEdit: (Shortcut) -> Void

    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reorder = LiveReorder()

    static let rowGap = Space.xxs

    private var commands: [Entry] { entries.filter { $0.shortcut.kind == .command } }
    private var prompts: [Entry] { entries.filter { $0.shortcut.kind == .prompt } }

    var body: some View {
        if let overview {
            VStack(spacing: overview.titleGap) {
                SheetTitle(name: "Shortcuts", count: entries.count) {
                    InlineLink(title: "New shortcut", icon: "plus", action: onNew)
                        .accessibilityLabel("New shortcut")
                        .controlFocusRing()
                }
                .frame(height: ControlHeight.md)

                VStack(spacing: 0) {
                    if entries.isEmpty {
                        PaneMessage(icon: "terminal", title: "No shortcuts yet",
                                    detail: "Save a command you run often.")
                            .frame(minHeight: overview.listHeight)
                    } else {
                        rows(commands)
                        rows(prompts)
                    }
                }
                .cardSurface()
                .motion(Motion.flightAcross(), value: entries.map(\.id))
                if shortcuts.hasOwnOrder(scope) {
                    orderNote.transition(.fadeIn)
                }
            }
        } else {
            rail
        }
    }

    private var rail: some View {
        let running = commands.count { shortcuts.state($0.run).isActive }
        return RailCard(title: "Shortcuts") {
            RailReading(text: running > 0 ? "\(running) running" : "\(entries.count)",
                        tint: running > 0 ? Theme.accent : .secondary)
                .motion(Motion.pop, value: running)
        } content: {
            VStack(alignment: .leading, spacing: Space.md) {
                if entries.isEmpty {
                    Text("Save a command you run often, such as the tests, and run it from here.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.fadeIn)
                }
                if !commands.isEmpty {
                    VStack(alignment: .leading, spacing: Self.rowGap) {
                        rows(commands)
                    }
                }
                if !prompts.isEmpty {
                    VStack(alignment: .leading, spacing: Self.rowGap) {
                        rows(prompts)
                        promptNote
                    }
                    .transition(.fadeIn)
                }
                if entries.count > 1 {
                    orderNote
                }
                newRow
            }
            .motion(Motion.reveal, value: entries.map(\.id))
        }
    }

    private func rows(_ group: [Entry]) -> some View {
        let ids = group.map(\.id)
        return ForEach(group) { entry in
            ShortcutsCardRow(entry: entry, scope: scope, onEdit: onEdit,
                             overview: overview, total: entries.count, ids: ids, reorder: $reorder) { id, position in
                move(id, to: position, among: ids)
            }
            .overlay(alignment: .top) {
                if overview != nil, entry.id != (commands.first ?? prompts.first)?.id { Hairline() }
            }
            .transition(reduceMotion ? .opacity : .fold)
        }
    }

    // A row is dragged within its own group, commands or prompts, but the order is one
    // list over both, so the drop is turned into a place in the whole list.
    private func move(_ id: Shortcut.ID, to position: Int, among group: [Shortcut.ID]) {
        let all = entries.map(\.id)
        let others = group.filter { $0 != id }
        let rest = all.filter { $0 != id }
        let target: Int
        if position < others.count, let index = rest.firstIndex(of: others[position]) {
            target = index
        } else if let last = others.last, let index = rest.firstIndex(of: last) {
            target = index + 1
        } else {
            return
        }
        shortcuts.move(id, to: target, in: all, for: scope)
    }

    // Says whose order the list is in, and how to go back to the one in Settings.
    private var orderNote: some View {
        let own = shortcuts.hasOwnOrder(scope)
        return HStack(spacing: Space.sm) {
            if own {
                Image(systemName: "checkmark")
                    .foregroundStyle(Theme.dotOnText)
                    .accessibilityHidden(true)
                Text("Sorted for \(ownerName)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Space.sm)
                InlineLink(title: "Reset", size: Typography.Size.caption) {
                    withAnimation(reduceMotion ? nil : Motion.control) {
                        _ = shortcuts.resetOrder(for: scope)
                    }
                }
                .appTooltip("Go back to the order in Settings")
            } else {
                Image(systemName: "arrow.up.arrow.down")
                    .accessibilityHidden(true)
                Text("In the order set in Settings. Drag to sort them for \(ownerName).")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .font(Typography.caption)
        .foregroundStyle(.secondary)
        .id(own)
        .transition(.fadeIn)
        .motion(Motion.reveal, value: own)
    }

    private var promptNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "bubble.left")
                .font(Typography.caption.weight(.semibold))
            Text(prompts.count == 1
                 ? "A prompt goes into a session's message box. Open a session to use it."
                 : "Prompts go into a session's message box. Open a session to use them.")
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Typography.detail)
        .foregroundStyle(.tertiary)
        .padding(.top, Space.xs)
    }

    private var newRow: some View {
        Button(action: onNew) {
            HStack(spacing: Space.sm) {
                Image(systemName: "plus")
                    .font(Typography.caption.weight(.semibold))
                Text("New shortcut")
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .dashedSlot(Theme.border, cornerRadius: Radius.card)
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.card)
    }
}

// One shortcut on the card. A command carries its Run button and, once it has run, opens
// its output when the row is clicked. A prompt keeps its place in the list but is drawn
// faded, with its verb switched off, so it reads as present but not usable here.
private struct ShortcutsCardRow: View {
    let entry: ShortcutsCard.Entry
    let scope: ShortcutScope
    let onEdit: (Shortcut) -> Void
    let overview: WorkspaceMetrics?
    let total: Int
    let ids: [Shortcut.ID]
    @Binding var reorder: LiveReorder
    let onDrop: (Shortcut.ID, Int) -> Void

    @Environment(ShortcutStore.self) private var shortcuts

    private var shortcut: Shortcut { entry.shortcut }
    private var isPrompt: Bool { shortcut.kind == .prompt }
    private var state: ShortcutStore.State { shortcuts.state(entry.run) }
    private var started: Bool { shortcuts.hasStarted(entry.run) }
    private var showsOutput: Bool { shortcuts.output(for: scope) == entry.run }

    var body: some View {
        HStack(spacing: Space.md) {
            if overview != nil {
                Button(action: open) { identity }
                    .buttonStyle(.plain)
                    .controlFocusRing()
                    .accessibilityLabel(started ? "Show output for \(shortcut.name)" : "Edit \(shortcut.name)")
                    .accessibilityHint(tooltip)
            } else {
                identity
            }
            verb
        }
        .padding(.horizontal, overview?.rowInset ?? Space.sm)
        .padding(.vertical, overview == nil ? Space.sm : Space.xs)
        .frame(minHeight: overview.map { max($0.shortcutRowMinimum, $0.listHeight / CGFloat(total)) })
        .background(RoundedRectangle(cornerRadius: Radius.control)
            .fill(showsOutput ? Theme.field : .clear))
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .onTapGesture { if overview == nil { open() } }
        .hoverFill(cornerRadius: Radius.control, active: overview != nil || (!isPrompt && started))
        .appContextMenu { menu }
        .motion(Motion.control, value: showsOutput)
        .appTooltip(tooltip)
        .liveReorder(entry.id, in: ids, spacing: overview == nil ? ShortcutsCard.rowGap : 0,
                     enabled: ids.count > 1,
                     cornerRadius: Radius.control, state: $reorder, onDrop: onDrop)
        .padding(.horizontal, overview == nil ? -Space.sm : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shortcut.name)
        .accessibilityActions {
            if overview != nil, let index = ids.firstIndex(of: entry.id) {
                if index > 0 {
                    Button("Move up") { onDrop(entry.id, index - 1) }.buttonStyle(.plain)
                }
                if index < ids.count - 1 {
                    Button("Move down") { onDrop(entry.id, index + 1) }.buttonStyle(.plain)
                }
            }
        }
    }

    private var identity: some View {
        HStack(spacing: Space.md) {
            KindTile(kind: shortcut.kind, icon: shortcut.icon ?? shortcut.kind.icon)
                .overlay(alignment: .topTrailing) {
                    if let tint = entry.tint { ProjectDot(tint: tint, size: Space.sm).padding(Space.xxs) }
                }
                .opacity(isPrompt ? 0.5 : 1)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(shortcut.name)
                    .font(Typography.body.weight(.semibold))
                    .foregroundStyle(isPrompt ? Color.secondary : Color.primary)
                detail
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private func open() {
        guard !reorder.isDragging else { return }
        if !isPrompt && started {
            shortcuts.showOutput(entry.run, for: scope)
        } else if overview != nil && !shortcuts.isRunningAnywhere(shortcut.id) {
            onEdit(shortcut)
        }
    }

    @ViewBuilder private var detail: some View {
        if isPrompt {
            Text(overview == nil ? "Needs a session" : "Open a session to use this prompt")
                .font(Typography.detail)
                .foregroundStyle(.tertiary)
        } else if started || state != .stopped {
            let summary = CommandRunSummary(state: state, duration: shortcuts.duration(entry.run),
                                            started: started)
            HStack(spacing: Space.xs) {
                if let glyph = summary.glyph {
                    Image(systemName: glyph)
                        .font(Typography.micro)
                }
                RollingText(summary.text, font: Typography.detail)
            }
            .foregroundStyle(colour(of: summary.outcome))
        } else {
            Text(entry.place.map { "\($0) · \(shortcut.text)" } ?? shortcut.text)
                .font(overview?.commandFont ?? Typography.data)
                .foregroundStyle(.secondary)
                .truncationMode(.middle)
        }
    }

    @ViewBuilder private var verb: some View {
        let height = overview?.spacious == true ? ControlHeight.md : ControlHeight.sm
        if isPrompt {
            ActionButton(title: "Ask", tone: .outlined, height: height,
                         size: Typography.Size.detail, icon: "bubble.left")
                .fixedSize()
                .disabled(true)
                .accessibilityHint("Prompts can only be used in a session.")
        } else {
            let active = state.isActive
            ActionButton(title: active ? "Stop" : "Run",
                         tone: active ? .dangerOutlined : .outlined, height: height,
                         size: Typography.Size.detail, icon: active ? "stop.fill" : "play.fill") {
                toggle()
            }
            .fixedSize()
            .controlFocusRing()
            .accessibilityLabel(active ? "Stop \(shortcut.name)" : "Run \(shortcut.name)")
        }
    }

    private var tooltip: String {
        if isPrompt {
            return "A prompt is put into a session's message box. Open or start a session to use \(shortcut.name)."
        }
        return "\(shortcut.text)\nRuns in \(entry.run.directory.abbreviatedPath)"
    }

    private var menu: [MenuEntry] {
        var entries: [MenuEntry] = []
        if !isPrompt {
            entries.append(.item(state.isActive ? "Stop" : "Run",
                                 icon: state.isActive ? "stop.fill" : "play.fill") { toggle() })
            if started {
                entries.append(showsOutput
                               ? .item("Hide output") { shortcuts.showOutput(nil, for: scope) }
                               : .item("Show output") { shortcuts.showOutput(entry.run, for: scope) })
            }
            entries.append(.separator)
        }
        entries.append(.item("Edit…", icon: "pencil",
                             disabled: shortcuts.isRunningAnywhere(shortcut.id),
                             help: "A shortcut cannot be changed while it runs") { onEdit(shortcut) })
        return entries
    }

    // Starting a run opens its output, the way it does in a session: a command is worth
    // running because of what it prints.
    private func toggle() {
        if state.isActive {
            shortcuts.stop(entry.run)
        } else {
            shortcuts.start(entry.run)
            shortcuts.showOutput(entry.run, for: scope)
        }
    }

    private func colour(of outcome: CommandRunSummary.Outcome) -> Color {
        switch outcome {
        case .passed: Theme.addition
        case .failed: Theme.deletion
        case .running: Theme.dotOnText
        case .never, .stopped: .secondary
        }
    }
}
