import SwiftUI
import StationCore

// Every Grafana server is the same mcp-grafana launch pointed at a different instance, so
// it is added from four fields rather than pasted as JSON. The name comes from the scope
// and environment, since the app reads both back out of it.
struct AddGrafanaServerView: View {
    @Environment(ConfigStore.self) private var store
    @Environment(ClaudeCodeManager.self) private var claude
    @Environment(CodexCodeManager.self) private var codex
    @Environment(CopilotCodeManager.self) private var copilot
    @Environment(\.dismiss) private var dismiss

    @State private var url = ""
    @State private var scope = ""
    @State private var environment = ""
    @State private var token = ""
    @State private var error: String?
    @State private var showsWhy = false
    @State private var alsoAddTo: Set<AgentKind> = [.claudeCode, .codex, .copilot]

    private var registries: AgentRegistries {
        AgentRegistries(claude: claude, codex: codex, copilot: copilot)
    }

    private var name: String? {
        let scope = scope.trimmed, environment = environment.trimmed
        guard Grafana.problem(scope: scope, environment: environment) == nil else { return nil }
        return Grafana.serverName(scope: scope, environment: environment)
    }

    // Said as soon as the scope or environment is typed wrong. An empty field is not a
    // problem yet, only a field still to fill.
    private var nameProblem: String? {
        let scope = scope.trimmed, environment = environment.trimmed
        guard !scope.isEmpty, !environment.isEmpty else { return nil }
        if let problem = Grafana.problem(scope: scope, environment: environment) { return problem }
        let name = Grafana.serverName(scope: scope, environment: environment)
        return store.servers.contains { $0.name == name } ? "You already have \(name)." : nil
    }

    private var complete: Bool {
        name != nil && nameProblem == nil && !url.isBlank && !token.isBlank
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(name: "Add a Grafana server", icon: "chart.xyaxis.line") {
                WhyButton(label: "What this adds", isOpen: $showsWhy) {
                    Text("A local server that runs \(Grafana.command) against one Grafana instance. The \(Grafana.command) command must be on your PATH. Add one server for each instance you want your agents to query.")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.pane)
            .headerBand()
            .zIndex(1)

            VStack(alignment: .leading, spacing: Space.xl) {
                LabeledField("Grafana address") {
                    TextField("https://grafana.example.com", text: $url)
                        .appTextField()
                        .font(Typography.data)
                }

                HStack(alignment: .top, spacing: Space.lg) {
                    LabeledField("Scope") {
                        TextField("edge", text: $scope)
                            .appTextField()
                    }
                    LabeledField("Environment") {
                        TextField("prd", text: $environment)
                            .appTextField()
                    }
                }

                LabeledField("Service account token") {
                    SecureField("Paste the token", text: $token)
                        .appTextField()
                        .onSubmit { if complete { add() } }
                }

                if let nameProblem {
                    Label(nameProblem, systemImage: "exclamationmark.triangle")
                        .font(Typography.detail)
                        .foregroundStyle(Theme.deletion)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(Motion.leave)))
                } else if let name {
                    Label("Adds \(name)", systemImage: "chart.xyaxis.line")
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                        .transition(.asymmetric(insertion: .opacity,
                                                removal: .opacity.animation(Motion.leave)))
                }

                AlsoAddToPicker(registries: registries, selection: $alsoAddTo)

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
            .motion(Motion.reveal, value: nameProblem)
            .motion(Motion.reveal, value: name)
            .motion(Motion.reveal, value: error)
            .padding(Space.pane)

            SheetFooter(primary: SheetAction(title: "Add", enabled: complete,
                                             shortcut: .defaultAction, action: add),
                        dismiss: sheetDismissal(puttingAway: $showsWhy) { dismiss() })
        }
        .frame(width: 480)
        .background(Theme.background)
        // Whatever went wrong was about the fields before this change.
        .onChange(of: [url, scope, environment, token]) { error = nil }
    }

    private func add() {
        do {
            let id = try store.addGrafana(scope: scope, environment: environment, url: url, token: token)
            if let server = store.servers.first(where: { $0.id == id }) {
                registries.giveCopies(of: server, to: alsoAddTo)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
