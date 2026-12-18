import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation

package struct AgentUpdatePlan: Equatable, Sendable {
    package let executable: String
    package let arguments: [String]
    package let method: String
    package let releaseURL: URL

    package init(executable: String, arguments: [String], method: String, releaseURL: URL) {
        self.executable = executable
        self.arguments = arguments
        self.method = method
        self.releaseURL = releaseURL
    }

    package var command: String { ([executable] + arguments).map(\.shellQuoted).joined(separator: " ") }

    package static func make(for agent: AgentKind, path: String, resolvedPath: String,
                     claudeChannel: String = "latest",
                     resolve: (String) -> String? = ProcessManager.resolve) -> Self? {
        let channel = claudeChannel == "stable" ? "stable" : "latest"
        let upstream: String = switch agent {
        case .claudeCode: "https://registry.npmjs.org/@anthropic-ai/claude-code/\(channel)"
        case .codex: "https://api.github.com/repos/openai/codex/releases/latest"
        case .copilot: "https://api.github.com/repos/github/copilot-cli/releases/latest"
        case .kiro: "https://prod.download.cli.kiro.dev/stable/latest/manifest.json"
        case .opencode: "https://registry.npmjs.org/@opencode/cli/latest"
        }

        for (directory, kind) in [("/Caskroom/", "cask"), ("/Cellar/", "formula")] {
            guard let range = resolvedPath.range(of: directory) else { continue }
            let prefix = String(resolvedPath[..<range.lowerBound])
            guard let package = resolvedPath[range.upperBound...].split(separator: "/").first,
                  let brew = resolve(prefix + "/bin/brew") else { return nil }
            let allowed: [String] = switch agent {
            case .claudeCode: ["claude-code", "claude-code@latest"]
            case .codex: ["codex"]
            case .copilot: ["copilot-cli"]
            case .kiro: ["kiro-cli"]
            case .opencode: ["opencode", "opencode-v2"]
            }
            guard allowed.contains(String(package)) else { return nil }
            // OpenCode's v2 formula lives in its maker's tap, outside Homebrew's API.
            let endpoint = package == "opencode-v2" ? upstream
                : "https://formulae.brew.sh/api/\(kind)/\(package).json"
            return Self(executable: brew, arguments: ["upgrade", "--\(kind)", String(package)],
                        method: "Homebrew", releaseURL: URL(string: endpoint)!)
        }

        // A bundle installed by Homebrew belongs to its cask. Other bundled binaries
        // belong to the host app's updater.
        guard !resolvedPath.contains(".app/Contents/") else { return nil }

        if let range = resolvedPath.range(of: "/lib/node_modules/") {
            let prefix = String(resolvedPath[..<range.lowerBound])
            let package: String = switch agent {
            case .claudeCode: "@anthropic-ai/claude-code"
            case .codex: "@openai/codex"
            case .copilot: "@github/copilot"
            case .kiro: ""
            case .opencode: "@opencode/cli"
            }
            guard !package.isEmpty,
                  resolvedPath[range.upperBound...].hasPrefix(package + "/"),
                  let npm = resolve(prefix + "/bin/npm") ?? resolve("npm") else { return nil }
            let tag = agent == .claudeCode ? channel : "latest"
            return Self(executable: npm,
                        arguments: ["install", "--global", "--prefix", prefix, "\(package)@\(tag)"],
                        method: "npm", releaseURL: URL(string: "https://registry.npmjs.org/\(package)/\(tag)")!)
        }

        // Other package managers own their layouts too. Do not turn an update into a
        // second installation in a different directory.
        guard !resolvedPath.contains("/node_modules/"), !resolvedPath.contains("/.bun/") else { return nil }
        return Self(executable: path, arguments: [agent == .opencode ? "upgrade" : "update"],
                    method: "\(agent.title)'s updater", releaseURL: URL(string: upstream)!)
    }

    package static func installed(for agent: AgentKind, at path: String) -> Self? {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let settings = agent.configDirectory().appendingPathComponent("settings.json")
        let object = (try? Data(contentsOf: settings)).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        return make(for: agent, path: path, resolvedPath: resolved,
                    claudeChannel: object?["autoUpdatesChannel"] as? String ?? "latest")
    }
}

