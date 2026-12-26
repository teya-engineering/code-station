import SwiftUI
import StationCore

// What can be changed about a board, beside its queue: who uses it, the prompt new
// sessions get, the queue's own rules, and deleting it.
struct BoardRail: View {
    @Environment(MessageBoardStore.self) private var boards
    @Environment(ProjectStore.self) private var store
    @Environment(SwarmStore.self) private var swarms
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let board: MessageBoard
    let note: TransientNote
    // The card the page has just been asked to show, which washes once so the eye
    // finds it.
    let flashed: String?
    let flashes: Int

    @State private var editingPrompt = false
    @State private var promptDraft = ""
    @State private var saves = 0
    @FocusState private var promptFocused: Bool

    var body: some View {
        membersCard
            .id("members")
            .washes(on: flashes, colour: Theme.board, strength: 0.25, cornerRadius: Radius.floating, outset: 0,
                    active: flashed == "members")
            .arrivesInTurn(1)
        promptCard
            .id("prompt")
            .washes(on: flashes + saves, colour: Theme.board, strength: 0.25, cornerRadius: Radius.floating,
                    outset: 0, active: flashed == "prompt" || saves > 0)
            .arrivesInTurn(2)
        queueCard
            .arrivesInTurn(3)
        RailCard(title: "Delete board", tone: .danger) {
            HStack(alignment: .center, spacing: Space.lg) {
                Text("New sessions won't hear about it. Its notes and history are deleted too.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton(title: "Delete…", tone: .danger, size: Typography.Size.detail) {
                    Self.askDelete(board, boards: boards, store: store, dialogs: dialogs)
                }
                .fixedSize()
                .accessibilityLabel("Delete \(board.name)")
            }
        }
        .arrivesInTurn(4)
    }

    // MARK: - Who uses this board

    private var membersCard: some View {
        RailCard(title: "Who uses this board") {
            RailReading(text: board.isShared ? "Shared" : "One project")
        } content: {
            VStack(alignment: .leading, spacing: Space.md) {
                if board.places.isEmpty {
                    Text("No project uses this board yet.")
                        .font(Typography.detail)
                        .foregroundStyle(.tertiary)
                }
                ForEach(board.places, id: \.self) { placeID in
                    memberRow(placeID)
                        .transition(.unfold(reduceMotion: reduceMotion))
                }
                ActionButton(title: "Add a project or workspace", tone: .outlined, size: Typography.Size.detail,
                             icon: "plus")
                    .appMenu { addMenu }
                    .disabled(candidates.isEmpty)
                    .appTooltip(candidates.isEmpty ? "Every project and workspace already uses it" : nil)
            }
            .motion(Motion.reveal, value: board.places)
        }
    }

