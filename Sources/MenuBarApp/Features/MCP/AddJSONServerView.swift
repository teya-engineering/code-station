import SwiftUI
import StationCore

struct AddJSONServerView: View {
    // Opened from Paste from clipboard, so the clipboard goes straight into the box.
    var pastesOnOpen = false

    @Environment(ConfigStore.self) private var store
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var environment = ""
    @State private var error: String?
    // What the editor last told about its text: where the servers are, and whether it is
    // laid out or could be. Kept here rather than read again on every render: the editor
    // reads it once per change already.
    @State private var status = JSONPayloadEditor.Status()
    // Bumped by the footer's Paste, which the editor carries out as a Cmd+V over the box.
    @State private var pasteRequest = 0
    // Bumped by Format, which lays out text typed by hand. Shown only while the text
    // reads as JSON and is not laid out yet, so it never does nothing.
    @State private var formatRequest = 0
    @State private var showsWhy = false
    // The agents that also get a copy of each new server. Not remembered between uses.
    @State private var alsoAddTo: Set<AgentKind> = [.claudeCode, .codex, .copilot]

    private var registries: AgentRegistries {
        AgentRegistries(claude: claude, codex: codex, copilot: copilot)
    }

    private var preview: ImportPreview? {
        guard status.servers?.parsed == true else { return nil }
        return ImportPreview.read(text, existing: store.servers.map(\.name))
    }

    private var addTitle: String {
        switch preview?.addable.count ?? 0 {
        case 0, 1: "Add"
        case let count: "Add \(count) servers"
        }
    }

    // When the paste wraps its servers, as setup guides do in "mcpServers", says which
    // servers will be added and that the greyed-out wrapper around them is left out. When
    // an entry is not a server, says so whether wrapped or not: the import refuses the
    // whole paste over it, so the note does not promise the others.
    // A key the agents refuse, said as soon as the JSON reads so it can be fixed in the
    // box. Add is held back meanwhile, since the import would refuse the paste over it.
    private var nameProblem: String? {
        guard let servers = status.servers, servers.parsed, !servers.unnamed,
              servers.notServers.isEmpty else { return nil }
        return ServerName.firstProblem(in: servers.names, existing: store.servers.map(\.name))
    }

    // What the paste holds beyond what the app keeps. Said while the JSON reads, and does
    // not hold Add back: the rest of the server is still worth adding.
    private var ignoredNote: String? {
        guard let servers = status.servers, servers.parsed, !servers.unnamed,
              servers.notServers.isEmpty, nameProblem == nil else { return nil }
        return JSONPayload.ignoredNote(servers.ignored)
    }

    private var wrapperNote: String? {
        guard let servers = status.servers else { return nil }
        if servers.unnamed { return JSONPayload.unnamedServerMessage }
        let wrapper = "\"" + servers.wrapper.joined(separator: " › ") + "\""
        let place = servers.wrapper.isEmpty ? "" : " in \(wrapper)"
        switch servers.notServers.count {
        case 0: break
        case 1: return "\"\(servers.notServers[0])\"\(place) needs a \"command\" or a \"url\", so nothing can be added yet."
        default: return "\(servers.notServers.count) entries\(place) need a \"command\" or a \"url\", so nothing can be added yet."
        }
        // The refused name is said on its own, as a warning.
        guard nameProblem == nil, !servers.wrapper.isEmpty else { return nil }
        let names = servers.names
        // Text that does not parse yet is only a guess at what will be added, and Add
        // would refuse it, so the note promises nothing until it does.
        let adds = servers.parsed ? "Adds" : "Will add"
        let until = servers.parsed ? "" : " once the JSON reads"
        switch names.count {
        case 0: return "No servers inside \(wrapper) yet."
        case 1: return "\(adds) \(names[0]) from \(wrapper)\(until). The greyed-out part is left out."
        case 2: return "\(adds) \(names[0]) and \(names[1]) from \(wrapper)\(until). The greyed-out part is left out."
        default: return "\(adds) \(names.count) servers from \(wrapper)\(until). The greyed-out part is left out."
        }
    }

    private static let placeholder = """
    {
      "filesystem": {
        "command": "npx",
        "args": ["-y", "@modelcontextprotocol/server-filesystem", "/path"],
        "env": {}
      }
    }
    """

    var body: some View {
        VStack(spacing: 0) {
            header
                .zIndex(1)

            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.md) {
                    SectionLabel("ENVIRONMENT")
                    ServerEnvironmentPills(tag: $environment)
                    Text("Which diagnoses offer these servers. JSON that names its own \"environment\" keeps it.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline) {
                    SectionLabel("JSON")
                    Spacer(minLength: 0)
                    // Format and the mark it leaves share a place and a glyph, so a click
                    // reads as the link settling into what it did.
                    if status.formatted {
                        Label("Formatted", systemImage: "text.alignleft")
                            .font(Typography.detail.weight(.medium))
                            .foregroundStyle(.secondary)
                            .transition(.fadeIn)
                            .accessibilityLabel("JSON formatted")
                    } else if status.formattable {
                        InlineLink(title: "Format", size: Typography.Size.detail, icon: "text.alignleft") {
                            formatRequest += 1
                        }
                        .transition(.fadeIn)
                        .accessibilityLabel("Format JSON")
                    }
                }
                .motion(Motion.pop, value: status.formatted)
                .motion(Motion.reveal, value: status.formattable)
                VStack(alignment: .leading, spacing: Space.md) {
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(Self.placeholder)
                                .font(Typography.code)
                                .foregroundStyle(.tertiary)
                                .padding(Space.md)
                                .allowsHitTesting(false)
                        }
                        JSONPayloadEditor(text: $text, pasteRequest: pasteRequest,
                                          formatRequest: formatRequest,
                                          onStatus: { status = $0 },
                                          onNothingToPaste: {
                                              error = "The clipboard holds no text to paste."
                                          })
                    }
                    .frame(height: 260)
                    .fieldSurface(cornerRadius: Radius.card)

                    if let wrapperNote {
                        Label(wrapperNote, systemImage: "scope")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                            // A plain fade either way, so it holds under Reduce Motion too.
                            // Leaving is quicker than arriving.
                            .transition(.asymmetric(insertion: .opacity,
                                                    removal: .opacity.animation(Motion.leave)))
                    }
                }
                .motion(Motion.reveal, value: wrapperNote)

