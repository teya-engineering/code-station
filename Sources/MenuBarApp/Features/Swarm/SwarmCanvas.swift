import SwiftUI
import StationCore

struct SwarmLocation: View {
    let session: ChatSession
    @Environment(ProjectStore.self) private var store
    @Environment(SwarmStore.self) private var swarms: SwarmStore?

    var body: some View {
        HStack(spacing: Space.lg) {
            if let project = session.workspaceID.flatMap(store.workspace)?.name ?? store.project(session.projectID)?.name {
                Label(project, systemImage: "book.closed").font(Typography.detail)
            }
            if let branch = swarms?.baseBranch(of: session.id) ?? store.workingDirectory(for: session).flatMap(GitHead.branch) {
                Label(branch, systemImage: "arrow.triangle.branch").font(Typography.data)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .foregroundStyle(.secondary)
    }
}

struct SwarmCanvas: View {
    let session: ChatSession
    let swarms: SwarmStore
    let model: SwarmBandModel
    let compact: () -> Void

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var portraits
    @Namespace private var modes
    @State private var playback = SwarmPlayback()
    @State private var map = false
    @State private var returningToMap = false
    @State private var planning = false
    @State private var next: SwarmDraft?
    @State private var creating = false
    @State private var held: Set<UUID> = []
    @State private var holder = UUID()

    private var membership: (swarm: Swarm, member: Swarm.Member)? { swarms.membership(of: session.id) }
    private var setup: Bool { planning || membership == nil }

    var body: some View {
        let ids = Set(membership?.swarm.live.map(\.sessionID) ?? [])
        GeometryReader { geo in
            VStack(spacing: 0) {
                header(width: geo.size.width)
                if setup {
                    if let lead = store.session(membership?.swarm.id ?? session.id),
                       let draft = planning ? next : swarms.openDraft(for: session.id) {
                        SwarmPlanner(session: lead, draft: binding(draft), map: map, namespace: portraits,
                                     separate: planning, creating: creating, start: { start(lead) })
                            .transition(.headerPage(reduceMotion: reduceMotion))
                    }
                } else if let (swarm, viewer) = membership {
                    SwarmRun(swarm: swarm, viewer: viewer, swarms: swarms, model: model,
                             playback: playback, namespace: portraits, map: map, new: new)
                        .transition(.headerPage(reduceMotion: reduceMotion))
                }
            }
            .disabled(creating)
            .background(Theme.background)
            .clipped()
            .motion(Motion.arrive, value: map)
            .motion(Motion.reveal, value: setup)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarm")
        .accessibilityIdentifier("swarm-canvas")
        .focusBoundary(active: playback.panel == nil && !menus.isOpen && dialogs.current == nil)
        .background {
            if dialogs.current == nil && !menus.isOpen {
                Button("") { escape() }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    .accessibilityHidden(true)
                    .opacity(0)
            }
        }
        .onChange(of: model.board?.serial, initial: true) { _, _ in
            guard let request = model.board else { return }
            if request.row == Loom.receiptID { playback.panel = .result }
            else if let member = request.member, playback.member != member { playback.pick(member) }
            else if let row = request.row { playback.selection = row }
        }
        .onChange(of: ids, initial: true) { _, current in
            for id in current.subtracting(held) { store.hold(id, for: .swarm(holder)) }
            for id in held.subtracting(current) { store.release(id, for: .swarm(holder)) }
            held = current
        }
        .onDisappear {
            for id in held { store.release(id, for: .swarm(holder)) }
            held = []
            playback.playing = false
        }
    }

    private func header(width: CGFloat) -> some View {
        let narrow = width < SwarmCanvasMetrics.compact
        return HStack(spacing: Space.md) {
            if !narrow {
                RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
                Text("Swarm").font(Typography.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.xxs) {
                ChoicePill(title: "Timeline", selected: !map, thumb: modes, icon: narrow ? nil : "chart.bar.xaxis",
                           height: ControlHeight.md) { changeView(false) }
                ChoicePill(title: "Team map", selected: map, thumb: modes, icon: narrow ? nil : "point.3.connected.trianglepath.dotted",
                           height: ControlHeight.md) { changeView(true) }
            }
            .padding(Space.xxs)
            .fieldSurface()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Swarm view")
            Spacer(minLength: 0)
            if setup {
                if !planning {
                    GlyphButton(icon: "arrow.down.right.and.arrow.up.left", action: compact)
                        .appTooltip("Use compact setup above chat").accessibilityLabel("Use compact setup")
                }
                ActionButton(title: "Cancel", tone: .outlined, action: cancel)
                    .appTooltip("Keep the draft and return")
                    .accessibilityIdentifier("swarm-setup-close")
            } else {
                if narrow {
                    GlyphButton(icon: "plus", active: true, action: new)
                        .appTooltip("New swarm").accessibilityLabel("New swarm")
                } else {
                    ActionButton(title: "New swarm", tone: .green, icon: "plus", action: new)
                        .accessibilityIdentifier("swarm-new")
                }
                GlyphButton(icon: "xmark", action: model.closeAll)
                    .appTooltip("Return to chat").accessibilityLabel("Return to chat")
                    .accessibilityIdentifier("swarm-canvas-close")
            }
        }
        .padding(.horizontal, narrow ? Space.md : Space.pane)
        .headerBand(height: narrow ? Theme.subHeaderHeight : Theme.headerHeight)
        .disabled(playback.panel != nil)
        .accessibilityHidden(playback.panel != nil)
    }

    private func changeView(_ value: Bool) {
        guard value != map else { return }
        playback.playing = false
        playback.flight = nil
        map = value
    }

    private func escape() {
        guard !creating else { return }
        if playback.panel != nil { playback.panel = nil }
        else if setup { cancel() }
        else if playback.searching { playback.query = ""; playback.searching = false }
        else if playback.member != nil || playback.selection != nil { playback.clear() }
        else if !playback.live { playback.clear(); playback.cursor = nil }
        else { model.closeAll() }
    }

    private func binding(_ draft: SwarmDraft) -> Binding<SwarmDraft> {
        if planning {
            return Binding(get: { next ?? draft }, set: { next = $0 })
        }
        return Binding(get: { swarms.openDraft(for: session.id) ?? draft },
                       set: { value in swarms.editDraft(session.id) { $0 = value } })
    }

    private func new() {
        guard !setup, let id = membership?.swarm.id, let lead = store.session(id) else { return }
        playback.playing = false
        playback.flight = nil
        if next == nil { next = SwarmDraft(lead: lead.agent, installed: runner.catalog.availableAgents) }
        returningToMap = map
        planning = true
        map = false
    }

    private func cancel() {
        if planning {
            planning = false
            map = returningToMap
        } else {
            swarms.closeSetup(for: session.id)
        }
    }

    private func start(_ lead: ChatSession) {
        guard !creating else { return }
        guard planning, let draft = next else {
            swarms.startDraft(session.id)
            return
        }
        creating = true
        Task { @MainActor in
            defer { creating = false }
            switch await SwarmActions.createCoordinator(from: lead, store: store) {
            case .failure(let failure):
                next?.refusal = failure.message
            case .success(let created):
                swarms.openSetup(for: created.id)
                swarms.editDraft(created.id) { $0 = draft }
                if swarms.startDraft(created.id) {
                    swarms.finishSetup(for: created.id)
                    swarms.pendingBoard = created.id
                }
                store.selectSession(created.id)
            }
        }
    }
}
