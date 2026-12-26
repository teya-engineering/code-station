import Foundation

// The project colours as plain sRGB values, so code with no UI, such as the feed a remote
// client reads, gives a project the same colour the window does.
//
// They walk the whole colour wheel rather than staying near the rest of the palette,
// because two projects sitting next to each other have to be told apart at a glance.
package enum ProjectWheel {
    package typealias RGB = (red: Double, green: Double, blue: Double)

    // The colour itself, and the darker ink that carries on a pale tile.
    package static let tints: [(colour: RGB, ink: RGB)] = [
        ((0.184, 0.498, 0.851), (0.118, 0.329, 0.576)),
        ((0.337, 0.380, 0.851), (0.212, 0.247, 0.600)),
        ((0.541, 0.333, 0.851), (0.361, 0.200, 0.588)),
        ((0.737, 0.267, 0.737), (0.514, 0.184, 0.514)),
        ((0.851, 0.239, 0.467), (0.600, 0.145, 0.310)),
        ((0.851, 0.251, 0.184), (0.588, 0.161, 0.114)),
        ((0.878, 0.416, 0.122), (0.620, 0.282, 0.071)),
        ((0.851, 0.604, 0.043), (0.576, 0.404, 0.039)),
        ((0.631, 0.416, 0.239), (0.431, 0.271, 0.137)),
        ((0.549, 0.651, 0.075), (0.361, 0.431, 0.039)),
        ((0.184, 0.639, 0.333), (0.114, 0.431, 0.220)),
        ((0.071, 0.627, 0.659), (0.043, 0.420, 0.439))
    ]

    // Hashed rather than summed: summing the scalars would be stable across launches too,
    // but it lands names built from the same letters on the same tint, which is most of a
    // project list.
    package static func index(for name: String) -> Int {
        let hash = StableHash.fnv1a(name)
        let index = Int(hash % UInt64(tints.count))
        guard index == boardIndex else { return index }
        // Only the names that would land on the board's colour move, so every other
        // project keeps the colour it has always had.
        let step = 1 + Int((hash / UInt64(tints.count)) % UInt64(tints.count - 1))
        return (index + step) % tints.count
    }

    // The brown belongs to message boards. It stays in the list so the other colours
    // keep their places, but no project is given it.
    package static let boardIndex = 8

    // As a light appearance draws it, which is what a client with its own theme starts from.
    package static func hex(for name: String, ink: Bool = false) -> String {
        let tint = tints[index(for: name)]
        let rgb = ink ? tint.ink : tint.colour
        return String(format: "#%02X%02X%02X", Int(rgb.red * 255), Int(rgb.green * 255),
                      Int(rgb.blue * 255))
    }
}
