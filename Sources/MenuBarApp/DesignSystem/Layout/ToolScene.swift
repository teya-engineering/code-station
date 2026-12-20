import AppKit
import SwiftUI

// Each tool has a place of its own in the same painted world as the station on Home: a
// radio telescope for MCP servers, a reading room for skills, a harbour for Docker, a
// mail plane for Dispatch, an express train for shortcuts and a signal box for settings.
// The picture is how a tool is found at a glance, so it is the same wherever it shows.
enum ToolScene: String, CaseIterable {
    case mcp, skills, docker, dispatch, shortcuts, settings

    // Loaded once each, since the library and the Docker page share them.
    @MainActor private static var cache: [ToolScene: NSImage] = [:]

    @MainActor var image: NSImage? {
        if let image = Self.cache[self] { return image }
        let image = AppResources.bundle.url(forResource: "tool-scene-\(rawValue)", withExtension: "jpg")
            .flatMap(NSImage.init(contentsOf:))
        Self.cache[self] = image
        return image
    }

    // Every painting is three times as wide as it is tall.
    static let aspectRatio: CGFloat = 3
}

enum ToolsMetrics {
    // The narrowest a card in the library may be before the grid drops a column.
    static let cardMinimumWidth: CGFloat = 240
    // How tall the painting stands on a card in the library.
    static let cardPictureHeight: CGFloat = 104
    // The widest the library grows, so its cards keep their shape on a wide window.
    static let libraryWidth: CGFloat = 1120
    // The Docker page's opening card, and how much of its width the painting takes.
    static let heroHeight: CGFloat = 176
    static let heroPictureShare: CGFloat = 0.46
    // The underline under the picked list on the Docker page.
    static let tabUnderline: CGFloat = 2
}

// The painting, cut to fill whatever frame it is given and kept centred, so a narrow
// card crops both sides rather than squashing the picture.
struct ToolScenePicture: View {
    let scene: ToolScene

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = scene.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Theme.sunken
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

// One tool in the library: its painting on top, then its mark, its name and one reading
// of how it stands, such as how many servers there are or how many containers run. The
// whole card is the button.
struct ToolSceneCard: View {
    let scene: ToolScene
    let title: String
    let icon: String
    let detail: String
    var detailColour: Color? = nil
    var showsUpdate = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ToolScenePicture(scene: scene)
                    .frame(height: ToolsMetrics.cardPictureHeight)
                Hairline(Theme.border)
                HStack(spacing: Space.lg) {
                    Image(systemName: icon)
                        .font(Typography.body.weight(.semibold))
                        .foregroundStyle(hovering ? Theme.accent : Theme.secondaryText)
                        .frame(width: ControlHeight.sm, height: ControlHeight.sm)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        HStack(spacing: Space.sm) {
                            Text(title)
                                .font(Typography.body.weight(.semibold))
                                .lineLimit(1)
                            if showsUpdate {
                                UpdateIndicator()
                                    .transition(.fadeIn)
                            }
                        }
                        Text(detail)
                            .font(Typography.caption)
                            .foregroundStyle(detailColour ?? Theme.secondaryText)
                            .lineLimit(1)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                        .font(Typography.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .opacity(hovering ? 1 : 0)
                        .offset(x: hovering ? 0 : -Space.xs)
                }
                .padding(Space.card)
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card)
                .stroke(hovering ? Theme.accent.opacity(0.55) : Theme.border))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card))
            .motion(Motion.hover, value: hovering)
            .motion(Motion.reveal, value: detail)
        }
        .buttonStyle(.plain)
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(.isButton)
    }
}

// The way back to the library from a tool's own page, at the head of its header band:
// the library's mark and name, quiet until pointed at.
struct ToolsBreadcrumb: View {
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                Image(systemName: "square.grid.2x2")
                    .font(Typography.body.weight(.medium))
                Text("Tools")
                    .font(Typography.body)
            }
            .foregroundStyle(hovering ? Theme.accent : Theme.secondaryText)
            .padding(.horizontal, Space.xs)
            .frame(height: ControlHeight.md)
            .contentShape(Rectangle())
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .accessibilityLabel("Back to Tools")
    }
}
