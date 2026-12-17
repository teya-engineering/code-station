import Foundation

// Puts a file in the user's trash rather than deleting it, so a slip can be undone.
package enum Trash {
    package static func move(_ url: URL) throws {
        #if canImport(Darwin)
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        #else
        let environment = ProcessInfo.processInfo.environment
        let dataHome = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        try moveToFreedesktopTrash(url, dataHome: dataHome)
        #endif
    }

    // Foundation has no trash on Linux. Desktops there share the freedesktop.org layout: the
    // item goes in `files`, and a note in `info` says where it came from, so a file manager
    // can put it back.
    package static func moveToFreedesktopTrash(_ url: URL, dataHome: URL, now: Date = Date()) throws {
        let trash = dataHome.appendingPathComponent("Trash")
        let files = trash.appendingPathComponent("files")
        let info = trash.appendingPathComponent("info")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)

        let base = url.lastPathComponent
        var name = base
        var copy = 2
        while FileManager.default.fileExists(atPath: files.appendingPathComponent(name).path)
                || FileManager.default.fileExists(atPath: info.appendingPathComponent(name + ".trashinfo").path) {
            name = "\(base) \(copy)"
            copy += 1
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let path = url.standardizedFileURL.path
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path
        let note = "[Trash Info]\nPath=\(path)\nDeletionDate=\(formatter.string(from: now))\n"
        let noteURL = info.appendingPathComponent(name + ".trashinfo")
        try Data(note.utf8).write(to: noteURL)
        do {
            try FileManager.default.moveItem(at: url, to: files.appendingPathComponent(name))
        } catch {
            try? FileManager.default.removeItem(at: noteURL)
            throw error
        }
    }
}
