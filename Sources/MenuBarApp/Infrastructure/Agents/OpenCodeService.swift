import Foundation

// What `opencode` says about its providers and models. Both are plain commands that
// print and exit. They run with `--standalone`, since without it OpenCode starts a shared
// background service that stays running after the command is done.
enum OpenCodeCLI {
    // OpenCode is not signed in to one account. It reaches models through the providers
    // connected to it, and with none it still runs OpenCode's own free models.
    struct Account: Equatable, Sendable {
        var providers: [String]

        var summary: String {
            providers.isEmpty ? "No provider connected · OpenCode's free models only"
                : providers.joined(separator: ", ")
        }
    }

    enum AccountReading: Equatable, Sendable {
        case read(Account)
        // The answer could not be read. The CLI's own words come along, so the account
        // row can show what it said rather than guess.
        case unknown(String?)
    }

    static func account(at path: String, searchPath: String) async -> AccountReading {
        guard let output = await run(path, ["auth", "list", "--format", "json", "--standalone"],
                                     searchPath: searchPath) else { return .unknown(nil) }
        guard output.succeeded, let account = account(in: Data(output.output.utf8)) else {
            let said = [output.errorOutput, output.output].joined(separator: "\n")
                .split(whereSeparator: \.isNewline).map { String($0).trimmed }.first { !$0.isEmpty }
            return .unknown(said)
        }
        return .read(account)
    }

    // The connected providers, by whatever name each entry gives. Secrets are never read.
    static func account(in data: Data) -> Account? {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        var seen = Set<String>()
        let names = rows.compactMap { row -> String? in
            if let name = (row as? String)?.trimmed, !name.isEmpty { return name }
            guard let fields = row as? [String: Any] else { return nil }
            return ["name", "provider", "integration", "id"].lazy
                .compactMap { (fields[$0] as? String)?.trimmed }.first { !$0.isEmpty }
        }.filter { seen.insert($0).inserted }
        return Account(providers: names)
    }

    static func models(at path: String, searchPath: String) async -> [ModelChoice.Option]? {
        guard let output = await run(path, ["models", "--standalone"], searchPath: searchPath),
              output.succeeded else { return nil }
        return options(in: output.output)
    }

    // `opencode models` prints one "provider/model" per line.
    static func options(in text: String) -> [ModelChoice.Option]? {
        var seen = Set<String>()
        let options = text.split(whereSeparator: \.isNewline).compactMap { line -> ModelChoice.Option? in
            let id = String(line).trimmed
            guard let slash = id.firstIndex(of: "/"), !id.contains(" "),
                  seen.insert(id).inserted else { return nil }
            let provider = String(id[..<slash])
            let model = String(id[id.index(after: slash)...])
            guard !provider.isEmpty, !model.isEmpty else { return nil }
            return ModelChoice.Option(id: id, title: KiroCLI.title(of: model),
                                      detail: provider == "opencode" ? "Served by OpenCode."
                                          : "Through \(provider).")
        }
        return options.isEmpty ? nil : options
    }

    // "opencode v2.2.5" reads as "2.2.5".
    static func version(in output: String) -> String? {
        output.split(whereSeparator: \.isNewline).first?
            .split(separator: " ").last
            .map { $0.hasPrefix("v") ? String($0.dropFirst()) : String($0) }
    }

    private static func run(_ path: String, _ arguments: [String],
                            searchPath: String) async -> CommandRunner.Output? {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath
        environment["OPENCODE_DISABLE_AUTOUPDATE"] = "1"
        return try? await CommandRunner.run(executable: path, arguments: arguments,
                                            environment: environment,
                                            timeout: .seconds(30), outputByteLimit: 1_048_576)
    }
}
