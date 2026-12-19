import AppKit
import SwiftUI

// How one swarm is doing, in the tone and few words shared by its stop on the rail, its
// line on the sidebar card and its marker in the chat, so the three never disagree.
struct SwarmStanding: Equatable {
    enum Tone: Equatable { case quiet, working, needsYou, finished }

    var words: String
    var tone: Tone

    var textColour: Color { tone == .needsYou ? Theme.attentionText : Theme.secondaryTextOnWash }
}

// The light and words of a swarm's standing. The light breathes while the team works.
struct SwarmStandingLabel: View {
    let standing: SwarmStanding
    var showsWords = true
    // The quieter grey for a line that lies on paper rather than on the swarm's wash.
    var onWash = true

    var body: some View {
        HStack(spacing: Space.xs) {
            Group {
                switch standing.tone {
                case .working: PulsingDot(size: SwarmMetrics.stateDot)
                case .needsYou: dot(Theme.attention)
                case .finished: dot(Theme.dotOn)
                case .quiet: dot(Theme.dotOff)
                }
            }
            .transition(.opacity)
            if showsWords {
                Text(standing.words)
                    .font(standing.tone == .needsYou ? Typography.caption.weight(.semibold) : Typography.caption)
                    .foregroundStyle(standing.tone == .needsYou ? Theme.attentionText
                                     : onWash ? Theme.secondaryTextOnWash : Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .transition(.fadeIn)
            }
        }
        .fixedSize()
        .motion(Motion.control, value: standing)
    }

    private func dot(_ colour: Color) -> some View {
        Circle().fill(colour).frame(width: SwarmMetrics.stateDot, height: SwarmMetrics.stateDot)
    }
}

// One swarm's place on the rail.
struct SwarmStop: Identifiable, Equatable {
    let id: UUID
    var name: String
    var standing: SwarmStanding
}

// The rail under a session's tabs once it leads a swarm: Chat first, then a stop for each
// swarm, then New swarm. A plate slides to the stop that is open. With more stops than
// fit, the ones not open drop their words, then shorten their names. The far end holds
// the open swarm's tools, and is empty while Chat is open. The tools give way before the
// stops do: they step down through their sizes first.
struct SwarmRail<Actions: View>: View {
    let stops: [SwarmStop]
    // The open stop, or nil for Chat.
    let selected: UUID?
    // Why another swarm cannot be started, shown in place of the button's hint.
    var addBlocked: String? = nil
    let select: (UUID?) -> Void
    let add: () -> Void
    // The tools of the open swarm, at the size the rail has room for. They belong to
    // that swarm alone, so the rail leaves them out while Chat is open.
    @ViewBuilder let actions: (RailToolSize) -> Actions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var plates
    @State private var drawn = false
    // Which of `fits` is on show. Nil until the rail has been measured once.
    @State private var fit: Int?

    // From roomiest to tightest. The last one names only the open stop and lets that name
    // shrink, so it fits whatever the width.
    private enum Density: Int, CaseIterable { case full, tight, tighter, marks }

    // One way of laying the rail out. The first that fits is drawn.
    private struct Fit: Hashable {
        let density: Density
        let tools: RailToolSize
    }

    // Every size of the tools is tried with the stops at their roomiest. Only once the
    // tools are down to their smallest do the stops start to give way.
    private static var fits: [Fit] {
        RailToolSize.allCases.map { Fit(density: .full, tools: $0) }
            + Density.allCases.dropFirst().map { Fit(density: $0, tools: .menu) }
    }

