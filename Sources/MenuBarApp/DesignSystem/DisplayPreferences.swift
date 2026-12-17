import Foundation
import StationCore

// The choices about how the window looks and sounds. They belong to the app on the Mac,
// so they sit apart from the preferences that decide how sessions run.
extension Preferences {
    static let appearance = Preference("appearance", fallback: Appearance.system)

    static let sunlightEnabled = Preference("sunlightEnabled", fallback: false)

    static let sunlightMode = Preference("sunlightMode", fallback: SunlightMode.followsSun)

    // Kept inside the slider's range, so a value written by hand cannot ask for a colour
    // the window has no way to show.
    static func sunlightNightKelvin(in store: UserDefaults = .standard) -> Double {
        guard store.object(forKey: "sunlightNightKelvin") != nil else { return Sunlight.nightKelvin }
        let kelvin = store.double(forKey: "sunlightNightKelvin")
        return min(Sunlight.nightRange.upperBound, max(Sunlight.nightRange.lowerBound, kelvin))
    }

    static func setSunlightNightKelvin(_ kelvin: Double, in store: UserDefaults = .standard) {
        store.set(kelvin, forKey: "sunlightNightKelvin")
    }

    static let sidebarIconSet = Preference("sidebarIconSet", fallback: SidebarIconSet.diceBear)

    static let diceBearAvatarStyle = Preference(
        "diceBearAvatarStyle", fallback: DiceBearAvatarStyle.waves)

    // How large a session's own text is drawn. A reading size belongs to the person at the
    // machine rather than to any one session, so there is a single answer for the app.
    static let textSize = Preference("textSize", fallback: TextSize.standard)

    static let messageColour = Preference("messageColour", fallback: MessageColour.projectIcon)

    // How a transcript writes the time of each entry.
    static let timestampFormat = Preference("timestampFormat", fallback: TimestampFormat.off)

    // Which entries carry a time.
    static let timestampScope = Preference(
        "timestampScope", fallback: TimestampScope.messagesAndSteps)

    // What a finished session plays. An unset key reads as the standard sound: a turn
    // ending while the person is elsewhere is the moment they most want to hear about,
    // so it is on until they say otherwise.
    static let sessionFinishedSound = Preference(
        "sessionFinishedSound", fallback: SessionSound.standard)
}
