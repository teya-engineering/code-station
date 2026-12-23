import SwiftUI

// The files and folders matching the `@word` being typed, listed above the composer the
// way the command menu is. The name leads, since that is what was typed, and the folder
// it sits in follows dimmed, cut from the front so the part nearest the file stays.
struct FileMentionMenu: View {
    let files: [FileMentionCandidate]
    let selected: Int
    let choose: (FileMentionCandidate) -> Void
    let highlight: (Int) -> Void

    // Past this the list scrolls, as the command menu's does, with the top of the next
    // row showing so the list reads as having more.
    private static let visibleRows = 5
    private let rowHeight = ControlHeight.lg + Space.xs

    var body: some View {
        Group {
            if files.count > Self.visibleRows {
                ScrollViewReader { proxy in
                    ScrollView {
                        rows
                    }
                    .frame(height: CGFloat(Self.visibleRows) * rowHeight + Space.md)
                    .onChange(of: selected) { _, index in
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
            } else {
                rows
            }
        }
        .surface(Theme.card, cornerRadius: Radius.card, border: Theme.border)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Files matching what you typed")
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                row(file, index: index)
                    .id(index)
            }
        }
        .padding(Space.xs)
    }

    private func row(_ file: FileMentionCandidate, index: Int) -> some View {
        let isSelected = index == selected
        return Button { choose(file) } label: {
            HStack(spacing: Space.md) {
                Image(systemName: file.isDirectory ? "folder" : "doc")
                    .font(Typography.detail)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.secondaryText)
                    .frame(width: ControlHeight.xs)
                Text(file.isDirectory ? file.name + "/" : file.name)
                    .font(Typography.code.weight(.semibold))
                    .foregroundStyle(isSelected ? Theme.accent : .primary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(file.folder)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Space.md)
            .frame(height: ControlHeight.lg)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(isSelected ? Theme.selectionWash : Color.clear))
            .motion(Motion.hover, value: isSelected)
            .contentShape(RoundedRectangle(cornerRadius: Radius.control))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.spoken(file))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onPointerHover { hovering in
            if hovering { highlight(index) }
        }
    }

    static func spoken(_ file: FileMentionCandidate) -> String {
        let kind = file.isDirectory ? "Folder" : "File"
        return file.folder.isEmpty ? "\(kind) \(file.name)" : "\(kind) \(file.name), in \(file.folder)"
    }
}
