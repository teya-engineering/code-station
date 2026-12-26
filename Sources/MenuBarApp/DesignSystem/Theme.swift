import SwiftUI
import StationCore

// Central palette and small style helpers so the whole UI reads as one system.
enum Theme {
    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    static func adaptiveNSColor(light: NSColor,
                                dark: NSColor) -> NSColor {
        NSColor(name: nil) { isDark($0) ? dark : light }
    }

    static func adaptive(light: NSColor,
                         dark: NSColor) -> Color {
        Color(nsColor: adaptiveNSColor(light: light, dark: dark))
    }

    // See-through colours laid one over another on a solid one, as a single solid colour.
    // For a mark that cuts its own edge out of the surface it sits on, which a
    // see-through colour cannot do: it would show the mark through the cut.
    static func solid(_ layers: Color..., on base: Color) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var result = NSColor.clear
            appearance.performAsCurrentDrawingAppearance {
                result = layers.reduce(NSColor(base).usingColorSpace(.sRGB) ?? .clear) { under, layer in
                    guard let top = NSColor(layer).usingColorSpace(.sRGB) else { return under }
                    let share = top.alphaComponent
                    return NSColor(srgbRed: top.redComponent * share + under.redComponent * (1 - share),
                                   green: top.greenComponent * share + under.greenComponent * (1 - share),
                                   blue: top.blueComponent * share + under.blueComponent * (1 - share),
                                   alpha: 1)
                }
            }
            return result
        })
    }

    // Every surface has a light and a dark value. Text falls through to SwiftUI's adaptive
    // colours, so a surface that stayed light in dark mode would leave white text on a
    // white card. Values are Lemonade's neutral tokens.
    //
    // The canvas a pane sits on. The sidebar is a shade under it and a card a shade over
    // it, so the three surfaces separate without a single line between them. The dark
    // side is a warm charcoal rather than near black: near black leaves too little room
    // for the shades to show, and bright text on it glares.
    static let canvasLightNSColor = NSColor(srgbRed: 0.961, green: 0.953, blue: 0.929, alpha: 1)
    static let canvasDarkNSColor = NSColor(srgbRed: 0.122, green: 0.122, blue: 0.110, alpha: 1)
    static let backgroundNSColor = adaptiveNSColor(light: canvasLightNSColor,
                                                   dark: canvasDarkNSColor)
    static let background = Color(nsColor: backgroundNSColor)
    static let sidebar = adaptive(
        light: NSColor(srgbRed: 0.937, green: 0.929, blue: 0.898, alpha: 1),
        dark: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.094, alpha: 1))
    static let cardLightNSColor = NSColor(srgbRed: 1, green: 0.992, blue: 0.965, alpha: 1)
    static let cardDarkNSColor = NSColor(srgbRed: 0.173, green: 0.169, blue: 0.157, alpha: 1)
    static let card = adaptive(light: cardLightNSColor, dark: cardDarkNSColor)
    static let secondaryText = adaptive(
        light: NSColor(srgbRed: 106.0 / 255, green: 108.0 / 255, blue: 96.0 / 255, alpha: 1),
        dark: .secondaryLabelColor)
    // The quieter text where it lies on a wash of colour, such as a post on a swarm's
    // board or the swarm band. A wash darkens paper and lightens charcoal, so the grey
    // is a step deeper on one and a step brighter on the other to stay readable.
    static let secondaryTextOnWash = adaptive(
        light: NSColor(srgbRed: 96.0 / 255, green: 98.0 / 255, blue: 87.0 / 255, alpha: 1),
        dark: NSColor(white: 1, alpha: 0.7))
    static let field = adaptive(
        light: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.082, alpha: 0.05),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.05))
    // The quieter fill under a row inside a card, where `field` would read as a control.
    static let sunken = adaptive(
        light: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.082, alpha: 0.035),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.035))

    // Filled controls stay deep enough for white labels. The adaptive accent is used on
    // surfaces, where the same deep green would not have enough contrast in dark mode.
    static let accentFill = Color(red: 0.184, green: 0.290, blue: 0.200)
    // Words and marks on a filled control or a filled status dot. The fills stay deep in
    // both appearances, so this does not change with them.
    static let onFill = Color.white
    static let accentNSColor = adaptiveNSColor(
        light: NSColor(srgbRed: 0.184, green: 0.290, blue: 0.200, alpha: 1),
        dark: NSColor(srgbRed: 0.58, green: 0.76, blue: 0.60, alpha: 1))
    static let accent = Color(nsColor: accentNSColor)
    // The row picked in a list or menu, laid behind it so its words stay readable.
    static let selectionWash = accent.opacity(0.1)
    static let dotOn = Color(red: 0.243, green: 0.478, blue: 0.275)
    // The same green read as words on a green band, lifted in dark mode where the light
    // itself sinks into the band behind it.
    static let dotOnText = adaptive(
        light: NSColor(srgbRed: 0.243, green: 0.478, blue: 0.275, alpha: 1),
        dark: NSColor(srgbRed: 0.49, green: 0.72, blue: 0.52, alpha: 1))
    static let dotOff = Color(red: 0.66, green: 0.66, blue: 0.63)
    // Something that is gone for good, as opposed to off and able to come back.
    static let dotGone = dotOff.opacity(0.4)
    static let secret = Color(red: 0.72, green: 0.52, blue: 0.20)
    // Something has stopped and is waiting to be looked at, as opposed to the green of
    // something running on its own.
    static let attention = Color(red: 0.788, green: 0.545, blue: 0.118)
    // The same amber read as words rather than as a light, which has to carry on a
    // pale card.
    static let attentionText = adaptive(
        light: NSColor(srgbRed: 0.541, green: 0.365, blue: 0.063, alpha: 1),
        dark: NSColor(srgbRed: 0.90, green: 0.72, blue: 0.36, alpha: 1))
    // The amber laid faintly behind its own words, and the line round that wash.
    static let attentionWash = wash(NSColor(attention), light: 0.11, dark: 0.14)
    static let attentionEdge = attention.opacity(0.38)

    // An agent that only reads and proposes. Blue sits apart from the green, plain and
    // amber of the levels that let it act, so a session that can change nothing is never
    // mistaken for one that can. WarningContrastTests measures it on its own tint.
    static let plan = adaptive(
        light: NSColor(srgbRed: 0.190, green: 0.380, blue: 0.620, alpha: 1),
        dark: NSColor(srgbRed: 0.538, green: 0.686, blue: 0.881, alpha: 1))

    // A Design session set to go all out. Violet is the project wheel's ink, kept clear of
    // the green, amber, blue and red the shield beside it uses to mean trust levels. The
    // dark side is lifted until the pill's words read on its own tint.
    static let showcase = adaptive(
        light: NSColor(srgbRed: 0.361, green: 0.200, blue: 0.588, alpha: 1),
        dark: NSColor(srgbRed: 0.740, green: 0.598, blue: 0.974, alpha: 1))

    static let snoozeSurface = adaptive(
        light: NSColor(srgbRed: 236.0 / 255, green: 230.0 / 255, blue: 242.0 / 255, alpha: 1),
        dark: NSColor(srgbRed: 57.0 / 255, green: 49.0 / 255, blue: 62.0 / 255, alpha: 1))
    static let snoozeText = adaptive(
        light: NSColor(srgbRed: 105.0 / 255, green: 81.0 / 255, blue: 118.0 / 255, alpha: 1),
        dark: NSColor(srgbRed: 201.0 / 255, green: 182.0 / 255, blue: 220.0 / 255, alpha: 1))
    static let snoozePaper = adaptive(
        light: NSColor(srgbRed: 222.0 / 255, green: 209.0 / 255, blue: 233.0 / 255, alpha: 1),
        dark: NSColor(srgbRed: 89.0 / 255, green: 71.0 / 255, blue: 99.0 / 255, alpha: 1))
    static let snoozeEdge = adaptive(
        light: NSColor(srgbRed: 194.0 / 255, green: 172.0 / 255, blue: 207.0 / 255, alpha: 1),
        dark: NSColor(srgbRed: 117.0 / 255, green: 97.0 / 255, blue: 128.0 / 255, alpha: 1))

    // The mark on anything the app itself owns: the brand tile, and Home wherever it
    // needs a colour of its own.
    static let brand = Color(red: 0.867, green: 0.878, blue: 0.282)

    // A swarm coordinator's crown and its edge. Gold in both appearances, since it is a
    // drawing of a thing and not a state.
    static let crown = Color(red: 0.941, green: 0.761, blue: 0.235)
    static let crownEdge = Color(red: 0.663, green: 0.471, blue: 0.102)
    // The dark parts of a bobblehead that are not its agent's colour: a cap's peak, a
    // keyboard, and what shows behind a picture that does not fill its frame.
    static let figureInk = Color(red: 0.082, green: 0.086, blue: 0.059)
    // The paper edge round a bobblehead's picture, which stays pale on a dark floor so
    // the head still reads as a cut-out.
    static let figurePaper = Color(red: 1, green: 0.992, blue: 0.965)

    // The wordmark's green, teal and gold stay deep on paper and light on charcoal.
    static let wordmarkColours: [Color] = [
        adaptive(light: NSColor(srgbRed: 0.20, green: 0.36, blue: 0.25, alpha: 1),
                 dark: NSColor(srgbRed: 0.65, green: 0.82, blue: 0.47, alpha: 1)),
        adaptive(light: NSColor(srgbRed: 0.09, green: 0.39, blue: 0.40, alpha: 1),
                 dark: NSColor(srgbRed: 0.43, green: 0.79, blue: 0.77, alpha: 1)),
        adaptive(light: NSColor(srgbRed: 0.48, green: 0.36, blue: 0.12, alpha: 1),
                 dark: NSColor(srgbRed: 0.87, green: 0.80, blue: 0.48, alpha: 1))
    ]

    // The app listening through the microphone. Dictation is the app's own feature, so it
    // wears the brand lime, kept apart from the green of an agent at work, the red of a
    // turn that can be stopped and the amber of something waiting. Lime is only on screen
    // while the app is listening, so it always means the microphone is open.
    // WarningContrastTests measures the inks on their surfaces.
    static let listenFill = brand
    // Ink on the lime fill, which is the same lime in both appearances.
    static let listenOnFill = Color(red: 0.173, green: 0.176, blue: 0.031)
    // Words on the pale lime tint of the notice row.
    static let listenInk = adaptive(
        light: NSColor(srgbRed: 0.353, green: 0.365, blue: 0.071, alpha: 1),
        dark: NSColor(srgbRed: 0.871, green: 0.882, blue: 0.420, alpha: 1))
    static let listenTint = adaptive(
        light: NSColor(srgbRed: 0.867, green: 0.878, blue: 0.282, alpha: 0.22),
        dark: NSColor(srgbRed: 0.867, green: 0.878, blue: 0.282, alpha: 0.14))
    static let listenEdgeNSColor = adaptiveNSColor(
        light: NSColor(srgbRed: 0.520, green: 0.530, blue: 0.070, alpha: 1),
        dark: NSColor(srgbRed: 0.800, green: 0.812, blue: 0.259, alpha: 1))
    static let listenEdge = Color(nsColor: listenEdgeNSColor)
    static let listenGlow = brand.opacity(0.38)

    static let botStage = Color(red: 0.075, green: 0.463, blue: 0.459)
    static let botSelection = adaptive(
        light: NSColor(srgbRed: 0.898, green: 0.922, blue: 0.855, alpha: 1),
        dark: NSColor(srgbRed: 0.188, green: 0.243, blue: 0.161, alpha: 1))

    // Leaf, one of the colours a person's own messages can wear (see MessageColour). It
    // is the brand yellow taken most of the way to a leaf green.
    static let userMessage = adaptive(
        light: NSColor(srgbRed: 0.902, green: 0.914, blue: 0.784, alpha: 1),
        dark: NSColor(srgbRed: 0.204, green: 0.220, blue: 0.149, alpha: 1))
    static let userMessageRing = Color(red: 0.471, green: 0.502, blue: 0.196).opacity(0.3)

    // Diff colours, shared by the changes screen, the chat's edit cards, and the
    // +N / -N counters everywhere.
    private static let additionLight = NSColor(srgbRed: 0.184, green: 0.420, blue: 0.227, alpha: 1)
    private static let additionDark = NSColor(srgbRed: 0.612, green: 0.769, blue: 0.416, alpha: 1)
    private static let deletionLight = NSColor(srgbRed: 0.639, green: 0.239, blue: 0.188, alpha: 1)
    private static let deletionDark = NSColor(srgbRed: 0.851, green: 0.388, blue: 0.357, alpha: 1)
    static let additionNSColor = adaptiveNSColor(light: additionLight, dark: additionDark)
    static let addition = Color(nsColor: additionNSColor)
    static let deletionNSColor = adaptiveNSColor(light: deletionLight, dark: deletionDark)
    static let deletion = Color(nsColor: deletionNSColor)
    // The words within a changed line that actually changed. Drawn over the line's own
    // band, so they read as the same colour a step stronger.
    static let additionEmphasisNSColor = adaptiveNSColor(
        light: additionLight.withAlphaComponent(0.28), dark: additionDark.withAlphaComponent(0.28))
    static let additionEmphasis = Color(nsColor: additionEmphasisNSColor)
    static let deletionEmphasisNSColor = adaptiveNSColor(
        light: deletionLight.withAlphaComponent(0.24), dark: deletionDark.withAlphaComponent(0.30))
    static let deletionEmphasis = Color(nsColor: deletionEmphasisNSColor)
    // `deletion` read as words rather than as a mark. Charcoal sinks the red under 4.5:1 on
    // its own tint, so the dark side is lifted; paper keeps the same red.
    static let deletionText = adaptive(
        light: deletionLight,
        dark: NSColor(srgbRed: 0.928, green: 0.544, blue: 0.513, alpha: 1))

    // Removed lines counted on a wash of colour, such as the swarm band. A wash on
    // charcoal is lighter than the card, so the red is lifted once more to stay readable.
    static let deletionTextOnWash = adaptive(
        light: deletionLight,
        dark: NSColor(srgbRed: 0.960, green: 0.660, blue: 0.630, alpha: 1))

    // A merged pull request, in GitHub's merge purple. Only a pull request wears it.
    static let mergedNSColor = adaptiveNSColor(
        light: NSColor(srgbRed: 0.510, green: 0.314, blue: 0.875, alpha: 1),
        dark: NSColor(srgbRed: 0.639, green: 0.443, blue: 0.969, alpha: 1))
    static let merged = Color(nsColor: mergedNSColor)
    static let mergedText = adaptive(
        light: NSColor(srgbRed: 0.400, green: 0.224, blue: 0.729, alpha: 1),
        dark: NSColor(srgbRed: 0.745, green: 0.612, blue: 0.980, alpha: 1))

    // A colour laid faintly behind words of the same colour, as a badge's fill. Charcoal
    // swallows a tint that paper shows, so each side takes its own share of it.
    static func wash(_ colour: NSColor, light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            var resolved = colour
            appearance.performAsCurrentDrawingAppearance {
                resolved = colour.usingColorSpace(.sRGB) ?? colour
            }
            return resolved.withAlphaComponent(isDark(appearance) ? dark : light)
        })
    }

    // The badges behind a pull request's state. Paper takes less of the green than
    // charcoal does, or the green words on it fall under 4.5:1. Closed is a shade quieter
    // than changes requested, since it needs nothing more.
    static let inReviewWash = wash(NSColor(attention), light: 0.16, dark: 0.16)
    static let approvedWash = wash(NSColor(dotOn), light: 0.08, dark: 0.26)
    static let changesRequestedWash = wash(deletionNSColor, light: 0.11, dark: 0.15)
    static let mergedWash = wash(mergedNSColor, light: 0.12, dark: 0.17)
    static let closedWash = wash(deletionNSColor, light: 0.08, dark: 0.10)

    // A surface that carries a warning: a failed turn, a stalled agent, a configuration
    // that could not be read. Both halves are adaptive, and WarningContrastTests measures
    // the pair in each appearance, so anything drawing a warning must use these rather
    // than its own colours.
    static let warningText = adaptive(
        light: NSColor(srgbRed: 0.55, green: 0.20, blue: 0.16, alpha: 1),
        dark: NSColor(srgbRed: 0.95, green: 0.64, blue: 0.56, alpha: 1))
    static let warningBackground = adaptive(
        light: NSColor(srgbRed: 0.98, green: 0.90, blue: 0.88, alpha: 1),
        dark: NSColor(srgbRed: 0.27, green: 0.14, blue: 0.13, alpha: 1))
    // The line round a warning surface, or between it and the card it closes.
    static let warningEdge = warningText.opacity(0.30)

    // Smoke rising off something that has just been ended, and the thinner smoke mixed
    // into it. Dark on paper and pale on charcoal, so it shows in both.
    static let smoke = adaptive(
        light: NSColor(srgbRed: 0.29, green: 0.28, blue: 0.25, alpha: 1),
        dark: NSColor(srgbRed: 0.86, green: 0.85, blue: 0.80, alpha: 1))
    static let smokeThin = adaptive(
        light: NSColor(srgbRed: 0.49, green: 0.48, blue: 0.44, alpha: 1),
        dark: NSColor(srgbRed: 0.66, green: 0.65, blue: 0.61, alpha: 1))

    // The terminal a command's output is read in. Dark in both appearances, so a command
    // reads as a shell would print it rather than as another card, and so the same run of
    // text looks the same whichever appearance the reader is in.
    static let terminal = adaptive(
        light: NSColor(srgbRed: 0.169, green: 0.173, blue: 0.149, alpha: 1),
        dark: NSColor(srgbRed: 0.078, green: 0.078, blue: 0.071, alpha: 1))
    static let terminalText = adaptive(
        light: NSColor(srgbRed: 0.925, green: 0.914, blue: 0.867, alpha: 1),
        dark: NSColor(srgbRed: 0.894, green: 0.886, blue: 0.847, alpha: 1))
    static let terminalDim = adaptive(
        light: NSColor(srgbRed: 0.612, green: 0.608, blue: 0.573, alpha: 1),
        dark: NSColor(srgbRed: 0.545, green: 0.541, blue: 0.510, alpha: 1))
    // The output of a command that failed. Lighter than `deletion`, which would sink into
    // the dark surface; WarningContrastTests measures it there.
    static let terminalFailure = adaptive(
        light: NSColor(srgbRed: 0.886, green: 0.541, blue: 0.494, alpha: 1),
        dark: NSColor(srgbRed: 0.851, green: 0.388, blue: 0.357, alpha: 1))

    // The dimming laid over a window while a dialog card stands in front of it.
    static let scrim = Color.black.opacity(0.18)
    static let border = adaptive(
        light: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.34, alpha: 0.1),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.1))
    static let hairline = adaptive(
        light: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.34, alpha: 0.06),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.06))
    // A design's sheet. Paper stays white in dark mode, since it is the page the design
    // is drawn on, so anything drawn on it keeps a dark ink.
    static let paper = Color(nsColor: .white)
    // The dots on the desk a design's sheet lies on.
    static let deskDot = adaptive(
        light: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.34, alpha: 0.3),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.13))
    // A note's pin when it is only worth a look, on paper beside the red and amber ones.
    static let pinNeutral = Color(red: 0.486, green: 0.494, blue: 0.451)
    // Ink for marks drawn on paper, which stays white in dark mode too.
    static let paperInk = Color(red: 0.2, green: 0.19, blue: 0.16)
    static let settingsBorder = adaptive(
        light: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.34, alpha: 0.18),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14))
    static let settingsHairline = adaptive(
        light: NSColor(srgbRed: 0.46, green: 0.42, blue: 0.34, alpha: 0.10),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.08))

    // The band across the top of a pane or sheet. Every one of them is exactly this tall.
    // Grown from padding instead, each band ends up the height of whatever text it happens
    // to hold, and the rules closing two bands that sit side by side land a few points
    // apart.
    static let headerHeight: CGFloat = 60

    // A band that sits under one of those rather than at the top of a pane. It is shorter
    // so the two read as a heading and its sub-heading instead of two headings.
    static let subHeaderHeight: CGFloat = 48

    // The line of state under a header: a shade off both the card above it and the canvas
    // below, so it reads as a footnote to the heading rather than a band of its own.
    static let statusBand = adaptive(
        light: NSColor(srgbRed: 0.945, green: 0.937, blue: 0.910, alpha: 1),
        dark: NSColor(srgbRed: 0.145, green: 0.141, blue: 0.133, alpha: 1))
    static let statusBandHeight: CGFloat = 30

    // A project's colour, used everywhere the project appears: its sidebar tile, the rail
    // under its expanded sessions, and the square dot beside its name on every other
    // screen. The tile is the colour at a low alpha behind the darker ink, which is what
    // keeps a full column of them legible.
    struct ProjectTint {
        let colour: Color
        let ink: Color

        var fill: Color { colour.opacity(0.15) }
        var ring: Color { colour.opacity(0.3) }

        // Draws nothing, for holding a place in a column beside rows that do carry a
        // colour.
        static let blank = ProjectTint(colour: .clear, ink: .clear)
    }

    private static func tint(_ colour: (Double, Double, Double),
                             _ ink: (Double, Double, Double)) -> ProjectTint {
        // The ink is picked to carry on a pale tile, so in dark mode the tile is dark and
        // the glyph has to come back up to the colour itself.
        ProjectTint(colour: Color(red: colour.0, green: colour.1, blue: colour.2),
                    ink: adaptive(light: NSColor(srgbRed: ink.0, green: ink.1, blue: ink.2, alpha: 1),
                                  dark: NSColor(srgbRed: colour.0, green: colour.1, blue: colour.2,
                                                alpha: 1)))
    }

    // Picked from the name so a project keeps the same colour between launches, which is
    // what makes the tile readable as an identity rather than decoration.
    private static let projectTints = ProjectWheel.tints.map { tint($0.colour, $0.ink) }

    // A workspace is not one repository, so it sits outside the project wheel on the
    // olive the rest of the app uses for a group.
    static let workspaceTint = tint((0.494, 0.541, 0.243), (0.353, 0.392, 0.145))

    // A message board is not a project, so it wears the one colour of the wheel that no
    // project is given. The ink is the wheel's ink on paper and a lifted one on charcoal,
    // so the glyph carries on its tile in both appearances.
    static let boardTint = ProjectTint(
        colour: adaptive(light: NSColor(srgbRed: 0.643, green: 0.412, blue: 0.216, alpha: 1),
                         dark: NSColor(srgbRed: 0.745, green: 0.502, blue: 0.314, alpha: 1)),
        ink: adaptive(light: NSColor(srgbRed: 0.443, green: 0.325, blue: 0.204, alpha: 1),
                      dark: NSColor(srgbRed: 0.937, green: 0.733, blue: 0.510, alpha: 1)))
    static let board = boardTint.colour
    static let boardInk = boardTint.ink

    static func projectTint(for name: String) -> ProjectTint {
        projectTints[ProjectWheel.index(for: name)]
    }

    static func monogram(for name: String) -> Color { projectTint(for: name).ink }

    // Each agent's own colour: the tile behind its symbol wherever it speaks, so a
    // finding, a reviewer or a lineup says who it came from before its name is read.
    // Taken from the project wheel, and far enough apart on it to tell apart side by side.
    // The symbol sits on the tile in `onFill`; WarningContrastTests measures each pair.
    static let agentClaudeCode = Color(red: 0.878, green: 0.416, blue: 0.122)
    static let agentCodex = Color(red: 0.184, green: 0.639, blue: 0.333)
    static let agentCopilot = Color(red: 0.541, green: 0.333, blue: 0.851)
    static let agentKiro = Color(red: 0.184, green: 0.498, blue: 0.851)
    static let agentOpenCode = Color(red: 0.851, green: 0.239, blue: 0.467)

    // Which tool a shortcut on the header rail is, while it is pointed at. The rail is grey
    // at rest, so nothing asks for the eye until a hand reaches for it. Each tool takes one
    // colour from the project wheel, leaving out red and amber so no tool reads as
    // `deletion` or `attention`. The wash and its edge follow the project tile's rule. The
    // ink is the wheel's ink on paper and a lifted colour on charcoal, so the glyph carries
    // on its wash in both appearances; WarningContrastTests measures each pair.
    struct RailTint: Equatable {
        // The tool's own colour, for the square dot in its tooltip. Nil for a shortcut
        // with no colour of its own.
        let colour: Color?
        let ink: Color
        let wash: Color
        let edge: Color

        static let opinion = wheel(0xBC44BC, ink: 0x832F83, dark: 0xD259D1, darkInk: 0xDE7BDD)
        static let preview = wheel(0x2F7FD9, ink: 0x1E5493, dark: 0x4594F0, darkInk: 0x6FAEF5)
        static let find = wheel(0x12A0A8, ink: 0x0B6B70, dark: 0x2BB8BF, darkInk: 0x45C6CC)
        static let export = wheel(0x5661D9, ink: 0x363F99, dark: 0x6B7AF5, darkInk: 0x8E99F8)
        static let ask = wheel(0xD93D77, ink: 0x99254F, dark: 0xEC5C8F, darkInk: 0xF07FA6)
        // A swarm is a group, so it takes the olive a workspace wears. The ink is a step
        // darker than the wheel's own, which falls just short of readable on its wash.
        static let swarm = wheel(0x8CA613, ink: 0x566808, dark: 0xA9C43A, darkInk: 0xC3DB5C)
        // A command that deletes. It is the one seat on a rail that keeps its colour at
        // rest, so it is never taken for a tool.
        static let deletion = RailTint(colour: Theme.deletion, ink: Theme.deletion,
                                       wash: Theme.deletion.opacity(0.15), edge: Theme.deletion.opacity(0.3))

        var ribbonWash: Color {
            Theme.wash(NSColor(colour ?? ink), light: 0.22, dark: 0.38)
        }

        // Lane colours identify members even when they all run on the same agent.
        static let coordinator = wheel(0x2FA355, ink: 0x245835, dark: 0x45B775, darkInk: 0x9AE7AD)
        static let verifier = wheel(0x8A55D9, ink: 0x5C3396, dark: 0xA26EF5, darkInk: 0xCBAAFF)
        static let workers: [RailTint] = [
            wheel(0x2F7FD9, ink: 0x1E5493, dark: 0x4594F0, darkInk: 0x96C9FF),
            wheel(0xE06A1F, ink: 0x913D08, dark: 0xE8813D, darkInk: 0xFFB575),
            wheel(0x12A0A8, ink: 0x0B6267, dark: 0x2BB8BF, darkInk: 0x69D7DA),
            wheel(0x5661D9, ink: 0x363F99, dark: 0x6B7AF5, darkInk: 0xBDC5FF),
            wheel(0xD93D77, ink: 0x99254F, dark: 0xEC5C8F, darkInk: 0xFFA6C7),
            wheel(0xA46937, ink: 0x715334, dark: 0xBE8050, darkInk: 0xEFBB82),
            .swarm, wheel(0xBC44BC, ink: 0x832F83, dark: 0xD259D1, darkInk: 0xF2ACF2)
        ]

        // The terminal borrows the shell's own surface rather than a new hue: the seat
        // goes dark like the drawer it opens.
        static let terminal = RailTint(
            colour: adaptive(light: rgb(0x8A8F1C), dark: rgb(0xDDE048)),
            ink: Theme.terminalText,
            wash: Theme.terminal,
            edge: adaptive(light: .clear, dark: NSColor(white: 1, alpha: 0.14)))

        // A recap is the app speaking for itself, so it lights in the brand's lime with a
        // gold glyph that stays readable on it.
        static let recap = RailTint(
            colour: Theme.brand,
            ink: adaptive(light: rgb(0x7A5C1F), dark: rgb(0xDECC7A)),
            wash: adaptive(light: rgb(0xDDE048, alpha: 0.36), dark: rgb(0xDDE048, alpha: 0.18)),
            edge: adaptive(light: rgb(0x85870F, alpha: 0.4), dark: rgb(0xDDE048, alpha: 0.34)))

        // For a shortcut that is no particular tool, such as the overflow.
        static let plain = RailTint(colour: nil, ink: .primary, wash: Theme.field, edge: .clear)

        private static func wheel(_ light: UInt32, ink: UInt32,
                                  dark: UInt32, darkInk: UInt32) -> RailTint {
            let colour = adaptive(light: rgb(light), dark: rgb(dark))
            return RailTint(colour: colour,
                            ink: adaptive(light: rgb(ink), dark: rgb(darkInk)),
                            wash: colour.opacity(0.15),
                            edge: colour.opacity(0.3))
        }

        private static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                    green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255,
                    alpha: alpha)
        }
    }

    // What the swarm band is made of: a floor of the swarm's colour mixed into the card,
    // the record strip a step deeper and the selected member deepest, with a rail of
    // the full colour. Each is solid, so a mark can cut its edge out of the one it sits
    // on. WarningContrastTests measures the words on them.
    static let swarmFloor = swarmSurface(SwarmMetrics.bandFloor)
    static let swarmStrip = swarmSurface(SwarmMetrics.bandStrip)
    static let swarmPlate = swarmSurface(SwarmMetrics.bandPlate)
    static let swarmRail = RailTint.swarm.colour ?? RailTint.swarm.ink
    static let swarmEdge = RailTint.swarm.edge

    private static func swarmSurface(_ share: (light: CGFloat, dark: CGFloat)) -> Color {
        solid(wash(NSColor(swarmRail), light: share.light, dark: share.dark), on: card)
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: alpha)
    }

    // The eight series slots a chart draws from, in a fixed order: the first series in a
    // chart takes slot one, the second slot two, and so on. They are the project wheel
    // above stepped for each surface, leaving out red and amber so a series can never be
    // mistaken for `deletion` or `attention`.
    //
    // The order is not decoration. Neighbouring slots are the pair a reader has to tell
    // apart, so the order was picked to push the worst neighbouring pair as far apart as
    // possible under red-green colour blindness: the worst pair is 23 apart in light mode
    // and 22 in dark, against a floor of 8, and every slot clears 3:1 against the card it
    // sits on. Changing a value, the order, or the card colour means measuring again.
    static let chartSeries: [Color] = [
        chartSlot(light: (0.184, 0.498, 0.851), dark: (0.271, 0.580, 0.941)),
        chartSlot(light: (0.878, 0.416, 0.122), dark: (0.882, 0.420, 0.129)),
        chartSlot(light: (0.737, 0.267, 0.737), dark: (0.824, 0.349, 0.820)),
        chartSlot(light: (0.514, 0.612, 0.000), dark: (0.525, 0.624, 0.000)),
        chartSlot(light: (0.337, 0.380, 0.851), dark: (0.420, 0.478, 0.961)),
        chartSlot(light: (0.184, 0.639, 0.333), dark: (0.227, 0.671, 0.365)),
        chartSlot(light: (0.541, 0.333, 0.851), dark: (0.635, 0.431, 0.961)),
        chartSlot(light: (0.643, 0.412, 0.216), dark: (0.745, 0.502, 0.310)),
    ]

    private static func chartSlot(light: (Double, Double, Double),
                                  dark: (Double, Double, Double)) -> Color {
        adaptive(light: NSColor(srgbRed: light.0, green: light.1, blue: light.2, alpha: 1),
                 dark: NSColor(srgbRed: dark.0, green: dark.1, blue: dark.2, alpha: 1))
    }

    // Axis furniture sits one step off the surface so it never competes with the data.
    static let chartGrid = adaptive(
        light: NSColor(srgbRed: 0.102, green: 0.102, blue: 0.082, alpha: 0.10),
        dark: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.10))

    // Drawn by AppKit around the focused terminal, so it is an NSColor rather than a
    // SwiftUI one.
    static let focusRing = adaptiveNSColor(
        light: NSColor(srgbRed: 0.20, green: 0.34, blue: 0.24, alpha: 0.22),
        dark: NSColor(srgbRed: 0.58, green: 0.76, blue: 0.60, alpha: 0.32))
}

