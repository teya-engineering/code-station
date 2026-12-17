import Foundation
import Observation

// What the app knows about one agent CLI: whether it is installed, which version it is
// and who it is signed in as. Claude Code and Codex keep their sign-in in a file, which
// is read on the spot so the answer is there at once. The other agents have to be asked,
// and every version needs a process, so those arrive when they arrive.
@MainActor
@Observable
package final class AgentInfo {
    package struct Account: Equatable, Sendable {
        // Who is signed in, worded for one line of text.
        package var summary: String?
        package var plan: String?

        package init(summary: String? = nil, plan: String? = nil) {
            self.summary = summary
            self.plan = plan
        }
    }

    package enum AccountReading: Sendable {
        case signedIn(Account)
        case signedOut
        // The agent could not say. The problem is what to show in place of a guess.
        case unknown(problem: String?)
    }

    package let agent: AgentKind
    package let update: AgentUpdate
    package private(set) var path: String?
    package private(set) var version: String?
    package private(set) var account: Account?
    package private(set) var isCheckingVersion = false
    package private(set) var versionCheckFailed = false
    package private(set) var isCheckingAccount = false
    package private(set) var accountCheckFailed = false
    package private(set) var accountProblem: String?
    // Only Codex hands its usage to whoever asks its CLI.
    package private(set) var usage: CodexUsage?
    package private(set) var isRefreshingUsage = false
    @ObservationIgnored private var checks: [Task<Void, Never>] = []

    // Making one costs nothing, since a view makes a spare each time it is redrawn.
    // Whoever keeps it calls refresh to look the agent up.
    package init(_ agent: AgentKind) {
        self.agent = agent
        update = AgentUpdate(agent)
    }

    package func refresh(readingUsage: Bool = false, readingUpdates: Bool = false) {
        checks.forEach { $0.cancel() }
        checks = []
        path = ProcessManager.resolve(agent.command)
        version = nil
        versionCheckFailed = false
        accountCheckFailed = false
        accountProblem = nil
        usage = nil
        isRefreshingUsage = false

        let asksForAccount: Bool
        switch agent {
        case .claudeCode: (account, asksForAccount) = (Self.claudeAccountOnFile(), false)
        case .codex: (account, asksForAccount) = (Self.codexAccountOnFile(), false)
        case .copilot, .kiro, .opencode: (account, asksForAccount) = (nil, true)
        }
        isCheckingVersion = path != nil
        isCheckingAccount = path != nil && asksForAccount
        guard let path else { return }

        let agent = agent
        let searchPath = ProcessManager.searchPath
        checks.append(Task {
            let version = await cliVersion(at: path, searchPath: searchPath)
                .flatMap { Self.version(in: $0, of: agent) }
            guard !Task.isCancelled else { return }
            self.version = version
            self.versionCheckFailed = version == nil
            self.isCheckingVersion = false
            if readingUpdates {
                await update.check(path: path, installedVersion: version)
            }
        })
        if asksForAccount {
            checks.append(Task {
                let reading = await Self.askForAccount(of: agent, at: path, searchPath: searchPath)
                guard !Task.isCancelled else { return }
                switch reading {
                case .signedIn(let account): self.account = account
                case .signedOut: break
                case .unknown(let problem):
                    self.accountCheckFailed = true
                    self.accountProblem = problem
                }
                self.isCheckingAccount = false
            })
        }
        if readingUsage, agent == .codex, account != nil {
            isRefreshingUsage = true
            checks.append(Task {
                let usage = await CodexUsageReader.read(at: path, searchPath: searchPath)
                guard !Task.isCancelled else { return }
                self.usage = usage
                self.isRefreshingUsage = false
            })
        }
    }

    package var readiness: AgentReadiness {
        AgentReadiness(installed: path != nil, signedIn: account != nil,
                       checking: isCheckingVersion || isCheckingAccount,
                       failed: versionCheckFailed || accountCheckFailed)
    }

    package func checkForUpdates() async {
        guard !isCheckingVersion, !update.isChecking, let path else { return }
        isCheckingVersion = true
        let output = await cliVersion(at: path, searchPath: ProcessManager.searchPath)
        version = output.flatMap { Self.version(in: $0, of: agent) }
        versionCheckFailed = version == nil
        isCheckingVersion = false
        await update.check(path: path, installedVersion: version, force: true)
    }

    // Leaves the account and the version shown in Settings alone, so it can run at any
    // time without making Settings flicker back to "checking".
    package func checkForUpdatesQuietly() async {
        guard !isCheckingVersion, !update.isChecking,
              let path = path ?? ProcessManager.resolve(agent.command) else { return }
        let agent = agent
        let version = await cliVersion(at: path, searchPath: ProcessManager.searchPath)
            .flatMap { Self.version(in: $0, of: agent) }
        guard !Task.isCancelled else { return }
        await update.check(path: path, installedVersion: version)
    }

    // Nil until the answer is in. A check that could not reach the agent says nothing
    // either way about the sign-in.
    package var signedIn: Bool? {
        path == nil || isCheckingAccount || accountCheckFailed ? nil : account != nil
    }

    // MARK: - Version

    // Each CLI words its version line its own way, and the number is the part worth
    // keeping: "2.1.220 (Claude Code)", "codex-cli 0.52.0", "GitHub Copilot CLI 1.0.83."
    // above a line about updates, and "kiro-cli 3.5.0".
    package static func version(in output: String, of agent: AgentKind) -> String? {
        let firstLine = output.split(whereSeparator: \.isNewline).first
        switch agent {
        case .claudeCode:
            return firstLine?.split(separator: " ").first.map(String.init)
        case .codex:
            return firstLine?.split(separator: " ").last.map(String.init)
        case .copilot:
            return firstLine?.split(separator: " ").last
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        case .kiro:
            return firstLine?.split(separator: " ").last.map(String.init)
        case .opencode:
            return OpenCodeCLI.version(in: output)
        }
    }

    // MARK: - Asking the agent

    // Copilot keeps its sign-in in the system keychain or takes it from the gh CLI, Kiro
    // keeps it in its own database, and OpenCode has no single account, only the
    // providers connected to it. With none it still runs its free models, so an OpenCode
    // reading that worked always counts as signed in.
    private nonisolated static func askForAccount(of agent: AgentKind, at path: String,
                                                  searchPath: String) async -> AccountReading {
        switch agent {
        case .claudeCode, .codex:
            return .signedOut
        case .copilot:
            guard let status = await CopilotServer.authStatus(at: path, searchPath: searchPath) else {
                return .unknown(problem: nil)
            }
            return status.isAuthenticated ? .signedIn(Account(summary: status.summary)) : .signedOut
        case .kiro:
            switch await KiroCLI.account(at: path, searchPath: searchPath) {
            case .signedIn(let account): return .signedIn(Account(summary: account.summary))
            case .signedOut: return .signedOut
            case .unknown(let said):
                return .unknown(problem: "Could not read the sign-in"
                    + (said.map { ": \($0)" } ?? ". Refresh to ask Kiro again."))
            }
        case .opencode:
            switch await OpenCodeCLI.account(at: path, searchPath: searchPath) {
            case .read(let account): return .signedIn(Account(summary: account.summary))
            case .unknown(let said):
                return .unknown(problem: "Could not read the providers"
                    + (said.map { ": \($0)" } ?? ". Refresh to ask OpenCode again."))
            }
        }
    }

    // MARK: - Claude Code's file

    private static func claudeAccountOnFile() -> Account? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = obj["oauthAccount"] as? [String: Any],
              let email = oauth["emailAddress"] as? String else { return nil }
        let name = oauth["displayName"] as? String
        return Account(summary: name.map { "\($0) · \(email)" } ?? email,
                       plan: claudePlanName(oauth["organizationType"] as? String))
    }

    private static func claudePlanName(_ type: String?) -> String? {
        switch type {
        case "claude_max": "Claude Max"
        case "claude_pro": "Claude Pro"
        case "claude_team": "Claude Team"
        case "claude_enterprise": "Claude Enterprise"
        default: type?.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    // MARK: - Codex's file

    // Codex's sign-in lives in ~/.codex/auth.json: a ChatGPT login leaves OAuth tokens
    // there, an API-key login leaves the key, and the account details ride inside the id
    // token's claims.
    private static func codexAccountOnFile() -> Account? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return codexAccount(from: obj)
    }

    // Split from the file read so the parsing is testable.
    package static func codexAccount(from obj: [String: Any]) -> Account? {
        if let tokens = obj["tokens"] as? [String: Any],
           let idToken = tokens["id_token"] as? String,
           let claims = claims(fromJWT: idToken) {
            let auth = claims["https://api.openai.com/auth"] as? [String: Any]
            let email = claims["email"] as? String
            return Account(summary: email.map { "ChatGPT login · \($0)" } ?? "ChatGPT login",
                           plan: codexPlanName(auth?["chatgpt_plan_type"] as? String))
        }
        if let key = obj["OPENAI_API_KEY"] as? String, !key.isEmpty {
            return Account(summary: "API key")
        }
        return nil
    }

    // The middle piece of a JWT is the claims, base64url-encoded JSON. No signature
    // check: this is the CLI's own file being read back, not something to verify.
    private static func claims(fromJWT token: String) -> [String: Any]? {
        let pieces = token.split(separator: ".")
        guard pieces.count == 3 else { return nil }
        var body = String(pieces[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while body.count % 4 != 0 { body += "=" }
        guard let data = Data(base64Encoded: body) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func codexPlanName(_ type: String?) -> String? {
        switch type {
        case "plus": "ChatGPT Plus"
        case "pro": "ChatGPT Pro"
        case "team": "ChatGPT Team"
        case "free": "Free"
        default: type?.capitalized
        }
    }
}

// One info object for each agent, for a screen that shows them all.
@MainActor
package struct AgentInfoSet {

    package init() {
    }
    private let all = AgentKind.allCases.map { AgentInfo($0) }

    package subscript(agent: AgentKind) -> AgentInfo {
        // Built from every case, so the agent asked for is always among them.
        all.first { $0.agent == agent }!
    }

    package func refresh(readingUsage: Bool = false, readingUpdates: (AgentKind) -> Bool = { _ in false }) {
        all.forEach { $0.refresh(readingUsage: readingUsage, readingUpdates: readingUpdates($0.agent)) }
    }

    // The agents worth a word outside Settings: too old to run, or behind their release.
    // An agent whose automatic check is off stays quiet here, even when a check started
    // in Settings found it behind, since turning the check off asks not to be told.
    package func outdated(announcing announces: (AgentKind) -> Bool) -> [AgentUpdate] {
        all.map(\.update).filter { $0.path != nil && $0.isOutOfDate && announces($0.agent) }
    }

    // The CLIs update themselves, so the version is read again on every pass. Each
    // release service is only asked once its last answer has gone stale.
    package func keepCheckingForUpdates(every interval: Duration = .seconds(3_600),
                                checks: (AgentKind) -> Bool) async {
        while !Task.isCancelled {
            for info in all where checks(info.agent) { await info.checkForUpdatesQuietly() }
            try? await Task.sleep(for: interval)
        }
    }

    package var readiness: [AgentKind: AgentReadiness] {
        Dictionary(uniqueKeysWithValues: all.map { ($0.agent, $0.readiness) })
    }
}

// Runs "<cli> --version" and hands back the line it printed.
package nonisolated func cliVersion(at path: String, searchPath: String) async -> String? {
    let env = ProcessManager.environment(searchPath: searchPath)
    guard let output = try? await CommandRunner.run(
        executable: path,
        arguments: ["--version"],
        environment: env,
        timeout: .seconds(5),
        outputByteLimit: 65_536
    ), output.succeeded else { return nil }
    let trimmed = output.output.trimmed
    return trimmed.isEmpty ? nil : trimmed
}
