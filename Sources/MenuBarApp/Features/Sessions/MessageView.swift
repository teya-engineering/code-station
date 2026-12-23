import AppKit
import SwiftUI
import Synchronization
import StationCore

// One turn of the conversation. The user gets a bubble, Claude does not: long
// answers read better as plain page text than as a giant tinted block.
struct MessageView: View, Equatable {
    let message: ChatMessage
    let projectPath: String
    let textScale: CGFloat
    var openChange: @MainActor (String) -> Void = { _ in }
    var runInShell: @MainActor (String) -> Void = { _ in }
    // Answers whether the file was taken into this session's Explorer.
    var showInExplorer: (URL) -> Bool = { _ in false }
    // Answers whether a link to a server on this machine was opened in the session's
    // preview. Anything it turns down goes to the browser.
    var openPreview: (URL) -> Bool = { _ in false }
    var availableWidth: CGFloat?
    // The right-click menu on the user's own prompt. Its entries are built when the
    // menu opens, so what it offers reflects the session as it is then.
    var promptMenu: (() -> [MenuEntry])?
    // Whether this is the prompt the composer has just sent, which lifts into place.
    var arriving = false
    var bubble = UserMessageStyle.leaf
    // How times are written beside the message and its steps. Passed in rather than read
    // from the environment, since an equatable view only redraws for what it compares.
    var timestamps = TranscriptTimestamps.off
    // Opens the second opinion ask dialog on this answer, from its hover actions. Nil where
    // the answer is not one to judge, such as one still being written.
    var secondOpinion: (@MainActor () -> Void)?
    var showsFileReferences = true

