import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

private let testEnvironment = ApiEnvironment(name: "test")

@Suite(.serialized)
struct DispatchRunnerTests {
    @MainActor
    @Test func truncatesResponsesAtTheConfiguredLimit() async throws {
        StubURLProtocol.prepare(body: Data(repeating: 97, count: 100), chunkSize: 20)
        let runner = DispatchRunner(maxResponseBytes: 32,
                                   maxRetainedResultBytes: 128,
                                   sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "large", url: "https://example.test/large")

        await runner.send(request, environment: testEnvironment)

        let result = try #require(runner.result(request.id, in: testEnvironment))
        #expect(result.body == String(repeating: "a", count: 32))
        #expect(result.byteCount == 100)
        #expect(result.isTruncated)
        #expect(StubURLProtocol.wasStopped)
    }

    @MainActor
    @Test func evictsOldResultsWhenTheRetainedBudgetIsFull() async {
        StubURLProtocol.prepare(body: Data(repeating: 97, count: 8))
        let runner = DispatchRunner(maxResponseBytes: 8,
                                   maxRetainedResultBytes: 56,
                                   sessionConfiguration: stubConfiguration())
        let requests = (0..<3).map {
            SavedRequest(name: "request-\($0)", url: "https://example.test/\($0)")
        }

        for request in requests {
            await runner.send(request, environment: testEnvironment)
        }

        #expect(runner.result(requests[0].id, in: testEnvironment) == nil)
        #expect(runner.result(requests[1].id, in: testEnvironment) != nil)
        #expect(runner.result(requests[2].id, in: testEnvironment) != nil)
    }

    @MainActor
    @Test func cancellationEndsTheRequestAndReportsWhatHappened() async throws {
        StubURLProtocol.prepare(body: Data("late".utf8), delay: 10)
        let runner = DispatchRunner(maxResponseBytes: 32,
                                   maxRetainedResultBytes: 64,
                                   sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "slow", url: "https://example.test/slow")
        let sending = Task { await runner.send(request, environment: testEnvironment) }

        while !runner.isRunning(request.id, in: testEnvironment) {
            await Task.yield()
        }
        runner.cancel(request.id, in: testEnvironment)
        await sending.value

        let result = try #require(runner.result(request.id, in: testEnvironment))
        #expect(result.failure == "Cancelled.")
        #expect(!runner.isRunning(request.id, in: testEnvironment))
    }

    // Foundation puts an unusable header name on the wire without complaint, so the
    // check has to happen here. Sending it would come back as a lost connection, which
    // says nothing about the header that caused it.
    @MainActor
    @Test func refusesAHeaderNameThatIsNotAToken() async throws {
        StubURLProtocol.prepare(body: Data("never sent".utf8))
        let runner = DispatchRunner(maxResponseBytes: 32,
                                   maxRetainedResultBytes: 64,
                                   sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "bad header", url: "https://example.test/thing",
                                   headers: [HeaderField(key: "Authorization: Basic",
                                                         value: "dGVrdG9u")])

        await runner.send(request, environment: testEnvironment)

        let result = try #require(runner.result(request.id, in: testEnvironment))
        let failure = try #require(result.failure)
        #expect(failure.contains("\"Authorization: Basic\" is not a header name"))
        #expect(result.status == 0)
    }

    @MainActor
    @Test func sendsAValidHeaderName() async throws {
        StubURLProtocol.prepare(body: Data("ok".utf8))
        let runner = DispatchRunner(maxResponseBytes: 32,
                                   maxRetainedResultBytes: 64,
                                   sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "good header", url: "https://example.test/thing",
                                   headers: [HeaderField(key: "Authorization",
                                                         value: "Basic dGVrdG9u")])

        await runner.send(request, environment: testEnvironment)

        let result = try #require(runner.result(request.id, in: testEnvironment))
        #expect(result.failure == nil)
        #expect(result.body == "ok")
    }

