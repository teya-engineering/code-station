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