                if let preview {
                    VStack(spacing: Space.xs) {
                        ForEach(preview.found) { FoundServerRow(found: $0) }
                    }
                    .transition(.fadeIn)
                }

                VStack(alignment: .leading, spacing: Space.md) {
                    SectionLabel("ALSO ADD TO")
                    HStack(spacing: Space.xl) {
                        ForEach(registries.all, id: \.kind) { entry in
                            Toggle(isOn: alsoAddBinding(entry.kind)) {
                                HStack(spacing: Space.xs) {
                                    Circle().fill(entry.kind.tint)
                                        .frame(width: Space.md, height: Space.md)
                                        .accessibilityHidden(true)
                                    Text(entry.kind.title).font(Typography.body)
                                }
                            }
                            .toggleStyle(.appCheckbox)
                            .disabled(!entry.registry.available)
                            .appTooltip(entry.registry.available
                                        ? "Give \(entry.kind.title) its own copy of each new server"
                                        : "\(entry.kind.title) CLI not found on PATH")
                        }
                    }
                }

                if let ignoredNote {
                    Label(ignoredNote, systemImage: "exclamationmark.triangle")
                        .font(Typography.detail)
                        .foregroundStyle(Theme.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(Motion.leave)))
                }

                if let nameProblem {
                    Label(nameProblem, systemImage: "exclamationmark.triangle")
                        .font(Typography.detail)
                        .foregroundStyle(Theme.deletion)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(Motion.leave)))
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(Typography.detail)
                        .foregroundStyle(Theme.deletion)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(Motion.leave)))
                }
            }
            .motion(Motion.reveal, value: error)
            .motion(Motion.reveal, value: nameProblem)
            .motion(Motion.reveal, value: ignoredNote)
            .motion(Motion.reveal, value: preview)
            .padding(Space.pane)

            SheetFooter(primary: SheetAction(title: addTitle, enabled: !text.isBlank && nameProblem == nil,
                                             shortcut: .defaultAction, action: add),
                        dismiss: sheetDismissal(puttingAway: $showsWhy) { dismiss() }) {
                InlineLink(title: "Paste", size: Typography.Size.body) { pasteRequest += 1 }
            }
        }
        .frame(width: 540)
        .background(Theme.background)
        .onChange(of: text) {
            // Whatever went wrong was about the text before this change.
            error = nil
        }
        .onAppear {
            if pastesOnOpen { pasteRequest += 1 }
        }
    }

    private var header: some View {
        SheetTitle(name: "Add servers", icon: "curlybraces") {
            WhyButton(label: "What you can paste", isOpen: $showsWhy) {
                Text("A server as JSON, for stdio or remote (url) servers. A bare \"name\": { … } map works, and so does the setup snippet for Claude, Cursor or VS Code.")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.pane)
        .headerBand()
    }

    // The new servers go to each chosen agent once they are saved. An agent that cannot
    // hold one of them is skipped for that one, and its row on the page says why.
    private func add() {
        let names = preview?.addable.map(\.name) ?? []
        do {
            try store.importJSON(text, environment: environment)
        } catch {
            self.error = error.localizedDescription
            return
        }
        for name in names {
            guard let server = store.servers.first(where: { $0.name == name }) else { continue }
            for (kind, registry) in registries.all where alsoAddTo.contains(kind) {
                switch registry.copy(of: server) {
                case .notAdded: registry.add(server)
                case .outOfDate: registry.reregister(server)
                case .upToDate, .unsupported, .unavailable: break
                }
            }
        }
        dismiss()
    }

    private func alsoAddBinding(_ kind: AgentKind) -> Binding<Bool> {
        Binding {
            alsoAddTo.contains(kind)
        } set: { on in
            if on { alsoAddTo.insert(kind) } else { alsoAddTo.remove(kind) }
        }
    }
}

// One server the paste holds, as it will be added: its name, its command or URL, and a
// tag that says how it is reached, or what stops it.
private struct FoundServerRow: View {
    let found: ImportPreview.Found

    private var tag: (text: String, ink: Color, wash: Color) {
        switch found.note {
        case .badName: ("Use letters, numbers, - and _", ConcernTone.failed.ink, ConcernTone.failed.wash)
        case .replaces: ("Replaces the one you have", ConcernTone.choice.ink, ConcernTone.choice.wash)
        case .none: (found.remote ? "Remote, HTTP" : "Local, stdio", Theme.secondaryText, Theme.field)
        }
    }

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: found.remote ? "globe" : "server.rack")
                .font(Typography.detail)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(found.name)
                    .font(Typography.body.weight(.semibold))
                    .lineLimit(1)
                Text(found.reach)
                    .font(Typography.data)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.md)
            Text(tag.text)
                .font(Typography.caption.weight(.medium))
                .foregroundStyle(tag.ink)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xxs)
                .background(Capsule().fill(tag.wash))
                .fixedSize()
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(RoundedRectangle(cornerRadius: Radius.control).fill(Theme.sunken))
        .accessibilityElement(children: .combine)
    }
}