    @MainActor
    @Test func missingPropertiesStopBeforeAnyNetworkRequest() async throws {
        StubURLProtocol.prepare(body: Data("never sent".utf8))
        let runner = DispatchRunner(sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "missing", url: "https://example.test",
                                   headers: [HeaderField(key: "X-ID", value: "{{merchant_id}}")])
        await runner.send(request, environment: testEnvironment)
        let result = try #require(runner.result(request.id, in: testEnvironment))
        #expect(result.failure?.contains("merchant_id") == true)
        #expect(StubURLProtocol.lastRequest == nil)
    }

    @MainActor
    @Test func sendsResolvedValuesAndExplicitAuthorizationWins() async throws {
        StubURLProtocol.prepare(body: Data("ok".utf8))
        let runner = DispatchRunner(sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "values", method: .post, url: "https://example.test/:id",
                                   headers: [HeaderField(key: "Authorization", value: "{{key}}")],
                                   queryParams: [HeaderField(key: "q", value: "{{value}}")],
                                   pathParams: [HeaderField(key: "id", value: "{{value}}")],
                                   bodyType: .json, body: #"{"value":"{{value}}"}"#)
        await runner.send(request, environment: testEnvironment, authorization: "ignored",
                          properties: [EnvironmentProperty(name: "value", value: "a/b&c"),
                                       EnvironmentProperty(name: "key", value: "secret", isSecret: true)])
        let sent = try #require(StubURLProtocol.lastRequest)
        #expect(sent.url?.absoluteString == "https://example.test/a%2Fb%26c?q=a/b%26c")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "secret")
        #expect(runner.result(request.id, in: testEnvironment)?.failure == nil)
    }

    @MainActor
    @Test(arguments: [GrantType.authorizationCodePKCE, .clientCredentials])
    func overlappingSendsShareOneTokenCall(_ grant: GrantType) async throws {
        let scratch = ScratchDirectory()
        let session = URLSession(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let auth = try authStore(in: scratch, session: session, grant: grant,
                                 refreshToken: grant.usesBrowser ? "refresh" : nil)
        let runner = DispatchRunner(sessionConfiguration: stubConfiguration())
        let requests = ["first", "second"].map { SavedRequest(name: $0, url: "https://example.test/\($0)") }
        StubURLProtocol.prepare(body: Data(#"{"access_token":"renewed"}"#.utf8), delay: 0.1)

        for request in requests {
            runner.start(request, environment: testEnvironment) {
                await auth.authorizationHeader(for: testEnvironment)
            }
        }

        try #require(await waitUntil {
            requests.allSatisfy { !runner.isRunning($0.id, in: testEnvironment) }
        })
        let calls = StubURLProtocol.requests
        #expect(calls.filter { $0.url?.host == "id.example.test" }.count == 1)
        let sent = calls.filter { $0.url?.host == "example.test" }
        #expect(sent.compactMap { $0.url?.path }.sorted() == ["/first", "/second"])
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer renewed" })
        #expect(auth.busy.isEmpty)
    }

    @MainActor
    @Test func refreshingAnExpiredTokenKeepsThePendingBrowserSignIn() async throws {
        let scratch = ScratchDirectory()
        let session = URLSession(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let auth = try authStore(in: scratch, session: session)
        var config = auth.config(for: testEnvironment)
        config.callbackURL = "https://client.example.test/callback"
        config.state = "browser-state"
        auth.setConfig(config, for: testEnvironment)
        auth.authenticate(testEnvironment)
        try #require(await waitUntil { auth.busy.isEmpty })
        try #require(auth.awaitingPaste.contains(testEnvironment))

        StubURLProtocol.prepare(body: Data(#"{"access_token":"renewed"}"#.utf8))
        #expect(await auth.authorizationHeader(for: testEnvironment) == "Bearer renewed")
        #expect(StubURLProtocol.requests.count == 1)
        #expect(auth.awaitingPaste.contains(testEnvironment))

        StubURLProtocol.prepare(body: Data(#"{"access_token":"signed-in"}"#.utf8))
        auth.submitRedirect("\(config.callbackURL)?code=answer&state=browser-state", for: testEnvironment)
        try #require(await waitUntil { auth.busy.isEmpty })
        #expect(auth.awaitingPaste.isEmpty)
        #expect(auth.tokens[testEnvironment]?.accessToken == "signed-in")
    }

    @MainActor
    @Test(arguments: [GrantType.authorizationCodePKCE, .clientCredentials])
    func failedRefreshReleasesBothSendsAndAllowsRetry(_ grant: GrantType) async throws {
        let scratch = ScratchDirectory()
        let session = URLSession(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let auth = try authStore(in: scratch, session: session, grant: grant)
        StubURLProtocol.prepare(body: Data(#"{"error":"invalid_grant"}"#.utf8), delay: 0.1)

        let first = Task { await auth.authorizationHeader(for: testEnvironment) }
        let second = Task { await auth.authorizationHeader(for: testEnvironment) }
        #expect(await first.value == nil)
        #expect(await second.value == nil)
        let expectedCalls = grant == .clientCredentials ? 2 : 1
        #expect(StubURLProtocol.requests.count == expectedCalls)
        #expect(auth.busy.isEmpty)
        #expect(auth.failures[testEnvironment] == "invalid_grant")

        StubURLProtocol.prepare(body: Data(#"{"access_token":"retried"}"#.utf8))
        #expect(await auth.authorizationHeader(for: testEnvironment) == "Bearer retried")
        #expect(auth.failures[testEnvironment] == nil)
    }

    @MainActor
    @Test func cancellingOneSendLeavesTheSharedRefreshRunning() async throws {
        let scratch = ScratchDirectory()
        let session = URLSession(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let auth = try authStore(in: scratch, session: session)
        StubURLProtocol.prepare(body: Data(#"{"access_token":"renewed"}"#.utf8), delay: 0.5)

        let first = Task { await auth.authorizationHeader(for: testEnvironment) }
        try #require(await waitUntil { auth.busy.contains(testEnvironment) })
        first.cancel()
        #expect(await auth.authorizationHeader(for: testEnvironment) == "Bearer renewed")
        #expect(await first.value == nil)
        #expect(StubURLProtocol.requests.count == 1)
        #expect(auth.busy.isEmpty)
    }

    @MainActor
    @Test func cancellingAuthenticationStopsTheRefreshWithoutTryingClientCredentials() async throws {
        let scratch = ScratchDirectory()
        let session = URLSession(configuration: stubConfiguration())
        defer { session.invalidateAndCancel() }
        let auth = try authStore(in: scratch, session: session, grant: .clientCredentials)
        StubURLProtocol.prepare(body: Data(#"{"access_token":"late"}"#.utf8), delay: 10)

        let first = Task { await auth.authorizationHeader(for: testEnvironment) }
        let second = Task { await auth.authorizationHeader(for: testEnvironment) }
        try #require(await waitUntil { StubURLProtocol.lastRequest != nil })
        auth.cancelAuthentication(testEnvironment)
        #expect(await first.value == nil)
        #expect(await second.value == nil)
        #expect(StubURLProtocol.requests.count == 1)
        #expect(auth.busy.isEmpty)
        #expect(auth.failures[testEnvironment] == "Sign-in was cancelled.")
        #expect(auth.tokens[testEnvironment]?.accessToken == "expired")
    }

    @MainActor
    @Test func cancellationDuringAuthenticationNeverSendsAndKeepsEnvironmentsSeparate() async throws {
        StubURLProtocol.prepare(body: Data("ok".utf8))
        let runner = DispatchRunner(sessionConfiguration: stubConfiguration())
        let request = SavedRequest(name: "auth wait", url: "https://example.test")
        let other = ApiEnvironment(name: "other")
        var resume: CheckedContinuation<String?, Never>?
        runner.start(request, environment: testEnvironment) {
            await withCheckedContinuation { resume = $0 }
        }
        while resume == nil { await Task.yield() }
        #expect(runner.isRunning(request.id, in: testEnvironment))
        #expect(!runner.isRunning(request.id, in: other))
        runner.cancel(request.id, in: testEnvironment)
        resume?.resume(returning: "Bearer cancelled")
        await runner.send(request, environment: other)
        #expect(runner.result(request.id, in: testEnvironment)?.failure == "Cancelled.")
        #expect(runner.result(request.id, in: other)?.body == "ok")
        #expect(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(!runner.isRunning(request.id, in: testEnvironment))
    }

    @MainActor
    @Test func invalidDestinationsNeverReachTheTransport() async {
        StubURLProtocol.prepare(body: Data("never sent".utf8))
        let runner = DispatchRunner(sessionConfiguration: stubConfiguration())
        for url in ["", "ftp://example.test", "https://example.test/:id"] {
            let request = SavedRequest(name: "invalid", url: url)
            await runner.send(request, environment: testEnvironment)
            #expect(runner.result(request.id, in: testEnvironment)?.failure == "That URL is not valid.")
        }
        #expect(StubURLProtocol.lastRequest == nil)
    }

    @MainActor
    private func authStore(in scratch: ScratchDirectory, session: URLSession,
                           grant: GrantType = .authorizationCodePKCE,
                           refreshToken: String? = "refresh") throws -> DispatchAuthStore {
        let defaults = SiteDefaults(
            dispatch: .init(oauth: .init(grant: grant, authURL: "https://id.example.test/authorize",
                                         tokenURL: "https://id.example.test/token", clientID: "client")),
            environments: [.init(name: testEnvironment.name)])
        let expired = OAuthToken(accessToken: "expired", refreshToken: refreshToken, tokenType: "Bearer",
                                 expiresAt: .now, obtainedAt: .now, identity: defaults.dispatchOAuth.identity)
        let encoded = String(decoding: try PersistentFile.makeEncoder().encode(expired), as: UTF8.self)
        let keychain = KeychainClient(read: { [.dispatchToken(for: testEnvironment.name): encoded] },
                                      write: { _ in })
        return DispatchAuthStore(storeURL: scratch.path("auth.json"), keychain: keychain,
                                 siteDefaults: defaults, session: session, openInBrowser: { _ in })
    }

    private func stubConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return configuration
    }
}

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var responseBody = Data()
    nonisolated(unsafe) private static var responseDelay: TimeInterval = 0
    nonisolated(unsafe) private static var responseChunkSize: Int?
    nonisolated(unsafe) private static var stopped = false
    nonisolated(unsafe) private static var receivedRequests: [URLRequest] = []
    private static let stateLock = NSLock()

    private let instanceLock = NSLock()
    private var responseWork: DispatchWorkItem?
    private var isStopped = false

    static var requests: [URLRequest] { stateLock.withLock { receivedRequests } }
    static var lastRequest: URLRequest? { requests.last }
    static var wasStopped: Bool { stateLock.withLock { stopped } }
    static func prepare(body: Data, delay: TimeInterval = 0, chunkSize: Int? = nil) {
        stateLock.withLock {
            responseBody = body
            responseDelay = delay
            responseChunkSize = chunkSize
            stopped = false
            receivedRequests = []
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (body, delay, chunkSize) = Self.stateLock.withLock {
            Self.receivedRequests.append(request)
            return (Self.responseBody, Self.responseDelay, Self.responseChunkSize)
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let response = HTTPURLResponse(url: self.request.url!,
                                           statusCode: 200,
                                           httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Length": "\(body.count)"])!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.deliver(body, offset: 0, chunkSize: chunkSize ?? body.count)
        }
        instanceLock.withLock { responseWork = work }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
    }

    override func stopLoading() {
        instanceLock.withLock {
            isStopped = true
            responseWork?.cancel()
            responseWork = nil
        }
        Self.stateLock.withLock { Self.stopped = true }
    }

    private func deliver(_ body: Data, offset: Int, chunkSize: Int) {
        guard !instanceLock.withLock({ isStopped }) else { return }
        guard offset < body.count else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let end = min(offset + max(1, chunkSize), body.count)
        client?.urlProtocol(self, didLoad: body[offset..<end])

        let work = DispatchWorkItem { [weak self] in
            self?.deliver(body, offset: end, chunkSize: chunkSize)
        }
        instanceLock.withLock { responseWork = work }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05, execute: work)
    }
}
