import Foundation
import StationCore

// Clears build output from worktrees nobody is working in. The worktree itself stays, so
// the session can pick up again at once and only the next build is slower. A worktree can
// be shared, so it counts as idle only when every session in it is.
@MainActor
enum BuildOutputSweep {
    // Idleness is counted in hours, so a quarter of an hour late costs nothing.
    static let interval: Duration = .seconds(15 * 60)

    // One session working in one checkout.
    struct Use: Equatable, Sendable {
        let checkout: String
        let lastActivity: Date
        // Running a turn, or open in the window where the person may be about to.
        let active: Bool
    }

    nonisolated static func idleCheckouts(_ uses: [Use], cutoff: Date) -> [String] {
        Dictionary(grouping: uses, by: \.checkout)
            .filter { _, uses in uses.allSatisfy { !$0.active && $0.lastActivity < cutoff } }
            .keys
            .sorted()
    }

    // Returns the folders taken.
    static func run(store: ProjectStore, runner: SessionRunner,
                    delay: BuildOutputDelay, kinds: Set<BuildOutputKind>,
                    now: Date = Date()) async -> [URL] {
        guard let interval = delay.interval, !kinds.isEmpty else { return [] }
        let cutoff = now.addingTimeInterval(-interval)
        let uses = store.sessions.flatMap { session in
            let active = runner.isBusy(session.id) || store.selection == .session(session.id)
            return store.checkoutProjects(for: session).compactMap { checkout in
                checkout.worktreePath.map {
                    Use(checkout: $0, lastActivity: session.lastActivity, active: active)
                }
            }
        }
        let idle = idleCheckouts(uses, cutoff: cutoff)
        guard !idle.isEmpty else { return [] }
        return await Git.offMain(lane: .slow) {
            let folders = idle.flatMap {
                BuildOutputTrim.candidates(in: $0, kinds: kinds, untouchedSince: cutoff)
            }
            return BuildOutputTrim.trim(folders)
        }
    }
}
