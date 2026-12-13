import SwiftUI

struct SwarmChangesSection: View {
    let groups: [SwarmWorktreeChanges]
    let loading: Bool
    let verification: String
    let refresh: () -> Void
    @Environment(DialogPresenter.self) private var dialogs

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("Work across branches").font(Typography.title)
                Spacer(minLength: 0)
                GlyphButton(icon: "arrow.clockwise", action: refresh)
                    .disabled(loading).appTooltip("Refresh worktree changes").accessibilityLabel("Refresh worktree changes")
            }
            Text("Worker commits and local changes since their common ancestor with the coordinator.")
                .font(Typography.detail).foregroundStyle(.secondary)
            if loading {
                HStack(spacing: Space.md) {
                    LoopSpinner(size: ControlHeight.xs)
                    Text("Reading worktrees…").font(Typography.detail).foregroundStyle(.secondary)
                }
            }
            if !loading && groups.isEmpty {
                PaneMessage(icon: "arrow.triangle.branch", title: "No worker worktrees",
                            detail: "Worker branches appear here after the coordinator adds them. Removed worktrees are no longer available.") { EmptyView() }
            }
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: Space.md) {
                    FlowRow(spacing: Space.md) {
                        Text("@\(group.member)").font(Typography.label)
                        Text(group.pair.projectName).font(Typography.caption).foregroundStyle(.secondary)
                        Text(group.pair.branch).font(Typography.data).foregroundStyle(.secondary)
                    }
                    if let failure = group.failure {
                        Text(failure).font(Typography.detail).foregroundStyle(Theme.warningText)
                            .textSelection(.enabled)
                    } else if group.snapshot.files.isEmpty {
                        Text("No changes in this worktree.").font(Typography.detail).foregroundStyle(.secondary)
                    } else {
                        ForEach(group.snapshot.files) { file in
                            fileRow(file, in: group)
                        }
                    }
                }
                .padding(Space.card).cardSurface()
            }
            Hairline()
            Label(verification, systemImage: "checkmark.shield").font(Typography.label).foregroundStyle(.secondary)
            Text("Merges are carried out by the coordinator in its session. This view only inspects the work.")
                .font(Typography.detail).foregroundStyle(.secondary)
        }
        .padding(Space.card).cardSurface()
    }

    private func fileRow(_ file: GitChange, in group: SwarmWorktreeChanges) -> some View {
        Button {
            var dialog = Dialog.notice(file.fileName)
            dialog.content = AnyView(SwarmFileInspection(file: file, group: group))
            dialog.width = SwarmMetrics.inspectionWidth
            dialog.isModal = true
            dialog.fitsWindow = true
            dialogs.show(dialog)
        } label: {
            HStack(spacing: Space.md) {
                Image(systemName: "doc.text").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(file.fileName).font(Typography.label)
                    Text(file.path).font(Typography.data).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: Space.md)
                Text(file.kind.letter).font(Typography.data).foregroundStyle(.secondary)
                if let added = file.added, let removed = file.removed {
                    DiffPair(added: added, removed: removed)
                } else {
                    Text(file.isBinary ? "Binary" : "Uncounted").font(Typography.caption).foregroundStyle(.secondary)
                }
            }
            .padding(Space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverFill()
        .accessibilityLabel("\(group.member), \(file.path), \(file.kind.label). Inspect changes")
    }
}

private struct SwarmFileInspection: View {
    let file: GitChange
    let group: SwarmWorktreeChanges
    @Environment(\.textScale) private var scale
    @State private var diff: FileDiff?
    @State private var text: NSAttributedString?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text("\(group.member) / \(group.pair.projectName) / \(file.path)")
                .font(Typography.data).textSelection(.enabled)
            if let diff {
                if let images = diff.images { ImageDiffView(images: images) }
                if let note = diff.note { Text(note).font(Typography.detail).foregroundStyle(.secondary) }
                if let text {
                    DiffTextView(text: text)
                        .frame(height: ScrollCap.medium)
                }
                if diff.truncated {
                    Text("Showing an excerpt of \(diff.totalLines) diff lines.")
                        .font(Typography.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: Space.md) {
                    LoopSpinner(size: ControlHeight.xs)
                    Text("Reading changes…").font(Typography.detail)
                }
                .frame(height: ScrollCap.short)
            }
        }
        .task(id: scale) {
            let result = await GitInspector.diff(for: file, root: group.pair.worktree,
                                                base: group.snapshot.diffBase(for: file))
            let built = await DiffText.build(result.lines, scale: scale, numbered: true)
            guard !Task.isCancelled else { return }
            diff = result
            text = result.lines.isEmpty ? nil : built.text
        }
    }
}