extension View {
    // Lays a header out as a band of the shared height and draws the rule that closes it,
    // along with anything else the band wants along that edge. The rule belongs to the
    // band rather than sitting next to it, so a header cannot be given one twice or left
    // without one. A band at the top of the window also acts as its title bar.
    //
    // Every line is drawn under the row rather than over it. A row sits well clear of the
    // bottom edge, so nothing is lost by it, and a card or menu hanging off the band no
    // longer has the band's own lines running across its top.
    func headerBand<Bottom: View>(_ background: Color = Theme.card,
                                  height: CGFloat = Theme.headerHeight,
                                  @ViewBuilder bottom: () -> Bottom) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .background(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    background
                    TitleBarArea()
                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(height: 1)
                    bottom()
                }
            }
    }

    func headerBand(_ background: Color = Theme.card,
                    height: CGFloat = Theme.headerHeight) -> some View {
        headerBand(background, height: height) { EmptyView() }
    }

    // The strip of state that sits under a header. It takes the side padding of the band
    // above it, so the first reading lines up with the name it describes.
    func statusBand(padding: CGFloat) -> some View {
        self.padding(.horizontal, padding)
            .headerBand(Theme.statusBand, height: Theme.statusBandHeight)
    }

    // A fill with a hairline around it, which is how every card, field and pill in the
    // app is drawn. Naming the pair keeps the stroke from being forgotten or doubled.
    func surface(_ fill: Color, cornerRadius: CGFloat, border: Color = Theme.border) -> some View {
        background(RoundedRectangle(cornerRadius: cornerRadius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).stroke(border))
    }

    func cardSurface(cornerRadius: CGFloat = Radius.card) -> some View {
        surface(Theme.card, cornerRadius: cornerRadius)
    }

    func fieldSurface(cornerRadius: CGFloat = Radius.control) -> some View {
        surface(Theme.field, cornerRadius: cornerRadius)
    }

    // A card lifted off the window: what a menu, a hint or a dialog floats on. One
    // shadow for all of them, so they read as the same kind of thing.
    func floatingCard(cornerRadius: CGFloat = Radius.card) -> some View {
        cardSurface(cornerRadius: cornerRadius)
            .elevation(.floating)
    }
}

