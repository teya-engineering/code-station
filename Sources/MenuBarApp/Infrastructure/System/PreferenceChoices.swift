import Foundation
import StationCore

enum SidebarIconSet: String {
    case monograms
    case diceBear
}

enum DiceBearAvatarStyle: String, CaseIterable, Identifiable {
    case squircles
    case planets
    case shapes
    case blobs
    case waves
    case sprouts
    case stripes
    case landscape
    case weave
    case critters
    case moods
    case botttsNeutral = "bottts-neutral"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .squircles: "Squircles"
        case .planets: "Planets"
        case .shapes: "Shapes"
        case .blobs: "Blobs"
        case .waves: "Waves"
        case .sprouts: "Sprouts"
        case .stripes: "Stripes"
        case .landscape: "Landscape"
        case .weave: "Weave"
        case .critters: "Critters"
        case .moods: "Moods"
        case .botttsNeutral: "Bottts Neutral"
        }
    }

    var hasPrimaryColourBackground: Bool {
        switch self {
        case .shapes, .landscape, .weave: false
        default: true
        }
    }
}

// How the time an entry happened is written beside it in a transcript.
enum TimestampFormat: String, CaseIterable, Identifiable, Sendable {
    case off
    case time
    case seconds
    case smart

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .time: "Time"
        case .seconds: "Seconds"
        case .smart: "Smart"
        }
    }
}

// Which entries carry a time: every message and every step the agent took, or only the
// messages, for a quieter transcript.
enum TimestampScope: String, CaseIterable, Identifiable, Sendable {
    case messagesAndSteps
    case messages

    var id: String { rawValue }

    var label: String {
        switch self {
        case .messagesAndSteps: "Messages and steps"
        case .messages: "Messages only"
        }
    }
}
