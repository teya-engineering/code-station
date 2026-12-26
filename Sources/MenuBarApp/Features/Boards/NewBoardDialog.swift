import SwiftUI
import StationCore

// The dialog that makes a shared board: what the sessions share, which projects and
// workspaces use it, and the prompt their new sessions will get.
@MainActor
enum NewBoardDialog {
    static let width: CGFloat = 580

    // With a note to write on, the page that asked stays where it is and says what was
    // made. Without one, the new board's page opens.
    static func show(preselecting placeID: UUID?, dialogs: DialogPresenter, boards: MessageBoardStore,
                     store: ProjectStore, note: TransientNote?,
                     created: @escaping (MessageBoard) -> Void = { _ in }) {
        let form = NewBoardForm(preselected: placeID, boards: boards, store: store, dialogs: dialogs) { board in
            created(board)
            guard let note else { return store.selectBoard(board.id) }
            let names = board.places.compactMap { boards.name(of: $0) }
            let places = names.count <= 2 ? MessageBoardWords.list(names) : "the \(names.count) you picked"
            note.show("Created \(board.name). New sessions in \(places) will know about it.", icon: "checkmark",
                      staysFor: .seconds(4))
        }
        dialogs.show(Dialog(title: "New shared board",
                            content: AnyView(form.environment(store).environment(boards)),
                            actions: [], width: width, isModal: true, framesItself: true, fitsWindow: true,
                            hugsContent: true))
    }
}

private struct NewBoardForm: View {
    private struct Place: Identifiable {
        let id: UUID
        let name: String
    }

    let boards: MessageBoardStore
    let store: ProjectStore
    let dialogs: DialogPresenter
    let created: (MessageBoard) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var preset: MessageBoardPreset
    @State private var name: String
    @State private var picked: Set<UUID>
    @State private var jobs = MessageBoard.jobsRange.lowerBound
    @State private var refusals = 0
    @State private var nameMissing = false
    @State private var placeMissing = false
    @State private var done = false
    @FocusState private var nameFocused: Bool

    init(preselected: UUID?, boards: MessageBoardStore, store: ProjectStore, dialogs: DialogPresenter,
         created: @escaping (MessageBoard) -> Void) {
        self.boards = boards
        self.store = store
        self.dialogs = dialogs
        self.created = created
        // Starts on the first thing that has no board yet, so the name it offers is free.
        let taken = Set(boards.boards.map(\.name))
        let first = MessageBoardPreset.all.first { !taken.contains($0.name) } ?? MessageBoardPreset.all[0]
        _preset = State(initialValue: first)
        _name = State(initialValue: first.name)
        _picked = State(initialValue: preselected.map { [$0] } ?? [])
    }

    private var places: [Place] {
        store.regularProjects.map { Place(id: $0.id, name: $0.name) }
            + store.workspaces.map { Place(id: $0.id, name: $0.name) }
    }

    private var prompt: String {
        String(MessageBoardWords.defaultPrompt(for: name.trimmed, before: preset.before)
            .prefix(MessageBoard.promptLimit))
    }