    @Environment(DialogPresenter.self) private var dialogs: DialogPresenter?
    @Environment(MenuPresenter.self) private var menus: MenuPresenter?
    @Environment(\.explorerRoots) private var explorerRoots
    @State private var referenceAnchor = FrameAnchor()
    @State private var links = MessageLinks()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.showExternalNote) private var showExternalNote

    // What the message is made of, and nothing else. The callbacks are left out on
    // purpose: each is a fresh closure on every redraw, so comparing them would say
    // every message had changed and the transcript would redraw whole while a turn
    // streams. Whether a prompt has a menu at all follows from the message, which is
    // compared.
    nonisolated static func == (a: MessageView, b: MessageView) -> Bool {
        a.message == b.message && a.projectPath == b.projectPath
            && a.textScale == b.textScale && a.availableWidth == b.availableWidth
            && a.arriving == b.arriving && a.bubble == b.bubble
            && a.timestamps == b.timestamps && a.showsFileReferences == b.showsFileReferences
            && (a.secondOpinion == nil) == (b.secondOpinion == nil)
    }

    var body: some View {
        // The handlers follow this redraw, while the actions handed down stay the same.
        let _ = links.follow(open: openLink, acceptsFile: {
            TranscriptLink.fileReference(for: $0, relativeTo: projectPath) != nil
        }, showFile: showFileMenu)
        content
            .environment(\.fileReferenceAction, dialogs != nil && menus != nil ? links.fileReference : nil)
            .background(FrameAnchorView(anchor: referenceAnchor))
            .environment(\.transcriptMessageID, message.id)
            .environment(\.transcriptTimestamps, timestamps)
            .motion(Motion.reveal, value: timestamps)
    }

    @ViewBuilder private var content: some View {
        switch message.role {
        case .user:
            if let promptMenu {
                userBubble
                    .transcriptCopyButton(for: message.text, detail: Self.bubbleCopyDetail,
                                          inset: userBubbleCopyInset)
                    .appContextMenu(promptMenu)
            } else {
                userBubble
                    .transcriptCopyButton(for: message.text, detail: Self.bubbleCopyDetail,
                                          inset: userBubbleCopyInset)
            }
        case .assistant:
            assistantBody.subjectReachWhole()
        case .system where message.marker != nil:
            if let marker = message.marker {
                SettingsMarkerView(marker: marker, date: message.date)
            }
        case .system:
            HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                SelectableText(plain: message.text,
                               size: Typography.Size.caption,
                               design: .monospaced,
                               secondary: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimeStamp(date: message.date)
            }
            .padding(.trailing, TranscriptCopyButton.clearance)
            .frame(maxWidth: .infinity, alignment: .leading)
            .transcriptCopyButton(for: message.text)
        case .instructions:
            InstructionBubble(text: message.text)
                .transcriptCopyButton(for: message.text)
        }
    }

    private var userBubble: some View {
        HStack(spacing: 0) {
            Spacer(minLength: userBubbleLeadingSpace)
            VStack(alignment: .trailing, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.md) {
                    if message.swarmTask == true { SwarmTaskTag(team: message.swarmTeam) }
                    if let paths = message.attachments, !paths.isEmpty {
                        // An image that is still on disk shows itself; anything else - other
                        // files, or an image gone since - keeps the chip and its name.
                        ForEach(paths, id: \.self) { path in
                            let url = URL(fileURLWithPath: path)
                            if Attachment(url: url).isImage,
                               FileManager.default.fileExists(atPath: url.path) {
                                InlineImageView(url: url, maximumWidth: userBubbleContentWidth)
                            } else {
                                AttachmentChip(url: url)
                            }
                        }
                    }
                    if !message.text.isEmpty {
                        SentPromptText(text: message.text)
                    }
                }
                if message.steered == true || message.dictated == true
                    || timestamps.shows(message.date) {
                    HStack(spacing: Space.md) {
                        if message.steered == true { SteeredTag() }
                        if message.dictated == true { DictatedTag() }
                        TimeStamp(date: message.date)
                    }
                }
            }
            .environment(\.colorScheme, bubble.inverts ? colorScheme.inverted : colorScheme)
            .padding(.leading, Space.xl)
            .padding(.trailing, userBubbleTrailingPadding)
            .padding(.vertical, Space.lg)
            // The corner nearest the writer is squared off, so the bubble points back at
            // the side of the page it came from.
            .background(UnevenRoundedRectangle(topLeadingRadius: Radius.floating, bottomLeadingRadius: Radius.floating,
                                               bottomTrailingRadius: Radius.tag, topTrailingRadius: Radius.floating)
                .fill(bubble.fill))
            // Clipped by the bubble, so the bar follows its rounded top corner and its
            // squared bottom one. A mask only hides pixels, so the bar would still take
            // every click on the bubble, links included, without turning hit testing off.
            .overlay(alignment: .trailing) {
                if let edge = bubble.edge {
                    UnevenRoundedRectangle(topLeadingRadius: Radius.floating, bottomLeadingRadius: Radius.floating,
                                           bottomTrailingRadius: Radius.tag, topTrailingRadius: Radius.floating)
                        .fill(edge)
                        .mask(alignment: .trailing) {
                            Rectangle().frame(width: Self.edgeWidth)
                        }
                        .allowsHitTesting(false)
                }
            }
            .overlay(UnevenRoundedRectangle(topLeadingRadius: Radius.floating, bottomLeadingRadius: Radius.floating,
                                            bottomTrailingRadius: Radius.tag, topTrailingRadius: Radius.floating)
                .stroke(bubble.ring))
            .modifier(PromptArrival(active: arriving || startsSwarmNow, fromAbove: message.swarmTask == true,
                                    ringColour: bubble.inverts ? bubble.fill : bubble.ring,
                                    outline: UnevenRoundedRectangle(
                                        topLeadingRadius: Radius.floating, bottomLeadingRadius: Radius.floating,
                                        bottomTrailingRadius: Radius.tag, topTrailingRadius: Radius.floating)))
            .subjectReachBody()
            // The cap sits outside the background so it only limits how far long text
            // can wrap; the bubble itself hugs the text instead of filling the cap. It
            // grows with the text so a bubble holds about the same number of words at
            // every size.
            .frame(maxWidth: userBubbleWidth, alignment: .trailing)
        }
        .environment(\.openURL, links.openURL)
    }

    private static let edgeWidth: CGFloat = 4

    // The task of a swarm that has just started comes down from the dialog it was written
    // in, not up from the composer.
    private var startsSwarmNow: Bool {
        message.swarmTask == true && Date().timeIntervalSince(message.date) < SwarmDraft.briefingHold
    }
    private static let bubbleCopyDetail = "Puts your message on the clipboard"

    // Says the prompt went into a turn already under way, so the reply above it reads as
    // written before the agent saw it.
    private struct SteeredTag: View {
        var body: some View {
            HStack(spacing: Space.xs) {
                Image(systemName: "arrow.up")
                    .font(Typography.micro)
                Text("Steered into this turn")
                    .font(Typography.data.weight(.medium))
            }
            .foregroundStyle(Theme.accent)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Steered into this turn")
        }
    }

    // Says the prompt is the task a swarm was started with, so the reply under it reads
    // as a team being put together rather than an answer.
    private struct SwarmTaskTag: View {
        // The team that was asked for, in words. A swarm started before this was kept
        // has none.
        let team: String?

        var body: some View {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    SwarmMark(colour: RailTool.swarm.mark, side: Typography.Size.detail)
                    Text("STARTED A SWARM").capsText()
                }
                .foregroundStyle(RailTool.swarm.mark)
                if let team {
                    Text(team)
                        .font(Typography.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(team.map { "Started a swarm. \($0)" } ?? "Started a swarm")
        }
    }

    // Says the prompt was spoken, so a stray word in it reads as the engine's slip rather
    // than the writer's.
    private struct DictatedTag: View {
        var body: some View {
            HStack(spacing: Space.xs) {
                Image(systemName: "mic")
                    .font(Font.system(size: Typography.Size.micro, weight: .medium))
                Text("Dictated")
                    .font(Typography.data.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Dictated")
        }
    }

    // The text and the copy button keep clear of the project's bar.
    private var userBubbleTrailingPadding: CGFloat {
        let edge = bubble.edge == nil ? 0 : Self.edgeWidth
        return (message.text.isEmpty ? 15 : 42) + edge
    }

    private var userBubbleCopyInset: CGFloat {
        bubble.edge == nil ? 4 : 4 + Self.edgeWidth
    }

    private var userBubbleLeadingSpace: CGFloat {
        availableWidth == nil ? 80 : 16
    }

    private var userBubbleWidth: CGFloat {
        let readableWidth = 600 * textScale
        guard let availableWidth else { return readableWidth }
        return min(readableWidth, max(0, availableWidth - userBubbleLeadingSpace))
    }

    private var userBubbleContentWidth: CGFloat {
        let horizontalPadding = Space.xl + userBubbleTrailingPadding
        return max(0, userBubbleWidth - horizontalPadding)
    }

    // The turn reads down the page in the order it happened, so a call the model made
    // after saying something sits under those words rather than above them.
    private var assistantBody: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            ForEach(message.blocks) { block in
                switch block {
                case .tools(_, let nodes):
                    ActivitySpine(nodes: nodes,
                                  projectPath: projectPath,
                                  messageID: message.id,
                                  openChange: openChange,
                                  runInShell: runInShell)
                        .transition(.fadeIn)
                case .prose(_, let text, let date):
                    // The shared block keeps file previews and transcripts visually
                    // aligned. Chat adds its own copy affordance because the preview
                    // already supports text selection.
                    VStack(alignment: .leading, spacing: Space.sm) {
                        MarkdownProse(text: text, projectPath: projectPath, textScale: textScale) { segment in
                            MarkdownCodeBlock(segment: segment)
                                .equatable()
                                .transcriptCopyButton(for: segment.text, tooltip: "Copy code",
                                                      detail: "Puts this code block on the clipboard",
                                                      inset: Space.sm)
                        }
                        .padding(.trailing, TranscriptCopyButton.clearance)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transcriptCopyButton(for: text.trimmed,
                                              detail: "Puts this part of the answer on the clipboard",
                                              secondOpinion: secondOpinion)
                        // When this stretch of the answer arrived, under the words it dates.
                        TimeStamp(date: date)
                    }
                case .thinking(_, let text, let date):
                    ThinkingBlock(text: text, date: date)
                        .transition(.fadeIn)
                }
            }
            if showsFileReferences, let menus, dialogs != nil, !referencedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.md) {
                        Text("Referenced files").font(Typography.caption).foregroundStyle(.secondary)
                        ForEach(referencedFiles, id: \.self) { reference in
                            Label(reference.name, systemImage: "doc.text")
                                .font(Typography.caption)
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.horizontal, Space.md)
                                .frame(height: ControlHeight.lg)
                                .frame(maxWidth: FileReferenceMetrics.chipWidth)
                                .cardSurface(cornerRadius: Radius.control)
                                .appMenu(showsFocusRing: true) {
                                    fileActions(reference)?.entries { menus.subjectAnchor.frame() } ?? []
                                }
                                .hoverLift(amount: Motion.smallLift)
                                .appTooltip(reference.url.path)
                        }
                    }
                }
                .transition(.fadeIn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, links.openURL)
    }

    private var referencedFiles: [FileReference] {
        var seen = Set<FileReference>()
        return MessageSegment.split(message.text).filter { !$0.isCode }.flatMap { segment in
            AttributedString.inlineMarkdown(segment.text).runs.compactMap { run -> FileReference? in
                guard let url = run.link,
                      let reference = TranscriptLink.fileReference(for: url, relativeTo: projectPath),
                      seen.insert(reference).inserted else { return nil }
                return reference
            }
        }
    }

    private func fileActions(_ reference: FileReference) -> FileReferenceActions? {
        guard let dialogs else { return nil }
        return FileReferenceActions(reference: reference, roots: explorerRoots, dialogs: dialogs,
                             textScale: textScale, openExplorer: showInExplorer,
                             note: { showExternalNote.show?($0, $1) })
    }

    private func showFileMenu(_ url: URL, _ frame: CGRect?) {
        guard let reference = TranscriptLink.fileReference(for: url, relativeTo: projectPath),
              let menus, let actions = fileActions(reference),
              let anchor = frame ?? referenceAnchor.frame() else { return }
        menus.show(actions.entries { menus.subjectAnchor.frame() },
                   at: CGPoint(x: anchor.minX, y: anchor.maxY + Space.sm),
                   width: FileReferenceMetrics.menuWidth,
                   verticalAttachment: .control(edge: .bottom, oppositeY: anchor.minY - Space.sm))
    }

    private func openLink(_ url: URL) -> OpenURLAction.Result {
        let note = showExternalNote.show
        if TranscriptLink.isLocalServer(url), openPreview(url) { return .handled }
        guard let reference = TranscriptLink.fileReference(for: url, relativeTo: projectPath) else {
            let web = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            note?(web ? "Opened the link in your browser" : "Opened the link", "arrow.up.forward.app")
            return .systemAction
        }
        if dialogs != nil, menus != nil {
            showFileMenu(url, nil)
        } else if !showInExplorer(reference.destination) {
            reference.reveal(note: { note?($0, $1) })
        }
        return .handled
    }
}