    var body: some View {
        // The row on show is one view that changes with the layout picked, so a group
        // of tools that gives way folds out and the rest slide up, where swapping one
        // whole row for another would cut.
        // The measured rows size the rail and the row on show is laid over them, so it
        // never holds the rail wider than the room there is.
        measure
            .overlay(alignment: .leading) {
                line(Self.fits[fit ?? 0], plateID: 0)
                    .opacity(fit == nil ? 0 : 1)
            }
        .motion(selected == nil ? Motion.leave : Motion.reveal, value: selected == nil)
        .padding(.leading, Space.xl)
        .padding(.trailing, Space.lg)
        .frame(height: SwarmMetrics.rail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.swarmFloor)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.swarmRail)
                .frame(width: SwarmMetrics.bandRail)
                .frame(maxHeight: drawn ? .infinity : 0, alignment: .top)
                .motion(Motion.draw, value: drawn)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) { Hairline(Theme.swarmEdge) }
        .onAppear { drawn = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            step(press.key == .leftArrow ? -1 : 1)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "[]")) { press in
            step(press.characters == "[" ? -1 : 1)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swarms")
        .accessibilityIdentifier("swarm-rail")
    }

    // Every layout laid out out of sight, to find the first that fits. Each stands in for
    // the row on show, so it takes no click, focus or voice of its own.
    private var measure: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(Self.fits.enumerated()), id: \.element) { index, candidate in
                line(candidate, plateID: index + 1)
                    .onAppear { take(index) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hidden()
        .disabled(true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // The first layout is simply taken. After that the row gives way faster than it
    // comes back, as anything put away does.
    private func take(_ index: Int) {
        guard index != fit else { return }
        guard let from = fit, !reduceMotion else {
            fit = index
            return
        }
        withAnimation(index > from ? Motion.leave : Motion.reveal) { fit = index }
    }

    private func line(_ fit: Fit, plateID: Int) -> some View {
        HStack(spacing: Space.md) {
            row(fit.density, plateID: plateID)
            Spacer(minLength: 0)
            if selected != nil {
                HStack(spacing: Space.sm) {
                    actions(fit.tools)
                }
                .railWash()
                // Among the tools the arrows walk the tools, not the stops.
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                    guard let window = NSApp.keyWindow else { return .ignored }
                    if press.key == .leftArrow { window.selectPreviousKeyView(nil) }
                    else { window.selectNextKeyView(nil) }
                    return .handled
                }
                .transition(.fold)
            }
        }
    }

    private func row(_ density: Density, plateID: Int) -> some View {
        HStack(spacing: Space.xs) {
            SwarmRailStop(name: "Chat", icon: "bubble.left.fill", standing: nil, selected: selected == nil,
                          showsName: density != .marks || selected == nil, showsWords: true, nameLimit: nil,
                          shrinks: false, plate: plates, plateID: plateID) { select(nil) }
                .accessibilityIdentifier("swarm-stop-chat")
            ForEach(stops) { stop in
                let open = stop.id == selected
                SwarmRailStop(name: stop.name, icon: nil, standing: stop.standing, selected: open,
                              showsName: density != .marks || open,
                              showsWords: density == .full || (open && density != .marks),
                              nameLimit: density == .marks || (density == .tighter && !open)
                                  ? SwarmMetrics.stopNameTight : SwarmMetrics.stopName,
                              shrinks: density == .marks,
                              plate: plates, plateID: plateID) { select(stop.id) }
                    .accessibilityIdentifier("swarm-stop-\(stop.name)")
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: Space.xs)))
            }
            Group {
                if density == .marks {
                    GlyphButton(icon: "plus", side: ControlHeight.sm, action: add)
                        .accessibilityLabel("New swarm")
                } else {
                    InlineLink(title: "New swarm", tint: RailTool.swarm.tint.ink, icon: "plus", action: add)
                }
            }
                .disabled(addBlocked != nil)
                .opacity(addBlocked == nil ? 1 : 0.45)
                .appTooltip(addBlocked ?? "Start another swarm in this session")
                .accessibilityIdentifier("swarm-rail-new")
                .padding(.leading, Space.xs)
        }
        .motion(Motion.pop, value: stops.map(\.id))
    }

    private func step(_ by: Int) {
        let order: [UUID?] = [nil] + stops.map { Optional($0.id) }
        guard order.count > 1, let current = order.firstIndex(of: selected) else { return }
        select(order[((current + by) % order.count + order.count) % order.count])
    }
}

extension SwarmRail where Actions == EmptyView {
    init(stops: [SwarmStop], selected: UUID?, addBlocked: String? = nil, select: @escaping (UUID?) -> Void,
         add: @escaping () -> Void) {
        self.init(stops: stops, selected: selected, addBlocked: addBlocked, select: select, add: add) { _ in
            EmptyView()
        }
    }
}

// One stop on the rail: Chat, or a swarm with its mark, name and standing.
private struct SwarmRailStop: View {
    let name: String
    let icon: String?
    let standing: SwarmStanding?
    let selected: Bool
    let showsName: Bool
    let showsWords: Bool
    let nameLimit: CGFloat?
    // Whether the name gives way when the rail has no room left.
    let shrinks: Bool
    let plate: Namespace.ID
    let plateID: Int
    let choose: () -> Void

