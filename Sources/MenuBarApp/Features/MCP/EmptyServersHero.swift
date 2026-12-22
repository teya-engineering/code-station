import SwiftUI
import StationCore

// The page before any server of the app's own: what the hub-and-agents idea is, the two
// ways to add a first server, and the servers the agents already hold, so the page is
// never blank for someone who has been using MCP already.
struct EmptyServersHero: View {
    let heldServers: [AgentConfiguredServer]
    let addServer: () -> Void
    let pasteServer: () -> Void
    let openHeld: (AgentConfiguredServer, AgentKind) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    private static let agents: [AgentKind] = [.claudeCode, .codex, .copilot]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                hero
                    .rises(arrived, step: 0, reduceMotion: reduceMotion)
                if !heldServers.isEmpty {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text("Already in your agents").font(Typography.title)
                            Text("These keep working where they are. Code Station lists them so you can see every server in one place.")
                                .font(Typography.detail)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HeldServerList(servers: heldServers, open: openHeld)
                    }
                    .padding(Space.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface(cornerRadius: Radius.floating)
                    .rises(arrived, step: 1, reduceMotion: reduceMotion)
                }
            }
        }
        .scrollIndicators(.never)
        .onAppear { arrived = true }
    }

    private var hero: some View {
        VStack(spacing: Space.xl) {
            hubPicture
            VStack(spacing: Space.sm) {
                Text("Connect your first server")
                    .font(Typography.display)
                    .accessibilityAddTraits(.isHeader)
                Text("Add a server once and Code Station runs it, then gives Claude Code, Codex and Copilot their own copy, so every agent can use the same tools.")
                    .font(Typography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: HeroMetrics.textWidth)
            }
            HStack(spacing: Space.md) {
                ActionButton(title: "Add server", tone: .green, height: ControlHeight.xl,
                             size: Typography.Size.body, icon: "plus", action: addServer)
                ActionButton(title: "Paste from clipboard", tone: .outlined, height: ControlHeight.xl,
                             size: Typography.Size.body, icon: "doc.on.clipboard", action: pasteServer)
            }
        }
        .padding(Space.xxxl)
        .frame(maxWidth: .infinity)
        .cardSurface(cornerRadius: Radius.floating)
    }

    // The hub on the left and an agent on the end of each line, the same picture the
    // Registered with card draws for a server.
    private var hubPicture: some View {
        HStack(spacing: Space.xxxl) {
            AppMark().frame(width: HeroMetrics.mark, height: HeroMetrics.mark)
            VStack(alignment: .leading, spacing: Space.md) {
                ForEach(Self.agents) { agent in
                    HStack(spacing: Space.sm) {
                        Rectangle()
                            .fill(Theme.border)
                            .frame(width: HeroMetrics.line, height: 1)
                        Circle()
                            .strokeBorder(agent.tint, lineWidth: 2)
                            .frame(width: Space.lg, height: Space.lg)
                        Text(agent.title)
                            .font(Typography.detail)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private enum HeroMetrics {
    static let mark = ControlHeight.xl + Space.xl
    static let line = ControlHeight.xl * 2
    static let textWidth = ControlHeight.xl * 13
}