    private func memberRow(_ placeID: UUID) -> some View {
        let name = boards.name(of: placeID) ?? "Removed"
        let counts = boards.counts(of: placeID, on: board)
        let words = [counts.sessions == 1 ? "1 session" : "\(counts.sessions) sessions",
                     counts.running > 0 ? "\(counts.running) running" : nil,
                     counts.waiting > 0 ? "\(counts.waiting) waiting" : nil].compactMap { $0 }
        return HStack(spacing: Space.md) {
            PlaceTile(placeID: placeID, side: BoardMetrics.tile)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(name)
                    .font(Typography.label)
                    .lineLimit(1)
                Text(words.joined(separator: ", "))
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: Space.md)
            if board.isShared {
                GlyphButton(icon: "xmark", side: ControlHeight.sm) { askRemove(placeID, name: name) }
                    .appTooltip("Remove \(name) from this board")
                    .accessibilityLabel("Remove \(name) from this board")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var candidates: [(id: UUID, name: String, tint: Theme.ProjectTint)] {
        let projects = store.projects.filter { $0.kind != .adHoc }
            .map { (id: $0.id, name: $0.name, tint: Theme.projectTint(for: $0.name)) }
        let workspaces = store.workspaces.map { (id: $0.id, name: $0.name, tint: Theme.workspaceTint) }
        return (projects + workspaces).filter { !board.places.contains($0.id) }
    }

    private var addMenu: [MenuEntry] {
        [.heading("Add to \(board.name)")]
            + candidates.map { place in
                let sessions = store.userSessions.count { $0.containerID == place.id }
                return .item(place.name, projectTint: place.tint,
                             detail: sessions == 1 ? "1 session" : "\(sessions) sessions") {
                    add(place.id, name: place.name)
                }
            }
            + [.note("Sessions that are already open won't know about it. You can tell them from the project page.")]
    }

    private func add(_ placeID: UUID, name: String) {
        let before = board
        boards.setPlace(placeID, on: true, for: board.id)
        note.show("New sessions in \(name) will know about \(board.name).", icon: "plus",
                  action: HeaderNote.Action(title: "Undo") { [boards, note] in
                      boards.setPlace(placeID, on: false, for: before.id)
                      note.dismiss()
                  },
                  staysFor: .seconds(5))
    }

    private func askRemove(_ placeID: UUID, name: String) {
        let open = boards.counts(of: placeID, on: board).sessions
        dialogs.show(.impact("Remove \(name) from \(board.name)?",
                             message: "New sessions there won't hear about this board any more.",
                             subject: Dialog.Impact.Subject(name: name,
                                                            kind: store.workspace(placeID) != nil ? .workspace : .project),
                             rows: [
                                 Dialog.Impact.Row(title: "\(name) is removed from the board", detail: ""),
                                 Dialog.Impact.Row(title: "The board, its notes and its history stay", detail: "",
                                                   kept: true)
                             ],
                             warning: open == 0 ? nil
                                 : open == 1
                                     ? "1 open session already knows about the board and may keep using it."
                                     : "\(open) open sessions already know about the board and may keep using it.",
                             action: "Remove") { [boards, note] in
            boards.setPlace(placeID, on: false, for: board.id)
            note.show("Removed \(name) from \(board.name).", icon: "minus",
                      action: HeaderNote.Action(title: "Undo") {
                          boards.setPlace(placeID, on: true, for: board.id)
                          note.dismiss()
                      },
                      staysFor: .seconds(5))
        })
    }

    static func askDelete(_ board: MessageBoard, boards: MessageBoardStore, store: ProjectStore,
                          dialogs: DialogPresenter) {
        let places = MessageBoardWords.list(board.places.compactMap(boards.name(of:)))
        let notes = board.notes.count == 1 ? "1 pinned note" : "\(board.notes.count) pinned notes"
        var rows = [
            Dialog.Impact.Row(title: "The board and its \(notes)", detail: ""),
            Dialog.Impact.Row(title: "Its history", detail: "")
        ]
        if !places.isEmpty {
            rows.append(Dialog.Impact.Row(title: "\(places) and their sessions", detail: "", kept: true))
        }
        dialogs.show(.impact("Delete \(board.name)?",
                             message: "New sessions won't hear about it, and anything in the queue stops waiting.",
                             subject: Dialog.Impact.Subject(name: board.name, kind: .board),
                             rows: rows,
                             warning: "You can't undo this.",
                             action: "Delete board") {
            if store.selection == .board(board.id) { store.selectHome() }
            boards.delete(board.id)
        })
    }

    // MARK: - Prompt

    private var defaultPrompt: String {
        boards.ownerName(of: board).map(MessageBoardWords.ownPrompt(for:))
            ?? MessageBoardWords.defaultPrompt(for: board.name)
    }

    private var promptCard: some View {
        RailCard(title: "Prompt for new sessions") {
            RailReading(text: board.places.isEmpty ? "Off" : "On")
        } content: {
            VStack(alignment: .leading, spacing: Space.md) {
                if editingPrompt {
                    TextField("", text: $promptDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(Typography.detail)
                        .lineLimit(4...12)
                        .focused($promptFocused)
                        .onExitCommand { editingPrompt = false }
                        .onChange(of: promptDraft) { _, text in
                            if text.count > MessageBoard.promptLimit {
                                promptDraft = String(text.prefix(MessageBoard.promptLimit))
                            }
                        }
                        .padding(Space.md)
                        .fieldSurface()
                        .accessibilityLabel("Prompt for new sessions")
                    HStack(spacing: Space.md) {
                        InlineLink(title: "Use the default", size: Typography.Size.detail) {
                            promptDraft = defaultPrompt
                            promptFocused = true
                        }
                        Spacer(minLength: Space.md)
                        InlineLink(title: "Cancel", size: Typography.Size.detail) { editingPrompt = false }
                        ActionButton(title: "Save", tone: .green, height: ControlHeight.sm,
                                     size: Typography.Size.caption,
                                     keyboardShortcut: KeyboardShortcut(.return, modifiers: .command),
                                     action: savePrompt)
                            .disabled(promptDraft.isBlank)
                    }
                } else {
                    Text(board.prompt)
                        .font(Typography.detail)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(Space.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fieldSurface()
                        .contentTransition(.opacity)
                    HStack(spacing: Space.md) {
                        Text("Sent once, when a session starts.")
                            .font(Typography.caption)
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: Space.md)
                        InlineLink(title: "Edit", size: Typography.Size.detail, icon: "pencil") {
                            promptDraft = board.prompt
                            editingPrompt = true
                            promptFocused = true
                        }
                    }
                }
            }
            .motion(Motion.reveal, value: editingPrompt)
        }
    }

    private func savePrompt() {
        guard !promptDraft.isBlank else { return }
        boards.setPrompt(promptDraft, for: board.id)
        editingPrompt = false
        saves += 1
        note.show("Saved. New sessions will get this prompt.", icon: "checkmark")
    }

    // MARK: - Queue rules

    private var queueCard: some View {
        RailCard(title: "Queue") {
            VStack(alignment: .leading, spacing: Space.lg) {
                rule("Jobs at a time", "How many sessions can use it at once.") {
                    CountStepper(value: board.jobsAtOnce, range: MessageBoard.jobsRange, label: "Jobs at a time") {
                        let count = board.jobsAtOnce + $0
                        guard MessageBoard.jobsRange.contains(count) else { return }
                        boards.setJobsAtOnce(count, for: board.id)
                        note.show(count == 1 ? "Back to one job at a time."
                                             : "Up to \(count) jobs can now run at the same time.",
                                  icon: "square.stack")
                    }
                }
                Hairline()
                Toggle(isOn: Binding(get: { board.freesWhenAgentStops },
                                     set: { boards.setFreesWhenAgentStops($0, for: board.id) })) {
                    ruleWords("Free it when the agent stops", "In case a session forgets to say it's done.")
                }
                .toggleStyle(.appSwitch)
                Hairline()
                rule("Warn me after", "Flags a job that runs this long. It doesn't stop it.") {
                    HStack(spacing: Space.sm) {
                        CountStepper(value: board.warnAfterMinutes, range: MessageBoard.warnRange,
                                     label: "Minutes before a warning") {
                            boards.setWarnAfter(minutes: board.warnAfterMinutes + $0 * MessageBoard.warnStep,
                                                for: board.id)
                        }
                        Text("min")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Hairline()
                Toggle(isOn: Binding(get: { board.includesSwarms },
                                     set: { boards.setIncludesSwarms($0, for: board.id) })) {
                    ruleWords("Include swarms",
                              "Swarm agents wait in this queue too. They still talk on their own board.")
                }
                .toggleStyle(.appSwitch)
                if board.includesSwarms {
                    ForEach(includedSwarms, id: \.id) { swarm in
                        swarmRow(swarm)
                            .transition(.unfold(reduceMotion: reduceMotion))
                    }
                }
            }
            .motion(Motion.reveal, value: board.includesSwarms)
        }
    }

    private func rule<Control: View>(_ title: String, _ detail: String,
                                     @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: Space.lg) {
            ruleWords(title, detail)
            control()
        }
    }

    private func ruleWords(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(title).font(Typography.label)
            Text(detail)
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The swarms started from a session in one of the board's places.
    private var includedSwarms: [Swarm] {
        swarms.swarms.filter { swarm in
            guard let host = store.session(swarm.owner) else { return false }
            return board.places.contains(host.containerID)
        }
    }

    private func swarmRow(_ swarm: Swarm) -> some View {
        let place = store.session(swarm.owner).flatMap { boards.name(of: $0.containerID) }
        let members = swarm.members.count == 1 ? "1 member" : "\(swarm.members.count) members"
        return HStack(spacing: Space.md) {
            SwarmMark(colour: Theme.RailTint.swarm.ink)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(swarm.label)
                    .font(Typography.label)
                    .lineLimit(1)
                Text(place.map { "\(members) on \($0)" } ?? members)
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.md)
            MonoChip(text: "INCLUDED", tint: Theme.dotOnText)
        }
        .padding(Space.md)
        .fieldSurface()
        .accessibilityElement(children: .combine)
    }
}
