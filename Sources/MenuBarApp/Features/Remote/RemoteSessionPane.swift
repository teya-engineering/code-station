import SwiftUI
import StationCore

// The open session on the other machine: its header, its conversation as the feed sends it,
// the question it is waiting on, and a field to write the next prompt. What is sent here
// runs there, so the page only ever shows what the other machine says back.
struct RemoteSessionPane: View {
    @Environment(RemoteEngineLink.self) private var link
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = TransientNote(duration: .seconds(4))

    var body: some View {
        ZStack {
            if let session = link.session {
                RemoteConversation(session: session)
                    .id(session.sessionID)
                    .transition(.headerPage(reduceMotion: reduceMotion))
            } else if link.opening != nil {
                LoopSpinner()
                    .transition(.fadeIn)
            } else {
                PaneMessage(icon: "bubble.left.and.bubble.right", title: "Pick a session",
                            detail: "Its conversation opens here. What you send runs on the other machine.") {
                    EmptyView()
                }
                .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .motion(Motion.reveal, value: link.session?.sessionID)
        .motion(Motion.reveal, value: link.opening)
        .headerNote(note, alignment: .top, top: Space.lg)
        .onChange(of: link.refusal) { _, refusal in
            if let refusal { note.show(refusal.message, icon: "exclamationmark.triangle") }
        }
    }
}

private struct RemoteConversation: View {
    let session: RemoteSessionMirror

    @Environment(RemoteEngineLink.self) private var link
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = ""
    @State private var page = Page.conversation
    @Namespace private var pageThumb

    private enum Page { case conversation, changes, files, terminal }

    private var header: RemoteHeader { session.header }

    var body: some View {
        VStack(spacing: 0) {
            heading
            ZStack {
                switch page {
                case .conversation:
                    conversation
                        .transition(.headerPage(reduceMotion: reduceMotion))
                case .changes:
                    RemoteChangesView(header: header)
                        .transition(.headerPage(reduceMotion: reduceMotion))
                case .files:
                    RemoteFilesView(header: header)
                        .transition(.headerPage(reduceMotion: reduceMotion))
                case .terminal:
                    RemoteTerminalView()
                        .transition(.headerPage(reduceMotion: reduceMotion))
                }
            }
            .motion(Motion.reveal, value: page)
        }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if header.hasEarlierMessages {
                        Text("Earlier messages stay on the other machine.")
                            .font(Typography.caption)
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(session.messages, id: \.id) { message in
                        RemoteMessageView(message: message, textScale: settings.textSize.scale)
                            .transition(.fadeIn)
                    }
                    if let permission = session.permission {
                        RemotePermissionCard(permission: permission)
                            .id(permission.id)
                            .transition(.popover(reduceMotion: reduceMotion))
                    }
                }
                .frame(maxWidth: RemoteMetrics.readingWidth, alignment: .leading)
                .padding(Space.pane)
                .frame(maxWidth: .infinity)
                .motion(Motion.reveal, value: session.order)
                .motion(Motion.reveal, value: session.permission?.id)
            }
            .defaultScrollAnchor(.bottom)
            Hairline()
            composer
        }
    }

    private var heading: some View {
        HStack(spacing: Space.lg) {
            facts
            Spacer(minLength: 0)
            HStack(spacing: Space.xs) {
                ChoicePill(title: "Conversation", selected: page == .conversation, thumb: pageThumb,
                           height: ControlHeight.sm) {
                    page = .conversation
                }
                ChoicePill(title: "Changes", selected: page == .changes, thumb: pageThumb,
                           count: link.changes?.files.count, height: ControlHeight.sm) {
                    page = .changes
                }
                ChoicePill(title: "Files", selected: page == .files, thumb: pageThumb,
                           height: ControlHeight.sm) {
                    page = .files
                }
                ChoicePill(title: "Terminal", selected: page == .terminal, thumb: pageThumb,
                           height: ControlHeight.sm) {
                    page = .terminal
                }
            }
            .padding(Space.xxs)
            .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.field))
            .motion(Motion.control, value: page)
        }
        .padding(.horizontal, Space.pane)
        .headerBand(height: Theme.subHeaderHeight)
    }

    private var facts: some View {
        let tone = SessionTone(remoteWord: header.state)
        return VStack(alignment: .leading, spacing: Space.xxs) {
            Text(header.title)
                .font(Typography.title)
                .lineLimit(1)
            HStack(spacing: Space.sm) {
                StateLight(tone: tone)
                StatusCaps(text: tone.word, tint: tone.wordColour)
                    .contentTransition(.opacity)
                StatusDot()
                StatusValue(text: header.agent)
                if let branch = header.branch {
                    StatusDot()
                    StatusValue(text: branch, truncation: .middle)
                }
                if header.added > 0 || header.removed > 0 {
                    StatusRule()
                    DiffPair(added: header.added, removed: header.removed)
                }
                if header.queuedPrompts > 0 {
                    StatusRule()
                    StatusValue(text: header.queuedPrompts == 1 ? "1 queued" : "\(header.queuedPrompts) queued")
                        .contentTransition(.numericText())
                }
            }
            .motion(Motion.control, value: header.state)
            if let failure = header.failure {
                Text(failure)
                    .font(Typography.detail)
                    .foregroundStyle(Theme.warningText)
                    .lineLimit(2)
            }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: Space.md) {
            AppTextEditor(text: $draft, placeholder: "Send a prompt to the other machine",
                          minHeight: RemoteMetrics.composerHeight)
                .frame(height: RemoteMetrics.composerHeight)
            VStack(spacing: Space.sm) {
                if header.isBusy {
                    ActionButton(title: "Stop", tone: .caution(), icon: "stop.fill", iconTint: Theme.deletion) {
                        link.stop()
                    }
                    .transition(.fadeIn)
                }
                ActionButton(title: "Send", tone: .green, icon: "arrow.up",
                             keyboardShortcut: KeyboardShortcut(.return, modifiers: .command)) {
                    send()
                }
                .disabled(draft.trimmed.isEmpty)
            }
            .motion(Motion.control, value: header.isBusy)
        }
        .padding(Space.pane)
        .background(Theme.card)
    }

    private func send() {
        let prompt = draft.trimmed
        guard !prompt.isEmpty else { return }
        link.send(prompt: prompt)
        draft = ""
    }
}

