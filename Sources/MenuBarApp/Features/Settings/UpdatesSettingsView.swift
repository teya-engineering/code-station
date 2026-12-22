import SwiftUI
import StationCore

// Everything that is behind, in one place: the app itself and the agent CLIs it runs.
// The pane only shows while something is waiting, so it never has to say "all is well".
struct UpdatesSettingsView: View {
    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(SessionRunner.self) private var runner
    @Environment(AppSettings.self) private var settings

    // An agent stays on the page once shown, so checking it again after updating it
    // turns its card to "Up to date" rather than making the card vanish under the click.
    @State private var agents: [AgentKind] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            if let release = appUpdates.availableRelease {
                ChoiceBlock("TEYA CODE STATION") {
                    SettingsCard { AppUpdateRow(release: release) }
                }
                .transition(.fadeIn)
            }
            if !agents.isEmpty {
                ChoiceBlock("AGENTS") {
                    SettingsCard {
                        ForEach(Array(agents.enumerated()), id: \.element) { index, agent in
                            if index > 0 { SettingsRowDivider() }
                            let info = runner.catalog.agentInfo[agent]
                            AgentUpdateView(update: info.update, installedVersion: info.version,
                                            readingVersion: info.isCheckingVersion) {
                                Task { await info.checkForUpdates() }
                            }
                        }
                    }
                }
                .transition(.fadeIn)
            }
        }
        .motion(Motion.reveal, value: appUpdates.availableRelease?.version)
        .motion(Motion.reveal, value: agents)
        .onAppear { keep(outdated) }
        .onChange(of: outdated) { _, now in keep(now) }
    }

    private var outdated: [AgentKind] { PendingUpdates.agents(runner, settings) }

    private func keep(_ outdated: [AgentKind]) {
        agents += outdated.filter { !agents.contains($0) }
    }
}

// What puts the update dot on Settings and the Updates page in its list. An agent whose
// automatic check is off stays out of it, since turning the check off asks not to be told.
enum PendingUpdates {
    @MainActor
    static func agents(_ runner: SessionRunner, _ settings: AppSettings) -> [AgentKind] {
        runner.catalog.agentInfo.outdated { settings.checksForUpdates(for: $0) }.map(\.agent)
    }

    @MainActor
    static func any(_ app: AppUpdateChecker, _ runner: SessionRunner, _ settings: AppSettings) -> Bool {
        app.availableRelease != nil || !agents(runner, settings).isEmpty
    }
}

// The same stages as the banner in the window, told at the pace of a settings row.
private struct AppUpdateRow: View {
    let release: AppUpdateRelease

    @Environment(AppUpdateChecker.self) private var appUpdates
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsNote) private var note

    private var state: AppUpdateInstallState { appUpdates.installState }
    private var installed: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "a development build"
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            IconBadge(icon: icon, tint: tint, side: ControlHeight.lg)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(title)
                    .font(Typography.body.weight(.semibold))
                    .contentTransition(.opacity)
                if case .downloading(let fraction) = state {
                    HStack(spacing: Space.sm) {
                        Meter(fraction: max(0.02, fraction), colour: Theme.accent, height: 5)
                            .frame(maxWidth: 220)
                        Text("\(Int(fraction * 100))%")
                            .font(Typography.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    .transition(.fadeIn)
                } else {
                    Text(message)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: Space.lg)
            buttons
        }
        .padding(Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .motion(Motion.control, value: state.stage)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Teya Code Station update")
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: Space.sm) {
            switch state {
            case .idle:
                if appUpdates.canInstallInPlace {
                    ActionButton(title: "What's new", tone: .outlined, action: openNotes)
                    ActionButton(title: "Update", tone: .green, action: appUpdates.installUpdate)
                } else {
                    ActionButton(title: "View release", tone: .outlined, action: openPage)
                }
            case .downloading:
                EmptyView()
            case .installing:
                LoopSpinner(colour: tint, size: Typography.Size.detail)
            case .ready:
                ActionButton(title: "Restart now", tone: .green, action: appUpdates.relaunch)
            case .failed:
                ActionButton(title: "Download", tone: .outlined, action: openPage)
                ActionButton(title: "Try again", tone: .outlined, action: appUpdates.installUpdate)
            }
        }
        .transition(.fadeIn)
    }

    private func openNotes() {
        appUpdates.openReleaseNotes()
        note("Opened the release notes in your browser", "safari")
    }

    private func openPage() {
        appUpdates.openReleasePage()
        note("Opened the release page in your browser", "safari")
    }

    private var icon: String {
        switch state {
        case .ready: "arrow.clockwise.circle"
        case .failed: "exclamationmark.triangle"
        case .idle, .downloading, .installing: "arrow.down.circle"
        }
    }

    private var tint: Color {
        if case .failed = state { return Theme.warningText }
        return Theme.accent
    }

    private var title: String {
        switch state {
        case .idle: "Version \(release.version) is available"
        case .downloading: "Downloading version \(release.version)"
        case .installing: "Installing version \(release.version)"
        case .ready: "Version \(release.version) is ready"
        case .failed: "The update could not be installed"
        }
    }

    private var message: String {
        switch state {
        case .idle where appUpdates.canInstallInPlace:
            "You have \(installed). Download and install it here, then restart when it suits you."
        case .idle:
            "You have \(installed). Download the signed update from its release page."
        case .downloading:
            ""
        case .installing:
            "Checking the signature and swapping the app."
        case .ready:
            "Restart to finish. Anything still running will be stopped."
        case .failed(let reason):
            reason
        }
    }
}
