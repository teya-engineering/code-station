import SwiftUI
import StationCore

struct SwarmActivityList: View {
    let data: SwarmRunData
    let compact: Bool
    let inspect: (SwarmActivity.Event) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @FocusState private var searching: Bool
    @FocusState private var rowFocus: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var playback: SwarmPlayback { data.playback }

    var body: some View {
        let events = data.log.visible(through: data.index, member: playback.member,
                                      filter: playback.filter, query: playback.query)
        let selected = data.selection?.id
        VStack(spacing: 0) {
            header
            if playback.searching {
                HStack(spacing: Space.sm) {
                    TextField("Search agents, messages or files", text: Binding(get: { playback.query }, set: {
                        playback.query = $0
                        playback.selection = nil
                    }))
                        .appTextField(size: Typography.Size.detail)
                        .accessibilityLabel("Search activity")
                        .focused($searching)
                        .onAppear { searching = true }
                    GlyphButton(icon: "xmark", side: ControlHeight.sm) { closeSearch() }
                        .appTooltip("Close search").accessibilityLabel("Close search")
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .transition(.fold)
            }
            if playback.noticesOpen, let notices = data.swarm.notices, !notices.isEmpty {
                VStack(alignment: .leading, spacing: Space.sm) {
                    SwarmNotices(notices: notices, faces: data.members.heads.mapValues(\.face),
                                 isWorking: { data.members.heads[$0]?.standing == .working },
                                 takeDown: { swarms?.takeDownNotice($0, in: data.swarm.id) })
                    Text("Notices stay visible to everyone without starting a turn.")
                        .font(Typography.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .overlay(alignment: .bottom) { Hairline() }
                .transition(.fold)
            }
            if let seat = data.seats.first(where: { $0.id == playback.member }) {
                HStack(spacing: Space.md) {
                    seat.head(ControlHeight.sm)
                    Text("@\(seat.id) on \(seat.agent.title)").lineLimit(1).font(Typography.detail)
                    Spacer(minLength: Space.xs)
                    InlineLink(title: "Details") {
                        playback.selection = nil
                        playback.panel = .inspect
                    }
                    GlyphButton(icon: "xmark", side: ControlHeight.sm) { playback.clear() }
                        .appTooltip("Show everyone").accessibilityLabel("Show everyone")
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .background(seat.tint.wash)
                .transition(.fold)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    if events.isEmpty {
                        let empty = playback.query.isBlank
                        PaneMessage(icon: empty ? "list.bullet" : "magnifyingglass",
                                    title: empty ? "No activity yet" : "No matches",
                                    detail: empty ? "Activity will appear here as the team works." :
                                        "Try a different name, post number or file.") {
                            InlineLink(title: "Show all activity") { playback.clear() }
                        }
                    } else {
                        LazyVStack(spacing: Space.xs) {
                            ForEach(events) { event in
                                row(event, selected: selected == event.id)
                                    .id(event.id)
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, Space.md)
                        .padding(.vertical, Space.sm)
                        .motion(Motion.control, value: playback.member)
                        .motion(Motion.control, value: playback.filter)
                        .motion(Motion.control, value: selected)
                    }
                }
                .accessibilityLabel("Swarm activity")
                .onChange(of: selected, initial: true) { _, id in
                    guard let id, events.contains(where: { $0.id == id }) else { return }
                    withAnimation(reduceMotion || playback.dragging ? nil : Motion.control) {
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: playback.member) { _, _ in
                    if let first = events.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.statusBand)
        .motion(Motion.reveal, value: playback.searching)
        .motion(Motion.reveal, value: playback.member)
        .motion(playback.noticesOpen ? Motion.reveal : Motion.leave, value: playback.noticesOpen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity")
    }

    private var header: some View {
        let scoped = data.log.events.prefix(data.index + 1).filter { event in
            playback.member.map(event.involves) ?? true
        }
        let count = scoped.count { $0.post != nil }
        let tabs = HeaderTabDeck(tabs: SwarmActivity.Filter.allCases.map { filter in
            let icon = filter == .all ? "list.bullet" : filter == .messages ? "envelope" : "terminal"
            return HeaderTab(label: filter.rawValue, icon: icon, selected: playback.filter == filter,
                             count: filter == .all ? nil : filter == .messages ? count : scoped.count - count) {
                playback.playing = false
                playback.filter = filter
                if let event = data.selection, filter != .all && (filter == .messages) != (event.post != nil) {
                    playback.selection = nil
                }
            }
        }, height: compact ? ControlHeight.xl : Theme.subHeaderHeight, scrollable: compact)
        let posts = data.log.events.prefix(data.index + 1).compactMap(\.post)
        return VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                Text("Activity").font(Typography.title).accessibilityAddTraits(.isHeader)
                if !compact { tabs }
                Spacer(minLength: Space.xs)
                if let notices = data.swarm.notices, !notices.isEmpty {
                    GlyphButton(icon: "pin.fill", active: playback.noticesOpen, tint: Theme.accent) {
                        playback.noticesOpen.toggle()
                    }
                        .appTooltip(playback.noticesOpen ? "Hide pinned notices" : "Show pinned notices")
                        .accessibilityLabel(counted(notices.count, "pinned notice"))
                        .accessibilityValue(playback.noticesOpen ? "Shown" : "Hidden")
                        .transition(.fadeIn)
                }
                GlyphButton(icon: "magnifyingglass", active: playback.searching) {
                    playback.playing = false
                    if playback.searching { closeSearch() } else { playback.searching = true }
                }
                .appTooltip("Search activity").accessibilityLabel("Search activity")
                CopyButton(size: Typography.Size.body) {
                    Swarm.transcript(of: posts)
                }
                .disabled(posts.isEmpty)
                .appTooltip("Copy board").accessibilityLabel("Copy board")
                .accessibilityIdentifier("swarm-board-copy")
            }
            .padding(.horizontal, Space.lg)
            .frame(height: compact ? ControlHeight.xl : Theme.subHeaderHeight)
            if compact { tabs.padding(.horizontal, Space.sm) }
            Hairline(Theme.border)
        }
    }

    private func closeSearch() {
        playback.query = ""
        playback.searching = false
    }

    // A post, and a request that waits on the person, are what a run turns on, so each
    // is a card in its owner's colour. Everything else is one quiet line between them.
    private func row(_ event: SwarmActivity.Event, selected: Bool) -> some View {
        let seat = data.seats.first { $0.id == event.from }
        let waiting = event.request != nil
        let weighted = waiting || event.post != nil
        let colour = waiting ? Theme.attention : seat?.colour ?? Theme.accent
        let wash = waiting ? Theme.attentionWash : seat?.tint.wash ?? Theme.field
        let edge = waiting ? Theme.attentionEdge : seat?.tint.edge ?? Theme.border
        let lit = playback.hovered == event.id
        let shape = RoundedRectangle(cornerRadius: Radius.control)
        return Button {
            inspect(event)
        } label: {
            Group {
                if compact {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.md) {
                            SwarmByline(event: event, seat: seat, quiet: !weighted)
                            Spacer(minLength: 0)
                            stamp(event)
                        }
                        HStack(spacing: Space.md) {
                            payload(event)
                            Spacer(minLength: 0)
                            mark(event)
                        }
                        .padding(.leading, ControlHeight.lg)
                    }
                } else {
                    HStack(spacing: Space.lg) {
                        stamp(event).frame(width: SwarmCanvasMetrics.stamp)
                        SwarmByline(event: event, seat: seat, quiet: !weighted)
                            .frame(width: SwarmCanvasMetrics.author, alignment: .leading)
                        payload(event)
                        Spacer(minLength: 0)
                        mark(event)
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, compact ? Space.md : 0)
            .frame(maxWidth: .infinity,
                   minHeight: weighted ? SwarmCanvasMetrics.postRow : SwarmCanvasMetrics.actionRow, alignment: .leading)
            .background(weighted || selected ? wash : .clear, in: shape)
            .overlay(alignment: .leading) {
                if weighted || selected {
                    colour.frame(width: SwarmMetrics.postRail).transition(.opacity)
                }
            }
            .clipShape(shape)
            .overlay {
                if weighted || selected {
                    shape.strokeBorder(selected || lit ? colour : edge,
                                       lineWidth: selected ? WeaveMetrics.route : SwarmMetrics.tieLine)
                }
            }
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
            .motion(Motion.hover, value: lit)
        }
        .buttonStyle(.plain)
        .focused($rowFocus, equals: event.id)
        .overlay(FocusRingStroke(focused: rowFocus == event.id))
        .hoverFill(active: !weighted && !selected)
        .onPointerHover { inside in
            if inside { playback.hovered = event.id } else if playback.hovered == event.id { playback.hovered = nil }
        }
        .accessibilityLabel(event.description)
        .accessibilityValue(event.date.formatted(date: .omitted, time: .standard))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("swarm-activity-\(event.id)")
    }

    private func stamp(_ event: SwarmActivity.Event) -> some View {
        Text(event.date, format: .dateTime.hour().minute().second())
            .font(Typography.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func payload(_ event: SwarmActivity.Event) -> some View {
        HStack(spacing: Space.sm) {
            if event.post == nil { Image(systemName: event.icon) }
            Text(event.label).lineLimit(compact ? 2 : 1).truncationMode(.tail)
            if let counts = event.counts { DiffPair(added: counts.added, removed: counts.removed) }
        }
        .font(Typography.detail)
        .foregroundStyle(event.request != nil ? Theme.attentionText : event.post == nil ? Color.secondary : Color.primary)
    }

    // What closes a row: a post's number on the board, or how an action or a request stands.
    @ViewBuilder private func mark(_ event: SwarmActivity.Event) -> some View {
        switch event.content {
        case .message(let post):
            Text("#\(post.number)").font(Typography.data).foregroundStyle(.secondary)
        case .request:
            MonoChip(text: "Waiting for you", tint: Theme.attentionText, mono: false).fixedSize()
        case .decision(let decision):
            MonoChip(text: decision.allowed ? "Allowed" : "Denied",
                     tint: decision.allowed ? Theme.dotOnText : Theme.deletion, mono: false).fixedSize()
        case .tool(let tool, _):
            if event.failed {
                Image(systemName: "xmark.circle").font(Typography.caption).foregroundStyle(Theme.deletion)
                    .accessibilityLabel("Failed")
            } else if tool.isRunning {
                if playback.live && data.members.heads[event.from]?.standing == .working {
                    PulsingDot(colour: Theme.accent, size: SwarmMetrics.stateDot).accessibilityLabel("Running")
                }
            } else {
                Image(systemName: "checkmark").font(Typography.caption).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        default:
            EmptyView()
        }
    }
}

struct SwarmByline: View {
    let event: SwarmActivity.Event
    let seat: SwarmCanvasSeat?
    // An action's author is said plainly, so a post's stands out beside it.
    var quiet = false
    var body: some View {
        HStack(spacing: Space.sm) {
            seat?.head(ControlHeight.sm)
            Text(seat?.name ?? event.from).font(quiet ? Typography.detail : Typography.label)
                .foregroundStyle(quiet ? Color.secondary : Color.primary)
            if event.isRoute {
                Image(systemName: "arrow.right").font(Typography.caption).foregroundStyle(.secondary)
                Text(event.to.joined(separator: ", ")).font(Typography.detail).foregroundStyle(.secondary)
            }
            if let kind = event.post?.kind {
                MonoChip(text: kind.title, tint: kind == .problem ? Theme.deletion : Theme.accent)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
