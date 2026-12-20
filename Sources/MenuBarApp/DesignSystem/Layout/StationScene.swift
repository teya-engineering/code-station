import AppKit
import SwiftUI

// The painted station a screen opens under: a red train at a hillside station above a
// valley, and the same view by night in the dark appearance. The left of each painting
// is open sky on purpose, so the words laid over it stay readable without a scrim.
struct StationScene<Content: View>: View {
    let height: CGFloat
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    private var isNight: Bool { colorScheme == .dark }

    var body: some View {
        ZStack(alignment: .leading) {
            painting
            content
                .opacity(arrived ? 1 : 0)
                .offset(y: arrived || reduceMotion ? 0 : Space.sm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .clipped()
        .onAppear {
            guard !arrived else { return }
            withAnimation(reduceMotion ? Motion.reveal : Motion.arrive) { arrived = true }
        }
    }

    private var painting: some View {
        // The painting always covers the banner at its own shape, so a narrow window
        // crops both sides and keeps the train and the station near the middle in view.
        // The sky rides on the same frame, so the birds and stars stay where they were
        // painted to be.
        GeometryReader { proxy in
            let size = StationSceneArt.paintingSize(covering: proxy.size)
            ZStack {
                Self.paint(StationSceneArt.day)
                Self.paint(StationSceneArt.night)
                    .opacity(isNight ? 1 : 0)
                    .motion(Motion.ring, value: isNight)
                StationSky(isNight: isNight)
            }
            .frame(width: size.width, height: size.height)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .clipped()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private static func paint(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
        } else {
            Theme.sunken
        }
    }
}

// Loaded once, since every screen that shows the scene shares the same two paintings.
enum StationSceneArt {
    static let day = load("station-scene-valley")
    static let night = load("station-scene-midnight")

    private static func load(_ name: String) -> NSImage? {
        AppResources.bundle.url(forResource: name, withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
    }

    // Both paintings are three times as wide as they are tall.
    static let aspectRatio: CGFloat = 3

    static func paintingSize(covering banner: CGSize) -> CGSize {
        let width = max(banner.width, banner.height * aspectRatio)
        return CGSize(width: width, height: width / aspectRatio)
    }

    // The banner keeps close to the painting's own shape on a wide window, and stops
    // short of crowding the page on a tall or narrow one.
    static func bannerHeight(forWidth width: CGFloat) -> CGFloat {
        min(max(width / 4.6, 180), 300)
    }
}
