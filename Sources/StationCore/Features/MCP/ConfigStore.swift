import Foundation
import Observation

@MainActor
@Observable
package final class ConfigStore {
    package private(set) var servers: [Server] = []
    package var selectedID: Server.ID?
    package private(set) var lastModified: Date?
    // Set when the file exists but could not be parsed. While true, saving is blocked
    // so a file we can't read is never overwritten with an empty config.
    package private(set) var loadError: String?
    package private(set) var saveError: String?

    package let configURL: URL
    private let files: PersistentFileClient
    private var hasUnsavedChanges = false

    package init(configURL: URL? = nil, files: PersistentFileClient = .live) {
        self.configURL = configURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/mcp/config.json")
        self.files = files
        load()
    }

    package var selected: Server? { servers.first { $0.id == selectedID } }

    // MARK: - Loading

    package func load() {
        // An edit whose write failed goes out first, so reloading does not read a stale
        // file and lose it.
        guard loadError != nil || flushPendingSave() else { return }

        let data: Data?
        do {
            data = try files.readIfPresent(configURL)
        } catch {
            loadError = PersistentFile.loadMessage(for: configURL, error: error)
            return
        }

        // No file yet is a normal empty state; a present-but-unreadable file is not.
        guard let data else {
            servers = []
            selectedID = nil
            lastModified = nil
            loadError = nil
            saveError = nil
            hasUnsavedChanges = false
            return
        }

        let file: ConfigFile
        do {
            file = try PersistentFile.makeDecoder().decode(ConfigFile.self, from: data)
        } catch {
            // Keep whatever we already have and refuse to overwrite the file.
            loadError = PersistentFile.decodeMessage(for: configURL, error: error)
            return
        }

        loadError = nil
        saveError = nil
        hasUnsavedChanges = false
        servers = file.mcpServers
            .map { name, entry in server(named: name, from: entry) }
            .sorted { $0.name < $1.name }

        lastModified = (try? FileManager.default.attributesOfItem(atPath: configURL.path)[.modificationDate]) as? Date
        if selected == nil { selectedID = servers.first?.id }
    }

    // A file written before servers carried a tag says nothing about the environment, so
    // one is read out of the Grafana naming convention instead. That guess is written
    // back on the next save, and after that the file is the only thing that decides.
    private func server(named name: String, from entry: ConfigFile.Entry,
                        environment: String? = nil) -> Server {
        Server(
            name: name,
            environmentTag: entry.environment
                ?? environment
                ?? Grafana.environment(from: name)
                ?? "",
            command: entry.command,
            args: entry.args ?? [],
            url: entry.url,
            type: entry.type,
            env: orderedEnv(entry.env ?? [:]),
            headers: orderedEnv(entry.headers ?? [:]),
            // Only a remote server signs in, and only a remote one shows the client to edit.
            oauth: entry.command == nil ? entry.oauth?.normalized : nil,
            disabled: entry.disabled ?? false
        )
    }

    // Non-secret vars first (so GRAFANA_URL sits above the token), then alphabetical.
    private func orderedEnv(_ dict: [String: String]) -> [EnvVar] {
        dict.map { EnvVar(key: $0.key, value: $0.value) }
            .sorted { a, b in
                if a.isSecret != b.isSecret { return !a.isSecret }
                return a.key < b.key
            }
    }

    // MARK: - Saving

    // Writes out an edit whose write failed, so readers of the file and the app's last
    // moments see what is on screen.
    @discardableResult
    package func flushPendingSave() -> Bool {
        guard hasUnsavedChanges else { return true }
        return save()
    }

    @discardableResult
    package func save() -> Bool {
        hasUnsavedChanges = true
        // Never overwrite a file we could not read in the first place.
        guard loadError == nil else {
            saveError = "Changes were not saved because the existing MCP config could not be loaded."
            return false
        }
        guard let data = Self.mcpConfigurationData(
            from: servers, allowing: servers.map(\.name)) else {
            saveError = "The MCP config could not be encoded."
            return false
        }

        do {
            try files.write(data, configURL)
            hasUnsavedChanges = false
            saveError = nil
            lastModified = Date()
            return true
        } catch {
            saveError = PersistentFile.saveMessage(for: configURL, error: error)
            return false
        }
    }

    // The environment tag is this app's own bookkeeping. It belongs in this app's file,
    // where an empty value has to be written out so a deliberate "every environment" is
    // not read back as a server nobody has tagged yet. It is left out of the copy handed
    // to an agent, which should only ever see the keys its own loader expects.
    package nonisolated static func mcpConfigurationData(from servers: [Server],
                                                 allowing names: [String],
                                                 taggingEnvironments: Bool = true) -> Data? {
        let allowed = Set(names)
        var map: [String: ConfigFile.Entry] = [:]
        for server in servers where allowed.contains(server.name) {
            let env = EnvVar.values(server.env)
            let headers = EnvVar.values(server.headers)
            map[server.name] = ConfigFile.Entry(
                command: server.command,
                args: server.command != nil ? server.args : nil,
                url: server.url,
                type: server.type,
                env: env.isEmpty ? nil : env,
                headers: headers.isEmpty ? nil : headers,
                oauth: server.oauth,
                disabled: server.disabled ? true : nil,
                environment: taggingEnvironments ? server.environmentTag : nil
            )
        }

        return try? PersistentFile.makeEncoder().encode(ConfigFile(mcpServers: map))
    }

    // The file is always written pretty-printed with clean URLs, so show it verbatim.
    package var rawJSON: String {
        flushPendingSave()
        return (try? String(contentsOf: configURL, encoding: .utf8)) ?? "{\n  \"mcpServers\": {}\n}"
    }

    // MARK: - Mutations

    package func upsert(preset: SiteDefaults.MCP.Preset,
                environmentValues: [String: String] = [:],
                headerValues: [String: String] = [:]) {
        let name = preset.name
        // The sheet says why and does not offer Add, so this only stops a caller that
        // skipped it.
        guard ServerName.isValid(name) else { return }
        var server = Server(
            name: name,
            environmentTag: preset.environmentTag,
            command: preset.command,
            args: preset.args ?? [],
            url: preset.url,
            type: preset.type,
            env: preset.env?.map {
                EnvVar(key: $0.key, value: environmentValues[$0.key] ?? $0.value)
            } ?? [],
            headers: preset.headers?.map {
                EnvVar(key: $0.key, value: headerValues[$0.key] ?? $0.value)
            } ?? [],
            disabled: false)
        if let i = servers.firstIndex(where: { $0.name == name }) {
            // A preset has no OAuth client, and the one set by hand belongs to the
            // provider's address, so it stays while the address does.
            if server.isRemote, servers[i].url == server.url { server.oauth = servers[i].oauth }
            servers[i] = server
        } else {
            servers.append(server)
            servers.sort { $0.name < $1.name }
        }
        selectedID = name
        save()
    }

    package func setEnvironment(_ tag: String, for id: Server.ID) {
        guard let i = servers.firstIndex(where: { $0.id == id }),
              servers[i].environmentTag != tag else { return }
        servers[i].environmentTag = tag
        save()
    }

    // Import one or more servers pasted as JSON, either as a bare { "<name>": { ... } } map
    // or nested the way another tool keeps it. The chosen environment covers every server
    // in the paste that does not name one itself.
    @discardableResult
    package func importJSON(_ text: String, environment: String? = nil) throws -> Int {
        guard !text.isBlank else { throw ImportError("Paste a server JSON first.") }
        // Read exactly as the box reads it, untrimmed, so the two agree on what parses.
        let reading = JSONPayload.read(text)
        guard let root = reading.value else {
            throw ImportError("That is not valid JSON.")
        }
        guard let object = root as? [String: Any] else {
            throw ImportError("Expected a JSON object, like { \"my-server\": { ... } }.")
        }
        let (wrapper, map) = JSONPayload.servers(in: object)
        if wrapper.isEmpty, JSONPayload.isServer(object) {
            throw ImportError(JSONPayload.unnamedServerMessage)
        }
        guard !map.isEmpty else { throw ImportError("No servers found in the JSON.") }

        // Said before the decode, which would only call a wrong shape a wrong shape. A
        // local server keeps no client, so whatever its "oauth" holds is only dropped, and
        // the note on the paste says so.
        for name in map.keys.sorted() {
            guard let server = map[name] as? [String: Any], !(server["command"] is String) else { continue }
            try OAuthClient.validated(server["oauth"], server: name)
        }

        let entries: [String: ConfigFile.Entry]
        do {
            let data = try JSONSerialization.data(withJSONObject: map)
            entries = try JSONDecoder().decode([String: ConfigFile.Entry].self, from: data)
        } catch {
            throw ImportError("Each server must be an object with command/args/env or url. Check the shape and try again.")
        }
        for (name, entry) in entries where entry.command == nil && entry.url == nil {
            throw ImportError("\"\(name)\" needs a \"command\" (stdio) or a \"url\" (remote).")
        }
        if let problem = ServerName.firstProblem(in: Array(entries.keys), existing: servers.map(\.name)) {
            throw ImportError(problem)
        }

        for (name, entry) in entries {
            let built = server(named: name, from: entry, environment: environment)
            if let i = servers.firstIndex(where: { $0.name == name }) {
                servers[i] = built
            } else {
                servers.append(built)
            }
        }
        servers.sort { $0.name < $1.name }
        selectedID = entries.keys.min()
        save()
        return entries.count
    }

    // A file written by hand or by an older build can hold a name the agents refuse, so
    // it is read as it is and renamed here. The name is the server's id, so the selection
    // follows it. A write that fails is rolled back and thrown, like a connection edit.
    package func rename(_ id: Server.ID, to newName: String) throws {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        let name = newName.trimmed
        guard name != servers[i].name else { return }
        if let problem = ServerName.problem(name) { throw ImportError(problem) }
        guard !servers.contains(where: { $0.name == name }) else {
            throw ImportError("A server named \"\(name)\" already exists.")
        }
        let before = (servers: servers, selectedID: selectedID)
        let otherEditsUnsaved = hasUnsavedChanges
        servers[i].name = name
        servers.sort { $0.name < $1.name }
        if selectedID == id { selectedID = name }
        guard save() else {
            let message = saveError ?? "The MCP config could not be saved."
            servers = before.servers
            selectedID = before.selectedID
            hasUnsavedChanges = otherEditsUnsaved
            if !otherEditsUnsaved { saveError = nil }
            throw ImportError(message)
        }
    }

    package func remove(_ id: Server.ID) {
        servers.removeAll { $0.id == id }
        if selectedID == id { selectedID = servers.first?.id }
        save()
    }

    // A connection edit lands in one write once it is finished, so a half-typed address
    // or header never reaches the file or an agent's copy of it. A nil address keeps the
    // one already there. A write that fails is rolled back and thrown, so the edit stays
    // open rather than closing on a change the file never got.
    // The OAuth client is the two fields as typed, where blank clears one, and a nil keeps
    // what the server has. It only means something to a remote server.
    package func setConnection(url text: String?, variables: [EnvVar],
                       oauth: (clientId: String, callbackPort: String)? = nil,
                       for id: Server.ID) throws {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        let before = servers[i]
        var server = before
        if server.isRemote, let text {
            server.url = try Self.remoteURL(from: text)
        }
        if server.isRemote, let oauth {
            server.oauth = try OAuthClient.make(clientId: oauth.clientId, callbackPort: oauth.callbackPort)
        }
        server[keyPath: Self.variables(of: server)] = variables.filter { !$0.key.isEmpty }
        guard server != before else { return }
        let otherEditsUnsaved = hasUnsavedChanges
        servers[i] = server
        guard save() else {
            let message = saveError ?? "The MCP config could not be saved."
            servers[i] = before
            // The edit's own field shows why, so the banner stays only for an earlier
            // edit that still needs writing.
            hasUnsavedChanges = otherEditsUnsaved
            if !otherEditsUnsaved { saveError = nil }
            throw ImportError(message)
        }
    }

    package nonisolated static func remoteURL(from text: String) throws -> String {
        let url = text.trimmed
        guard !url.contains(where: \.isWhitespace),
              let parts = URLComponents(string: url),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else {
            throw ImportError("Enter an http or https address, like https://example.com/mcp.")
        }
        return url
    }

    // A remote server's variables are the headers it sends, and a local one's are the
    // environment it starts with.
    private static func variables(of server: Server) -> WritableKeyPath<Server, [EnvVar]> {
        server.isRemote ? \.headers : \.env
    }

    package func removeVar(_ envID: EnvVar.ID, from id: Server.ID) {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[i][keyPath: Self.variables(of: servers[i])].removeAll { $0.id == envID }
        save()
    }
}
