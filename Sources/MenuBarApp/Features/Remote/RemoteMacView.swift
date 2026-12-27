import SwiftUI
import StationCore

// The sessions on another machine. Before a link is up it is a short form: where to reach the
// other machine and the token it shows. Once the link is up it is the other machine's
// list of sessions beside the one that is open.
struct RemoteMacView: View {
    @Environment(RemoteEngineLink.self) private var link
    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            header
            statusStrip
            ZStack {
                if link.status == .connected {
                    HStack(spacing: 0) {
                        RemoteSessionList()
                            .frame(width: RemoteMetrics.listWidth)
                        Hairline(Theme.hairline, axis: .vertical)
                        RemoteSessionPane()
                    }
                    .transition(.headerPage(reduceMotion: reduceMotion))
                } else {
                    RemoteConnectForm()
                        .transition(.fadeIn)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.background)
        .motion(Motion.reveal, value: link.status == .connected)
    }

    private var header: some View {
        SheetTitle(name: "Other Machine", icon: "desktopcomputer", font: Typography.display) {
            if link.status == .connected {
                ActionButton(title: "Disconnect", tone: .outlined, height: ControlHeight.md,
                             icon: "bolt.horizontal.circle") {
                    link.disconnect()
                }
                .transition(.fadeIn)
            }
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand()
        .motion(Motion.control, value: link.status == .connected)
    }

    private var statusStrip: some View {
        HStack(spacing: Space.md) {
            StatusCaps(text: Self.word(link.status), tint: Self.tint(link.status))
                .contentTransition(.opacity)
            let host = settings.remoteMacSSHHost.trimmed
            if !host.isEmpty {
                StatusDot()
                StatusValue(text: host)
            }
            if link.status == .connected {
                StatusRule()
                StatusValue(text: Self.counted(link.projects.flatMap(\.sessions).count))
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .statusBand(padding: Space.xxxl)
        .motion(Motion.control, value: link.status)
    }

    static func word(_ status: RemoteEngineLink.Status) -> String {
        switch status {
        case .off: "NOT CONNECTED"
        case .connecting: "CONNECTING"
        case .connected: "CONNECTED"
        case .failed: "COULD NOT CONNECT"
        }
    }

    static func tint(_ status: RemoteEngineLink.Status) -> Color? {
        switch status {
        case .off, .connecting: nil
        case .connected: Theme.dotOnText
        case .failed: Theme.warningText
        }
    }

    private static func counted(_ sessions: Int) -> String {
        sessions == 1 ? "1 session" : "\(sessions) sessions"
    }
}

// Where to reach the other machine. The host and the address are kept for next time. The
// token is not, since the other machine makes a new one each time its socket opens.
private struct RemoteConnectForm: View {
    @Environment(RemoteEngineLink.self) private var link
    @Environment(AppSettings.self) private var settings
    @State private var token = ""

    var body: some View {
        @Bindable var settings = settings
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Connect to another machine")
                        .font(Typography.title)
                    Text("On another machine, turn on Let other clients connect in Settings, Remote. On a Linux server, run station-engine, which saves them in engine.json. Then copy the address and token here.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledField("SSH host", note: "Signs in with your SSH key or agent. Leave empty for a tunnel you opened yourself.") {
                    TextField("me@studio.local", text: $settings.remoteMacSSHHost)
                        .appTextField()
                }
                LabeledField("Address") {
                    TextField("ws://127.0.0.1:…/socket/…", text: $settings.remoteMacAddress)
                        .appTextField()
                        .font(Typography.data)
                }
                LabeledField("Token") {
                    SecureField("Paste the token", text: $token)
                        .appTextField()
                        .onSubmit(connect)
                }
                if case .failed(let message) = link.status {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(Typography.detail)
                        .foregroundStyle(Theme.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.fadeIn)
                }
                HStack(spacing: Space.md) {
                    if link.status == .connecting {
                        LoopSpinner()
                        Text("Connecting…")
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                            .transition(.fadeIn)
                    }
                    Spacer(minLength: 0)
                    ActionButton(title: "Connect", tone: .green, icon: "bolt.horizontal",
                                 keyboardShortcut: .defaultAction, action: connect)
                        .disabled(link.status == .connecting)
                }
            }
            .padding(Space.card)
            .cardSurface()
            .frame(maxWidth: FormMetrics.dialogWidth)
            .padding(Space.pane)
            .frame(maxWidth: .infinity)
            .motion(Motion.reveal, value: link.status)
        }
    }

    private func connect() {
        guard link.status != .connecting else { return }
        Task {
            await link.connect(address: settings.remoteMacAddress, token: token,
                               sshHost: settings.remoteMacSSHHost)
        }
    }
}

// The other machine's sessions, grouped by project the way its own sidebar groups them.
private struct RemoteSessionList: View {
    @Environment(RemoteEngineLink.self) private var link

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xs) {
                ForEach(link.projects.filter { !$0.sessions.isEmpty }, id: \.id) { project in
                    SectionRule(project.name.uppercased(), dot: Theme.projectTint(for: project.name).colour)
                        .padding(.top, Space.lg)
                        .padding(.horizontal, Space.xs)
                    ForEach(project.sessions, id: \.id) { row in
                        RemoteSessionRowView(row: current(row),
                                             selected: (link.session?.sessionID ?? link.opening) == row.id) {
                            link.open(row.id)
                        }
                    }
                }
                if link.projects.allSatisfy(\.sessions.isEmpty) {
                    Text("The other machine has no sessions yet.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .padding(Space.lg)
                }
            }
            .padding(Space.md)
            .motion(Motion.reveal, value: link.projects.map(\.id))
        }
        .background(Theme.sidebar)
    }

    // The other machine only sends the list to a client that is on it, so while a session is
    // open its row would keep the title and state it had when it was opened. The open
    // session's header is always current, so the row reads from that instead.
    private func current(_ row: RemoteSessionRow) -> RemoteSessionRow {
        guard let session = link.session, session.sessionID == row.id else { return row }
        let header = session.header
        return RemoteSessionRow(id: row.id, title: header.title, agent: row.agent,
                                workspace: row.workspace, branch: header.branch ?? row.branch,
                                state: header.state, conversation: row.conversation, kind: row.kind,
                                lastActivity: max(row.lastActivity, header.since),
                                added: header.added, removed: header.removed)
    }
}

