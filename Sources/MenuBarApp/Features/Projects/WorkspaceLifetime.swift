import SwiftUI
import StationCore

// The words and choices for how long a workspace lives, shared by its page, its header
// pill and its sidebar menu, so the three never say it differently.
enum WorkspaceLifetime {
    // The picks beside the exact stepper on the workspace's page.
    static let quickDays = [1, 3, 7, 30]
    // The picks in the sidebar's Lifetime submenu, which has room for one more.
    static let menuDays = [1, 3, 7, 14, 30]

    // One short line for the header pill. While sessions keep the workspace the clock has
    // not started, so the line says the rule rather than a time.
    static func headline(days: Int?, line: EmptyWorkspaceSweep.LifeLine?) -> String {
        guard let days else { return "Kept for good" }
        guard let line, line.timeLeft != nil else {
            return "Goes \(counted(days, "day")) after it empties"
        }
        return line.when
    }

    // The same in a word or two, for a header with no room for the sentence.
    static func shortHeadline(days: Int?, line: EmptyWorkspaceSweep.LifeLine?) -> String {
        guard let days else { return "Kept" }
        return line?.timeLeft ?? counted(days, "day")
    }

    // The trailing word on the sidebar's Lifetime row.
    static func menuDetail(days: Int?) -> String {
        days.map { counted($0, "day") } ?? "Kept"
    }

    static func menu(current: Int?,
                     keepForGood: @escaping () -> Void,
                     setDays: @escaping (Int) -> Void) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .note("Remove it once it has had no session for this long. Its projects stay."),
            .item("Keep for good", checked: current == nil,
                  subtitle: "It stays until you delete it.") {
                if current != nil { keepForGood() }
            },
            .separator
        ]
        entries += menuDays.map { days in
            .item("After \(counted(days, "day")) empty", checked: current == days) {
                if current != days { setDays(days) }
            }
        }
        return entries
    }

    // Where the clock stands, from 0 to 1 along the track from "in use" to "removed".
    // While sessions remain the marker waits where the empty stretch begins.
    static func timelinePosition(line: EmptyWorkspaceSweep.LifeLine?) -> Double {
        guard let line, line.timeLeft != nil else { return 0 }
        if line.isFinalHour { return 1 }
        return min(1, max(0, 1 - line.share))
    }
}

// The name a converted workspace takes until the person types one: the lead alone, the
// lead and one more, or the lead and a count.
enum ConvertedWorkspaceName {
    static func suggested(lead: String, others: [String]) -> String {
        switch others.count {
        case 0: lead
        case 1: "\(lead) + \(others[0])"
        default: "\(lead) + \(others.count) more"
        }
    }
}
