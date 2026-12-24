import SwiftUI
import StationCore

// Creates a workspace. The kind is fixed by whoever opens the sheet: one that holds
// nothing, which is a scratch workspace, or one of projects and plain folders. With
// projects the order matters,
// because the first one picked is the lead and supplies the working directory for every
// session. With nothing picked, or once the lead is taken off, sessions work in a folder
// of the workspace's own.
struct NewWorkspaceView: View {
    let onCreate: (ProjectWorkspace) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(ProjectStore.self) private var store
    @Environment(AppSettings.self) private var settings

    private let kind: NewWorkspaceKind
    // Set when the sheet turns its first project into a workspace that project leads.
    // The lead is then fixed, and the name follows the picks until it is typed.
    private let converting: Bool
    @State private var name = ""
    @State private var nameTyped = false
    @FocusState private var nameFocused: Bool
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

    init(kind: NewWorkspaceKind = .projects, initialProjectIDs: [UUID] = [],
         initialName: String = "", converting: Bool = false,
         onCreate: @escaping (ProjectWorkspace) -> Void) {
        let projects = initialProjectIDs.uniqued()
        self.onCreate = onCreate
        self.kind = projects.isEmpty ? kind : .projects
        self.converting = converting && !projects.isEmpty
        _name = State(initialValue: initialName)
        _selected = State(initialValue: projects)
        _leadProjectID = State(initialValue: projects.first)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .zIndex(1)
            readings

            nameRow
                .padding([.horizontal, .top], Space.pane)
                .padding(.bottom, Space.lg)

            switch kind {
            case .scratch: scratchBody
            case .projects: projectsBody
            }

            RemoveWhenEmptyBand(title: "Remove it when it sits empty",
                                offNote: "Off: the workspace stays until you delete it. Turn on for a short job.",
                                onNote: picked.isEmpty
                                    ? "On: it goes once it has had no session for a while. Its folder goes with it."
                                    : "On: it goes once it has had no session for a while. Its projects stay.",
                                isOn: $removesWhenEmpty,
                                days: Binding(get: { removalDays ?? EmptyWorkspaceSweep.defaultDays },
                                              set: { removalDays = $0 }),
                                oldSessionDays: settings.oldSessionDays)

            SheetFooter(primary: SheetAction(title: converting ? "Convert to workspace" : "Create",
                                             enabled: canCreate,
                                             shortcut: .defaultAction,
                                             hint: "⏎",
                                             blockedReason: gap?.sentence,
                                             onBlockedClick: {
                                                 blockedClicks += 1
                                                 nameFocused = true
                                             },
                                             action: create),
                        dismiss: sheetDismissal(puttingAway: $showsWhy) { dismiss() }) {
                CreateHint(gap: gap,
                           note: converting
                               ? NewWorkspaceKind.convertNote(lead: lead.flatMap(store.project)?.name ?? "The project")
                               : NewWorkspaceKind.note(kind, picked: picked.count, hasLead: lead != nil),
                           replay: blockedClicks)
            }
        }
        .frame(width: 650)
        .background(Theme.background)
        .onAppear { nameFocused = true }
        .onChange(of: selected) { _, _ in followPicks() }
        // A folder added here and then left out of the workspace has nothing using it.
        .onDisappear { store.forgetUnusedFolders() }
        .onChange(of: gap) { _, gap in
            AccessibilityNotification.Announcement(gap?.sentence ?? "Ready to create the workspace.").post()
        }
    }

    private var picked: [UUID] { kind == .scratch ? [] : selected }
    private var lead: UUID? { kind == .scratch ? nil : leadProjectID }

    // The tile is the one the sidebar will draw: its letter follows the name, and the
    // tile behind stays a ghost until something is picked.
    private var nameRow: some View {
        HStack(spacing: Space.lg) {
            ProjectTileView(name: name.isBlank ? "?" : name.trimmed, tint: Theme.workspaceTint,
                            stacked: true, ghostBack: picked.isEmpty)
                .accessibilityHidden(true)
            SectionLabel("NAME", style: .field)
            TextField("Workspace name", text: Binding(get: { name }, set: { typed in
                if typed != name { nameTyped = true }
                name = typed
            }))
                .textFieldStyle(.plain)
                .font(Typography.body.weight(.semibold))
                .focused($nameFocused)
        }
        .padding(.horizontal, Space.lg)
        .frame(height: ScratchMetrics.nameRow)
        .fieldSurface(cornerRadius: Radius.card)
        .washes(on: blockedClicks, colour: Theme.attention, strength: 0.3,
                cornerRadius: Radius.card, outset: 0)
    }

    // What a workspace with no project still gives a session, and the one thing it lacks.
    private var scratchBody: some View {
        let rows: [Dialog.Impact.Row] = [
            .init(title: "A folder of its own",
                  detail: "Made with the workspace, deleted with it.", kept: true),
            .init(title: "Your MCP servers and skills",
                  detail: "The same ones every session gets.", kept: true),
            .init(title: "No repository",
                  detail: "No branch, worktree or diff. Add a project any time.", plain: true)
        ]
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Hairline() }
                ImpactRowView(row: row, compact: true, start: Double(index) * Motion.stagger)
                    .padding(.horizontal, Space.card)
            }
        }
        .cardSurface()
        .padding(.horizontal, Space.pane)
        .padding(.bottom, Space.pane)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var projectsBody: some View {
        VStack(spacing: 0) {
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
        }
    }

    private var gap: NewWorkspaceGap? {
        NewWorkspaceGap(name: name)
    }

    private var header: some View {
        SheetTitle(name: converting ? "Convert to workspace"
                       : kind == .scratch ? "New scratch workspace" : "New workspace",
                   icon: kind == .scratch ? "square.dashed" : "square.stack.3d.up") {
            WhyButton(label: "What a workspace is", isOpen: $showsWhy) {
                Text("A place to work with an agent. A scratch workspace holds no project: sessions run in a folder made for it, with your MCP servers and skills. Add projects and the lead becomes where the agent works. You can add them now or any time later.")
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
        let lead = lead.flatMap(store.project)?.name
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
        .motion(Motion.control, value: picked.count)
        .motion(Motion.control, value: self.lead)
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
        let folders = picked.count { store.project($0)?.kind == .folder }
        let projects = picked.count - folders
        guard !picked.isEmpty else { return "NO PROJECTS" }
        return [projects > 0 ? counted(projects, "project") : nil,
                folders > 0 ? counted(folders, "folder") : nil]
            .compactMap { $0 }.joined(separator: " · ").uppercased()
    }

    // Projects first, then the plain folders the app knows through its workspaces.
    private var filteredProjects: [Project] {
        var listed = store.regularProjects + store.plainFolders
        // The project being converted heads the list, since it is the one that leads.
        if converting, let lead = leadProjectID, let index = listed.firstIndex(where: { $0.id == lead }) {
            listed.insert(listed.remove(at: index), at: 0)
        }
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
            .disabled(fixedLead(project.id))
            .accessibilityLabel(project.name)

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
                    if isLead && converting {
                        MonoChip(text: "LEAD", size: Typography.Size.micro, tint: Theme.accent)
                    } else if isLead {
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

            if isSelected && !isLead && !converting {
                ActionButton(title: "Make lead", tone: .outlined, height: ControlHeight.sm, size: Typography.Size.caption) {
                    leadProjectID = project.id
                }
                .transition(.fadeIn)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(height: ScratchMetrics.memberRow)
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
        guard !fixedLead(id) else { return }
        if let index = selected.firstIndex(of: id) {
            selected.remove(at: index)
            if leadProjectID == id { leadProjectID = selected.first }
        } else {
            add(id)
        }
    }

    private func fixedLead(_ id: UUID) -> Bool {
        converting && id == leadProjectID
    }

    private func followPicks() {
        guard converting, !nameTyped, let lead = leadProjectID.flatMap(store.project) else { return }
        let others = selected.filter { $0 != lead.id }.compactMap(store.project).map(\.name)
        name = ConvertedWorkspaceName.suggested(lead: lead.name, others: others)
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
                  name: name, projectIDs: picked, leadProjectID: lead,
                  worksInOwnFolder: lead == nil && !picked.isEmpty,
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

// What the sheet makes: a workspace with no project, or one that groups projects and
// folders.
enum NewWorkspaceKind: Equatable {
    case scratch
    case projects

    // What the footer says once Create is on: where the sessions of this workspace will
    // work.
    // What converting leaves in place, said before the click that does it.
    static func convertNote(lead: String) -> String {
        "A new workspace opens in the sidebar. \(lead) stays in Projects with its sessions."
    }

    static func note(_ kind: NewWorkspaceKind, picked: Int, hasLead: Bool) -> String {
        if kind == .scratch { return "Sessions work in a folder of their own." }
        if picked == 0 { return "Nothing picked yet. Created like this, it is a scratch workspace." }
        return hasLead
            ? "Projects can belong to several workspaces."
            : "Sessions work in a folder of their own, with what is picked attached."
    }

    // A name the sheet can open with, so Return works at once: "Scratch" and the day,
    // with a number after it when that name is already in use.
    static func suggestedName(on date: Date, taken: [String], locale: Locale = .current,
                              timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        style.timeZone = timeZone
        let base = "Scratch \(date.formatted(style))"
        let used = Set(taken.map { $0.trimmed.lowercased() })
        guard used.contains(base.lowercased()) else { return base }
        var number = 2
        while used.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }
}

// The left end of the footer. While Create is off it says what is missing; once Create is
// on it says what the workspace will be, which matters most when nothing is picked.
private struct CreateHint: View {
    let gap: NewWorkspaceGap?
    let note: String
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