    @State private var hovering = false
    @State private var asks = 0

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Space.sm) {
                if let icon {
                    Image(systemName: icon).font(Typography.caption).foregroundStyle(Theme.accent)
                } else {
                    SwarmMark(colour: RailTool.swarm.mark, side: SwarmMetrics.crewMark - Space.xxs)
                }
                if showsName {
                    Text(name)
                        .font(Typography.label)
                        .foregroundStyle(selected ? Color.primary : Theme.secondaryTextOnWash)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // A name takes its own width up to the limit, and no more.
                        .frame(maxWidth: nameLimit)
                        .fixedSize(horizontal: !shrinks, vertical: false)
                }
                if let standing {
                    if showsWords {
                        Rectangle().fill(Theme.border).frame(width: 1, height: Space.lg)
                            .transition(.opacity)
                    }
                    SwarmStandingLabel(standing: standing, showsWords: showsWords)
                }
            }
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.lg)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Radius.control)
                        .fill(Theme.card)
                        .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Theme.border))
                        .elevation(.raised)
                        .matchedGeometryEffect(id: plateID, in: plate)
                } else if hovering {
                    RoundedRectangle(cornerRadius: Radius.control).fill(Theme.swarmStrip)
                }
            }
            .landingRings(asks > 0 ? asks : nil, colour: Theme.attention, cornerRadius: Radius.control, reach: 1.15)
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
            .motion(Motion.control, value: showsWords)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .hoverLift(hovering && !selected)
        .onPointerHover { hovering = $0 }
        .onChange(of: standing?.tone) { _, tone in
            if tone == .needsYou { asks += 1 }
        }
        .appTooltip(standing.map { "\(name). \($0.words)" })
        .accessibilityLabel(standing.map { "\(name), \($0.words)" } ?? name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Where a swarm left the chat of the session that owns it: one line that stays where the
// swarm was started and shows how it is doing now. It opens the swarm's room. A swarm
// that has been ended leaves its name, dimmed.
struct SwarmMarker: View {
    let name: String
    let started: Date
    // Nil once the swarm has been ended.
    let standing: SwarmStanding?
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var live: Bool { standing != nil }
    private var time: String { started.formatted(date: .omitted, time: .shortened) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.md) {
                rule.frame(width: Space.lg)
                SwarmMark(colour: RailTool.swarm.mark, side: SwarmMetrics.crewMark)
                    .opacity(live ? 1 : 0.5)
                Text(name).font(Typography.label).lineLimit(1)
                    .foregroundStyle(live ? Color.primary : Color.secondary)
                Text(live ? "started \(time)" : "ended").font(Typography.caption).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                if let standing {
                    SwarmStandingLabel(standing: standing, onWash: false)
                }
                rule
                if live {
                    Text("Open").font(Typography.label).foregroundStyle(Theme.accent)
                        .opacity(hovering || focused ? 1 : 0)
                        .offset(x: hovering || focused || reduceMotion ? 0 : -Space.xs)
                }
            }
            .padding(.trailing, Space.sm)
            .frame(height: ControlHeight.xl)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .motion(Motion.hover, value: hovering || focused)
        }
        .buttonStyle(.plain)
        .disabled(!live)
        .focused($focused)
        .hoverFill(active: live)
        .onPointerHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(standing.map { "Swarm \(name), started \(time), \($0.words)" } ?? "Swarm \(name), ended")
        .accessibilityHint(live ? "Opens the swarm" : "")
        .accessibilityIdentifier("swarm-marker-\(name)")
    }

    private var rule: some View {
        Rectangle().fill(Theme.swarmEdge).frame(height: 1)
    }
}

// The row at the foot of a sidebar card for the swarms it has no line for. It turns to
// the attention colour while one of them waits on the person.
struct SwarmMoreRow: View {
    let count: Int
    let asking: Bool
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.md) {
                Image(systemName: "chevron.right")
                    .font(Typography.micro)
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(open ? "Show fewer" : "\(count) more \(count == 1 ? "swarm" : "swarms")")
                    .font(Typography.caption)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
                if asking, !open {
                    SwarmStandingLabel(standing: SwarmStanding(words: "needs you", tone: .needsYou), onWash: false)
                        .transition(.fadeIn)
                }
            }
            .foregroundStyle(asking && !open ? Theme.attentionText : Theme.secondaryText)
            .padding(.horizontal, Space.md + Space.xxs)
            .frame(height: SwarmMetrics.crewStrip)
            .contentShape(Rectangle())
            .motion(Motion.control, value: open)
            .motion(Motion.pop, value: asking)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: 0)
        .accessibilityLabel(open ? "Show fewer swarms"
                            : "\(count) more \(count == 1 ? "swarm" : "swarms")\(asking ? ", one needs you" : "")")
        .accessibilityIdentifier("sidebar-swarm-more")
    }
}
