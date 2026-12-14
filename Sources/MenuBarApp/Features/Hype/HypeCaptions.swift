import SwiftUI

extension HypeTurn.Message {
    func speaker(agent: String) -> String {
        switch role {
        case .user: "You"
        case .assistant: agent
        case .system, .instructions: "System"
        }
    }
}

struct HypeMessageBody: View {
    let message: HypeTurn.Message
    let projectPath: String
    let textScale: CGFloat
    var emphasized = false

    private var scale: CGFloat {
        textScale * (emphasized ? StageMetrics.captionText / Typography.Size.body : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            MarkdownProse(text: message.text, projectPath: projectPath, textScale: scale) { segment in
                MarkdownCodeBlock(segment: segment).equatable()
            }
            ForEach(message.attachments, id: \.self) { path in
                Label(path, systemImage: "doc")
                    .scaledMono(Typography.Size.detail)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .environment(\.textScale, scale)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// The caption keeps one reading place for updates, questions, recovery and the answer.
struct HypeCaption<Ask: View>: View {
    let turn: HypeTurn
    @Bindable var state: HypeStageState
    let agent: String
    let projectPath: String
    let textScale: CGFloat
    let trouble: HypeTrouble?
    let canReview: Bool
    let reviewChanges: () -> Void
    let notices: AnyView?
    var readingHeight: CGFloat = ScrollCap.short
    @ViewBuilder let ask: () -> Ask

    @FocusState private var focused: Control?
    private enum Control: Hashable { case previous, next, live }
    private var replaying: Bool { state.replay(in: turn) != nil }
    private var needsRecovery: Bool { trouble != nil || turn.phase == .failed }
    private var work: HypeMapScene.Work {
        .init(phase: turn.phase, active: turn.snapshot(upTo: state.replay(in: turn)).active, replaying: replaying)
    }
    private var colour: Color {
        if !replaying, turn.phase == .failed { return Theme.CallKind.failed }
        if !replaying, needsRecovery { return Theme.CallKind.waiting.colour }
        var scene = HypeMapScene()
        scene.work = work
        return scene.colour
    }

    var body: some View {
        let message = state.caption(in: turn)
        VStack(alignment: .leading, spacing: Space.lg) {
            if turn.phase == .empty {
                PaneMessage(icon: "text.bubble", title: "The conversation starts here.",
                            detail: "Your request and \(agent)'s updates will stay in view as the work unfolds.")
            } else {
                HStack(spacing: Space.md) {
                    Text(turn.phase == .asking ? agent : needsRecovery && !replaying ? "System" : message?.speaker(agent: agent) ?? agent)
                        .font(Typography.label)
                        .foregroundStyle(Theme.Stage.ink)
                    Text(replaying ? "Replay" : trouble?.word ?? work.word)
                        .font(Typography.caption)
                        .foregroundStyle(colour)
                        .contentTransition(.opacity)
                    Spacer(minLength: 0)
                    if let message, turn.phase != .asking, !needsRecovery || replaying {
                        TimeStamp(date: message.date)
                    }
                }
                if turn.phase == .asking {
                    ScrollView { ask().frame(maxWidth: .infinity, alignment: .leading) }
                        .scrollCap(ScrollCap.medium)
                } else if needsRecovery && !replaying {
                    ScrollView {
                        if let notices { notices }
                    }
                    .scrollCap(ScrollCap.medium)
                } else if let message, message.isAnswer {
                    HypeAnswer(message: message, projectPath: projectPath,
                               textScale: textScale, readingHeight: readingHeight,
                               canReview: canReview, reviewChanges: reviewChanges)
                } else if let message {
                    ScrollView {
                        HypeMessageBody(message: message, projectPath: projectPath, textScale: textScale, emphasized: true)
                    }
                    .scrollCap(readingHeight)
                    .id(message.id)
                } else {
                    Text(replaying ? "No message had arrived at this point." : "Waiting for \(agent)'s first update.")
                        .scaledText(Typography.Size.body)
                        .foregroundStyle(Theme.Stage.secondaryInk)
                        .textSelection(.enabled)
                }
                if turn.phase == .stopped, let notices { notices }
                if needsRecovery && replaying, let notices {
                    Text("System").font(Typography.label)
                    ScrollView { notices }
                        .scrollCap(ScrollCap.short)
                }
                Hairline(Theme.Stage.rule)
                footer
            }
        }
        .padding(Space.xl)
        .surface(Theme.Stage.card, cornerRadius: Radius.card, border: Theme.Stage.rule)
        .overlay(alignment: .top) {
            if turn.phase != .empty {
                Capsule().fill(colour).frame(height: StageMetrics.line).padding(.horizontal, Space.xxl)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .motion(Motion.control, value: state.messageID)
        .motion(Motion.reveal, value: turn.phase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stage caption")
    }

    private var footer: some View {
        let updates = turn.updates
        let position = state.caption(in: turn).flatMap { message in updates.firstIndex { $0.id == message.id } }
        let snapshot = turn.snapshot(upTo: state.replay(in: turn))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.md) {
                receipt(snapshot)
                Spacer(minLength: 0)
                navigation(position, count: updates.count)
            }
            VStack(alignment: .leading, spacing: Space.md) {
                receipt(snapshot)
                navigation(position, count: updates.count)
            }
        }
    }

    private func receipt(_ snapshot: HypeTurn.Snapshot) -> some View {
        let changed = counted(snapshot.changedFiles, "file")
        return Text(snapshot.fails > 0
                    ? "System: \(counted(snapshot.fails, "failed call")), \(changed) updated"
                    : "System: \(changed) updated")
            .font(Typography.caption)
            .foregroundStyle(snapshot.fails > 0 ? Theme.CallKind.failed : Theme.Stage.secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.numericText())
    }

    private func navigation(_ position: Int?, count: Int) -> some View {
        HStack(spacing: Space.sm) {
            if replaying {
                ActionButton(title: "Return to live", tone: .outlined, height: ControlHeight.sm) { state.returnToLive() }
                    .focused($focused, equals: .live)
                    .overlay { FocusRingStroke(focused: focused == .live) }
            }
            GlyphButton(icon: "chevron.left", side: ControlHeight.sm) { state.moveMessage(-1, in: turn) }
                .appTooltip("Previous update")
                .accessibilityLabel("Previous update")
                .focused($focused, equals: .previous)
                .overlay { FocusRingStroke(focused: focused == .previous) }
                .disabled((position ?? 0) == 0 || turn.phase == .asking)
            Text(count == 0 ? "No updates" : "\(position.map { $0 + 1 } ?? 0) of \(count)")
                .font(Typography.caption)
                .foregroundStyle(Theme.Stage.secondaryInk)
                .fixedSize()
                .contentTransition(.numericText())
            GlyphButton(icon: "chevron.right", side: ControlHeight.sm) { state.moveMessage(1, in: turn) }
                .appTooltip("Next update")
                .accessibilityLabel("Next update")
                .focused($focused, equals: .next)
                .overlay { FocusRingStroke(focused: focused == .next) }
                .disabled(count == 0 || position == count - 1 || turn.phase == .asking)
        }
    }
}

struct HypeAnswer: View {
    let message: HypeTurn.Message
    let projectPath: String
    let textScale: CGFloat
    let readingHeight: CGFloat
    let canReview: Bool
    let reviewChanges: () -> Void
    @FocusState private var focused: Action?
    private enum Action: Hashable { case review, copy }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            ScrollView {
                HypeMessageBody(message: message, projectPath: projectPath, textScale: textScale)
            }
            .scrollCap(readingHeight)
            FlowRow(spacing: Space.md) {
                ActionButton(title: "Review changes", height: ControlHeight.md, action: reviewChanges)
                    .disabled(!canReview)
                    .focused($focused, equals: .review)
                    .overlay { FocusRingStroke(focused: focused == .review) }
                CopyButton("Copy answer") { message.text }
                    .focused($focused, equals: .copy)
                    .overlay { FocusRingStroke(focused: focused == .copy) }
            }
        }
    }
}

struct HypeHistory: View {
    let turn: HypeTurn
    @Bindable var state: HypeStageState
    let agent: String
    let projectPath: String
    let textScale: CGFloat

    @Environment(DialogPresenter.self) private var dialogs
    @Environment(MenuPresenter.self) private var menus
    @State private var showsCalls = false
    @FocusState private var focused: Control?
    private enum Control: Hashable { case close, messages, calls }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.md) {
                Text("Messages in this turn")
                    .font(Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                GlyphButton(icon: "xmark", side: ControlHeight.sm) { state.historyOpen = false }
                    .appTooltip("Close message history")
                    .accessibilityLabel("Close message history")
                    .focused($focused, equals: .close)
                    .overlay { FocusRingStroke(focused: focused == .close) }
            }
            HStack(spacing: Space.md) {
                ChoicePill(title: "Messages", selected: !showsCalls) { showsCalls = false }
                    .focused($focused, equals: .messages)
                    .overlay { FocusRingStroke(focused: focused == .messages) }
                ChoicePill(title: "Calls", selected: showsCalls) { showsCalls = true }
                    .focused($focused, equals: .calls)
                    .overlay { FocusRingStroke(focused: focused == .calls) }
            }
            Hairline(Theme.Stage.rule)
            if showsCalls {
                HypeCalls(turn: turn, state: state)
                    .transition(.opacity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xl) {
                        ForEach(turn.messages) { message in
                            VStack(alignment: .leading, spacing: Space.md) {
                                HStack(spacing: Space.md) {
                                    Text(message.speaker(agent: agent)).font(Typography.label)
                                    if message.isAnswer {
                                        Text("Answer").font(Typography.caption).foregroundStyle(Theme.CallKind.done)
                                    }
                                    Spacer(minLength: 0)
                                    TimeStamp(date: message.date)
                                }
                                HypeMessageBody(message: message, projectPath: projectPath, textScale: textScale)
                            }
                            .padding(Space.card)
                            .background(message.role == .user ? Theme.Stage.asked : .clear,
                                        in: RoundedRectangle(cornerRadius: Radius.card))
                            .accessibilityElement(children: .contain)
                        }
                    }
                }
            }
        }
        .padding(Space.xl)
        .surface(Theme.Stage.card, cornerRadius: Radius.floating, border: Theme.Stage.rule)
        .background(Theme.Stage.surface, in: RoundedRectangle(cornerRadius: Radius.floating))
        .focusBoundary(active: dialogs.current == nil && !menus.isOpen)
        .motion(Motion.reveal, value: showsCalls)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message history")
        .onAppear { focused = .close }
    }
}
