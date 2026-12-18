// The glyph a saved command can carry, so a row of chips can be read at a glance rather
// than only by name. A shortcut with no icon is the normal case, and nothing is drawn
// for it: an icon earns its place only when the reader chose one.
struct ShortcutIcon: Sendable {
    let symbol: String
    // What the glyph is meant to say, for the hint and for a reader who cannot see it.
    let label: String

    // The glyphs on offer, in the order a command is usually thought about: make it,
    // check it, read it, ship it, then the housekeeping around all of that. It is a
    // chosen set rather than every symbol the system has, because a picker of thousands
    // is a search problem and naming a command is not.
    static let catalogue: [ShortcutIcon] = [
        ShortcutIcon(symbol: "hammer", label: "Build"),
        ShortcutIcon(symbol: "play", label: "Run"),
        ShortcutIcon(symbol: "bolt", label: "Fast"),
        ShortcutIcon(symbol: "wrench.and.screwdriver", label: "Tools"),
        ShortcutIcon(symbol: "gearshape", label: "Settings"),
        ShortcutIcon(symbol: "terminal", label: "Terminal"),

        ShortcutIcon(symbol: "checkmark.seal", label: "Tests"),
        ShortcutIcon(symbol: "checklist", label: "Checks"),
        ShortcutIcon(symbol: "ladybug", label: "Debug"),
        ShortcutIcon(symbol: "magnifyingglass", label: "Search"),
        ShortcutIcon(symbol: "eye", label: "Watch"),
        ShortcutIcon(symbol: "waveform.path.ecg", label: "Health"),

        ShortcutIcon(symbol: "chevron.left.forwardslash.chevron.right", label: "Code"),
        ShortcutIcon(symbol: "curlybraces", label: "Format"),
        ShortcutIcon(symbol: "doc.text", label: "Document"),
        ShortcutIcon(symbol: "book", label: "Docs"),
        ShortcutIcon(symbol: "paintbrush", label: "Lint"),
        ShortcutIcon(symbol: "wand.and.stars", label: "Generate"),

        ShortcutIcon(symbol: "shippingbox", label: "Package"),
        ShortcutIcon(symbol: "arrow.up.circle", label: "Deploy"),
        ShortcutIcon(symbol: "cloud", label: "Cloud"),
        ShortcutIcon(symbol: "server.rack", label: "Server"),
        ShortcutIcon(symbol: "globe", label: "Web"),
        ShortcutIcon(symbol: "network", label: "Network"),

        ShortcutIcon(symbol: "arrow.triangle.branch", label: "Branch"),
        ShortcutIcon(symbol: "arrow.triangle.pull", label: "Merge"),
        ShortcutIcon(symbol: "arrow.down.circle", label: "Fetch"),
        ShortcutIcon(symbol: "externaldrive", label: "Disk"),
        ShortcutIcon(symbol: "cylinder.split.1x2", label: "Database"),
        ShortcutIcon(symbol: "chart.bar", label: "Report"),

        ShortcutIcon(symbol: "arrow.clockwise", label: "Restart"),
        ShortcutIcon(symbol: "trash", label: "Clean"),
        ShortcutIcon(symbol: "sparkles", label: "Tidy"),
        ShortcutIcon(symbol: "flame", label: "Hot"),
        ShortcutIcon(symbol: "lock", label: "Secrets"),
        ShortcutIcon(symbol: "star", label: "Favourite")
    ]
}
