import Foundation
import Testing
import WebKit
@testable import MenuBarApp
@testable import StationCore

struct MobilePageTests {
    @Test func servesBundledAssetsWithTheRightTypesAndPolicy() async throws {
        let server = LANWebSocketServer(page: MobilePage.data, resource: { MobilePage.resource($0) },
                                        onOpen: { _, _, _ in }, onMessage: { _, _ in }, onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }
        let root = "http://127.0.0.1:\(port)"
        let (page, response) = try await URLSession.shared.data(from: URL(string: root + "/mobile/test")!)
        let html = String(decoding: page, as: UTF8.self)
        #expect(html.contains("/assets/mobile-session.css"))
        #expect(html.contains("/assets/mobile-session.js"))
        let policy = try #require((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Security-Policy"))
        #expect(policy.contains("script-src 'self'"))
        #expect(policy.contains("style-src 'self'"))
        for (ext, type) in [("js", "text/javascript"), ("css", "text/css")] {
            let path = "/assets/mobile-session.\(ext)"
            let expected = try #require(MobilePage.resource(path))
            let (data, response) = try await URLSession.shared.data(from: URL(string: root + path)!)
            let http = try #require(response as? HTTPURLResponse)
            #expect(http.statusCode == 200)
            #expect(http.value(forHTTPHeaderField: "Content-Type") == type + "; charset=utf-8")
            #expect(data == expected.data)
        }
        #expect(MobilePage.resource("/assets/../site-defaults.json") == nil)
        let (_, missing) = try await URLSession.shared.data(from: URL(string: root + "/assets/missing.js")!)
        #expect((missing as? HTTPURLResponse)?.statusCode == 404)
    }

    // The page draws everything from its script, so a script that stops part way leaves the
    // phone looking at a blank cover. Nothing else runs the script, so this loads the page
    // the way a phone does and fails on any error it throws or any file it cannot fetch.
    @MainActor
    @Test func thePageStartsWithoutAScriptError() async throws {
        let server = LANWebSocketServer(page: MobilePage.data, resource: { MobilePage.resource($0) },
                                        onOpen: { _, _, _ in }, onMessage: { _, _ in }, onClose: { _ in })
        let port = try await server.start()
        defer { server.stop() }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source: """
            window.pageErrors = [];
            addEventListener('error', event => pageErrors.push(event.message
              || `could not load ${event.target.src || event.target.href}`), true);
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 780), configuration: configuration)
        webView.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/m/test")!))

        let loaded = "String(location.pathname === '/m/test' && document.readyState === 'complete')"
        let deadline = ContinuousClock.now + .seconds(30)
        while try await webView.evaluateJavaScript(loaded) as? String != "true" {
            try #require(ContinuousClock.now < deadline, "The page never finished loading.")
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(try await webView.evaluateJavaScript("pageErrors.join('; ')") as? String == "")
        let cover = try await webView.evaluateJavaScript("document.getElementById('gate').textContent") as? String
        #expect(cover?.contains("Connecting to your Mac") == true)
    }
}
