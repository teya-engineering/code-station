import AppKit
import SwiftUI
import StationCore

// What decides when git is asked about the file in front again: another file, its blame
// switched on, a save, or anything else that may have moved the files on disk.
struct BlameRequest: Equatable {
    var path: String?
    var shown = false
    var editable = false
    var loadedAt: Date?
    var revision = 0
}

extension ExplorerView {
    static let blameSymbol = "person.text.rectangle"
    // Below this the header's action row has no room for one more button. The file
    // menu and the shortcut still turn blame on.
    static let blameButtonRoom: CGFloat = 320

    // Blame is for source read as text. The Markdown editor and the previews show a
    // file in another shape than its lines, so they go without.
    func canBlame(_ node: FileNode) -> Bool {
        !node.isDirectory && !node.supportsMarkdownPreview
    }

    func blameIsOn(_ node: FileNode) -> Bool {
        blame.isShown(node.path) && editor.selected?.path == node.path
    }

    var blameKeys: String? { keyBindings.keys(for: .toggleBlame)?.compactLabel }

    var blameRequest: BlameRequest {
        BlameRequest(path: editor.selected?.path,
                     shown: editor.selected.map { blame.isShown($0.path) } ?? false,
                     editable: editor.isEditable, loadedAt: editor.loadedAt, revision: tree.statusRevision)
    }

    // Every way in comes through here, so the button, the menus and the key all report
    // the same state.
    func toggleBlame(_ node: FileNode) {
        tooltips.hideAll()
        if blameIsOn(node) {
            blame.hide(node.path)
            blame.follow(editor.draft, of: node.path)
        } else {
            blame.show(node.path)
            if editor.selected?.path != node.path { requestSelect(node) }
        }
    }

    func toggleBlameOfOpenFile() -> Bool {
        guard let node = editor.selected, canBlame(node), editor.isEditable else { return false }
        toggleBlame(node)
        return true
    }

    func readBlame() async {
        guard let node = editor.selected, blame.isShown(node.path), editor.isEditable else {
            blame.follow("", of: nil)
            return
        }
        blame.follow(editor.draft, of: node.path)
        if let reason = await blame.read(node.url, draft: editor.draft) {
            showNote(reason, icon: "exclamationmark.triangle")
        }
    }

    // MARK: - The column

    func blameSource(_ source: CodeEditorView, _ node: FileNode) -> some View {
        var source = source
        source.blame = blame.column(for: node.path)
        source.blameJump = blameJump
        source.blameActions = BlameColumnActions(
            peek: { run, line, rect in peek(run, line: line, from: rect, in: node) },
            endPeek: { tooltips.hide(owner: blamePeek) },
            isPeeking: { tooltips.isShowing(owner: blamePeek) },
            menu: { run, point in _ = menus.show(columnMenu(run, in: node), at: point) })
        source.onGutterMenu = { point in _ = menus.show(columnMenu(nil, in: node), at: point) }
        return source.overlay(alignment: .topLeading) {
            if blame.isShown(node.path), blame.readingNoticed, blame.runs.isEmpty {
                BlameReadingPlaceholder().transition(.fadeIn)
            }
        }
    }

    private func columnMenu(_ run: BlameColumnModel.Run?, in node: FileNode) -> [MenuEntry] {
        var entries: [MenuEntry] = [.item(blameIsOn(node) ? "Hide blame" : "Show blame", detail: blameKeys) {
            toggleBlame(node)
        }]
        guard let run, case .commit = run.kind else { return entries }
        entries += [.separator, .item("Copy commit hash") {
            Pasteboard.copy(run.key)
            showNote("Copied \(run.key.prefix(7))", icon: "doc.on.doc")
        }]
        if let page = blame.commitPage(of: run.key, near: node.url) {
            entries.append(.item("Open commit on GitHub") { open(page) })
        }
        return entries
    }

    private func open(_ page: URL) {
        NSWorkspace.shared.open(page)
        showNote("Opened the commit in your browser", icon: "globe")
    }

    // MARK: - The card

