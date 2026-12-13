import SwiftUI

struct SwarmInspector: View {
    let swarm: Swarm
    let heads: [SwarmHeads.Head]
    @Binding var picked: String?
    let changes: [SwarmWorktreeChanges]
    let coordinatorChat: () -> Void
    let answered: (String) -> Void

    @Environment(SwarmStore.self) private var swarms: SwarmStore?
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let asking = heads.filter { !$0.member.removed && runner.question($0.member.sessionID) != nil }
        let selected = heads.first { $0.member.name == picked }
        VStack(alignment: .leading, spacing: Space.xxl) {
            if let requestHead = asking.first(where: { $0.member.name == picked }) ?? asking.first {
                SwarmPermissionSection(member: requestHead.member, face: requestHead.face, answered: answered)
                    .id(requestHead.member.name)
                    .transition(.popover(reduceMotion: reduceMotion))
                if asking.count > 1 {
                    Text("\(asking.count - 1) more waiting. Select a member or open Requests on the board.")
                        .font(Typography.caption).foregroundStyle(Theme.attentionText)
                }
            }
            if let selected {
                memberDetail(selected)
                    .id(selected.member.name)
                    .transition(.popover(reduceMotion: reduceMotion))
            }
            checkpoints
            if let total = swarm.mergedTotal, swarm.isFinished {
                VStack(alignment: .leading, spacing: Space.lg) {
                    Label("Mission finished", systemImage: "checkmark.circle").font(Typography.title)
                    Text("\(counted(swarm.team.count { $0.merged != nil }, "branch")) merged into the coordinator's checkout.")
                        .font(Typography.body)
                    DiffPair(added: total.added, removed: total.removed)
                    InlineLink(title: "Read the coordinator's report", icon: "text.bubble", action: coordinatorChat)
                }
                .padding(Space.card).cardSurface()
            }
            InlineLink(title: "Talk to the coordinator", icon: "text.bubble", action: coordinatorChat)
            Text("The coordinator keeps the whole picture. Continue the conversation in its session chat.")
                .font(Typography.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.reveal, value: picked)
        .motion(Motion.reveal, value: asking.map { $0.member.name })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent inspector and mission progress")
    }

    private func memberDetail(_ head: SwarmHeads.Head) -> some View {
        let member = head.member
        let overview = SwarmOverview(swarm: swarm)
        return VStack(alignment: .leading, spacing: Space.lg) {
            HStack {
                Text("Agent detail").font(Typography.title)
                Spacer(minLength: 0)
                GlyphButton(icon: "xmark", side: ControlHeight.sm) { picked = nil }
                    .accessibilityLabel("Clear selected agent").appTooltip("Clear selected agent")
            }
            HStack(spacing: Space.md) {
                BobbleHead(image: head.face.image, colour: head.face.colour, role: head.face.role,
                           standing: head.tileStanding, width: SwarmMetrics.cardHead)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(member.name).font(Typography.label)
                    Text("\(member.role.rawValue.capitalized) / \(member.agent.title)")
                        .font(Typography.caption).foregroundStyle(.secondary)
                    Text(head.standing.title).font(Typography.caption).foregroundStyle(head.stateInk)
                        .contentTransition(.opacity)
                }
            }
            if let brief = overview.brief(for: member) {
                Text(brief).font(Typography.detail).foregroundStyle(.secondary).lineLimit(5)
            }
            if let branch = member.role == .coordinator ? swarms?.baseBranch(of: swarm.id) : swarms?.branch(of: member) {
                Text(branch).font(Typography.data).foregroundStyle(.secondary)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            let files = changes.filter { $0.member == member.name }.flatMap { $0.snapshot.files }
            if !files.isEmpty {
                HStack {
                    Text(counted(files.count, "file")).font(Typography.caption)
                    DiffPair(added: files.compactMap(\.added).reduce(0, +), removed: files.compactMap(\.removed).reduce(0, +))
                }
            } else if let merged = member.merged {
                Label("Work merged", systemImage: "checkmark").font(Typography.caption).foregroundStyle(Theme.accent)
                DiffPair(added: merged.added, removed: merged.removed)
            }
            ActionButton(title: "Inspect current work", tone: .outlined, icon: "text.alignleft", fills: true) {
                var dialog = Dialog.notice("\(member.name) / current work")
                dialog.content = AnyView(SwarmWorkInspection(member: member, swarm: swarm, store: store))
                dialog.width = SwarmMetrics.inspectionWidth
                dialog.isModal = true
                dialog.fitsWindow = true
                dialogs.show(dialog)
            }
        }
        .padding(Space.card).cardSurface()
        .accessibilityIdentifier("swarm-inspector-\(member.name)")
    }

