import Foundation
import StationCore

struct MermaidDocument: Sendable {
    struct Input: Equatable, Sendable {
        let source: String
        let style: DiagramStyle
    }

    enum Failure: LocalizedError {
        case unavailable, empty, tooLarge

        var errorDescription: String? {
            switch self {
            case .unavailable: "The diagram renderer is missing. Rebuild or reinstall the app."
            case .empty: "This diagram has no source."
            case .tooLarge: "This diagram is too large to draw. You can still read or copy its source."
            }
        }
    }

    let html: String
    private static let runtime: String? = {
        guard let url = AppResources.bundle.url(forResource: "mermaid-12.4.1.min", withExtension: "js")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    init(_ input: Input) throws {
        guard !input.source.trimmed.isEmpty else { throw Failure.empty }
        guard input.source.utf8.count <= 100_000 else { throw Failure.tooLarge }
        guard let runtime = Self.runtime else { throw Failure.unavailable }
        let style = input.style
        // Base64 keeps diagram labels from becoming HTML or ending the script tag.
        let source = Data(input.source.utf8).base64EncodedString()
        html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none';
          script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:;
          connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'">
        <style>
        :root { color-scheme: \(style.dark ? "dark" : "light"); background: \(style.surface); }
        body { margin: 0; padding: \(Space.xl)px; display: flow-root; box-sizing: border-box;
          background: \(style.surface); color: \(style.ink);
          font: \(style.textSize)px -apple-system, BlinkMacSystemFont, sans-serif; }
        #diagram { text-align: center; }
        #diagram svg { height: auto; }
        *, *::before, *::after { animation: none !important; transition: none !important; }
        </style></head><body>
        <div id="diagram" role="group" aria-label="Mermaid diagram">Drawing diagram…</div>
        <script>\(runtime)</script>
        <script>
        (async () => {
          const target = document.getElementById('diagram');
          try {
            mermaid.initialize({ startOnLoad: false, securityLevel: 'strict',
              suppressErrorRendering: true, maxTextSize: 100000, maxEdges: 500,
              htmlLabels: false, theme: 'base', fontFamily: '-apple-system, sans-serif',
              secure: ['secure', 'securityLevel', 'startOnLoad', 'maxTextSize', 'maxEdges',
                'suppressErrorRendering', 'htmlLabels', 'theme', 'themeVariables'],
              themeVariables: { darkMode: \(style.dark), fontSize: '\(style.textSize)px',
                background: '\(style.surface)', primaryColor: '\(style.node)',
                primaryTextColor: '\(style.ink)', primaryBorderColor: '\(style.accent)',
                secondaryColor: '\(style.surface)', tertiaryColor: '\(style.node)',
                lineColor: '\(style.accent)', textColor: '\(style.ink)',
                edgeLabelBackground: '\(style.surface)' }
            });
            const source = new TextDecoder().decode(Uint8Array.from(atob('\(source)'), c => c.charCodeAt(0)));
            const result = await mermaid.render('transcript-diagram', source);
            target.innerHTML = result.svg;
            target.dataset.state = 'ready';
          } catch (_) {
            target.textContent = 'This diagram could not be drawn. Choose Source to read or copy it.';
            target.removeAttribute('role');
            target.removeAttribute('aria-label');
            target.dataset.state = 'failed';
          }
        })();
        </script></body></html>
        """
    }
}
