import Foundation

package struct EnvVar: Identifiable, Equatable {
    package let id = UUID()
    package var key: String
    package var value: String

    package init(key: String, value: String) {
        self.key = key
        self.value = value
    }

    // A value is treated as a secret when its key looks like a credential.
    package var isSecret: Bool { Self.isSecretKey(key) }

    package static func isSecretKey(_ key: String) -> Bool {
        let k = key.uppercased()
        return ["TOKEN", "SECRET", "PASSWORD", "KEY", "AUTH", "COOKIE", "BEARER"]
            .contains { k.contains($0) }
    }

    package static func values(_ variables: [EnvVar]) -> [String: String] {
        variables.reduce(into: [:]) { values, variable in
            if !variable.key.isEmpty { values[variable.key] = variable.value }
        }
    }
}

// The OAuth client a remote server signs in with, for a server whose provider has no
// dynamic client registration and hands out a fixed client instead. Claude Code keeps it
// under "oauth", and `claude mcp add` takes it as --client-id and --callback-port. A
// client secret is not part of it: `mcp add` asks for one on its own prompt or from
// MCP_CLIENT_SECRET, and the app neither stores nor passes one.
package struct OAuthClient: Codable, Equatable {
    package var clientId: String?
    package var callbackPort: Int?

    package init(clientId: String? = nil, callbackPort: Int? = nil) {
        self.clientId = clientId
        self.callbackPort = callbackPort
    }

    // The ports a callback can listen on.
    package static let ports = 1...65535
    package static let keys: Set<String> = ["clientId", "callbackPort"]

    package var isEmpty: Bool { clientId == nil && callbackPort == nil }

    // The client as every reader keeps it: a blank client ID is none, and a client with
    // nothing left in it is no client. Claude Code reads a blank ID back as none, so
    // keeping "" here would leave the two out of step for good.
    package var normalized: OAuthClient? {
        let client = OAuthClient(clientId: clientId?.trimmed.nilIfBlank, callbackPort: callbackPort)
        return client.isEmpty ? nil : client
    }

    // What a pair of fields holds, as typed: blank means unset. A nil result is a client
    // with nothing in it, which is no client at all.
    package static func make(clientId: String, callbackPort: String) throws -> OAuthClient? {
        let id = clientId.trimmed
        let port = callbackPort.trimmed
        var client = OAuthClient(clientId: id.isEmpty ? nil : id)
        if !port.isEmpty {
            guard port.allSatisfy(\.isASCII), let number = Int(port), ports.contains(number) else {
                throw ImportError(portMessage)
            }
            client.callbackPort = number
        }
        return client.isEmpty ? nil : client
    }

    // Said by an agent the app does not register a client with, which would otherwise be
    // given a server that cannot sign in. Codex can hold a client ID but has no flag for
    // the callback port, and registering half of it leaves caveats the app cannot show.
    package static func unsupportedMessage(agent: String) -> String {
        "Only Claude Code can be registered with a fixed OAuth client ID from here, not \(agent)."
    }

    package static let portMessage = "The callback port is a number from \(ports.lowerBound) to \(ports.upperBound)."

    // Reads the "oauth" a paste holds for one server, before it is decoded, so a wrong
    // shape is said in its own words rather than as a generic shape error.
    // A JSON null reads as absent, the way the decoder treats it.
    package static func validated(_ raw: Any?, server: String) throws {
        guard let raw = present(raw) else { return }
        guard let object = raw as? [String: Any] else {
            throw ImportError("\"\(server)\" has an \"oauth\" that is not an object, like { \"clientId\": \"…\" }.")
        }
        if let id = present(object["clientId"]), !(id is String) {
            throw ImportError("\"\(server)\" has an \"oauth\" \"clientId\" that is not text.")
        }
        if let raw = present(object["callbackPort"]), port(raw) == nil {
            throw ImportError("\"\(server)\" has an \"oauth\" \"callbackPort\" that is not a port. \(portMessage)")
        }
    }

    // A port as JSONSerialization reads one: a whole number in range. A JSON number reads
    // as an NSNumber, which a true or false is too, so those are turned away here.
    package static func port(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !isBoolean(number),
              number.doubleValue == Double(number.intValue), ports.contains(number.intValue)
        else { return nil }
        return number.intValue
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        #if canImport(Darwin)
        CFGetTypeID(number) == CFBooleanGetTypeID()
        #else
        // Linux Foundation has no CFBoolean. It stores a JSON true or false as a C char.
        String(cString: number.objCType) == "c"
        #endif
    }

    private static func present(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        return value
    }
}

// A field that does not read is dropped rather than failing the file: a hand-edited
// "callbackPort": "3118" must not take every other server down with it. The import says
// what is wrong before it gets here (see `validated`).
extension OAuthClient {
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        clientId = (try? container.decodeIfPresent(String.self, forKey: .clientId)) ?? nil
        let port = (try? container.decodeIfPresent(Int.self, forKey: .callbackPort)) ?? nil
        callbackPort = port.flatMap { Self.ports.contains($0) ? $0 : nil }
    }
}