// What a link in one message does, behind actions that are made once. A redraw makes
// fresh closures, and handing those down as new actions would redraw every piece of text
// in the message each time a reply grows. These stay the same and call whatever the
// latest redraw left here.
@MainActor
private final class MessageLinks {
    private var open: @MainActor (URL) -> OpenURLAction.Result = { _ in .systemAction }
    private var acceptsFile: @MainActor (URL) -> Bool = { _ in false }
    private var showFile: @MainActor (URL, CGRect?) -> Void = { _, _ in }

    private(set) lazy var openURL = OpenURLAction { [weak self] url in
        MainActor.assumeIsolated { self?.open(url) ?? .systemAction }
    }
    private(set) lazy var fileReference = FileReferenceAction(
        accepts: { [weak self] url in MainActor.assumeIsolated { self?.acceptsFile(url) ?? false } },
        perform: { [weak self] url, frame in MainActor.assumeIsolated { self?.showFile(url, frame) } })

    func follow(open: @escaping @MainActor (URL) -> OpenURLAction.Result,
                acceptsFile: @escaping @MainActor (URL) -> Bool,
                showFile: @escaping @MainActor (URL, CGRect?) -> Void) {
        self.open = open
        self.acceptsFile = acceptsFile
        self.showFile = showFile
    }
}