private struct RemoteMessageView: View {
    let message: RemoteMessage
    let textScale: CGFloat

    var body: some View {
        if message.role == "user" {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(message.text)
                    .scaledText(Typography.Size.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !message.attachments.isEmpty {
                    Text(message.attachments.joined(separator: " · "))
                        .font(Typography.data)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface(Theme.sunken, cornerRadius: Radius.card)
        } else {
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(Array(message.blocks.enumerated()), id: \.offset) { _, block in
                    switch block.kind {
                    case "prose":
                        MarkdownProse(text: block.text ?? "", projectPath: "", textScale: textScale) {
                            MarkdownCodeBlock(segment: $0).equatable()
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    case "thinking":
                        Text(block.text ?? "")
                            .scaledText(Typography.Size.detail)
                            .foregroundStyle(.tertiary)
                            .lineLimit(3)
                    case "tools":
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(block.tools ?? [], id: \.id) { tool in
                                RemoteToolRow(tool: tool)
                            }
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
    }
}

private struct RemoteToolRow: View {
    let tool: RemoteTool

    var body: some View {
        HStack(spacing: Space.sm) {
            Group {
                if tool.isRunning {
                    LoopSpinner()
                } else if tool.isError {
                    Image(systemName: "xmark.circle").foregroundStyle(Theme.warningText)
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(.tertiary)
                }
            }
            .font(Typography.caption)
            .contentTransition(.symbolEffect(.replace))
            Text(tool.name)
                .font(Typography.label)
            Text(tool.argument)
                .font(Typography.data)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let added = tool.added, added > 0 {
                DiffPair(added: added, removed: 0)
            }
        }
        .motion(Motion.control, value: tool.isRunning)
    }
}

// The question the other machine's agent is waiting on, answered from here.
private struct RemotePermissionCard: View {
    let permission: RemotePermission

    @Environment(RemoteEngineLink.self) private var link
    @State private var picks: [String: Set<String>] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            SectionRule(permission.kind == "question" ? "THE AGENT ASKS" : "THE AGENT WANTS TO",
                        dot: Theme.attention, tint: Theme.attentionText)
            if permission.kind == "question" {
                questions
            } else {
                request
            }
        }
        .padding(Space.card)
        .washSurface(tint: Theme.attention)
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            Text(permission.lead)
                .font(Typography.body)
            Text(permission.subject)
                .font(Typography.code)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .surface(Theme.sunken, cornerRadius: Radius.inset)
            if !permission.detail.isEmpty {
                Text(permission.detail)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.md) {
                Text("Runs in \(permission.runsIn)")
                    .font(Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ActionButton(title: "Deny", tone: .outlined) {
                    link.answer(permission.id, with: .deny)
                }
                if let always = permission.alwaysTitle {
                    ActionButton(title: always, tone: .outlined) {
                        link.answer(permission.id, with: .allowAlways)
                    }
                }
                ActionButton(title: "Allow once", tone: .green) {
                    link.answer(permission.id, with: .allowOnce)
                }
            }
        }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            ForEach(permission.questions, id: \.text) { question in
                VStack(alignment: .leading, spacing: Space.sm) {
                    Text(question.text)
                        .font(Typography.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(question.options, id: \.label) { option in
                        OptionRow(title: option.label,
                                  detail: option.description.isEmpty ? nil : option.description,
                                  selected: picks[question.text]?.contains(option.label) == true) {
                            pick(option.label, in: question)
                        }
                    }
                }
            }
            HStack(spacing: Space.md) {
                Spacer(minLength: 0)
                ActionButton(title: "Skip", tone: .outlined) {
                    link.answer(permission.id, with: .deny)
                }
                ActionButton(title: "Answer", tone: .green) {
                    link.answer(permission.id, with: .answers, answers: answers)
                }
                .disabled(!isComplete)
            }
        }
    }

    private func pick(_ label: String, in question: RemotePermission.Question) {
        var chosen = picks[question.text] ?? []
        if question.multiSelect {
            if chosen.contains(label) { chosen.remove(label) } else { chosen.insert(label) }
        } else {
            chosen = [label]
        }
        picks[question.text] = chosen
    }

    // Options keep the order the agent gave them, whatever order they were picked in.
    private var answers: [String: String] {
        Dictionary(uniqueKeysWithValues: permission.questions.map { question in
            let chosen = picks[question.text] ?? []
            return (question.text, question.options.map(\.label).filter(chosen.contains).joined(separator: ", "))
        })
    }

    private var isComplete: Bool {
        permission.questions.allSatisfy { !(picks[$0.text] ?? []).isEmpty }
    }
}
