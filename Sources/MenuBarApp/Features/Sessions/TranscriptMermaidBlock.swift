import SwiftUI
import StationCore

struct TranscriptMermaidBlock: View {
    let segment: MessageSegment
    @Environment(\.colorScheme) private var colourScheme
    @Environment(\.textScale) private var textScale
    @Environment(DialogPresenter.self) private var dialogs
    @State private var document: MermaidDocument?
    @State private var failure: String?
    @State private var showSource = false
    @State private var height = DiagramMetrics.initialHeight

    private var request: MermaidDocument.Input? {
        segment.isOpen ? nil : MermaidDocument.Input(
            source: segment.text,
            style: DiagramStyle(dark: colourScheme == .dark, textScale: textScale))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.lg) {
                Label("Diagram", systemImage: "point.3.connected.trianglepath.dotted")
                    .scaledText(Typography.Size.caption, .medium)
                Spacer(minLength: Space.md)
                CopyButton { segment.text }
                    .accessibilityLabel("Copy diagram source")
                InlineLink(title: showSource ? "Hide source" : "Source", size: Typography.Size.caption) {
                    showSource.toggle()
                }
                .accessibilityValue(showSource ? "Expanded" : "Collapsed")
                if let document {
                    InlineLink(title: "Expand", size: Typography.Size.caption) { expand(document) }
                }
            }
            .padding(Space.lg)
            Hairline()
            if segment.isOpen {
                message("Waiting for the rest of the diagram…")
            } else if let failure {
                message(failure)
            } else if let document {
                HTMLPreviewWebContent(html: document.html, background: Theme.card, onHeight: { height = $0 },
                                      onFailure: { _ in failure = "The diagram stopped. Its source is still available." })
                    .frame(height: min(max(height, DiagramMetrics.minimumHeight), DiagramMetrics.maximumHeight))
            } else {
                message("Drawing diagram…")
            }
            if showSource {
                MarkdownCodeBlock(segment: segment)
                    .padding(Space.lg)
                    .transition(.fold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .smoothlyResizes(when: showSource)
        .task(id: request) {
            document = nil
            failure = nil
            guard let request else { return }
            let result = await Task.detached { Result { try MermaidDocument(request) } }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let loaded): document = loaded
            case .failure(let error): failure = error.localizedDescription
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .scaledText(Typography.Size.detail)
            .foregroundStyle(.secondary)
            .padding(Space.xl)
    }

    private func expand(_ document: MermaidDocument) {
        let size = NSApp.keyWindow?.contentView?.bounds.size
            ?? CGSize(width: DiagramMetrics.expandedWidth, height: DiagramMetrics.expandedHeight)
        dialogs.show(Dialog(
            title: "Diagram",
            content: AnyView(HTMLPreviewWebContent(html: document.html, background: Theme.card)
                .frame(height: max(DiagramMetrics.initialHeight,
                                   min(DiagramMetrics.expandedHeight, size.height - Space.pane * 8)))),
            actions: [.init(label: "Close", kind: .cancel)],
            width: min(DiagramMetrics.expandedWidth, size.width - Space.pane * 2)))
    }
}
