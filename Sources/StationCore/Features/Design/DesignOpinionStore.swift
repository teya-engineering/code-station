import Foundation
import Observation

// Each Design session's latest second opinion. Kept only while the app runs, like the
// ones in Chat.
@MainActor
@Observable
package final class DesignOpinionStore {
    package init() {}
    package private(set) var opinions: [UUID: DesignOpinion] = [:]
    @ObservationIgnored private var tasks: [UUID: [SecondOpinion.Reviewer: Task<Void, Never>]] = [:]
    @ObservationIgnored private var captures: [UUID: Task<Void, Never>] = [:]
    // Called with the session when its last reviewer ends on its own, not when stopped.
    @ObservationIgnored package var onSettled: ((UUID) -> Void)?
    // How the screens are pictured and a reviewer is asked; tests swap in their own.
    // Drawing a screen needs a web view, which only the app has, so the app hands this in.
    // Without it a reviewer gets the design's files and no pictures.
    @ObservationIgnored package var captureScreens: @MainActor ([DesignScreen], URL, URL) async -> [DesignSecondOpinion.Shot] = { _, _, _ in [] }
    @ObservationIgnored package var askReviewer: @Sendable (DesignSecondOpinion.Request, SecondOpinion.Reviewer, String,
                                                    @escaping @Sendable (String) -> Void)
        async -> Result<[DesignSecondOpinion.Note], SecondOpinion.Failure> = { request, reviewer, path, activity in
            await DesignSecondOpinion.ask(request, reviewer: reviewer, searchPath: path, activity: activity)
        }

    package func opinion(_ sessionID: UUID) -> DesignOpinion? { opinions[sessionID] }

    // Pictures every screen once, then asks every seat alongside the others. Asking
    // again replaces the opinion before it.
    package func ask(_ request: DesignSecondOpinion.Request, screens: [DesignScreen], reviewers: [SecondOpinion.Reviewer],
             executables: [AgentKind: String], in sessionID: UUID) {
        var seen = Set<SecondOpinion.Reviewer>()
        let seats = reviewers.filter { executables[$0.agent] != nil && seen.insert($0).inserted }
        guard !seats.isEmpty else { return }
        dismiss(sessionID)
        let opinion = DesignOpinion(request: request, lanes: seats.map { DesignOpinion.Lane(reviewer: $0) })
        opinions[sessionID] = opinion
        let capture = captureScreens
        captures[sessionID] = Task { [weak self] in
            let shots = await capture(screens, URL(fileURLWithPath: request.designDirectory),
                                      URL(fileURLWithPath: request.shotsDirectory))
            guard !Task.isCancelled, let self, self.opinions[sessionID]?.id == opinion.id else { return }
            self.opinions[sessionID]?.request.shots = shots
            for seat in seats {
                self.update(sessionID, seat: seat) { $0.activity = "Looking at \(counted(shots.count, "screen"))" }
                self.start(seat, executable: executables[seat.agent] ?? request.executable, in: sessionID)
            }
        }
    }

    package func retry(_ seat: SecondOpinion.Reviewer, executable: String, in sessionID: UUID) {
        guard opinions[sessionID]?.lanes.first(where: { $0.reviewer == seat })?.isRunning == false else { return }
        update(sessionID, seat: seat) { $0 = DesignOpinion.Lane(reviewer: seat, activity: "Looking at the screens") }
        start(seat, executable: executable, in: sessionID)
    }

    private func start(_ seat: SecondOpinion.Reviewer, executable: String, in sessionID: UUID) {
        guard let opinion = opinions[sessionID] else { return }
        var asked = opinion.request
        asked.executable = executable
        let searchPath = ProcessManager.searchPath
        let ask = askReviewer
        let id = opinion.id
        tasks[sessionID, default: [:]][seat] = Task { [weak self, asked] in
            let outcome = await ask(asked, seat, searchPath) { [weak self] text in
                Task { @MainActor in
                    guard self?.opinions[sessionID]?.id == id else { return }
                    self?.update(sessionID, seat: seat) { $0.activity = text }
                }
            }
            guard !Task.isCancelled, let self, self.opinions[sessionID]?.id == id else { return }
            self.finish(seat, outcome: outcome, in: sessionID)
        }
    }

    // Called by each seat's run when it ends; tests call it directly.
    package func finish(_ seat: SecondOpinion.Reviewer, outcome: Result<[DesignSecondOpinion.Note], SecondOpinion.Failure>,
                in sessionID: UUID) {
        tasks[sessionID]?[seat] = nil
        if case .success(let notes) = outcome { opinions[sessionID]?.take(notes, from: seat) }
        update(sessionID, seat: seat) { lane in
            lane.ended = Date()
            switch outcome {
            case .success(let notes): lane.state = .finished(notes.isEmpty ? "Nothing worth raising" : counted(notes.count, "note"))
            case .failure(let failure): lane.state = .failed(failure.message)
            }
        }
        if opinions[sessionID]?.isRunning == false { onSettled?(sessionID) }
    }

    package func stop(_ seat: SecondOpinion.Reviewer, in sessionID: UUID) {
        tasks[sessionID]?[seat]?.cancel()
        tasks[sessionID]?[seat] = nil
        opinions[sessionID]?.lanes.removeAll { $0.reviewer == seat }
        if opinions[sessionID]?.lanes.isEmpty == true { dismiss(sessionID) }
    }

    package func keep(_ noteID: UUID, in sessionID: UUID) {
        change(noteID, in: sessionID) { $0.status = .kept }
    }

    package func edit(_ noteID: UUID, text: String, in sessionID: UUID) {
        let words = text.trimmed
        guard !words.isEmpty else { return }
        change(noteID, in: sessionID) { note in
            note.edited = note.edited || words != note.text
            note.text = words
            note.status = .kept
        }
    }

    // A dismissed note is gone for good, along with its pin.
    package func dismiss(_ noteID: UUID, in sessionID: UUID) {
        guard opinions[sessionID]?.notes.contains(where: { $0.id == noteID }) == true else { return }
        opinions[sessionID]?.notes.removeAll { $0.id == noteID }
        opinions[sessionID]?.dismissed += 1
    }

    package func markSent(count: Int, in sessionID: UUID) {
        opinions[sessionID]?.sent = count
        opinions[sessionID]?.notes.removeAll { $0.status == .kept }
    }

    package func dismiss(_ sessionID: UUID) {
        captures[sessionID]?.cancel()
        captures[sessionID] = nil
        for task in (tasks[sessionID] ?? [:]).values { task.cancel() }
        tasks[sessionID] = nil
        if let folder = opinions[sessionID]?.request.shotsDirectory {
            try? FileManager.default.removeItem(atPath: folder)
        }
        opinions[sessionID] = nil
    }

    private func change(_ noteID: UUID, in sessionID: UUID, _ edit: (inout DesignOpinion.PinnedNote) -> Void) {
        guard let index = opinions[sessionID]?.notes.firstIndex(where: { $0.id == noteID }) else { return }
        edit(&opinions[sessionID]!.notes[index])
    }

    private func update(_ sessionID: UUID, seat: SecondOpinion.Reviewer, _ change: (inout DesignOpinion.Lane) -> Void) {
        guard let index = opinions[sessionID]?.lanes.firstIndex(where: { $0.reviewer == seat }) else { return }
        change(&opinions[sessionID]!.lanes[index])
    }
}
