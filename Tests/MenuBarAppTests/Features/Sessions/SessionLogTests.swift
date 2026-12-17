import Foundation
import Testing
@testable import MenuBarApp
@testable import StationCore

// The log only earns its keep if it is on disk by the time someone goes looking, so what
// is pinned here is that a note actually lands in the file the Settings sheet reveals.
struct SessionLogTests {

    @MainActor @Test func memoryMonitoringWritesFromItsBackgroundQueue() async {
        SessionLog.startMemoryMonitoring()
        #expect(await waitUntil {
            let text = SessionLog.tail()
            return text.contains("memory footprintMiB=")
                && text.contains(" peakMiB=")
                && text.contains(" compressedMiB=")
        })
    }

    @Test func writesWhatItIsToldToTheFileSettingsReveals() throws {
        let marker = "test marker \(UUID().uuidString)"
        let session = UUID()

        SessionLog.note(marker, session: session)
        SessionLog.flush()

        let contents = try String(contentsOf: SessionLog.file, encoding: .utf8)
        let entry = try #require(contents.components(separatedBy: "\n").last { $0.contains(marker) })
        // The session's own id is what tells two live turns apart in one file.
        #expect(entry.contains(String(session.uuidString.prefix(8))))
    }

    // A tool result can be a whole file, and one of those per call would bury everything
    // else in the log within a turn or two.
    @Test func cutsALineDownToSomethingReadable() throws {
        let marker = "long \(UUID().uuidString)"
        SessionLog.note(marker + String(repeating: "x", count: 50_000))
        SessionLog.flush()

        let contents = try String(contentsOf: SessionLog.file, encoding: .utf8)
        let entry = try #require(contents.components(separatedBy: "\n").last { $0.contains(marker) })
        #expect(entry.count < 2_200)
        #expect(entry.hasSuffix("…"))
    }

    @Test func streamSummariesDoNotContainPayloads() {
        // Letters only. A category is chosen by the first keyword that matches, and the
        // digit ones are tried first, so a random hex secret that happens to hold "429"
        // or "401" would be read as a rate limit rather than the reconnect it is in.
        let secret = "token-" + UUID().uuidString.filter(\.isLetter)
        let reconnect = "Reconnecting to \(secret)"

        #expect(StreamEvent.text(secret).logSummary == "text bytes=\(secret.utf8.count)")
        #expect(StreamEvent.toolResult(id: "tool-1", output: secret, isError: false,
                                       exitCode: 0)
            .logSummary == "tool result id=tool-1 bytes=\(secret.utf8.count) error=false exit=0")
        #expect(StreamEvent.streamError(reconnect).logSummary
            == "stream error category=reconnecting messageBytes=\(reconnect.utf8.count)")
        #expect(!StreamEvent.text(secret).logSummary.contains(secret))
        #expect(!StreamEvent.streamError(reconnect).logSummary.contains(secret))
    }

    @Test func streamErrorsAreReducedToUsefulCategories() {
        #expect(StreamEvent.streamErrorCategory("request timed out") == "timeout")
        #expect(StreamEvent.streamErrorCategory("429 too many requests") == "rate-limit")
        #expect(StreamEvent.streamErrorCategory("socket closed") == "connection")
        #expect(StreamEvent.streamErrorCategory("401 unauthorized") == "authentication")
        #expect(StreamEvent.streamErrorCategory("Reconnecting... 2/5") == "reconnecting")
        #expect(StreamEvent.streamErrorCategory("something novel") == "other")
    }
}
