import AppKit
import SwiftUI

struct SwarmWorkspace: View {
    enum Page: String, CaseIterable { case map = "Team map", board = "Board", changes = "Changes" }

    let sessionID: UUID
    let collapse: () -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.map
    @State private var keys = WindowKeyHandler()
    @State private var picked: String?
    @State private var unfolded: Set<Int> = []
    @State private var requestsOnly = false
    @State private var paused = false
    @State private var lessMotion = false
    @State private var entrance = 0
    @State private var pulse: SwarmMapPulse?
    @State private var pulseSerial = 0
    @State private var receipts: [Int: Int] = [:]
    @State private var changes: [SwarmWorktreeChanges] = []
    @State private var loading = true
    @State private var refresh = 0
    @State private var note = TransientNote()
    @Namespace private var tabs
    @FocusState private var focusedPage: Page?

    private var motionOff: Bool { reduceMotion || lessMotion }

    init(sessionID: UUID, collapse: @escaping () -> Void, keyHandler: WindowKeyHandler = WindowKeyHandler()) {
        self.sessionID = sessionID
        self.collapse = collapse
        _keys = State(initialValue: keyHandler)
    }

    var body: some View {
        Group {
            if let swarms, let (swarm, viewer) = swarms.membership(of: sessionID) {
                workspace(swarm, viewer: viewer, swarms: swarms)
            } else {
                PaneMessage(icon: "checkmark.circle", title: "The swarm has ended",
                            detail: "The coordinator's conversation and previously merged work are kept.") {
                    ActionButton(title: "Back to conversation", action: collapse)
                }
            }
        }
        .background(Theme.background)
        .environment(\._accessibilityReduceMotion, motionOff)
        .background(WindowKeyAnchor(handler: keys))
        .onAppear { keys.start(handleKey); focusedPage = page }
        .onDisappear { keys.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { notification in
            guard let window = notification.object as? NSWindow, window === keys.anchor?.window,
                  !window.occlusionState.contains(.visible) else { return }
            pulse = nil
        }
        .headerNote(note, top: Space.sm)
        .onExitCommand {
            guard dialogs.current == nil, !menus.isOpen else { return }
            picked = nil
            pulse = nil
            focusedPage = page
        }
        .accessibilityIdentifier("swarm-workspace")
    }

    private func workspace(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> some View {
        let heads = swarm.members.map { member in
            SwarmHeads.Head(member: member,
                face: SwarmFace(member, session: store.session(member.sessionID), avatars: settings.agentAvatars),
                standing: Swarm.Standing(state: swarms.state(of: member), asking: runner.question(member.sessionID) != nil),
                lane: 0, isViewer: member.name == viewer.name)
        }
        let asking = heads.filter { $0.standing == .needsYou && !$0.member.removed }
        let working = heads.count { $0.standing == .working }
        return VStack(spacing: 0) {
            header(swarm, viewer: viewer, swarms: swarms)
            navigation(swarm, asking: asking.count, working: working)
            GeometryReader { geometry in
                let wide = geometry.size.width >= SwarmMetrics.inspectorBreakpoint
                ScrollViewReader { reader in
                    ScrollView {
                        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: Space.xxl))
                            : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxl))
                        layout {
                            content(swarm, viewer: viewer, heads: heads, asking: asking)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            SwarmInspector(swarm: swarm, heads: heads, picked: $picked, changes: changes,
                                           coordinatorChat: { openCoordinator(swarm) }, answered: permissionAnswered)
                                .frame(width: wide ? SwarmMetrics.inspectorWidth : nil)
                                .frame(maxWidth: wide ? nil : .infinity)
                                .id("inspector")
                        }
                        .padding(Space.pane)
                    }
                    .onChange(of: picked) { _, name in
                        if !wide, name != nil {
                            withAnimation(motionOff ? nil : Motion.reveal) { reader.scrollTo("inspector", anchor: .top) }
                        }
                    }
                    .onChange(of: geometry.size) { pulse = nil }
                }
            }
            footer
        }
        .onChange(of: page) { pulse = nil }
        .onChange(of: paused) { pulse = nil }
        .onChange(of: motionOff) { pulse = nil }
        .task(id: pulse) {
            guard let pulse, let number = pulse.postNumber else { return }
            do { try await Task.sleep(for: .seconds(Motion.wireRunDuration * 2)) }
            catch { return }
            receipts[number, default: 0] += 1
        }
        .onChange(of: swarm.posts.last?.number) { _, _ in
            guard let post = swarm.posts.last else { return }
            let line = post.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            AccessibilityNotification.Announcement("Post \(post.number) from \(post.from): \(line)").post()
        }
        .onChange(of: asking.compactMap { runner.question($0.member.sessionID)?.id }) { _, requests in
            guard !requests.isEmpty else { return }
            AccessibilityNotification.Announcement("Swarm needs you: \(asking.map { $0.member.name }.joined(separator: ", "))").post()
        }
        .task(id: refreshKey(swarm, heads: heads)) {
            loading = true
            let result = await swarms.changes(in: swarm.id)
            guard !Task.isCancelled else { return }
            changes = result
            loading = false
        }
    }

    private func refreshKey(_ swarm: Swarm, heads: [SwarmHeads.Head]) -> String {
        "\(swarm.id):\(refresh):\(swarm.posts.last?.number ?? 0):"
            + heads.map { "\($0.member.name):\($0.standing.rawValue):\($0.member.merged?.commits ?? 0)" }.joined(separator: ",")
    }

    private func header(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
                Text("Swarm").font(Typography.label)
                if let branch = swarms.baseBranch(of: swarm.id) {
                    Text(branch).font(Typography.data).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: Space.md)
                GlyphButton(icon: "info.circle") { showBrief(swarm) }
                    .appTooltip("Mission brief").accessibilityLabel("Mission brief")
                GlyphButton(icon: "slider.horizontal.3")
                    .appTooltip("Swarm appearance")
                    .accessibilityLabel("Swarm appearance")
                    .appMenu { [
                        .item(lessMotion ? "Use system motion setting" : "Reduce motion", icon: "figure.stand") { lessMotion.toggle() },
                        .item(paused ? "Resume live map" : "Pause live map", icon: paused ? "play" : "pause") { paused.toggle() },
                        .item("Replay team entrance", icon: "arrow.counterclockwise") {
                            if motionOff || paused { note.show("Motion is off", icon: "pause") }
                            else { entrance += 1; page = .map }
                        }
                    ] }
                GlyphButton(icon: "ellipsis")
                    .appTooltip("Swarm actions").accessibilityLabel("Swarm actions")
                    .appMenu { actions(swarm, viewer: viewer, swarms: swarms) }
                GlyphButton(icon: "arrow.down.right.and.arrow.up.left", action: collapse)
                    .appTooltip("Return to compact swarm").accessibilityLabel("Return to compact swarm")
                    .accessibilityIdentifier("swarm-collapse")
            }
            FlowRow(spacing: Space.lg) {
                Text(swarm.title).font(Typography.display).fixedSize(horizontal: false, vertical: true)
                MonoChip(text: swarm.isFinished ? "FINISHED" : "LIVE COORDINATION", tint: Theme.accent)
            }
            FlowRow(spacing: Space.xl) {
                Text("One coordinator. Independent worktrees. A shared outcome.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                Text(counted(swarm.live.count, "agent")).font(Typography.caption)
                if !loading && changes.allSatisfy({ $0.failure == nil }) {
                    Text(counted(changes.reduce(0) { $0 + $1.snapshot.files.count }, "file") + " changed")
                        .font(Typography.caption)
                }
                if let finished = swarm.finishedAt {
                    Text("Finished in " + ElapsedTime.reading(finished.timeIntervalSince(swarm.createdAt)))
                        .font(Typography.caption)
                } else {
                    ElapsedTime(since: swarm.createdAt, size: Typography.Size.caption)
                }
            }
        }
        .padding(Space.pane)
    }

    private func navigation(_ swarm: Swarm, asking: Int, working: Int) -> some View {
        FlowRow(spacing: Space.lg) {
            HStack(spacing: Space.xxs) {
                ForEach(Page.allCases, id: \.self) { item in
                    ChoicePill(title: item.rawValue, selected: page == item, thumb: tabs,
                               count: item == .board ? swarm.posts.count : item == .changes && !loading
                                ? changes.reduce(0) { $0 + $1.snapshot.files.count } : nil) { page = item }
                        .focused($focusedPage, equals: item)
                        .overlay(FocusRingStroke(focused: focusedPage == item, cornerRadius: Radius.control))
                        .onKeyPress(.leftArrow) { moveTab(-1); return .handled }
                        .onKeyPress(.rightArrow) { moveTab(1); return .handled }
                        .onKeyPress(characters: CharacterSet(charactersIn: "123")) { press in
                            guard press.modifiers.isEmpty, let number = Int(press.characters) else { return .ignored }
                            page = Page.allCases[number - 1]
                            focusedPage = page
                            return .handled
                        }
                        .accessibilityIdentifier("swarm-tab-\(item)")
                }
            }
            .padding(Space.xxs).fieldSurface()
            .accessibilityElement(children: .contain).accessibilityLabel("Swarm views")
            Text("\(working) working").font(Typography.caption).foregroundStyle(.secondary)
                .contentTransition(.numericText(value: Double(working)))
            if asking > 0 {
                InlineLink(title: "\(asking) needs you", icon: "hand.raised") {
                    requestsOnly = true
                    page = .board
                }
                .foregroundStyle(Theme.attentionText)
            }
        }
        .padding(.horizontal, Space.pane)
        .padding(.bottom, Space.md)
        .motion(Motion.control, value: page)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard dialogs.current == nil, !menus.isOpen else { return false }
        if keys.pressed(.swarmView, event), let number = Int(event.charactersIgnoringModifiers ?? ""),
           (1...3).contains(number) {
            page = Page.allCases[number - 1]
            focusedPage = page
            return true
        }
        if keys.pressed(.swarmClearFocus, event) {
            picked = nil
            pulse = nil
            focusedPage = page
            return true
        }
        return false
    }

    private func moveTab(_ direction: Int) {
        let index = Page.allCases.firstIndex(of: page) ?? 0
        page = Page.allCases[(index + direction + Page.allCases.count) % Page.allCases.count]
        focusedPage = page
    }

    @ViewBuilder
    private func content(_ swarm: Swarm, viewer: Swarm.Member, heads: [SwarmHeads.Head],
                         asking: [SwarmHeads.Head]) -> some View {
        switch page {
        case .map:
            VStack(spacing: Space.xxl) {
                map(swarm, heads: heads)
                boardPreview(swarm, viewer: viewer, heads: heads)
            }
            .transition(.headerPage(reduceMotion: motionOff))
        case .board:
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(spacing: Space.md) {
                    Text("The whole conversation").font(Typography.title)
                    Spacer(minLength: 0)
                    ChoicePill(title: "All", selected: !requestsOnly) { requestsOnly = false }
                    ChoicePill(title: "Requests", selected: requestsOnly) { requestsOnly = true }
                }
                if requestsOnly {
                    ForEach(asking, id: \.member.name) { head in
                        SwarmPermissionSection(member: head.member, face: head.face, answered: permissionAnswered)
                    }
                }
                let posts = swarm.posts.filter { !requestsOnly || $0.kind == .problem }
                if posts.isEmpty && (!requestsOnly || asking.isEmpty) {
                    PaneMessage(icon: "text.bubble", title: requestsOnly ? "No requests" : "No posts yet",
                                detail: requestsOnly ? "Permission requests and reported problems appear here."
                                    : "Assignments and reports will appear as the team works.") { EmptyView() }
                }
                ForEach(posts) { post in postRow(post, viewer: viewer, heads: heads) }
            }
            .padding(Space.card).cardSurface()
            .transition(.headerPage(reduceMotion: motionOff))
        case .changes:
            SwarmChangesSection(groups: changes, loading: loading, verification: SwarmOverview(swarm: swarm).verification,
                                refresh: { refresh += 1 })
                .transition(.headerPage(reduceMotion: motionOff))
        }
    }

    private func map(_ swarm: Swarm, heads: [SwarmHeads.Head]) -> some View {
        let overview = SwarmOverview(swarm: swarm)
        let members = heads.map { head in
            let activity = runner.question(head.member.sessionID)?.title
                ?? overview.latest(from: head.member.name)?.text
                ?? overview.brief(for: head.member)
                ?? (head.member.role == .coordinator ? "Keeping the team aligned" : "Waiting for an assignment")
            let files = changes.filter { $0.member == head.member.name && $0.failure == nil }.flatMap { $0.snapshot.files }
            return SwarmMapMember(head: head, activity: activity,
                                  changes: files.isEmpty ? nil : counted(files.count, "file"))
        }
        return VStack(spacing: 0) {
            FlowRow(spacing: Space.md) {
                Label("Live coordination", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(Typography.caption).foregroundStyle(.secondary)
                ActionButton(title: "Replay handoff", tone: .sunken, height: ControlHeight.sm,
                             icon: "arrow.counterclockwise") {
                    guard let post = swarm.posts.last else { return }
                    if motionOff || paused { note.show("Post #\(post.number): \(post.from). Motion is off.", icon: "pause") }
                    else {
                        pulseSerial += 1
                        pulse = SwarmMapPulse(from: post.from, to: post.to, serial: pulseSerial, postNumber: post.number)
                        note.show("Replaying post #\(post.number) from \(post.from)", icon: "text.bubble")
                    }
                }
                .disabled(swarm.posts.isEmpty)
                GlyphButton(icon: paused ? "play" : "pause", side: ControlHeight.sm) { paused.toggle() }
                    .accessibilityLabel(paused ? "Resume map motion" : "Pause map motion")
                    .appTooltip(paused ? "Resume map motion" : "Pause map motion")
                GlyphButton(icon: "scope", side: ControlHeight.sm) { picked = nil }
                    .accessibilityLabel("Show the whole team").appTooltip("Show the whole team")
            }
            .padding(Space.card)
            SwarmCoordinationMap(members: members, selected: $picked,
                                 moving: !paused && !motionOff, working: heads.contains { $0.standing == .working },
                                 pulse: pulse, entrance: entrance, reducedMotion: motionOff)
            FlowRow(spacing: Space.lg) {
                Text("Shared board").font(Typography.caption)
                Text("Solid: working · Dashed: waiting").font(Typography.caption).foregroundStyle(.secondary)
                Text("Select an agent to inspect").font(Typography.caption).foregroundStyle(.secondary)
            }
            .padding(Space.card)
        }
        .surface(Theme.swarmMapSurface, cornerRadius: Radius.floating)
    }

    private func boardPreview(_ swarm: Swarm, viewer: Swarm.Member, heads: [SwarmHeads.Head]) -> some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack {
                Text("Shared board").font(Typography.title)
                CountBadge(count: swarm.posts.count)
                Spacer(minLength: Space.md)
                InlineLink(title: "View all posts", icon: "chevron.right") { requestsOnly = false; page = .board }
            }
            if swarm.posts.isEmpty {
                Text("The coordinator's assignments and every report land here.")
                    .font(Typography.detail).foregroundStyle(.secondary)
            }
            ForEach(Array(swarm.posts.suffix(SwarmMetrics.previewPosts).reversed())) { post in
                postRow(post, viewer: viewer, heads: heads)
                    .washes(on: receipts[post.number] ?? 0, colour: Theme.accent, active: pulse != nil && !paused)
            }
        }
        .padding(Space.card).cardSurface()
    }

    private func postRow(_ post: Swarm.Post, viewer: Swarm.Member, heads: [SwarmHeads.Head]) -> some View {
        SwarmPostRow(post: post, viewer: viewer.name,
            isUnfolded: Binding(get: { unfolded.contains(post.number) }, set: { value in
                if value { unfolded.insert(post.number) } else { unfolded.remove(post.number) }
            }), face: heads.first { $0.member.name == post.from }?.face)
    }

    private var footer: some View {
        HStack(spacing: Space.md) {
            Text("Local worktrees").font(Typography.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(motionOff ? "Reduced motion" : paused ? "Motion paused" : "Live motion")
                .font(Typography.caption).foregroundStyle(.secondary).contentTransition(.opacity)
            Text("1-3 Switch view · Esc Clear focus").font(Typography.data).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, Space.pane).padding(.vertical, Space.md)
        .background(Theme.statusBand)
    }

    private func permissionAnswered(_ member: String) {
        note.show("Answered \(member)'s request", icon: "checkmark")
        guard page == .map, !paused, !motionOff else { return }
        pulseSerial += 1
        pulse = SwarmMapPulse(from: Swarm.coordinatorName, to: [member], serial: pulseSerial)
    }

    private func openCoordinator(_ swarm: Swarm) {
        collapse()
        if let coordinator = swarm.coordinator { store.selectSession(coordinator.sessionID) }
    }

    private func showBrief(_ swarm: Swarm) {
        var dialog = Dialog.notice("The mission")
        dialog.content = AnyView(ScrollView { Text(swarm.task).font(Typography.body).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading) }.scrollCap(ScrollCap.tall))
        dialog.width = FormMetrics.sheetWidth
        dialog.isModal = true
        dialog.fitsWindow = true
        dialogs.show(dialog)
    }

    private func actions(_ swarm: Swarm, viewer: Swarm.Member, swarms: SwarmStore) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item("Copy the board", icon: "doc.on.doc", disabled: swarm.posts.isEmpty) {
                Pasteboard.copy(Swarm.transcript(of: swarm.posts))
                note.show("Copied the board", icon: "doc.on.doc")
            },
            .item("Workspace context", icon: "folder") {
                let session = swarm.coordinator.flatMap { store.session($0.sessionID) }
                let paths = session.map { store.workingDirectories(for: $0) } ?? []
                var dialog = Dialog.notice("Workspace context", message: paths.joined(separator: "\n"))
                dialog.width = FormMetrics.sheetWidth
                dialog.isModal = true
                dialog.fitsWindow = true
                dialogs.show(dialog)
            }
        ]
        if viewer.role == .coordinator {
            if swarm.live.contains(where: { swarms.state(of: $0) == .active }) {
                entries.append(.item("Stop every member's turn", icon: "stop.circle") {
                    note.show("Stopped \(counted(swarms.stopAll(swarm.id), "turn"))", icon: "stop.circle")
                })
            }
            entries.append(.separator)
            entries.append(.item("End swarm…", kind: .destructive, icon: "xmark") {
                SwarmActions.confirmEnd(swarm, sessionID: sessionID, store: store, swarms: swarms, dialogs: dialogs)
            })
        }
        return entries
    }
}
