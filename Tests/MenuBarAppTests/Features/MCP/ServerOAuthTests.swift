import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// Some providers have no dynamic client registration and hand out a fixed OAuth client,
// which setup guides give as "oauth": { "clientId", "callbackPort" }. Dropping it leaves
// a server that registers fine and then cannot connect, so it has to survive the import,
// the file, the copy handed to a session and the agent's own registration.
@MainActor
struct ServerOAuthTests {
    private let scratch = ScratchDirectory(prefix: "server-oauth")
    private let client = OAuthClient(clientId: "example-client-id", callbackPort: 3118)

    private let snippet = """
    {
      "mcpServers": {
        "chat": {
          "type": "http",
          "url": "https://mcp.example.com/mcp",
          "oauth": { "clientId": "example-client-id", "callbackPort": 3118 }
        }
      }
    }
    """

    private func emptyStore() throws -> (ConfigStore, URL) {
        let file = scratch.path("config.json")
        try Data(#"{ "mcpServers": {} }"#.utf8).write(to: file)
        return (ConfigStore(configURL: file), file)
    }

    private func oauthObject(in data: Data, server: String = "chat") throws -> [String: Any]? {
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let servers = try #require(root["mcpServers"] as? [String: Any])
        return (servers[server] as? [String: Any])?["oauth"] as? [String: Any]
    }

    private func remote(_ oauth: OAuthClient? = nil, headers: [EnvVar] = []) -> Server {
        Server(name: "chat", command: nil, args: [], url: "https://mcp.example.com/mcp",
               type: "http", env: [], headers: headers, oauth: oauth, disabled: false)
    }

    // MARK: - Import and file

    @Test func theImportKeepsTheOAuthClient() throws {
        let (configs, file) = try emptyStore()

        try configs.importJSON(snippet)

        #expect(configs.servers.first?.oauth == client)
        #expect(ConfigStore(configURL: file).servers.first?.oauth == client)
    }

    @Test func thePortIsWrittenAsANumberAndASessionCopyKeepsTheClient() throws {
        let (configs, file) = try emptyStore()
        try configs.importJSON(snippet)

        let written = try #require(try oauthObject(in: Data(contentsOf: file)))
        #expect(written["clientId"] as? String == "example-client-id")
        #expect(written["callbackPort"] is NSNumber)
        #expect(written["callbackPort"] as? Int == 3118)

        let session = try #require(ConfigStore.mcpConfigurationData(
            from: configs.servers, allowing: ["chat"], taggingEnvironments: false))
        let copied = try #require(try oauthObject(in: session))
        #expect(copied["clientId"] as? String == "example-client-id")
        #expect(copied["callbackPort"] as? Int == 3118)
    }

    @Test func aServerWithoutAClientWritesNoOAuthKey() throws {
        let (configs, file) = try emptyStore()

        try configs.importJSON(#"{ "plain": { "type": "http", "url": "https://mcp.example.com/mcp" } }"#)

        #expect(try oauthObject(in: Data(contentsOf: file), server: "plain") == nil)
        #expect(configs.servers.first?.oauth == nil)
    }

    @Test func aClientWithNothingInItIsNoClient() throws {
        let (configs, _) = try emptyStore()

        try configs.importJSON(#"{ "a": { "url": "https://mcp.example.com/mcp", "oauth": {} } }"#)

        #expect(configs.servers.first?.oauth == nil)
    }

    @Test func aPortAloneIsKept() throws {
        let (configs, _) = try emptyStore()

        try configs.importJSON(#"{ "a": { "url": "https://mcp.example.com/mcp", "oauth": { "callbackPort": 8080 } } }"#)

        #expect(configs.servers.first?.oauth == OAuthClient(clientId: nil, callbackPort: 8080))
    }

    @Test(arguments: [
        #""oauth": "example-client-id""#,
        #""oauth": ["example-client-id"]"#,
        #""oauth": { "clientId": 12345 }"#,
        #""oauth": { "callbackPort": "3118" }"#,
        #""oauth": { "callbackPort": 0 }"#,
        #""oauth": { "callbackPort": 65536 }"#,
        #""oauth": { "callbackPort": 3118.5 }"#,
        #""oauth": { "callbackPort": true }"#,
    ])
    func aMalformedClientIsRefusedInItsOwnWordsAndNothingIsAdded(_ oauth: String) throws {
        let (configs, file) = try emptyStore()
        let before = try Data(contentsOf: file)

        let error = #expect(throws: ImportError.self) {
            try configs.importJSON(#"{ "a": { "url": "https://mcp.example.com/mcp", \#(oauth) } }"#)
        }

        #expect(error?.message.contains("\"oauth\"") == true)
        #expect(configs.servers.isEmpty)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test(arguments: [#""clientId": """#, #""clientId": "   ""#])
    func aBlankClientIDIsNoClientID(_ clientId: String) throws {
        let (configs, file) = try emptyStore()

        try configs.importJSON(#"{ "a": { "url": "https://mcp.example.com/mcp", "oauth": { \#(clientId) } } }"#)
        try configs.importJSON(#"{ "b": { "url": "https://mcp.example.com/mcp", "oauth": { \#(clientId), "callbackPort": 3118 } } }"#)

        #expect(configs.servers.first { $0.name == "a" }?.oauth == nil)
        #expect(configs.servers.first { $0.name == "b" }?.oauth == OAuthClient(clientId: nil, callbackPort: 3118))
        // Claude Code is then never handed an empty --client-id to read back as none.
        let b = try #require(ConfigStore(configURL: file).servers.first { $0.name == "b" })
        #expect(!(ClaudeCodeManager.addArguments(for: b, executable: nil) ?? []).contains("--client-id"))
    }

    @Test(arguments: [
        (#""oauth": null"#, nil),
        (#""oauth": { "clientId": null, "callbackPort": 3118 }"#, OAuthClient(callbackPort: 3118)),
        (#""oauth": { "clientId": "example-client-id", "callbackPort": null }"#,
         OAuthClient(clientId: "example-client-id")),
    ] as [(String, OAuthClient?)])
    func aNullIsReadAsLeftOut(_ oauth: String, _ kept: OAuthClient?) throws {
        let (configs, _) = try emptyStore()

        try configs.importJSON(#"{ "a": { "url": "https://mcp.example.com/mcp", \#(oauth) } }"#)

        #expect(configs.servers.map(\.name) == ["a"])
        #expect(configs.servers.first?.oauth == kept)
    }

    // A local server keeps no client, so a wrong one is only left out, not a reason to
    // turn the whole paste away.
    @Test func aLocalServerWithAMalformedClientIsStillImported() throws {
        let (configs, _) = try emptyStore()
        let json = #"{ "local": { "command": "node", "oauth": { "callbackPort": "3118" } } }"#

        try configs.importJSON(json)

        #expect(configs.servers.map(\.name) == ["local"])
        #expect(configs.servers.first?.oauth == nil)
        #expect(ignored(in: json) == ["local › oauth"])
    }

    private func loadHandEdited(_ oauth: String) throws -> ConfigStore {
        let file = scratch.path("config.json")
        try Data("""
        { "mcpServers": {
            "chat": { "type": "http", "url": "https://mcp.example.com/mcp", \(oauth) },
            "local": { "command": "node" }
        } }
        """.utf8).write(to: file)
        let configs = ConfigStore(configURL: file)
        #expect(configs.loadError == nil)
        #expect(configs.servers.map(\.name) == ["chat", "local"])
        return configs
    }

    @Test(arguments: [#""callbackPort": "3118""#, #""callbackPort": 70000"#, #""callbackPort": true"#])
    func aHandEditedPortThatDoesNotReadIsDroppedAndTheClientIDKept(_ port: String) throws {
        let configs = try loadHandEdited(#""oauth": { "clientId": "example-client-id", \#(port) }"#)

        #expect(configs.servers.first?.oauth == OAuthClient(clientId: "example-client-id"))
    }

    @Test(arguments: [#""oauth": "example-client-id""#, #""oauth": ["example-client-id"]"#])
    func aHandEditedClientThatIsNotAnObjectIsDroppedAndTheFileStillLoads(_ oauth: String) throws {
        let configs = try loadHandEdited(oauth)

        #expect(configs.servers.first?.oauth == nil)
    }

    @Test func aLocalServerKeepsNoClientAndThePasteSaysSo() throws {
        let (configs, file) = try emptyStore()
        let json = #"{ "local": { "command": "node", "oauth": { "clientId": "example-client-id" } } }"#

        try configs.importJSON(json)

        #expect(configs.servers.first?.oauth == nil)
        #expect(try oauthObject(in: Data(contentsOf: file), server: "local") == nil)
        #expect(ignored(in: json) == ["local › oauth"])
    }

    @Test func argumentsGivenToARemoteServerAreSaidToBeLeftOut() {
        #expect(ignored(in: #"{ "chat": { "url": "https://mcp.example.com/mcp", "args": ["-v"] } }"#)
                == ["chat › args"])
    }

    // MARK: - Editing

    @Test func theClientIsSetClearedAndKeptByAnEdit() throws {
        let (configs, file) = try emptyStore()
        try configs.importJSON(#"{ "chat": { "type": "http", "url": "https://mcp.example.com/mcp" } }"#)

        try configs.setConnection(url: nil, variables: [], oauth: ("  example-client-id ", " 3118 "),
                                  for: "chat")
        #expect(ConfigStore(configURL: file).servers.first?.oauth == client)

        // Left out, the edit does not touch it.
        try configs.setConnection(url: nil, variables: [], for: "chat")
        #expect(configs.servers.first?.oauth == client)

        try configs.setConnection(url: nil, variables: [], oauth: ("", ""), for: "chat")
        #expect(ConfigStore(configURL: file).servers.first?.oauth == nil)
        #expect(try oauthObject(in: Data(contentsOf: file)) == nil)
    }

    @Test(arguments: ["0", "65536", "-1", "80a", "3.5", "٣١١٨"])
    func aPortThatIsNotOneKeepsTheEditOpenAndTheFileAsItWas(_ port: String) throws {
        let (configs, file) = try emptyStore()
        try configs.importJSON(snippet)
        let before = try Data(contentsOf: file)

        #expect(throws: ImportError.self) {
            try configs.setConnection(url: nil, variables: [], oauth: ("other-id", port), for: "chat")
        }

        #expect(configs.servers.first?.oauth == client)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func aLocalServerHasNoClientToSet() throws {
        let (configs, _) = try emptyStore()
        try configs.importJSON(#"{ "local": { "command": "node" } }"#)

        try configs.setConnection(url: nil, variables: [], oauth: ("example-client-id", "3118"),
                                  for: "local")

        #expect(configs.servers.first?.oauth == nil)
    }

    // MARK: - Claude Code

    @Test func claudeIsGivenTheClientBeforeTheHeaders() throws {
        let server = remote(client, headers: [EnvVar(key: "X-Team", value: "platform")])

        let args = try #require(ClaudeCodeManager.addArguments(for: server, executable: nil))

        #expect(args == ["mcp", "add", "--transport", "http", "chat", "https://mcp.example.com/mcp",
                         "-s", "user", "--client-id", "example-client-id", "--callback-port", "3118",
                         "--header", "X-Team: platform"])
    }

    @Test func claudeIsGivenOnlyWhatTheClientHolds() throws {
        let idOnly = try #require(ClaudeCodeManager.addArguments(
            for: remote(OAuthClient(clientId: "example-client-id")), executable: nil))
        let portOnly = try #require(ClaudeCodeManager.addArguments(
            for: remote(OAuthClient(callbackPort: 8080)), executable: nil))
        let neither = try #require(ClaudeCodeManager.addArguments(for: remote(), executable: nil))

        #expect(idOnly.suffix(2) == ["--client-id", "example-client-id"])
        #expect(!idOnly.contains("--callback-port"))
        #expect(portOnly.suffix(2) == ["--callback-port", "8080"])
        #expect(!portOnly.contains("--client-id"))
        #expect(neither == ["mcp", "add", "--transport", "http", "chat", "https://mcp.example.com/mcp",
                            "-s", "user"])
    }

    @Test func claudesOwnFileIsReadTheWayItWritesTheClient() throws {
        let data = Data("""
        { "mcpServers": {
            "chat": { "type": "http", "url": "https://mcp.example.com/mcp",
                      "oauth": { "clientId": "example-client-id", "callbackPort": 3118 } },
            "plain": { "type": "http", "url": "https://mcp.example.com/other" },
            "empty": { "type": "http", "url": "https://mcp.example.com/empty", "oauth": {} },
            "blank": { "type": "http", "url": "https://mcp.example.com/blank", "oauth": { "clientId": "  " } },
            "flag": { "type": "http", "url": "https://mcp.example.com/flag", "oauth": { "callbackPort": true } },
            "far": { "type": "http", "url": "https://mcp.example.com/far", "oauth": { "callbackPort": 70000 } },
            "half": { "type": "http", "url": "https://mcp.example.com/half",
                      "oauth": { "clientId": "example-client-id", "callbackPort": 3118.5 } }
        } }
        """.utf8)

        let entries = try #require(ClaudeCodeManager.configurationEntries(in: data))

        #expect(entries["chat"]?.oauth == client)
        #expect(entries["plain"]?.oauth == nil)
        #expect(entries["empty"]?.oauth == nil)
        #expect(entries["blank"]?.oauth == nil)
        // A port is read the way the import reads one, so a true is not port 1.
        #expect(entries["flag"]?.oauth == nil)
        #expect(entries["far"]?.oauth == nil)
        #expect(entries["half"]?.oauth == OAuthClient(clientId: "example-client-id"))
    }

    @Test func anyDifferenceInTheClientMakesClaudesRegistrationOutOfDate() {
        func entry(_ oauth: OAuthClient?) -> ClaudeCodeManager.Entry {
            ClaudeCodeManager.Entry(url: "https://mcp.example.com/mcp", type: "http", oauth: oauth)
        }

        #expect(!ClaudeCodeManager.remoteDiffers(remote(client), from: entry(client)))
        #expect(!ClaudeCodeManager.remoteDiffers(remote(), from: entry(nil)))
        #expect(ClaudeCodeManager.remoteDiffers(remote(client), from: entry(nil)))
        // A client cleared here, or added to Claude Code by hand, is still a difference,
        // so an update takes Claude Code to what the server's page shows.
        #expect(ClaudeCodeManager.remoteDiffers(remote(), from: entry(client)))
        #expect(ClaudeCodeManager.remoteDiffers(remote(client),
                                                from: entry(OAuthClient(clientId: "example-client-id",
                                                                        callbackPort: 3119))))
    }

    @Test func aClearedClientIsLeftOutOfClaudesRegistration() throws {
        let args = try #require(ClaudeCodeManager.addArguments(for: remote(), executable: nil))
        #expect(!args.contains("--client-id"))
        #expect(!args.contains("--callback-port"))
    }

    // The session signs in with the client the server's page shows, so a client Claude
    // Code holds for a server the app manages is not carried into the session's copy.
    @Test func aSessionCopyTakesTheClientOnlyFromTheAppsOwnFile() throws {
        let managed = Data("""
        { "mcpServers": {
            "chat": { "type": "http", "url": "https://mcp.example.com/mcp" },
            "own": { "type": "http", "url": "https://mcp.example.com/own", "oauth": { "clientId": "own-client-id" } }
        } }
        """.utf8)
        let claude = Data("""
        { "mcpServers": {
            "chat": { "type": "http", "url": "https://mcp.example.com/mcp",
                      "oauth": { "clientId": "example-client-id", "callbackPort": 3118 } },
            "own": { "type": "http", "url": "https://mcp.example.com/own",
                     "oauth": { "clientId": "example-client-id" } },
            "hand": { "type": "http", "url": "https://mcp.example.com/hand",
                      "oauth": { "clientId": "hand-client-id" } }
        } }
        """.utf8)

        let data = try #require(ClaudeCodeManager.addingOwnServers(
            to: managed, from: claude, managedNames: ["chat", "own"]))

        #expect(try oauthObject(in: data) == nil)
        #expect(try oauthObject(in: data, server: "own")?["clientId"] as? String == "own-client-id")
        // A server added to Claude Code by hand passes through as Claude Code keeps it.
        #expect(try oauthObject(in: data, server: "hand")?["clientId"] as? String == "hand-client-id")
    }

    // A preset has no client, so adding it again over a server at the same address must
    // not drop the one set by hand. A preset at a new address is a new server.
    @Test func addingAPresetAgainKeepsTheClientWhileTheAddressStays() throws {
        let (store, _) = try emptyStore()
        let preset = SiteDefaults.MCP.Preset(name: "chat", url: "https://mcp.example.com/mcp", type: "http")
        store.upsert(preset: preset)
        try store.setConnection(url: nil, variables: [],
                                oauth: (clientId: "example-client-id", callbackPort: "3118"), for: "chat")

        store.upsert(preset: preset)
        #expect(store.servers.first?.oauth == client)

        store.upsert(preset: SiteDefaults.MCP.Preset(name: "chat", url: "https://mcp.example.com/other",
                                                     type: "http"))
        #expect(store.servers.first?.oauth == nil)
    }

    // MARK: - Agents that cannot hold one

    @Test func codexAndCopilotAreNotRegisteredWithAServerTheyCouldNotSignInTo() {
        #expect(CodexCodeManager.addArguments(for: remote(), executable: nil) != nil)
        #expect(CodexCodeManager.addArguments(for: remote(client), executable: nil) == nil)
        #expect(CodexCodeManager.addArguments(for: remote(OAuthClient(callbackPort: 8080)),
                                              executable: nil) == nil)
        #expect(CopilotCodeManager.addArguments(for: remote(), executable: nil) != nil)
        #expect(CopilotCodeManager.addArguments(for: remote(client), executable: nil) == nil)
    }

    // ACP has no field for the client, so Kiro and OpenCode are not handed the server.
    @Test(arguments: [AgentKind.kiro, .opencode])
    func anACPAgentIsNotHandedAServerItCouldNotSignInTo(_ agent: AgentKind) {
        #expect(ACPMCPServer(remote(), agent: agent, resolve: { _ in nil }) != nil)
        #expect(ACPMCPServer(remote(client), agent: agent, resolve: { _ in nil }) == nil)
    }

    // MARK: - What a paste holds that is not kept

    private func ignored(in json: String) -> [String]? {
        JSONPayload.serverScope(in: JSONPayload.read(json))?.servers.ignored
    }

    @Test func aPasteThatIsFullyKeptSaysNothing() {
        #expect(ignored(in: snippet) == [])
        #expect(JSONPayload.ignoredNote([]) == nil)
    }

    @Test func whatTheImportLeavesBehindIsNamedIncludingInsideTheClient() {
        let json = """
        { "mcpServers": { "chat": {
            "url": "https://mcp.example.com/mcp",
            "timeout": 30,
            "oauth": { "clientId": "example-client-id", "clientSecret": "not-a-secret" }
        } } }
        """

        #expect(ignored(in: json) == ["chat › oauth › clientSecret", "chat › timeout"])
    }

    @Test func theNoteNamesAFewAndCountsTheRest() throws {
        let note = try #require(JSONPayload.ignoredNote(["a › one", "a › two", "a › three", "b › four", "b › five"]))

        #expect(note.contains("a › one, a › two, a › three and 2 more"))
        #expect(!note.contains("b › four"))
    }
}
