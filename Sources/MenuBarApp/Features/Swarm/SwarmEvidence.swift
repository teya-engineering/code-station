import SwiftUI
import StationCore

enum SwarmEvidence {
    case brief, report, chat
    case member(SwarmCanvasSeat)
    case diff(root: String? = nil, file: String? = nil)

    var title: String {
        switch self {
        case .brief: "Swarm brief"
        case .report: "Coordinator report"
        case .chat: "Handover details"
        case .member(let seat): seat.role == .verifier ? "\(seat.name) review" : seat.name
        case .diff: "Changes"
        }
    }

    @MainActor func show(_ data: SwarmRunData, in dialogs: DialogPresenter, settings: AppSettings) {
        let wide = if case .diff = self { true } else { false }
        let reader = SwarmEvidenceReader(data: data, evidence: self).environment(settings)
        dialogs.show(Dialog(title: title, content: AnyView(reader), actions: [],
                            width: wide ? HandoverMetrics.diff : HandoverMetrics.reader,
                            isModal: true, framesItself: true, fitsWindow: true, hugsContent: !wide))
    }
}

private struct SwarmEvidenceReader: View {
    let data: SwarmRunData
    let evidence: SwarmEvidence

    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @Environment(AppSettings.self) private var settings
    @FocusState private var closeFocused: Bool
    @State private var note = TransientNote()
    @State private var copying = false

