import AppKit
import StationCore

// What VoiceOver says for something that happened without moving focus. An announcement
// is posted on the app unless a window is given, and waits its turn unless it is urgent.
@MainActor
enum VoiceOver {
    static func announce(_ text: String, priority: NSAccessibilityPriorityLevel = .medium,
                         from element: Any? = nil) {
        NSAccessibility.post(element: element ?? (NSApp as Any), notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}
