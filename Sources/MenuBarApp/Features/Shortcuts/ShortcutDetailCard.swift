import SwiftUI
import StationCore

// A saved shortcut as it reads on the Shortcuts page: what it is, what it runs or asks,
// where it can be used, and the one thing to do with it. Editing is a step away behind
// the pencil, so a look at a shortcut never risks changing it.
struct ShortcutDetailCard: View {
    let shortcut: Shortcut
    let scope: String
    let edit: () -> Void
    let remove: () -> Void

    @Environment(ShortcutStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    private var run: ShortcutRun { ShortcutRun(shortcut.id, in: shortcut.directory(projectPath: nil)) }
    private var active: Bool { store.state(run).isActive }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .center, spacing: Space.lg) {
                KindTile(kind: shortcut.kind, icon: shortcut.icon ?? shortcut.kind.icon,
                         side: ShortcutsMetrics.detailTile)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(shortcut.name.isBlank ? "New shortcut" : shortcut.name)
                        .font(Typography.display)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Text(shortcut.kind.title)
                        .font(Typography.detail)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: Space.md)
                GlyphButton(icon: "pencil", side: ControlHeight.md, action: edit)
                    .appTooltip("Edit")
                    .accessibilityLabel("Edit \(shortcut.name)")
                GlyphButton(icon: "ellipsis", side: ControlHeight.md)
                    .appMenu { menu }
                    .accessibilityLabel("More actions")
            }

            textBlock

            HStack(spacing: Space.md) {
                Label(scope, systemImage: "folder")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: Space.md)
                if shortcut.kind == .command {
                    ActionButton(title: active ? "Stop" : "Run command",
                                 tone: active ? .dangerOutlined : .green,
                                 icon: active ? "stop.fill" : "play.fill") {
                        if active { store.stop(run) } else { store.start(run) }
                    }
                    .disabled(shortcut.text.isBlank)
                    .accessibilityLabel(active ? "Stop command" : "Run command on this Mac")
                } else {
                    Text("Ask it from the shortcut button in any session.")
                        .font(Typography.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .motion(Motion.control, value: active)
        }
        .padding(Space.xl)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
        .accessibilityElement(children: .contain)
    }

    // A command reads on the terminal's dark ground, as it will run. A prompt reads on
    // paper, as it will be sent.
    @ViewBuilder private var textBlock: some View {
        let empty = shortcut.text.isBlank
        HStack(alignment: .top, spacing: Space.md) {
            if shortcut.kind == .command {
                Text(">_")
                    .font(Typography.code.weight(.semibold))
                    .foregroundStyle(Theme.attention)
                    .accessibilityHidden(true)
            }
            Text(empty ? (shortcut.kind == .command ? "No command yet" : "No prompt yet") : shortcut.text)
                .font(shortcut.kind == .command ? Typography.code : Typography.body)
                .foregroundStyle(shortcut.kind == .command ? Theme.terminalText : Color.primary)
                .opacity(empty ? 0.6 : 1)
                .lineLimit(8)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !empty {
                CopyButton { shortcut.text }
                    .accessibilityLabel(shortcut.kind == .command ? "Copy the command" : "Copy the prompt")
            }
        }
        .padding(Space.lg)
        .background(shortcut.kind == .command ? Theme.terminal : Theme.sunken,
                    in: RoundedRectangle(cornerRadius: Radius.control))
        // The terminal ground is dark in both appearances, so the copy glyph on it reads
        // as it would in the dark one.
        .environment(\.colorScheme, shortcut.kind == .command ? .dark : colorScheme)
    }

    private var menu: [MenuEntry] {
        [
            .item("Edit", icon: "pencil", action: edit),
            .item(shortcut.kind == .command ? "Copy command" : "Copy prompt", icon: "doc.on.doc") {
                Pasteboard.copy(shortcut.text)
            },
            .separator,
            .item("Remove shortcut…", kind: .destructive, icon: "trash", action: remove)
        ]
    }
}

// Where a shortcut sits in the order every session starts with. The first one is on the
// split button, so the card shows a copy of that button and says so.
struct ShortcutOrderCard: View {
    let shortcut: Shortcut
    let top: Shortcut?
    let index: Int
    let count: Int
    let move: (Int) -> Void

    @State private var previewing = false

    private var onButton: Shortcut? { previewing || index == 0 ? shortcut : top }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("Place in the order")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Space.md)
                Text("\(index + 1) of \(count)")
                    .font(Typography.detail)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(index)))
                    .motion(Motion.pop, value: index)
                GlyphButton(icon: "chevron.up", side: ControlHeight.sm) { move(index - 1) }
                    .disabled(index == 0)
                    .appTooltip("Move up")
                    .accessibilityLabel("Move up")
                GlyphButton(icon: "chevron.down", side: ControlHeight.sm) { move(index + 1) }
                    .disabled(index >= count - 1)
                    .appTooltip("Move down")
                    .accessibilityLabel("Move down")
            }
            HStack(spacing: Space.md) {
                if let onButton { ShortcutPlaceCard.ButtonCopy(shortcut: onButton) }
                Spacer(minLength: Space.md)
                ZStack(alignment: .trailing) {
                    if index == 0 {
                        Label("On the button", systemImage: "checkmark")
                            .font(Typography.caption.weight(.semibold))
                            .foregroundStyle(Theme.dotOnText)
                            .padding(.horizontal, Space.md)
                            .frame(height: ControlHeight.xs)
                            .background(Theme.accent.opacity(0.1), in: Capsule())
                            .transition(.fadeIn)
                    } else {
                        ActionButton(title: "Put on the button", tone: .outlined, height: ControlHeight.sm,
                                     size: Typography.Size.detail, icon: "capsule") {
                            previewing = false
                            move(0)
                        }
                        .onPointerHover { previewing = $0 }
                        .transition(.fadeIn)
                    }
                }
                .motion(Motion.reveal, value: index == 0)
            }
            .motion(Motion.control, value: onButton?.id)
            Text(previewing ? "The button, if you put this one on it."
                 : "The first shortcut appears on the button in every session.")
                .font(Typography.detail)
                .foregroundStyle(Theme.secondaryText)
                .contentTransition(.opacity)
                .motion(Motion.reveal, value: previewing)
        }
        .padding(Space.xl)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Place in the order")
        .accessibilityValue("Position \(index + 1) of \(count)" + (index == 0 ? ", on the button" : ""))
    }
}