    private func peek(_ run: BlameColumnModel.Run, line: Int, from rect: CGRect, in node: FileNode) {
        let subject: BlameCommitPeek.Subject
        switch run.kind {
        case .commit:
            guard let commit = blame.commit(run.key, in: node.path) else { return }
            subject = .commit(commit)
        case .uncommitted: subject = .uncommitted
        case .newFile: subject = .newFile
        }
        let places = CommitCard.Places(lineCount: blame.marks.count,
                                       runs: blame.runs.filter { $0.mark == .commit(run.key) }.map(\.lines),
                                       here: line)
        show(subject, scope: .file(places), near: node.url, from: rect, owner: blamePeek,
             asking: "lines \(run.lines.lowerBound + 1) to \(run.lines.upperBound) of `\(relativePath(node))`")
    }

    // One card for a line of the column and for a row of the tree, so a commit always
    // reads the same.
    private func show(_ subject: BlameCommitPeek.Subject, scope: CommitCard.Scope, near url: URL,
                      from rect: CGRect, owner: UUID, asking what: String) {
        tooltips.show(tooltip(subject, scope: scope, near: url, asking: what), from: rect, owner: owner)
    }

    private func tooltip(_ subject: BlameCommitPeek.Subject, scope: CommitCard.Scope, near url: URL,
                         asking what: String) -> Tooltip {
        var peek = BlameCommitPeek(blame: blame, subject: subject, scope: scope)
        if case .commit(let commit) = subject {
            blame.loadDetails(of: commit.hash, near: url)
            if let page = blame.commitPage(of: commit.hash, near: url) {
                peek.openRemote = { open(page) }
            }
            if let askAgent {
                peek.ask = {
                    tooltips.hideAll()
                    askAgent("Why did commit `\(commit.shortHash)` (\"\(commit.summary)\", by \(commit.author) on "
                             + "\(CommitAge.day(commit.date))) change \(what)? Read the commit and what led to it, "
                             + "then explain the reason in a few sentences.")
                    showNote("Sent to the chat", icon: "bubble.left")
                }
            }
            peek.jump = { line in
                tooltips.hideAll()
                let lines = blame.runs.first { $0.start == line }?.lines ?? line..<line + 1
                blameJump = BlameJump(lines: lines, token: (blameJump?.token ?? 0) + 1)
            }
        } else if let openChanges {
            peek.openChanges = {
                tooltips.hideAll()
                openChanges()
            }
        }
        return Tooltip(title: "", hanging: Tooltip.Hanging(
            width: BlameMetrics.card, edges: 0...CGFloat.greatestFiniteMagnitude,
            content: AnyView(peek), side: .beside, interactive: true))
    }

    // MARK: - A folder's rows

    func blameEntries(for row: ExplorerTreeRow) -> [MenuEntry] {
        let node = row.node
        if node.isDirectory {
            return [.separator, .item("Show last changes", checked: blame.showsLastChanges(in: node.path)) {
                toggleLastChanges(in: node)
            }]
        }
        guard canBlame(node), !node.isLink else { return [] }
        return [.separator, .item(blameIsOn(node) ? "Hide blame" : "Show blame", detail: blameKeys) {
            toggleBlame(node)
        }]
    }

    // A folder cannot be blamed, so it shows the last change to each thing inside it.
    func toggleLastChanges(in folder: FileNode) {
        tooltips.hideAll()
        let path = folder.path
        if blame.showsLastChanges(in: path) {
            withAnimation(reduceMotion ? nil : Motion.leave) { blame.hideLastChanges(in: path) }
            return
        }
        if !tree.expanded.contains(path) {
            tree.open(path, motion: reduceMotion ? nil : Motion.reveal)
        }
        Task {
            if tree.children[path] == nil { await tree.load(path) }
            let rows = ExplorerTreeRow.rows(in: path, children: tree.children, expanded: [])
                .prefix(Self.lastChangeRows).map(\.node.url)
            let statuses = git.statuses
            await blame.showLastChanges(in: path, rows: Array(rows)) { row in
                statuses.contains { $0.key.isInside(row) && ($0.value == .untracked || $0.value == .added) }
            }
        }
    }

    // Git is asked once for each row, so a folder with more rows than this marks only
    // its first ones.
    private static let lastChangeRows = 200

