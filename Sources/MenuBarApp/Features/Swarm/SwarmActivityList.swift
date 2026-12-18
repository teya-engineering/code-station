import SwiftUI
import StationCore

struct SwarmActivityList: View {
    let data: SwarmRunData
    let compact: Bool
    let inline: Bool
    let inspect: (SwarmActivity.Event) -> Void

    @Namespace private var marker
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
                        LazyVStack(spacing: 0) {
                            ForEach(events) { event in
                                let open = selected == event.id
                                VStack(alignment: .leading, spacing: Space.sm) {
                                    row(event, selected: open)
                                    if inline && open && playback.selection != nil && event.request == nil {
                                        SwarmEventDetail(data: data, event: event, inspect: inspect)
                                            .padding([.horizontal, .bottom], Space.lg)
                                            .transition(.fold)
                                    }
                                    Hairline().padding(.horizontal, Space.lg)
                                }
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
            if inline, let request = data.log.events.first(where: { $0.request != nil }) {
                Hairline()
                HStack(spacing: Space.md) {
                    Image(systemName: "exclamationmark.shield").foregroundStyle(Theme.attentionText)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text("@\(request.from) needs you").font(Typography.label)
                        Text(request.label).lineLimit(2).font(Typography.detail)
                    }
                    Spacer(minLength: 0)
                    ActionButton(title: "Review", tone: .attentionOutlined) { inspect(request) }
                }
                .padding(Space.lg)
                .background(Theme.attentionWash)
                .transition(.fold)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.statusBand)
        .motion(Motion.reveal, value: playback.searching)
        .motion(Motion.reveal, value: playback.member)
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
                    GlyphButton(icon: "pin.fill", tint: Theme.accent) { playback.panel = .notices }
                        .appTooltip("Pinned notices").accessibilityLabel(counted(notices.count, "pinned notice"))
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

    private func row(_ event: SwarmActivity.Event, selected: Bool) -> some View {
        let seat = data.seats.first { $0.id == event.from }
        let colour = event.request == nil ? seat?.colour ?? Theme.accent : Theme.attention
        let fill = event.request == nil ? seat?.tint.wash ?? Theme.field : Theme.attentionWash
        return Button {
            if inline && selected && playback.selection == event.id {
                playback.selection = nil
            } else {
                inspect(event)
            }
        } label: {
            Group {
                if compact {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.md) {
                            SwarmByline(event: event, seat: seat)
                            Spacer(minLength: 0)
                            stamp(event)
                        }
                        payload(event).padding(.leading, ControlHeight.lg)
                    }
                } else {
                    HStack(spacing: Space.lg) {
                        stamp(event).frame(width: SwarmCanvasMetrics.stamp)
                        SwarmByline(event: event, seat: seat)
                            .frame(width: SwarmCanvasMetrics.author, alignment: .leading)
                        payload(event)
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, compact ? Space.md : Space.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? fill : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
            .overlay(alignment: .leading) {
                if selected {
                    Capsule().fill(colour).frame(width: Space.xxs)
                        .matchedGeometryEffect(id: "event", in: marker)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($rowFocus, equals: event.id)
        .overlay(FocusRingStroke(focused: rowFocus == event.id))
        .hoverFill()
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
            if case .tool(let tool, _) = event.content, tool.isError {
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.warningText)
            }
        }
        .font(Typography.detail)
        .foregroundStyle(event.request != nil ? Theme.attentionText : event.post == nil ? Color.secondary : Color.primary)
    }
}

struct SwarmByline: View {
    let event: SwarmActivity.Event
    let seat: SwarmCanvasSeat?
    var body: some View {
        HStack(spacing: Space.sm) {
            seat?.head(ControlHeight.sm)
            Text(seat?.name ?? event.from).font(Typography.label)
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
