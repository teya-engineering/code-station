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

// The board of a swarm. It floats over a member's chat, and it is the whole of a swarm's
// room on the page of the session that owns it, where the talk with the coordinator
// floats over it.
struct SwarmCanvas<Side: View>: View {
    let session: ChatSession
    let swarms: SwarmStore
    let model: SwarmBandModel
    let close: () -> Void
    // A room leaves the header and the banner out, since the rail above it names the
    // swarm, holds its commands and goes back to the chat.
    var isRoom = false
    // A room's replay state is held outside it, so the rail's commands can drive it.
    var shared: SwarmPlayback? = nil
    var typing = false
    var viewInChat: (() -> Void)? = nil
    @ViewBuilder let side: (_ workspace: CGSize) -> Side

    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Namespace private var portraits
    @State private var own = SwarmPlayback()
    @State private var held: Set<UUID> = []
    @State private var holder = UUID()

    private var playback: SwarmPlayback { shared ?? own }
    private var membership: (swarm: Swarm, member: Swarm.Member)? { swarms.membership(of: session.id) }

    var body: some View {
        let ids = Set(membership?.swarm.live.map(\.sessionID) ?? [])
        GeometryReader { geo in
            VStack(spacing: 0) {
                if !isRoom { header(width: geo.size.width) }
                if let (swarm, viewer) = membership {
                    SwarmRun(swarm: swarm, viewer: viewer, swarms: swarms, model: model,
                             playback: playback, namespace: portraits, showsBanner: !isRoom,
                             typing: typing, viewInChat: viewInChat, side: side)
                }
            }
            .background(Theme.background)
            .clipped()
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
            if request.row == Loom.receiptID {
                // A room shows its result on the Handover page.
                if isRoom, membership?.swarm.canHandBack == true { playback.followSwarm() } else { playback.panel = .result }
            }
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
        }
    }

    private func header(width: CGFloat) -> some View {
        let narrow = width < SwarmCanvasMetrics.compact
        return HStack(spacing: Space.md) {
            if !narrow {
                RailGlyph(tool: .swarm, colour: RailTool.swarm.mark)
                Text("Swarm").font(Typography.body.weight(.semibold))
            }
            Spacer(minLength: 0)
            // A session that coordinates its own swarm leads one at a time.
            if owner != nil {
                if narrow {
                    GlyphButton(icon: "plus", active: true, action: new)
                        .appTooltip("New swarm").accessibilityLabel("New swarm")
                } else {
                    ActionButton(title: "New swarm", tone: .green, icon: "plus", action: new)
                        .accessibilityIdentifier("swarm-new")
                }
            }
            GlyphButton(icon: "xmark", action: close)
                .appTooltip("Return to chat").accessibilityLabel("Return to chat")
                .accessibilityIdentifier("swarm-canvas-close")
        }
        .padding(.horizontal, narrow ? Space.md : Space.pane)
        .headerBand(height: narrow ? Theme.subHeaderHeight : Theme.headerHeight)
        .disabled(playback.panel != nil)
        .accessibilityHidden(playback.panel != nil)
    }

    // Escape puts away what is open, innermost first. In a room it then steps back from
    // a page the person picked to the one the swarm is on, and only then leaves the room.
    private func escape() {
        let page = isRoom ? membership.map { playback.page(for: $0.swarm) } : nil
        if playback.panel != nil { playback.panel = nil }
        else if page == .brief || page == .team { playback.followSwarm() }
        else if page == .handover { close() }
        else if playback.searching { playback.query = ""; playback.searching = false }
        // The open row closes first, then the picked member is let go.
        else if playback.selection != nil { playback.selection = nil; playback.flight = nil }
        else if playback.member != nil { playback.clear() }
        else if !playback.live { playback.clear(); playback.cursor = nil }
        else if isRoom, playback.picked != nil, membership?.swarm.canHandBack == true { playback.followSwarm() }
        else { close() }
    }

    // The session that owns the swarm, where its coordinator is a session of its own.
    private var owner: UUID? { membership?.swarm.host }

    // Another swarm is set up over the owning session's chat, so the board gives way.
    private func new() {
        guard let owner else { return }
        playback.flight = nil
        model.closeAll()
        swarms.setOpenRoom(nil, for: owner)
        swarms.openSetup(for: owner)
    }
}

extension SwarmCanvas where Side == EmptyView {
    init(session: ChatSession, swarms: SwarmStore, model: SwarmBandModel, close: @escaping () -> Void) {
        self.init(session: session, swarms: swarms, model: model, close: close) { _ in EmptyView() }
    }
}