    @ViewBuilder func lastChangeMark(for node: FileNode) -> some View {
        if let change = blame.lastChange(of: node.path) {
            let turn = Double(min(blame.lastChangeTurn(of: node.path), BlameMetrics.turnLimit)) * Motion.stagger
            LastChangeMark(change: change)
                .appTooltip(delay: .seconds(BlameMetrics.rest)) {
                    switch change {
                    case .commit(let commit):
                        tooltip(.commit(commit), scope: .lastChange(node.name), near: node.url,
                                asking: "`\(relativePath(node))`")
                    case .new:
                        tooltip(.newFile, scope: .lastChange(node.name), near: node.url, asking: "")
                    }
                }
                // Moved and faded, not scaled: the mark carries a hint, which AppKit
                // cannot lay out under a scale.
                .transition(reduceMotion
                            ? .opacity.animation(Motion.reveal)
                            : .asymmetric(
                                insertion: .offset(x: Space.sm).combined(with: .opacity).animation(Motion.pop.delay(turn)),
                                removal: .opacity.animation(Motion.leave)))
        }
    }

    // The way out of a folder's last changes, on the folder's own row.
    @ViewBuilder func lastChangeSwitch(for node: FileNode) -> some View {
        if node.isDirectory, blame.showsLastChanges(in: node.path) {
            Button { toggleLastChanges(in: node) } label: {
                Image(systemName: "clock")
                    .font(Typography.micro)
                    .foregroundStyle(Theme.accent)
                    .frame(width: ControlHeight.xs, height: ControlHeight.xs)
                    .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.tag))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverLift(amount: Motion.smallLift)
            .accessibilityLabel("Hide last changes")
            .appTooltip("Hide last changes")
            .padding(.trailing, Space.sm)
            .transition(.opacity.animation(reduceMotion ? Motion.reveal : Motion.pop))
        }
    }

    func relativePath(_ node: FileNode) -> String {
        node.path.pathRelative(to: root) ?? node.path
    }
}

// The commit card with what the pane knows put into it. The body and the size of a
// commit are read after the card opens, so this watches for them and fills them in.
struct BlameCommitPeek: View {
    enum Subject {
        case commit(BlameCommit)
        case uncommitted
        case newFile
    }

    let blame: ExplorerBlame
    let subject: Subject
    let scope: CommitCard.Scope
    var openRemote: (() -> Void)?
    var ask: (() -> Void)?
    var jump: ((Int) -> Void)?
    var openChanges: (() -> Void)?

    var body: some View {
        CommitCard(subject: card, scope: scopeShown, openRemote: openRemote, ask: ask, jump: jump,
                   openChanges: openChanges)
    }

    private var card: CommitCard.Subject {
        switch subject {
        case .uncommitted: return .uncommitted
        case .newFile: return .newFile
        case .commit(let commit):
            let details = blame.details[commit.hash]
            return .commit(.init(author: commit.author, date: commit.date, subject: commit.summary,
                                 body: details?.body ?? "", hash: commit.hash, pullRequest: commit.pullRequest,
                                 added: details?.added ?? 0, removed: details?.removed ?? 0,
                                 files: details?.files ?? 0))
        }
    }

    // Lines with no commit have no places to list, and a new file has no last change.
    private var scopeShown: CommitCard.Scope? {
        if case .commit = subject { scope } else { nil }
    }
}

// What a tree row says about its last change: how long ago, and who.
struct LastChangeMark: View {
    let change: LastChange

    var body: some View {
        switch change {
        case .commit(let commit):
            let fresh = GitBlame.heatStep(of: commit.date) == 0
            HStack(spacing: Space.sm) {
                Text(CommitAge.short(since: commit.date))
                    .font(Typography.data.weight(fresh ? .semibold : .regular))
                    .foregroundStyle(fresh ? Theme.accent : Theme.secondaryText)
                    .frame(minWidth: BlameMetrics.age, alignment: .trailing)
                AuthorTile(name: commit.author, side: BlameMetrics.rowTile)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Last changed \(CommitAge.words(since: commit.date)) by \(commit.author)")
        case .new:
            Text("new").font(Typography.data).foregroundStyle(Theme.addition)
                .frame(minWidth: BlameMetrics.age, alignment: .trailing)
                .accessibilityLabel("Not committed yet")
        }
    }
}