// The instructions carried alongside a prompt. They are the same on every turn of a
// session, so the bubble starts shut and only opens when someone wants to check them.
private struct InstructionBubble: View {
    let text: String
    @State private var expanded = false
    @Environment(\.transcriptFind) private var find
    @Environment(\.transcriptMessageID) private var messageID

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 80)
            VStack(alignment: .leading, spacing: Space.sm) {
                DisclosureHeader(isExpanded: $expanded,
                                 show: "Show instructions", hide: "Hide instructions") {
                    Text(expanded ? "Instructions" : "Instructions\u{2026} click to expand")
                        .scaledText(Typography.Size.body)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if expanded {
                    SelectableText(plain: text, size: 13)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Space.xl)
                        .transition(.fadeIn)
                }
            }
            .padding(.leading, Space.lg)
            .padding(.trailing, 42)
            .padding(.vertical, Space.md)
            .surface(Theme.secret.opacity(0.14), cornerRadius: Radius.floating,
                     border: Theme.secret.opacity(0.30))
            .subjectReachBody()
        }
        .smoothlyResizes(when: expanded)
        .onChange(of: find?.reveals(text, in: messageID) == true, initial: true) { _, reveals in
            if reveals { expanded = true }
        }
    }
}

// A stretch of the model's reasoning. It is an aside, not part of the answer, so it
// folds down to one dim line and opens as dim italic text rather than as page prose.
private struct ThinkingBlock: View {
    let text: String
    var date: Date? = nil
    @State private var expanded = false
    @Environment(\.transcriptFind) private var find
    @Environment(\.transcriptMessageID) private var messageID

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.md) {
                DisclosureHeader(isExpanded: $expanded, show: "Show thinking", hide: "Hide thinking") {
                    Text(expanded ? "Thought" : "Thought · \(firstLine)")
                        .scaledText(Typography.Size.detail)
                        .italic()
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                TimeStamp(date: date, step: true)
            }

            if expanded {
                SelectableText(plain: text.trimmed,
                               size: Typography.Size.detail,
                               secondary: true,
                               italic: true,
                               lineSpacing: 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Space.xl)
                    .transcriptCopyButton(for: text)
                    .transition(.fadeIn)
            }
        }
        .padding(.trailing, TranscriptCopyButton.clearance)
        .frame(maxWidth: .infinity, alignment: .leading)
        .smoothlyResizes(when: expanded)
        .onChange(of: find?.reveals(text, in: messageID) == true, initial: true) { _, reveals in
            if reveals { expanded = true }
        }
    }

    private var firstLine: String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }
}

