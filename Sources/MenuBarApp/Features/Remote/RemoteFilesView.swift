import AppKit
import SwiftUI
import StationCore

// The open session's folder on the other machine, as a tree beside the one file picked. It
// only reads: editing happens through the agent. Each folder is read when it is opened,
// and what is open is read again when a turn moves the session's line counts, rather
// than on a clock.
struct RemoteFilesView: View {
    let header: RemoteHeader

    @Environment(RemoteEngineLink.self) private var link
    @Environment(\.textScale) private var textScale
    @State private var expanded: Set<String> = []
    @State private var picked: String?
    @State private var picture: NSImage?

    private struct Row: Identifiable {
        let path: String
        let entry: RemoteFileEntry
        let depth: Int
        var id: String { path }
    }

    // What a turn moves when it changes files.
    private struct Mark: Equatable {
        let added: Int
        let removed: Int
        let isBusy: Bool
    }

    private var rows: [Row] {
        var rows: [Row] = []
        func add(_ folder: String, depth: Int) {
            for entry in link.folders[folder]?.entries ?? [] {
                let path = folder.isEmpty ? entry.name : folder + "/" + entry.name
                rows.append(Row(path: path, entry: entry, depth: depth))
                if entry.isDirectory, expanded.contains(path) { add(path, depth: depth + 1) }
            }
        }
        add("", depth: 0)
        return rows
    }

    var body: some View {
        ZStack {
            if let root = link.folders[""] {
                if let note = root.note {
                    PaneMessage(icon: "folder.badge.questionmark", title: "Cannot read this folder", detail: note) {
                        EmptyView()
                    }
                    .transition(.fadeIn)
                } else {
                    HStack(spacing: 0) {
                        tree
                            .frame(width: RemoteMetrics.listWidth)
                        Hairline(Theme.hairline, axis: .vertical)
                        filePane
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
        .motion(Motion.reveal, value: link.folders[""] == nil)
        .task { if link.folders[""] == nil { link.readFolder("") } }
        .onChange(of: Mark(added: header.added, removed: header.removed, isBusy: header.isBusy)) { _, _ in
            refresh()
        }
        .onChange(of: picked) { _, path in
            if let path { link.readFile(path) }
        }
        .task(id: link.file) { picture = await decodedPicture() }
    }

    private var tree: some View {
        let rows = rows
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    RemoteFileRow(entry: row.entry, depth: row.depth,
                                  isOpen: expanded.contains(row.path),
                                  isLoading: link.loadingFolders.contains(row.path),
                                  selected: picked == row.path) {
                        pick(row)
                    }
                    .transition(.fold)
                }
            }
            .padding(Space.md)
            .motion(Motion.reveal, value: rows.map(\.path))
        }
        .background(Theme.sidebar)
    }

    @ViewBuilder private var filePane: some View {
        ZStack {
            if let file = link.file, file.path == picked {
                VStack(spacing: 0) {
                    fileHeading(file)
                    Hairline()
                    fileBody(file)
                }
                .transition(.fadeIn)
            } else if link.readingFile != nil {
                LoopSpinner()
                    .transition(.fadeIn)
            } else {
                PaneMessage(icon: "doc", title: "Pick a file",
                            detail: "Files open here to read. The agent makes the edits.") {
                    EmptyView()
                }
                .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .motion(Motion.reveal, value: link.file?.path == picked)
    }

    private func fileHeading(_ file: RemoteFile) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: FileTree.symbol(forKind: (file.path as NSString).pathExtension.lowercased()))
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            Text(file.path)
                .font(Typography.data)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Space.md)
            if file.size > 0 {
                Text(file.size.formatted(.byteCount(style: .file)))
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(height: ControlHeight.lg)
        .background(Theme.card)
    }

    @ViewBuilder private func fileBody(_ file: RemoteFile) -> some View {
        if let text = file.text {
            CodeEditorView(documentID: file.path, text: .constant(text),
                           language: CodeLanguage(path: file.path), matches: [], currentMatch: nil,
                           isEditable: false, textScale: textScale)
                .accessibilityLabel("Read-only source")
        } else if file.image != nil, let picture {
            Image(nsImage: picture)
                .resizable()
                .scaledToFit()
                .padding(Space.pane)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(file.path)
        } else {
            PaneMessage(icon: "doc", title: "Nothing to show",
                        detail: file.note ?? "This file could not be shown.") {
                EmptyView()
            }
        }
    }

    private func pick(_ row: Row) {
        guard row.entry.isDirectory else {
            picked = row.path
            return
        }
        if expanded.contains(row.path) {
            expanded.remove(row.path)
        } else {
            expanded.insert(row.path)
            if link.folders[row.path] == nil { link.readFolder(row.path) }
        }
    }

    // Folders shut since they were read are left alone, so they are read again on opening.
    private func refresh() {
        link.readFolder("")
        for path in expanded where link.folders[path] != nil {
            link.readFolder(path)
        }
        if let picked { link.readFile(picked) }
    }

    private func decodedPicture() async -> NSImage? {
        guard let encoded = link.file?.image else { return nil }
        let data = await Task.detached { Data(base64Encoded: encoded) }.value
        return data.flatMap(NSImage.init(data:))
    }
}

private struct RemoteFileRow: View {
    let entry: RemoteFileEntry
    let depth: Int
    let isOpen: Bool
    let isLoading: Bool
    let selected: Bool
    let pick: () -> Void

    private var symbol: String {
        if entry.isLink { return "arrow.turn.down.right" }
        if entry.isDirectory { return isOpen ? "folder.fill" : "folder" }
        return FileTree.symbol(forKind: (entry.name as NSString).pathExtension.lowercased())
    }

    var body: some View {
        Button(action: pick) {
            HStack(spacing: Space.xs) {
                Image(systemName: "chevron.right")
                    .font(Typography.micro)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: Space.lg)
                    .opacity(entry.isDirectory ? 1 : 0)
                ZStack {
                    if isLoading {
                        LoopSpinner(size: Typography.Size.micro)
                    } else {
                        Image(systemName: symbol)
                            .font(Typography.caption)
                            .foregroundStyle(entry.isDirectory ? Theme.accent : .secondary)
                    }
                }
                .frame(width: Space.xl)
                Text(entry.name)
                    .font(Typography.detail.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Space.sm)
            .padding(.trailing, Space.md)
            .padding(.leading, CGFloat(depth) * Space.lg + Space.sm)
            .background(RoundedRectangle(cornerRadius: Radius.inset)
                .fill(selected ? Theme.field : .clear))
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
            .motion(Motion.control, value: isOpen)
        }
        .buttonStyle(.plain)
        .hoverFill(cornerRadius: Radius.inset, active: !selected)
        .motion(Motion.control, value: selected)
        .accessibilityLabel(entry.name)
        .accessibilityValue(entry.isDirectory ? (isOpen ? "Expanded" : "Collapsed") : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