    // The prompt with the board's name marked, so it is plain which words follow the field.
    private var markedPrompt: AttributedString {
        var text = AttributedString(prompt)
        if !name.isBlank, let range = text.range(of: MessageBoardWords.inSentence(name)) {
            text[range].swiftUI.backgroundColor = Theme.board.opacity(0.2)
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    what
                    who
                    promptAndJobs
                }
                .padding(.horizontal, Space.xxl)
                .padding(.bottom, Space.xl)
            }
            footer
        }
        .background(Theme.card)
        .onAppear { nameFocused = true }
        .onDisappear { dialogs.restoreFocus() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            BoardTile(side: ControlHeight.lg)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("New shared board")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("Make a board for something your sessions have to share. They take turns using it and can leave each other notes.")
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Space.xxl)
    }

    private func label(_ title: String, note: String? = nil, warns: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Text(title.uppercased())
                .capsText()
                .foregroundStyle(.secondary)
            if let note {
                Text(note)
                    .font(Typography.caption)
                    .foregroundStyle(warns ? AnyShapeStyle(Theme.attentionText) : AnyShapeStyle(.tertiary))
                    .contentTransition(.opacity)
                    .motion(Motion.control, value: warns)
            }
        }
    }

    private var what: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            label("What do they share?")
            FlowRow(spacing: Space.sm) {
                ForEach(MessageBoardPreset.all) { option in
                    ChoicePill(title: option.title, selected: option == preset) { choose(option) }
                }
            }
            HStack(spacing: Space.md) {
                BoardTile(side: BoardMetrics.headerTile)
                TextField("For example, Xcode simulator", text: $name)
                    .textFieldStyle(.plain)
                    .font(Typography.body.weight(.semibold))
                    .focused($nameFocused)
                    .onSubmit { create() }
                    .accessibilityLabel("Board name")
            }
            .padding(.leading, Space.sm)
            .padding(.trailing, Space.lg)
            .frame(height: ControlHeight.xl)
            .surface(Theme.field, cornerRadius: Radius.control,
                     border: nameMissing ? Theme.deletion : nameFocused ? Theme.accent.opacity(0.6) : Theme.border)
            .motion(Motion.hover, value: nameFocused)
            .motion(Motion.control, value: nameMissing)
            .modifier(NameRefusal(refusals: refusals))
            .onChange(of: name) { _, new in
                if new.count > MessageBoard.nameLimit { name = String(new.prefix(MessageBoard.nameLimit)) }
                if !new.isBlank { nameMissing = false }
            }
        }
    }

    private var who: some View {
        let all = places
        return VStack(alignment: .leading, spacing: Space.md) {
            label("Who uses it",
                  note: placeMissing ? "Pick at least one project or workspace."
                                     : "New sessions in these will know about the board.",
                  warns: placeMissing)
            VStack(spacing: Space.sm) {
                ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { index in
                    HStack(spacing: Space.sm) {
                        placeRow(all[index])
                        if index + 1 < all.count {
                            placeRow(all[index + 1])
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
        }
    }

    private func placeRow(_ place: Place) -> some View {
        let isOn = picked.contains(place.id)
        return Button {
            if isOn { picked.remove(place.id) } else { picked.insert(place.id) }
            placeMissing = false
        } label: {
            HStack(spacing: Space.md) {
                PlaceTile(placeID: place.id, side: BoardMetrics.rowTile)
                Text(place.name)
                    .font(Typography.detail.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Space.sm)
                CheckboxMark(isOn: isOn)
            }
            .padding(.leading, Space.sm)
            .padding(.trailing, Space.md)
            .frame(maxWidth: .infinity)
            .frame(height: ControlHeight.xl)
            .surface(isOn ? Theme.accent.opacity(0.08) : Theme.card, cornerRadius: Radius.control,
                     border: isOn ? Theme.accent.opacity(0.3) : Theme.border)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
            .motion(Motion.control, value: isOn)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.control)
        .accessibilityLabel(place.name)
        .accessibilityValue(isOn ? "Ticked" : "Not ticked")
    }

    private var promptAndJobs: some View {
        HStack(alignment: .top, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.md) {
                label("Prompt for new sessions", note: "You can change this later.")
                Text(markedPrompt)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineSpacing(Space.xxs)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fieldSurface()
            }
            VStack(alignment: .leading, spacing: Space.md) {
                label("Jobs at a time")
                CountStepper(value: jobs, range: MessageBoard.jobsRange, label: "Jobs at a time") { step in
                    jobs = min(max(jobs + step, MessageBoard.jobsRange.lowerBound), MessageBoard.jobsRange.upperBound)
                }
            }
            .fixedSize()
        }
    }

    private var footer: some View {
        HStack(spacing: Space.md) {
            Label("Sessions that are already open won't know about it.", systemImage: "info.circle")
                .font(Typography.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.md)
            ActionButton(title: "Cancel", tone: .outlined, keyboardShortcut: .cancelAction) { dialogs.dismiss() }
            ActionButton(title: "Create board", tone: .green, keyboardShortcut: .defaultAction) { create() }
        }
        .padding(.horizontal, Space.xxl)
        .padding(.vertical, Space.lg)
        .overlay(alignment: .top) { Divider() }
    }

    private func choose(_ option: MessageBoardPreset) {
        preset = option
        name = option.name
        nameMissing = false
        nameFocused = true
    }

    private func create() {
        // Return reaches both the field and the default button, and only one may create.
        guard !done else { return }
        let title = name.trimmed
        guard !title.isEmpty else {
            nameMissing = true
            nameFocused = true
            if !reduceMotion {
                withAnimation(Motion.shake) { refusals += 1 }
            }
            return
        }
        let chosen = places.map(\.id).filter(picked.contains)
        guard !chosen.isEmpty else {
            placeMissing = true
            return
        }
        done = true
        let board = boards.createShared(name: title, places: chosen, prompt: prompt, jobsAtOnce: jobs)
        dialogs.dismiss()
        created(board)
    }
}

private struct NameRefusal: ViewModifier {
    let refusals: Int

    func body(content: Content) -> some View {
        Tweened(progress: CGFloat(refusals)) { value in content.offset(x: TurnMotion.shake(TurnMotion.stage(value))) }
    }
}
