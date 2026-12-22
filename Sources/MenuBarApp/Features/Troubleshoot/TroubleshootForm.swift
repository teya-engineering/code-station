import SwiftUI
import StationCore

// The parts a diagnosis is written on: the skills to load, and the problem with its
// evidence.

// MARK: - Skills

@MainActor
enum TroubleshootSkills {
    static func host(for agent: AgentKind) -> SkillHost {
        switch agent {
        case .claudeCode: .claude
        case .codex: .codex
        case .copilot: .copilot
        case .kiro: .kiro
        case .opencode: .opencode
        }
    }

    static func available(_ manager: SkillsManager,
                          for agent: AgentKind) -> [SkillMarketplace.Plugin] {
        var names = Set<String>()
        return manager.plugins.filter {
            manager.installation(of: $0, on: host(for: agent))?.enabled == true
                && names.insert($0.name).inserted
        }
    }

    // A skill picked for one agent stays picked while the other is selected, so switching
    // agents and back keeps the choice. Only what this agent can load is sent to it.
    static func chosen(_ manager: SkillsManager, for agent: AgentKind,
                       selected: Set<String>) -> [String] {
        available(manager, for: agent).map(\.name).filter { selected.contains($0) }
    }

    // The menu that picks skills, one checked row per skill the agent has installed. A
    // long list gets a filter field.
    static func menu(_ manager: SkillsManager, for agent: AgentKind,
                     selected: Binding<Set<String>>,
                     manage: @escaping () -> Void) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        let items = available(manager, for: agent).map { plugin in
            MenuItem(label: plugin.name,
                     checked: selected.wrappedValue.contains(plugin.name),
                     subtitle: plugin.description,
                     handler: {
                         if selected.wrappedValue.contains(plugin.name) {
                             selected.wrappedValue.remove(plugin.name)
                         } else {
                             selected.wrappedValue.insert(plugin.name)
                         }
                     })
        }
        if items.count > 6 {
            entries.append(.searchable(items,
                                       prompt: "Filter skills by name",
                                       noResults: "No skill matches this filter."))
        } else {
            entries.append(contentsOf: items.map { MenuEntry.item($0) })
        }
        if !entries.isEmpty { entries.append(.separator) }
        entries.append(.item("Manage skills…", icon: "sparkles", action: manage))
        return entries
    }
}

// MARK: - Problem and evidence

// What is failing, in the person's own words, with whatever they can already show for it
// docked underneath. Files arrive by drag, by paste or from the file chooser, and the
// three land in the same place. The details the agent will start from are marked in the
// words and read back under them as they are typed, so a pasted id is seen to land.
struct TroubleshootProblemEditor: View {
    @Environment(Dictation.self) private var dictation: Dictation?
    @Environment(MenuPresenter.self) private var menus: MenuPresenter?
    @Environment(\.isEnabled) private var isEnabled

    @Binding var problem: String
    @Binding var attachments: [Attachment]
    @Binding var focused: Bool
    var dictationID: UUID? = nil
    var dictationDraft: Binding<SessionComposerStore.Draft>? = nil
    var roots: [String] = []
    var vocabulary: [String] = []
    // The projects the diagnosis covers, so a brief that names one shows it recognised.
    var projects: [String] = []
    // The deployments a brief can name, which is what sets where the diagnosis looks.
    var environments: [TroubleshootEnvironment] = []

    @State private var dropTargeted = false
    @State private var fieldLink = ComposerFieldLink()
    @State private var dictateShortcut = WindowKeyMonitor(AppCommand.dictate.info.keys)
    @State private var dictationKeys = DictationKeys()

    private var listening: Bool {
        dictationID.map { dictation?.isListening($0) == true } ?? false
    }

