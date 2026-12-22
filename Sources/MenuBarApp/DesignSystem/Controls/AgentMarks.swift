import SwiftUI
import StationCore

// How an agent's copy of a server is drawn wherever it shows: a filled dot in the
// agent's colour when it matches, an amber ring when it holds an older copy, a hollow
// ring when it holds none, and a faint dot when it cannot hold one at all. Each state also
// has a word, so the colour is never the only signal.
extension AgentCopy {
    var markWord: String {
        switch self {
        case .upToDate: "Up to date"
        case .outOfDate: "Holds an older copy"
        case .notAdded: "Not added"
        case .unsupported: "Can't hold this kind of server"
        case .unavailable: "Not installed"
        }
    }
}

private enum AgentMarkMetrics {
    static let dot = Space.md
    static let ring: CGFloat = 1.5
}

// One agent's mark.
struct AgentCopyMark: View {
    let kind: AgentKind
    let copy: AgentCopy
    var size: CGFloat = AgentMarkMetrics.dot

    var body: some View {
        ZStack {
            switch copy {
            case .upToDate:
                Circle().fill(kind.tint)
            case .outOfDate:
                Circle().strokeBorder(Theme.attention, lineWidth: AgentMarkMetrics.ring)
            case .notAdded:
                Circle().strokeBorder(Theme.dotOff, lineWidth: AgentMarkMetrics.ring)
            case .unsupported, .unavailable:
                Circle().fill(Theme.dotOff.opacity(0.35))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// The strip of marks on a server's row, one per agent, in a fixed order so the eye finds
// the same agent in the same place on every row. A mark whose state changes lands with
// `Motion.pop`.
struct AgentMarks: View {
    let copies: [(kind: AgentKind, copy: AgentCopy)]

    // The whole strip in words, for the tooltip and for VoiceOver.
    static func phrase(_ copies: [(kind: AgentKind, copy: AgentCopy)]) -> String {
        copies.map { "\($0.kind.title) \($0.copy.word.lowercased())" }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(copies, id: \.kind) { entry in
                AgentCopyMark(kind: entry.kind, copy: entry.copy)
                    .motion(Motion.pop, value: entry.copy)
            }
        }
        .appTooltip(Self.phrase(copies))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.phrase(copies))
    }
}

// What each mark means, laid out under a grid or a list that uses them.
struct AgentMarkLegend: View {
    private static let shown: [AgentCopy] = [.upToDate, .outOfDate, .notAdded, .unsupported]

    var body: some View {
        HStack(spacing: Space.xl) {
            ForEach(Self.shown, id: \.self) { copy in
                HStack(spacing: Space.sm) {
                    legendMark(copy)
                    Text(copy.markWord)
                        .font(Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // A filled mark in the legend speaks for every agent, so it takes the running green
    // rather than any one agent's colour.
    @ViewBuilder private func legendMark(_ copy: AgentCopy) -> some View {
        if copy == .upToDate {
            Circle().fill(Theme.dotOn).frame(width: AgentMarkMetrics.dot, height: AgentMarkMetrics.dot)
        } else {
            AgentCopyMark(kind: .claudeCode, copy: copy)
        }
    }
}

// One cell of a grid of servers by agent: the agent's copy as a small pill. It is a
// button when there is a step to take, such as Update or Add, and plain words when there
// is not.
struct CoverageCell: View {
    let copy: AgentCopy
    var busy = false
    // Why the copy is as it is, such as what differs or why it cannot be held.
    var reason: String? = nil
    var action: (() -> Void)? = nil

    @State private var hovering = false

    private var title: String {
        if busy { return "Updating" }
        switch copy {
        case .upToDate: return "Up to date"
        case .outOfDate: return "Update"
        case .notAdded: return "Add"
        case .unsupported: return "Not supported"
        case .unavailable: return "Not installed"
        }
    }

    private var icon: String? {
        switch copy {
        case .upToDate: "checkmark"
        case .outOfDate: "arrow.up"
        case .notAdded: "plus"
        case .unsupported, .unavailable: nil
        }
    }

    private var ink: Color {
        switch copy {
        case .upToDate: Theme.accent
        case .outOfDate: Theme.attentionText
        case .notAdded: Color.primary
        case .unsupported, .unavailable: Theme.secondaryText
        }
    }

    private var fill: Color {
        switch copy {
        case .upToDate: Theme.accent.opacity(0.10)
        case .outOfDate: Theme.attentionWash
        case .notAdded: Theme.card
        case .unsupported, .unavailable: .clear
        }
    }

    private var edge: Color {
        switch copy {
        case .outOfDate: Theme.attentionEdge
        case .notAdded: Theme.border
        default: .clear
        }
    }

    private var acts: Bool { action != nil && !busy }

    var body: some View {
        Group {
            if let action, acts {
                Button(action: action) { pill }
                    .buttonStyle(.plain)
                    .hoverLift(hovering)
                    .onPointerHover { hovering = $0 }
            } else {
                pill
            }
        }
        .appTooltip(reason ?? copy.markWord)
    }

    private var pill: some View {
        HStack(spacing: Space.xs) {
            if busy {
                LoopSpinner(colour: ink, size: Typography.Size.caption)
            } else if let icon {
                Image(systemName: icon).font(Typography.micro)
            }
            Text(title)
                .font(Typography.caption.weight(.medium))
                .lineLimit(1)
                .contentTransition(.interpolate)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, Space.md)
        .frame(height: ControlHeight.sm)
        .background(Capsule().fill(hovering && acts ? fill.opacity(0.7) : fill))
        .overlay(Capsule().strokeBorder(edge))
        .contentShape(Capsule())
        .fixedSize()
        .motion(Motion.control, value: copy)
        .motion(Motion.control, value: busy)
        .motion(Motion.hover, value: hovering)
    }
}
