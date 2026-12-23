import Foundation

// Claude Code keeps each conversation in a folder named after the directory it ran in, and
// keeps it for a month whatever happens to that directory. A worktree the app removes
// belongs to no session any more, so nothing can resume what ran in it, and every session
// leaves a fresh folder behind.
package enum ClaudeHistory {
    package static var root: URL {
        AgentKind.claudeCode.configDirectory().appendingPathComponent("projects", isDirectory: true)
    }

    // Claude Code names the folder after the directory as the system reports it, with every
    // character other than a letter or a digit turned into a dash. A longer name is cut
    // short and ends in a hash Claude Code works out for itself, so that folder cannot be
    // found from the path alone and is left for Claude Code to age out.
    package static func folder(for directory: String, root: URL = root) -> URL? {
        let resolved = URL(fileURLWithPath: directory).standardizedFileURL
            .resolvingSymlinksInPath().path
        let name = resolved.replacingOccurrences(of: "[^a-zA-Z0-9]", with: "-",
                                                 options: .regularExpression)
        guard name.count <= 200 else { return nil }
        return root.appendingPathComponent(name, isDirectory: true)
    }
}