    private var checkpoints: some View {
        let overview = SwarmOverview(swarm: swarm)
        let working = heads.count { $0.member.role == .worker && $0.standing == .working }
        return VStack(alignment: .leading, spacing: Space.lg) {
            Text("The path to done").font(Typography.title)
            Hairline()
            checkpoint("Scope & assignments", reading: overview.assignments, icon: "list.bullet")
            checkpoint("Parallel implementation", reading: "\(working) working", icon: "hammer")
            checkpoint("Independent verification", reading: overview.verification, icon: "checkmark.shield")
            checkpoint("Merge & final check", reading: overview.merges, icon: "arrow.triangle.merge")
            Hairline()
            Text("The coordinator judges reports and merges worker branches. A sign-off records what the verifier said.")
                .font(Typography.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.card).cardSurface()
    }

    private func checkpoint(_ title: String, reading: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: Space.md) {
            Image(systemName: icon).font(Typography.body).foregroundStyle(Theme.accent)
                .frame(width: ControlHeight.xs)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(Typography.label)
                Text(reading).font(Typography.caption).foregroundStyle(.secondary).contentTransition(.opacity)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct SwarmPermissionSection: View {
    let member: Swarm.Member
    let face: SwarmFace
    var answered: (String) -> Void = { _ in }
    @Environment(ProjectStore.self) private var store
    @Environment(SessionRunner.self) private var runner
    @Environment(DialogPresenter.self) private var dialogs

    var body: some View {
        if !member.removed, let request = runner.question(member.sessionID) {
            VStack(alignment: .leading, spacing: Space.lg) {
                HStack(spacing: Space.md) {
                    BobbleHead(image: face.image, colour: face.colour, role: face.role,
                               standing: .needsYou, width: SwarmMetrics.postHead)
                    Text("\(member.name) needs you").font(Typography.label).foregroundStyle(Theme.attentionText)
                }
                let session = store.session(member.sessionID)
                PermissionCard(request: request, workingDirectories: session.map(store.workingDirectories(for:)) ?? [],
                               projectPath: session.flatMap { store.workingDirectory(for: $0) } ?? "",
                               allowTitle: "Allow once", denyTitle: "Skip", wrapsActions: true) { answer in
                    if answer == .deny {
                        var dialog = Dialog.confirm("Skip this request?",
                            message: "This command will not run. The worker keeps its changes and receives your decision.",
                            action: "Skip request", kind: .plain, cancel: "Keep waiting") {
                                respond(to: request, answer: answer)
                            }
                        dialog.isModal = true
                        dialogs.show(dialog)
                    } else {
                        respond(to: request, answer: answer)
                    }
                }
                .id(request.id)
            }
            .padding(Space.card)
            .surface(Theme.warningBackground, cornerRadius: Radius.card, border: Theme.attention)
            .accessibilityIdentifier("swarm-request-\(member.name)")
        }
    }

    private func respond(to request: PermissionRequest, answer: PermissionAnswer) {
        guard runner.question(member.sessionID)?.id == request.id else { return }
        runner.answer(request, with: answer, sessionID: member.sessionID)
        if answer.allows { answered(member.name) }
        AccessibilityNotification.Announcement(answer.allows
            ? "Answered \(member.name)'s request." : "Skipped \(member.name)'s request. Its changes are kept.").post()
    }
}

private struct SwarmWorkInspection: View {
    let member: Swarm.Member
    let swarm: Swarm
    let store: ProjectStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.lg) {
                if let brief = SwarmOverview(swarm: swarm).brief(for: member) {
                    Text("Assignment").font(Typography.title)
                    Text(brief).font(Typography.body).textSelection(.enabled)
                }
                let messages = store.messages(of: member.sessionID)
                    .filter { $0.role == .assistant && !$0.text.isEmpty }
                if let message = messages.last {
                    Text("Latest agent output").font(Typography.title)
                    Text(message.text).font(Typography.body).textSelection(.enabled)
                } else if let post = SwarmOverview(swarm: swarm).latest(from: member.name) {
                    Text("Latest board report #\(post.number)").font(Typography.title)
                    Text(post.text).font(Typography.body).textSelection(.enabled)
                } else {
                    Text(member.removed ? "This member's session is gone. Its board posts remain available."
                         : "No output yet. Reports appear when the member has something to share.")
                        .font(Typography.detail).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollCap(ScrollCap.tall)
    }
}