// Copy buttons nest: a message's card wraps prose that can hold code blocks with cards
// of their own. Hovering a code block also counts as hovering the message, so without
// coordination two identical cards would sit side by side. Each button reports its hover
// up through this key and any enclosing button stands down, leaving the one card whose
// reach matches what the pointer is over.
private struct DescendantCopyHoverKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

// What the line beside the transcript says while a block's hover card is up. The two
// buttons on the card do not take the same text: copying takes the block, and a second
// opinion reads the whole answer the block is a part of.
struct CopyCardReach: Equatable {
    enum Action { case copy, opinion }

    let tone: SubjectRail.Tone
    var wide = false

    // `on` is the button under the pointer or holding keyboard focus.
    init?(shown: Bool, on action: Action?, copied: Bool) {
        guard shown else { return nil }
        // Pointing at the reviewers comes first: a copy just made took the block, and
        // green over the whole answer would say all of it was copied.
        if action == .opinion {
            tone = .accent
            wide = true
        } else if copied {
            tone = .done
        } else {
            tone = action == .copy ? .accent : .quiet
        }
    }
}

// The transcript's copy affordance, shared by whole messages and by single code blocks:
// the copy button on a small card lifted off the page, since it floats over text rather
// than sitting in a row of its own. On an answer that can be judged, asking for a second
// opinion shares the card.
struct TranscriptCopyButton: ViewModifier {
    @State private var hovering = false
    @State private var descendantHovering = false
    @State private var pointed: CopyCardReach.Action?
    @State private var copies = 0
    @State private var copied = false
    @FocusState private var focused: CopyCardReach.Action?