package struct Server: Identifiable, Equatable {
    package var id: String { name }
    package var name: String
    // Which deployment this server talks to, as one of the site file's environment names.
    // Empty means every one of them, which is where a server nobody has tagged belongs.
    package var environmentTag: String = ""
    package var command: String?
    package var args: [String]
    package var url: String?
    package var type: String?          // "http" / "sse" for remote servers; nil for stdio
    package var env: [EnvVar]
    package var headers: [EnvVar]      // for remote servers
    // The fixed OAuth client of a remote server, nil when it registers one itself.
    package var oauth: OAuthClient?
    package var disabled: Bool

    package init(name: String, environmentTag: String = "", command: String? = nil, args: [String], url: String? = nil, type: String? = nil, env: [EnvVar], headers: [EnvVar], oauth: OAuthClient? = nil, disabled: Bool) {
        self.name = name
        self.environmentTag = environmentTag
        self.command = command
        self.args = args
        self.url = url
        self.type = type
        self.env = env
        self.headers = headers
        self.oauth = oauth
        self.disabled = disabled
    }

    // A remote server is reached over a URL rather than launched locally.
    package var isRemote: Bool { command == nil && url != nil }

    package var hasValidName: Bool { ServerName.isValid(name) }

    package var transport: String {
        if command != nil { return "stdio" }
        if let type, !type.isEmpty { return type }
        return url != nil ? "http" : "stdio"
    }

    package func matchesRemote(command: String?, url: String?, type: String?, headers: [String: String]) -> Bool {
        isRemote && command == nil && self.url == url
            && transport == (type?.nilIfBlank ?? "http")
            && EnvVar.values(self.headers) == headers
    }

    package var isGrafana: Bool {
        command == Grafana.command || name.hasPrefix(Grafana.namePrefix)
    }

    package var deployEnvironment: String? { environmentTag.isEmpty ? nil : environmentTag }

    package var description: String {
        if let preset = SiteDefaults.current.mcpPreset(named: name) {
            return "\(preset.label) MCP server."
        }
        return isRemote ? "Remote \(transport) MCP server." : "MCP server."
    }
}

// The one name a server goes by in every agent. Claude Code refuses any other character,
// and Codex reads a dot in a config key as a step into a table, so a name is held to the
// set every agent takes rather than renamed per agent behind the person's back.
package enum ServerName {
    package static let rule = "Names can only use letters, numbers, hyphens and underscores."

    package static func isValid(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy(isAllowed)
    }

    // The nearest name that holds: each run of other characters becomes one hyphen. A
    // number is added when another server has that name, so the name offered is free.
    package static func suggestion(for name: String, avoiding taken: [String] = []) -> String {
        var result = ""
        for character in name {
            if isAllowed(character) {
                result.append(character)
            } else if !result.hasSuffix("-") {
                result.append("-")
            }
        }
        let trimmed = result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = trimmed.isEmpty ? "server" : trimmed
        let others = Set(taken).subtracting([name])
        guard others.contains(base) else { return base }
        var number = 2
        while others.contains("\(base)-\(number)") { number += 1 }
        return "\(base)-\(number)"
    }

    // Why a name cannot be used, with a name that can, or nil when it holds. `taken`
    // holds the names the one offered must not collide with.
    package static func problem(_ name: String, avoiding taken: [String] = []) -> String? {
        guard !isValid(name) else { return nil }
        if name.isEmpty { return "Give the server a name." }
        return "\"\(name)\" can't be used. \(rule) Try \"\(suggestion(for: name, avoiding: taken))\"."
    }

    // The first refused name among those coming in together, in the order both the import
    // and the sheet that previews it read them, so the two name the same one.
    package static func firstProblem(in names: [String], existing: [String] = []) -> String? {
        let taken = names + existing
        return names.sorted().lazy.compactMap { problem($0, avoiding: taken) }.first
    }

    private static func isAllowed(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber
                              || character == "-" || character == "_")
    }
}

package struct ImportError: LocalizedError {
    package let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

// The on-disk shape: { "mcpServers": { "<name>": { command, args, env, ... } } }.
package struct ConfigFile: Codable {
    package var mcpServers: [String: Entry]

    package init(mcpServers: [String: Entry]) {
        self.mcpServers = mcpServers
    }

    package struct Entry: Codable {
        package var command: String?
        package var args: [String]?
        package var url: String?
        package var type: String?
        package var env: [String: String]?
        package var headers: [String: String]?
        package var oauth: OAuthClient?
        package var disabled: Bool?
        package var environment: String?

        // Every key the file reads. A paste may hold more, which the import leaves behind.
        package static let keys: Set<String> = ["command", "args", "url", "type", "env", "headers", "oauth",
                                        "disabled", "environment"]
    }
}

// Decoded by hand only so that an "oauth" which is not an object is dropped instead of
// failing the whole file, as `OAuthClient` does for its own fields.
extension ConfigFile.Entry {
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        command = try container.decodeIfPresent(String.self, forKey: .command)
        args = try container.decodeIfPresent([String].self, forKey: .args)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        env = try container.decodeIfPresent([String: String].self, forKey: .env)
        headers = try container.decodeIfPresent([String: String].self, forKey: .headers)
        oauth = (try? container.decodeIfPresent(OAuthClient.self, forKey: .oauth)) ?? nil
        disabled = try container.decodeIfPresent(Bool.self, forKey: .disabled)
        environment = try container.decodeIfPresent(String.self, forKey: .environment)
    }
}
