import AppKit
import SwiftUI
import StationCore

// Web diagrams take the same palette and reading size as the native card around them.
struct DiagramStyle: Equatable, Sendable {
    let dark: Bool
    let textSize: CGFloat
    let surface: String
    let ink: String
    let accent: String
    let node: String

    @MainActor init(dark: Bool, textScale: CGFloat) {
        self.dark = dark
        textSize = Typography.Size.body * textScale
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        func hex(_ colour: NSColor) -> String {
            var result = ""
            appearance.performAsCurrentDrawingAppearance {
                let rgb = colour.usingColorSpace(.sRGB)!
                result = String(format: "#%02x%02x%02x", Int((rgb.redComponent * 255).rounded()),
                                Int((rgb.greenComponent * 255).rounded()),
                                Int((rgb.blueComponent * 255).rounded()))
            }
            return result
        }
        surface = hex(NSColor(Theme.card))
        ink = hex(.labelColor)
        accent = hex(Theme.accentNSColor)
        node = hex(NSColor(Theme.solid(Theme.field, on: Theme.card)))
    }
}
