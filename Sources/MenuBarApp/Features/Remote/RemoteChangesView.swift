import SwiftUI
import StationCore

// What the open session on the other machine has changed: its files beside the diff of the
// one picked, drawn the way the Changes tab draws a diff. Each read runs git over there,
// so the list is read when the page opens and again when a turn moves the session's
// line counts, rather than on a clock.
struct RemoteChangesView: View {
    let header: RemoteHeader

    @Environment(RemoteEngineLink.self) private var link
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picked: String?
    @State private var text: NSAttributedString?

    // What a turn moves when it changes files.
    private struct Mark: Equatable {
        let added: Int
        let removed: Int
        let isBusy: Bool
    }

    var body: some View {
        ZStack {
            if let changes = link.changes {
                if let note = changes.note {
                    PaneMessage(icon: "folder.badge.questionmark", title: "No changes to show", detail: note) {
                        EmptyView()
                    }
                    .transition(.fadeIn)
                } else if changes.files.isEmpty {
                    PaneMessage(icon: "checkmark.circle", title: "Nothing changed",
                                detail: "The session's folder matches its last commit.") {
                        EmptyView()
                    }
                    .transition(.fadeIn)
                } else {
                    HStack(spacing: 0) {
                        files(changes.files)
                            .frame(width: RemoteMetrics.listWidth)
                        Hairline(Theme.hairline, axis: .vertical)
                        diffPane
                    }
                    .transition(.fadeIn)
                }
            } else {
                LoopSpinner()
                    .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .motion(Motion.reveal, value: link.changes == nil)
        .task { link.readChanges() }
        .onChange(of: Mark(added: header.added, removed: header.removed, isBusy: header.isBusy)) { _, _ in
            link.readChanges()
        }
        .onChange(of: link.changes, initial: true) { _, changes in
            guard let files = changes?.files, !files.isEmpty else {
                picked = nil
                return
            }
            if let picked, files.contains(where: { $0.path == picked }) {
                // The file may have moved with the list, so its diff is read again.
                link.readDiff(picked)
            } else {
                picked = files.first?.path
            }
        }
        .onChange(of: picked) { _, path in
            if let path { link.readDiff(path) }
        }
        .task(id: link.diff) { await build() }
    }

    private func files(_ files: [RemoteChangedFile]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xxs) {
                ForEach(files, id: \.path) { file in
                    RemoteChangedFileRow(file: file, selected: picked == file.path) {
                        picked = file.path
                    }
                }
            }
            .padding(Space.md)
            .motion(Motion.reveal, value: files.map(\.path))
        }
        .background(Theme.sidebar)
    }

    @ViewBuilder private var diffPane: some View {
        ZStack {
            if let diff = link.diff, diff.path == picked, diff.lines.isEmpty {
                PaneMessage(icon: "doc.text", title: "No diff to show",
                            detail: diff.note ?? "This file has no lines to compare.") {
                    EmptyView()
                }
                .transition(.fadeIn)
            } else if let text {
                VStack(spacing: 0) {
                    DiffTextView(text: text)
                    if link.diff?.truncated == true {
                        Text("This diff is long, so only its start is shown.")
                            .font(Typography.caption)
                            .foregroundStyle(.secondary)
                            .padding(Space.md)
                            .frame(maxWidth: .infinity)
                            .background(Theme.card)
                    }
                }
                .transition(.fadeIn)
            } else if link.readingDiff != nil {
                LoopSpinner()
                    .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .motion(Motion.reveal, value: text == nil)
    }

    // The text is built away from the main thread, and the one on screen stays until the
    // next is ready, so moving between files never flashes an empty pane.
    private func build() async {
        guard let diff = link.diff, diff.path == picked else { return }
        guard !diff.lines.isEmpty else {
            text = nil
            return
        }
        let lines = diff.lines.enumerated().map { $1.line(id: $0) }
        let built = await DiffText.build(lines, language: CodeLanguage(path: diff.path),
                                         scale: settings.textSize.scale, numbered: true)
        guard !Task.isCancelled else { return }
        text = built.text
    }
}

private struct RemoteChangedFileRow: View {
    let file: RemoteChangedFile
    let selected: Bool
    let pick: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: Space.sm) {
                StatusChip(kind: GitStatusKind(letter: file.status))
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text((file.path as NSString).lastPathComponent)
                        .font(Typography.body.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                    let folder = (file.path as NSString).deletingLastPathComponent
                    if !folder.isEmpty {
                        Text(folder)
                            .font(Typography.data)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if let added = file.added, let removed = file.removed {
                    DiffPair(added: added, removed: removed)
                } else if file.isBinary {
                    MonoChip(text: "BIN")
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(selected ? Theme.field : .clear))
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
        }
        .buttonStyle(.plain)
        .hoverFill(active: !selected)
        .motion(Motion.control, value: selected)
        .accessibilityLabel("\(file.path), \(GitStatusKind(letter: file.status).label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension GitStatusKind {
    // The other machine names a file's state by the letter its Changes list shows.
    init(letter: String) {
        self = switch letter {
        case "A": .added
        case "D": .deleted
        case "R": .renamed
        case "U": .untracked
        case "!": .conflicted
        default: .modified
        }
    }
}
