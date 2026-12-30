import AppKit
import Observation
import StationCore

// The number on the Dock icon: how many sessions are waiting on an answer. It is the only
// state someone has to act on, so it is the only one counted. A badge that also counted
// finished turns would almost never clear, and people stop seeing a badge that never goes.
// It stays up while the app is in front too, so the number is always true.
@MainActor
final class DockBadge {
    private let store: ProjectStore
    private let runner: SessionRunner
    private let show: (String?) -> Void
    private var shown: String?

    init(store: ProjectStore, runner: SessionRunner,
         show: @escaping (String?) -> Void = { NSApp.dockTile.badgeLabel = $0 }) {
        self.store = store
        self.runner = runner
        self.show = show
    }

    // Observation fires once per change, so each update signs up again for the next one.
    func start() {
        let label = withObservationTracking {
            Self.label(SidebarNotices.waitingCount(store: store, runner: runner))
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.start() }
        }
        guard label != shown else { return }
        shown = label
        show(label)
    }

    static func label(_ count: Int) -> String? {
        count > 0 ? String(count) : nil
    }
}
