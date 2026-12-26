import SwiftUI
import StationCore

// How long idle sessions in one project or workspace live. The number of days is one
// setting for the whole app, so the only choice made here is to hold this place back
// for a day.
struct CleanupSummary: View {
    let tint: Theme.ProjectTint
    let snoozedUntil: Date?
    let metrics: SessionOverviewMetrics
    let note: TransientNote
    let snooze: () -> Void

    @Environment(AppSettings.self) private var settings

    var body: some View {
        let snoozed = snoozedUntil.flatMap { ProjectSnooze.isActive($0) ? $0 : nil }
        let days = counted(settings.oldSessionDays, "day")
        return HStack(spacing: Space.lg) {
            SymbolTile(glyph: snoozed == nil ? "clock" : "moon.zzz", tint: tint, side: ControlHeight.xl)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(spacing: Space.md) {
                    Text("Session cleanup").font(Typography.body.weight(.semibold))
                    MonoChip(text: snoozed.map { "Snoozed until \(ProjectSnooze.wakeDay($0))" } ?? "After \(days)",
                             tint: snoozed == nil ? nil : Theme.accent, mono: false)
                        .contentTransition(.numericText())
                }
                Text(snoozed == nil
                     ? "Idle sessions here are cleaned up after \(days). The number of days is set in Settings."
                     : "Idle sessions here are kept until the snooze ends, then cleaned up after \(days).")
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            ActionButton(title: snoozed == nil ? "Snooze 1 day" : "Snooze 1 more day",
                         tone: .outlined, height: ControlHeight.md, icon: "clock") {
                snooze()
                note.show(snoozed == nil ? "Cleanup snoozed for a day" : "Cleanup snoozed one more day",
                          icon: "clock")
            }
            .controlFocusRing()
            .accessibilityLabel(snoozed == nil ? "Snooze cleanup 1 day" : "Snooze cleanup 1 more day")
        }
        .padding(.vertical, Space.md)
        .padding(.horizontal, metrics.rowInset)
        .frame(minHeight: metrics.boardHeight)
        .cardSurface()
        .motion(Motion.control, value: snoozed)
    }
}