    private var swarm: Swarm { data.swarm }
    private var review: SwarmReview { data.playback.review }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: evidence.title) {
                GlyphButton(icon: "xmark") { dialogs.dismiss() }
                    .focused($closeFocused)
                    .overlay(FocusRingStroke(focused: closeFocused))
                    .appTooltip("Close").accessibilityLabel("Close")
            }
            .padding(.horizontal, Space.pane).headerBand(height: Theme.headerHeight)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    contents
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.pane)
            }
            SheetFooter(dismissTone: .green, dismiss: { dialogs.dismiss() }) {
                switch evidence {
                case .report:
                    if let report = swarm.report {
                        CopyButton("Copy report") { report.text }.controlFocusRing()
                    }
                case .diff:
                    InlineLink(title: copying ? "Copying…" : "Copy diff", icon: "doc.on.doc", action: copyDiff)
                        .controlFocusRing().disabled(copying || review.files.isEmpty)
                case .member:
                    if !review.files.isEmpty {
                        InlineLink(title: "View diff", icon: "plus.forwardslash.minus") {
                            SwarmEvidence.diff().show(data, in: dialogs, settings: settings)
                        }.controlFocusRing()
                    }
                case .brief:
                    if swarm.report != nil {
                        InlineLink(title: "Read report", icon: "doc.text") {
                            SwarmEvidence.report.show(data, in: dialogs, settings: settings)
                        }.controlFocusRing()
                    }
                case .chat:
                    if let text = swarm.handBackNote { CopyButton("Copy handover") { text }.controlFocusRing() }
                }
            }
        }
        .background(Theme.card)
        .focusBoundary(active: !menus.isOpen)
        .onAppear { closeFocused = true }
        .onDisappear { dialogs.restoreFocus() }
        .headerNote(note, top: Space.md, trailing: Space.pane)
    }

    @ViewBuilder private var contents: some View {
        switch evidence {
        case .brief:
            Text(swarm.label).font(Typography.title)
            Text(verbatim: swarm.task).scaledText(Typography.Size.body).textSelection(.enabled)
            Text(swarm.createdAt, format: .dateTime).font(Typography.detail).foregroundStyle(.secondary)
        case .report:
            if let report = swarm.report { SwarmReportBody(report: report) }
        case .chat:
            if let text = swarm.handBackNote {
                Text(verbatim: text).scaledText(Typography.Size.body).textSelection(.enabled)
            } else {
                Text(review.impact(of: swarm)).scaledText(Typography.Size.body)
                Text("Handing back queues the result for the agent’s next turn. It does not start a turn or push changes.")
                    .font(Typography.detail).foregroundStyle(.secondary)
                if let report = swarm.report { SwarmReportBody(report: report) }
            }
        case .member(let seat):
            HStack(spacing: Space.md) {
                seat.head(ControlHeight.lg)
                Text("\(seat.role.rawValue.capitalized) · \(seat.agent.title)").font(Typography.label)
                if let merge = swarm.member(named: seat.id)?.merged {
                    Text("Merged \(counted(merge.commits, "commit"))").font(Typography.detail)
                    DiffPair(added: merge.added, removed: merge.removed)
                }
            }
            let posts = swarm.posts.filter { $0.from == seat.id || $0.to.contains(seat.id) }
            ForEach(posts.reversed()) { post in
                VStack(alignment: .leading, spacing: Space.sm) {
                    HStack(spacing: Space.md) {
                        Text(post.kind?.title ?? "Post").font(Typography.label)
                        Text("@\(post.from)").font(Typography.detail)
                        Text(data.log.elapsed(post.date)).font(Typography.data).foregroundStyle(.secondary)
                    }
                    Text(verbatim: post.text).scaledText(Typography.Size.body).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if seat.role == .verifier, let findings = swarm.report?.findings?.nilIfBlank {
                Text("Coordinator findings").font(Typography.label)
                Text(verbatim: findings).scaledText(Typography.Size.body).textSelection(.enabled)
            }
        case .diff(let root, let selected):
            if review.loading {
                ChangesLoadingPlaceholder(title: "Reading changes…", rows: 2)
            } else if review.projects.isEmpty {
                Text(review.readFailure ?? "No committed file changes are available for this handover.")
                    .font(Typography.body)
            }
            ForEach(review.projects) { project in
                Text("\(project.range.project) · \(project.range.destination)").font(Typography.data).textSelection(.enabled)
                SwarmChangeSummary(project: project, note: ExternalNote { note.show($0, icon: $1) })
                if let message = project.note { Text(message).warningCard() }
                LazyVStack(spacing: Space.md) {
                    ForEach(project.files) { file in
                        SwarmDiffRow(range: project.range, file: file,
                                     open: selected == nil || (root == project.id && selected == file.id))
                    }
                }
            }
        }
    }

    private func copyDiff() {
        guard !copying, let tool = Git.tool() else { return }
        copying = true
        let ranges = review.projects.map(\.range)
        Task {
            defer { copying = false }
            let patch = await Git.offMain(lane: .interactive) { () -> String? in
                var result = ""
                for range in ranges {
                    let output = Git.run(tool, ["-C", range.root, "diff", "--no-color", "-M"] + Git.plainDiff
                                         + [range.base, range.tip, "--"])
                    guard output.ok, !output.truncated else { return nil }
                    result += output.text
                }
                return result
            }
            if let patch, Pasteboard.copy(patch) {
                note.show("Diff copied", icon: "checkmark")
            } else {
                note.show("Could not copy the full diff", icon: "exclamationmark.triangle")
            }
        }
    }
}

struct SwarmChangeSummary: View {
    let project: SwarmReview.Project
    let note: ExternalNote

    var body: some View {
        let range = project.range
        let hash = range.singleCommit ?? range.tip
        HStack(spacing: Space.md) {
            Button {
                if Pasteboard.copy(hash) { note("Commit hash copied", "checkmark") }
            } label: {
                HStack(spacing: Space.xs) {
                    Text(verbatim: String(hash.prefix(8))).font(Typography.data)
                    Image(systemName: "doc.on.doc").font(Typography.caption)
                }
                .padding(.horizontal, Space.sm)
                .frame(height: ControlHeight.sm)
                .fieldSurface(cornerRadius: Radius.inset)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverLift().controlFocusRing()
            .accessibilityLabel("Copy commit hash \(hash)").appTooltip("Copy commit hash")
            let commits = counted(range.singleCommit == nil ? range.commits : 1, "commit")
            Text(project.note == nil ? "\(commits), \(counted(project.files.count, "file"))" : commits)
                .font(Typography.detail).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if project.note == nil {
                DiffPair(added: project.files.compactMap(\.added).reduce(0, +),
                         removed: project.files.compactMap(\.removed).reduce(0, +), size: Typography.Size.detail)
            }
        }
    }
}

struct SwarmFileCounts: View {
    let file: GitChange

    var body: some View {
        if file.isBinary {
            Text("Binary").font(Typography.caption).foregroundStyle(.secondary)
        } else if let added = file.added, let removed = file.removed {
            DiffPair(added: added, removed: removed, size: Typography.Size.detail)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(added) added, \(removed) removed")
        }
    }
}

private struct SwarmDiffRow: View {
    let range: SwarmGit.ReviewRange
    let file: GitChange
    @State var open: Bool

    var body: some View {
        OpeningRow(open: open, wash: Theme.sunken, height: ControlHeight.xl, toggle: { open.toggle() }) {
            HStack(spacing: Space.md) {
                DisclosureChevron(expanded: open)
                Text(file.path).font(Typography.code).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                SwarmFileCounts(file: file)
            }
            .padding(.horizontal, Space.lg)
        } detail: {
            CommitFileDiff(root: range.root, hash: range.tip, parent: range.base, file: file)
        }
    }
}