    private var feedback: DictationFeedback? {
        guard let dictation, let dictationID, let dictationDraft else { return nil }
        return DictationFeedback(dictation: dictation, sessionID: dictationID,
                                 draft: dictationDraft, notice: dictation.notice(for: dictationID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            feedback
            editor
        }
        .background {
            if feedback != nil {
                WindowAnchor(monitor: dictateShortcut).keyMonitor(dictateShortcut, follows: .dictate)
                DictationKeysAnchor(keys: dictationKeys)
            }
        }
        .onChange(of: isEnabled, initial: true) {
            guard feedback != nil else { return }
            dictateShortcut.start {
                guard isEnabled else { return false }
                toggleDictation()
                return true
            }
        }
        .onChange(of: listening, initial: true) { _, live in
            guard let dictation, live else {
                dictationKeys.stop()
                return
            }
            dictationKeys.start(stop: { dictation.stop() }, throwAway: { dictation.throwAway() })
        }
        .onDisappear {
            dictateShortcut.stop()
            dictationKeys.stop()
            if let dictationID { dictation?.leave(dictationID) }
        }
        .onChange(of: problem) { _, text in
            if let dictationID { dictation?.draftEdited(dictationID, text: text) }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextArea(text: $problem,
                         isFocused: $focused,
                         isEnabled: isEnabled,
                         font: .systemFont(ofSize: Typography.Size.body),
                         onSubmit: {},
                         onOversizedPaste: { text in
                             if let attachment = Attachments.fromPastedText(text) { attach([attachment]) }
                         },
                         onRecallUp: nil, onRecallDown: nil,
                         highlightsKeyword: false,
                         onSuggestionKey: nil, onCommandKey: nil,
                         onDropFiles: { attach(Attachments.fromDrop($0)) },
                         onFileDragTargeted: { dropTargeted = $0 },
                         readOnly: listening,
                         marks: marks,
                         onMarkClick: showWordMenu,
                         link: fieldLink,
                         submitsOnReturn: false,
                         accessibilityLabel: "Problem description",
                         animatesKeyword: false,
                         onHeightChange: { _ in })
                    .padding(.horizontal, Space.xs)
                    .padding(Space.md)
                    .frame(height: CaseMetrics.problemHeight)
                if problem.isEmpty {
                    Text("What is failing, where, and since when? Paste a trace id or a Grafana trace link and the agent starts from that trace.")
                        .font(Typography.body)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.xl)
                        .padding(.vertical, Space.md)
                        .allowsHitTesting(false)
                }
            }

            recognisedRow

            Hairline()

            HStack(spacing: Space.md) {
                if attachments.isEmpty {
                    Image(systemName: "arrow.down.doc")
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(dropTargeted ? "Drop files here" : "Drag or paste files here, or add them from Finder")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.sm) {
                            ForEach(attachments) { attachment in
                                AttachmentChip(url: attachment.url) {
                                    attachments.removeAll { $0.id == attachment.id }
                                }
                                .transition(.fold)
                            }
                        }
                        .padding(.vertical, Space.xxs)
                    }
                }
                Spacer(minLength: Space.md)
                if let dictation, let dictationID, dictationDraft != nil {
                    DictationMicButton(live: listening,
                                       preparing: dictation.isPreparing(dictationID),
                                       blocked: dictation.notice(for: dictationID).isMicrophoneBlocked,
                                       level: dictation.level,
                                       startedAt: dictation.startedAt,
                                       download: dictation.notice(for: dictationID).downloadFraction,
                                       action: toggleDictation)
                }
                Button(action: chooseFiles) {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "paperclip")
                        Text("Add evidence")
                    }
                    .font(Typography.label)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .fieldSurface(cornerRadius: Radius.control)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverLift()
            }
            .motion(Motion.reveal, value: attachments.map(\.id))
            .padding(Space.md)
        }
        .background(RoundedRectangle(cornerRadius: Radius.floating).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating)
            .stroke(listening ? Theme.listenEdge : dropTargeted || focused ? Theme.accent : Theme.border,
                    lineWidth: dropTargeted ? 2 : 1))
        .dropDestination(for: URL.self) { urls, _ in
            attach(Attachments.fromDrop(urls))
            return true
        } isTargeted: { dropTargeted = $0 }
        // Only while the description has the cursor: a screen that also holds a plain
        // text field would otherwise steal a path pasted into it as a file.
        .pasteAttachments(enabled: focused) { attach($0) }
        .onChange(of: attachments) { old, new in
            guard let window = NSApp?.keyWindow else { return }
            let added = new.filter { item in !old.contains { $0.id == item.id } }
            let removed = old.filter { item in !new.contains { $0.id == item.id } }
            let message = [
                added.isEmpty ? nil : "Evidence added: " + added.map { $0.url.lastPathComponent }.joined(separator: ", "),
                removed.isEmpty ? nil : "Evidence removed: " + removed.map { $0.url.lastPathComponent }.joined(separator: ", ")
            ].compactMap { $0 }.joined(separator: ". ")
            VoiceOver.announce(message, priority: .low, from: window)
        }
    }

    // What the agent will start from, as chips, or a hint at what would show here. Read
    // off the text on every keystroke, so a pasted trace id lands as a chip at once.
    private var recognisedRow: some View {
        let details = TroubleshootRecognised.details(in: problem, projects: projects,
                                                     environments: environments)
        return HStack(spacing: Space.sm) {
            if details.isEmpty {
                Text("Paste a trace id, a Grafana link or a time and it shows up here.")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
            } else {
                Text("The agent starts from")
                    .font(Typography.detail)
                    .foregroundStyle(.tertiary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(details) { detail in
                            HStack(spacing: Space.xs) {
                                Image(systemName: detail.icon)
                                    .font(Typography.micro)
                                Text(detail.label)
                                    .font(Typography.label)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, Space.md)
                            .frame(height: ControlHeight.sm)
                            .washSurface(tint: Theme.accent)
                            .transition(.fadeIn)
                        }
                    }
                    .padding(.vertical, Space.xxs)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: ControlHeight.sm)
        .padding(.horizontal, Space.xl)
        .padding(.bottom, Space.md)
        .motion(Motion.reveal, value: details)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(details.isEmpty
                            ? "No trace id, link or time recognised yet"
                            : "The agent starts from " + details.map(\.label).joined(separator: ", "))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var marks: ComposerMarks {
        let recognised = TroubleshootRecognised.marks(in: problem, projects: projects,
                                                      environments: environments)
        guard let dictation, let dictationID else { return ComposerMarks(recognised: recognised) }
        // Words still being heard move under the marks, so nothing is marked until they settle.
        return listening
            ? ComposerMarks(tentative: dictation.tentative)
            : ComposerMarks(unsure: dictation.review(dictationID)?.unsure.map(\.range) ?? [],
                            recognised: recognised)
    }

    private func toggleDictation() {
        guard isEnabled, let dictation, let dictationID, let dictationDraft else { return }
        let link = fieldLink
        dictation.toggle(DictationRequest(
            sessionID: dictationID, draft: dictationDraft,
            caret: link.caret ?? (problem as NSString).length,
            roots: roots, vocabulary: vocabulary,
            placeCaret: { location in
                focused = true
                link.placeCaret(location)
            }))
    }

    private func showWordMenu(_ index: Int, at frame: CGRect) {
        guard let dictationID, let words = dictation?.review(dictationID)?.unsure,
              words.indices.contains(index), let feedback else { return }
        menus?.show(feedback.wordMenu(words[index]),
                    at: CGPoint(x: frame.minX, y: frame.minY - 4),
                    verticalAttachment: .control(edge: .top, oppositeY: frame.maxY + 4))
    }

    private func chooseFiles() {
        let urls = FilePicker.chooseFiles(prompt: "Attach",
                                          message: "Choose files that help explain the problem.")
        attach(urls.map(Attachment.init(url:)))
    }

    private func attach(_ found: [Attachment]) {
        for item in found where !attachments.contains(where: { $0.url == item.url }) {
            attachments.append(item)
        }
        focused = true
    }
}
