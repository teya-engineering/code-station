import Foundation
import JavaScriptCore
import Testing
@testable import MenuBarApp
@testable import StationCore

struct MobileAccessTests {
    @Test func mobilePageSplitsFencedMarkdownIntoACodeBlock() throws {
        let segments = try mobileFencedSegments("""
        Before

        ```md
        # Heading

        - item
        ```

        After
        """)

        #expect(segments == [
            ["kind": "prose", "text": "Before"],
            ["kind": "code", "text": "# Heading\n\n- item", "language": "md"],
            ["kind": "prose", "text": "After"],
        ])
    }

    @Test func mobilePageTreatsAnUnclosedFenceAsStreamingCode() throws {
        let segments = try mobileFencedSegments("Working\n\n```swift\nlet answer = 42")

        #expect(segments == [
            ["kind": "prose", "text": "Working"],
            ["kind": "code", "text": "let answer = 42", "language": "swift"],
        ])
    }

    @Test func mobilePageStripsQuoteMarkersFromAFenceInsideAQuote() throws {
        let segments = try mobileFencedSegments(
            "> looks off\n>\n> ```suggestion\n>     let value = 1\n> ```\n> unused\n>\n> ```suggestion\n>\n> ```")

        #expect(segments == [
            ["kind": "prose", "text": "> looks off"],
            ["kind": "code", "text": "    let value = 1", "language": "suggestion"],
            ["kind": "prose", "text": "> unused"],
            ["kind": "code", "text": "", "language": "suggestion"],
        ])
    }

    @Test func mobilePageKeepsAnIndentedParagraphInsideItsListItem() throws {
        let outline = try mobileMarkdownOutline("""
        - **First option:**
          - inner step

          Why this one works.

        - **Second option:** the other way

        Which one?
        """)

        #expect(outline == [
            "ul",
            "  li **First option:**",
            "    ul",
            "      li inner step",
            "    p Why this one works.",
            "  li **Second option:** the other way",
            "p Which one?",
        ])
    }

    @Test func mobilePageEndsAListAtABlankLineBeforePlainText() throws {
        let outline = try mobileMarkdownOutline("- one\n- two\n\nAfter the list.")

        #expect(outline == ["ul", "  li one", "  li two", "p After the list."])
    }

    @Test func mobilePageRendersAPipeTableAsATable() throws {
        let outline = try mobileMarkdownOutline("""
        ## Plan
        Before the table.
        | Priority | Change | Note |
        |---|:--|--:|
        | 1 | Refresh **timings** | a \\| b |
        | 2 | Add a runner |
        After the table.
        """)

        #expect(outline == [
            "h4 Plan",
            "p Before the table.",
            "div",
            "  table",
            "    thead",
            "      tr",
            "        th Priority",
            "        th Change",
            "        th Note",
            "    tbody",
            "      tr",
            "        td 1",
            "        td Refresh **timings**",
            "        td a | b",
            "      tr",
            "        td 2",
            "        td Add a runner",
            "        td",
            "      tr",
            "        td After the table.",
            "        td",
            "        td",
        ])
    }

    @Test func mobilePageKeepsAPipeWithoutADelimiterRowAsText() throws {
        let outline = try mobileMarkdownOutline("Use a | b here.\nNext line.")

        #expect(outline == ["p Use a | b here.\nNext line."])
    }

    private func mobileMarkdownOutline(_ text: String) throws -> [String] {
        let url = try #require(CoreResources.bundle.url(
            forResource: "mobile-session", withExtension: "js"))
        let html = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(html.range(of: "const listItem"))
        let end = try #require(html.range(
            of: "\n\n      const renderProse", range: start.upperBound..<html.endIndex))
        let function = html[start.lowerBound..<end.lowerBound]
        let argument = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        let context = try #require(JSContext())
        let value = try #require(context.evaluateScript("""
        const element = (tag, className, text) => ({
          tag, text: text ?? '', children: [],
          append(...children) { this.children.push(...children); }
        });
        const wrapped = (tag, text) => element(tag, '', text);
        \(function)
        const outline = (node, depth) => [
          ('  '.repeat(depth) + node.tag + ' ' + node.text).trimEnd(),
          ...node.children.flatMap(child => outline(child, depth + 1))
        ];
        JSON.stringify(markdownBlocks(\(argument)).flatMap(block => outline(block, 0)));
        """))
        let data = try #require(value.toString().data(using: .utf8))
        return try JSONDecoder().decode([String].self, from: data)
    }

    @Test func mobilePageRendersQueuedMessageDetails() throws {
        let url = try #require(CoreResources.bundle.url(
            forResource: "mobile-session", withExtension: "js"))
        let html = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(html.range(of: "const renderQueue"))
        let end = try #require(html.range(
            of: "\n\n      const renderHeader", range: start.upperBound..<html.endIndex))
        let function = html[start.lowerBound..<end.lowerBound]
        let context = try #require(JSContext())
        let value = try #require(context.evaluateScript("""
        let queuedPrompts = [{ text: 'Run the tests', attachments: ['test-plan.md'] }];
        let header = { isBusy: true };
        let tab = 'chat';
        let queueOpen = false;
        const queueSlot = {
          hidden: true, className: '', attributes: {}, children: [],
          setAttribute(name, value) { this.attributes[name] = value; },
          replaceChildren(...children) { this.children = children; }
        };
        const element = (tag, className, text) => ({
          tag, className, children: text === undefined ? [] : [text],
          append(...children) { this.children.push(...children); }
        });
        const text = node => typeof node === 'string' ? [node] : node.children.flatMap(text);
        \(function)
        renderQueue();
        const busy = [String(queueSlot.hidden), ...queueSlot.children.flatMap(text)];
        queuedPrompts = [{ text: 'First' }, { text: 'Second' }];
        header = { isBusy: false };
        renderQueue();
        const idle = [String(queueSlot.hidden), ...queueSlot.children.flatMap(text)];
        tab = 'changes';
        renderQueue();
        JSON.stringify([busy, idle, [String(queueSlot.hidden)]]);
        """))
        let data = try #require(value.toString().data(using: .utf8))

        #expect(try JSONDecoder().decode([[String]].self, from: data) == [
            ["false", "1 message waiting", "Sent when this turn ends", "Run the tests", "test-plan.md"],
            ["false", "2 messages waiting", "First", "Second"],
            ["true"],
        ])
    }

    private func mobileFencedSegments(_ text: String) throws -> [[String: String]] {
        let url = try #require(CoreResources.bundle.url(
            forResource: "mobile-session", withExtension: "js"))
        let html = try String(contentsOf: url, encoding: .utf8)
        let start = try #require(html.range(of: "const fencedSegments"))
        let end = try #require(html.range(
            of: "\n\n      const renderProse", range: start.upperBound..<html.endIndex))
        let function = html[start.lowerBound..<end.lowerBound]
        let argument = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        let context = try #require(JSContext())
        let value = try #require(context.evaluateScript("""
        \(function)
        JSON.stringify(fencedSegments(\(argument)));
        """))
        let data = try #require(value.toString().data(using: .utf8))
        return try JSONDecoder().decode([[String: String]].self, from: data)
    }

    @Test func mobileAccessStaysOffUntilItIsEnabled() throws {
        let defaults = scratchDefaults()

        #expect(!Preferences.mobileAccessEnabled.read(in: defaults))
        defaults.set(true, forKey: "mobileAccessEnabled")
        #expect(Preferences.mobileAccessEnabled.read(in: defaults))
    }

    @Test func aCodeLastsThirtyMinutesUntilAnotherLengthIsChosen() throws {
        let defaults = scratchDefaults()

        #expect(Preferences.mobilePairingLifetime.read(in: defaults) == .thirtyMinutes)
        #expect(MobilePairingLifetime.thirtyMinutes.duration == .seconds(1_800))

        Preferences.mobilePairingLifetime.write(.untilStopped, in: defaults)
        #expect(Preferences.mobilePairingLifetime.read(in: defaults) == .untilStopped)
        #expect(MobilePairingLifetime.untilStopped.duration == nil)

        defaults.set(42, forKey: "mobilePairingLifetime")
        #expect(Preferences.mobilePairingLifetime.read(in: defaults) == .thirtyMinutes)
    }

    @Test func everyCodeLengthIsOfferedOnce() {
        #expect(Set(MobilePairingLifetime.choices) == Set(MobilePairingLifetime.allCases))
        #expect(MobilePairingLifetime.choices.count == MobilePairingLifetime.allCases.count)
    }

    @Test func choosesTheActivePrivateWiFiAddress() {
        let candidates = [
            LANInterfaceAddress(name: "lo0", address: "127.0.0.1",
                                isUp: true, isRunning: true),
            LANInterfaceAddress(name: "en1", address: "192.168.1.80",
                                isUp: true, isRunning: true),
            LANInterfaceAddress(name: "en0", address: "192.168.1.42",
                                isUp: true, isRunning: true),
            LANInterfaceAddress(name: "en0", address: "10.0.0.9",
                                isUp: false, isRunning: false),
        ]

        #expect(LANAddress.preferredIPv4(from: candidates) == "192.168.1.42")
    }

    @Test func ignoresLinkLocalAndMalformedAddresses() {
        let candidates = [
            LANInterfaceAddress(name: "en0", address: "169.254.3.4",
                                isUp: true, isRunning: true),
            LANInterfaceAddress(name: "en1", address: "not-an-address",
                                isUp: true, isRunning: true),
        ]

        #expect(LANAddress.preferredIPv4(from: candidates) == nil)
    }

    // The browser's side of a pairing: the socket opens under its pairing id, carries text
    // both ways, and takes a message far past a single small frame, since files from the
    // phone travel inside a prompt.
    @Test func carriesMessagesBothWaysOverTheSocket() async throws {
        let received = AsyncStream.makeStream(of: String.self)
        let opened = AsyncStream.makeStream(of: (LANWebSocketServer.ConnectionID, String).self)
        let server = LANWebSocketServer(page: Data(),
                                        onOpen: { connection, pairing, _ in opened.continuation.yield((connection, pairing)) },
                                        onMessage: { received.continuation.yield($1) },
                                        onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }

        let pairing = UUID().uuidString
        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/socket/\(pairing)")!)
        socket.maximumMessageSize = LANWebSocketServer.maximumMessageSize
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }

        var openings = opened.stream.makeAsyncIterator()
        let (connection, openedPairing) = try #require(await openings.next())
        #expect(openedPairing == pairing)

        let large = String(repeating: "a", count: 3 * 1024 * 1024)
        try await socket.send(.string("hello"))
        try await socket.send(.string(large))
        var messages = received.stream.makeAsyncIterator()
        #expect(await messages.next() == "hello")
        #expect(await messages.next()?.count == large.count)

        server.send("from the Mac", to: connection)
        guard case .string(let reply) = try await socket.receive() else {
            Issue.record("Expected a text message.")
            return
        }
        #expect(reply == "from the Mac")
    }

    @Test func pairingSetsACookieTheScriptCannotReadAndTheSocketCarriesIt() async throws {
        let opened = AsyncStream.makeStream(of: String?.self)
        let server = LANWebSocketServer(page: Data(),
                                        pair: { pairingID, secret in
                                            pairingID == "abcd2345" && secret == "right" ? .paired(token: "device-1") : .refused
                                        },
                                        onOpen: { _, _, token in opened.continuation.yield(token) },
                                        onMessage: { _, _ in }, onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)

        func pair(_ secret: String) async throws -> HTTPURLResponse {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/m/abcd2345/pair")!)
            request.httpMethod = "POST"
            request.httpBody = Data(secret.utf8)
            request.httpShouldHandleCookies = false
            return try #require(try await session.data(for: request).1 as? HTTPURLResponse)
        }

        #expect(try await pair("wrong").statusCode == 403)
        let paired = try await pair("right")
        #expect(paired.statusCode == 204)
        let cookie = try #require(paired.value(forHTTPHeaderField: "Set-Cookie"))
        #expect(cookie.hasPrefix("\(LANWebSocketServer.deviceCookie)=device-1;"))
        #expect(cookie.contains("Path=/socket/abcd2345"))
        #expect(cookie.contains("HttpOnly"))
        #expect(cookie.contains("SameSite=Strict"))

        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/socket/abcd2345")!)
        request.setValue("other=1; \(LANWebSocketServer.deviceCookie)=device-1", forHTTPHeaderField: "Cookie")
        let socket = session.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        var openings = opened.stream.makeAsyncIterator()
        #expect(await openings.next() == "device-1")
    }

    // Another site open on the phone could otherwise open the socket and have the
    // browser attach the phone's cookie.
    @Test func refusesASocketOpenedByAnotherSite() async throws {
        let server = LANWebSocketServer(page: Data(), onOpen: { _, _, _ in Issue.record("Opened") },
                                        onMessage: { _, _ in }, onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }

        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/socket/abcd2345")!)
        request.setValue("https://example.com", forHTTPHeaderField: "Origin")
        let socket = URLSession.shared.webSocketTask(with: request)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        await #expect(throws: (any Error).self) { try await socket.receive() }
        #expect((socket.response as? HTTPURLResponse)?.statusCode == 404)
    }

    @Test func refusesASocketThatDoesNotNameAPairing() async throws {
        let server = LANWebSocketServer(page: Data(), onOpen: { _, _, _ in Issue.record("Opened") },
                                        onMessage: { _, _ in }, onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }

        let socket = URLSession.shared.webSocketTask(with: URL(string: "ws://127.0.0.1:\(port)/socket/not-a-pairing")!)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        await #expect(throws: (any Error).self) { try await socket.receive() }
        #expect((socket.response as? HTTPURLResponse)?.statusCode == 404)
    }

    @Test func decodesTheVersionedMobileCommands() throws {
        let auth = try JSONDecoder().decode(
            RemoteCommand.self,
            from: Data(#"{"type":"authenticate","version":1,"secret":"pair-me"}"#.utf8))
        let prompt = try JSONDecoder().decode(
            RemoteCommand.self, from: Data(#"{"type":"sendPrompt","prompt":"Run the tests"}"#.utf8))

        #expect(auth == RemoteCommand(type: .authenticate, version: 1, secret: "pair-me"))
        #expect(prompt == RemoteCommand(type: .sendPrompt, prompt: "Run the tests"))
    }

    @Test func decodesFilesSentWithAPrompt() throws {
        let prompt = try JSONDecoder().decode(
            RemoteCommand.self,
            from: Data(#"{"type":"sendPrompt","prompt":"","attachments":[{"name":"a.jpg","data":"AQID"}]}"#.utf8))

        #expect(prompt.attachments == [RemoteCommand.Upload(name: "a.jpg", data: "AQID")])
        #expect(Data(base64Encoded: prompt.attachments?.first?.data ?? "") == Data([1, 2, 3]))
    }

    @Test func decodesTheCommandsThatMoveAroundTheApp() throws {
        let sessionID = UUID()
        let projectID = UUID()
        let open = try JSONDecoder().decode(
            RemoteCommand.self,
            from: Data(#"{"type":"openSession","sessionID":"\#(sessionID.uuidString)"}"#.utf8))
        let create = try JSONDecoder().decode(
            RemoteCommand.self,
            from: Data("""
            {"type":"createSession","projectID":"\(projectID.uuidString)",\
            "worktree":true,"prompt":"Fix the flaky test"}
            """.utf8))

        #expect(open.type == .openSession)
        #expect(open.sessionID == sessionID.uuidString)
        #expect(create.projectID == projectID.uuidString)
        #expect(create.worktree == true)
        #expect(create.prompt == "Fix the flaky test")
    }

    @Test func sendsOnlyTheCharactersAnAnswerGained() {
        let id = UUID()
        let date = Date()
        let started = RemoteMessage(ChatMessage(id: id, role: .assistant,
                                                text: "Reading the", date: date))
        let grown = RemoteMessage(ChatMessage(id: id, role: .assistant,
                                              text: "Reading the tests now", date: date))

        let change = RemoteTranscriptDiff.change(
            from: RemoteTranscriptDiff.digest(of: started),
            to: RemoteTranscriptDiff.digest(of: grown),
            message: grown)

        #expect(change.kind == "patch")
        #expect(change.textAppend == " tests now")
        #expect(change.text == nil)
        #expect(change.tools == nil)
    }

    @Test func sendsAssistantContentInTheOrderItHappened() throws {
        var firstThought = ThinkingSegment(text: "Plan the change")
        firstThought.textOffset = 0
        firstThought.toolOffset = 0
        var secondThought = ThinkingSegment(text: "Check the result")
        secondThought.textOffset = 8
        secondThought.toolOffset = 0
        let call = ToolUse(id: "call-1", name: "Read", input: "Package.swift", result: "ok",
                           textOffset: 8)
        var message = ChatMessage(role: .assistant, text: "Looking.\n\nDone.", tools: [call])
        message.thinking = [firstThought, secondThought]

        let remote = RemoteMessage(message)

        #expect(remote.blocks.map(\.kind) == ["thinking", "prose", "thinking", "tools", "prose"])
        #expect(remote.blocks.compactMap(\.text)
            == ["Plan the change", "Looking.", "Check the result", "\n\nDone."])
        #expect(remote.blocks.flatMap { $0.tools ?? [] }.map(\.id) == ["call-1"])
    }

    @Test func sendsOnlyTheToolThatMoved() {
        let id = UUID()
        let date = Date()
        let running = ToolUse(id: "call-1", name: "Bash", input: "swift test", result: nil)
        let quiet = ToolUse(id: "call-2", name: "Read", input: "Package.swift", result: "ok")
        let before = RemoteMessage(ChatMessage(id: id, role: .assistant, text: "Working",
                                               tools: [running, quiet], date: date))
        var finished = running
        finished.result = "3 tests passed"
        let after = RemoteMessage(ChatMessage(id: id, role: .assistant, text: "Working",
                                              tools: [finished, quiet], date: date))

        let change = RemoteTranscriptDiff.change(
            from: RemoteTranscriptDiff.digest(of: before),
            to: RemoteTranscriptDiff.digest(of: after),
            message: after)

        #expect(change.kind == "patch")
        #expect(change.textAppend == nil)
        #expect(change.tools?.map(\.id) == ["call-1"])
        #expect(change.tools?.first?.result == "3 tests passed")
    }

    // Rewind and clear-context rewrite what the phone already drew, and a patch has no way
    // to take text back.
    @Test func fallsBackToTheWholeMessageWhenTextIsRewritten() {
        let id = UUID()
        let date = Date()
        let before = RemoteMessage(ChatMessage(id: id, role: .assistant,
                                               text: "Reading the tests", date: date))
        let after = RemoteMessage(ChatMessage(id: id, role: .assistant,
                                              text: "Writing the docs", date: date))

        let change = RemoteTranscriptDiff.change(
            from: RemoteTranscriptDiff.digest(of: before),
            to: RemoteTranscriptDiff.digest(of: after),
            message: after)

        #expect(change.kind == "full")
        #expect(change.text == "Writing the docs")
        #expect(change.textAppend == nil)
    }

    @Test func leavesAnUpdateEmptyWhenNothingMoved() {
        let message = RemoteMessage(ChatMessage(role: .assistant, text: "Done"))
        let digest = RemoteTranscriptDiff.digest(of: message)

        #expect(digest == RemoteTranscriptDiff.digest(of: message))
        #expect(RemoteUpdate().isEmpty)
        #expect(!RemoteUpdate(order: ["a"]).isEmpty)
        #expect(!RemoteUpdate(permissionCleared: true).isEmpty)
    }

    @Test func sendsQueuedMessageTextAndAttachmentNames() {
        let prompt = SessionRunner.QueuedPrompt(
            text: "Run the integration tests",
            attachments: [Attachment(url: URL(fileURLWithPath: "/tmp/test-plan.md"))],
            customInstructions: "Use the staging environment")

        let queued = RemoteQueuedPrompt(prompt)

        #expect(UUID(uuidString: queued.id) == prompt.id)
        #expect(queued.text == "Run the integration tests")
        #expect(queued.attachments == ["test-plan.md"])
    }

    @Test func anEmptyQueueIsSentAsARealUpdate() throws {
        let update = RemoteUpdate(queued: [])

        #expect(!update.isEmpty)
        let data = try JSONEncoder().encode(update)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((object["queued"] as? [Any])?.isEmpty == true)
    }

    // The phone draws a call as one row, so it is sent the same verb and argument the
    // desktop spine puts on that row rather than the raw input to work them out from.
    @Test func namesAToolCallTheWayTheDesktopDoes() {
        let command = RemoteTool(
            ToolUse(id: "call-1", name: "Bash",
                    input: #"{"command":"npm run test:unit -- billing"}"#),
            projectPath: "/repo")
        let edit = RemoteTool(
            ToolUse(id: "call-2", name: "Edit",
                    input: #"{"file_path":"/repo/worker/scheduler.ts","old_string":"","new_string":"a\nb"}"#),
            projectPath: "/repo")

        #expect(command.argument == "npm run test:unit -- billing")
        #expect(command.added == nil)
        #expect(edit.argument == "worker/scheduler.ts")
        #expect(edit.added == 2)
    }

    @Test func tellsThePhoneWhatIsBeingAskedAndWhereItWouldRun() {
        let bash = RemotePermission(request(toolName: "Bash", title: "Bash"),
                                    runsIn: "wt/billing-split")
        let edit = RemotePermission(request(toolName: "Edit", title: "Edit"),
                                    runsIn: "lantern-api")

        #expect(bash.kind == "permission")
        #expect(bash.toolName == "Bash")
        #expect(bash.lead == "The agent wants to run:")
        #expect(bash.runsIn == "wt/billing-split")
        #expect(edit.lead == "The agent wants to use Edit:")
        #expect(edit.runsIn == "lantern-api")
    }

    private func request(toolName: String, title: String) -> PermissionRequest {
        PermissionRequest(id: "req-1", toolName: toolName, title: title,
                          subject: "bin/reset-db --seed", detail: "", input: Data(),
                          suggestions: nil, alwaysTitle: "Always allow \(toolName)",
                          questions: [])
    }

    @Test func createsAReadablePairingCode() {
        let url = URL(string: "http://192.168.1.42:49152/mobile/123#secret=test")!
        let image = MobilePairingQRCode.image(for: url)

        #expect(image != nil)
        #expect(image?.size.width ?? 0 > 100)
    }

    @Test func servesTheMobilePageOnTheLocalListener() async throws {
        let expected = Data("<html>mobile</html>".utf8)
        let server = LANWebSocketServer(page: expected,
                                        onOpen: { _, _, _ in },
                                        onMessage: { _, _ in },
                                        onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }

        var request = URLRequest(url: URL(
            string: "http://127.0.0.1:\(port)/mobile/\(UUID().uuidString)")!)
        request.timeoutInterval = 2
        let (data, response) = try await URLSession.shared.data(for: request)

        #expect(data == expected)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control")
                == "no-store")
    }
}
