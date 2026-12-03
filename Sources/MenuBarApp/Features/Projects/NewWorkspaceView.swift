import SwiftUI

// Creates a reusable group of projects and plain folders, which may be empty. The order
// matters because the first one picked is the lead and supplies the working directory for
// every session. With nothing picked, or once the lead is taken off, sessions work in a
// folder of the workspace's own.
struct NewWorkspaceView: View {
    let onCreate: (ProjectWorkspace) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var name = ""
    @State private var projectFilter = ""
    @State private var selected: [UUID] = []
    // Nil while nothing leads: sessions then work in the workspace's own folder, with
    // every pick attached.
    @State private var leadProjectID: UUID?
    @State private var listHeight: CGFloat?
    // Off by default: a workspace stays until it is deleted unless asked otherwise.
    @State private var removesWhenEmpty = false
    // Nil until the stepper is touched, so the count follows the old session setting.
    @State private var removalDays: Int?
    @State private var showsWhy = false
    // Counts clicks on the dead Create button, so each one plays the hint in again.
    @State private var blockedClicks = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let maxListHeight: CGFloat = 390

    init(initialProjectIDs: [UUID] = [], initialName: String = "",
         onCreate: @escaping (ProjectWorkspace) -> Void) {
        var seen: Set<UUID> = []
        let projects = initialProjectIDs.filter { seen.insert($0).inserted }
        self.onCreate = onCreate
        _name = State(initialValue: initialName)
        _selected = State(initialValue: projects)
        _leadProjectID = State(initialValue: projects.first)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .zIndex(1)
            readings

            HStack(spacing: Space.lg) {
                SectionLabel("NAME", style: .field)
                TextField("Workspace name", text: $name)
                    .textFieldStyle(.plain)
                    .font(Typography.body.weight(.semibold))
            }
            .padding(.horizontal, Space.lg)
            .frame(height: 44)
            .fieldSurface(cornerRadius: Radius.card)
            .padding(Space.pane)

            projectFilterField
                .padding(.horizontal, Space.pane)
                .padding(.bottom, Space.lg)

            ScrollView {
                VStack(spacing: Space.md) {
                    if filteredProjects.isEmpty && !projectFilter.isBlank {
                        Text("No project matches this filter.")
                            .font(Typography.body)
                            .foregroundStyle(.secondary)
                            .padding(Space.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    ForEach(filteredProjects) { project in
                        projectRow(project)
                            .transition(.fadeIn)
                    }

                    ActionButton(title: "Add a folder that isn't a project", tone: .outlined,
                                 height: ControlHeight.xl, size: Typography.Size.body, icon: "plus", action: addFolder)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.xs)
                }
                .padding(.horizontal, Space.pane)
                .padding(.bottom, Space.pane)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    // The first height is taken as it is, so the sheet opens at its
                    // final size instead of growing into it.
                    guard listHeight != nil, !reduceMotion else { listHeight = height; return }
                    withAnimation(Motion.reveal) { listHeight = height }
                }
            }
            .modifier(AnimatedHeight(height: min(listHeight ?? Self.maxListHeight, Self.maxListHeight)))
            // Keyed on the rows rather than the typed text, so a keystroke that leaves the
            // list as it was does not start an animation.
            .motion(Motion.reveal, value: filteredProjects.map(\.id))

            RemoveWhenEmptyBand(title: "Remove it when it sits empty",
                                offNote: "Off: the workspace stays until you delete it. Turn on for a short job.",
                                isOn: $removesWhenEmpty,
                                days: Binding(get: { removalDays ?? EmptyWorkspaceSweep.defaultDays },
                                              set: { removalDays = $0 }),
                                oldSessionDays: settings.oldSessionDays)

            SheetFooter(primary: SheetAction(title: "Create", enabled: canCreate,
                                             shortcut: .defaultAction,
                                             blockedReason: gap?.sentence,
                                             onBlockedClick: { blockedClicks += 1 },
                                             action: create),
                        dismiss: closeOrDismiss) {
                CreateHint(gap: gap, picked: selected.count, ownFolder: leadProjectID == nil,
                           replay: blockedClicks)
            }
        }
        .frame(width: 650)
        .background(Theme.background)
        // A folder added here and then left out of the workspace has nothing using it.
        .onDisappear { store.forgetUnusedFolders() }
        .onChange(of: gap) { _, gap in
            AccessibilityNotification.Announcement(gap?.sentence ?? "Ready to create the workspace.").post()
        }
    }

    private var gap: NewWorkspaceGap? {
        NewWorkspaceGap(name: name)
    }

    // Escape puts the explanation away before it closes the sheet.
    private func closeOrDismiss() {
        if showsWhy {
            showsWhy = false
        } else {
            dismiss()
        }
    }

    private var header: some View {
        SheetTitle(name: "New workspace", icon: "square.stack.3d.up") {
            WhyButton(label: "What a workspace is", isOpen: $showsWhy) {
                Text("A group of projects and folders that get worked on together. Every session starts with all of them, and the lead is where the agent works. With none, or with no lead, sessions work in a folder of their own and still have your MCP servers and skills.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.pane)
        .headerBand()
    }

    // How many projects and folders are picked, and which one leads. With none picked it
    // says where sessions will work instead.
    private var readings: some View {
        let lead = leadProjectID.flatMap(store.project)?.name
        return HStack(spacing: Space.md) {
            StatusCaps(text: tally)
                .contentTransition(.numericText())
            StatusRule()
            if let lead {
                StatusCaps(text: "LEAD")
                StatusValue(text: lead, tint: Theme.accent)
                    .contentTransition(.opacity)
            } else {
                StatusCaps(text: "WORKS IN")
                StatusValue(text: "Its own folder", tint: Theme.accent)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .motion(Motion.control, value: selected.count)
        .motion(Motion.control, value: leadProjectID)
        .accessibilityElement(children: .combine)
        .statusBand(padding: Space.pane)
    }

    private var projectFilterField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
            TextField("Filter projects by name or path", text: $projectFilter)
                .textFieldStyle(.plain)
                .font(Typography.body)
            if !projectFilter.isEmpty {
                Button { projectFilter = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Typography.caption)
                        .foregroundStyle(.tertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverLift(amount: Motion.smallLift)
                .accessibilityLabel("Clear project filter")
                .appTooltip("Clear filter")
            }
        }
        .padding(.horizontal, Space.md)
        .frame(height: 36)
        .fieldSurface(cornerRadius: Radius.control)
    }

    private var tally: String {
        let folders = selected.count { store.project($0)?.kind == .folder }
        let projects = selected.count - folders
        guard !selected.isEmpty else { return "NO PROJECTS" }
        return [projects > 0 ? counted(projects, "project") : nil,
                folders > 0 ? counted(folders, "folder") : nil]
            .compactMap { $0 }.joined(separator: " · ").uppercased()
    }

    // Projects first, then the plain folders the app knows through its workspaces.
    private var filteredProjects: [Project] {
        let listed = store.regularProjects + store.plainFolders
        let query = projectFilter.trimmed
        guard !query.isEmpty else { return listed }
        return listed.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.path.localizedCaseInsensitiveContains(query)
                || $0.collapsedPath.localizedCaseInsensitiveContains(query)
        }
    }

    private func projectRow(_ project: Project) -> some View {
        let isSelected = selected.contains(project.id)
        let isLead = leadProjectID == project.id
        return HStack(spacing: Space.lg) {
            Toggle(isOn: Binding(get: { selected.contains(project.id) },
                                 set: { _ in toggle(project.id) })) {
                EmptyView()
            }
            .toggleStyle(.appCheckbox)

            ProjectDot(tint: Theme.projectTint(for: project.name), size: 10)

            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    Text(project.name)
                        .font(Typography.body.weight(.semibold))
                        .lineLimit(1)
                    if project.kind == .folder {
                        MonoChip(text: "FOLDER", size: Typography.Size.micro,
                                 tint: Theme.secondaryText)
                    }
                    if isLead {
                        RemovableChip(text: "LEAD", tint: Theme.accent,
                                      removeLabel: "No lead: work in the workspace's own folder") {
                            leadProjectID = nil
                        }
                        .transition(.fadeIn)
                    }
                }
                Text(project.collapsedPath)
                    .font(Typography.data)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            if isSelected && !isLead {
                ActionButton(title: "Make lead", tone: .outlined, height: ControlHeight.sm, size: Typography.Size.caption) {
                    leadProjectID = project.id
                }
                .transition(.fadeIn)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(height: 62)
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(isSelected ? Theme.accent : Theme.border,
                    lineWidth: isSelected ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.floating))
        .onTapGesture { toggle(project.id) }
        .hoverFill(cornerRadius: Radius.floating)
        .motion(Motion.control, value: isSelected)
        .motion(Motion.control, value: isLead)
    }

    private var canCreate: Bool { gap == nil }

    // The first pick leads. Once the lead has been taken off on purpose, later picks keep
    // the workspace in its own folder rather than quietly bringing a lead back.
    private func toggle(_ id: UUID) {
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
            if leadProjectID == id { leadProjectID = selected.first }
        } else {
            add(id)
        }
    }

    private func add(_ id: UUID) {
        if selected.isEmpty { leadProjectID = id }
        selected.append(id)
    }

    private func addFolder() {
        guard let url = FilePicker.chooseFolder(prompt: "Add Folder",
                                                message: "Pick a folder to add to this workspace.")
        else { return }
        // A folder that is already a project is ticked as that project.
        guard let id = store.addFolder(at: url)?.id else { return }
        if !selected.contains(id) { add(id) }
    }

    private func create() {
        guard let workspace = store.addWorkspace(
                  name: name, projectIDs: selected, leadProjectID: leadProjectID,
                  worksInOwnFolder: leadProjectID == nil && !selected.isEmpty,
                  removeWhenEmptyAfterDays: removesWhenEmpty
                      ? removalDays ?? EmptyWorkspaceSweep.defaultDays : nil) else { return }
        onCreate(workspace)
        dismiss()
    }
}

// What the sheet still needs before Create works. A workspace can be empty, so the name
// is all it asks for.
enum NewWorkspaceGap: Equatable {
    case name

    init?(name: String) {
        guard name.isBlank else { return nil }
        self = .name
    }

    // The part that says what to do, set in bold.
    var instruction: String { "Give the workspace a name" }

    var detail: String { "to create it." }

    var sentence: String { "\(instruction) \(detail)" }
}

// The left end of the footer. While Create is off it says what is missing; once Create is
// on it says what the workspace will be, which matters most when nothing is picked.
private struct CreateHint: View {
    let gap: NewWorkspaceGap?
    let picked: Int
    let ownFolder: Bool
    let replay: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A new identity only when the words change or a dead click asks for them again,
        // so typing in the name field does not replay the line.
        ZStack(alignment: .leading) {
            message
                .id("\(gap?.sentence ?? note)#\(replay)")
                .transition(.asymmetric(insertion: .popover(reduceMotion: reduceMotion),
                                        removal: .identity))
        }
        .motion(Motion.reveal, value: note)
    }

    private var note: String {
        if picked == 0 { return "With nothing picked, sessions work in a folder of their own." }
        return ownFolder
            ? "Sessions work in a folder of their own, with what is picked attached."
            : "Projects can belong to several workspaces."
    }

    @ViewBuilder private var message: some View {
        if let gap {
            Text("\(Text(gap.instruction).fontWeight(.semibold)) \(gap.detail)")
                .font(Typography.detail)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(note)
                .font(Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