    let text: String
    let tooltip: String
    let detail: String
    let inset: CGFloat
    var secondOpinion: (@MainActor () -> Void)?

    static let pillSize = ControlHeight.md
    static let iconSize: CGFloat = 13
    static let defaultInset = Space.xs
    static let defaultDetail = "Puts this message on the clipboard"
    // Room kept free at the end of a block, so the pill that comes up on hover never
    // covers the last words of a line.
    static let clearance = pillSize + defaultInset

    private var showsCard: Bool { hovering && !descendantHovering && !text.isEmpty }

    private var reach: CopyCardReach? {
        CopyCardReach(shown: showsCard, on: pointed ?? focused, copied: copied)
    }

    func body(content: Content) -> some View {
        content
            // The pill can sit beyond the rendered text in a full-width frame. Keep the
            // transparent space on the path to it inside the owner's hover area.
            .contentShape(Rectangle())
            // Read before our own flag is merged in below, so this sees descendants
            // only and a pill never hides itself.
            .onPreferenceChange(DescendantCopyHoverKey.self) { descendantHovering = $0 }
            .overlay(alignment: .topTrailing) {
                if showsCard {
                    HStack(spacing: 0) {
                        if let secondOpinion {
                            // Asking and copying share one card, the reviewers first.
                            AnswerLineupButton(action: secondOpinion)
                                .focused($focused, equals: .opinion)
                                .onPointerHover { point(at: .opinion, $0) }
                            Rectangle().fill(Theme.hairline).frame(width: 1, height: Space.xl)
                        }
                        CopyButton(size: Self.iconSize, onCopy: { copies += 1 }) { text }
                            .frame(width: Self.pillSize, height: Self.pillSize)
                            .appTooltip { Tooltip(title: tooltip, subtitle: detail) }
                            .focused($focused, equals: .copy)
                            .onPointerHover { point(at: .copy, $0) }
                    }
                    .cardSurface(cornerRadius: Radius.control)
                    .elevation(.raised)
                    .padding(inset)
                    .transition(.hoverReveal)
                }
            }
            .onPointerHover { hovering = $0 }
            .subjectReach(reach?.tone, wide: reach?.wide == true)
            .motion(Motion.hover, value: hovering)
            .motion(Motion.hover, value: descendantHovering)
            // The card goes with the pointer, and its buttons do not always get to say
            // the pointer has left them.
            .onChange(of: showsCard) { _, shown in
                guard !shown else { return }
                pointed = nil
                copied = false
            }
            // Green for as long as the button shows its tick.
            .task(id: copies) {
                guard copies > 0 else { return }
                copied = true
                try? await Task.sleep(for: CopyButton.confirmation)
                guard !Task.isCancelled else { return }
                copied = false
            }
            .accessibilityAction(named: tooltip) { Pasteboard.copy(text) }
            .accessibilityActions {
                if let secondOpinion { Button("Get a second opinion", action: secondOpinion) }
            }
            .transformPreference(DescendantCopyHoverKey.self) { $0 = $0 || hovering }
    }

    private func point(at action: CopyCardReach.Action, _ inside: Bool) {
        if inside {
            pointed = action
        } else if pointed == action {
            pointed = nil
        }
    }
}

extension View {
    func transcriptCopyButton(for text: String,
                              tooltip: String = "Copy text",
                              detail: String = TranscriptCopyButton.defaultDetail,
                              inset: CGFloat = TranscriptCopyButton.defaultInset,
                              secondOpinion: (@MainActor () -> Void)? = nil) -> some View {
        modifier(TranscriptCopyButton(text: text, tooltip: tooltip, detail: detail, inset: inset,
                                      secondOpinion: secondOpinion))
    }
}

