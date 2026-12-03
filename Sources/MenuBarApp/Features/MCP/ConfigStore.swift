import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class ConfigStore {
    private(set) var servers: [Server] = []
    var selectedID: Server.ID?
    private(set) var lastModified: Date?
    // Set when the file exists but could not be parsed. While true, saving is blocked
    // so a file we can't read is never overwritten with an empty config.
    private(set) var loadError: String?
    private(set) var saveError: String?

    let configURL: URL
    private let files: PersistentFileClient
    private var hasUnsavedChanges = false
    // Typing in a key or value field is one write per keystroke, so those are coalesced
    // into one file write the way the request store does it.
    @ObservationIgnored private lazy var saver = DebouncedSaver { [weak self] in
        _ = self?.save()
    }

    init(configURL: URL? = nil, files: PersistentFileClient = .live) {
        self.configURL = configURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/mcp/config.json")
        self.files = files
        load()
    }

    var selected: Server? { servers.first { $0.id == selectedID } }

    // MARK: - Loading

    func load() {
        // Edits still waiting to be written go out first, so typing and then reloading
        // does not read a stale file and lose them.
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
            saver.cancel()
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
        saver.cancel()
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

    private func scheduleSave() {
        hasUnsavedChanges = true
        saver.schedule()
    }

    // Writes out an edit that is still waiting on its debounce, so readers of the file
    // and the app's last moments see what is on screen. A write that failed is still
    // unsaved, so this is also the retry.
    @discardableResult
    func flushPendingSave() -> Bool {
        guard saver.isPending || hasUnsavedChanges else { return true }
        return save()
    }

    @discardableResult
    func save() -> Bool {
        saver.cancel()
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
    nonisolated static func mcpConfigurationData(from servers: [Server],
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
                disabled: server.disabled ? true : nil,
                environment: taggingEnvironments ? server.environmentTag : nil
            )
        }

        return try? PersistentFile.makeEncoder().encode(ConfigFile(mcpServers: map))
    }

    // The file is always written pretty-printed with clean URLs, so show it verbatim.
    var rawJSON: String {
        flushPendingSave()
        return (try? String(contentsOf: configURL, encoding: .utf8)) ?? "{\n  \"mcpServers\": {}\n}"
    }

    // MARK: - Mutations

    func upsert(preset: SiteDefaults.MCP.Preset,
                environmentValues: [String: String] = [:],
                headerValues: [String: String] = [:]) {
        let name = preset.name
        let server = Server(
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
            servers[i] = server
        } else {
            servers.append(server)
            servers.sort { $0.name < $1.name }
        }
        selectedID = name
        save()
    }

    func setEnvironment(_ tag: String, for id: Server.ID) {
        guard let i = servers.firstIndex(where: { $0.id == id }),
              servers[i].environmentTag != tag else { return }
        servers[i].environmentTag = tag
        save()
    }

    // Import one or more servers pasted as JSON, either as a bare { "<name>": { ... } } map
    // or nested the way another tool keeps it. The chosen environment covers every server
    // in the paste that does not name one itself.
    @discardableResult
    func importJSON(_ text: String, environment: String? = nil) throws -> Int {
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

    func remove(_ id: Server.ID) {
        servers.removeAll { $0.id == id }
        if selectedID == id { selectedID = servers.first?.id }
        save()
    }

    // A remote server's address is written only once it is one an agent could reach, so
    // a half-typed address never lands in the file or in an agent's copy of it.
    func setURL(_ text: String, for id: Server.ID) throws {
        guard let i = servers.firstIndex(where: { $0.id == id }), servers[i].isRemote else { return }
        let url = try Self.remoteURL(from: text)
        guard servers[i].url != url else { return }
        servers[i].url = url
        save()
    }

    nonisolated static func remoteURL(from text: String) throws -> String {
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

    func addBlankVar(to id: Server.ID) {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[i][keyPath: Self.variables(of: servers[i])].append(EnvVar(key: "", value: ""))
        save()
    }

    func removeVar(_ envID: EnvVar.ID, from id: Server.ID) {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[i][keyPath: Self.variables(of: servers[i])].removeAll { $0.id == envID }
        save()
    }

    // MARK: - Bindings that persist on every edit

    func keyBinding(_ envID: EnvVar.ID, in id: Server.ID) -> Binding<String> {
        field(envID, in: id, get: { $0.key }, set: { $0.key = $1 })
    }

    func valueBinding(_ envID: EnvVar.ID, in id: Server.ID) -> Binding<String> {
        field(envID, in: id, get: { $0.value }, set: { $0.value = $1 })
    }

    private func field(_ envID: EnvVar.ID, in id: Server.ID,
                       get: @escaping (EnvVar) -> String,
                       set: @escaping (inout EnvVar, String) -> Void) -> Binding<String> {
        Binding(
            get: {
                guard let s = self.servers.first(where: { $0.id == id }),
                      let v = s[keyPath: Self.variables(of: s)].first(where: { $0.id == envID })
                else { return "" }
                return get(v)
            },
            set: { newValue in
                guard let si = self.servers.firstIndex(where: { $0.id == id }) else { return }
                let path = Self.variables(of: self.servers[si])
                guard let ei = self.servers[si][keyPath: path].firstIndex(where: { $0.id == envID })
                else { return }
                set(&self.servers[si][keyPath: path][ei], newValue)
                self.scheduleSave()
            })
    }
}