extension Font {
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    // The wordmark's own face, so the name next to the mark stays the same shape on any
    // machine. Weight is a point on the axis, not a Font.Weight, because the file is a
    // single variable font.
    static func logo(_ size: CGFloat, weight: Double = 600) -> Font {
        Font(NSFont.logo(size, weight: weight))
    }
}

extension NSFont {
    static func logo(_ size: CGFloat, weight: Double = 600) -> NSFont {
        guard SoraFont.isRegistered,
              let font = NSFont(descriptor: SoraFont.descriptor(weight: weight), size: size)
        else { return .systemFont(ofSize: size, weight: .semibold) }
        return font
    }
}

// The reading sizes, which follow the size the user picked rather than being fixed like
// the rest of the type. They are modifiers instead of Font values because the point size
// they land on comes from the environment, and a modifier can read that where the view
// holding it would otherwise need a property of its own.
private struct ScaledFont: ViewModifier {
    @Environment(\.textScale) private var scale

    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

extension View {
    func scaledText(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: .default))
    }

    func scaledMono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: .monospaced))
    }

    func scaledSerif(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: .serif))
    }
}

// Sora ships with the app instead of coming from the system, so Core Text has to be told
// about the file before anything can ask for the family by name.
private enum SoraFont {
    // The name the file itself carries. Its named weights are separate faces that the
    // variation axis picks between, so they are not asked for by name.
    private static let family = "Sora-Regular"
    private static let weightAxis = 0x77676874  // 'wght'

    static let isRegistered: Bool = {
        guard let url = AppResources.bundle.url(forResource: "Sora-Variable", withExtension: "ttf")
        else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()

    static func descriptor(weight: Double) -> NSFontDescriptor {
        NSFontDescriptor(fontAttributes: [
            .name: family,
            NSFontDescriptor.AttributeName(kCTFontVariationAttribute as String): [weightAxis: weight]
        ])
    }
}
