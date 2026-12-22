import AppKit
import SwiftUI
import StationCore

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
    // The banner that opens the other tools' pages, shorter since it carries no readings.
    static let bannerHeight: CGFloat = 124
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
            // Clipping only hides the overflow of a filled image; it still takes clicks
            // out to its full size, which on a wide window reaches over the header above.
            .contentShape(Rectangle())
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

// Where a tool is shown. From the library it is a page in the detail pane, under a
// header that leads back to the library. From inside a session it is a quick trip in a
// sheet, so the person keeps their place in the work.
enum ToolForm {
    case page, sheet
}

// The header band of a tool's page: the way back to the library, the tool's name, and
// its actions on the right.
struct ToolPageHeader<Trailing: View>: View {
    let title: String
    var background: Color = Theme.card
    @ViewBuilder let trailing: Trailing

    @Environment(ProjectStore.self) private var store

    var body: some View {
        HStack(spacing: Space.md) {
            ToolsBreadcrumb { store.selectTools() }
            Image(systemName: "chevron.right")
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(Typography.display)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.md)
            trailing
        }
        .padding(.horizontal, Space.xxxl)
        .headerBand(background)
    }
}

// The tool's painting on the right of a card, fading into the paper so the words on the
// left stay on plain ground. It drifts in from the right once when the page opens, or
// only fades under Reduce Motion.
struct ToolScenePanorama: View {
    let scene: ToolScene

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    var body: some View {
        GeometryReader { proxy in
            ToolScenePicture(scene: scene)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                             .init(color: .black, location: 0.35)],
                                     startPoint: .leading, endPoint: .trailing))
                .opacity(arrived ? 1 : 0)
                .offset(x: arrived || reduceMotion ? 0 : Space.xl)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .containerRelativeFrame(.horizontal) { width, _ in width * ToolsMetrics.heroPictureShare }
        .onAppear {
            guard !arrived else { return }
            withAnimation(reduceMotion ? Motion.reveal : Motion.arrive) { arrived = true }
        }
    }
}

// The banner that opens a tool's page: its name in the serif, one sentence on what it is
// for, and its painting on the right. A page whose state is worth seeing before anything
// else puts a row of `BannerChip`s under the sentence.
struct ToolBanner<Accessory: View>: View {
    let scene: ToolScene
    let title: String
    let subtitle: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(title)
                    .font(Typography.heading)
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Typography.body)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                accessory
                    .padding(.top, Space.xs)
            }
            .padding(Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
            ToolScenePanorama(scene: scene)
        }
        // The chips get a row of their own, so the banner grows by one control's height
        // rather than squeezing the words.
        .frame(height: Accessory.self == EmptyView.self
               ? ToolsMetrics.bannerHeight : ToolsMetrics.bannerHeight + ControlHeight.md)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Radius.floating))
        .overlay(RoundedRectangle(cornerRadius: Radius.floating).stroke(Theme.border))
    }
}

extension ToolBanner where Accessory == EmptyView {
    init(scene: ToolScene, title: String, subtitle: String) {
        self.init(scene: scene, title: title, subtitle: subtitle) { EmptyView() }
    }
}

// A live reading on a tool's banner that is also a shortcut, such as "2 of 5 running"
// opening the overview. The tone says whether it needs a look: plain, waiting on the
// person (amber), or gone wrong (red). The words carry the meaning, so the tone is never
// the only signal. A count that changes rises into place.
struct BannerChip: View {
    enum Tone: Equatable { case plain, waiting, failed }

    let text: String
    var icon: String? = nil
    // A dot in place of an icon, such as green while something runs.
    var dot: Color? = nil
    var tone: Tone = .plain
    var hint: String? = nil
    let action: () -> Void

    @State private var hovering = false

    private var ink: Color {
        switch tone {
        case .plain: Color.primary
        case .waiting: ConcernTone.choice.ink
        case .failed: ConcernTone.failed.ink
        }
    }

    private var wash: Color {
        switch tone {
        case .plain: Theme.card
        case .waiting: ConcernTone.choice.wash
        case .failed: ConcernTone.failed.wash
        }
    }

    private var edge: Color {
        switch tone {
        case .plain: Theme.border
        case .waiting: ConcernTone.choice.edge
        case .failed: ConcernTone.failed.edge
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.sm) {
                if let dot {
                    Circle().fill(dot).frame(width: Space.md, height: Space.md)
                } else if let icon {
                    Image(systemName: icon).font(Typography.caption.weight(.semibold))
                }
                Text(text)
                    .font(Typography.body)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .foregroundStyle(ink)
            .padding(.horizontal, Space.lg)
            .frame(height: ControlHeight.md)
            .background(Capsule().fill(hovering && tone == .plain ? Theme.field : wash))
            .overlay(Capsule().strokeBorder(edge))
            .contentShape(Capsule())
            .motion(Motion.pop, value: text)
            .motion(Motion.hover, value: hovering)
        }
        .buttonStyle(.plain)
        .hoverLift(hovering)
        .onPointerHover { hovering = $0 }
        .appTooltip(hint ?? text)
        .accessibilityHint(hint ?? "")
    }
}
