import Foundation

// A kind of build output a tool writes into a checkout and can always make again. Each
// session gets its own worktree, so every one of them grows its own copy, and a few
// gigabytes each soon adds up to most of a disk.
package enum BuildOutputKind: String, CaseIterable, Identifiable, Sendable {
    case swift

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .swift: "Swift packages"
        }
    }

    package var detail: String {
        switch self {
        case .swift: "The .build folder next to each Package.swift. The next build downloads and compiles everything again."
        }
    }

    // The file that says a folder holds a project of this kind. Only output beside a
    // marker git tracks is taken, so a folder that just happens to share the name is not.
    package var marker: String {
        switch self {
        case .swift: "Package.swift"
        }
    }

    package var folder: String {
        switch self {
        case .swift: ".build"
        }
    }
}

// How long every session working in a checkout must sit untouched before its build
// output goes. Never is the default: clearing it costs a full rebuild, so it is the
// person's call.
package enum BuildOutputDelay: Int, CaseIterable, Identifiable, Sendable {
    case never = 0
    case threeHours = 3
    case oneDay = 24
    case threeDays = 72

    package var id: Int { rawValue }

    package var title: String {
        switch self {
        case .never: "Never"
        case .threeHours: "After 3 hours"
        case .oneDay: "After 1 day"
        case .threeDays: "After 3 days"
        }
    }

    package var interval: TimeInterval? {
        self == .never ? nil : TimeInterval(rawValue) * 3600
    }
}

package enum BuildOutputTrim {
    // Session activity only says when the agent last spoke. A build run by hand in the
    // checkout's terminal leaves no trace there, so the folder's own times must be as old
    // too. Only the top levels are read: a build always rewrites its lock and state files
    // there, and walking every object file would cost more than it saves.
    private static let freshnessDepth = 2

    // The build folders in this checkout that are safe to take: inside a worktree the app
    // made, beside a marker git tracks, ignored by git, a real folder rather than a link,
    // and untouched since the cutoff.
    package static func candidates(in checkout: String, kinds: Set<BuildOutputKind>,
                                   untouchedSince cutoff: Date,
                                   owns: (String) -> Bool = GitWorktree.owns) -> [URL] {
        guard !kinds.isEmpty, owns(checkout),
              FileManager.default.fileExists(atPath: checkout),
              let git = Git.tool() else { return [] }
        let root = URL(fileURLWithPath: checkout, isDirectory: true)

        var found: [URL] = []
        for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
            let markers = Git.run(git, ["ls-files", "-z", "--", ":(glob)**/\(kind.marker)"],
                                  in: root, timeout: 30)
            guard markers.ok else { continue }
            for marker in markers.text.split(separator: "\0") {
                let parent = (String(marker) as NSString).deletingLastPathComponent
                let relative = parent.isEmpty ? kind.folder : "\(parent)/\(kind.folder)"
                let folder = root.appendingPathComponent(relative, isDirectory: true)
                guard isRealFolder(folder),
                      // The trailing slash matters: a pattern such as ".build/" only
                      // matches a path git is told is a folder.
                      Git.run(git, ["check-ignore", "-q", "--", "\(relative)/"],
                              in: root, timeout: 30).ok,
                      newestChange(in: folder, depth: freshnessDepth) < cutoff
                else { continue }
                found.append(folder)
            }
        }
        return found
    }

    // Moves each folder to the worktree trash, which is one rename however much it holds,
    // and leaves the unlinking to run behind the app. Returns the folders taken.
    @discardableResult
    package static func trim(_ folders: [URL], into trash: URL = WorktreeTrash.directory) -> [URL] {
        let taken = folders.filter { folder in
            WorktreeTrash.accept(folder.path, into: trash)
                || (try? FileManager.default.removeItem(at: folder)) != nil
        }
        if !taken.isEmpty { WorktreeTrash.empty(trash) }
        return taken
    }

    private static func isRealFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    private static func newestChange(in folder: URL, depth: Int) -> Date {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey, .isSymbolicLinkKey]
        var newest = (try? folder.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
        guard depth > 0,
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: folder, includingPropertiesForKeys: keys, options: [])
        else { return newest }
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: Set(keys))
            if let date = values?.contentModificationDate, date > newest { newest = date }
            if values?.isDirectory == true, values?.isSymbolicLink != true {
                newest = max(newest, newestChange(in: entry, depth: depth - 1))
            }
        }
        return newest
    }
}
