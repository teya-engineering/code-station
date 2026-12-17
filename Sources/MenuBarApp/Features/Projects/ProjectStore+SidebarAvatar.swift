import Foundation
import StationCore

// The artwork belongs to the app, so the app picks the next picture and the store only
// keeps which one it was.
extension ProjectStore {
    func changeSidebarAvatar(forProject id: UUID) {
        guard let next = project(id)?.sidebarAvatar.randomArtworkIndex() else { return }
        setSidebarAvatarIndex(next, forProject: id)
    }

    func changeSidebarAvatar(forWorkspace id: UUID) {
        guard let next = workspace(id)?.sidebarAvatar.randomArtworkIndex() else { return }
        setSidebarAvatarIndex(next, forWorkspace: id)
    }
}
