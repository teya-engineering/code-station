import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

@MainActor
struct GlanceReadingsTests {
    private let now = Date(timeIntervalSince1970: 1_758_499_200)

    private var ribbon: DayRibbon {
        let id = UUID()
        let subject = RibbonSubject(name: "Home", tint: Theme.projectTint(for: "Home"))
        let session = RibbonSession(id: id, title: "Work", subject: subject, sources: [id], isOpen: false)
        return DayRibbon.build([session], spans: { _ in
            [TimeSpan(start: now.addingTimeInterval(-600), end: now)]
        }, now: now)
    }

    @Test func waitsForTheScanBeforeShowingZero() {
        let empty = DayRibbon.build([], spans: { _ in [] }, now: now)
        let waiting = GlanceReadings(ribbon: empty, stretch: .today, scanned: false, report: nil)
        let done = GlanceReadings(ribbon: empty, stretch: .today, scanned: true, report: nil)

        #expect(waiting.counting)
        #expect(waiting.text(for: .time) == "–")
        #expect(!done.counting)
        #expect(done.text(for: .time) == "0m")
        #expect(done.text(for: .prompts) == "–")
    }

    @Test func showsSessionTimeWithoutStats() {
        let readings = GlanceReadings(ribbon: ribbon, stretch: .today, scanned: true, report: nil)

        #expect(readings.agentSeconds == 600)
        #expect(readings.text(for: .time) == "10m")
        #expect(readings.tile(.time)?.change == nil)
        #expect(readings.tile(.time)?.spark.reduce(0, +) == 600)
        #expect(readings.tile(.cost) == nil)
    }

    @Test func comparesLiveTimeWithThePreviousDayInTheReport() {
        var report = StatsReport(interval: DayRibbon.axis(endingAt: now))
        report.agentTime = .init(value: 100, previous: 300, spark: [100])
        report.prompts = .init(value: 2, previous: 0, spark: [1, 1])
        let readings = GlanceReadings(ribbon: ribbon, stretch: .today, scanned: true, report: report)

        #expect(readings.agentSeconds == 600)
        #expect(readings.tile(.time)?.change == 1)
        #expect(readings.tile(.time)?.spark.last == 600)
        #expect(readings.tile(.prompts) == report.prompts)
        #expect(readings.tile(.prompts)?.change == nil)
    }

    @Test(arguments: [StatsRange.week, .month])
    func longerStretchesUseTheReportEvenWhileTodayIsLoading(_ stretch: StatsRange) {
        var report = StatsReport(interval: stretch.interval(now: now, calendar: .current))
        report.agentTime = .init(value: 3_600, previous: 1_800, spark: [0, 3_600])
        let readings = GlanceReadings(ribbon: ribbon, stretch: stretch, scanned: false, report: report)

        #expect(!readings.counting)
        #expect(readings.agentSeconds == 3_600)
        #expect(readings.text(for: .time) == "1h")
        #expect(readings.tile(.time) == report.agentTime)
    }
}
