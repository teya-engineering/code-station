import SwiftUI
import StationCore

// The run as a log, newest first. Every row is one line in the same columns: when it
// happened on the run's clock, whose it is, what it says and a number. A post keeps its
// author's colour and its number on the board, and everything else is a plain line. A
// picked row opens in place with the whole of what it stands for.
struct SwarmActivityList: View {
    let data: SwarmRunData
    let compact: Bool
    // The room the list keeps after its last row.
    var endRoom = Space.xl
    let inspect: (SwarmActivity.Event) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @FocusState private var searching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filters
    private var playback: SwarmPlayback { data.playback }
    private typealias Metrics = SwarmCanvasMetrics

    var body: some View {
        let events = data.visible
        let opened = data.opened?.id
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
                .padding(.bottom, Space.sm)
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
                        LazyVStack(spacing: Space.xxs) {
                            ForEach(events) { event in
                                row(event, open: opened == event.id)
                                    .id(event.id)
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, Space.lg)
                        .padding(.bottom, endRoom)
                        .motion(Motion.control, value: playback.filter)
                    }
                }
                .accessibilityLabel("Swarm activity")
                .onChange(of: opened, initial: true) { _, id in
                    guard let id, events.contains(where: { $0.id == id }) else { return }
                    withAnimation(reduceMotion || playback.dragging ? nil : Motion.control) {
                        proxy.scrollTo(id)
                    }
                }
                .onChange(of: playback.member) { _, member in
                    guard let member, let first = events.first(where: { $0.involves(member) }) else { return }
                    withAnimation(reduceMotion ? nil : Motion.control) { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.background)
        .motion(Motion.reveal, value: playback.searching)
        .motion(playback.noticesOpen ? Motion.reveal : Motion.leave, value: playback.noticesOpen)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity")
        .accessibilityIdentifier("swarm-activity")
    }

