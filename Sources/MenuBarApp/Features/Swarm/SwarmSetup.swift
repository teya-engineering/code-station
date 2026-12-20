import AppKit
import SwiftUI
import StationCore

// The floor the band lies on: the swarm's colour mixed into the card, even from edge to
// edge. A band that has just opened floods it out from under the Swarm seat, and one
// that is put away drains it back there.
struct SwarmBandFloor: View {
    // Where along the top edge the flood starts.
    let seatX: CGFloat?
    let flooded: Bool

    var body: some View {
        GeometryReader { geometry in
            let centre = seatX ?? 0
            // Far enough to pass the corner furthest from the seat.
            let reach = hypot(max(centre, geometry.size.width - centre), geometry.size.height) + Space.xs
            ZStack {
                Theme.card
                // It drains back to the same place far quicker than it flooded out.
                Theme.swarmFloor
                    .clipShape(Flood(centre: centre, radius: flooded ? reach : 0))
                    .motion(flooded ? Motion.wash : Motion.drain, value: flooded)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Flood: Shape {
        let centre: CGFloat
        var radius: CGFloat

        var animatableData: CGFloat {
            get { radius }
            set { radius = newValue }
        }

        func path(in rect: CGRect) -> Path {
            Path(ellipseIn: CGRect(x: centre - radius, y: -radius, width: radius * 2, height: radius * 2))
        }
    }
}

// What marks a band as the swarm's own over everything on it: a rule along its top and a
// rail of the swarm's full colour down its leading edge, the way a post wears its author.
struct SwarmBandEdges: View {
    // False until the rail has drawn down, for a band that has just opened, and again
    // for one that is put away, whose rail pulls back up.
    var drawn = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            Hairline(Theme.swarmEdge)
            GeometryReader { geometry in
                Rectangle()
                    .fill(Theme.swarmRail)
                    .frame(width: SwarmMetrics.bandRail, height: drawn ? geometry.size.height : 0)
                    .motion(drawn ? Motion.draw : Motion.leave, value: drawn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// The square in an agent's own colour that leads its name.
struct AgentSquare: View {
    let colour: Color

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.tag - 1)
            .fill(colour)
            .frame(width: Space.md, height: Space.md)
    }
}

// A dropdown of the installed agents, led by a square in the agent's own colour.
struct AgentPickPill: View {
    let agent: AgentKind
    let installed: [AgentKind]
    let label: String
    let pick: (AgentKind) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.sm) {
            AgentSquare(colour: agent.tint)
            Text(agent.title)
                .font(Typography.label)
                .lineLimit(1)
            MenuChevron()
        }
        .padding(.leading, Space.md + Space.xxs)
        .padding(.trailing, Space.md)
        .frame(height: ControlHeight.md)
        .surface(hovering && isEnabled ? Theme.field : Theme.card, cornerRadius: Radius.control)
        .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        .opacity(isEnabled ? 1 : SwarmCanvasMetrics.muted)
        .hoverLift(hovering && isEnabled)
        .onPointerHover { hovering = $0 }
        .motion(Motion.hover, value: hovering)
        .motion(Motion.control, value: agent)
        .motion(Motion.control, value: isEnabled)
        .appMenu {
            installed.map { choice in
                .item(choice.title, iconTint: choice.tint, checked: choice == agent,
                      badge: choice.isBeta ? "BETA" : nil, detail: choice.vendor) {
                    pick(choice)
                }
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(agent.title)
    }
}

// Where a brief is written: the text, and at its foot the files that go with it and a
// line about what is written.
struct SwarmBriefField: View {
    let draft: SwarmDraft
    @Binding var focused: Bool
    let font: NSFont
    // Nil lets the field take all the height it is given.
    let height: CGFloat?
    // A line at the trailing end of the foot, such as how much has been written.
    var hint: String? = nil
    // The brief was refused, so the field and its hint wear the warning colour.
    var warns = false
    let start: () -> Void
    let edit: ((inout SwarmDraft) -> Void) -> Void
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextArea(text: Binding(get: { draft.task }, set: { text in
                             guard text != draft.task else { return }
                             edit {
                                 $0.task = text
                                 $0.refusal = nil
                             }
                         }),
                         isFocused: $focused,
                         isEnabled: true,
                         font: font,
                         onSubmit: start,
                         onOversizedPaste: { text in
                             if let attachment = Attachments.fromPastedText(text) { attach([attachment]) }
                         },
                         onRecallUp: nil, onRecallDown: nil,
                         highlightsKeyword: false,
                         onSuggestionKey: nil, onCommandKey: nil,
                         onDropFiles: { attach(Attachments.fromDrop($0)) },
                         onFileDragTargeted: { dropTargeted = $0 },
                         onPasteAttachments: { attach($0) },
                         readOnly: draft.drafting,
                         accessibilityLabel: "What should the team do?",
                         animatesKeyword: false,
                         onHeightChange: { _ in })
                    .frame(height: height)
                    .frame(maxHeight: height == nil ? .infinity : nil)
                if draft.task.isEmpty {
                    Text("Describe the task and how to check the result…")
                        .font(Typography.body)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
            }
            .padding(.vertical, Space.md)
            attachments
                .frame(height: ControlHeight.xl)
        }
        .padding(.leading, Space.lg)
        .padding(.trailing, Space.sm)
        .surface(dropTargeted ? RailTool.swarm.tint.wash : Theme.field, cornerRadius: Radius.control,
                 border: warns ? Theme.warningText : dropTargeted || focused ? RailTool.swarm.tint.edge : Theme.border)
        .motion(Motion.hover, value: dropTargeted)
        .motion(Motion.control, value: warns)
        .motion(Motion.hover, value: focused)
        .motion(Motion.reveal, value: draft.attachments.map(\.id))
        .dropDestination(for: URL.self) { urls, _ in
            attach(Attachments.fromDrop(urls))
            return true
        } isTargeted: { dropTargeted = $0 }
        .pasteAttachments(enabled: focused) { attach($0) }
    }

    // The paperclip that adds files leads the foot, the files follow it, and the hint
    // closes the row.
    private var attachments: some View {
        HStack(spacing: Space.sm) {
            GlyphButton(icon: "paperclip", side: ControlHeight.sm, action: chooseFiles)
                .appTooltip("Attach files")
                .accessibilityLabel("Attach files")
            if !draft.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(draft.attachments) { attachment in
                            AttachmentChip(url: attachment.url) {
                                edit { $0.attachments.removeAll { $0.id == attachment.id } }
                            }
                            .transition(.fold)
                        }
                    }
                }
                .transition(.fadeIn)
            }
            Spacer(minLength: 0)
            if let hint {
                Text(hint)
                    .font(Typography.caption)
                    .foregroundStyle(warns ? Theme.warningText : Theme.secondaryText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
                    .padding(.trailing, Space.sm)
                    .accessibilityIdentifier("swarm-brief-hint")
            }
        }
        .padding(.leading, -Space.sm)
        .disabled(draft.drafting)
    }

    // The file chooser belongs to the system, so it is the one native surface here.
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        attach(Attachments.fromDrop(panel.urls))
    }

    private func attach(_ found: [Attachment]) {
        guard !draft.drafting else { return }
        edit { draft in
            for item in found where !draft.attachments.contains(where: { $0.url == item.url }) {
                draft.attachments.append(item)
            }
        }
        focused = true
    }
}
