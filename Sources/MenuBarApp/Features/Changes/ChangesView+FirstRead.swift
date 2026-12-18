import SwiftUI
import StationCore

// What the screen shows before it has an answer. It never claims a count, a clean tree
// or a branch it has not read: the frame is there at once, it says it is reading once
// the read has run long enough to notice, and the answer lands in place of the ghosts.
extension ChangesView {
    // No read made for the comparison now picked is on screen.
    var awaitingFirstRead: Bool {
        snapshot == nil || (model.loading && snapshot?.state != .ready)
    }

    // The files are listed and the first diff of the visit is on its way.
    var diffPending: Bool {
        mode == .changes && model.loadingDiff && model.diff == nil
    }

    private var historyPending: Bool {
        mode == .history && model.loadingHistory && model.commits == nil
    }

    var reading: Bool {
        awaitingFirstRead || model.loading || diffPending || historyPending
    }

    // A read that lands before it is noticed shows nothing at all.
    var showsProgress: Bool { reading && waitedForRead }
    var showsGhosts: Bool { awaitingFirstRead && waitedForRead }
    var showsDiffGhost: Bool { mode == .changes && waitedForRead && (awaitingFirstRead || diffPending) }
    var showsHistoryGhost: Bool { historyPending && waitedForRead }

    var stageWords: String {
        if model.loading || awaitingFirstRead {
            if model.readStage == .fetching { return "Checking origin" }
            guard awaitingFirstRead else { return "Checking for changes" }
            return model.readStage == .comparing ? "Comparing with \(model.comparisonTarget)" : "Reading branches"
        }
        return mode == .history ? "Reading history" : "Reading diff"
    }

    func waitForRead() async {
        guard reading else {
            waitedForRead = false
            readingSince = nil
            return
        }
        if readingSince == nil { readingSince = Date() }
        do { try await Task.sleep(for: .seconds(Motion.waitNoticed)) } catch { return }
        waitedForRead = true
    }

    func armRowArrival() async {
        guard !awaitingFirstRead else {
            rowsArrive = true
            return
        }
        try? await Task.sleep(for: .seconds(Arrivals.window))
        rowsArrive = false
    }

    // A file whose counts moved in a read the person asked for takes a wash, so the eye
    // finds what changed. A read made in the background marks nothing.
    func markChangedCounts(from old: [GitChange], to new: [GitChange]) {
        guard washesNextRead, !old.isEmpty else { return }
        let before = Dictionary(old.map { ($0.id, [$0.added, $0.removed]) }, uniquingKeysWith: { first, _ in first })
        for file in new {
            if let counts = before[file.id], counts != [file.added, file.removed] {
                rowWashes[file.id, default: 0] += 1
            }
        }
    }
}

struct ReadWait: Equatable {
    var root: String
    var reading: Bool
}