    private var header: some View {
        let shown = data.log.events.prefix(data.index + 1)
        let posts = shown.count { $0.post != nil }
        let pills = HStack(spacing: Space.xxs) {
            ForEach(SwarmActivity.Filter.allCases, id: \.self) { filter in
                ChoicePill(title: filter.rawValue, selected: playback.filter == filter, thumb: filters,
                           count: filter == .all ? (data.swarm.canHandBack ? shown.count : nil)
                               : filter == .messages ? posts : shown.count - posts,
                           height: ControlHeight.sm) {
                    playback.filter = filter
                    if let event = data.opened, filter != .all && (filter == .messages) != (event.post != nil) {
                        playback.selection = nil
                    }
                }
                .accessibilityIdentifier("swarm-filter-\(filter.rawValue)")
            }
        }
        .padding(Space.xxs)
        .fieldSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.md) {
                Text("Activity").font(Typography.title).accessibilityAddTraits(.isHeader)
                if !compact { pills }
                Spacer(minLength: Space.xs)
                if let seat = data.seats.first(where: { $0.id == playback.member }) {
                    HStack(spacing: Space.sm) {
                        seat.head(ControlHeight.xs)
                        RemovableChip(text: "Only \(seat.name)", size: Typography.Size.caption, tint: seat.tint.ink,
                                      removeLabel: "Show everyone") { playback.clear() }
                        InlineLink(title: "Details", size: Typography.Size.caption) {
                            playback.selection = nil
                            playback.panel = .inspect
                        }
                    }
                    .transition(.opacity)
                    .accessibilityIdentifier("swarm-only")
                }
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
                    if playback.searching { closeSearch() } else { playback.searching = true }
                }
                .appTooltip("Find in activity").accessibilityLabel("Find in activity")
            }
            .padding(.leading, Space.pane)
            .padding(.trailing, Space.lg)
            .frame(height: Theme.subHeaderHeight)
            if compact { pills.padding(.horizontal, Space.lg).padding(.bottom, Space.md) }
        }
        .motion(Motion.pop, value: playback.member)
    }

    private func closeSearch() {
        playback.query = ""
        playback.searching = false
    }

    // A post, and a request that waits on the person, are what a run turns on, so each
    // wears its owner's colour. Everything else is one quiet line between them.
    private func row(_ event: SwarmActivity.Event, open: Bool) -> some View {
        let seat = data.seats.first { $0.id == event.from }
        let waiting = event.request != nil
        let weighted = waiting || event.post != nil
        return OpeningRow(open: open,
                          wash: weighted ? (waiting ? Theme.attentionWash : seat?.tint.wash ?? Theme.field) : nil,
                          rail: weighted ? (waiting ? Theme.attention : seat?.colour ?? Theme.accent) : nil,
                          dimmed: playback.member.map { !event.involves($0) } ?? false,
                          fresh: playback.live && Date().timeIntervalSince(event.date) < SwarmBoard.fresh,
                          height: Metrics.row,
                          toggle: {
                              if open, data.swarm.host != nil, data.swarm.canHandBack {
                                  playback.toggle(event, in: data.log)
                              } else {
                                  inspect(event)
                              }
                          }) {
            Group {
                if compact {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.md) {
                            seat?.head(ControlHeight.xs)
                            who(event, seat: seat, quiet: !weighted)
                            Spacer(minLength: 0)
                            stamp(event)
                        }
                        HStack(spacing: Space.md) {
                            words(event, open: open)
                            Spacer(minLength: 0)
                            number(event)
                        }
                    }
                    .padding(.vertical, Space.md)
                } else {
                    HStack(spacing: Space.md) {
                        stamp(event).frame(width: Metrics.stamp, alignment: .leading)
                        Group {
                            if let seat { seat.head(ControlHeight.xs) } else { Color.clear }
                        }
                        .frame(width: ControlHeight.xs)
                        who(event, seat: seat, quiet: !weighted)
                            .frame(width: Metrics.author, alignment: .leading)
                        words(event, open: open)
                        Spacer(minLength: 0)
                        number(event)
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(event.description)
            .accessibilityHint(open ? "Closes the row" : "Opens the row in place")
        } detail: {
            SwarmEventDetail(data: data, event: event, inspect: inspect)
                .padding(.leading, compact ? Space.lg : Metrics.rowInset)
                .padding(.trailing, Space.lg)
                .padding(.bottom, Space.lg)
        }
        .onPointerHover { inside in
            if inside { playback.hovered = event.id } else if playback.hovered == event.id { playback.hovered = nil }
        }
        .accessibilityIdentifier("swarm-activity-\(event.id)")
    }

    // Rows read the run's clock, the same as the ruler over the weave.
    private func stamp(_ event: SwarmActivity.Event) -> some View {
        Text(data.log.elapsed(event.date))
            .font(Typography.data)
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .fixedSize()
    }

    private func who(_ event: SwarmActivity.Event, seat: SwarmCanvasSeat?, quiet: Bool) -> some View {
        let name = Text(seat?.name ?? event.from)
            .font(quiet ? Typography.detail : Typography.label)
            .foregroundStyle(quiet ? Theme.secondaryText : Color.primary)
        let to = event.post == nil ? Text(verbatim: "")
            : Text(" to \(event.to.joined(separator: ", "))").font(Typography.detail)
                .foregroundStyle(Theme.secondaryTextOnWash)
        return (name + to).lineLimit(1).truncationMode(.tail)
    }

    // What the row says. A post leads with what it is for, written out, so the kind
    // never rests on colour. An open post leaves its first line to the text under it.
    private func words(_ event: SwarmActivity.Event, open: Bool) -> some View {
        HStack(spacing: Space.sm) {
            if let post = event.post {
                if let kind = post.kind {
                    MonoChip(text: kind.title,
                             tint: kind == .problem ? Theme.warningText : kind == .signOff ? Theme.addition : nil,
                             mono: false)
                        .fixedSize()
                }
                Text(post.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                    .lineLimit(compact ? 2 : 1).truncationMode(.tail)
                    .opacity(open ? 0 : 1)
            } else {
                Image(systemName: event.icon).font(Typography.caption)
                Text(event.label).lineLimit(compact ? 2 : 1).truncationMode(.tail)
            }
        }
        .font(Typography.detail)
        .foregroundStyle(event.request != nil ? Theme.attentionText : event.post == nil ? Theme.secondaryText : Color.primary)
    }

    // What closes a row: a post's number on the board, what a change came to, how long
    // an action took, or how a request stands.
    @ViewBuilder private func number(_ event: SwarmActivity.Event) -> some View {
        switch event.content {
        case .message(let post):
            Text("#\(post.number)").font(Typography.data).foregroundStyle(.tertiary).fixedSize()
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
            } else if let counts = event.counts {
                DiffPair(added: counts.added, removed: counts.removed).fixedSize()
            } else if let duration = tool.duration {
                Text(SwarmActivity.span(duration)).font(Typography.data).monospacedDigit()
                    .foregroundStyle(.tertiary).fixedSize()
            }
        case .change:
            if let counts = event.counts {
                DiffPair(added: counts.added, removed: counts.removed).fixedSize()
            }
        case .start:
            EmptyView()
        }
    }
}
