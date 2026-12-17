import Foundation
import StationCore

// The address and token a client needs, written where only this account can read them.
//
// The app shows its token in Settings and never writes it down. A headless engine has
// no screen to show it on, so it goes in a file instead. Reading it takes a login as this
// account, which is the same thing the SSH tunnel needs, so the file gives nobody access
// they did not already have. It lives in the runtime folder where there is one, which the
// system empties at logout and on restart, and it is removed when the engine stops.
struct ConnectionFile {
    let url: URL

    struct Contents: Codable, Equatable {
        let address: String
        let token: String
    }

    // XDG_RUNTIME_DIR is the per-login folder Linux gives each account for exactly this.
    static func location(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let runtime = environment["XDG_RUNTIME_DIR"] ?? ""
        let folder = runtime.isEmpty
            ? AppPaths.support
            : URL(fileURLWithPath: runtime).appendingPathComponent("code-station")
        return folder.appendingPathComponent("engine.json")
    }

    func write(_ contents: Contents) throws {
        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(contents)
        // Removed first so the file is always created fresh with its own permissions,
        // rather than keeping whatever an older file had.
        try? files.removeItem(at: url)
        guard files.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}