// A run of prose or a fenced block. Fences are read here line by line, the way Markdown
// reads them, rather than by swift-markdown: a streaming reply only grows at its end, so
// reading can pick up from the last closed fence instead of the start. A fence is also
// how a reply asks for something the app draws itself, such as a chart: an agent writes
// fenced blocks reliably and a tag it invented still reads as code, so nothing is lost
// when a block is not one the app knows.
struct MessageSegment: Identifiable, Equatable {
    let id: Int
    let text: String
    let isCode: Bool
    var language: String?
    // A block whose closing fence has not arrived yet. A reply is drawn as it streams, so
    // the last block of one still running is usually half of what it will be.
    var isOpen = false

    var isChart: Bool { isCode && language == TranscriptChartSpec.fenceLanguage }
    var isTrace: Bool { isCode && language == TranscriptTraceSpec.fenceLanguage }
    var isLogs: Bool { isCode && language == TranscriptLogsSpec.fenceLanguage }
    var isMermaid: Bool { isCode && language?.lowercased() == "mermaid" }
    var isLead: Bool { isCode && language == TroubleshootLeadSpec.fenceLanguage }
    var isDiagnosis: Bool { isCode && language == TroubleshootDiagnosisSpec.fenceLanguage }
    // A block the app draws rather than prints.
    var isDrawn: Bool { isChart || isTrace || isLogs || isMermaid || isLead || isDiagnosis }

    // Where reading a text can pick up again: just past the line that closed its last
    // fence, with what was read up to there. A streaming reply only grows at its end, so
    // the next flush starts with the same bytes and reads on from here.
    struct Checkpoint {
        let read: String // ends just after a "\n"
        let segments: [MessageSegment]
        let fences: Int

        func resumes(_ text: String) -> Bool {
            let length = read.utf8.count
            guard text.utf8.count >= length else { return false }
            // A bridged string has no bytes to compare in place, so it is read from the start.
            let same = read.utf8.withContiguousStorageIfAvailable { mine in
                text.utf8.withContiguousStorageIfAvailable { theirs in
                    memcmp(mine.baseAddress!, theirs.baseAddress!, length) == 0
                }
            }
            return same == true
        }
    }

    // One for each reply drawn lately, the most recent last. A few, for replies streaming
    // in more than one session at once.
    static let checkpoints = Mutex<[Checkpoint]>([])