package enum AgentReleaseReader {
    package static func version(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["prerelease"] as? Bool) != true,
              (object["draft"] as? Bool) != true else { return nil }
        let versions = object["versions"] as? [String: Any]
        guard var version = object["version"] as? String ?? object["tag_name"] as? String
                ?? versions?["stable"] as? String else { return nil }
        if version.hasPrefix("rust-v") { version.removeFirst(6) }
        return AppVersion(version)?.display
    }

    package static func read(_ url: URL, session: URLSession = .shared) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Teya-Code-Station", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              data.count < 4_194_304, let version = version(from: data) else {
            throw UpdateError.message("The release service did not return a version. Try checking again.")
        }
        return version
    }

    package enum UpdateError: LocalizedError {
        case message(String)
        package var errorDescription: String? {
            switch self { case .message(let message): message }
        }
    }
}

// Only says whether the installed CLI is behind its release. Each CLI has its own
// installer and channel, so the update itself is left to the person, with the command
// that fits how the CLI was installed.
@MainActor
@Observable
package final class AgentUpdate {
    package enum Phase: Equatable {
        case idle, checking, failed
    }

    package let agent: AgentKind
    package private(set) var path: String?
    package private(set) var installedVersion: String?
    package private(set) var latestVersion: String?
    package private(set) var plan: AgentUpdatePlan?
    package private(set) var phase = Phase.idle
    package private(set) var problem: String?
    package private(set) var checkedAt: Date?
    // Only a check the person asked for animates the answer.
    package private(set) var announcements = 0

    @ObservationIgnored private let release: @Sendable (URL) async throws -> String
    @ObservationIgnored private let makePlan: (AgentKind, String) -> AgentUpdatePlan?
    @ObservationIgnored private var checkID = UUID()

    package init(_ agent: AgentKind,
         release: @escaping @Sendable (URL) async throws -> String = { try await AgentReleaseReader.read($0) },
         makePlan: @escaping (AgentKind, String) -> AgentUpdatePlan? = AgentUpdatePlan.installed) {
        self.agent = agent
        self.release = release
        self.makePlan = makePlan
    }

    package var isChecking: Bool { phase == .checking }
    package var isUnsupported: Bool { installedVersion.flatMap(agent.isOutdated) == true }
    package var hasUpdate: Bool {
        guard let installedVersion, let latestVersion,
              let installed = Self.comparableVersion(installedVersion),
              let latest = AppVersion(latestVersion) else { return false }
        return installed < latest
    }
    package var isOutOfDate: Bool { hasUpdate || isUnsupported }

    package func check(path: String?, installedVersion: String?, force: Bool = false) async {
        let nextPlan = path.flatMap { makePlan(agent, $0) }
        let changed = self.path != path || self.installedVersion != installedVersion || plan != nextPlan
        guard !isChecking || changed || force else { return }
        let id = UUID()
        checkID = id
        self.path = path
        self.installedVersion = installedVersion
        if changed {
            checkedAt = nil
            latestVersion = nil
            phase = .idle
            problem = nil
        }
        plan = nextPlan
        guard path != nil else { return }
        guard let installedVersion, Self.comparableVersion(installedVersion) != nil else {
            problem = "Could not read the installed version. Check again to see whether an update is available."
            phase = .failed
            return
        }
        guard let plan else { return }
        if !force, let checkedAt, Date().timeIntervalSince(checkedAt) < 21_600 { return }
        phase = .checking
        problem = nil
        do {
            let latest = try await release(plan.releaseURL)
            try Task.checkCancellation()
            guard checkID == id else { return }
            latestVersion = latest
            checkedAt = .now
            phase = .idle
        } catch {
            guard checkID == id else { return }
            if Task.isCancelled { phase = .idle; return }
            problem = "Could not check for updates. Check your connection and try again."
            phase = .failed
        }
        if force { announcements += 1 }
    }

    // A development build of a newer release must never be told an older stable one is newer.
    private static func comparableVersion(_ value: String) -> AppVersion? {
        AppVersion(String(value.prefix { $0.isNumber || $0 == "." }))
    }
}