private struct RemoteSessionRowView: View {
    let row: RemoteSessionRow
    let selected: Bool
    let open: () -> Void

    var body: some View {
        let tone = SessionTone(remoteWord: row.state)
        Button(action: open) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.sm) {
                    StateLight(tone: tone)
                    Text(row.title)
                        .font(Typography.body.weight(selected ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if row.added > 0 || row.removed > 0 {
                        DiffPair(added: row.added, removed: row.removed)
                    }
                }
                HStack(spacing: Space.xs) {
                    Text(row.agent)
                    if let branch = row.branch {
                        StatusDot()
                        Text(branch).font(Typography.data).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Text(RelativeTime.short(row.lastActivity))
                }
                .font(Typography.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(selected ? Theme.field : .clear))
            .contentShape(Rectangle())
            .motion(Motion.control, value: selected)
        }
        .buttonStyle(.plain)
        .hoverFill(active: !selected)
        .motion(Motion.control, value: selected)
        .accessibilityLabel("\(row.title), \(tone.word.lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// The row in the sidebar that opens the page, under Home.
struct SidebarRemoteMacRow: View {
    let isSelected: Bool
    let select: () -> Void

    @Environment(RemoteEngineLink.self) private var link

    var body: some View {
        Button(action: select) {
            HStack(spacing: Space.md) {
                Image(systemName: "desktopcomputer")
                    .font(Typography.label)
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                Text("Other Machine")
                    .font(Typography.label)
                Spacer(minLength: 0)
                Text(RemoteMacView.word(link.status))
                    .font(Typography.caps)
                    .foregroundStyle(RemoteMacView.tint(link.status) ?? .secondary)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, Space.lg)
            .frame(height: ControlHeight.lg)
            .background(RoundedRectangle(cornerRadius: Radius.control)
                .fill(isSelected ? Theme.field : .clear))
            .contentShape(Rectangle())
            .motion(Motion.control, value: isSelected)
        }
        .buttonStyle(.plain)
        .hoverFill(active: !isSelected)
        .motion(Motion.control, value: link.status)
        .motion(Motion.control, value: isSelected)
        .accessibilityLabel("Other Machine")
        .accessibilityValue(RemoteMacView.word(link.status).lowercased())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension SessionTone {
    // The other machine sends the word its own rows wear.
    init(remoteWord word: String) {
        switch word {
        case "RUNNING": self = .running
        case "WAITING": self = .waiting
        case "NEEDS YOU": self = .needsYou
        default: self = .idle
        }
    }
}