    // `resuming` is for the view that draws a reply as it streams. Anything that reads
    // a whole transcript in one go leaves it off, or it would push out the live reply.
    static func split(_ text: String, resuming: Bool = false) -> [MessageSegment] {
        let resumed = resuming ? checkpoints.withLock { saved in
            saved.firstIndex { $0.resumes(text) }.map { saved.remove(at: $0) }
        } : nil
        var segments = resumed?.segments ?? []
        var lines: [String] = []
        // Counts the fences seen so far, so a segment keeps its id as more of a streaming
        // reply arrives after it.
        var fences = resumed?.fences ?? 0
        var opened: (fence: Fence, depth: Int, language: String?)?
        var read = resumed?.read.utf8.count ?? 0
        var reached: (read: Int, segments: [MessageSegment], fences: Int)?
        let rest = resumed.map { String(Substring(text.utf8.dropFirst($0.read.utf8.count))) } ?? text

        for line in rest.lines {
            read += line.utf8.count + 1
            if let block = opened {
                let body = block.depth > 0 ? unquoted(line, depth: block.depth) : line
                if let fence = Fence(body), block.fence.isClosed(by: fence) {
                    let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    // An empty suggestion is how a GitHub review comment asks to delete the lines.
                    if !code.isEmpty || block.language == suggestionLanguage
                        || block.language?.lowercased() == "mermaid" {
                        segments.append(MessageSegment(id: fences, text: code, isCode: true,
                                                       language: block.language))
                    }
                    lines = []
                    fences += 1
                    opened = nil
                    // Only once the line has ended: "```" could still grow into "```x".
                    if read <= text.utf8.count {
                        reached = (read, segments, fences)
                    }
                } else {
                    lines.append(body)
                }
                continue
            }

            let (depth, rest) = quoted(line)
            guard let fence = Fence(rest), fence.opens else {
                lines.append(line)
                continue
            }
            // The quote markers a fence opens on would draw as empty quote lines.
            if depth > 0 {
                while let last = lines.last, String(quoted(last).rest).trimmed.isEmpty {
                    lines.removeLast()
                }
            }
            let prose = lines.joined(separator: "\n").trimmed
            if !prose.isEmpty {
                segments.append(MessageSegment(id: fences, text: prose, isCode: false))
            }
            lines = []
            fences += 1
            opened = (fence, depth, fence.info.split(whereSeparator: \.isWhitespace).first.map(String.init))
        }

        if let block = opened {
            let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !code.isEmpty || block.language?.lowercased() == "mermaid" {
                segments.append(MessageSegment(id: fences, text: code, isCode: true,
                                               language: block.language, isOpen: true))
            }
        } else {
            let prose = lines.joined(separator: "\n").trimmed
            if !prose.isEmpty {
                segments.append(MessageSegment(id: fences, text: prose, isCode: false))
            }
        }
        let kept = reached.map {
            Checkpoint(read: String(Substring(text.utf8.prefix($0.read))), segments: $0.segments, fences: $0.fences)
        } ?? resumed
        if resuming, let kept {
            checkpoints.withLock { saved in
                saved.append(kept)
                if saved.count > 8 { saved.removeFirst() }
            }
        }
        return segments
    }

    static let suggestionLanguage = "suggestion"

    var isDeletion: Bool { isCode && language == Self.suggestionLanguage && text.isEmpty }

    // How many quote markers the line starts with, and what follows them.
    private static func quoted(_ line: String) -> (depth: Int, rest: Substring) {
        var rest = Substring(line)
        var depth = 0
        while case let trimmed = rest.drop(while: { $0 == " " || $0 == "\t" }), trimmed.first == ">" {
            rest = trimmed.dropFirst()
            depth += 1
        }
        return (depth, depth > 0 && rest.first == " " ? rest.dropFirst() : rest)
    }

    private static func unquoted(_ line: String, depth: Int) -> String {
        var rest = Substring(line)
        for _ in 0..<depth {
            let trimmed = rest.drop(while: { $0 == " " || $0 == "\t" })
            guard trimmed.first == ">" else { break }
            rest = trimmed.dropFirst()
        }
        return String(rest.first == " " ? rest.dropFirst() : rest)
    }
}

// A line of three or more backticks or tildes. A block only closes on a fence of the same
// character that is at least as long, so a longer outer fence holds shorter ones as code.
struct Fence {
    let marker: String
    let info: String

    init?(_ line: some StringProtocol) {
        // Most lines are not fences: turn them away on the bytes before any Character work.
        guard let byte = line.utf8.first(where: { $0 != UInt8(ascii: " ") }),
              byte == UInt8(ascii: "`") || byte == UInt8(ascii: "~") else { return nil }
        let indent = line.prefix(while: { $0 == " " })
        let content = line.dropFirst(indent.count)
        let marker = content.prefix(while: { $0 == content.first })
        guard indent.count <= 3, marker.count >= 3, marker.first == "`" || marker.first == "~" else {
            return nil
        }
        self.marker = String(marker)
        info = content.dropFirst(marker.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Without this, inline code written as ```code``` at the start of a line would open a block.
    var opens: Bool { marker.first == "~" || !info.contains("`") }

    func isClosed(by fence: Fence) -> Bool {
        fence.marker.first == marker.first && fence.marker.count >= marker.count && fence.info.isEmpty
    }
}

private extension ColorScheme {
    var inverted: ColorScheme { self == .dark ? .light : .dark }
}
