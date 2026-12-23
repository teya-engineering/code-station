import Foundation

// A project is just a folder on disk. A session runs its agent either directly in
// this directory or in a worktree of its own - see ChatSession.worktreePath.
package struct Project: Identifiable, Codable, Equatable, Sendable {
    package enum Kind: String, Codable, Sendable {
        case project
        case adHoc
        // A folder a workspace holds without it being a project of its own. It has no row
        // in the sidebar and is forgotten once no workspace or session uses it.
        case folder
        // The empty folder the app makes for a workspace that has no project to work in.
        // It belongs to that workspace and is deleted with it.
        case workspaceHome

        // Whether a workspace can list it as one of its members.
        package var joinsWorkspaces: Bool { self == .project || self == .folder }
    }

    package var id: UUID
    package var name: String
    package var path: String
    package var kind: Kind
    package var isPinned: Bool
    // Nil keeps the stable icon derived from the project's identity. Once changed, the
    // chosen bundled artwork follows the project everywhere it appears.
    package var sidebarAvatarIndex: Int?
    // The saved prompt behind a task. Nil on normal projects, and on tasks created
    // before prompts existed, which read as an empty prompt.
    package var task: TaskSpec?
    // While this is in the future, none of the project's sessions count as old. A date
    // rather than a day count, so it survives relaunch and an app that was closed over
    // the weekend cannot extend it by accident. A deadline in the past needs no cleanup
    // pass: it simply stops matching.
    package var snoozedUntil: Date?
    package var sidebarPlacement: SidebarPlacement?
    // The remote branch new work starts from and is compared with, such as upstream/main
    // in a fork. Nil leaves it to origin's default branch. Pushing still goes to origin.
    package var baseBranch: String?

    package var url: URL { URL(fileURLWithPath: path) }

    // The path as it is shown beside the project's name.
    package var collapsedPath: String { path.abbreviatedPath }

    // Only a git checkout can back a worktree session. `.git` is a directory in a normal
    // clone and a file in a worktree or submodule, so test for either. Reads the disk on
    // every call.
    package var isGitRepository: Bool {
        FileManager.default.fileExists(atPath: path + "/.git")
    }

    package init(id: UUID = UUID(), name: String, path: String, kind: Kind = .project,
         isPinned: Bool = false, sidebarAvatarIndex: Int? = nil, task: TaskSpec? = nil,
         snoozedUntil: Date? = nil) {
        self.id = id
        self.name = name
        self.path = path
        self.kind = kind
        self.isPinned = isPinned
        self.sidebarAvatarIndex = sidebarAvatarIndex
        self.task = task
        self.snoozedUntil = snoozedUntil
    }

    // Folder name is a good enough default title.
    package init(url: URL) {
        self.init(name: url.lastPathComponent, path: url.path)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, kind, isPinned, sidebarAvatarIndex, task, snoozedUntil
        case sidebarPlacement, baseBranch
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        path = try container.decode(String.self, forKey: .path)
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind)
            ?? Self.legacyKind(for: path)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        sidebarAvatarIndex = try container.decodeIfPresent(Int.self,
                                                            forKey: .sidebarAvatarIndex)
        task = try container.decodeIfPresent(TaskSpec.self, forKey: .task)
        snoozedUntil = try container.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        sidebarPlacement = try container.decodeIfPresent(SidebarPlacement.self,
                                                         forKey: .sidebarPlacement)
        baseBranch = try container.decodeIfPresent(String.self, forKey: .baseBranch)
    }

    // Ad-hoc tasks created before the kind was stored can be identified by the private
    // directory the app has always used for them. User-selected folders keep their normal
    // project kind even when older index files do not contain this field.
    private static func legacyKind(for path: String) -> Kind {
        let parent = URL(fileURLWithPath: path).standardizedFileURL.deletingLastPathComponent()
        let taskRoot = AppPaths.support
            .appendingPathComponent("ad-hoc-tasks", isDirectory: true)
            .standardizedFileURL
        return parent == taskRoot ? .adHoc : .project
    }
}

extension String {
    package func pathRelative(to directory: String) -> String? {
        let path = URL(fileURLWithPath: self).standardizedFileURL.path
        let directory = URL(fileURLWithPath: directory).standardizedFileURL.path
        guard path != directory else { return "" }

        let prefix = directory == "/" ? "/" : directory + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    package var abbreviatedPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let relativePath = pathRelative(to: home) else { return self }
        return relativePath.isEmpty ? "~" : "~/\(relativePath)"
    }
}
