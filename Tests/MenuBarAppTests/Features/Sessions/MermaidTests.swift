import AppKit
import Testing
import WebKit
@testable import MenuBarApp
@testable import StationCore

struct MermaidTests {
    @Test func distinguishesCompleteStreamingAndEmptyDiagramsFromCode() throws {
        for fence in ["```", "~~~"] {
            for source in ["flowchart LR\n A --> B", ""] {
                let complete = try #require(MessageSegment.split("\(fence)mermaid\n\(source)\n\(fence)").first)
                #expect(complete.isMermaid && complete.isDrawn && !complete.isOpen)
                #expect(complete.text == source)
                let streaming = try #require(MessageSegment.split("\(fence)mermaid\n\(source)").first)
                #expect(streaming.isMermaid && streaming.isOpen)
            }
        }
        #expect(MessageSegment.split("```text\nmermaid\n```").first?.isMermaid == false)
        let message = ChatMessage(role: .assistant, text: "Before\n```mermaid\nflowchart LR\n A --> B\n```\nAfter")
        #expect(TranscriptSearch.searchableTexts(of: message) == ["Before", "After"])
    }

    @MainActor @Test func rejectsEmptyAndOversizedDiagrams() {
        let style = DiagramStyle(dark: false, textScale: 1)
        for source in [" ", String(repeating: "a", count: 100_001)] {
            #expect(throws: MermaidDocument.Failure.self) {
                try MermaidDocument(.init(source: source, style: style))
            }
        }
    }
}

@MainActor
@Suite(.serialized)
struct MermaidWebTests {
    @Test func rendersOfflineAndKeepsInvalidSourceFromBecomingHTML() async throws {
        let coordinator = HTMLPreviewWebContent.Coordinator()
        let webView = HTMLPreviewWebContent.makeWebView(coordinator: coordinator)
        webView.frame = CGRect(x: 0, y: 0, width: 700, height: 400)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.center()
        window.orderFront(nil)
        defer {
            window.close()
            HTMLPreviewWebContent.dismantleNSView(webView, coordinator: coordinator)
            window.contentView = nil
        }
        var height: CGFloat = 0
        coordinator.onHeight = { height = $0 }
        let cases = [
            ("flowchart LR\n A[Request] --> B[Response]", false, "ready"),
            ("sequenceDiagram\n Client->>Server: Hello\n Server-->>Client: Ready", true, "ready"),
            ("erDiagram\n CUSTOMER ||--o{ ORDER : places", false, "ready"),
            ("not a diagram </script><script>window.injected = true</script>", false, "failed")
        ]
        for (source, dark, expected) in cases {
            let document = try MermaidDocument(.init(source: source, style: DiagramStyle(dark: dark, textScale: 1)))
            webView.loadHTMLString(document.html, baseURL: nil)
            let deadline = ContinuousClock.now + .seconds(20)
            var state: String?
            while ContinuousClock.now < deadline {
                state = (try? await webView.evaluateJavaScript("document.getElementById('diagram')?.dataset.state")) as? String
                if state != nil { break }
                try await Task.sleep(for: .milliseconds(30))
            }
            #expect(state == expected, "Rendering: \(source)")
            #expect(try await webView.evaluateJavaScript("window.injected === true") as? Bool == false)
            if expected == "ready" {
                #expect(try await webView.evaluateJavaScript("document.querySelector('#diagram svg') !== null") as? Bool == true)
            }
            // Clear the old page so its ready state cannot satisfy the next sample.
            _ = try await webView.evaluateJavaScript("delete document.getElementById('diagram').dataset.state")
        }
        #expect(height > 0)
        _ = try await webView.evaluateJavaScript("window.network = 'pending'; fetch('https://example.com').then(() => window.network = 'allowed').catch(() => window.network = 'blocked'); void 0")
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if (try? await webView.evaluateJavaScript("window.network")) as? String == "blocked" { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(try await webView.evaluateJavaScript("window.network") as? String == "blocked")
    }
}
